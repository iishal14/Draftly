import express from 'express';
import { randomUUID } from 'node:crypto';
import pino from 'pino';
import { pinoHttp } from 'pino-http';
import { config } from './lib/config';
import { errorHandler, notFound } from './lib/errors';
import { healthRouter } from './routes/health';
import { usersRouter } from './routes/users';
import { profilesRouter } from './routes/profiles';
import { articlesRouter } from './routes/articles';
import { commentsRouter } from './routes/comments';
import { tagsRouter } from './routes/tags';

export const logger = pino({ level: config.logLevel, base: { service: 'api', version: config.version } });

export function createApp() {
  const app = express();
  app.disable('x-powered-by');
  app.set('trust proxy', true);
  app.use(express.json({ limit: '1mb' }));
  app.use(
    pinoHttp({
      logger,
      genReqId: (req, res) => {
        const id = (req.headers['x-amzn-trace-id'] as string) ?? randomUUID();
        res.setHeader('x-request-id', id);
        return id;
      },
      customProps: (req) => ({ route: req.url?.split('?')[0] }),
      autoLogging: { ignore: (req) => req.url === '/api/health' },
    }),
  );

  const api = express.Router();
  api.use(healthRouter, usersRouter, profilesRouter, articlesRouter, commentsRouter, tagsRouter);
  app.use('/api', api);

  app.use((_req, _res, next) => next(notFound('route')));
  app.use(errorHandler);
  return app;
}
