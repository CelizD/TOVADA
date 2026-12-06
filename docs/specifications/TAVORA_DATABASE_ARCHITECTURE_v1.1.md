# TAVORA | Database Architecture v1.1

Especificación física propuesta · PostgreSQL / Supabase · 5 diciembre 2026

## 0. Contrato normativo
Complementa TAVORA_Master_Specification_v1.1.md (MS), especialmente §§3–12, y TAVORA_MASTER_PROMPT_v1.1.md. No modifica sus reglas. Los identificadores DB son requisitos verificables. Este documento define el esquema objetivo; no es una migración ejecutable ni evidencia de despliegue. Las decisiones pendientes de MS §24 siguen abiertas.

## 1. Arquitectura y convenciones
DB-01. Una base compartida con aislamiento por tenant y sucursal; no crear una base por giro. PostgreSQL 15+ como mínimo propuesto, versión efectiva fijada tras validar proveedor. Esquemas: core (identidad), catalog, sales, inventory, finance, crm, workforce, fiscal, platform, ops, api (superficie expuesta). auth.users pertenece al proveedor. No exponer esquemas internos en Data API. Exponer exclusivamente vistas y comandos revisados; RLS en tablas empresariales incluso privadas. El worker usa identidad restringida, no credenciales administrativas generales.

Diccionario: U=uuid; T=text; B=boolean; I=integer; L=bigint; D=date; Z=timestamptz; Q=numeric(20,6); C=numeric(20,8); M=numeric(20,6); J=jsonb; X=char(3) ISO 4217. Campos sin ? son NOT NULL; ? significa nullable. ref(tabla) significa UUID FK. Toda tabla empresarial tiene id U PK default gen_random_uuid(), tenant_id U NOT NULL FK core.tenants, UNIQUE(tenant_id,id), created_at Z default now(). Tablas mutables añaden updated_at Z, version L default 1 CHECK(version>0), created_by U? y updated_by U? referidos a membresía del mismo tenant. Las tablas de sucursal tienen branch_id obligatorio salvo indicación explícita y UNIQUE(tenant_id,branch_id,id) cuando son destino de FK de sucursal. Todas las referencias entre registros empresariales incluyen tenant_id; cuando el padre pertenece a sucursal, incluyen branch_id también, salvo transferencias explícitas. Las referencias de actor conservan membresía archivada. Las tablas globales marcadas G no tienen tenant_id; las tablas append-only marcadas A no tienen updated_at/version. No usar JSON para sustituir relaciones, importes, permisos o estados.

DB-02. UTC para instantes, zona IANA por sucursal, business_date D calculada al confirmar según corte comercial local y congelada. No usar float para dinero. Moneda base del tenant inmutable después del primer asiento salvo migración contable aprobada; sucursal puede operar otras monedas. Tipo de cambio expresa unidades base por unidad extranjera, >0. Redondeo por moneda y reglas fiscales versionadas. No borrar en cascada ventas, pagos, lotes, asientos o auditoría. Catálogos con status active/archived; unicidad de SKU no se recicla por defecto. Todas las FK indexadas; CHECK para cantidades, fechas y estados; invariantes entre filas mediante comandos transaccionales.

## 2. Diccionario físico objetivo
Cada fila declara campos adicionales al contrato común. Los nombres de tabla se califican con el esquema del encabezado. Las referencias abreviadas se resuelven por dominio; las tablas puente conservan PK técnica y UNIQUE natural. Las restricciones de §3–8 son parte del diccionario.

### 2.1 core

| Tabla | Columnas específicas | Restricción / propósito |
|---|---|---|
| tenants G | name T, slug T unique, status T, base_currency X, locale T, settings J | Empresa y configuración base |
| profiles G | user_id U unique FK auth.users, display_name T, locale T | Perfil sin privilegios |
| branches | code T, name T, timezone T, business_cutoff time, currency X, status T, address J | Unique tenant/code |
| memberships | user_id U FK auth.users, status T, invited_at Z?, accepted_at Z? | Unique tenant/user |
| branch_memberships | membership_id ref(memberships), branch_id ref(branches) | Unique tenant/member/branch |
| roles | code T, name T, scope T, status T | Unique tenant/code |
| permissions G | code T unique, description T | Catálogo recurso.acción |
| role_permissions | role_id ref(roles), permission_id ref(permissions) | Unique role/permission |
| membership_roles | membership_id ref(memberships), role_id ref(roles), branch_id ref(branches)? | Alcance explícito; unicidad incluyendo NULL |
| invitations | email T, token_hash T unique, expires_at Z, accepted_at Z?, role_id ref(roles), branch_id ref(branches)? | Token de un uso |

### 2.2 catalog

