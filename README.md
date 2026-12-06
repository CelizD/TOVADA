# TAVORA — Phase 01 (partial implementation)
Source foundation, not production software. Node 22 and Corepack required. Dependency versions are provisional and must be reviewed for security and availability.

```sh
corepack enable
pnpm install
pnpm typecheck
pnpm lint
pnpm test
pnpm build
pnpm exec playwright install chromium
pnpm test:smoke
pnpm dev
```
Commit the generated pnpm-lock.yaml after review; subsequent installs must use --frozen-lockfile. CI deliberately fails without the lockfile. No external credentials required. Health reports process only, not database readiness. No commercial modules, auth, DB, worker queue, offline writes or deployments are enabled. The money helper handles two-decimal settlement amounts only; it is not the financial engine. Inter uses system fallback until font assets are approved. shadcn, Zod, Zustand, TanStack Query and Docker remain pending integration. See docs/progress/phase-01.md.

## Revisión incremental de fase 01
Consultar `docs/progress/phase-01-followup.md` antes de ejecutar. Docker requiere generar y revisar primero el lockfile. `docker compose up --build` expone únicamente el puerto local 3000. No hay base de datos conectada.

## Revisión final candidata
Ejecutar `pnpm install --frozen-lockfile`, `pnpm audit`, `pnpm audit --prod`, `pnpm typecheck`, `pnpm lint`, `pnpm test`, `pnpm build`, `pnpm test:smoke`. `pnpm start` ejecuta el artefacto standalone local. Véase docs/progress/phase-01-final-review.md.
