import { useState, type FormEvent } from 'react';
import { useNavigate } from 'react-router-dom';
import { api, ApiError, type ApiErrors } from '../lib/api';
import { useAuth } from '../lib/auth';
import { ErrorList } from '../components/common';

export default function Settings() {
  const { user, signIn, signOut } = useAuth();
  const navigate = useNavigate();
  const [form, setForm] = useState({
    image: user?.image ?? '',
    username: user?.username ?? '',
    bio: user?.bio ?? '',
    email: user?.email ?? '',
    password: '',
  });
  const [errors, setErrors] = useState<ApiErrors | null>(null);

  async function submit(e: FormEvent) {
    e.preventDefault();
    try {
      const { password, ...rest } = form;
      const { user: updated } = await api.updateUser({ ...rest, image: rest.image || null, ...(password ? { password } : {}) });
      signIn(updated);
      navigate(`/profile/${updated.username}`);
    } catch (err) {
      setErrors(err instanceof ApiError ? err.errors : { settings: ['could not be saved'] });
    }
  }

  const set = (k: keyof typeof form) => (e: React.ChangeEvent<HTMLInputElement | HTMLTextAreaElement>) =>
    setForm({ ...form, [k]: e.target.value });

  return (
    <div className="container narrow settings-page">
      <h1>Your settings</h1>
      <ErrorList errors={errors} />
      <form onSubmit={submit}>
        <label>
          Profile picture URL
          <input value={form.image} onChange={set('image')} />
        </label>
        <label>
          Username
          <input value={form.username} onChange={set('username')} required />
        </label>
        <label>
          Bio
          <textarea rows={5} value={form.bio} onChange={set('bio')} />
        </label>
        <label>
          Email
          <input type="email" value={form.email} onChange={set('email')} required />
        </label>
        <label>
          New password
          <input type="password" value={form.password} onChange={set('password')} autoComplete="new-password" minLength={8} />
        </label>
        <button className="btn btn-primary btn-lg">Update settings</button>
      </form>
      <hr />
      <button
        type="button"
        className="btn btn-outline-danger"
        onClick={() => {
          signOut();
          navigate('/');
        }}
      >
        Or click here to log out
      </button>
    </div>
  );
}
