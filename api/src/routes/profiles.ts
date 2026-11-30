import { Router } from 'express';
import { prisma } from '../lib/db';
import { optionalAuth, requireAuth } from '../lib/auth';
import { notFound } from '../lib/errors';
import { profileInclude, toProfile } from '../lib/serializers';

export const profilesRouter = Router();

async function loadProfile(username: string, viewerId?: number) {
  const user = await prisma.user.findUnique({ where: { username }, include: profileInclude(viewerId) });
  if (!user) throw notFound('profile');
  return user;
}

profilesRouter.get('/profiles/:username', optionalAuth, async (req, res) => {
  const user = await loadProfile(String(req.params.username), req.user?.id);
  res.json({ profile: toProfile(user) });
});

profilesRouter.post('/profiles/:username/follow', requireAuth, async (req, res) => {
  const target = await loadProfile(String(req.params.username));
  const me = req.user!.id;
  if (target.id !== me) {
    await prisma.follow.upsert({
      where: { followerId_followingId: { followerId: me, followingId: target.id } },
      create: { followerId: me, followingId: target.id },
      update: {},
    });
  }
  res.json({ profile: toProfile(await loadProfile(target.username, me)) });
});

profilesRouter.delete('/profiles/:username/follow', requireAuth, async (req, res) => {
  const target = await loadProfile(String(req.params.username));
  const me = req.user!.id;
  await prisma.follow.deleteMany({ where: { followerId: me, followingId: target.id } });
  res.json({ profile: toProfile(await loadProfile(target.username, me)) });
});
