import { useMemo } from 'react';
import { Link } from 'react-router-dom';
import { marked } from 'marked';
import DOMPurify from 'dompurify';
import { formatDate, type ApiErrors, type Profile } from '../lib/api';

export function ErrorList({ errors }: { errors: ApiErrors | null }) {
  if (!errors) return null;
  return (
    <ul className="error-messages" role="alert">
      {Object.entries(errors).flatMap(([field, msgs]) => msgs.map((m) => <li key={field + m}>{`${field} ${m}`}</li>))}
    </ul>
  );
}

export function Avatar({ profile, size = 32 }: { profile: Pick<Profile, 'username' | 'image'>; size?: number }) {
  if (profile.image) {
    return <img className="avatar" src={profile.image} alt="" width={size} height={size} />;
  }
  return (
    <span className="avatar avatar-initial" style={{ width: size, height: size, fontSize: size * 0.45 }} aria-hidden>
      {profile.username.charAt(0).toUpperCase()}
    </span>
  );
}

export function AuthorLine({ author, date }: { author: Profile; date: string }) {
  return (
    <div className="author-line">
      <Link to={`/profile/${author.username}`}>
        <Avatar profile={author} />
      </Link>
      <div>
        <Link className="author-name" to={`/profile/${author.username}`}>
          {author.username}
        </Link>
        <span className="date">{formatDate(date)}</span>
      </div>
    </div>
  );
}

export function TagList({ tags }: { tags: string[] }) {
  return (
    <ul className="tag-list">
      {tags.map((t) => (
        <li key={t} className="tag tag-outline">
          {t}
        </li>
      ))}
    </ul>
  );
}

/** Article bodies are markdown; sanitise the HTML before rendering it. */
export function Markdown({ source }: { source: string }) {
  const html = useMemo(() => DOMPurify.sanitize(marked.parse(source, { async: false })), [source]);
  return <div className="markdown" dangerouslySetInnerHTML={{ __html: html }} />;
}

export function Pagination({
  total,
  page,
  pageSize,
  onPage,
}: {
  total: number;
  page: number;
  pageSize: number;
  onPage: (p: number) => void;
}) {
  const pages = Math.ceil(total / pageSize);
  if (pages <= 1) return null;
  return (
    <nav aria-label="Pages">
      <ul className="pagination">
        {Array.from({ length: pages }, (_, i) => i + 1).map((p) => (
          <li key={p}>
            <button type="button" className={p === page ? 'active' : ''} aria-current={p === page} onClick={() => onPage(p)}>
              {p}
            </button>
          </li>
        ))}
      </ul>
    </nav>
  );
}
