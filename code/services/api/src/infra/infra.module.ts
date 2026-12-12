import { Global, Module } from '@nestjs/common';
import { MetricsService } from '../metrics/metrics.service';
import { CacheService } from './cache.service';
import { DatabaseService } from './database.service';

@Global()
@Module({
  providers: [MetricsService, DatabaseService, CacheService],
  exports: [MetricsService, DatabaseService, CacheService],
})
export class InfraModule {}
