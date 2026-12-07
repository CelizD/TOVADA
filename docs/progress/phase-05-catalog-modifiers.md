# Fase 05 · RD-05.02

El catálogo permite crear grupos de modificadores en borrador, fijar mínimo y máximo de selecciones, añadir opciones con recargos exactos en MXN o USD, asignar grupos a productos y marcar dos opciones del mismo grupo como incompatibles. Los cambios de opciones, asignaciones y exclusiones comprueban la versión del grupo y se guardan en una sola transacción. Las exclusiones son simétricas y solo existen una vez por par.

La base verifica alcance de empresa, referencias compuestas, sesión activa, segundo factor si está habilitado y permisos `modifier-groups.read/write`. Los propietarios iniciales reciben los permisos de empresa. La validación de una selección cuenta la cantidad de opciones, aplica mínimo y máximo y rechaza referencias ajenas o pares incompatibles. El consumo de ingredientes al confirmar pedidos depende de recetas y POS, por lo que AT-11 queda pendiente de esa integración.

## Cómo probar el corte

1. Usa un Supabase local desechable con las migraciones de la rama aplicadas. Crea una cuenta confirmada de prueba en Supabase Auth.
2. En la terminal de la aplicación, configura `SUPABASE_URL` y `SUPABASE_PUBLISHABLE_KEY` con los valores del stack local. Con Node 22, ejecuta `pnpm install --frozen-lockfile` y `pnpm dev` en la raíz.
3. Entra en `/auth`, da de alta una empresa, selecciona su sucursal y abre **Catálogo**. Crea una categoría, un producto y una variante.
4. En **Modificadores**, crea el grupo «Leche» con mínimo 1 y máximo 2. Agrega «Entera» con recargo cero y «Avena» con 8.25 MXN. Asigna el grupo al producto y agrega una exclusión entre ambas opciones.
5. Recarga la página del grupo y comprueba opciones, asignación y exclusión. Para probar el flujo automatizado, detén el servidor de desarrollo y usa `pnpm test:smoke catalog-drafts.spec.ts` tras `pnpm build`, con Chromium instalado, Supabase local y `TAVORA_AUTH_ORIGIN=http://127.0.0.1:3000`.

El CI cubre el catálogo usando identidades sintéticas y Supabase desechable. Para seguir probando el corte, usa las guías de [precios, listas y disponibilidad](phase-05-catalog-operating-revisions.md) y de [publicación y archivado](phase-05-catalog-lifecycle.md).
