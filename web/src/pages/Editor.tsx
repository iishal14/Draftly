import { useEffect, useState, type FormEvent, type KeyboardEvent } from 'react';
import { useNavigate, useParams } from 'react-router-dom';
import { api, ApiError, type ApiErrors } from '../lib/api';
import { ErrorList } from '../components/common';

export default function Editor() {
  const { slug } = useParams();
  const navigate = useNavigate();
  const [form, setForm] = useState({ title: '', description: '', body: '' });
  const [tags, setTags] = useState<string[]>([]);
  const [tagInput, setTagInput] = useState('');
  const [errors, setErrors] = useState<ApiErrors | null>(null);
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    if (!slug) return;
    api.article(slug).then(({ article }) => {
      setForm({ title: article.title, description: article.description, body: article.body ?? '' });
      setTags(article.tagList);
    });
  }, [slug]);

  function addTag(e: KeyboardEvent<HTMLInputElement>) {
    if (e.key !== 'Enter') return;
    e.preventDefault();
    const t = tagInput.trim();
    if (t && !tags.includes(t)) setTags([...tags, t]);
    setTagInput('');
  }

  async function submit(e: FormEvent) {
    e.preventDefault();
    setBusy(true);
    try {
      const { article } = slug ? await api.updateArticle(slug, form) : await api.createArticle({ ...form, tagList: tags });
      navigate(`/article/${article.slug}`);
    } catch (err) {
      setErrors(err instanceof ApiError ? err.errors : { article: ['could not be saved'] });
    } finally {
      setBusy(false);
    }
  }

  const set = (k: keyof typeof form) => (e: React.ChangeEvent<HTMLInputElement | HTMLTextAreaElement>) =>
    setForm({ ...form, [k]: e.target.value });

  return (
    <div className="container narrow editor-page">
      <h1>{slug ? 'Edit article' : 'New article'}</h1>
      <ErrorList errors={errors} />
      <form onSubmit={submit}>
        <input className="input-lg" placeholder="Article title" value={form.title} onChange={set('title')} required />
        <input placeholder="What's this article about?" value={form.description} onChange={set('description')} required />
        <textarea rows={10} placeholder="Write your article (in markdown)" value={form.body} onChange={set('body')} required />
        {!slug && (
          <>
            <input
              placeholder="Enter tags (press Enter after each)"
              value={tagInput}
              onChange={(e) => setTagInput(e.target.value)}
              onKeyDown={addTag}
            />
            <div className="tag-cloud">
              {tags.map((t) => (
                <button
                  key={t}
                  type="button"
                  className="tag"
                  onClick={() => setTags(tags.filter((x) => x !== t))}
                  aria-label={`Remove tag ${t}`}
                >
                  ✕ {t}
                </button>
              ))}
            </div>
          </>
        )}
        <button className="btn btn-primary btn-lg" disabled={busy}>
          Publish article
        </button>
      </form>
    </div>
  );
}
