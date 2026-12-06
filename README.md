# TAVORA — Fase 01, candidato de cierre
Base técnica, no producto listo para producción. Node 22 y pnpm 10.11.0.

```sh
corepack enable
pnpm install --frozen-lockfile
pnpm audit
pnpm audit --prod
pnpm typecheck
pnpm exec eslint . --max-warnings 0
pnpm test
pnpm build
pnpm exec playwright install chromium
pnpm test:smoke
pnpm start
```

`pnpm dev` inicia desarrollo. `pnpm start` inicia standalone en localhost:3000. Docker Compose también publica el puerto local 3000; no ejecutar ambos simultáneamente. Health verifica solo el proceso. No hay autenticación, base de datos, cola activa ni módulos comerciales habilitados. El dinero de dos decimales no constituye el motor financiero completo.

Consultar `docs/progress/phase-01.md` y `docs/progress/phase-01-corrections.md`. La fase 02 no está autorizada.
