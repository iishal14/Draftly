/**
 * Counts failed logins per (client IP, email) in a fixed window. After `maxFailures`
 * misses the pair is locked out until the window ends; a successful login clears it.
 *
 * State is per process: with two instances behind the ALB an attacker gets at most
 * maxFailures x instances guesses per window, which still turns an online brute
 * force from thousands of tries a minute into a handful. A shared store (Redis,
 * ElastiCache) would make it exact, at a cost this project does not need yet.
 */
export class FailureLimiter {
  private readonly hits = new Map<string, { count: number; resetAt: number }>();

  constructor(
    private readonly maxFailures: number,
    private readonly windowMs: number,
    private readonly maxKeys = 10_000,
  ) {}

  /** Milliseconds until `key` may try again, or 0 when it is not locked out. */
  retryAfterMs(key: string, now = Date.now()): number {
    const entry = this.hits.get(key);
    if (!entry) return 0;
    if (entry.resetAt <= now) {
      this.hits.delete(key);
      return 0;
    }
    return entry.count >= this.maxFailures ? entry.resetAt - now : 0;
  }

  fail(key: string, now = Date.now()): void {
    const entry = this.hits.get(key);
    if (entry && entry.resetAt > now) {
      entry.count += 1;
      return;
    }
    if (this.hits.size >= this.maxKeys) this.prune(now);
    this.hits.set(key, { count: 1, resetAt: now + this.windowMs });
  }

  reset(key: string): void {
    this.hits.delete(key);
  }

  /** Drop expired entries; if the map is still full, drop the oldest to bound memory. */
  private prune(now: number): void {
    for (const [k, v] of this.hits) if (v.resetAt <= now) this.hits.delete(k);
    while (this.hits.size >= this.maxKeys) {
      const oldest = this.hits.keys().next().value;
      if (oldest === undefined) break;
      this.hits.delete(oldest);
    }
  }
}
