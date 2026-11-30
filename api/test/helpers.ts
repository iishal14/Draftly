import { signToken } from '../src/lib/auth';

export const alice = { id: 1, username: 'alice' };
export const bob = { id: 2, username: 'bob' };
export const authHeader = (u = alice) => `Token ${signToken(u)}`;

export function userRow(overrides: Record<string, unknown> = {}) {
  return {
    id: 1,
    email: 'alice@example.com',
    username: 'alice',
    bio: null,
    image: null,
    passwordHash: '',
    createdAt: new Date(),
    ...overrides,
  };
}

export function articleRow(overrides: Record<string, unknown> = {}) {
  const now = new Date('2026-01-01T00:00:00Z');
  return {
    id: 10,
    slug: 'hello-world-abc123',
    title: 'Hello world',
    description: 'First post',
    body: 'Body text',
    authorId: 1,
    createdAt: now,
    updatedAt: now,
    author: { username: 'alice', bio: null, image: null, followers: [] },
    tags: [{ tag: { name: 'intro' } }, { tag: { name: 'devops' } }],
    favorites: [],
    _count: { favorites: 0 },
    ...overrides,
  };
}
