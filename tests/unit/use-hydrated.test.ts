import { createRequire } from 'node:module';
import { describe, expect, it } from 'vitest';
import { useHydrated } from '../../apps/web/src/app/pos/use-online';

// react is a dependency of apps/web, not of the workspace root.
const web = createRequire(
  new URL('../../apps/web/package.json', import.meta.url),
);
const { createElement } = web('react') as typeof import('react');
const { renderToString } = web(
  'react-dom/server',
) as typeof import('react-dom/server');

function Probe() {
  return createElement('span', null, String(useHydrated()));
}

describe('useHydrated', () => {
  it('is false in the server render so server-rendered buttons start disabled', () => {
    expect(renderToString(createElement(Probe))).toContain('false');
  });
});
