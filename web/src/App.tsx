import type { ReactNode } from 'react';
import { Navigate, NavLink, Route, Routes } from 'react-router-dom';
import { useAuth } from './lib/auth';
import { Avatar } from './components/common';
import Home from './pages/Home';
import AuthPage from './pages/Auth';
import ArticlePage from './pages/ArticlePage';
import Editor from './pages/Editor';
import ProfilePage from './pages/ProfilePage';
import Settings from './pages/Settings';

function Header() {
  const { user } = useAuth();
  return (
    <header className="navbar">
      <div className="container nav-inner">
        <NavLink to="/" className="brand">
          Draftly
        </NavLink>
        <nav>
          <NavLink to="/" end>
            Home
          </NavLink>
          {user ? (
            <>
              <NavLink to="/editor">✎ New article</NavLink>
              <NavLink to="/settings">⚙ Settings</NavLink>
              <NavLink to={`/profile/${user.username}`} className="nav-user">
                <Avatar profile={user} size={22} /> {user.username}
              </NavLink>
            </>
          ) : (
            <>
              <NavLink to="/login">Sign in</NavLink>
              <NavLink to="/register">Sign up</NavLink>
            </>
          )}
        </nav>
      </div>
    </header>
  );
}

function RequireAuth({ children }: { children: ReactNode }) {
  const { user, ready } = useAuth();
  if (!ready) return null;
  return user ? children : <Navigate to="/login" replace />;
}

export default function App() {
  const { ready } = useAuth();
  return (
    <>
      <Header />
      {ready && (
        <Routes>
          <Route path="/" element={<Home />} />
          <Route path="/login" element={<AuthPage mode="login" />} />
          <Route path="/register" element={<AuthPage mode="register" />} />
          <Route path="/article/:slug" element={<ArticlePage />} />
          <Route
            path="/editor"
            element={
              <RequireAuth>
                <Editor />
              </RequireAuth>
            }
          />
          <Route
            path="/editor/:slug"
            element={
              <RequireAuth>
                <Editor />
              </RequireAuth>
            }
          />
          <Route
            path="/settings"
            element={
              <RequireAuth>
                <Settings />
              </RequireAuth>
            }
          />
          <Route path="/profile/:username" element={<ProfilePage />} />
          <Route path="/profile/:username/favorites" element={<ProfilePage favorites />} />
          <Route
            path="*"
            element={
              <div className="container">
                <p className="muted">Page not found.</p>
              </div>
            }
          />
        </Routes>
      )}
      <footer className="footer">
        <div className="container">
          <span className="brand">Draftly</span> · a RealWorld-spec blogging platform · DevOps final project
        </div>
      </footer>
    </>
  );
}
