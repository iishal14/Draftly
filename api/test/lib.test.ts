import { slugify, uniqueSlug } from '../src/lib/slug';
import { extractToken, signToken, verifyToken } from '../src/lib/auth';
import { toArticle, toProfile } from '../src/lib/serializers';
import { listFilter, paging } from '../src/routes/articles';
import { articleRow } from './helpers';

describe('slugify', () => {
  it('lower-cases and hyphenates', () => expect(slugify('Hello, World!  Again')).toBe('hello-world-again'));
  it('strips accents', () => expect(slugify('Café Déjà vu')).toBe('cafe-deja-vu'));
  it('falls back for symbol-only titles', () => expect(slugify('!!!')).toBe('article'));
  it('adds a random suffix', () => {
    expect(uniqueSlug('Same title')).toMatch(/^same-title-[0-9a-f]{6}$/);
    expect(uniqueSlug('Same title')).not.toBe(uniqueSlug('Same title'));
  });
});

describe('auth tokens', () => {
  it('round-trips a signed token', () => {
    expect(verifyToken(signToken({ id: 7, username: 'zoe' }))).toEqual({ id: 7, username: 'zoe' });
  });
  it('rejects a tampered token', () => {
    expect(verifyToken(signToken({ id: 7, username: 'zoe' }) + 'x')).toBeNull();
  });
  it('accepts Token and Bearer schemes only', () => {
    expect(extractToken('Token abc')).toBe('abc');
    expect(extractToken('Bearer abc')).toBe('abc');
    expect(extractToken('Basic abc')).toBeNull();
    expect(extractToken(undefined)).toBeNull();
  });
});

describe('serializers', () => {
  it('marks following when the viewer follows', () => {
    expect(toProfile({ username: 'a', bio: null, image: null, followers: [{}] }).following).toBe(true);
    expect(toProfile({ username: 'a', bio: null, image: null }).following).toBe(false);
  });
  it('sorts tags and hides body in lists', () => {
    const out = toArticle(articleRow(), { withBody: false });
    expect(out.tagList).toEqual(['devops', 'intro']);
    expect(out).not.toHaveProperty('body');
    expect(out.createdAt).toBe('2026-01-01T00:00:00.000Z');
  });
});

describe('article query helpers', () => {
  it('clamps paging', () => {
    expect(paging({})).toEqual({ take: 20, skip: 0 });
    expect(paging({ limit: '500', offset: '-3' })).toEqual({ take: 100, skip: 0 });
  });
  it('builds filters from query params', () => {
    expect(listFilter({ tag: 'go', author: 'bob', favorited: 'amy' })).toEqual({
      tags: { some: { tag: { name: 'go' } } },
      author: { username: 'bob' },
      favorites: { some: { user: { username: 'amy' } } },
    });
  });
});
