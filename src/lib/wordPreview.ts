/**
 * The admin's Word-file preview (components/assignments/AdminPreviews.tsx): mammoth's HTML of a student's file, wrapped
 * in a self-contained page for a sandboxed frame (no scripts; only inline styles and embedded images; links open in a
 * new tab, and only web, email and in-page links are kept).
 */

/** Keeps only web, email and in-page links in the converted HTML (a Word file can hold any link target). */
export function safeWordHtml(html: string): string {
  return html.replace(/\shref="([^"]*)"/gi, (all, href: string) => (/^(https?:|mailto:|#)/i.test(href.trim()) ? all : ' href="#"'));
}

/** Wraps the converted Word HTML in a self-contained page for the sandboxed frame. */
export function wordPreviewDocument(bodyHtml: string): string {
  return '<!doctype html><html><head><meta charset="utf-8">'
    + '<meta http-equiv="Content-Security-Policy" content="default-src \'none\'; img-src data:; style-src \'unsafe-inline\'">'
    + '<base target="_blank">'
    + '<style>body{font:14px/1.55 Georgia,\'Times New Roman\',serif;color:#1d2b2a;max-width:860px;margin:0 auto;padding:28px 34px;background:#fff;overflow-wrap:anywhere}'
    + 'h1,h2,h3,h4{line-height:1.25;margin:18px 0 8px}p{margin:0 0 8px}ul,ol{margin:0 0 10px;padding-left:22px}'
    + 'table{border-collapse:collapse;width:100%;margin:12px 0;font-size:13px}td,th{border:1px solid #c9c4b8;padding:6px 8px;vertical-align:top;text-align:left}'
    + 'td p,th p{margin:0 0 4px}img{max-width:100%;height:auto}a{color:#0b6b62}</style>'
    + `</head><body>${safeWordHtml(bodyHtml)}</body></html>`;
}
