import { useSyncExternalStore } from 'react';

function subscribe(update: () => void) {
  window.addEventListener('online', update);
  window.addEventListener('offline', update);
  return () => {
    window.removeEventListener('online', update);
    window.removeEventListener('offline', update);
  };
}

const browserOnline = () => navigator.onLine;
const serverOnline = () => true;

export function useOnline() {
  return useSyncExternalStore(subscribe, browserOnline, serverOnline);
}

const noSubscription = () => () => {};

/**
 * False in the server render and until React has hydrated the page, so a button
 * rendered by the server is not clickable before its handler is attached.
 */
export function useHydrated() {
  return useSyncExternalStore(
    noSubscription,
    () => true,
    () => false,
  );
}
