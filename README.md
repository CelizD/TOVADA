# TAVORA

Aplicación gastronómica multiempresa. `main` integra hasta la Fase 06: identidad, empresas, sucursales y configuración operativa (fases 02–04), catálogo (Fase 05, integración parcial) y POS con pedidos (Fase 06, integración técnica; aceptación pendiente). Consulta el [estado del proyecto](docs/progress/STATUS.md). Requiere Node 22 y pnpm 10.11.0.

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

El flujo de cuenta, alta, selector y configuración requiere Supabase con las migraciones aplicadas. Las pruebas integradas de GitHub Actions arrancan su propio Supabase desechable. Configura `SUPABASE_URL` y `SUPABASE_PUBLISHABLE_KEY` en el entorno del servidor. Para la recuperación de contraseña configura también `TAVORA_AUTH_ORIGIN` con el origen de la aplicación.

Para probar el catálogo localmente, consulta la [guía de prueba de la Fase 05](docs/progress/phase-05-catalog-modifiers.md); para el POS, la [guía de la Fase 06](docs/progress/phase-06-pos-cart.md). Consulta también el [acta de la Fase 04](docs/progress/phase-04-closure.md).

## Licencia

El código propio de TAVORA se distribuye bajo la [PolyForm Noncommercial License 1.0.0](LICENSE) (`PolyForm-Noncommercial-1.0.0`). Se permite el uso, modificación y distribución para los fines autorizados por la licencia. El uso comercial fuera de dichos fines requiere una licencia comercial separada del titular de los derechos. Las dependencias de terceros conservan sus licencias respectivas.

Este proyecto es de código fuente disponible (*source-available*), no software de código abierto según la definición de la OSI. No se concede una licencia sobre marcas comerciales.
