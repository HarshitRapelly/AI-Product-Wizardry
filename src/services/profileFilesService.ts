import { supabase, supabaseConfigError } from '../lib/supabase';

/**
 * Profile photo and resume (migration 20261209003900). Both live in PRIVATE Storage buckets, one fixed file per
 * student in their own folder — the database policies let a student reach only <their id>/photo.jpg and
 * <their id>/resume.pdf. Files are opened through short-lived signed links, never public URLs.
 */

const PHOTO_BUCKET = 'profile-photos';
const RESUME_BUCKET = 'resumes';
const photoPath = (uid: string) => `${uid}/photo.jpg`;
const resumePath = (uid: string) => `${uid}/resume.pdf`;
const LINK_SECONDS = 60 * 60; // signed links last an hour

export const PHOTO_MAX_INPUT_BYTES = 10 * 1024 * 1024; // what the student may pick (it is resized before upload)
export const PHOTO_TYPES = ['image/jpeg', 'image/png', 'image/webp'] as const;
export const RESUME_MAX_BYTES = 5 * 1024 * 1024;

export type FileResult<T> = { ok: true; value: T } | { ok: false; message: string };

const NOT_READY = 'Uploads are not available yet. Please try again later.';
const NETWORK = "Couldn't reach the server. Check your connection and try again.";

function storageMessage(err: unknown, fallback: string): string {
  const msg = err instanceof Error ? err.message : typeof err === 'object' && err && 'message' in err ? String((err as { message: unknown }).message) : '';
  if (/bucket not found/i.test(msg)) return NOT_READY;
  if (/row-level security|unauthorized|not allowed|403/i.test(msg)) return 'Your session has expired. Please sign in again.';
  if (/exceeded the maximum allowed size|payload too large|413/i.test(msg)) return 'This file is too large.';
  if (/mime type|invalid_mime_type/i.test(msg)) return 'This type of file is not accepted.';
  if (/failed to fetch|network|load failed/i.test(msg)) return NETWORK;
  return fallback;
}

// ---------------------------------------------------------------------------------------------
// Profile photo
// ---------------------------------------------------------------------------------------------

/** Signed link to the student's photo, or null when they have none. */
export async function fetchMyPhotoUrl(uid: string): Promise<string | null> {
  if (!supabase) return null;
  try {
    const { data, error } = await supabase.storage.from(PHOTO_BUCKET).createSignedUrl(photoPath(uid), LINK_SECONDS);
    return error || !data?.signedUrl ? null : data.signedUrl;
  } catch {
    return null;
  }
}

/**
 * Square 400×400 JPEG from the chosen picture. Portrait photos are cropped a little above the centre, so faces
 * near the top are kept. Browsers apply the photo's EXIF rotation when decoding.
 */
async function toSquareJpeg(file: File, size = 400): Promise<Blob> {
  const url = URL.createObjectURL(file);
  try {
    const img = await new Promise<HTMLImageElement>((resolve, reject) => {
      const i = new Image();
      i.onload = () => resolve(i);
      i.onerror = () => reject(new Error('decode'));
      i.src = url;
    });
    const w = img.naturalWidth;
    const h = img.naturalHeight;
    const side = Math.min(w, h);
    const sx = (w - side) / 2;
    const sy = h > w ? (h - side) * 0.25 : (h - side) / 2;
    const canvas = document.createElement('canvas');
    canvas.width = size;
    canvas.height = size;
    const ctx = canvas.getContext('2d');
    if (!ctx) throw new Error('canvas');
    ctx.imageSmoothingQuality = 'high';
    ctx.fillStyle = '#ffffff'; // transparent PNGs get a white background
    ctx.fillRect(0, 0, size, size);
    ctx.drawImage(img, sx, sy, side, side, 0, 0, size, size);
    return await new Promise<Blob>((resolve, reject) => canvas.toBlob((b) => (b ? resolve(b) : reject(new Error('encode'))), 'image/jpeg', 0.86));
  } finally {
    URL.revokeObjectURL(url);
  }
}

/** Checks, resizes and uploads a new photo (replacing the old one). Returns a fresh signed link. */
export async function uploadMyPhoto(uid: string, file: File): Promise<FileResult<string>> {
  if (!supabase) return { ok: false, message: supabaseConfigError ?? NOT_READY };
  if (!(PHOTO_TYPES as readonly string[]).includes(file.type)) return { ok: false, message: 'Choose a JPG, PNG or WebP picture.' };
  if (file.size > PHOTO_MAX_INPUT_BYTES) return { ok: false, message: 'This picture is larger than 10 MB. Choose a smaller one.' };
  let blob: Blob;
  try {
    blob = await toSquareJpeg(file);
  } catch {
    return { ok: false, message: "This picture couldn't be read. Try another JPG or PNG." };
  }
  try {
    const { error } = await supabase.storage.from(PHOTO_BUCKET)
      .upload(photoPath(uid), blob, { upsert: true, contentType: 'image/jpeg', cacheControl: '60' });
    if (error) return { ok: false, message: storageMessage(error, "Your photo couldn't be saved. Please try again.") };
    const url = await fetchMyPhotoUrl(uid);
    if (!url) return { ok: false, message: "Your photo was saved but couldn't be shown. Refresh the page." };
    return { ok: true, value: url };
  } catch (err) {
    return { ok: false, message: storageMessage(err, "Your photo couldn't be saved. Please try again.") };
  }
}

