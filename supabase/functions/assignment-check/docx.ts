/**
 * Word (.docx) files for the Edge Function "assignment-check": what kind of file the bytes really are, a safety check
 * of the ZIP container before anything parses it, Mammoth (convertToHtml + extractRawText), and the structure of
 * Mammoth's HTML (paragraphs and tables with their cells).
 *
 * No Deno or Node APIs (only the web-standard DecompressionStream / TextDecoder), so tests/assignmentChecks.test.ts
 * can import it; Mammoth itself is passed in (npm:mammoth in the function, the mammoth package in the tests).
 * Uploaded files are untrusted: nothing here executes or follows anything in them.
 */

// ---------------------------------------------------------------------------------------------------------------
// 1. What are these bytes?
// ---------------------------------------------------------------------------------------------------------------

export type FileKind = 'zip' | 'pdf' | 'ole' | 'image' | 'unknown';

const startsWith = (b: Uint8Array, sig: number[], at = 0) => sig.every((v, i) => b[at + i] === v);

/** The real type from the first bytes (the file name and the browser's type are never trusted). */
export function sniff(b: Uint8Array): FileKind {
  if (startsWith(b, [0x50, 0x4b, 0x03, 0x04]) || startsWith(b, [0x50, 0x4b, 0x05, 0x06])) return 'zip';
  if (new TextDecoder('latin1').decode(b.subarray(0, 1024)).includes('%PDF-')) return 'pdf';
  if (startsWith(b, [0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1])) return 'ole';
  if (startsWith(b, [0x89, 0x50, 0x4e, 0x47]) || startsWith(b, [0xff, 0xd8, 0xff]) || startsWith(b, [0x47, 0x49, 0x46, 0x38])
    || startsWith(b, [0x42, 0x4d]) || startsWith(b, [0x49, 0x49, 0x2a, 0x00]) || startsWith(b, [0x4d, 0x4d, 0x00, 0x2a])
    || (startsWith(b, [0x52, 0x49, 0x46, 0x46]) && startsWith(b, [0x57, 0x45, 0x42, 0x50], 8))
    || (startsWith(b, [0x66, 0x74, 0x79, 0x70], 4) && /^(heic|heix|mif1|avif)$/.test(new TextDecoder('latin1').decode(b.subarray(8, 12))))) {
    return 'image';
  }
  return 'unknown';
}

/**
 * A password-protected Word file is not a ZIP: Word wraps it in an OLE container with an "EncryptedPackage" stream.
 * Any other OLE file is an old binary format (.doc 97–2003, .xls …).
 */
export function isEncryptedOle(b: Uint8Array): boolean {
  const name = 'EncryptedPackage';
  const utf16 = new Uint8Array(name.length * 2);
  for (let i = 0; i < name.length; i++) utf16[i * 2] = name.charCodeAt(i);
  outer: for (let i = 0; i + utf16.length <= b.length; i++) {
    for (let j = 0; j < utf16.length; j++) if (b[i + j] !== utf16[j]) continue outer;
    return true;
  }
  return false;
}

// ---------------------------------------------------------------------------------------------------------------
// 2. The ZIP container, checked before Mammoth (JSZip) opens it
// ---------------------------------------------------------------------------------------------------------------

export interface ZipLimits {
  maxEntries: number;
  /** Actual unpacked bytes, per entry and in total (a ZIP bomb is stopped while unpacking, not trusted by its header). */
  maxEntryBytes: number;
  maxTotalBytes: number;
}
export const DEFAULT_ZIP_LIMITS: ZipLimits = { maxEntries: 1000, maxEntryBytes: 30 * 1024 * 1024, maxTotalBytes: 80 * 1024 * 1024 };

export type ZipProblem = 'corrupted' | 'too_large_unpacked' | 'encrypted' | 'not_docx' | 'macro';
export type ZipCheck = { ok: true; entries: string[]; unpackedBytes: number } | { ok: false; code: ZipProblem };

const u16 = (b: Uint8Array, o: number) => b[o] | (b[o + 1] << 8);
const u32 = (b: Uint8Array, o: number) => (b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24)) >>> 0;

let CRC_TABLE: Uint32Array | null = null;
/** CRC-32 (the ZIP checksum of every entry). */
export function crc32(data: Uint8Array): number {
  if (!CRC_TABLE) {
    CRC_TABLE = new Uint32Array(256);
    for (let n = 0; n < 256; n++) {
      let c = n;
      for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
      CRC_TABLE[n] = c >>> 0;
    }
  }
  let crc = 0xffffffff;
  for (let i = 0; i < data.length; i++) crc = CRC_TABLE[(crc ^ data[i]) & 0xff] ^ (crc >>> 8);
  return (crc ^ 0xffffffff) >>> 0;
}

