import { Router } from 'express';
import { z } from 'zod';
import { prisma } from '../lib/db';
import { optionalAuth, requireAuth } from '../lib/auth';
import { forbidden, notFound } from '../lib/errors';
import { profileInclude, toComment } from '../lib/serializers';

export const commentsRouter = Router();

const createSchema = z.object({ comment: z.object({ body: z.string().trim().min(1, "can't be blank").max(5000) }) });

async function articleId(slug: string) {
  const article = await prisma.article.findUnique({ where: { slug }, select: { id: true } });
  if (!article) throw notFound('article');
  return article.id;
}

commentsRouter.get('/articles/:slug/comments', optionalAuth, async (req, res) => {
  const id = await articleId(String(req.params.slug));
  const rows = await prisma.comment.findMany({
    where: { articleId: id },
    include: { author: { include: profileInclude(req.user?.id) } },
    orderBy: { createdAt: 'desc' },
  });
  res.json({ comments: rows.map(toComment) });
});

commentsRouter.post('/articles/:slug/comments', requireAuth, async (req, res) => {
  const { comment } = createSchema.parse(req.body);
  const id = await articleId(String(req.params.slug));
  const created = await prisma.comment.create({
    data: { body: comment.body, articleId: id, authorId: req.user!.id },
    include: { author: { include: profileInclude(req.user!.id) } },
  });
  res.status(201).json({ comment: toComment(created) });
});

commentsRouter.delete('/articles/:slug/comments/:id', requireAuth, async (req, res) => {
  const id = await articleId(String(req.params.slug));
  const comment = await prisma.comment.findFirst({ where: { id: Number(req.params.id) || 0, articleId: id } });
  if (!comment) throw notFound('comment');
  if (comment.authorId !== req.user!.id) throw forbidden('comment');
  await prisma.comment.delete({ where: { id: comment.id } });
  res.status(204).end();
});
