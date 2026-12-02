import { useState, type FormEvent } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { api, ApiError, type ApiErrors } from '../lib/api';
import { useAuth } from '../lib/auth';
import { ErrorList } from '../components/common';

export default function AuthPage({ mode }: { mode: 'login' | 'register' }) {
  const isRegister = mode === 'register';
  const { signIn, expired } = useAuth();
  const navigate = useNavigate();
  const [form, setForm] = useState({ username: '', email: '', password: '' });
  const [errors, setErrors] = useState<ApiErrors | null>(null);
  const [busy, setBusy] = useState(false);

  async function submit(e: FormEvent) {
    e.preventDefault();
    setBusy(true);
    setErrors(null);
    try {
      const { user } = isRegister
        ? await api.register(form.username, form.email, form.password)
        : await api.login(form.email, form.password);
      signIn(user);
      navigate('/');
    } catch (err) {
      setErrors(err instanceof ApiError ? err.errors : { network: ['is unavailable'] });
    } finally {
      setBusy(false);
    }
  }

  const set = (k: keyof typeof form) => (e: React.ChangeEvent<HTMLInputElement>) => setForm({ ...form, [k]: e.target.value });

  return (
    <div className="container narrow auth-page">
      <h1>{isRegister ? 'Sign up' : 'Sign in'}</h1>
      <p className="center">
        {isRegister ? <Link to="/login">Have an account?</Link> : <Link to="/register">Need an account?</Link>}
      </p>
      {expired && !isRegister && !errors && (
        <p className="notice" role="status">
          Your session has expired. Please sign in again.
        </p>
      )}
      <ErrorList errors={errors} />
      <form onSubmit={submit}>
        {isRegister && (
          <label>
            Username
            <input value={form.username} onChange={set('username')} autoComplete="username" required />
          </label>
        )}
        <label>
          Email
          <input type="email" value={form.email} onChange={set('email')} autoComplete="email" required />
        </label>
        <label>
          Password
          <input
            type="password"
            value={form.password}
            onChange={set('password')}
            autoComplete={isRegister ? 'new-password' : 'current-password'}
            minLength={isRegister ? 8 : undefined}
            required
          />
        </label>
        <button className="btn btn-primary btn-lg" disabled={busy}>
          {isRegister ? 'Sign up' : 'Sign in'}
        </button>
      </form>
    </div>
  );
}
