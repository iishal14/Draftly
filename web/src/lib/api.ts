export interface Profile {
  username: string;
  bio: string | null;
  image: string | null;
  following: boolean;
}

export interface User {
  email: string;
  username: string;
  bio: string | null;
  image: string | null;
  token: string;
}

export interface Article {
  slug: string;
  title: string;
  description: string;
  body?: string;
  tagList: string[];
  createdAt: string;
  updatedAt: string;
  favorited: boolean;
  favoritesCount: number;
  author: Profile;
}

export interface Comment {
  id: number;
  body: string;
  createdAt: string;
  author: Profile;
}

export type ApiErrors = Record<string, string[]>;

export class ApiError extends Error {
  constructor(
    public status: number,
    public errors: ApiErrors,
  ) {
    super(`API error ${status}`);
  }
}

const TOKEN_KEY = 'draftly.token';

/** Fired on window when the API rejects the stored token (expired, or the secret rotated). */
export const SESSION_EXPIRED_EVENT = 'draftly:session-expired';

export const tokenStore = {
  get: () => localStorage.getItem(TOKEN_KEY),
  set: (token: string | null) => (token ? localStorage.setItem(TOKEN_KEY, token) : localStorage.removeItem(TOKEN_KEY)),
};

async function request<T>(method: string, path: string, body?: unknown): Promise<T> {
  const headers: Record<string, string> = { Accept: 'application/json' };
  if (body !== undefined) headers['Content-Type'] = 'application/json';
  const token = tokenStore.get();
  if (token) headers.Authorization = `Token ${token}`;

  const res = await fetch(`/api${path}`, { method, headers, body: body === undefined ? undefined : JSON.stringify(body) });
  if (res.status === 204) return undefined as T;
  const data = await res.json().catch(() => ({}));
  // A 401 on a request that carried our token means the session is over: drop the
  // token and tell the app, instead of leaving the user "signed in" with every action failing.
  if (res.status === 401 && token) {
    tokenStore.set(null);
    window.dispatchEvent(new Event(SESSION_EXPIRED_EVENT));
  }
  if (!res.ok) throw new ApiError(res.status, data.errors ?? { request: [res.statusText || 'failed'] });
  return data as T;
}

export const PAGE_SIZE = 10;

export type FeedQuery = { tag?: string; author?: string; favorited?: string; page?: number; feed?: boolean };

export function articlesPath(q: FeedQuery): string {
  const params = new URLSearchParams({ limit: String(PAGE_SIZE), offset: String(((q.page ?? 1) - 1) * PAGE_SIZE) });
  if (q.tag) params.set('tag', q.tag);
  if (q.author) params.set('author', q.author);
  if (q.favorited) params.set('favorited', q.favorited);
  return `${q.feed ? '/articles/feed' : '/articles'}?${params}`;
}

export const api = {
  login: (email: string, password: string) => request<{ user: User }>('POST', '/users/login', { user: { email, password } }),
  register: (username: string, email: string, password: string) =>
    request<{ user: User }>('POST', '/users', { user: { username, email, password } }),
  currentUser: () => request<{ user: User }>('GET', '/user'),
  updateUser: (user: Partial<User> & { password?: string }) => request<{ user: User }>('PUT', '/user', { user }),

  profile: (username: string) => request<{ profile: Profile }>('GET', `/profiles/${encodeURIComponent(username)}`),
  follow: (username: string, on: boolean) =>
    request<{ profile: Profile }>(on ? 'POST' : 'DELETE', `/profiles/${encodeURIComponent(username)}/follow`),

  articles: (q: FeedQuery) => request<{ articles: Article[]; articlesCount: number }>('GET', articlesPath(q)),
  article: (slug: string) => request<{ article: Article }>('GET', `/articles/${slug}`),
  createArticle: (a: Pick<Article, 'title' | 'description' | 'body' | 'tagList'>) =>
    request<{ article: Article }>('POST', '/articles', { article: a }),
  updateArticle: (slug: string, a: Partial<Pick<Article, 'title' | 'description' | 'body'>>) =>
    request<{ article: Article }>('PUT', `/articles/${slug}`, { article: a }),
  deleteArticle: (slug: string) => request<void>('DELETE', `/articles/${slug}`),
  favorite: (slug: string, on: boolean) => request<{ article: Article }>(on ? 'POST' : 'DELETE', `/articles/${slug}/favorite`),

  comments: (slug: string) => request<{ comments: Comment[] }>('GET', `/articles/${slug}/comments`),
  addComment: (slug: string, body: string) =>
    request<{ comment: Comment }>('POST', `/articles/${slug}/comments`, { comment: { body } }),
  deleteComment: (slug: string, id: number) => request<void>('DELETE', `/articles/${slug}/comments/${id}`),

  tags: () => request<{ tags: string[] }>('GET', '/tags'),
};

export function formatDate(iso: string): string {
  return new Date(iso).toLocaleDateString('en-GB', { day: 'numeric', month: 'short', year: 'numeric' });
}
