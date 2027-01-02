/**
 * Reads a student's assignment answer out of a Word document (the paragraphs and tables of Mammoth's HTML, see
 * docx.ts): the template fields ("Product Name: …"), the template table — every row with its value under each
 * column, multi-line cells kept, merged cells and rows that continue a stage joined to it, a table split in two
 * (repeated heading row) read as one — and the references section.
 *
 * Pure TypeScript (no Deno or Node APIs) so tests/assignmentChecks.test.ts can import it. Nothing here blocks a
 * submission: anything it cannot find comes back as "not found" and becomes a warning (checks.ts).
 */
import { toGrid, type Block, type GridCell } from './docx.ts';

/** What the assignment's template looks like (private.assignments.template). */
export interface TemplateSpec {
  fields: { key: string; label: string }[];
  /** aliases = earlier wordings of a heading that still count (e.g. from an older Word template). */
  table: { columns: { key: string; label: string; aliases?: string[] }[] } | null;
  /** label = what the template shows; match = the words that start the heading in an answer (default: label). */
  references: { label: string; match?: string } | null;
}

export interface ExtractedAnswer {
  /** Words in the whole document (Mammoth's raw text; template labels included). */
  words: number;
  /** Characters of text, whitespace excluded. */
  chars: number;
  imageCount: number;
  /** The whole answer in reading order: paragraphs, then the table row by row (Column: value), then the rest. */
  text: string;
  /** Field key → the student's text; null when the label was not found. */
  fields: Record<string, string | null>;
  table: {
    /** Keys of the template headings found, in template order. */
    headingsFound: string[];
    /** Every template heading was found in one table row. */
    found: boolean;
    /** Column key → every value in that column, row after row ('' when empty). */
    columns: Record<string, string>;
    /** One entry per stage: the cells in template column order (a cell keeps its line breaks). */
    rows: string[][] | null;
  };
  references: { found: boolean; text: string; entries: string[] };
  /** Every external link in the document. */
  links: string[];
}

export interface DocxContent { blocks: Block[]; rawText: string; imageCount: number }

// ---------------------------------------------------------------------------------------------------------------
// Text helpers
// ---------------------------------------------------------------------------------------------------------------

