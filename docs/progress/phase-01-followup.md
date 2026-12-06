# Fase 01 — revisión incremental
Entrada: ZIP TAVORA_FASE_01(1), idéntico byte por byte en contenido al ZIP anterior (70 archivos). Se conserva documentación y código previo salvo cambios explícitos.

Cambios: proveedor TanStack Query, consulta real de health con validación Zod, estado de tema Zustand, iconos Lucide, botón reutilizable estilo shadcn (no instalación oficial), modo oscuro y foco, Dockerfile standalone no root y Compose local, límite de suma monetaria consistente con parser, dos pruebas Node y una E2E adicionales. Versiones nuevas propuestas sin comprobar registro ni advisories. Tema no persistente. No se añaden servicios de base de datos ni operaciones comerciales.

Evidencias: 10/10 pruebas Node y siete proyectos TypeScript sin dependencias externas aprobados; npm ping EAI_AGAIN, pnpm y Docker ausentes. No se ejecutó instalación, lockfile, build Next, typecheck web, ESLint, Vitest, Playwright, Docker, auditoría de dependencias ni CI remoto. No se certifica accesibilidad ni seguridad. Fase 01 permanece abierta. No se autoriza fase 02.

Siguiente: Node 22, corepack enable, pnpm install, revisar versiones y pnpm audit, pnpm typecheck, pnpm lint, pnpm test, pnpm build, pnpm exec playwright install chromium, pnpm test:smoke, docker compose up --build. Revisar CI con lockfile versionado. Resolver hallazgos de fase 00 aplicables.
