import type { NextFunction, Request, Response } from 'express';
import { ZodError } from 'zod';

/** Error that maps straight onto a RealWorld-style JSON error response. */
export class HttpError extends Error {
  constructor(
    public readonly status: number,
    public readonly errors: Record<string, string[]>,
  ) {
    super(
      Object.entries(errors)
        .map(([k, v]) => `${k} ${v.join(', ')}`)
        .join('; '),
    );
  }
}

export const unauthorized = () => new HttpError(401, { token: ['is missing or invalid'] });
export const forbidden = (what: string) => new HttpError(403, { [what]: ['forbidden'] });
export const notFound = (what: string) => new HttpError(404, { [what]: ['not found'] });
export const unprocessable = (field: string, msg: string) => new HttpError(422, { [field]: [msg] });

export function zodToHttp(err: ZodError): HttpError {
  const errors: Record<string, string[]> = {};
  for (const issue of err.issues) {
    const key = String(issue.path[issue.path.length - 1] ?? 'body');
    (errors[key] ??= []).push(issue.code === 'invalid_type' ? "can't be blank" : issue.message);
  }
  return new HttpError(422, errors);
}

// Express needs all four parameters to recognise an error handler.
// eslint-disable-next-line @typescript-eslint/no-unused-vars
export function errorHandler(err: unknown, req: Request, res: Response, _next: NextFunction) {
  const httpErr = err instanceof ZodError ? zodToHttp(err) : err;
  if (httpErr instanceof HttpError) {
    res.status(httpErr.status).json({ errors: httpErr.errors });
    return;
  }
  req.log?.error({ err }, 'unhandled error');
  res.status(500).json({ errors: { server: ['internal error'] } });
}
