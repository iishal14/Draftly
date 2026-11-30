import { useEffect, useState } from 'react';
import { ArticleList } from '../components/ArticleList';
import { api } from '../lib/api';
import { useAuth } from '../lib/auth';

type Tab = { kind: 'feed' } | { kind: 'global' } | { kind: 'tag'; tag: string };

export default function Home() {
  const { user } = useAuth();
  const [tab, setTab] = useState<Tab>(user ? { kind: 'feed' } : { kind: 'global' });
  const [tags, setTags] = useState<string[] | null>(null);

  useEffect(() => {
    api
      .tags()
      .then((r) => setTags(r.tags))
      .catch(() => setTags([]));
  }, []);

  const query = tab.kind === 'feed' ? { feed: true } : tab.kind === 'tag' ? { tag: tab.tag } : {};

  return (
    <div className="home-page">
      {!user && (
        <section className="banner">
          <div className="container">
            <h1>Draftly</h1>
            <p>A place to write, share and argue about ideas.</p>
          </div>
        </section>
      )}
      <div className="container layout">
        <main>
          <div className="feed-toggle" role="tablist">
            {user && (
              <button role="tab" aria-selected={tab.kind === 'feed'} onClick={() => setTab({ kind: 'feed' })}>
                Your feed
              </button>
            )}
            <button role="tab" aria-selected={tab.kind === 'global'} onClick={() => setTab({ kind: 'global' })}>
              Global feed
            </button>
            {tab.kind === 'tag' && (
              <button role="tab" aria-selected>
                # {tab.tag}
              </button>
            )}
          </div>
          <ArticleList query={query} />
        </main>
        <aside className="sidebar">
          <h3>Popular tags</h3>
          {tags === null ? (
            <p className="muted">Loading tags…</p>
          ) : tags.length === 0 ? (
            <p className="muted">No tags yet.</p>
          ) : (
            <div className="tag-cloud">
              {tags.map((t) => (
                <button key={t} className="tag" onClick={() => setTab({ kind: 'tag', tag: t })}>
                  {t}
                </button>
              ))}
            </div>
          )}
        </aside>
      </div>
    </div>
  );
}
