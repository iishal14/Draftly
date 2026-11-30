// Generates draftly.postman_collection.json: an end-to-end walk through every
// RealWorld endpoint. Run:  node tests/api/build-collection.mjs
// The collection is executed by scripts/smoke-test.sh with Newman.
import { writeFileSync } from 'node:fs';

const json = { key: 'Content-Type', value: 'application/json' };
const auth = { key: 'Authorization', value: 'Token {{token}}' };

function req(name, method, path, { body, authed = false, tests = [] } = {}) {
  return {
    name,
    event: [{ listen: 'test', script: { type: 'text/javascript', exec: tests } }],
    request: {
      method,
      header: [json, ...(authed ? [auth] : [])],
      url: `{{APIURL}}${path}`,
      ...(body ? { body: { mode: 'raw', raw: JSON.stringify(body, null, 2) } } : {}),
    },
  };
}

const status = (code) => `pm.test('status ${code}', () => pm.response.to.have.status(${code}));`;
const has = (expr, label = expr) => `pm.test('${label.replace(/'/g, '')}', () => pm.expect(${expr}).to.be.ok);`;
const body = 'const r = pm.response.json();';

const user = { username: '{{USERNAME}}', email: '{{EMAIL}}', password: '{{PASSWORD}}' };

const items = [
  req('Health', 'GET', '/health', { tests: [status(200), body, has("r.status === 'ok'")] }),
  req('Ready (database reachable)', 'GET', '/ready', { tests: [status(200), body, has("r.database === 'up'")] }),
  req('Register', 'POST', '/users', {
    body: { user },
    tests: [status(201), body, has('r.user.token'), has("r.user.email === pm.variables.get('EMAIL')"), "pm.collectionVariables.set('token', r.user.token);"],
  }),
  req('Register duplicate is rejected', 'POST', '/users', { body: { user }, tests: [status(409), body, has('r.errors.email || r.errors.username')] }),
  req('Login', 'POST', '/users/login', {
    body: { user: { email: '{{EMAIL}}', password: '{{PASSWORD}}' } },
    tests: [status(200), body, has('r.user.token'), "pm.collectionVariables.set('token', r.user.token);"],
  }),
  req('Login with wrong password', 'POST', '/users/login', {
    body: { user: { email: '{{EMAIL}}', password: 'definitely-wrong' } },
    tests: [status(401), body, has("r.errors['email or password']")],
  }),
  req('Current user', 'GET', '/user', { authed: true, tests: [status(200), body, has("r.user.username === pm.variables.get('USERNAME')")] }),
  req('Current user without token', 'GET', '/user', { tests: [status(401)] }),
  req('Update user', 'PUT', '/user', {
    authed: true,
    body: { user: { bio: 'Smoke test bio' } },
    tests: [status(200), body, has("r.user.bio === 'Smoke test bio'"), "pm.collectionVariables.set('token', r.user.token);"],
  }),
  req('Create article', 'POST', '/articles', {
    authed: true,
    body: { article: { title: 'Smoke test {{$timestamp}}', description: 'Created by Newman', body: '# Hello\n\nFrom the pipeline.', tagList: ['smoke', 'draftly'] } },
    tests: [status(201), body, has('r.article.slug'), has("r.article.tagList.includes('smoke')"), "pm.collectionVariables.set('slug', r.article.slug);"],
  }),
  req('Get article', 'GET', '/articles/{{slug}}', { tests: [status(200), body, has("r.article.body.includes('Hello')")] }),
  req('List articles', 'GET', '/articles?limit=5', { tests: [status(200), body, has('Array.isArray(r.articles)'), has("typeof r.articlesCount === 'number'")] }),
  req('Filter by tag', 'GET', '/articles?tag=smoke', { tests: [status(200), body, has("r.articles.every(a => a.tagList.includes('smoke'))")] }),
  req('Filter by author', 'GET', '/articles?author={{USERNAME}}', { tests: [status(200), body, has('r.articlesCount >= 1')] }),
  req('Update article', 'PUT', '/articles/{{slug}}', {
    authed: true,
    body: { article: { body: 'Updated body' } },
    tests: [status(200), body, has("r.article.body === 'Updated body'")],
  }),
  req('Favourite article', 'POST', '/articles/{{slug}}/favorite', { authed: true, tests: [status(200), body, has('r.article.favorited'), has('r.article.favoritesCount === 1')] }),
  req('Filter by favourited', 'GET', '/articles?favorited={{USERNAME}}', { tests: [status(200), body, has('r.articlesCount >= 1')] }),
  req('Unfavourite article', 'DELETE', '/articles/{{slug}}/favorite', { authed: true, tests: [status(200), body, has('!r.article.favorited')] }),
  req('Add comment', 'POST', '/articles/{{slug}}/comments', {
    authed: true,
    body: { comment: { body: 'Smoke test comment' } },
    tests: [status(201), body, has('r.comment.id'), "pm.collectionVariables.set('commentId', r.comment.id);"],
  }),
  req('List comments', 'GET', '/articles/{{slug}}/comments', { tests: [status(200), body, has('r.comments.length >= 1')] }),
  req('Delete comment', 'DELETE', '/articles/{{slug}}/comments/{{commentId}}', { authed: true, tests: [status(204)] }),
  req('Profile', 'GET', '/profiles/{{USERNAME}}', { tests: [status(200), body, has("r.profile.username === pm.variables.get('USERNAME')")] }),
  req('Follow (self is a no-op)', 'POST', '/profiles/{{USERNAME}}/follow', { authed: true, tests: [status(200)] }),
  req('Unfollow', 'DELETE', '/profiles/{{USERNAME}}/follow', { authed: true, tests: [status(200), body, has('!r.profile.following')] }),
  req('Feed', 'GET', '/articles/feed', { authed: true, tests: [status(200), body, has('Array.isArray(r.articles)')] }),
  req('Tags', 'GET', '/tags', { tests: [status(200), body, has('Array.isArray(r.tags)')] }),
  req('Delete article', 'DELETE', '/articles/{{slug}}', { authed: true, tests: [status(204)] }),
  req('Deleted article is gone', 'GET', '/articles/{{slug}}', { tests: [status(404)] }),
];

const collection = {
  info: {
    name: 'Draftly API smoke test',
    description: 'Walks every RealWorld endpoint against a live Draftly deployment.',
    schema: 'https://schema.getpostman.com/json/collection/v2.1.0/collection.json',
  },
  event: [
    {
      listen: 'prerequest',
      script: {
        type: 'text/javascript',
        exec: [
          "if (!pm.collectionVariables.get('USERNAME')) {",
          "  const id = Date.now().toString(36) + Math.floor(Math.random() * 1e4);",
          "  pm.collectionVariables.set('USERNAME', 'smoke' + id);",
          "  pm.collectionVariables.set('EMAIL', 'smoke' + id + '@example.com');",
          "  pm.collectionVariables.set('PASSWORD', 'smoke-' + id + '-pass');",
          '}',
        ],
      },
    },
  ],
  variable: [
    { key: 'APIURL', value: 'http://localhost:8080/api' },
    { key: 'USERNAME', value: '' },
    { key: 'EMAIL', value: '' },
    { key: 'PASSWORD', value: '' },
    { key: 'token', value: '' },
    { key: 'slug', value: '' },
    { key: 'commentId', value: '' },
  ],
  item: items,
};

writeFileSync(new URL('./draftly.postman_collection.json', import.meta.url), JSON.stringify(collection, null, 2) + '\n');
console.log(`wrote ${items.length} requests`);