/**
 * Word never writes a DTD into its XML parts. A <!DOCTYPE …> or <!ENTITY …> there can only be a crafted file
 * (entity expansion can exhaust an XML parser's memory), so such a file is refused before Mammoth reads it.
 */
export function hasDtd(xml: Uint8Array): boolean {
  const head = xml.subarray(0, 65536);
  const latin = new TextDecoder('latin1').decode(head).toUpperCase();
  if (latin.includes('<!DOCTYPE') || latin.includes('<!ENTITY')) return true;
  const utf16 = new TextDecoder('utf-16le').decode(head).toUpperCase();
  return utf16.includes('<!DOCTYPE') || utf16.includes('<!ENTITY');
}

/** Inflates one entry, counting the bytes as they come out; stops (returns null) past `cap`. */
async function inflate(data: Uint8Array, method: number, cap: number): Promise<Uint8Array | null | 'bad'> {
  if (method === 0) return data.length > cap ? null : data;
  const reader = new Blob([data]).stream().pipeThrough(new DecompressionStream('deflate-raw')).getReader();
  const parts: Uint8Array[] = [];
  let n = 0;
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      n += value.length;
      if (n > cap) { await reader.cancel().catch(() => undefined); return null; }
      parts.push(value);
    }
  } catch {
    return 'bad';
  }
  const out = new Uint8Array(n);
  let o = 0;
  for (const p of parts) { out.set(p, o); o += p.length; }
  return out;
}

const WORD_MAIN = 'application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml';
const MACRO_MAIN = 'application/vnd.ms-word.document.macroEnabled.main+xml';

/**
 * Walks the central directory and unpacks every entry with hard limits (entries, bytes per entry, bytes in total).
 * Refuses ZIP64, encrypted entries, unknown compression, entries whose real size or CRC-32 differs from the header,
 * XML parts with a DTD, macro documents (.docm) and ZIPs that are not a Word document.
 */
export async function inspectZip(b: Uint8Array, limits: ZipLimits = DEFAULT_ZIP_LIMITS): Promise<ZipCheck> {
  // End of central directory: the last 22+ bytes (with an optional comment of up to 65,535 bytes).
  let eocd = -1;
  for (let i = b.length - 22; i >= Math.max(0, b.length - 22 - 65535); i--) {
    if (u32(b, i) === 0x06054b50) { eocd = i; break; }
  }
  if (eocd < 0) return { ok: false, code: 'corrupted' };
  const total = u16(b, eocd + 10);
  const cdSize = u32(b, eocd + 12);
  const cdOffset = u32(b, eocd + 16);
  if (total === 0xffff || cdOffset === 0xffffffff || cdSize === 0xffffffff) return { ok: false, code: 'corrupted' }; // ZIP64: never a normal Word file
  if (total === 0 || cdOffset + cdSize > eocd) return { ok: false, code: 'corrupted' };
  if (total > limits.maxEntries) return { ok: false, code: 'too_large_unpacked' };

  const names: string[] = [];
  let contentTypes = '';
  let unpacked = 0;
  let p = cdOffset;
  for (let k = 0; k < total; k++) {
    if (p + 46 > b.length || u32(b, p) !== 0x02014b50) return { ok: false, code: 'corrupted' };
    const flags = u16(b, p + 8);
    const method = u16(b, p + 10);
    const crc = u32(b, p + 16);
    const compSize = u32(b, p + 20);
    const size = u32(b, p + 24);
    const nameLen = u16(b, p + 28);
    const extraLen = u16(b, p + 30);
    const commentLen = u16(b, p + 32);
    const local = u32(b, p + 42);
    const name = new TextDecoder().decode(b.subarray(p + 46, p + 46 + nameLen));
    p += 46 + nameLen + extraLen + commentLen;
    if (flags & 0x1) return { ok: false, code: 'encrypted' };
    if (method !== 0 && method !== 8) return { ok: false, code: 'corrupted' };
    if (local + 30 > b.length || u32(b, local) !== 0x04034b50) return { ok: false, code: 'corrupted' };
    const start = local + 30 + u16(b, local + 26) + u16(b, local + 28);
    if (start + compSize > b.length) return { ok: false, code: 'corrupted' };
    if (name.endsWith('/')) { names.push(name); continue; } // directory entry

    const cap = Math.min(limits.maxEntryBytes, limits.maxTotalBytes - unpacked);
    const data = await inflate(b.subarray(start, start + compSize), method, cap);
    if (data === 'bad') return { ok: false, code: 'corrupted' };
    if (data === null) return { ok: false, code: 'too_large_unpacked' };
    if (data.length !== size || crc32(data) !== crc) return { ok: false, code: 'corrupted' };
    if (/\.(xml|rels)$/i.test(name) && hasDtd(data)) return { ok: false, code: 'corrupted' };
    unpacked += data.length;
    names.push(name);
    if (name === '[Content_Types].xml') contentTypes = new TextDecoder().decode(data);
  }

  if (!contentTypes) return { ok: false, code: 'not_docx' };
  if (contentTypes.includes(MACRO_MAIN) || names.some((n) => /(^|\/)vbaProject\.bin$/i.test(n))) return { ok: false, code: 'macro' };
  if (!contentTypes.includes(WORD_MAIN)) return { ok: false, code: 'not_docx' };
  return { ok: true, entries: names, unpackedBytes: unpacked };
}