| Tabla | Columnas específicas | Restricción / propósito |
|---|---|---|
| categories | parent_id ref(categories)?, name T, sort_order I, status T | Sin ciclos |
| products | category_id ref(categories), sku T, name T, description T?, type T, status T, tax_rule_id ref(fiscal.tax_rules) | Unique tenant/SKU |
| variants | product_id ref(products), sku T, name T, price M, currency X, stock_item_id ref(inventory.stock_items)?, status T | Precio >=0 |
| sku_registry | sku T, product_id ref(products)?, variant_id ref(variants)? | Unique tenant/SKU; exactamente un destino |
| product_media | product_id ref(products), object_key T, sort_order I | Storage privado o publicación controlada |
| price_lists | name T, currency X, valid_from Z, valid_to Z?, status T | Vigencia ordenada |
| branch_prices | branch_id ref(branches), variant_id ref(variants), price_list_id ref(price_lists), price M | Unique branch/variant/list |
| channel_availability | branch_id ref(branches), variant_id ref(variants), channel T, enabled B | Unique branch/variant/channel |
| modifier_groups | name T, min_select I, max_select I, status T | 0 <= min <= max |
| modifier_options | group_id ref(modifier_groups), name T, price_delta M, status T | Validar total no negativo |
| product_modifier_groups | product_id ref(products), group_id ref(modifier_groups), sort_order I | Unique product/group |
| modifier_exclusions | option_id ref(modifier_options), excluded_id ref(modifier_options) | Sin autorreferencia |
| allergens G | code T unique, name T | Catálogo global |
| product_allergens | product_id ref(products), allergen_id ref(allergens), declaration T | Unique product/allergen |
| combo_components | variant_id ref(variants), component_variant_id ref(variants), quantity Q | Sin ciclos |

### 2.3 inventory

| Tabla | Columnas específicas | Restricción / propósito |
|---|---|---|
| units G | code T unique, dimension T, factor C | Factor positivo a unidad canónica |
| stock_items | sku T, name T, base_unit_id ref(units), kind T, valuation_method T, track_lots B, status T | Unique tenant/SKU |
| ingredients | stock_item_id ref(stock_items), density C?, yield_factor C? | Unique stock_item |
| recipes | variant_id ref(catalog.variants)?, output_item_id ref(stock_items)?, name T | Al menos un destino |
| recipe_versions | recipe_id ref(recipes), revision I, yield_qty Q, status T, published_at Z? | Unique recipe/revision |
| recipe_lines | recipe_version_id ref(recipe_versions), stock_item_id ref(stock_items)?, subrecipe_version_id ref(recipe_versions)?, qty Q, unit_id ref(units), mode T | Exactamente un componente |
| modifier_recipe_adjustments | option_id ref(catalog.modifier_options), target_item_id ref(stock_items), replacement_item_id ref(stock_items)?, operation T, qty Q, unit_id ref(units) | add/remove/replace |
| warehouses | branch_id ref(branches), code T, name T, kind T, status T | Unique branch/code |
| lots | stock_item_id ref(stock_items), lot_code T, expiry_date D?, manufactured_at Z?, status T | Unique item/lot_code |
| stock_balances | branch_id ref(branches), warehouse_id ref(warehouses), stock_item_id ref(stock_items), lot_id ref(lots)?, qty Q, reserved Q, quarantined Q, avg_cost C | Unique warehouse/item/lot NULLS NOT DISTINCT |
| stock_movements A | branch_id ref(branches), warehouse_id ref(warehouses), stock_item_id ref(stock_items), lot_id ref(lots)?, qty_delta Q, unit_cost C, value_delta M, source_type T, source_id U, source_line_id U, operation_id U, occurred_at Z | Delta distinto de cero; deduplicación por operación/línea/ubicación |
| stock_reservations | branch_id ref(branches), balance_id ref(stock_balances), order_line_id ref(sales.order_lines)?, production_id ref(production_orders)?, qty Q, consumed_qty Q, released_qty Q, status T | Un origen; consumo+liberación <= qty |
| inventory_counts | branch_id ref(branches), warehouse_id ref(warehouses), status T, counted_at Z?, approved_by ref(core.memberships)? | Corte y aprobación |
| inventory_count_lines | count_id ref(inventory_counts), balance_id ref(stock_balances), expected_qty Q, actual_qty Q, expected_version L | Unique count/balance |
| waste_records | branch_id ref(branches), balance_id ref(stock_balances), qty Q, reason T, status T, movement_id ref(stock_movements)? | Aprobación y movimiento único |
| production_orders | branch_id ref(branches), recipe_version_id ref(recipe_versions), warehouse_id ref(warehouses), planned_qty Q, status T, completed_at Z? | Rendimiento real obligatorio al cierre |
| production_inputs | production_id ref(production_orders), stock_item_id ref(stock_items), planned_qty Q, actual_qty Q, cost M | Costo histórico |
| production_outputs | production_id ref(production_orders), stock_item_id ref(stock_items), lot_id ref(lots), qty Q, allocated_cost M | Costo asignado |
| production_lots | production_id ref(production_orders), lot_id ref(lots) | Trazabilidad |
| quality_checks | lot_id ref(lots), result T, notes T?, checked_by ref(core.memberships), checked_at Z | Liberación o cuarentena |
| suppliers | name T, tax_id T?, contact J, status T | Datos restringidos |
| supplier_items | supplier_id ref(suppliers), stock_item_id ref(stock_items), supplier_sku T, unit_id ref(units), last_price C, currency X | Unique supplier/SKU |
| purchase_orders | branch_id ref(branches), supplier_id ref(suppliers), currency X, fx_rate C, status T, ordered_at Z? | Recepciones parciales |
| purchase_order_lines | purchase_id ref(purchase_orders), stock_item_id ref(stock_items), qty Q, unit_id ref(units), unit_price C, tax M | Cantidad positiva |
| goods_receipts | branch_id ref(branches), purchase_id ref(purchase_orders), warehouse_id ref(warehouses), status T, received_at Z | Idempotencia de recepción |
| receipt_lines | receipt_id ref(goods_receipts), purchase_line_id ref(purchase_order_lines), lot_id ref(lots)?, qty Q, cost M | No exceder pedido sin autorización |
| supplier_invoices | supplier_id ref(suppliers), purchase_id ref(purchase_orders)?, external_ref T, currency X, total M, status T | Unique supplier/external_ref |
| supplier_payments | supplier_invoice_id ref(supplier_invoices), amount M, currency X, fx_rate C, paid_at Z, reference T | Conciliar pasivo |
| transfers | source_warehouse_id ref(warehouses), target_warehouse_id ref(warehouses), status T, dispatched_at Z? | Distintos almacenes; permisos ambos extremos |
| transfer_lines | transfer_id ref(transfers), stock_item_id ref(stock_items), lot_id ref(lots)?, qty Q, unit_cost C | Costo congelado |
| transfer_receipts | transfer_line_id ref(transfer_lines), qty Q, received_at Z, operation_id U | No superar despacho |

