# TAVORA

Aplicación gastronómica multiempresa. Esta rama cubre identidad, empresas, sucursales y configuración operativa hasta la Fase 04. Requiere Node 22 y pnpm 10.11.0.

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

`pnpm dev` inicia desarrollo. `pnpm start` inicia standalone en localhost:3000. Docker Compose también publica el puerto local 3000; no ejecutar ambos simultáneamente. La ruta de salud comprueba el proceso.

El flujo de cuenta, alta, selector y configuración requiere Supabase con las migraciones aplicadas. Las pruebas integradas de GitHub Actions arrancan su propio Supabase desechable. Variables de autenticación y arranque en [la guía de despliegue](docs/specifications/TAVORA_DEPLOYMENT_GUIDE_v1.1.md).

Consulta el [estado del proyecto](docs/progress/STATUS.md) y el [acta de la Fase 04](docs/progress/phase-04-closure.md).
