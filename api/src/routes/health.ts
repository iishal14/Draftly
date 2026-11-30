import { Router } from 'express';
import { prisma } from '../lib/db';
import { config } from '../lib/config';

export const healthRouter = Router();

/** Liveness: the process is up. Used by the ALB target group health check. */
healthRouter.get('/health', (_req, res) => {
  res.json({ status: 'ok', version: config.version, uptime: Math.round(process.uptime()) });
});

/** Readiness: the database answers. */
healthRouter.get('/ready', async (_req, res) => {
  try {
    await prisma.$queryRaw`SELECT 1`;
    res.json({ status: 'ready', database: 'up' });
  } catch {
    res.status(503).json({ status: 'not ready', database: 'down' });
  }
});
