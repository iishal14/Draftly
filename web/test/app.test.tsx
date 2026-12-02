import { render, screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { MemoryRouter } from 'react-router-dom';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import App from '../src/App';
import { AuthProvider } from '../src/lib/auth';
import { articlesPath } from '../src/lib/api';
import { ErrorList, Markdown, Pagination } from '../src/components/common';

const article = {
  slug: 'hello-abc123',
  title: 'Hello Draftly',
  description: 'First post',
  tagList: ['devops'],
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  favorited: false,
  favoritesCount: 2,
  author: { username: 'alice', bio: null, image: null, following: false },
};

function mockFetch(routes: Record<string, unknown>) {
  return vi.fn(async (url: string) => {
    const key = Object.keys(routes).find((k) => url.startsWith(k));
    const body = key ? routes[key] : { errors: { route: ['not found'] } };
    return new Response(JSON.stringify(body), { status: key ? 200 : 404, headers: { 'Content-Type': 'application/json' } });
  });
}

function renderAt(path: string) {
  return render(
    <MemoryRouter initialEntries={[path]}>
      <AuthProvider>
        <App />
      </AuthProvider>
    </MemoryRouter>,
  );
}

beforeEach(() => vi.unstubAllGlobals());

describe('articlesPath', () => {
  it('builds paging and filters', () => {
    expect(articlesPath({ tag: 'go', page: 3 })).toBe('/articles?limit=10&offset=20&tag=go');
    expect(articlesPath({ feed: true })).toBe('/articles/feed?limit=10&offset=0');
  });
});

describe('components', () => {
  it('renders API errors as messages', () => {
    render(<ErrorList errors={{ email: ['has already been taken'] }} />);
    expect(screen.getByRole('alert')).toHaveTextContent('email has already been taken');
  });
  it('sanitises markdown', () => {
    const { container } = render(<Markdown source={'# Title\n\n<script>alert(1)</script>'} />);
    expect(container.querySelector('h1')).toHaveTextContent('Title');
    expect(container.querySelector('script')).toBeNull();
  });
  it('paginates and reports the clicked page', async () => {
    const onPage = vi.fn();
    render(<Pagination total={25} page={1} pageSize={10} onPage={onPage} />);
    await userEvent.click(screen.getByRole('button', { name: '3' }));
    expect(onPage).toHaveBeenCalledWith(3);
  });
});

describe('home page', () => {
  it('shows the global feed and tags for visitors', async () => {
    vi.stubGlobal(
      'fetch',
      mockFetch({ '/api/articles': { articles: [article], articlesCount: 1 }, '/api/tags': { tags: ['devops'] } }),
    );
    renderAt('/');
    expect(await screen.findByText('Hello Draftly')).toBeInTheDocument();
    expect(screen.getByRole('link', { name: 'Sign up' })).toBeInTheDocument();
    await waitFor(() => expect(screen.getByRole('button', { name: 'devops' })).toBeInTheDocument());
  });
});

describe('sign in', () => {
  it('shows the server error on a bad password', async () => {
    vi.stubGlobal(
      'fetch',
      vi.fn(async () => new Response(JSON.stringify({ errors: { 'email or password': ['is invalid'] } }), { status: 401 })),
    );
    renderAt('/login');
    await userEvent.type(screen.getByLabelText('Email'), 'a@b.co');
    await userEvent.type(screen.getByLabelText('Password'), 'nope');
    await userEvent.click(screen.getByRole('button', { name: 'Sign in' }));
    expect(await screen.findByRole('alert')).toHaveTextContent('email or password is invalid');
  });
});

describe('expired session', () => {
  it('signs out and asks to sign in again when the API rejects the stored token', async () => {
    localStorage.setItem('draftly.token', 'stale-token');
    vi.stubGlobal(
      'fetch',
      vi.fn(async () => new Response(JSON.stringify({ errors: { token: ['is missing or invalid'] } }), { status: 401 })),
    );
    renderAt('/settings');
    expect(await screen.findByText('Your session has expired. Please sign in again.')).toBeInTheDocument();
    expect(screen.getByRole('heading', { name: 'Sign in' })).toBeInTheDocument();
    expect(localStorage.getItem('draftly.token')).toBeNull();
  });
});
