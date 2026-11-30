import { Prisma } from '@prisma/client';

export function profileInclude(viewerId?: number) {
  return {
    followers: viewerId ? { where: { followerId: viewerId }, select: { followerId: true } } : false,
  } satisfies Prisma.UserInclude;
}

export function articleInclude(viewerId?: number) {
  return {
    author: { include: profileInclude(viewerId) },
    tags: { include: { tag: true } },
    favorites: viewerId ? { where: { userId: viewerId }, select: { userId: true } } : false,
    _count: { select: { favorites: true } },
  } satisfies Prisma.ArticleInclude;
}

type UserWithFollow = { username: string; bio: string | null; image: string | null; followers?: unknown[] };

export function toProfile(user: UserWithFollow) {
  return {
    username: user.username,
    bio: user.bio,
    image: user.image,
    following: Array.isArray(user.followers) && user.followers.length > 0,
  };
}

type ArticleRow = {
  slug: string;
  title: string;
  description: string;
  body: string;
  createdAt: Date;
  updatedAt: Date;
  author: UserWithFollow;
  tags: { tag: { name: string } }[];
  favorites?: unknown[];
  _count: { favorites: number };
};

export function toArticle(a: ArticleRow, { withBody = true } = {}) {
  return {
    slug: a.slug,
    title: a.title,
    description: a.description,
    ...(withBody ? { body: a.body } : {}),
    tagList: a.tags.map((t) => t.tag.name).sort(),
    createdAt: a.createdAt.toISOString(),
    updatedAt: a.updatedAt.toISOString(),
    favorited: Array.isArray(a.favorites) && a.favorites.length > 0,
    favoritesCount: a._count.favorites,
    author: toProfile(a.author),
  };
}

type CommentRow = { id: number; body: string; createdAt: Date; updatedAt: Date; author: UserWithFollow };

export function toComment(c: CommentRow) {
  return {
    id: c.id,
    body: c.body,
    createdAt: c.createdAt.toISOString(),
    updatedAt: c.updatedAt.toISOString(),
    author: toProfile(c.author),
  };
}

export function toUser(u: { email: string; username: string; bio: string | null; image: string | null }, token: string) {
  return { email: u.email, username: u.username, bio: u.bio, image: u.image, token };
}