// ---------------------------------------------------------------------------------------------------------------
// 3. Mammoth
// ---------------------------------------------------------------------------------------------------------------

interface MammothResult { value: string; messages: unknown[] }
/** The part of Mammoth's API used here (npm:mammoth in the function, the mammoth package in the tests). */
export interface MammothLike {
  convertToHtml(input: { buffer: Uint8Array }, options?: Record<string, unknown>): Promise<MammothResult>;
  extractRawText(input: { buffer: Uint8Array }): Promise<MammothResult>;
  images: { imgElement(f: (image: unknown) => Promise<Record<string, string>>): unknown };
}

export interface ReadDocx { html: string; rawText: string; imageCount: number }

/** Mammoth's HTML (structure: paragraphs, tables, links) and raw text. Images are counted, never read or embedded. */
export async function readDocx(bytes: Uint8Array, mammoth: MammothLike): Promise<ReadDocx> {
  let images = 0;
  const convertImage = mammoth.images.imgElement(async () => { images++; return { src: '' }; });
  const html = await mammoth.convertToHtml({ buffer: bytes }, { convertImage });
  const raw = await mammoth.extractRawText({ buffer: bytes });
  return { html: html.value ?? '', rawText: raw.value ?? '', imageCount: images };
}

// ---------------------------------------------------------------------------------------------------------------
// 4. Mammoth's HTML → paragraphs and tables
// ---------------------------------------------------------------------------------------------------------------

export interface TCell { paras: string[]; colspan: number; rowspan: number; header: boolean }
export type Block =
  | { kind: 'p'; text: string; list: boolean; heading: boolean; links: string[] }
  | { kind: 'table'; rows: TCell[][]; links: string[] };

const ENTITIES: Record<string, string> = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: ' ' };
export function decodeEntities(s: string): string {
  return s.replace(/&(#x[0-9a-f]+|#[0-9]+|[a-z]+);/gi, (m, e: string) => {
    if (e[0] === '#') {
      const code = e[1] === 'x' || e[1] === 'X' ? parseInt(e.slice(2), 16) : parseInt(e.slice(1), 10);
      return Number.isFinite(code) && code > 0 && code < 0x110000 ? String.fromCodePoint(code) : '';
    }
    return ENTITIES[e.toLowerCase()] ?? m;
  });
}

const attr = (attrs: string, name: string): string | null => {
  const m = new RegExp(`\\b${name}\\s*=\\s*"([^"]*)"`, 'i').exec(attrs);
  return m ? decodeEntities(m[1]) : null;
};
const clean = (s: string) => s.replace(/[ \t ]+/g, ' ').replace(/ *\n */g, '\n').trim();

/**
 * Mammoth writes simple, well-formed HTML (p, h1–h6, ul/ol/li, table/tr/td/th with colspan/rowspan, a, br, img and
 * inline strong/em/u/s/sup/sub). A table nested inside a cell is read as more lines of that cell.
 */