### 2.4 sales

| Tabla | Columnas específicas | Restricción / propósito |
|---|---|---|
| orders | branch_id ref(branches), customer_id ref(crm.customers)?, channel T, status T, currency X, fx_rate C, business_date D, subtotal M, discount M, tax M, tip M, total M, promised_at Z?, confirmed_at Z?, fulfilled_at Z?, folio T? | Estados MS §5 |
| order_lines | branch_id ref(branches), order_id ref(orders), variant_id ref(catalog.variants), recipe_version_id ref(inventory.recipe_versions)?, qty Q, name_snapshot T, unit_price M, discount M, tax M, total M, cost_snapshot M?, notes T? | Snapshot inmutable tras confirmar |
| order_line_modifiers | order_line_id ref(order_lines), option_id ref(catalog.modifier_options), name_snapshot T, qty Q, price_delta M | Snapshot |
| order_discounts | order_id ref(orders), order_line_id ref(order_lines)?, promotion_id ref(crm.promotions)?, amount M, reason T | Asignación explícita |
| order_taxes | order_line_id ref(order_lines), tax_version_id ref(fiscal.tax_rule_versions), base M, rate C, amount M, kind T | Snapshot fiscal |
| order_events A | order_id ref(orders), event_type T, from_status T?, to_status T?, actor_id ref(core.memberships)?, payload J | Auditoría de transición |
| order_revisions A | order_id ref(orders), revision I, delta J, reason T, actor_id ref(core.memberships) | Unique order/revision |
| stations | branch_id ref(branches), name T, status T | Cocina/barista |
| station_routes | branch_id ref(branches), variant_id ref(catalog.variants), station_id ref(stations) | Unique variant/station |
| kitchen_tickets | branch_id ref(branches), order_id ref(orders), station_id ref(stations), status T, priority I | Cola de preparación |
| fulfillment_lines | ticket_id ref(kitchen_tickets), order_line_id ref(order_lines), qty Q, status T, started_at Z?, ready_at Z? | No duplicar consumo por estación |
| payment_intents | branch_id ref(branches), order_id ref(orders), provider T, provider_account T, external_ref T?, amount M, currency X, status T | Referencia externa única por cuenta |
| payments A | branch_id ref(branches), intent_id ref(payment_intents)?, method T, amount M, currency X, fx_rate C, base_amount M, captured_at Z, provider_ref T?, provider_account T?, cash_session_id ref(cash_sessions)? | Solo captura confirmada |
| payment_allocations A | payment_id ref(payments), order_id ref(orders), amount M, order_currency X, payment_amount M | No sobreasignar |
| refunds | payment_id ref(payments), amount M, currency X, status T, provider_ref T?, reason T, approved_by ref(core.memberships)? | Límite acumulado bajo lock |
| refund_lines | refund_id ref(refunds), order_line_id ref(order_lines), qty Q, amount M, tax M, disposition T | No exceder cantidad original |
| cash_registers | branch_id ref(branches), code T, status T | Unique branch/code |
| cash_sessions | branch_id ref(branches), register_id ref(cash_registers), operator_id ref(core.memberships), status T, opened_at Z, closed_at Z? | Una sesión activa |
| cash_movements A | cash_session_id ref(cash_sessions), currency X, amount_delta M, kind T, source_id U?, operation_id U, reason T? | Importe firmado; cambio no duplicado |
| cash_counts | cash_session_id ref(cash_sessions), currency X, denomination M, quantity I, count_round I | Unique session/currency/denomination/round |
| cash_reconciliations A | cash_session_id ref(cash_sessions), currency X, expected M, counted M, difference M, approved_by ref(core.memberships)? | Unique session/currency |
| dining_areas | branch_id ref(branches), name T, layout J | Plano |
| dining_tables | branch_id ref(branches), area_id ref(dining_areas), code T, capacity I, position J, status T | Unique branch/code |
| table_sessions | branch_id ref(branches), table_id ref(dining_tables), opened_at Z, closed_at Z?, status T | Una activa por mesa |
| table_session_orders | table_session_id ref(table_sessions), order_id ref(orders) | Unique order activo |
| reservations | branch_id ref(branches), customer_id ref(crm.customers)?, start_at Z, end_at Z, party_size I, status T, contact J | Intervalo válido |
| reservation_tables | reservation_id ref(reservations), table_id ref(dining_tables), period tstzrange, active B | Exclusión de solapamiento |
| delivery_zones | branch_id ref(branches), name T, boundary J, fee M, status T | Validar geometría |
| deliveries | branch_id ref(branches), order_id ref(orders), courier_id ref(workforce.employees)?, address_snapshot J, status T, fee M | Unique order |
| delivery_events A | delivery_id ref(deliveries), status T, occurred_at Z, notes T? | Historial |

