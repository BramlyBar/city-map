import { Injectable, Logger, OnModuleDestroy } from '@nestjs/common';
import Redis from 'ioredis';
import { config } from '../config';
import { MetricsService } from '../metrics/metrics.service';

@Injectable()
export class CacheService implements OnModuleDestroy {
  private readonly logger = new Logger(CacheService.name);
  private readonly redis = new Redis(config.redisUrl, { maxRetriesPerRequest: 2 });

  constructor(private readonly metrics: MetricsService) {}

  async get<T>(key: string): Promise<T | undefined> {
    try {
      const raw = await this.redis.get(key);
      if (raw === null) {
        this.metrics.recordCacheOp(key, 'miss');
        return undefined;
      }
      this.metrics.recordCacheOp(key, 'hit');
      return JSON.parse(raw) as T;
    } catch (err) {
      this.metrics.recordCacheOp(key, 'error');
      this.logger.warn(`cache read failed for ${key}: ${(err as Error).message}`);
      return undefined;
    }
  }

  async set(key: string, value: unknown, ttlSeconds: number): Promise<void> {
    try {
      await this.redis.set(key, JSON.stringify(value), 'EX', ttlSeconds);
    } catch (err) {
      this.logger.warn(`cache write failed for ${key}: ${(err as Error).message}`);
    }
  }

  async onModuleDestroy(): Promise<void> {
    await this.redis.quit();
  }
}
