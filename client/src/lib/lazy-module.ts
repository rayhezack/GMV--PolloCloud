import { lazy, type ComponentType } from 'react';

const reloadKey = 'pollo:module-reload-at';
const reloadCooldown = 60_000;

export function isChunkLoadError(error: unknown): boolean {
  const message = error instanceof Error ? error.message : String(error);
  return /Failed to fetch dynamically imported module|Importing a module script failed|error loading dynamically imported module|Unable to preload CSS|Loading (?:CSS )?chunk .+ failed|does not provide an export named/i.test(
    message,
  );
}

// A blocked store must disable automatic reload, rather than create a reload loop.
export function reloadAfterChunkError(error: unknown): boolean {
  if (!isChunkLoadError(error) || !navigator.onLine) return false;
  try {
    const previous = Number(sessionStorage.getItem(reloadKey));
    if (previous && Date.now() - previous < reloadCooldown) return false;
    sessionStorage.setItem(reloadKey, String(Date.now()));
  } catch {
    return false;
  }
  window.location.reload();
  return true;
}

export async function loadModule<T>(load: () => Promise<T>): Promise<T> {
  try {
    return await load();
  } catch (error) {
    if (!isChunkLoadError(error)) throw error;
    // Retry a transient request before considering a document/version refresh.
    try {
      return await load();
    } catch (retryError) {
      reloadAfterChunkError(retryError);
      throw retryError;
    }
  }
}

export const lazyModule = <T extends ComponentType<any>>(load: () => Promise<{ default: T }>) =>
  lazy(() => loadModule(load));