export function htmlToBlocks(html: string): Block[] {
  const blocks: Block[] = [];
  const tables: { rows: TCell[][]; row: TCell[] | null; cell: TCell | null; links: string[] }[] = [];
  let nested = 0; // tables inside a cell
  let buf: string | null = null;
  let bufList = false;
  let bufHeading = false;
  let bufLinks: string[] = [];
  let listDepth = 0;

  const outerCell = () => (tables.length ? tables[tables.length - 1].cell : null);
  const flush = () => {
    if (buf === null) return;
    const text = clean(buf);
    const cell = outerCell();
    if (cell) {
      if (text) cell.paras.push(text);
      tables[tables.length - 1].links.push(...bufLinks);
    } else if (text || bufLinks.length) {
      blocks.push({ kind: 'p', text, list: bufList, heading: bufHeading, links: bufLinks });
    }
    buf = null;
    bufLinks = [];
  };
  const open = (list: boolean, heading: boolean) => { flush(); buf = ''; bufList = list; bufHeading = heading; };

  const re = /<(\/?)([a-zA-Z][a-zA-Z0-9]*)([^>]*)>|([^<]+)/g;
  let m: RegExpExecArray | null;
  while ((m = re.exec(html))) {
    if (m[4] !== undefined) {
      const text = decodeEntities(m[4]);
      if (buf === null) { if (!text.trim()) continue; open(listDepth > 0, false); }
      buf += text;
      continue;
    }
    const closing = m[1] === '/';
    const tag = m[2].toLowerCase();
    const attrs = m[3] ?? '';
    switch (tag) {
      case 'p': case 'h1': case 'h2': case 'h3': case 'h4': case 'h5': case 'h6':
        if (closing) flush(); else open(listDepth > 0, tag !== 'p');
        break;
      case 'li':
        if (closing) flush(); else open(true, false);
        break;
      case 'ul': case 'ol':
        flush();
        listDepth = Math.max(0, listDepth + (closing ? -1 : 1));
        break;
      case 'br':
        if (buf === null) open(listDepth > 0, false);
        buf += '\n';
        break;
      case 'a': {
        const href = closing ? null : attr(attrs, 'href');
        if (href && /^(https?:|mailto:|www\.)/i.test(href)) {
          if (buf === null) open(listDepth > 0, false);
          bufLinks.push(href);
        }
        break;
      }
      case 'table':
        flush();
        if (!closing) {
          if (outerCell()) nested++;
          else tables.push({ rows: [], row: null, cell: null, links: [] });
        } else if (nested > 0) {
          nested--;
        } else {
          const t = tables.pop();
          if (t) blocks.push({ kind: 'table', rows: t.rows, links: t.links });
        }
        break;
      case 'tr':
        flush();
        if (nested > 0 || !tables.length) break;
        if (!closing) tables[tables.length - 1].row = [];
        else {
          const t = tables[tables.length - 1];
          if (t.row) t.rows.push(t.row);
          t.row = null;
        }
        break;
      case 'td': case 'th':
        flush();
        if (nested > 0 || !tables.length) break;
        if (!closing) {
          const t = tables[tables.length - 1];
          if (!t.row) t.row = [];
          t.cell = {
            paras: [],
            colspan: Math.max(1, Math.min(50, Number(attr(attrs, 'colspan') ?? 1) || 1)),
            rowspan: Math.max(1, Math.min(500, Number(attr(attrs, 'rowspan') ?? 1) || 1)),
            header: tag === 'th',
          };
          t.row.push(t.cell);
        } else {
          tables[tables.length - 1].cell = null;
        }
        break;
      default:
        break; // inline formatting, img, thead/tbody: no structure of their own
    }
  }
  flush();
  while (tables.length) { const t = tables.pop()!; blocks.push({ kind: 'table', rows: t.rows, links: t.links }); }
  return blocks;
}

/** A table as a rectangular grid: merged cells (colspan/rowspan) resolved; cells covered from above are marked. */
export interface GridCell { text: string; coveredFromAbove: boolean }
export function toGrid(rows: TCell[][]): GridCell[][] {
  const grid: (GridCell | undefined)[][] = [];
  rows.forEach((row, r) => {
    grid[r] = grid[r] ?? [];
    let c = 0;
    for (const cell of row) {
      while (grid[r][c]) c++;
      const text = cell.paras.join('\n');
      for (let dr = 0; dr < cell.rowspan && r + dr < rows.length; dr++) {
        grid[r + dr] = grid[r + dr] ?? [];
        for (let dc = 0; dc < cell.colspan; dc++) {
          grid[r + dr][c + dc] = { text: dr === 0 && dc === 0 ? text : '', coveredFromAbove: dr > 0 };
        }
      }
      c += cell.colspan;
    }
  });
  const width = Math.max(0, ...grid.map((r) => r.length));
  return grid.map((r) => Array.from({ length: width }, (_, i) => r[i] ?? { text: '', coveredFromAbove: false }));
}
