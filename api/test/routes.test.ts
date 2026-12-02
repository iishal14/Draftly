import { prismaMock } from './prisma-mock';
import request from 'supertest';
import bcrypt from 'bcryptjs';
import { createApp } from '../src/app';
import { articleRow, authHeader, bob, userRow } from './helpers';

const app = createApp();

beforeEach(() => jest.clearAllMocks());

describe('health', () => {
  it('GET /api/health is ok', async () => {
    const res = await request(app).get('/api/health');
    expect(res.status).toBe(200);
    expect(res.body.status).toBe('ok');
  });
  it('GET /api/ready reports database down', async () => {
    prismaMock.$queryRaw.mockRejectedValueOnce(new Error('no db'));
    expect((await request(app).get('/api/ready')).status).toBe(503);
  });
  it('unknown routes are 404 JSON', async () => {
    const res = await request(app).get('/api/nope');
    expect(res.status).toBe(404);
    expect(res.body.errors.route).toBeDefined();
  });
});

describe('users', () => {
  const signup = { user: { username: 'alice', email: 'Alice@Example.com', password: 'password123' } };

  it('registers a user and returns a token', async () => {
    prismaMock.user.findUnique.mockResolvedValue(null);
    prismaMock.user.create.mockResolvedValue(userRow());
    const res = await request(app).post('/api/users').send(signup);
    expect(res.status).toBe(201);
    expect(res.body.user.token).toEqual(expect.any(String));
    expect(prismaMock.user.create.mock.calls[0][0].data.email).toBe('alice@example.com');
  });
  it('rejects a duplicate email with 409', async () => {
    prismaMock.user.findUnique.mockResolvedValueOnce(userRow({ id: 99 })).mockResolvedValueOnce(null);
    const res = await request(app).post('/api/users').send(signup);
    expect(res.status).toBe(409);
    expect(res.body.errors.email).toEqual(['has already been taken']);
  });
  it('validates input with 422', async () => {
    const res = await request(app)
      .post('/api/users')
      .send({ user: { username: '', email: 'x', password: '1' } });
    expect(res.status).toBe(422);
  });
  it('logs in with the right password', async () => {
    prismaMock.user.findUnique.mockResolvedValue(userRow({ passwordHash: await bcrypt.hash('password123', 4) }));
    const res = await request(app)
      .post('/api/users/login')
      .send({ user: { email: 'alice@example.com', password: 'password123' } });
    expect(res.status).toBe(200);
    expect(res.body.user.username).toBe('alice');
  });
  it('refuses a wrong password', async () => {
    prismaMock.user.findUnique.mockResolvedValue(userRow({ passwordHash: await bcrypt.hash('password123', 4) }));
    const res = await request(app)
      .post('/api/users/login')
      .send({ user: { email: 'alice@example.com', password: 'wrong-pass' } });
    expect(res.status).toBe(401);
    expect(res.body.errors['email or password']).toEqual(['is invalid']);
  });
  it('locks out repeated failed logins with 429 and Retry-After', async () => {
    const hash = await bcrypt.hash('password123', 4);
    prismaMock.user.findUnique.mockResolvedValue(userRow({ email: 'mallory@example.com', passwordHash: hash }));
    const attempt = (password: string) =>
      request(app)
        .post('/api/users/login')
        .send({ user: { email: 'Mallory@Example.com', password } });
    for (let i = 0; i < 10; i++) expect((await attempt('guess-' + i)).status).toBe(401);
    const locked = await attempt('password123');
    expect(locked.status).toBe(429);
    expect(Number(locked.headers['retry-after'])).toBeGreaterThan(0);
    expect(prismaMock.user.findUnique).toHaveBeenCalledTimes(10); // no DB or bcrypt work while locked
  });
  it('a successful login clears earlier failures', async () => {
    const hash = await bcrypt.hash('password123', 4);
    prismaMock.user.findUnique.mockResolvedValue(userRow({ email: 'trent@example.com', passwordHash: hash }));
    const attempt = (password: string) =>
      request(app)
        .post('/api/users/login')
        .send({ user: { email: 'trent@example.com', password } });
    for (let i = 0; i < 9; i++) await attempt('nope');
    expect((await attempt('password123')).status).toBe(200);
    for (let i = 0; i < 9; i++) expect((await attempt('nope')).status).toBe(401);
  });
  it('GET /api/user needs a token', async () => {
    expect((await request(app).get('/api/user')).status).toBe(401);
    prismaMock.user.findUnique.mockResolvedValue(userRow());
    const res = await request(app).get('/api/user').set('Authorization', authHeader());
    expect(res.status).toBe(200);
    expect(res.body.user.email).toBe('alice@example.com');
  });
});

describe('articles', () => {
  it('lists articles with a count', async () => {
    prismaMock.article.findMany.mockResolvedValue([articleRow()]);
    prismaMock.article.count.mockResolvedValue(1);
    const res = await request(app).get('/api/articles?limit=5');
    expect(res.status).toBe(200);
    expect(res.body.articlesCount).toBe(1);
    expect(res.body.articles[0].slug).toBe('hello-world-abc123');
  });
  it('creates an article for a signed-in user', async () => {
    prismaMock.article.create.mockResolvedValue(articleRow());
    const res = await request(app)
      .post('/api/articles')
      .set('Authorization', authHeader())
      .send({ article: { title: 'Hello world', description: 'First post', body: 'Body text', tagList: ['intro', 'intro'] } });
    expect(res.status).toBe(201);
    expect(prismaMock.article.create.mock.calls[0][0].data.tags.create).toHaveLength(1);
  });
  it('forbids editing an article by another author', async () => {
    prismaMock.article.findUnique.mockResolvedValue(articleRow({ authorId: 1 }));
    const res = await request(app)
      .put('/api/articles/hello-world-abc123')
      .set('Authorization', authHeader(bob))
      .send({ article: { body: 'changed' } });
    expect(res.status).toBe(403);
  });
  it('returns 404 for a missing article', async () => {
    prismaMock.article.findUnique.mockResolvedValue(null);
    expect((await request(app).get('/api/articles/missing')).status).toBe(404);
  });
});

describe('comments and tags', () => {
  it('lists comments for an article', async () => {
    prismaMock.article.findUnique.mockResolvedValue({ id: 10 });
    prismaMock.comment.findMany.mockResolvedValue([
      { id: 1, body: 'Nice', createdAt: new Date(), updatedAt: new Date(), author: { username: 'bob', bio: null, image: null } },
    ]);
    const res = await request(app).get('/api/articles/hello-world-abc123/comments');
    expect(res.status).toBe(200);
    expect(res.body.comments[0].author.username).toBe('bob');
  });
  it('lists tags', async () => {
    prismaMock.tag.findMany.mockResolvedValue([{ name: 'devops' }]);
    expect((await request(app).get('/api/tags')).body).toEqual({ tags: ['devops'] });
  });
});
