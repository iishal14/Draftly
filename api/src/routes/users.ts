import { Router } from 'express';
import bcrypt from 'bcryptjs';
import { z } from 'zod';
import { prisma } from '../lib/db';
import { currentToken, requireAuth, signToken } from '../lib/auth';
import { HttpError, notFound } from '../lib/errors';
import { toUser } from '../lib/serializers';
import { config } from '../lib/config';
import { FailureLimiter } from '../lib/rate-limit';

export const usersRouter = Router();

const nonEmpty = z.string().trim().min(1, "can't be blank");

const registerSchema = z.object({
  user: z.object({
    username: nonEmpty.max(40),
    email: z.email('is invalid'),
    password: z.string().min(8, 'is too short (minimum is 8 characters)'),
  }),
});
const loginSchema = z.object({ user: z.object({ email: nonEmpty, password: nonEmpty }) });
const updateSchema = z.object({
  user: z.object({
    email: z.email('is invalid').optional(),
    username: nonEmpty.max(40).optional(),
    password: z.string().min(8, 'is too short (minimum is 8 characters)').optional(),
    bio: z.string().nullable().optional(),
    image: z.string().nullable().optional(),
  }),
});

async function assertUnique(email?: string, username?: string, exceptId?: number) {
  const errors: Record<string, string[]> = {};
  if (email) {
    const hit = await prisma.user.findUnique({ where: { email } });
    if (hit && hit.id !== exceptId) errors.email = ['has already been taken'];
  }
  if (username) {
    const hit = await prisma.user.findUnique({ where: { username } });
    if (hit && hit.id !== exceptId) errors.username = ['has already been taken'];
  }
  if (Object.keys(errors).length) throw new HttpError(409, errors);
}

usersRouter.post('/users', async (req, res) => {
  const { user } = registerSchema.parse(req.body);
  const email = user.email.toLowerCase();
  await assertUnique(email, user.username);
  const created = await prisma.user.create({
    data: { email, username: user.username, passwordHash: await bcrypt.hash(user.password, 10) },
  });
  res.status(201).json({ user: toUser(created, signToken(created)) });
});

export const loginLimiter = new FailureLimiter(config.loginMaxFailures, config.loginWindowMs);

usersRouter.post('/users/login', async (req, res) => {
  const { user } = loginSchema.parse(req.body);
  const email = user.email.toLowerCase();
  const key = `${req.ip}|${email}`;
  const waitMs = loginLimiter.retryAfterMs(key);
  if (waitMs > 0) {
    res.setHeader('Retry-After', String(Math.ceil(waitMs / 1000)));
    throw new HttpError(429, { 'email or password': ['too many failed attempts, try again later'] });
  }
  const found = await prisma.user.findUnique({ where: { email } });
  if (!found || !(await bcrypt.compare(user.password, found.passwordHash))) {
    loginLimiter.fail(key);
    req.log?.warn({ event: 'login_failed' }, 'failed login');
    throw new HttpError(401, { 'email or password': ['is invalid'] });
  }
  loginLimiter.reset(key);
  res.json({ user: toUser(found, signToken(found)) });
});

usersRouter.get('/user', requireAuth, async (req, res) => {
  const found = await prisma.user.findUnique({ where: { id: req.user!.id } });
  if (!found) throw notFound('user');
  res.json({ user: toUser(found, currentToken(req)) });
});

usersRouter.put('/user', requireAuth, async (req, res) => {
  const { user } = updateSchema.parse(req.body);
  const email = user.email?.toLowerCase();
  await assertUnique(email, user.username, req.user!.id);
  const updated = await prisma.user.update({
    where: { id: req.user!.id },
    data: {
      email,
      username: user.username,
      bio: user.bio,
      image: user.image,
      passwordHash: user.password ? await bcrypt.hash(user.password, 10) : undefined,
    },
  });
  res.json({ user: toUser(updated, signToken(updated)) });
});
