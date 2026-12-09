import React, { useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { PortalLayout } from '../../layouts/PortalLayout';
import { useAuthAndCourse } from '../../context/AuthAndCourseContext';
import { useAuth } from '../../context/AuthContext';
import { courseProgressShort } from '../../services/progressService';
import { activeModuleLabel } from '../../lib/moduleStatus';
import {
  CareerCard, CollegeCard, ProfileCard, ProfileCompleteness, useMyDetails, useMyResume, type EditRequest, type ProfileSection,
} from '../../components/portal/ProfileDetails';
import { StudentIdChip, useStudentCode } from '../../components/portal/StudentIdChip';
import { Icon } from '../../components/aiw/Icon';
import { PROGRAM } from '../../config/program';
import '../../styles/cohort-profile.css';

/**
 * /:mode/profile — the student's own account: photo, identity and permanent AI Wizardry Student ID, personal,
 * college and career details (all editable by the student, components/portal/ProfileDetails), real progress and
 * settings. The cohort profile is managed on the Cohort page. Every value comes from the database or the
 * student's session; nothing is invented (no points, ranks or placeholder identities).
 */


const NOTIFICATIONS: { title: string; text: string }[] = [
  { title: 'Email', text: 'Schedule changes and grades' },
  { title: 'WhatsApp', text: 'Reminders 1 hour before live sessions' },
  { title: 'Session confirmations', text: 'When a locked session gets a date' },
  { title: 'AI Product World digest', text: 'A weekly round-up every Monday' },
];

/**
 * Settings: learning mode (Online is closed for everyone; no switch request) and notification
 * preferences. Notifications are not sent yet, so the switches are shown but cannot be changed.
 */
const SettingsCard: React.FC = () => (
  <section className="panel" aria-labelledby="settings-title" data-testid="settings">
    <div className="phead"><h2 id="settings-title">Settings</h2></div>
    <h3 className="set-h">Learning mode</h3>
    <p style={{ fontSize: 14.5, color: 'var(--ink2)' }} data-testid="settings-mode">
      You are enrolled <b>offline (in person)</b>. Online learning is currently unavailable.
    </p>
    <h3 className="set-h" style={{ marginTop: 22 }}>Notifications</h3>
    <ul className="set-list">
      {NOTIFICATIONS.map((n) => (
        <li key={n.title}>
          <div><b>{n.title}</b><span>{n.text}</span></div>
          <span className="tgl" role="switch" aria-checked="true" aria-disabled="true" aria-label={`${n.title} notifications`} title="Coming soon" />
        </li>
      ))}
    </ul>
    <p className="muted" style={{ fontSize: 12.5, marginTop: 10 }} data-testid="settings-note">
      Notification preferences are coming soon. No messages are sent yet.
    </p>
  </section>
);

export const ProfilePage: React.FC<{ mode: 'online' | 'offline' }> = ({ mode }) => {
  const { user, paymentDetails, learningMode, courseProgress, moduleProgress, resetAllDemoData, logout } = useAuthAndCourse();
  const { isAdmin } = useAuth(); // admin in student view: no cohort profile
  const navigate = useNavigate();
  const code = useStudentCode();
  const [isResetting, setIsResetting] = useState(false);
  const [resetError, setResetError] = useState<string | null>(null);
  const myDetails = useMyDetails(user?.id ?? null);
  const registeredDetails = myDetails.state?.ok ? myDetails.state.details : null;
  const myResume = useMyResume(user?.id ?? null, !!registeredDetails);
  const [editRequest, setEditRequest] = useState<EditRequest>(null);
  const requestSection = (section: ProfileSection) => setEditRequest({ section, n: Date.now() });

  const handleReset = async () => {
    if (isResetting) return;
    if (!window.confirm('Are you sure you want to reset your account session? This will return to the welcome page.')) return;
    setResetError(null);
    setIsResetting(true);
    // Supabase payment record first; on failure nothing local is cleared and the student stays signed in.
    const result = await resetAllDemoData();
    if (!result.ok) { setIsResetting(false); setResetError(result.message); return; }
    navigate('/');
  };

  const activeMode = learningMode ?? mode;
  // Without a registration (e.g. an admin in the student view) there are no college / career details: the page
  // then pairs the profile card with Settings instead (see .pf-page.solo).
  const solo = myDetails.state !== null && !(myDetails.state.ok ? myDetails.state.details : true);

  return (
    <PortalLayout mode={mode} title="Profile">
      <div className="ttl">
        <p className="eyebrow gold">Profile</p>
        <h1>Your account</h1>
      </div>

      {/* One grid, two columns that end on the same line (the last card of the shorter column grows). */}
      <div className="pf-wrap">
      <div className={`pf-page${solo ? ' solo' : ''}`} data-testid="profile-page">
        {user && (
          <div className="pf-area pf-area-profile">
            <ProfileCard
              uid={user.id}
              state={myDetails.state}
              onSaved={myDetails.onSaved}
              tags={(
                <>
                  <span className="tag lesson">{PROGRAM.batchName}</span>
                  <span className="tag live">{activeMode === 'offline' ? 'Offline · in person' : 'Online'}</span>
                </>
              )}
              studentId={<StudentIdChip state={code} />}
              enrolled={paymentDetails?.date ?? null}
              editRequest={editRequest}
            />
          </div>
        )}
        {!solo && user && (
          <>
            <div className="pf-area pf-area-complete">
              <ProfileCompleteness uid={user.id} state={myDetails.state} resume={myResume.resume} onRequestSection={requestSection} />
            </div>
            <div className="pf-area pf-area-college">
              <CollegeCard state={myDetails.state} onSaved={myDetails.onSaved} editRequest={editRequest} />
            </div>
            <div className="pf-area pf-area-career">
              <CareerCard
                uid={user.id}
                state={myDetails.state}
                onSaved={myDetails.onSaved}
                editRequest={editRequest}
                resume={myResume.resume}
                setResume={(r) => { myResume.setResume(r); myResume.setError(null); }}
                resumeError={myResume.error}
              />
            </div>
          </>
        )}
        <div className="pf-area pf-area-progress">
          <section className="panel" aria-labelledby="prog-title">
            <div className="phead"><h2 id="prog-title">Progress</h2></div>
            <dl className="kv">
              <dt>Course progress</dt><dd>{courseProgress.status === 'ready' ? courseProgressShort(courseProgress) : courseProgress.status === 'loading' ? 'Loading…' : 'Not available yet'}</dd>
              <dt>Current module</dt><dd>{activeModuleLabel(moduleProgress)}</dd>
            </dl>
            <Link className="btn btn-line btn-sm" style={{ marginTop: 14 }} to={`/${activeMode}/modules`}><Icon name="book" size={14} /> All modules</Link>
          </section>
        </div>
        <div className="pf-area pf-area-account">
          <section className="panel pf-account" aria-labelledby="acct-title">
            <div className="phead"><h2 id="acct-title">Account</h2></div>
            <div>
              <div style={{ display: 'flex', gap: 10, flexWrap: 'wrap' }}>
                <button type="button" className="btn btn-line btn-sm" onClick={() => { logout(); navigate('/login'); }}><Icon name="logout" size={14} /> Sign out</button>
                <button type="button" className="btn btn-line btn-sm" onClick={handleReset} disabled={isResetting} style={{ color: '#9b2c12' }}>
                  {isResetting ? 'Resetting…' : 'Reset account session'}
                </button>
              </div>
              {resetError && <div className="note err" role="alert" style={{ marginTop: 10 }}><Icon name="alert" size={18} /><span>{resetError}</span></div>}
            </div>
            {!isAdmin && (
              <p className="pf-cohort-link" data-testid="profile-cohort-link">
                <Icon name="users" size={15} />
                <Link to={`/${activeMode}/cohort`}>Edit your cohort profile on the Cohort page →</Link>
              </p>
            )}
          </section>
        </div>
        <div className="pf-area pf-area-settings">
          <SettingsCard />
        </div>
      </div>
      </div>
    </PortalLayout>
  );
};

export default ProfilePage;
