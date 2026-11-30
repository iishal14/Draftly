import { useEffect, useState, type FormEvent } from 'react';
import { Link, useNavigate, useParams } from 'react-router-dom';
import { api, ApiError, type ApiErrors, type Article, type Comment, type Profile } from '../lib/api';
import { useAuth } from '../lib/auth';
import { FavoriteButton } from '../components/ArticleList';
import { AuthorLine, Avatar, ErrorList, Markdown, TagList } from '../components/common';
import { formatDate } from '../lib/api';

export function FollowButton({ profile, onChange }: { profile: Profile; onChange: (p: Profile) => void }) {
  const { user } = useAuth();
  const navigate = useNavigate();
  if (user?.username === profile.username) return null;
  const toggle = async () => {
    if (!user) return navigate('/login');
    onChange((await api.follow(profile.username, !profile.following)).profile);
  };
  return (
    <button
      type="button"
      className={`btn btn-sm ${profile.following ? 'btn-secondary' : 'btn-outline-secondary'}`}
      onClick={toggle}
    >
      {profile.following ? 'Unfollow' : 'Follow'} {profile.username}
    </button>
  );
}

function ArticleActions({ article, setArticle }: { article: Article; setArticle: (a: Article) => void }) {
  const { user } = useAuth();
  const navigate = useNavigate();
  if (user?.username === article.author.username) {
    const remove = async () => {
      if (!window.confirm('Delete this article?')) return;
      await api.deleteArticle(article.slug);
      navigate('/');
    };
    return (
      <div className="actions">
        <Link className="btn btn-sm btn-outline-secondary" to={`/editor/${article.slug}`}>
          Edit article
        </Link>
        <button type="button" className="btn btn-sm btn-outline-danger" onClick={remove}>
          Delete article
        </button>
      </div>
    );
  }
  return (
    <div className="actions">
      <FollowButton profile={article.author} onChange={(author) => setArticle({ ...article, author })} />
      <FavoriteButton article={article} onChange={setArticle} />
    </div>
  );
}

function Comments({ slug }: { slug: string }) {
  const { user } = useAuth();
  const [comments, setComments] = useState<Comment[]>([]);
  const [body, setBody] = useState('');
  const [errors, setErrors] = useState<ApiErrors | null>(null);

  useEffect(() => {
    api
      .comments(slug)
      .then((r) => setComments(r.comments))
      .catch(() => setComments([]));
  }, [slug]);

  async function submit(e: FormEvent) {
    e.preventDefault();
    try {
      const { comment } = await api.addComment(slug, body);
      setComments([comment, ...comments]);
      setBody('');
      setErrors(null);
    } catch (err) {
      setErrors(err instanceof ApiError ? err.errors : { comment: ['could not be posted'] });
    }
  }

  async function remove(id: number) {
    await api.deleteComment(slug, id);
    setComments(comments.filter((c) => c.id !== id));
  }

  return (
    <section className="comments">
      <h3>Comments</h3>
      {user ? (
        <form className="comment-form" onSubmit={submit}>
          <ErrorList errors={errors} />
          <textarea placeholder="Write a comment…" rows={3} value={body} onChange={(e) => setBody(e.target.value)} required />
          <div className="comment-form-footer">
            <Avatar profile={user} size={28} />
            <button className="btn btn-sm btn-primary">Post comment</button>
          </div>
        </form>
      ) : (
        <p>
          <Link to="/login">Sign in</Link> or <Link to="/register">sign up</Link> to add comments.
        </p>
      )}
      {comments.map((c) => (
        <div key={c.id} className="comment">
          <p>{c.body}</p>
          <div className="comment-footer">
            <Link to={`/profile/${c.author.username}`} className="author-name">
              <Avatar profile={c.author} size={22} /> {c.author.username}
            </Link>
            <span className="date">{formatDate(c.createdAt)}</span>
            {user?.username === c.author.username && (
              <button type="button" className="link-button" onClick={() => remove(c.id)} aria-label="Delete comment">
                Delete
              </button>
            )}
          </div>
        </div>
      ))}
    </section>
  );
}

export default function ArticlePage() {
  const { slug = '' } = useParams();
  return <ArticleView key={slug} slug={slug} />;
}

function ArticleView({ slug }: { slug: string }) {
  const [article, setArticle] = useState<Article | null>(null);
  const [missing, setMissing] = useState(false);

  useEffect(() => {
    api
      .article(slug)
      .then((r) => setArticle(r.article))
      .catch(() => setMissing(true));
  }, [slug]);

  if (missing)
    return (
      <div className="container">
        <p className="muted">Article not found.</p>
      </div>
    );
  if (!article)
    return (
      <div className="container">
        <p className="muted">Loading…</p>
      </div>
    );

  return (
    <div className="article-page">
      <section className="banner dark">
        <div className="container">
          <h1>{article.title}</h1>
          <div className="article-meta">
            <AuthorLine author={article.author} date={article.createdAt} />
            <ArticleActions article={article} setArticle={setArticle} />
          </div>
        </div>
      </section>
      <div className="container">
        <Markdown source={article.body ?? ''} />
        <TagList tags={article.tagList} />
        <hr />
        <Comments slug={article.slug} />
      </div>
    </div>
  );
}
