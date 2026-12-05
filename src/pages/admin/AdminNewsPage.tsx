import React, { useCallback, useState } from 'react';
import { AdminLayout } from '../../layouts/AdminLayout';
import { Icon } from '../../components/aiw/Icon';
import { AdminPageHead, ConfirmDialog, LoadState, fmtAgo, fmtDateTime, useAdminData, useToast } from '../../components/admin/AdminUI';
import { adminNewsSources, adminTodaysNews, hideNewsItem, type AdminNewsHeadline } from '../../services/adminService';
import { isSafeNewsUrl, istDay } from '../../lib/newsAge';

/**
 * /admin/news — the 5 headlines on every student's dashboard (migration 20261205003100). They are picked
 * automatically at 7:00 AM IST from the feeds below; an admin can hide one, and the next article takes its place.
 */
export const AdminNewsPage: React.FC = () => {
  const news = useAdminData(adminTodaysNews);
  const sources = useAdminData(adminNewsSources);
  const [toHide, setToHide] = useState<AdminNewsHeadline | null>(null);
  const [toast, showToast] = useToast();
  const closeHide = useCallback(() => setToHide(null), []);

  const confirmHide = async (): Promise<boolean> => {
    const h = toHide;
    if (!h) return true;
    const r = await hideNewsItem(h.item_id);
    if (!r.ok) { showToast(r.message, 'err'); return false; }
    showToast(r.value > 0
      ? `Hidden “${h.title}”. The next article took its place.`
      : `Hidden “${h.title}”. No other recent article was available, so students see one headline fewer today.`);
    void news.reload();
    void sources.reload();
    return true;
  };

  return (
    <AdminLayout title="Dashboard news">
      <AdminPageHead
        title="Dashboard news"
        sub="Five headlines on every student’s dashboard, picked automatically each morning at 7:00 AM IST from the feeds below. Only free articles; each headline links to the original. Hide one and the next article takes its place."
      />

      <section className="panel" aria-labelledby="news-today-title">
        <div className="phead"><h2 id="news-today-title">Showing to students now</h2></div>
        <LoadState state={news} label="Loading the headlines…">
          {(rows) => {
            const shown = rows.filter((n) => isSafeNewsUrl(n.url));
            if (shown.length === 0) {
              return <div className="empty">No headlines yet. The first ones are picked at 7:00 AM IST after the feeds are read.</div>;
            }
            const day = shown[0].day;
            return (
              <>
                <p style={{ fontSize: 13, color: 'var(--muted)', marginBottom: 12 }}>
                  {day === istDay() ? 'Today’s headlines.' : 'Yesterday’s headlines: today’s are picked at 7:00 AM IST.'}
                </p>
                <div className="adm-table-wrap">
                  <table className="adm-table">
                    <thead>
                      <tr><th>Headline</th><th>Source</th><th>Published (IST)</th><th><span className="sr-only">Actions</span></th></tr>
                    </thead>
                    <tbody>
                      {shown.map((n) => (
                        <tr key={n.item_id}>
                          <td style={{ minWidth: 260 }}>
                            <a className="adm-link" href={n.url} target="_blank" rel="noopener noreferrer" style={{ fontWeight: 600 }}>
                              {n.title} <span className="sr-only">(opens in a new tab)</span>
                            </a>
                          </td>
                          <td className="nowrap">{n.source}</td>
                          <td className="nowrap">{fmtDateTime(n.published_at)}<span className="sub">{fmtAgo(n.published_at)}</span></td>
                          <td>
                            <button type="button" className="btn btn-line btn-sm" onClick={() => setToHide(n)} aria-label={`Hide ${n.title}`} style={{ color: '#B3401A' }}>
                              Hide
                            </button>
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              </>
            );
          }}
        </LoadState>
      </section>

      <section className="panel" aria-labelledby="news-sources-title">
        <div className="phead"><h2 id="news-sources-title">Feeds</h2></div>
        <LoadState state={sources} label="Loading the feeds…">
          {(rows) => (
            <div className="adm-table-wrap">
              <table className="adm-table">
                <thead>
                  <tr><th>Source</th><th>Last read</th><th>Articles available (last 7 days)</th></tr>
                </thead>
                <tbody>
                  {rows.map((s) => (
                    <tr key={s.id}>
                      <td className="nowrap"><span className="adm-name">{s.name}</span>{!s.active && <span className="sub">Switched off</span>}</td>
                      <td>
                        {s.last_status === null ? <span className="tag lock">Not read yet</span>
                          : s.last_status === 'ok' ? <span className="tag ok">OK</span>
                          : <span className="tag warn">Failed</span>}
                        <span className="sub">
                          {s.last_read_at ? `${fmtDateTime(s.last_read_at)} · ${fmtAgo(s.last_read_at)}` : 'Read every morning from 6:30 AM IST'}
                          {s.last_status === 'failed' && s.last_error ? ` · ${s.last_error}` : ''}
                        </span>
                      </td>
                      <td className="nowrap">{s.items_7d}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </LoadState>
      </section>

      {toHide && (
        <ConfirmDialog
          title="Hide this headline?"
          danger
          confirmLabel="Hide"
          onClose={closeHide}
          onConfirm={confirmHide}
          body={(
            <>
              <p><b>{toHide.title}</b> ({toHide.source}) disappears from every student’s dashboard straight away and is never shown again.</p>
              <p style={{ marginTop: 8 }}>The next recent article takes its place. This is recorded in the audit log.</p>
            </>
          )}
        />
      )}

      {toast}
      <p style={{ fontSize: 12, color: 'var(--muted)', marginTop: 8 }}>
        <Icon name="globe" size={12} /> Headlines, dates and links come from the publishers’ public feeds; the articles stay on their websites.
      </p>
    </AdminLayout>
  );
};

export default AdminNewsPage;
