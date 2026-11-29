import { NavLink, Route, Routes } from 'react-router-dom';
import { useAuth } from './lib/auth';
import { Avatar } from './components/common';
import Home from './pages/Home';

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

export default function App() {
  const { ready } = useAuth();
  return (
    <>
      <Header />
      {ready && (
        <Routes>
          <Route path="/" element={<Home />} />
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