### 2.5 finance

| Tabla | Columnas específicas | Restricción / propósito |
|---|---|---|
| accounts | code T, name T, type T, currency X?, status T | Unique tenant/code |
| journal_entries | branch_id ref(branches)?, business_date D, status T, source_type T, source_id U, posting_kind T, reversal_of ref(journal_entries)? | Unique source/posting_kind; publicado inmutable |
| journal_lines | entry_id ref(journal_entries), account_id ref(accounts), currency X, original_amount M, fx_rate C, debit M, credit M | Débito/crédito en base |
| expenses | branch_id ref(branches), category T, amount M, currency X, fx_rate C, incurred_at Z, status T, receipt_key T? | No duplicar asiento |
| receivables | customer_id ref(crm.customers), order_id ref(sales.orders), amount M, currency X, due_date D, status T | Saldo derivado |
| payables | supplier_invoice_id ref(inventory.supplier_invoices), amount M, currency X, due_date D, status T | Saldo derivado |
| settlements | provider T, provider_account T, external_ref T, currency X, gross M, fee M, net M, settled_at Z | Unique provider/account/ref |
| settlement_lines | settlement_id ref(settlements), payment_id ref(sales.payments)?, refund_id ref(sales.refunds)?, amount M, fee M | Conciliación |
| exchange_rates | from_currency X, to_currency X, rate C, source T, effective_at Z | Unique pair/source/time |
| budgets | branch_id ref(branches)?, name T, start_date D, end_date D, currency X, status T | Vigencia |
| budget_lines | budget_id ref(budgets), account_id ref(accounts), period_start D, amount M | Unique budget/account/period |
| accounting_periods | start_date D, end_date D, status T, closed_at Z? | No publicar en período cerrado |

### 2.6 crm

| Tabla | Columnas específicas | Restricción / propósito |
|---|---|---|
| customers | name T, email T?, phone T?, status T | PII restringida |
| consents A | customer_id ref(customers), purpose T, policy_version T, granted B, occurred_at Z | Historial consentimiento |
| customer_addresses | customer_id ref(customers), address J, label T | Acceso limitado |
| loyalty_programs | name T, rules J, status T | Reglas versionadas |
| loyalty_accounts | program_id ref(loyalty_programs), customer_id ref(customers), balance Q | Unique program/customer |
| loyalty_entries A | account_id ref(loyalty_accounts), delta Q, source_id U, operation_id U, expires_at Z? | Libro de puntos |
| promotions | name T, rules J, valid_from Z, valid_to Z, priority I, status T | Reglas validadas y versionadas |
| coupons | promotion_id ref(promotions), code T, max_uses I?, status T | Unique tenant/code |
| coupon_redemptions | coupon_id ref(coupons), order_id ref(sales.orders), customer_id ref(customers)?, status T | Unique coupon/order |
| gift_cards | code_hash T, currency X, balance M, status T, expires_at Z? | Unique tenant/hash |
| gift_card_entries A | gift_card_id ref(gift_cards), delta M, source_id U, operation_id U | Pasivo y canje atómico |

### 2.7 workforce

| Tabla | Columnas específicas | Restricción / propósito |
|---|---|---|
| employees | membership_id ref(core.memberships)?, employee_code T, name T, status T | Unique tenant/code |
| employee_assignments | employee_id ref(employees), branch_id ref(branches), valid_from D, valid_to D? | Historial |
| shifts | branch_id ref(branches), employee_id ref(employees), start_at Z, end_at Z, status T | Intervalo válido |
| attendance_events A | employee_id ref(employees), branch_id ref(branches), kind T, occurred_at Z, device_id ref(ops.devices)? | No editar marcajes |
| attendance_adjustments A | event_id ref(attendance_events), corrected_at Z, reason T, approved_by ref(core.memberships) | Corrección trazable |

### 2.8 fiscal

| Tabla | Columnas específicas | Restricción / propósito |
|---|---|---|
| tax_rules | code T, name T, jurisdiction T, status T | Unique tenant/code |
| tax_rule_versions | rule_id ref(tax_rules), revision I, rate C, kind T, inclusive B, effective_from Z, effective_to Z?, parameters J | Versiones no solapadas |
| fiscal_profiles | customer_id ref(crm.customers)?, branch_id ref(branches)?, tax_id T, legal_name T, postal_code T, regime T | PII fiscal |
| invoices | branch_id ref(branches), order_id ref(sales.orders)?, fiscal_profile_id ref(fiscal_profiles), status T, currency X, total M, fiscal_uuid U?, provider_ref T?, issued_at Z? | UUID fiscal único cuando existe |
| invoice_lines | invoice_id ref(invoices), order_line_id ref(sales.order_lines)?, qty Q, base M, tax M, product_code T, unit_code T | Snapshot fiscal |
| invoice_events A | invoice_id ref(invoices), event_type T, provider_ref T?, occurred_at Z, payload J | Respuesta saneada |
| fiscal_documents | invoice_id ref(invoices), kind T, object_key T, checksum T | XML/PDF privado |

### 2.9 platform

