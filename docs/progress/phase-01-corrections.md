# Correcciones de auditoría — fase 01
Base: archivo Git del commit 3eb25a0bda033bb205a4c8681582a28a87776a1e.

- AUD-04: validación de moneda, tipo bigint y límites de ambos operandos y formato. Tres pruebas Node nuevas.
- AUD-05: script web start usa launcher standalone existente.
- AUD-07: botón nativo no envía formularios por defecto; asChild no recibe type del wrapper. Validación web pendiente.
- AUD-09: 17 casos de mapeo HTTP y requestId agregados; Vitest pendiente.
- AUD-03: README y progreso actualizados.
- AUD-01/02: manifiestos históricos preservados y manifiesto actual regenerado. No se afirma que los archivos modificados sean idénticos a la documentación original.
- AUD-06/08/10/11/12: pendientes (tokens, APT, fuente Inter, formato, accesibilidad manual y Docker). No se cambian dependencias sin verificar compatibilidad.

Pruebas ejecutadas: Node 13/13, TypeScript global 7/7. No se dispone de pnpm ni Docker en este entorno; no se ejecutaron Vitest, Playwright, ESLint, Next build ni auditorías actuales. La fase permanece abierta.
