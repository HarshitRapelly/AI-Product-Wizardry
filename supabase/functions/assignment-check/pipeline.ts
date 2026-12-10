/**
 * The whole check of one uploaded file, in order:
 *   size → real file type (PDF, image, old .doc, password-protected … are refused) → ZIP safety (bombs, damage,
 *   macros) → Mammoth (HTML + raw text) → fields, table and references → the assignment's checks.
 * Only the steps before the checks can block a submission; a document without any typed text is blocked too, so a
 * failed or empty extraction is never stored as a valid answer.
 *
 * No Deno or Node APIs: index.ts passes npm:mammoth, tests/assignmentChecks.test.ts the mammoth package.
 */
import { htmlToBlocks, inspectZip, isEncryptedOle, readDocx, sniff, type FileKind, type MammothLike, type ZipLimits } from './docx.ts';
import { extractAnswer, type ExtractedAnswer, type TemplateSpec } from './extract.ts';
import { blockingResult, runChecks, submittable, type BlockingCode, type CheckConfig, type CheckResult, type UploadFacts } from './checks.ts';

export const DEFAULT_MAX_BYTES = 10 * 1024 * 1024;

export interface CheckInput {
  bytes: Uint8Array;
  fileName: string;
  productType: 'existing' | 'own_idea' | null;
  template: TemplateSpec;
  checks: CheckConfig[];
  fileRules: UploadFacts['fileRules'];
}

export interface CheckOutput {
  kind: FileKind;
  checks: CheckResult[];
  submittable: boolean;
  /** null when the file could not be read at all. */
  extracted: ExtractedAnswer | null;
}

export async function checkUpload(input: CheckInput, mammoth: MammothLike, zipLimits?: ZipLimits): Promise<CheckOutput> {
  const { bytes } = input;
  const max = Number(input.fileRules.max_bytes) || DEFAULT_MAX_BYTES;
  const kind = sniff(bytes);
  const refuse = (code: BlockingCode, extracted: ExtractedAnswer | null = null): CheckOutput =>
    ({ kind, checks: [blockingResult(code, max)], submittable: false, extracted });

  if (bytes.length > max) return refuse('too_large');
  if (kind === 'pdf') return refuse('pdf');
  if (kind === 'image') return refuse('image');
  if (kind === 'ole') return refuse(isEncryptedOle(bytes) ? 'password' : 'legacy_doc');
  if (kind !== 'zip') return refuse('not_docx');

  const zip = await inspectZip(bytes, zipLimits);
  if (!zip.ok) return refuse(zip.code === 'encrypted' ? 'password' : zip.code);

  let read;
  try {
    read = await readDocx(bytes, mammoth);
  } catch {
    return refuse('corrupted');
  }
  const extracted = extractAnswer({ blocks: htmlToBlocks(read.html), rawText: read.rawText, imageCount: read.imageCount }, input.template);
  if (extracted.words === 0) return refuse(extracted.imageCount > 0 ? 'images_only' : 'no_text', extracted);

  const columnLabels = Object.fromEntries((input.template.table?.columns ?? []).map((c) => [c.key, c.label]));
  const results = runChecks(extracted, input.checks, {
    fileName: input.fileName, productType: input.productType, fileRules: input.fileRules, columnLabels,
  });
  return { kind, checks: results, submittable: submittable(results), extracted };
}