| Tabla | Columnas específicas | Restricción / propósito |
|---|---|---|
| plans G | code T unique, name T, status T | Catálogo SaaS |
| plan_entitlements G | plan_id ref(plans), feature T, limit_value L?, enabled B | Unique plan/feature |
| subscriptions | plan_id ref(plans), status T, period_start Z, period_end Z, provider_ref T? | Una vigente por tenant |
| subscription_events A | subscription_id ref(subscriptions), event_type T, external_ref T?, occurred_at Z | Historial |
| usage_counters | feature T, period_start Z, used L | Unique tenant/feature/period |
| support_grants | support_user_id U FK auth.users, scope J, reason T, approved_by ref(core.memberships), expires_at Z, revoked_at Z? | Acceso temporal |
| platform_staff G | user_id U unique FK auth.users, role T, status T | Separado de membresías |

### 2.10 ops

| Tabla | Columnas específicas | Restricción / propósito |
|---|---|---|
| devices | branch_id ref(branches), name T, kind T, status T, last_seen_at Z?, public_key T? | Revocación y registro |
| idempotency_keys | scope T, key T, request_hash T, response J?, status T, expires_at Z? | Unique tenant/scope/key |
| outbox_events | event_type T, aggregate_type T, aggregate_id U, aggregate_version L, payload J, available_at Z, attempts I, published_at Z? | Entrega al menos una vez |
| inbox_events A | consumer T, event_id U, processed_at Z | Unique tenant/consumer/event |
| webhook_deliveries | provider T, provider_account T, external_event_id T, payload J, status T, attempts I | Unique provider/account/event |
| sync_operations | device_id ref(devices), client_operation_id U, sequence L, payload_hash T, status T, result J?, occurred_at Z | Unique device/operation y device/sequence |
| audit_events A | actor_id ref(core.memberships)?, platform_actor U?, action T, resource_type T, resource_id U?, branch_id ref(branches)?, request_id U, reason T?, changes J, occurred_at Z | Sin secretos ni PII innecesaria |
| export_jobs | requested_by ref(core.memberships), filters J, status T, object_key T?, expires_at Z? | Exportación asíncrona |
| notifications | recipient_id ref(core.memberships), kind T, payload J, read_at Z? | Acceso propio |
| folio_counters | branch_id ref(branches), series T, next_value L | Unique branch/series |
| integration_accounts | provider T, account_ref T, secret_ref T, status T | Secretos fuera de tablas expuestas |
| public_menu_versions | branch_id ref(branches), revision I, published_at Z, snapshot J, status T | Solo datos públicos saneados |
| ai_recommendations | branch_id ref(branches)?, kind T, input_reference J, result J, model_version T, status T, reviewed_by ref(core.memberships)? | No ejecuta cambios automáticamente |

Total: 141 entidades objetivo.

## 3. Restricciones físicas e índices
DB-03. Las siguientes plantillas SQL ilustran restricciones obligatorias; se aplican después de crear tablas y claves candidatas. Las FK de ámbito heredado (por ejemplo líneas de recepción) deben validar también que sus dos padres pertenecen a la misma compra. No basta con verificar tenant. Las tablas hijas sin branch_id heredan el ámbito mediante su padre; si enlazan dos padres de sucursal, validar igualdad o añadir branch_id y FK compuestas. Resolver referencias circulares en una segunda migración.

```sql
ALTER TABLE sales.order_lines ADD FOREIGN KEY (tenant_id,branch_id,order_id)
 REFERENCES sales.orders(tenant_id,branch_id,id) ON DELETE RESTRICT;
CREATE UNIQUE INDEX cash_one_open ON sales.cash_sessions(tenant_id,register_id)
 WHERE status IN ('open','closing_pending');
CREATE UNIQUE INDEX table_one_open ON sales.table_sessions(tenant_id,table_id)
 WHERE status = 'open';
CREATE UNIQUE INDEX stock_balance_key ON inventory.stock_balances
 (tenant_id,warehouse_id,stock_item_id,lot_id) NULLS NOT DISTINCT;
CREATE UNIQUE INDEX order_folio_key ON sales.orders(tenant_id,branch_id,folio)
 WHERE folio IS NOT NULL;
CREATE INDEX order_history ON sales.orders(tenant_id,branch_id,business_date DESC,id);
CREATE INDEX kitchen_queue ON sales.kitchen_tickets(tenant_id,branch_id,station_id,status,priority);
CREATE INDEX stock_history ON inventory.stock_movements(tenant_id,warehouse_id,stock_item_id,occurred_at,id);
CREATE INDEX outbox_pending ON ops.outbox_events(available_at,id) WHERE published_at IS NULL;
CREATE INDEX membership_lookup ON core.memberships(user_id,tenant_id,status);
```

DB-04. Validar lot_id contra stock_item_id mediante FK compuesta adicional; mismo lote puede existir en varios almacenes. Exigir lote para artículos con track_lots. Stock reservado y cuarentena no negativos; disponible >=0 salvo excepción de stock negativo autorizada y registrada, nunca mediante modificación de saldo directa. CHECK qty>0 en líneas comerciales, recepción y producción; importe de pago/reembolso >0; fx_rate>0; CHECK debit>=0 AND credit>=0 AND ((debit>0 AND credit=0) OR (credit>0 AND debit=0)). Índice único de captura externa por proveedor/cuenta/referencia (añadir provider a payments); referencias de webhook globalmente únicas por proveedor/cuenta/evento. La cuenta de integración debe resolver tenant en servidor, no desde payload. Índice único parcial para suscripción vigente. Usar btree_gist y exclusión por tenant, mesa y rango [inicio,fin) en reservas activas; excepciones explícitas requieren registro de aprobación y no deben desactivar la restricción global. Verificar disponibilidad de extensión antes de migrar.

