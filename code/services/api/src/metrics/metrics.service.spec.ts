import { cacheNamespace, MetricsService, normalizeRoute } from './metrics.service';

describe('MetricsService', () => {
  describe('normalizeRoute', () => {
    it('maps dynamic layer routes and strips query strings', () => {
      expect(normalizeRoute('/layers/parcels/summary')).toBe('/layers/:id/summary');
      expect(normalizeRoute('/layers/admin_boundaries/geojson?bbox=1,2,3,4')).toBe('/layers/:id/geojson');
      expect(normalizeRoute('/search/address?q=Olive+street+12')).toBe('/search/address');
      expect(normalizeRoute('/partner/v1/features?layer=parcels&bbox=1,2,3,4')).toBe('/partner/v1/features');
      expect(normalizeRoute('/features/at?lon=4.2&lat=-42.4')).toBe('/features/at');
      expect(normalizeRoute('/announcements/latest')).toBe('/announcements/latest');
      expect(normalizeRoute('/unknown/path/123')).toBe('other');
    });
  });

  describe('cacheNamespace', () => {
    it('groups keys into bounded namespaces', () => {
      expect(cacheNamespace('features:4.2:-42.4:parcels')).toBe('features');
      expect(cacheNamespace('layer:summary:parcels')).toBe('layer_summary');
      expect(cacheNamespace('announcements:latest')).toBe('announcements');
      expect(cacheNamespace('something:else')).toBe('other');
    });
  });

  it('records HTTP, DB, pool, and cache metrics in Prometheus text format', async () => {
    const metrics = new MetricsService();
    metrics.registerDbPool({ totalCount: 8, idleCount: 5, waitingCount: 1 });

    metrics.incInFlight();
    metrics.recordHttpRequest('GET', '/partner/v1/features?layer=parcels', 429, 0.012);
    metrics.decInFlight();
    metrics.recordDbQuery(0.045, true);
    metrics.recordDbQuery(0.12, false);
    metrics.recordCacheOp('layer:summary:parcels', 'hit');
    metrics.recordCacheOp('features:4.2:-42.4:parcels', 'miss');

    const output = await metrics.scrape();
    expect(output).toContain(
      'citymap_http_requests_total{method="GET",route="/partner/v1/features",status_code="429"} 1',
    );
    expect(output).toContain(
      'citymap_http_request_duration_seconds_count{method="GET",route="/partner/v1/features",status_code="429"} 1',
    );
    expect(output).toContain('citymap_db_pool_connections{state="total"} 8');
    expect(output).toContain('citymap_db_pool_connections{state="waiting"} 1');
    expect(output).toContain('citymap_db_query_duration_seconds_count{status="ok"} 1');
    expect(output).toContain('citymap_db_query_duration_seconds_count{status="error"} 1');
    expect(output).toContain('citymap_cache_operations_total{namespace="layer_summary",result="hit"} 1');
    expect(output).toContain('citymap_cache_operations_total{namespace="features",result="miss"} 1');
    expect(output).toContain('citymap_api_nodejs_eventloop_lag_seconds');
  });
});
