# Fase 05 · RD-05.01

- Base en `main`: `7e37aa8bbe8e8065bc840d49c1b712a2621a76d2`, validada en [CI #70](https://github.com/CelizD/TOVADA/actions/runs/47779897471).
- Alcance: alta y consulta de borradores de categorías, productos y variantes. Cobertura inicial de FR-08–10, BRD-011/019 y SECX-010–018/021.
- Entorno: migración aditiva validada en una base desechable. El candidato se verifica mediante el CI de `feature/fase-5`.

En **Mi cuenta → Catálogo**, selecciona primero la empresa y sucursal para abrir el catálogo de esa empresa. Puedes crear categorías principales y subcategorías, elegir categoría y tipo al crear un producto, y registrar variantes para un producto existente. La lista usa un cursor estable por identificador.

Los borradores guardan su creador y versión. Una reserva única de SKU por empresa vincula cada SKU a un producto o variante. El comando normaliza mayúsculas y espacios exteriores, valida relaciones de la misma empresa y guarda la reserva junto con el borrador. Un duplicado devuelve conflicto y revierte ambos cambios. Los identificadores vinculados usan claves foráneas compuestas. El alta solo vincula categorías existentes y no cambia una categoría superior ya guardada.

Las vistas y el RPC internos de Data API exigen sesión activa y permisos de catálogo de empresa. Cada recurso tiene permisos independientes de lectura y escritura, asignados inicialmente a los propietarios de empresa. El RPC también comprueba el segundo factor cuando está habilitado. Los permisos de sucursal por sí solos no conceden escritura sobre el catálogo central.

Las pruebas SQL verifican alta, referencias cruzadas, el registro de SKU compartido, rollback e independencia entre empresas. La prueba de navegador verifica creación, conflicto y persistencia. Los modificadores, precios, disponibilidad, publicación y archivado se completan en RD-05.02–04. Constituyen puertas posteriores de la fase, junto con los AT de venta histórica y publicación que los requieren.