export async function removeMyPhoto(uid: string): Promise<FileResult<null>> {
  if (!supabase) return { ok: false, message: supabaseConfigError ?? NOT_READY };
  try {
    const { error } = await supabase.storage.from(PHOTO_BUCKET).remove([photoPath(uid)]);
    if (error) return { ok: false, message: storageMessage(error, "Your photo couldn't be removed. Please try again.") };
    return { ok: true, value: null };
  } catch (err) {
    return { ok: false, message: storageMessage(err, "Your photo couldn't be removed. Please try again.") };
  }
}

// Shared photo link (Profile page + the profile badge in the sidebar), fetched once per student and kept fresh.
type PhotoState = { uid: string; url: string | null; at: number };
let photoCache: PhotoState | null = null;
let photoLoading: Promise<string | null> | null = null;
const photoListeners = new Set<() => void>();

export function getCachedPhoto(uid: string): string | null | undefined {
  if (!photoCache || photoCache.uid !== uid) return undefined;
  if (Date.now() - photoCache.at > (LINK_SECONDS - 300) * 1000) return undefined; // link about to expire
  return photoCache.url;
}
export function setCachedPhoto(uid: string, url: string | null) {
  photoCache = { uid, url, at: Date.now() };
  photoListeners.forEach((l) => l());
}
export function subscribePhoto(listener: () => void): () => void {
  photoListeners.add(listener);
  return () => { photoListeners.delete(listener); };
}
/** Loads the photo link once (concurrent callers share the request). */
export function loadPhoto(uid: string): Promise<string | null> {
  const cached = getCachedPhoto(uid);
  if (cached !== undefined) return Promise.resolve(cached);
  if (!photoLoading) {
    photoLoading = fetchMyPhotoUrl(uid).then((url) => { setCachedPhoto(uid, url); return url; }).finally(() => { photoLoading = null; });
  }
  return photoLoading;
}

// ---------------------------------------------------------------------------------------------
// Resume
// ---------------------------------------------------------------------------------------------

export interface ResumeInfo {
  sizeBytes: number | null;
  updatedAt: string | null;
  /** Signed link (an hour). */
  url: string;
}

/** The student's resume, or null when they have none. */
export async function fetchMyResume(uid: string): Promise<FileResult<ResumeInfo | null>> {
  if (!supabase) return { ok: true, value: null };
  try {
    const bucket = supabase.storage.from(RESUME_BUCKET);
    const { data: link, error } = await bucket.createSignedUrl(resumePath(uid), LINK_SECONDS);
    if (error || !link?.signedUrl) {
      if (/not found|404|bucket/i.test(error?.message ?? '')) return { ok: true, value: null };
      return { ok: false, message: storageMessage(error, "Your resume couldn't be loaded.") };
    }
    let sizeBytes: number | null = null;
    let updatedAt: string | null = null;
    try {
      const { data: info } = await bucket.info(resumePath(uid));
      const i = (info ?? {}) as Record<string, unknown>;
      sizeBytes = typeof i.size === 'number' ? i.size : null;
      updatedAt = typeof i.lastModified === 'string' ? i.lastModified : typeof i.updatedAt === 'string' ? i.updatedAt : null;
    } catch { /* size and date are optional */ }
    return { ok: true, value: { sizeBytes, updatedAt, url: link.signedUrl } };
  } catch (err) {
    return { ok: false, message: storageMessage(err, "Your resume couldn't be loaded.") };
  }
}

/** Uploads (or replaces) the resume PDF. */
export async function uploadMyResume(uid: string, file: File): Promise<FileResult<ResumeInfo>> {
  if (!supabase) return { ok: false, message: supabaseConfigError ?? NOT_READY };
  const isPdf = file.type === 'application/pdf' || (!file.type && /\.pdf$/i.test(file.name));
  if (!isPdf) return { ok: false, message: 'Upload your resume as a PDF file.' };
  if (file.size > RESUME_MAX_BYTES) return { ok: false, message: 'Your resume is larger than 5 MB. Please upload a smaller PDF.' };
  try {
    const { error } = await supabase.storage.from(RESUME_BUCKET)
      .upload(resumePath(uid), file, { upsert: true, contentType: 'application/pdf', cacheControl: '60' });
    if (error) return { ok: false, message: storageMessage(error, "Your resume couldn't be uploaded. Please try again.") };
    const r = await fetchMyResume(uid);
    if (!r.ok || !r.value) return { ok: true, value: { sizeBytes: file.size, updatedAt: new Date().toISOString(), url: '' } };
    return { ok: true, value: r.value };
  } catch (err) {
    return { ok: false, message: storageMessage(err, "Your resume couldn't be uploaded. Please try again.") };
  }
}

export async function removeMyResume(uid: string): Promise<FileResult<null>> {
  if (!supabase) return { ok: false, message: supabaseConfigError ?? NOT_READY };
  try {
    const { error } = await supabase.storage.from(RESUME_BUCKET).remove([resumePath(uid)]);
    if (error) return { ok: false, message: storageMessage(error, "Your resume couldn't be removed. Please try again.") };
    return { ok: true, value: null };
  } catch (err) {
    return { ok: false, message: storageMessage(err, "Your resume couldn't be removed. Please try again.") };
  }
}
