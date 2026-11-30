import { useEffect, useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { api, type Profile } from '../lib/api';
import { useAuth } from '../lib/auth';
import { ArticleList } from '../components/ArticleList';
import { Avatar } from '../components/common';
import { FollowButton } from './ArticlePage';

export default function ProfilePage({ favorites = false }: { favorites?: boolean }) {
  const { username = '' } = useParams();
  return <ProfileView key={username} username={username} favorites={favorites} />;
}

function ProfileView({ username, favorites }: { username: string; favorites: boolean }) {
  const { user } = useAuth();
  const [profile, setProfile] = useState<Profile | null>(null);
  const [missing, setMissing] = useState(false);

  useEffect(() => {
    api
      .profile(username)
      .then((r) => setProfile(r.profile))
      .catch(() => setMissing(true));
  }, [username]);

  if (missing)
    return (
      <div className="container">
        <p className="muted">Profile not found.</p>
      </div>
    );
  if (!profile)
    return (
      <div className="container">
        <p className="muted">Loading…</p>
      </div>
    );

  return (
    <div className="profile-page">
      <section className="user-info">
        <div className="container center">
          <Avatar profile={profile} size={96} />
          <h2>{profile.username}</h2>
          {profile.bio && <p>{profile.bio}</p>}
          {user?.username === profile.username ? (
            <Link className="btn btn-sm btn-outline-secondary" to="/settings">
              Edit profile settings
            </Link>
          ) : (
            <FollowButton profile={profile} onChange={setProfile} />
          )}
        </div>
      </section>
      <div className="container">
        <div className="feed-toggle">
          <Link to={`/profile/${profile.username}`} aria-current={!favorites}>
            My articles
          </Link>
          <Link to={`/profile/${profile.username}/favorites`} aria-current={favorites}>
            Favourited articles
          </Link>
        </div>
        <ArticleList query={favorites ? { favorited: profile.username } : { author: profile.username }} />
      </div>
    </div>
  );
}
