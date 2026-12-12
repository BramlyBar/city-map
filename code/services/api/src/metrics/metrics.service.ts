import { Injectable, Logger, OnModuleDestroy, OnModuleInit } from '@nestjs/common';
import { createServer, IncomingMessage, Server, ServerResponse } from 'node:http';
import { Counter, Gauge, Histogram, Registry, collectDefaultMetrics } from 'prom-client';

export interface PoolStatsSource {
  readonly totalCount: number;
  readonly idleCount: number;
  readonly waitingCount: number;
}

const KNOWN_EXACT_ROUTES = new Set([
  '/health',
  '/auth/dev-login',
  '/layers',
  '/features/at',
  '/search/address',
  '/partner/v1/features',
  '/announcements/latest',
  '/metrics',
]);

/** Maps raw request URLs to low-cardinality route labels, stripping query strings and dynamic IDs. */
export function normalizeRoute(rawUrl: string): string {
  const path = rawUrl.split('?', 1)[0].replace(/\/+$/, '') || '/';
  if (KNOWN_EXACT_ROUTES.has(path)) return path;
  if (/^\/layers\/[^/]+\/summary$/.test(path)) return '/layers/:id/summary';
  if (/^\/layers\/[^/]+\/geojson$/.test(path)) return '/layers/:id/geojson';
  return 'other';
}

/** Extracts a bounded namespace label from a Redis cache key. */
export function cacheNamespace(key: string): string {
  if (key.startsWith('features:')) return 'features';
  if (key.startsWith('layer:summary:')) return 'layer_summary';
  if (key.startsWith('announcements:')) return 'announcements';
  return 'other';
}

@Injectable()
export class MetricsService implements OnModuleInit, OnModuleDestroy {
  private readonly logger = new Logger(MetricsService.name);
  readonly registry = new Registry();

  private readonly httpRequestsTotal: Counter<'method' | 'route' | 'status_code'>;
  private readonly httpRequestDurationSeconds: Histogram<'method' | 'route' | 'status_code'>;
  private readonly httpRequestsInFlight: Gauge;
  private readonly dbQueryDurationSeconds: Histogram<'status'>;
  private readonly cacheOperationsTotal: Counter<'namespace' | 'result'>;

  private poolStats?: PoolStatsSource;
  private server?: Server;

  constructor() {
    collectDefaultMetrics({ register: this.registry, prefix: 'citymap_api_' });

    this.httpRequestsTotal = new Counter({
      name: 'citymap_http_requests_total',
      help: 'Total HTTP requests handled by the CityMap API',
      labelNames: ['method', 'route', 'status_code'],
      registers: [this.registry],
    });

    this.httpRequestDurationSeconds = new Histogram({
      name: 'citymap_http_request_duration_seconds',
      help: 'HTTP request duration in seconds',
      labelNames: ['method', 'route', 'status_code'],
      buckets: [0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5, 10],
      registers: [this.registry],
    });

    this.httpRequestsInFlight = new Gauge({
      name: 'citymap_http_requests_in_flight',
      help: 'Number of HTTP requests currently being processed',
      registers: [this.registry],
    });

    this.dbQueryDurationSeconds = new Histogram({
      name: 'citymap_db_query_duration_seconds',
      help: 'PostgreSQL query duration in seconds',
      labelNames: ['status'],
      buckets: [0.001, 0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5],
      registers: [this.registry],
    });

    this.cacheOperationsTotal = new Counter({
      name: 'citymap_cache_operations_total',
      help: 'Redis cache lookups by namespace and result',
      labelNames: ['namespace', 'result'],
      registers: [this.registry],
    });

    const service = this;
    new Gauge({
      name: 'citymap_db_pool_connections',
      help: 'Node pg connection pool counts by state',
      labelNames: ['state'],
      registers: [this.registry],
      collect() {
        if (!service.poolStats) return;
        this.set({ state: 'total' }, service.poolStats.totalCount);
        this.set({ state: 'idle' }, service.poolStats.idleCount);
        this.set({ state: 'waiting' }, service.poolStats.waitingCount);
      },
    });
  }

  registerDbPool(pool: PoolStatsSource): void {
    this.poolStats = pool;
  }

  incInFlight(): void {
    this.httpRequestsInFlight.inc();
  }

  decInFlight(): void {
    this.httpRequestsInFlight.dec();
  }

  recordHttpRequest(method: string, rawUrl: string, statusCode: number, durationSeconds: number): void {
    const labels = {
      method: method.toUpperCase(),
      route: normalizeRoute(rawUrl),
      status_code: String(statusCode),
    };
    this.httpRequestsTotal.inc(labels);
    this.httpRequestDurationSeconds.observe(labels, durationSeconds);
  }

  recordDbQuery(durationSeconds: number, ok: boolean): void {
    this.dbQueryDurationSeconds.observe({ status: ok ? 'ok' : 'error' }, durationSeconds);
  }

  recordCacheOp(key: string, result: 'hit' | 'miss' | 'error'): void {
    this.cacheOperationsTotal.inc({ namespace: cacheNamespace(key), result });
  }

  async scrape(): Promise<string> {
    return this.registry.metrics();
  }

  async onModuleInit(): Promise<void> {
    const rawPort = process.env.METRICS_PORT;
    const metricsPort = rawPort === undefined || rawPort === '' ? 9091 : Number.parseInt(rawPort, 10);
    if (!Number.isFinite(metricsPort) || metricsPort <= 0) return;

    this.server = createServer(async (req: IncomingMessage, res: ServerResponse) => {
      if (req.url === '/metrics' && req.method === 'GET') {
        try {
          const body = await this.scrape();
          res.writeHead(200, { 'Content-Type': this.registry.contentType });
          res.end(body);
        } catch (err) {
          res.writeHead(500);
          res.end((err as Error).message);
        }
        return;
      }
      res.writeHead(404);
      res.end('not found');
    });

    await new Promise<void>((resolve, reject) => {
      this.server!.once('error', reject);
      this.server!.listen(metricsPort, '0.0.0.0', () => {
        this.server!.off('error', reject);
        resolve();
      });
    });
    this.logger.log(`Prometheus metrics server listening on :${metricsPort}/metrics`);
  }

  async onModuleDestroy(): Promise<void> {
    if (!this.server) return;
    await new Promise<void>((resolve) => this.server!.close(() => resolve()));
    this.server = undefined;
  }
}
