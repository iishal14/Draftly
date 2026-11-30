// k6 load test: the "everyone publishes before the deadline" rush.
//
//   k6 run loadtest/rush.js
//   k6 run -e BASE_URL=http://<alb-dns> loadtest/rush.js
//
// Ramps to 120 virtual users reading the feed, opening articles and posting
// comments. On two t3.small instances this pushes average CPU past the 50%
// target-tracking threshold, so the Auto Scaling group scales out; when the
// test stops, it scales back in after the cooldown.
import http from 'k6/http';
import { check, group, sleep } from 'k6';

const BASE = (__ENV.BASE_URL || 'http://draftly-alb-2132068603.ap-south-1.elb.amazonaws.com').replace(/\/$/, '');
const API = `${BASE}/api`;
const JSON_HEADERS = { 'Content-Type': 'application/json' };

export const options = {
  scenarios: {
    rush: {
      executor: 'ramping-vus',
      startVUs: 0,
      stages: [
        { duration: '2m', target: 40 },
        { duration: '3m', target: 120 },
        { duration: '8m', target: 120 },
        { duration: '2m', target: 0 },
      ],
      gracefulRampDown: '30s',
    },
  },
  thresholds: {
    http_req_failed: ['rate<0.02'], // same 2% line as the HighErrorRate alarm
    http_req_duration: ['p(95)<800'],
  },
};

// One author per run publishes a handful of articles for everyone to read.
export function setup() {
  const id = `${Date.now().toString(36)}${Math.floor(Math.random() * 1e4)}`;
  const user = { username: `rush${id}`, email: `rush${id}@example.com`, password: `rush-${id}-password` };
  const res = http.post(`${API}/users`, JSON.stringify({ user }), { headers: JSON_HEADERS });
  check(res, { 'author registered': (r) => r.status === 201 });
  const token = res.json('user.token');
  const auth = { headers: { ...JSON_HEADERS, Authorization: `Token ${token}` } };
  const slugs = [];
  for (let i = 0; i < 5; i++) {
    const body = {
      article: {
        title: `Deadline post ${i} ${id}`,
        description: 'Load test article',
        body: '## Rush hour\n\n'.concat('Lorem ipsum dolor sit amet. '.repeat(40)),
        tagList: ['loadtest', `batch${i % 2}`],
      },
    };
    const a = http.post(`${API}/articles`, JSON.stringify(body), auth);
    if (a.status === 201) slugs.push(a.json('article.slug'));
  }
  return { token, slugs };
}

export default function (data) {
  const auth = { headers: { ...JSON_HEADERS, Authorization: `Token ${data.token}` } };

  group('browse', () => {
    const feed = http.get(`${API}/articles?limit=10&offset=0`);
    check(feed, { 'feed 200': (r) => r.status === 200 });
    http.get(`${API}/tags`);
    http.get(`${BASE}/`);
  });

  const slug = data.slugs[Math.floor(Math.random() * data.slugs.length)];
  if (slug) {
    group('read article', () => {
      check(http.get(`${API}/articles/${slug}`), { 'article 200': (r) => r.status === 200 });
      http.get(`${API}/articles/${slug}/comments`);
    });
    if (Math.random() < 0.15) {
      group('comment', () => {
        const res = http.post(`${API}/articles/${slug}/comments`, JSON.stringify({ comment: { body: 'Great read!' } }), auth);
        check(res, { 'comment 201': (r) => r.status === 201 });
      });
    }
  }

  sleep(Math.random() * 2 + 0.5);
}

export function teardown(data) {
  const auth = { headers: { Authorization: `Token ${data.token}` } };
  for (const slug of data.slugs) http.del(`${API}/articles/${slug}`, null, auth);
}
