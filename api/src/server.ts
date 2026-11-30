import { createApp, logger } from './app';
import { config } from './lib/config';
import { prisma } from './lib/db';

const server = createApp().listen(config.port, () => {
  logger.info({ port: config.port }, 'draftly api listening');
});

function shutdown(signal: string) {
  logger.info({ signal }, 'shutting down');
  server.close(() => {
    void prisma.$disconnect().finally(() => process.exit(0));
  });
  setTimeout(() => process.exit(1), 10_000).unref();
}

process.on('SIGTERM', () => shutdown('SIGTERM'));
process.on('SIGINT', () => shutdown('SIGINT'));
