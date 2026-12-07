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
