import { Injectable, Logger, OnModuleDestroy } from '@nestjs/common';
import { Pool, QueryResultRow } from 'pg';
import { config } from '../config';
import { MetricsService } from '../metrics/metrics.service';

@Injectable()
export class DatabaseService implements OnModuleDestroy {
  private readonly pool = new Pool({
    connectionString: config.databaseUrl,
    max: config.dbPoolMax,
    idleTimeoutMillis: 30_000,
    application_name: 'citymap-api',
  });
  private readonly logger = new Logger(DatabaseService.name);

  constructor(private readonly metrics: MetricsService) {
    // Idle clients can be dropped by the server (restart, failover); the pool replaces them.
    this.pool.on('error', (err) => this.logger.warn(`idle database connection closed: ${err.message}`));
    this.metrics.registerDbPool(this.pool);
  }

  async query<T extends QueryResultRow>(text: string, params: unknown[] = []): Promise<T[]> {
    const started = process.hrtime.bigint();
    try {
      const result = await this.pool.query<T>(text, params);
      this.metrics.recordDbQuery(Number(process.hrtime.bigint() - started) / 1e9, true);
      return result.rows;
    } catch (err) {
      this.metrics.recordDbQuery(Number(process.hrtime.bigint() - started) / 1e9, false);
      throw err;
    }
  }

  async onModuleDestroy(): Promise<void> {
    await this.pool.end();
  }
}
