import { Router } from 'express';
import { prisma } from '../lib/db';

export const tagsRouter = Router();

tagsRouter.get('/tags', async (_req, res) => {
  const tags = await prisma.tag.findMany({
    where: { articles: { some: {} } },
    orderBy: { articles: { _count: 'desc' } },
    take: 30,
    select: { name: true },
  });
  res.json({ tags: tags.map((t) => t.name) });
});
