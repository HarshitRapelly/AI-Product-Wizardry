import { useEffect, useReducer } from 'react';
import { getCachedPhoto, loadPhoto, subscribePhoto } from '../services/profileFilesService';

/**
 * The signed-in student's profile photo link, shared by the Profile page and the sidebar badge (one request per
 * session, refreshed before the signed link expires). undefined = still loading, null = no photo.
 */
export function useMyPhoto(uid: string | null): string | null | undefined {
  const [, rerender] = useReducer((x: number) => x + 1, 0);
  useEffect(() => subscribePhoto(rerender), []);
  useEffect(() => {
    if (uid && getCachedPhoto(uid) === undefined) void loadPhoto(uid);
  });
  return uid ? getCachedPhoto(uid) : null;
}
