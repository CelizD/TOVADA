# Fase 03 — Acta de cierre técnico

- Fecha de evidencia UTC: 2026-12-07.
- Rama: `feature/fase-3`. Base de fase: `773d9ea3662fd0ff2399c78e0071e6ee4ed7d7ca`.
- Estado técnico: `verified`. Alcance RD-03.01–04, FR-31 y AT-X12.

| Entrega                                           | Evidencia                                                                                                         |
| ------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------- |
| RD-03.01 · Login, recuperación y sesiones         | [CI #51](https://github.com/CelizD/TOVADA/actions/runs/47733332022)                                               |
| RD-03.02 · Roles, permisos y alcance por sucursal | [CI #52](https://github.com/CelizD/TOVADA/actions/runs/47734613371)                                               |
| RD-03.03 · Revocación y segundo factor TOTP       | [CI #54](https://github.com/CelizD/TOVADA/actions/runs/47736592673)                                               |
| RD-03.04 · Accesos negativos, auditoría y AT-X12  | [CI #55](https://github.com/CelizD/TOVADA/actions/runs/47737898031) en `241998fadb3616d973c9243576a558ef95b7f6c0` |

## Evidencia de AT-X12

En Supabase aislado, un usuario pudo consultar sus asignaciones con
`roles.read`. Tras retirar ese permiso, la misma operación con el JWT original
devolvió una denegación y ninguna asignación. El permiso independiente
`orders.read` y el acceso legítimo de la otra empresa siguieron vigentes.
La auditoría confirmó la secuencia lectura permitida, retiro del permiso y
lectura denegada, además de la integridad append-only y el rollback atómico.

El archivo `authorization-audit.json` está en la
[evidencia de seguridad de CI #55](https://github.com/CelizD/TOVADA/actions/runs/47737898031/artifacts/16024609627).
El runner verificó su checksum dentro del manifiesto de evidencias. El
manifiesto raíz `SHA256SUMS.txt` cubre el código, las migraciones, las pruebas
y el acta versionada.

## Integración y alcance ambiental

La integración autorizada se realiza por PR de `feature/fase-3` a `main`,
con CI verde sobre el candidato y comprobación posterior del commit de merge
en `main`. Los resultados de integración quedan registrados en GitHub.
Las migraciones se aplican al Supabase desechable del runner. La autorización
comprende código y CI, con producción fuera de alcance.

Se mantienen como controles operativos pendientes la recuperación de un
autenticador perdido, la definición de retención y la exportación de auditoría
a un destino independiente. Fase 04 es un alcance separado.
