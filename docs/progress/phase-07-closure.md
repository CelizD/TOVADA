# Fase 07 · Expediente de aceptación (caja, pagos y devoluciones)

- Fecha UTC: 2026-12-09
- Rama y commit base: `main` en `5f5abca` (PR #18). Último PR de la fase.
- Estado normativo: **implementing**; el código previsto está integrado, la fase **no está aceptada**. No autoriza producción, cobros reales ni uso fiscal.
- Alcance: RD-07.01 a RD-07.04 (efectivo en USD y MXN, devoluciones, cierre de turno, libro de asientos de caja). Fuera de alcance por decisión: cierre ciego, tarjeta, pagos mixtos con propina separada, ingreso reconocido al cumplimiento.
- Documentos leídos: AGENTS.md, ADR-018, ADR-019, REGISTER, registros `phase-07-*.md`. No se reconstruyó ninguna especificación de memoria.

## 1. Qué se entregó y dónde

| Corte | PR (commit de fusión) | Contenido | Registro |
|---|---|---|---|
| RD-07.01 / 02 | #9 (`2c1b667`) | caja, apertura de turno, cobro en efectivo | [cash-sessions](phase-07-cash-sessions.md), [payment-foundation](phase-07-payment-foundation.md) |
| RD-07.03 cortes 1–5 | #10–#14 (`7521e8e`…`c2831d6`) | devoluciones de efectivo, rutas HTTP, panel POS, reembolsos inciertos, cancelación | [refunds](phase-07-refunds.md) |
| RD-07.04 A y A2 | #15, #16 (`95d259d`, `85928b2`) | cierre de turno, carrera cierre/cobro, panel de turno | [cash-close](phase-07-cash-close.md) |
| RD-07.04 B, C y decisiones de devoluciones | #17 (`6494357`) | libro de asientos y USD manual, tope de autoaprobación y vencimiento, umbral de motivo, conciliación | cash-close, refunds |
| Interfaz de umbral y conciliación | #18 (`5f5abca`) | panel «Control de caja» | cash-close |

Migraciones de la fase (todas reproducibles desde cero; **solo aplicadas en bases desechables de CI y local**, ninguna en un ambiente remoto): `20261207124500` a `20261209160000` (11 archivos, ver `supabase/migrations/`).

## 2. Evidencia

| Evidencia | Resultado |
|---|---|
| Suites SQL `tests/security/phase07-*.sql` (6 suites) y carreras `scripts/check-phase07-*.sh` (4) | Ejecutadas por CI en cada PR; CI verde en #17 (`1b2a8d1`) y #18 (`f40260d`) |
| Pruebas unitarias | 76 pasan (CI y local) |
| E2E `tests/e2e/pos-cart.spec.ts` con axe | Verde en CI: cierre con respuesta perdida, tasas, umbral y conciliación |
| Mutaciones | Detectadas por las pruebas del libro (4) y de la carrera de cierre; la deriva de conciliación y el formato de importes tienen prueba que falla sin la corrección |
| Defectos hallados por CI y corregidos | prueba de deriva y lectura del libro sin filtro de tenant; E2E de aislamiento con tenant propio; importes de conciliación sin dos decimales (503); migración sin rol propietario |

## 3. Pendiente para aceptar la fase (decisiones y trabajo ajeno al código)

1. **Validación contable de ADR-019** (plantillas de asientos, plan de cuentas, FX manual sin revaluación, redondeo): sin ella no hay uso contable.
2. **Validación técnica de ADR-018** (contrato de devoluciones): aprobado provisionalmente por el propietario.
3. **Proveedor real de devoluciones (ADR-011):** sin contrato ni sandbox no se implementa ni se certifica; no se habilitan cobros reales.
4. **E2E de aprobar y entregar con TOTP real (AAL2):** no existe; la prueba SQL simula AAL2 por claim. Requiere segundo usuario y flujo MFA de Supabase.
5. **Permiso `cash.close` para cajeros:** asignación de rol por administración; decisión del propietario.
6. **Retiros, reapertura y revaluación de USD**, reconocimiento de ingreso al cumplimiento (fase 10 en adelante): fuera de alcance, sin diseño aprobado.
7. **Aprobación formal de la fase y de ADR-018/019** por el propietario, con aprobador y fecha en el REGISTER.
8. Migraciones aún sin aplicar en staging/producción; requieren plan de restauración y autorización específica.

## 4. Riesgos conocidos

- El libro no reconoce ingreso ni separa propinas; una lectura contable ingenua puede confundir cobro con ingreso.
- Conciliación solo cubre los últimos 100 turnos con asientos y turnos posteriores a la activación del libro.
- Cinco suites SQL antiguas (restore-isolation, phase04-*, phase03-audit, core-rls) no corren en el arnés local; solo CI las ejecuta.
- Sin pruebas de carga, sin hardware de caja certificado, sin offline (fase 21).

## 5. Continuidad

Cambios locales ajenos preservados: ninguno. Próxima tarea sin ejecutar: según decisiones 1–7 (la fase 08, mesas y reservas, no depende de ellas).
