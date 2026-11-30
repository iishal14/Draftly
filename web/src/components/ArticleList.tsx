import { useEffect, useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { api, PAGE_SIZE, type Article, type FeedQuery } from '../lib/api';
import { useAuth } from '../lib/auth';
import { AuthorLine, Pagination, TagList } from './common';

export function FavoriteButton({
  article,
  onChange,
  compact = false,
}: {
  article: Article;
  onChange: (a: Article) => void;
  compact?: boolean;
}) {
  const { user } = useAuth();
  const navigate = useNavigate();
  const [busy, setBusy] = useState(false);

  async function toggle() {
    if (!user) return navigate('/login');
    setBusy(true);
    try {
      onChange((await api.favorite(article.slug, !article.favorited)).article);
    } finally {
      setBusy(false);
    }
  }

  return (
    <button
      type="button"
      className={`btn btn-sm ${article.favorited ? 'btn-primary' : 'btn-outline-primary'}`}
      onClick={toggle}
      disabled={busy}
      aria-pressed={article.favorited}
    >
      ♥ {compact ? article.favoritesCount : `${article.favorited ? 'Unfavourite' : 'Favourite'} (${article.favoritesCount})`}
    </button>
  );
}

export function ArticlePreview({ article, onChange }: { article: Article; onChange: (a: Article) => void }) {
  return (
    <article className="article-preview">
      <div className="article-meta">
        <AuthorLine author={article.author} date={article.createdAt} />
        <FavoriteButton article={article} onChange={onChange} compact />
      </div>
      <Link to={`/article/${article.slug}`} className="preview-link">
        <h2>{article.title}</h2>
        <p>{article.description}</p>
        <div className="preview-footer">
          <span>Read more…</span>
          <TagList tags={article.tagList} />
        </div>
      </Link>
    </article>
  );
}

type Loaded = { page: number; articles: Article[]; count: number; error: boolean };

/** Remounted (via `key`) whenever the query changes, so the page resets to 1. */
function ArticleListInner({ query }: { query: Omit<FeedQuery, 'page'> }) {
  const [page, setPage] = useState(1);
  const [loaded, setLoaded] = useState<Loaded | null>(null);

  useEffect(() => {
    let live = true;
    api
      .articles({ ...query, page })
      .then((r) => live && setLoaded({ page, articles: r.articles, count: r.articlesCount, error: false }))
      .catch(() => live && setLoaded({ page, articles: [], count: 0, error: true }));
    return () => {
      live = false;
    };
    // query is stable for the lifetime of this component (see key in ArticleList)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [page]);

  if (!loaded || loaded.page !== page) return <p className="muted">Loading articles…</p>;
  if (loaded.error) return <p className="muted">Could not load articles. Try again in a moment.</p>;
  if (loaded.articles.length === 0) return <p className="muted">No articles are here… yet.</p>;

  const replace = (a: Article) => setLoaded({ ...loaded, articles: loaded.articles.map((x) => (x.slug === a.slug ? a : x)) });

  return (
    <>
      {loaded.articles.map((a) => (
        <ArticlePreview key={a.slug} article={a} onChange={replace} />
      ))}
      <Pagination total={loaded.count} page={page} pageSize={PAGE_SIZE} onPage={setPage} />
    </>
  );
}

export function ArticleList({ query }: { query: Omit<FeedQuery, 'page'> }) {
  return <ArticleListInner key={JSON.stringify(query)} query={query} />;
}