/** Lower case, apostrophes removed, everything that is not a letter or digit becomes one space. */
export function norm(s: string): string {
  return s
    .normalize('NFKD')
    .replace(/[̀-ͯ]/g, '')
    .toLowerCase()
    .replace(/[‘’ʼ'`]/g, '')
    .replace(/[^a-z0-9]+/g, ' ')
    .trim();
}

export const wordsOf = (s: string): string[] => {
  const n = norm(s);
  return n ? n.split(' ') : [];
};

const startsWithWords = (a: string[], b: string[]) => b.length > 0 && b.length <= a.length && b.every((w, i) => a[i] === w);

/** Text after a leading label ("Product Name:" → the rest), or null when the text does not start with it. */
export function afterLabel(text: string, label: string): string | null {
  const target = norm(label);
  if (!target) return null;
  const limit = Math.min(text.length, label.length + 40);
  for (let k = 1; k <= limit; k++) {
    if (norm(text.slice(0, k)) === target && (k === text.length || !/[A-Za-z0-9]/.test(text[k]))) {
      return text.slice(k).replace(/^[\s:：\-–—]+/, '').trim();
    }
  }
  return null;
}

/** Little words left out when headings are compared as sets of words ("Stages of product life cycle"). */
const HEADING_STOPWORDS = new Set(['of', 'the', 'a', 'an', 'is', 'are', 'in', 'at', 'for', 'each', 'does', 'do']);
/** Spellings that mean the same in a heading (after norm: apostrophes removed, lower case). */
const HEADING_SYNONYMS: Record<string, string[]> = {
  whats: ['what', 'is'], lifecycle: ['life', 'cycle'], plc: ['product', 'life', 'cycle'], pm: ['product', 'manager'], pms: ['product', 'manager'],
  thought: ['think'], thoughts: ['think'], thinking: ['think'],
};
/** The content words of a heading, each in its singular form (stages → stage, thinks → think, managers → manager). */
export function headingWords(s: string): Set<string> {
  const out = new Set<string>();
  for (const raw of wordsOf(s)) {
    for (const w of HEADING_SYNONYMS[raw] ?? [raw]) {
      if (HEADING_STOPWORDS.has(w)) continue;
      out.add(w.length > 3 && w.endsWith('s') && !w.endsWith('ss') ? w.slice(0, -1) : w);
    }
  }
  return out;
}

/**
 * Does this table cell hold the template heading? Exact, the heading plus more words, or its first words; or the
 * same words in another order or form ("Product life cycle stage" = "Stages of product life cycle", "What is
 * happening?" = "What's happening?"), possibly with a few more words.
 */
function headingMatches(cell: string, labelWords: string[]): boolean {
  const w = wordsOf(cell);
  if (!w.length) return false;
  if (startsWithWords(w, labelWords) || (startsWithWords(labelWords, w) && w.length >= Math.min(2, labelWords.length))) return true;
  const have = headingWords(cell);
  const want = headingWords(labelWords.join(' '));
  return want.size > 0 && have.size <= want.size + 3 && [...want].every((x) => have.has(x));
}

/** The cell matches the heading or one of its earlier wordings. */
const headingMatchesAny = (cell: string, alternatives: string[][]): boolean => alternatives.some((lw) => headingMatches(cell, lw));

const ENTRY_MARK_RE = /^\s*(?:[-–•●▪◦*·]|\(?\d{1,2}[.)\]]|\[\d{1,2}\])\s*/;

/** Other headings students use for the references section (only short heading lines count). */
const REFERENCE_ALIASES = [['reference'], ['sources'], ['bibliography'], ['works', 'cited']];

/** Does this paragraph start the references section? The template's own words always; an alias only as a heading. */
function isReferencesHeading(text: string, matchWords: string[]): boolean {
  const w = wordsOf(text);
  if (startsWithWords(w, matchWords)) return true;
  if (matchWords[0] !== 'references') return false;
  const short = w.length <= 6 || /^[^:]{1,60}:/.test(text);
  return short && REFERENCE_ALIASES.some((a) => startsWithWords(w, a));
}

// ---------------------------------------------------------------------------------------------------------------
// Extraction
// ---------------------------------------------------------------------------------------------------------------

interface HeaderHit { block: number; row: number; colIdx: (number | null)[]; score: number; width: number }

/** A heading-like cell: some text, at most 12 words. */
const isShortHeading = (text: string): boolean => { const n = wordsOf(text).length; return n >= 1 && n <= 12; };

/** The table row holding the most template headings (each heading in its own cell). */
function findHeader(blocks: Block[], labels: string[][][]): HeaderHit | null {
  let best: HeaderHit | null = null;
  for (let bi = 0; bi < blocks.length; bi++) {
    const b = blocks[bi];
    if (b.kind !== 'table') continue;
    const grid = toGrid(b.rows);
    const width = grid[0]?.length ?? 0;
    for (let r = 0; r < Math.min(3, grid.length); r++) {
      const used = new Set<number>();
      const colIdx: (number | null)[] = [];
      for (const lw of labels) {
        const j = grid[r].findIndex((c, i) => !used.has(i) && headingMatchesAny(c.text, lw));
        if (j >= 0) used.add(j);
        colIdx.push(j >= 0 ? j : null);
      }
      const score = colIdx.filter((x) => x !== null).length;
      // Headings reworded beyond recognition: when at least two headings are found in their own template
      // positions and the table has exactly the template's columns, the other columns are taken by position
      // (each must hold a short heading).
      if (score >= 2 && score < labels.length && width === labels.length
          && colIdx.every((j, k) => j === null || j === k)
          && colIdx.every((j, k) => j !== null || (!used.has(k) && isShortHeading(grid[r][k]?.text ?? '')))) {
        colIdx.forEach((j, k) => { if (j === null) colIdx[k] = k; });
      }
      if (score >= 2 && (best === null || score > best.score)) best = { block: bi, row: r, colIdx, score, width };
    }
  }
  return best;
}

export function extractAnswer(doc: DocxContent, spec: TemplateSpec): ExtractedAnswer {
  const { blocks } = doc;
  const columnsSpec = spec.table?.columns ?? [];
  const labels = columnsSpec.map((c) => [c.label, ...(c.aliases ?? [])].map(wordsOf).filter((w) => w.length > 0));
  const links = [...new Set(blocks.flatMap((b) => b.links))];

  // 1. The answer table: the heading row, then every row below it; a following table of the same width (the table
  //    split in two, with or without the heading repeated) continues it.
  const hit = columnsSpec.length ? findHeader(blocks, labels) : null;
  let tableStart = -1;
  let tableEnd = -1;
  let rows: string[][] | null = null;
  const columns: Record<string, string> = Object.fromEntries(columnsSpec.map((c) => [c.key, '']));
  if (hit) {
    tableStart = hit.block;
    tableEnd = hit.block;
    const bodies: GridCell[][][] = [toGrid((blocks[hit.block] as Extract<Block, { kind: 'table' }>).rows).slice(hit.row + 1)];
    for (let i = hit.block + 1; i < blocks.length; i++) {
      const b = blocks[i];
      if (b.kind === 'p') { if (!b.text.trim()) continue; break; }
      const grid = toGrid(b.rows);
      if ((grid[0]?.length ?? 0) !== hit.width) break;
      const first = grid[0] ?? [];
      const repeatsHeading = labels.every((lw, k) => hit.colIdx[k] === null || headingMatchesAny(first[hit.colIdx[k]!]?.text ?? '', lw));
      bodies.push(repeatsHeading ? grid.slice(1) : grid);
      tableEnd = i;
    }
    const out: string[][] = [];
    for (const grid of bodies) {
      for (const g of grid) {
        const cells = hit.colIdx.map((j) => (j === null ? '' : (g[j]?.text ?? '').trim()));
        if (cells.every((c) => c === '')) continue;
        const stage = hit.colIdx[0] === null ? null : g[hit.colIdx[0]];
        const continues = out.length > 0 && !!stage && (stage.coveredFromAbove || stage.text.trim() === '');
        if (continues) {
          const prev = out[out.length - 1];
          cells.forEach((c, k) => { if (c) prev[k] = prev[k] ? `${prev[k]}\n${c}` : c; });
        } else {
          out.push(cells);
        }
      }
    }
    rows = out;
    columnsSpec.forEach((c, k) => { columns[c.key] = out.map((r) => r[k]).filter(Boolean).join('\n\n'); });
  }
  const headingsFound = hit ? columnsSpec.filter((_, k) => hit.colIdx[k] !== null).map((c) => c.key) : [];
  const tableFound = !!hit && headingsFound.length === columnsSpec.length;

  // 2. References: the heading after the table (anywhere when there is no table), then every paragraph below it.
  const paraIdx = (from: number) => blocks.map((b, i) => ({ b, i })).filter((x) => x.i >= from && x.b.kind === 'p');
  let refAt = -1;
  let references = { found: false, text: '', entries: [] as string[] };
  if (spec.references) {
    const rw = wordsOf(spec.references.match ?? spec.references.label);
    const after = paraIdx(tableEnd + 1);
    const head = after.find((x) => x.b.kind === 'p' && isReferencesHeading(x.b.text, rw));
    if (head && head.b.kind === 'p') {
      refAt = head.i;
      const colon = head.b.text.indexOf(':');
      const first = colon >= 0 ? head.b.text.slice(colon + 1).trim() : '';
      const lines: string[] = first ? [first] : [];
      const refLinks: string[] = [...head.b.links];
      for (const b of blocks.slice(head.i + 1)) {
        if (b.kind === 'p') { if (b.text.trim()) lines.push(b.text.trim()); refLinks.push(...b.links); }
        else for (const row of b.rows) for (const c of row) lines.push(...c.paras);
      }
      const entries = lines.map((l) => l.replace(ENTRY_MARK_RE, '').trim()).filter(Boolean);
      // A link hidden behind text counts when the text shows fewer entries than there are links.
      const hidden = [...new Set(refLinks)].filter((u) => !entries.some((e) => e.includes(u)));
      references = { found: true, text: lines.join('\n'), entries: entries.length >= hidden.length ? entries : [...entries, ...hidden] };
    }
  }

  // 3. Fields: paragraphs above the table (anywhere when there is no table).
  const fieldBlocks = blocks
    .map((b, i) => ({ b, i }))
    .filter((x) => (tableStart < 0 || x.i < tableStart) && (refAt < 0 || x.i < refAt));
  const fields: Record<string, string | null> = {};
  for (const f of spec.fields) {
    const at = fieldBlocks.findIndex((x) => x.b.kind === 'p' && afterLabel(x.b.text, f.label) !== null);
    if (at < 0) { fields[f.key] = null; continue; }
    const first = fieldBlocks[at].b as Extract<Block, { kind: 'p' }>;
    const parts = [afterLabel(first.text, f.label) ?? ''];
    for (let j = at + 1; j < fieldBlocks.length; j++) {
      const b = fieldBlocks[j].b;
      if (b.kind !== 'p' || spec.fields.some((g) => afterLabel(b.text, g.label) !== null)) break;
      if (b.text.trim()) parts.push(b.text.trim());
    }
    fields[f.key] = parts.filter(Boolean).join('\n');
  }

  // 4. The whole answer in reading order.
  const lines: string[] = [];
  blocks.forEach((b, i) => {
    if (i === tableStart && rows) {
      rows.forEach((r, n) => {
        lines.push(`Row ${n + 1}`);
        r.forEach((c, k) => lines.push(`${columnsSpec[k].label}: ${c}`));
      });
      return;
    }
    if (i > tableStart && i <= tableEnd) return;
    if (b.kind === 'p') { if (b.text.trim()) lines.push(b.text.trim()); }
    else for (const row of b.rows) lines.push(row.map((c) => c.paras.join(' / ')).join(' | '));
  });

  return {
    words: wordsOf(doc.rawText).length,
    chars: doc.rawText.replace(/\s+/g, '').length,
    imageCount: doc.imageCount,
    text: lines.join('\n'),
    fields,
    table: { headingsFound, found: tableFound, columns, rows },
    references,
    links,
  };
}