## 4. Autorización y RLS
DB-05. Matriz: propietario administra su empresa; gerente solo sucursales asignadas; cajero opera caja propia y pedidos autorizados, sin costos; cocina ve comandas saneadas de su estación, sin PII ni pagos; almacén ve existencias y movimientos autorizados; contador lee finanzas y publica ajustes según permiso; cliente accede únicamente a pedidos propios mediante identidad verificada; proveedor únicamente a órdenes compartidas. Soporte requiere concesión temporal, MFA, motivo y auditoría. Permisos explícitos por recurso/acción y alcance; pertenencia activa y plan habilitado se verifican por separado. No usar metadata editable ni tenant recibido como autorización.

DB-06. Revocar acceso de PUBLIC, anon y authenticated a esquemas internos y funciones por defecto; conceder únicamente lo necesario. Las vistas expuestas usan security_invoker=true y permisos de columnas cuando proceda; si se opta por acceso mediante vistas invoker, conceder al rol los permisos subyacentes mínimos y RLS, sin exponer el esquema interno en Data API. No conceder SELECT de costos a cajeros. Funciones invoker preferidas; comandos privilegiados solo mediante rol dedicado o función definer revisada en esquema no expuesto, search_path fijo, nombres calificados, comprobación explícita de auth.uid(), membresía, sucursal, permiso y sesión; revocar EXECUTE de PUBLIC. No utilizar service_role en navegador. Probar políticas SELECT, INSERT, UPDATE (USING y WITH CHECK), DELETE por separado; denegar escrituras directas sobre libros. Los roles anónimos no reciben acceso a datos internos; menú público mediante proyección saneada. Los permisos de usuario se consultan en tablas vigentes, no únicamente JWT obsoleto.

## 5. Comandos transaccionales
| Comando | Bloqueos y efectos atómicos | Rechazo |
|---|---|---|
| confirm_order | Idempotencia, pedido/version, saldos ordenados, cupón; congelar snapshots, reservar, asignar folio, outbox | Stock, precio, versión, permisos |
| start_fulfillment | Pedido, línea, reservas y saldos; consumir una vez y registrar costo | Estado inválido o reserva insuficiente |
| capture_payment | Intención, pedido, caja si efectivo; insertar captura, asignación y movimiento; outbox | Referencia duplicada incompatible, caja cerrada |
| refund_payment | Pago y devoluciones; reservar máximo reembolsable; confirmar reversión solo con evidencia | Exceso, falta de aprobación |
| close_cash | Caja y sesión; bloquear cobros concurrentes, conciliar por moneda, publicar diferencia | Pagos pendientes sin excepción |
| receive_purchase | Compra, líneas y saldos; entrada por lote, costo y obligación | Exceso no aprobado |
| finish_production | Orden, reservas y saldos; consumo real, costo asignado y lote de salida | Rendimiento cero o costo no conciliado |
| dispatch_transfer / receive_transfer | Transferencia, saldos origen/tránsito/destino; movimientos compensados | Cantidad superior a pendiente |
| post_journal | Período, asiento y líneas; comprobar suma débito=crédito base | Período cerrado o descuadre |
| redeem_gift_card / loyalty | Cuenta y operación; libro y proyección juntos | Saldo insuficiente |
| publish_recipe | Receta y versiones; detectar ciclos, validar unidades y rendimiento | Ciclo o versión inválida |

DB-07. Orden global de locks documentado por caso de uso; ordenar filas de una misma clase por UUID. Usar SELECT FOR UPDATE para agregados y saldos; evitar llamadas externas dentro de transacción. Reintentar 40001/40P01 con límite y jitter conservando clave idempotente. Mismo hash y clave devuelve resultado previo; hash distinto produce conflicto. Operaciones externas usan intención persistida y reconciliación; timeout no significa fracaso. El outbox se escribe en la misma transacción; worker reclama con SKIP LOCKED y lease recuperable (añadir lease_until, lease_owner); consumidor registra inbox y efecto en una transacción. No prometer entrega exactamente una vez.

## 6. Inventario, costos y finanzas
DB-08. Libro stock_movements inmutable, proyección stock_balances reconstruible. FEFO físico por caducidad, desempate por ingreso e ID; costo promedio ponderado por artículo/almacén, no por lote: añadir inventory.valuation_balances(tenant_id,branch_id,warehouse_id,stock_item_id,qty Q,value M,avg_cost C,version L), clave única por almacén/artículo. avg_cost de stock_balances es informativo y no fuente de valoración. Entradas: nuevo promedio=(valor anterior+valor entrada)/(cantidad anterior+entrada). Salidas congelan costo vigente; transferencias conservan valor en tránsito; devoluciones usan costo histórico o ajuste aprobado. Ajustes de valor sin cantidad requieren inventory.stock_value_adjustments A con balance de valoración, delta M, motivo y asiento asociado. Conciliar cantidad y valor con libros. No consumir ingredientes de subreceta almacenada nuevamente al venderla. Guardar asignación de costo por línea y consumo efectivo, incluso cuando se divide entre estaciones. Registrar merma separada de costo de venta cuando corresponda.

