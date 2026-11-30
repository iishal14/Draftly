import { randomBytes } from 'node:crypto';

export function slugify(title: string): string {
  const base = title
    .toLowerCase()
    .normalize('NFKD')
    .replace(/[̀-ͯ]/g, '')
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-+|-+$/g, '')
    .slice(0, 60);
  return base || 'article';
}

/** Slug plus a short random suffix so two articles with the same title never clash. */
export function uniqueSlug(title: string): string {
  return `${slugify(title)}-${randomBytes(3).toString('hex')}`;
}
