import { Router } from 'express';
import { Prisma } from '@prisma/client';
import { z } from 'zod';
import { prisma } from '../lib/db';
import { optionalAuth, requireAuth } from '../lib/auth';
import { forbidden, notFound } from '../lib/errors';
import { uniqueSlug } from '../lib/slug';
import { articleInclude, toArticle } from '../lib/serializers';

export const articlesRouter = Router();

const nonEmpty = z.string().trim().min(1, "can't be blank");
const createSchema = z.object({
  article: z.object({
    title: nonEmpty.max(200),
    description: nonEmpty.max(500),
    body: nonEmpty,
    tagList: z.array(z.string().trim().min(1).max(40)).max(10).optional(),
  }),
});
const updateSchema = z.object({
  article: z.object({
    title: nonEmpty.max(200).optional(),
    description: nonEmpty.max(500).optional(),
    body: nonEmpty.optional(),
  }),
});

export function paging(query: Record<string, unknown>) {
  const limit = Math.min(Math.max(Number(query.limit ?? 20) || 20, 1), 100);
  const offset = Math.max(Number(query.offset ?? 0) || 0, 0);
  return { take: limit, skip: offset };
}

export function listFilter(query: Record<string, unknown>): Prisma.ArticleWhereInput {
  const where: Prisma.ArticleWhereInput = {};
  if (typeof query.tag === 'string') where.tags = { some: { tag: { name: query.tag } } };
  if (typeof query.author === 'string') where.author = { username: query.author };
  if (typeof query.favorited === 'string') where.favorites = { some: { user: { username: query.favorited } } };
  return where;
}

async function list(where: Prisma.ArticleWhereInput, query: Record<string, unknown>, viewerId?: number) {
  const [rows, articlesCount] = await prisma.$transaction([
    prisma.article.findMany({
      where,
      include: articleInclude(viewerId),
      orderBy: { createdAt: 'desc' },
      ...paging(query),
    }),
    prisma.article.count({ where }),
  ]);
  return { articles: rows.map((a) => toArticle(a, { withBody: false })), articlesCount };
}

async function loadArticle(slug: string, viewerId?: number) {
  const article = await prisma.article.findUnique({ where: { slug }, include: articleInclude(viewerId) });
  if (!article) throw notFound('article');
  return article;
}

function tagConnect(tagList: string[] = []) {
  return [...new Set(tagList)].map((name) => ({
    tag: { connectOrCreate: { where: { name }, create: { name } } },
  }));
}

articlesRouter.get('/articles', optionalAuth, async (req, res) => {
  res.json(await list(listFilter(req.query), req.query, req.user?.id));
});

articlesRouter.get('/articles/feed', requireAuth, async (req, res) => {
  const where = { author: { followers: { some: { followerId: req.user!.id } } } };
  res.json(await list(where, req.query, req.user!.id));
});

articlesRouter.get('/articles/:slug', optionalAuth, async (req, res) => {
  res.json({ article: toArticle(await loadArticle(String(req.params.slug), req.user?.id)) });
});

articlesRouter.post('/articles', requireAuth, async (req, res) => {
  const { article } = createSchema.parse(req.body);
  const created = await prisma.article.create({
    data: {
      slug: uniqueSlug(article.title),
      title: article.title,
      description: article.description,
      body: article.body,
      authorId: req.user!.id,
      tags: { create: tagConnect(article.tagList) },
    },
    include: articleInclude(req.user!.id),
  });
  res.status(201).json({ article: toArticle(created) });
});

articlesRouter.put('/articles/:slug', requireAuth, async (req, res) => {
  const { article } = updateSchema.parse(req.body);
  const existing = await loadArticle(String(req.params.slug));
  if (existing.authorId !== req.user!.id) throw forbidden('article');
  const updated = await prisma.article.update({
    where: { id: existing.id },
    data: {
      ...article,
      slug: article.title && article.title !== existing.title ? uniqueSlug(article.title) : undefined,
    },
    include: articleInclude(req.user!.id),
  });
  res.json({ article: toArticle(updated) });
});

articlesRouter.delete('/articles/:slug', requireAuth, async (req, res) => {
  const existing = await loadArticle(String(req.params.slug));
  if (existing.authorId !== req.user!.id) throw forbidden('article');
  await prisma.article.delete({ where: { id: existing.id } });
  res.status(204).end();
});

articlesRouter.post('/articles/:slug/favorite', requireAuth, async (req, res) => {
  const existing = await loadArticle(String(req.params.slug));
  const userId = req.user!.id;
  await prisma.favorite.upsert({
    where: { userId_articleId: { userId, articleId: existing.id } },
    create: { userId, articleId: existing.id },
    update: {},
  });
  res.json({ article: toArticle(await loadArticle(existing.slug, userId)) });
});

articlesRouter.delete('/articles/:slug/favorite', requireAuth, async (req, res) => {
  const existing = await loadArticle(String(req.params.slug));
  const userId = req.user!.id;
  await prisma.favorite.deleteMany({ where: { userId, articleId: existing.id } });
  res.json({ article: toArticle(await loadArticle(existing.slug, userId)) });
});