DB-09. Asientos de partida doble en moneda base; original_amount, moneda y FX conservados. Ejemplos: anticipo débito caja/crédito pasivo; entrega débito pasivo o cuenta por cobrar/crédito ingreso e impuesto; costo débito costo de venta/crédito inventario; devolución asiento inverso según importe original y disposición física. Propinas pasivo separado. Liquidación bancaria separa comisiones y diferencias de cambio. Prohibir edición de asiento publicado y de sus líneas mediante permisos y trigger de defensa; reversión referenciada. Saldos por cobrar/pagar se derivan de aplicaciones: añadir finance.receivable_applications y finance.payable_applications A con obligación, pago/asiento, importe y moneda. No contabilizar dos veces compras, pagos ni descuentos. Los reportes usan fecha comercial y moneda base, no suman monedas originales distintas.

## 7. Estados, historial y snapshots
Estados de pedido, pago, caja, compra, producción, transferencia y suscripción se rigen por MS §5; implementar CHECK o catálogo controlado y transición explícita. Estado de pago derivado de capturas y devoluciones; estado fiscal independiente. Confirmación de pedido congela variante, precio, descuento, impuestos, moneda, receta y modificadores; revisiones posteriores son eventos con diferencias, no sobreescritura de hechos históricos. Versiones publicadas de recetas e impuestos son inmutables; crear nueva revisión. Para cada cambio sensible registrar actor, request_id, motivo y diferencias saneadas. Folios se asignan bajo lock, no se reutilizan tras confirmación; registrar anulaciones y huecos. No almacenar PAN, CVV, contraseñas, tokens de sesión ni claves PAC en auditoría.

## 8. Offline, Realtime y almacenamiento
DB-10. Identidad de dispositivo revocable; UUID de operación y secuencia local persistente; servidor verifica tenant, sucursal, operador, antigüedad, permisos actuales y versión. Cola IndexedDB no es fuente central; operación offline pendiente se distingue de aceptada. Política propuesta MS: máximo 8 h, efectivo limitado, sin devolución externa offline. No confiar en reloj cliente. Reintentos deduplicados, conflicto explícito y conciliación supervisada; no aplicar last-write-wins a dinero o inventario. Realtime es aviso, no fuente de verdad; recuperar cambios por cursor durable. Añadir ops.change_feed A con secuencia de publicación ordenada por commit o cursor de reconciliación con solapamiento y deduplicación; no asumir que una secuencia SQL asignada antes del commit refleja orden de commit.

Buckets privados para documentos fiscales, comprobantes, exportaciones y datos de empleados; rutas tenant/entidad/UUID, políticas de acceso por membresía y objeto; URL firmada corta; verificar MIME, tamaño, checksum y autorización. Imágenes públicas solo mediante publicación explícita. Borrado y retención por clase de dato, suspensión por obligación legal. No copiar PII real a desarrollo.

## 9. Migraciones y fases
| Orden | Entrega | Dependencia / verificación |
|---|---|---|
| 01 | Extensiones, esquemas, roles técnicos | Entorno local reproducible |
| 02 | Identidad, tenants, sucursales, RBAC | Pruebas aislamiento A/B |
| 03 | Catálogo, unidades, impuestos | SKU, ciclos, vigencias |
| 04 | Pedidos, caja, pagos | Idempotencia, concurrencia |
| 05 | Mesas, reservas, KDS | Exclusión y estados |
| 06 | Stock, recetas, producción, compras | Conciliación y costo |
| 07 | Finanzas y reportes | Partida doble y períodos |
| 08 | CRM, personal, menú, delivery | Permisos y PII |
| 09 | Fiscal, SaaS, integraciones | Webhooks y pruebas proveedor |
| 10 | Offline, auditoría, optimización | Reintentos, carga y restauración |

Crear migraciones pequeñas versionadas mediante CLI verificada; separar creación de tablas, FK circulares, índices, políticas, comandos y grants. Seeds deterministas solo en local/test. Expandir → migrar datos → validar → contraer; no eliminar columnas usadas por versión anterior. Backfill por lotes, medir locks, crear índices grandes concurrentemente fuera de transacción cuando aplique. No editar migración aplicada. Rollback de aplicación compatible con esquema expandido; corrección de datos mediante migración hacia adelante y respaldo. No ejecutar contra producción sin aprobación. La numeración anterior agrupa dependencias de datos, no sustituye las 26 fases del Master Prompt.

## 10. Rendimiento y operación
Índices compuestos tenant primero para consultas empresariales, parciales para colas y estados activos; revisar EXPLAIN ANALYZE con datos sintéticos representativos. Paginación keyset por fecha/id; limitar exportaciones y procesarlas en worker. No particionar prematuramente; evaluar auditoría, eventos y movimientos cuando volumen y mantenimiento lo justifiquen, considerando unicidad global. Proyecciones de dashboard con marca de actualización y reconciliación. Pool de conexiones compatible con transacciones; límites por worker. Backups cifrados, PITR según plan, restauración en entorno aislado, pruebas de RPO/RTO conforme MS §16/18. Monitorear locks, deadlocks, latencia, conexiones, bloat, cola outbox, diferencias de caja/stock y errores de RLS. Alertas sin datos sensibles.

