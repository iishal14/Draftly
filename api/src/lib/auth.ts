import type { NextFunction, Request, Response } from 'express';
import jwt from 'jsonwebtoken';
import { config } from './config';
import { unauthorized } from './errors';

export interface AuthUser {
  id: number;
  username: string;
}

declare module 'express-serve-static-core' {
  interface Request {
    user?: AuthUser;
  }
}

export function signToken(user: AuthUser): string {
  return jwt.sign({ id: user.id, username: user.username }, config.jwtSecret, {
    expiresIn: config.jwtTtl as jwt.SignOptions['expiresIn'],
  });
}

/** RealWorld sends `Authorization: Token <jwt>`; accept `Bearer` too. */
export function extractToken(header: string | undefined): string | null {
  if (!header) return null;
  const [scheme, token] = header.split(' ');
  if (!token || !/^(Token|Bearer)$/i.test(scheme)) return null;
  return token;
}

export function verifyToken(token: string): AuthUser | null {
  try {
    const payload = jwt.verify(token, config.jwtSecret) as jwt.JwtPayload;
    if (typeof payload.id !== 'number' || typeof payload.username !== 'string') return null;
    return { id: payload.id, username: payload.username };
  } catch {
    return null;
  }
}

function resolve(req: Request): AuthUser | null | undefined {
  const token = extractToken(req.headers.authorization);
  if (!token) return undefined;
  return verifyToken(token);
}

export function requireAuth(req: Request, _res: Response, next: NextFunction) {
  const user = resolve(req);
  if (!user) return next(unauthorized());
  req.user = user;
  next();
}

export function optionalAuth(req: Request, _res: Response, next: NextFunction) {
  const user = resolve(req);
  if (user === null) return next(unauthorized());
  if (user) req.user = user;
  next();
}

export function currentToken(req: Request): string {
  return extractToken(req.headers.authorization) ?? '';
}
