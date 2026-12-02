function required(name: string, fallback?: string): string {
  const value = process.env[name] ?? fallback;
  if (!value) throw new Error(`Missing required environment variable ${name}`);
  return value;
}

const isTest = process.env.NODE_ENV === 'test';

export const config = {
  port: Number(process.env.PORT ?? 3000),
  jwtSecret: required('JWT_SECRET', isTest ? 'test-secret' : undefined),
  jwtTtl: process.env.JWT_TTL ?? '7d',
  version: process.env.APP_VERSION ?? 'dev',
  logLevel: process.env.LOG_LEVEL ?? (isTest ? 'silent' : 'info'),
  /** Failed logins allowed per client IP + email before a lockout, and the window length. */
  loginMaxFailures: Number(process.env.LOGIN_MAX_FAILURES ?? 10),
  loginWindowMs: Number(process.env.LOGIN_WINDOW_MINUTES ?? 15) * 60_000,
};