## 11. Pruebas obligatorias
| ID | Escenario | Resultado exigido |
|---|---|---|
| DB-T01 | Usuario A consulta UUID de empresa B | Cero filas o denegación |
| DB-T02 | Insertar FK cruzada tenant/sucursal | Restricción rechaza |
| DB-T03 | Cajero consulta costos por API/vista/RPC | Denegación |
| DB-T04 | Membresía revocada con JWT vigente | Comando sensible rechazado |
| DB-T05 | Dos confirmaciones última unidad | Una reserva válida, otra conflicto |
| DB-T06 | Repetir operación 20 veces | Un efecto económico |
| DB-T07 | Misma clave, payload distinto | Conflicto |
| DB-T08 | Dos aperturas misma caja | Una activa |
| DB-T09 | Cobro concurrente con cierre | Serialización coherente |
| DB-T10 | Dos reembolsos superan captura | Exceso rechazado |
| DB-T11 | Cambio de receta posterior | Historial intacto |
| DB-T12 | Producción de subreceta almacenada | Sin doble consumo |
| DB-T13 | Transferencia parcial y reintento | Valor conservado |
| DB-T14 | Asiento descuadrado | No publicado |
| DB-T15 | Editar asiento publicado | Denegación |
| DB-T16 | Reserva solapada | Rechazo o excepción auditada |
| DB-T17 | Webhook repetido y fuera de orden | Estado monotónico y sin duplicado |
| DB-T18 | Caída worker tras publicar | Consumidor deduplica |
| DB-T19 | Dispositivo revocado sincroniza | Rechazo explícito |
| DB-T20 | Restauración desde backup | Conciliación y aislamiento correctos |
| DB-T21 | Vista pública o URL de otro tenant | Sin filtración |
| DB-T22 | Compra 1000 g a .10 + 1000 g a .14 | Promedio .12 |
| DB-T23 | Fondo 500 + cobros netos 900 - retiro 100 - devolución 50 | Esperado 1250 |
| DB-T24 | Dos canjes simultáneos | Saldo nunca negativo |
| DB-T25 | Reconstruir proyecciones | Coinciden con libros |

Ejecutar pruebas SQL (pgTAP o equivalente), integración con roles reales, E2E y concurrencia con conexiones independientes. Revisar grants, RLS, funciones privilegiadas y asesores del proveedor. Evidencia: migración, versión de PostgreSQL, comando, resultado, logs saneados y requisito asociado. No marcar aprobado sin ejecución.

## 12. Trazabilidad y decisiones abiertas
FR-01/22–24/37: finance y proyecciones; FR-02–07/34–35: sales; FR-08–13/27/33: catalog, inventory, crm; FR-14–21: inventory; FR-25–28: crm; FR-29–30: workforce; FR-31–32/39: core; FR-36: fiscal; FR-38/40: ops; FR-41: platform; FR-42: ops.ai_recommendations. BR-01–06 y BR-F01–07 se implementan en restricciones, comandos y pruebas anteriores. SEC y NFR conservan criterios de MS.

Pendientes antes de DDL definitivo: confirmar versión PostgreSQL, proveedor, residencia y retención; cerrar catálogo exacto de permisos, políticas de valoración y excepciones, proveedor PAC/pagos, reglas fiscales, perfiles de franquicia y límites offline. Ampliar el diccionario con tablas auxiliares de cotizaciones/anticipos, cuentas divididas, historial de promociones, asignaciones de costo, excepciones y aplicaciones financieras según contratos de cada fase. Resolver campos adicionales identificados en §§4–8, formalizar tipos de estado y todos los defaults, índices y FK en migraciones ejecutables. No afirmar que este documento es un esquema SQL listo para producción. Aprobación requerida del propietario y revisión técnica/fiscal antes de activar módulos afectados.

## 13. Referencias técnicas para validación
- https://www.postgresql.org/docs/current/ddl-constraints.html
- https://www.postgresql.org/docs/current/explicit-locking.html
- https://supabase.com/docs/guides/database/postgres/row-level-security
- https://supabase.com/docs/guides/api/securing-your-api
- https://supabase.com/changelog

Verificar documentación y changelog vigentes antes de implementar. No se ha conectado ni modificado una base de datos en esta etapa.

## Revisión v1.1 — aplicación de fase 00

Estado: propuesta consolidada, pendiente de aprobación humana. Esta sección precisa el texto anterior en los puntos indicados; cualquier conflicto residual debe registrarse y resolverse antes de implementar la capacidad afectada.

H02/H05: La clave de idempotencia es única por tenant, comando canónico y clave; el sujeto estable (p. ej. dispositivo para sincronización) se incorpora al scope solo cuando el contrato lo exige. El actor de sesión se audita, pero no crea un namespace nuevo para operaciones económicas. Revalidar autorización antes de devolver resultados; si no está autorizado, no revelar su existencia. Hash canónico de ruta, parámetros y payload inmutable, sin tokens ni metadatos de transporte. Igual clave y hash devuelve resultado previo; hash distinto: 409 IDEMPOTENCY_CONFLICT; en curso: 409 OPERATION_IN_PROGRESS. Persistir efectos y resultado atómicamente. Referencias económicas y PSP únicas independientemente del actor; expiración de caché no habilita repetir efectos. Ante estado externo incierto, conciliar antes de reintentar. Materializar scope en restricción tenant/scope/key y unicidad de referencias económicas. En fase 02 entregar DDL versionado, FK compuestas, índices, grants, RLS, pruebas negativas y migraciones reproducibles. El diccionario no es DDL ejecutable.
