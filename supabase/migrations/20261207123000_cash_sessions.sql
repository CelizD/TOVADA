-- RD-07.01: scoped cash opening and append-only manual movements.
INSERT INTO core.permissions (code,description) VALUES ('cash.read','Consultar turnos de caja');
CREATE POLICY onboarding_read_cash_permissions ON core.permissions FOR SELECT TO tavora_onboarder
  USING (code IN ('cash.read','cash.open','cash.adjust'));

CREATE FUNCTION core.grant_cash_owner_permissions()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = ''
AS $$
BEGIN
  INSERT INTO core.role_permissions (tenant_id,role_id,permission_id,created_by)
  SELECT NEW.tenant_id,NEW.id,id,NEW.created_by FROM core.permissions
  WHERE code IN ('cash.read','cash.open','cash.adjust');
  RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION core.grant_cash_owner_permissions() FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION core.grant_cash_owner_permissions() TO tavora_onboarder;
CREATE TRIGGER cash_initial_owner_permissions AFTER INSERT ON core.roles
  FOR EACH ROW WHEN (NEW.code='owner' AND NEW.scope='tenant')
  EXECUTE FUNCTION core.grant_cash_owner_permissions();
INSERT INTO core.role_permissions (tenant_id,role_id,permission_id)
SELECT r.tenant_id,r.id,p.id FROM core.roles r CROSS JOIN core.permissions p
WHERE r.code='owner' AND r.scope='tenant' AND r.status='active'
  AND p.code IN ('cash.read','cash.open','cash.adjust')
ON CONFLICT (tenant_id,role_id,permission_id) DO NOTHING;

CREATE TABLE sales.cash_registers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  code text NOT NULL CHECK (btrim(code)<>''),
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active','archived')),
  created_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  UNIQUE (tenant_id,branch_id,id),
  UNIQUE (tenant_id,branch_id,code),
  FOREIGN KEY (tenant_id,branch_id) REFERENCES core.branches(tenant_id,id)
);

CREATE TABLE sales.cash_sessions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  register_id uuid NOT NULL,
  operator_id uuid NOT NULL,
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open','closed')),
  version bigint NOT NULL DEFAULT 1 CHECK (version>0),
  business_date date NOT NULL,
  opened_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  closed_at timestamptz,
  UNIQUE (tenant_id,branch_id,id),
  CHECK ((status='closed')=(closed_at IS NOT NULL)),
  CHECK (closed_at IS NULL OR closed_at>=opened_at),
  FOREIGN KEY (tenant_id,branch_id,register_id) REFERENCES sales.cash_registers(tenant_id,branch_id,id),
  FOREIGN KEY (tenant_id,operator_id) REFERENCES core.memberships(tenant_id,id)
);
CREATE UNIQUE INDEX cash_one_open ON sales.cash_sessions(tenant_id,register_id) WHERE status='open';
CREATE INDEX cash_session_register ON sales.cash_sessions(tenant_id,branch_id,register_id);
CREATE INDEX cash_session_operator ON sales.cash_sessions(tenant_id,operator_id);

CREATE TABLE sales.cash_opening_balances (
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  cash_session_id uuid NOT NULL,
  currency text NOT NULL CHECK (currency IN ('MXN','USD')),
  amount numeric(20,6) NOT NULL CHECK (amount>=0 AND amount=round(amount,2)),
  PRIMARY KEY (tenant_id,branch_id,cash_session_id,currency),
  FOREIGN KEY (tenant_id,branch_id,cash_session_id) REFERENCES sales.cash_sessions(tenant_id,branch_id,id)
);

CREATE TABLE sales.cash_movements (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  cash_session_id uuid NOT NULL,
  operator_id uuid NOT NULL,
  currency text NOT NULL,
  amount_delta numeric(20,6) NOT NULL CHECK (amount_delta<>0 AND amount_delta=round(amount_delta,2)),
  kind text NOT NULL CHECK (kind IN ('manual_in','manual_out')),
  source_id uuid,
  operation_id uuid NOT NULL,
  reason text NOT NULL CHECK (char_length(btrim(reason)) BETWEEN 3 AND 240),
  created_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  UNIQUE (tenant_id,operation_id),
  CHECK ((kind='manual_in' AND amount_delta>0) OR (kind='manual_out' AND amount_delta<0)),
  FOREIGN KEY (tenant_id,branch_id,cash_session_id,currency)
    REFERENCES sales.cash_opening_balances(tenant_id,branch_id,cash_session_id,currency),
  FOREIGN KEY (tenant_id,operator_id) REFERENCES core.memberships(tenant_id,id)
);
CREATE INDEX cash_movement_session ON sales.cash_movements(tenant_id,branch_id,cash_session_id,currency);
CREATE INDEX cash_movement_operator ON sales.cash_movements(tenant_id,operator_id);

CREATE TABLE sales.cash_operation_receipts (
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  cash_session_id uuid NOT NULL,
  command text NOT NULL CHECK (command IN ('open','adjust')),
  operation_id uuid NOT NULL,
  request_hash bytea NOT NULL CHECK (octet_length(request_hash)=32),
  result jsonb NOT NULL,
  PRIMARY KEY (tenant_id,command,operation_id),
  FOREIGN KEY (tenant_id,branch_id,cash_session_id) REFERENCES sales.cash_sessions(tenant_id,branch_id,id)
);
CREATE INDEX cash_receipt_session ON sales.cash_operation_receipts(tenant_id,branch_id,cash_session_id);

DO $$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='tavora_cash_writer') THEN
    CREATE ROLE tavora_cash_writer NOLOGIN;
  END IF;
END;
$$;
GRANT authenticated TO tavora_cash_writer;
GRANT USAGE ON SCHEMA ops TO tavora_cash_writer;
GRANT SELECT ON sales.cash_registers,sales.cash_sessions,sales.cash_opening_balances,
  sales.cash_movements,sales.cash_operation_receipts TO tavora_cash_writer;
GRANT INSERT ON sales.cash_sessions,sales.cash_opening_balances,sales.cash_movements,
  sales.cash_operation_receipts,ops.outbox_events TO tavora_cash_writer;
GRANT UPDATE (version) ON sales.cash_sessions TO tavora_cash_writer;
GRANT SELECT (id,tenant_id,branch_id,register_id,status,version,business_date,opened_at)
  ON sales.cash_sessions TO authenticated;
GRANT SELECT (tenant_id,branch_id,cash_session_id,currency,amount)
  ON sales.cash_opening_balances TO authenticated;
GRANT SELECT (tenant_id,branch_id,cash_session_id,currency,amount_delta)
  ON sales.cash_movements TO authenticated;

ALTER TABLE sales.cash_registers ENABLE ROW LEVEL SECURITY;
ALTER TABLE sales.cash_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE sales.cash_opening_balances ENABLE ROW LEVEL SECURITY;
ALTER TABLE sales.cash_movements ENABLE ROW LEVEL SECURITY;
ALTER TABLE sales.cash_operation_receipts ENABLE ROW LEVEL SECURITY;

CREATE POLICY cash_register_open_read ON sales.cash_registers FOR SELECT TO tavora_cash_writer
  USING (status='active' AND api.has_permission(tenant_id,'cash.open',branch_id));
CREATE POLICY cash_session_read ON sales.cash_sessions FOR SELECT TO authenticated
  USING (api.has_permission(tenant_id,'cash.read',branch_id));
CREATE POLICY cash_session_writer_read ON sales.cash_sessions FOR SELECT TO tavora_cash_writer
  USING (api.has_permission(tenant_id,'cash.open',branch_id) OR api.has_permission(tenant_id,'cash.adjust',branch_id));
CREATE POLICY cash_session_open ON sales.cash_sessions FOR INSERT TO tavora_cash_writer
  WITH CHECK (status='open' AND version=1 AND api.has_permission(tenant_id,'cash.open',branch_id)
    AND operator_id IN (SELECT m.id FROM core.memberships m
      WHERE m.tenant_id=cash_sessions.tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
CREATE POLICY cash_session_adjust ON sales.cash_sessions FOR UPDATE TO tavora_cash_writer
  USING (api.has_permission(tenant_id,'cash.adjust',branch_id))
  WITH CHECK (status='open' AND api.has_permission(tenant_id,'cash.adjust',branch_id));
CREATE POLICY cash_opening_read ON sales.cash_opening_balances FOR SELECT TO authenticated
  USING (api.has_permission(tenant_id,'cash.read',branch_id));
CREATE POLICY cash_opening_writer_read ON sales.cash_opening_balances FOR SELECT TO tavora_cash_writer
  USING (api.has_permission(tenant_id,'cash.adjust',branch_id));
CREATE POLICY cash_opening_insert ON sales.cash_opening_balances FOR INSERT TO tavora_cash_writer
  WITH CHECK (api.has_permission(tenant_id,'cash.open',branch_id));
CREATE POLICY cash_movement_read ON sales.cash_movements FOR SELECT TO authenticated
  USING (api.has_permission(tenant_id,'cash.read',branch_id));
CREATE POLICY cash_movement_writer_read ON sales.cash_movements FOR SELECT TO tavora_cash_writer
  USING (api.has_permission(tenant_id,'cash.adjust',branch_id));
CREATE POLICY cash_movement_insert ON sales.cash_movements FOR INSERT TO tavora_cash_writer
  WITH CHECK (api.has_permission(tenant_id,'cash.adjust',branch_id)
    AND operator_id IN (SELECT m.id FROM core.memberships m
      WHERE m.tenant_id=cash_movements.tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
CREATE POLICY cash_receipt_read ON sales.cash_operation_receipts FOR SELECT TO tavora_cash_writer
  USING (api.has_permission(tenant_id,CASE command WHEN 'open' THEN 'cash.open' ELSE 'cash.adjust' END,branch_id));
CREATE POLICY cash_receipt_insert ON sales.cash_operation_receipts FOR INSERT TO tavora_cash_writer
  WITH CHECK (api.has_permission(tenant_id,CASE command WHEN 'open' THEN 'cash.open' ELSE 'cash.adjust' END,branch_id));
CREATE POLICY cash_outbox_insert ON ops.outbox_events FOR INSERT TO tavora_cash_writer
  WITH CHECK (aggregate_type='cash_session' AND (
    (event_type='cash.opened' AND api.has_permission(tenant_id,'cash.open',branch_id))
    OR (event_type='cash.movement_recorded' AND api.has_permission(tenant_id,'cash.adjust',branch_id))
  ));

CREATE FUNCTION sales.open_cash_session(
  p_tenant_id uuid,p_branch_id uuid,p_register_id uuid,p_opening_amounts jsonb,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  actor uuid;
  cash_session uuid := gen_random_uuid();
  normalized jsonb;
  hash bytea;
  prior record;
  result jsonb;
  operating_day date;
BEGIN
  IF p_branch_id IS NULL OR NOT api.has_permission(p_tenant_id,'cash.open',p_branch_id) THEN
    RAISE EXCEPTION 'cash_open_forbidden' USING ERRCODE='42501';
  END IF;
  IF p_register_id IS NULL OR p_operation_id IS NULL
    OR jsonb_typeof(p_opening_amounts) IS DISTINCT FROM 'object' OR p_opening_amounts='{}'::jsonb
    OR octet_length(p_opening_amounts::text)>128 THEN
    RAISE EXCEPTION 'cash_open_invalid' USING ERRCODE='PT422';
  END IF;
  IF EXISTS (SELECT FROM jsonb_each(p_opening_amounts) x(currency,amount)
    WHERE x.currency NOT IN ('MXN','USD') OR jsonb_typeof(x.amount)<>'string'
      OR x.amount#>>'{}' !~ '^[0-9]{1,14}([.][0-9]{1,2})?$') THEN
    RAISE EXCEPTION 'cash_open_invalid' USING ERRCODE='PT422';
  END IF;
  SELECT jsonb_object_agg(x.currency,round(x.amount::numeric,2)) INTO normalized
  FROM jsonb_each_text(p_opening_amounts) x(currency,amount);
  hash := sha256(convert_to(jsonb_build_array(p_branch_id,p_register_id,normalized)::text,'UTF8'));
  PERFORM pg_advisory_xact_lock(hashtextextended('sales.cash-open:' || p_tenant_id || ':' || p_operation_id,0));
  SELECT r.request_hash,r.result INTO prior FROM sales.cash_operation_receipts r
  WHERE r.tenant_id=p_tenant_id AND r.branch_id=p_branch_id AND r.command='open' AND r.operation_id=p_operation_id;
  IF FOUND THEN
    IF prior.request_hash<>hash THEN RAISE EXCEPTION 'cash_idempotency_conflict' USING ERRCODE='PT409'; END IF;
    RETURN prior.result;
  END IF;

  IF NOT EXISTS (SELECT FROM sales.cash_registers r
    WHERE r.tenant_id=p_tenant_id AND r.branch_id=p_branch_id AND r.id=p_register_id AND r.status='active') THEN
    RAISE EXCEPTION 'cash_register_not_found' USING ERRCODE='PT404';
  END IF;
  SELECT m.id INTO STRICT actor FROM core.memberships m
  WHERE m.tenant_id=p_tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active';
  SELECT core.operating_date(statement_timestamp(),b.timezone,b.business_cutoff) INTO STRICT operating_day
  FROM core.branches b WHERE b.tenant_id=p_tenant_id AND b.id=p_branch_id AND b.status='active';

  INSERT INTO sales.cash_sessions (id,tenant_id,branch_id,register_id,operator_id,business_date)
  VALUES (cash_session,p_tenant_id,p_branch_id,p_register_id,actor,operating_day)
  ON CONFLICT (tenant_id,register_id) WHERE status='open' DO NOTHING;
  IF NOT FOUND THEN RAISE EXCEPTION 'cash_register_already_open' USING ERRCODE='PT409'; END IF;
  INSERT INTO sales.cash_opening_balances (tenant_id,branch_id,cash_session_id,currency,amount)
  SELECT p_tenant_id,p_branch_id,cash_session,x.currency,x.amount::numeric
  FROM jsonb_each_text(normalized) x(currency,amount);
  result := jsonb_build_object('sessionId',cash_session,'status','open','version','1');
  INSERT INTO sales.cash_operation_receipts (tenant_id,branch_id,cash_session_id,command,operation_id,request_hash,result)
  VALUES (p_tenant_id,p_branch_id,cash_session,'open',p_operation_id,hash,result)
  ON CONFLICT DO NOTHING;
  IF NOT FOUND THEN RAISE EXCEPTION 'cash_open_invalid' USING ERRCODE='PT422'; END IF;
  INSERT INTO ops.outbox_events (tenant_id,branch_id,event_type,aggregate_type,aggregate_id,aggregate_version,correlation_id,payload)
  VALUES (p_tenant_id,p_branch_id,'cash.opened','cash_session',cash_session,1,p_operation_id,result);
  RETURN result;
EXCEPTION WHEN no_data_found THEN
  RAISE EXCEPTION 'cash_open_forbidden' USING ERRCODE='42501';
END;
$$;

CREATE FUNCTION sales.record_cash_movement(
  p_tenant_id uuid,p_branch_id uuid,p_cash_session_id uuid,p_direction text,p_currency text,
  p_amount text,p_reason text,p_expected_version bigint,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  actor uuid;
  target record;
  prior record;
  hash bytea;
  amount numeric;
  delta numeric;
  available numeric;
  movement uuid := gen_random_uuid();
  revision bigint;
  reason text := btrim(p_reason);
  result jsonb;
BEGIN
  IF p_branch_id IS NULL OR NOT api.has_permission(p_tenant_id,'cash.adjust',p_branch_id) THEN
    RAISE EXCEPTION 'cash_movement_forbidden' USING ERRCODE='42501';
  END IF;
  IF p_cash_session_id IS NULL OR p_operation_id IS NULL OR p_expected_version IS NULL OR p_expected_version<1
    OR p_direction IS NULL OR p_direction NOT IN ('in','out')
    OR p_currency IS NULL OR p_currency NOT IN ('MXN','USD')
    OR reason IS NULL OR char_length(reason) NOT BETWEEN 3 AND 240
    OR p_amount IS NULL OR p_amount !~ '^[0-9]{1,14}([.][0-9]{1,2})?$' THEN
    RAISE EXCEPTION 'cash_movement_invalid' USING ERRCODE='PT422';
  END IF;
  amount := round(p_amount::numeric,2);
  IF amount<=0 THEN RAISE EXCEPTION 'cash_movement_invalid' USING ERRCODE='PT422'; END IF;
  delta := CASE p_direction WHEN 'in' THEN amount ELSE -amount END;
  hash := sha256(convert_to(jsonb_build_array(p_branch_id,p_cash_session_id,p_direction,p_currency,amount,reason,p_expected_version)::text,'UTF8'));
  PERFORM pg_advisory_xact_lock(hashtextextended('sales.cash-adjust:' || p_tenant_id || ':' || p_operation_id,0));
  SELECT r.request_hash,r.result INTO prior FROM sales.cash_operation_receipts r
  WHERE r.tenant_id=p_tenant_id AND r.branch_id=p_branch_id AND r.command='adjust' AND r.operation_id=p_operation_id;
  IF FOUND THEN
    IF prior.request_hash<>hash THEN RAISE EXCEPTION 'cash_idempotency_conflict' USING ERRCODE='PT409'; END IF;
    RETURN prior.result;
  END IF;

  SELECT s.status,s.version INTO target FROM sales.cash_sessions s
  WHERE s.tenant_id=p_tenant_id AND s.branch_id=p_branch_id AND s.id=p_cash_session_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'cash_session_not_found' USING ERRCODE='PT404'; END IF;
  IF target.status<>'open' THEN RAISE EXCEPTION 'cash_session_not_open' USING ERRCODE='PT409'; END IF;
  IF target.version<>p_expected_version THEN RAISE EXCEPTION 'cash_version_conflict' USING ERRCODE='PT409'; END IF;
  SELECT m.id INTO STRICT actor FROM core.memberships m
  WHERE m.tenant_id=p_tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active';
  SELECT b.amount+COALESCE((
    SELECT sum(m.amount_delta) FROM sales.cash_movements m
    WHERE m.tenant_id=b.tenant_id AND m.branch_id=b.branch_id AND m.cash_session_id=b.cash_session_id AND m.currency=b.currency
  ),0) INTO available FROM sales.cash_opening_balances b
  WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id AND b.cash_session_id=p_cash_session_id AND b.currency=p_currency;
  IF NOT FOUND THEN RAISE EXCEPTION 'cash_currency_not_open' USING ERRCODE='PT422'; END IF;
  IF available+delta<0 THEN RAISE EXCEPTION 'cash_insufficient_funds' USING ERRCODE='PT409'; END IF;
  IF available+delta>99999999999999.99 THEN RAISE EXCEPTION 'cash_movement_invalid' USING ERRCODE='PT422'; END IF;

  INSERT INTO sales.cash_movements (id,tenant_id,branch_id,cash_session_id,operator_id,currency,amount_delta,kind,operation_id,reason)
  VALUES (movement,p_tenant_id,p_branch_id,p_cash_session_id,actor,p_currency,delta,
    CASE p_direction WHEN 'in' THEN 'manual_in' ELSE 'manual_out' END,p_operation_id,reason);
  UPDATE sales.cash_sessions SET version=version+1
  WHERE tenant_id=p_tenant_id AND branch_id=p_branch_id AND id=p_cash_session_id
  RETURNING version INTO STRICT revision;
  result := jsonb_build_object('sessionId',p_cash_session_id,'movementId',movement,'status','open','version',revision::text);
  INSERT INTO sales.cash_operation_receipts (tenant_id,branch_id,cash_session_id,command,operation_id,request_hash,result)
  VALUES (p_tenant_id,p_branch_id,p_cash_session_id,'adjust',p_operation_id,hash,result)
  ON CONFLICT DO NOTHING;
  IF NOT FOUND THEN RAISE EXCEPTION 'cash_movement_invalid' USING ERRCODE='PT422'; END IF;
  INSERT INTO ops.outbox_events (tenant_id,branch_id,event_type,aggregate_type,aggregate_id,aggregate_version,correlation_id,payload)
  VALUES (p_tenant_id,p_branch_id,'cash.movement_recorded','cash_session',p_cash_session_id,revision,p_operation_id,result);
  RETURN result;
EXCEPTION
  WHEN no_data_found THEN RAISE EXCEPTION 'cash_movement_forbidden' USING ERRCODE='42501';
  WHEN unique_violation THEN RAISE EXCEPTION 'cash_movement_invalid' USING ERRCODE='PT422';
END;
$$;

GRANT tavora_cash_writer TO postgres;
GRANT CREATE ON SCHEMA sales TO tavora_cash_writer;
ALTER FUNCTION sales.open_cash_session(uuid,uuid,uuid,jsonb,uuid) OWNER TO tavora_cash_writer;
ALTER FUNCTION sales.record_cash_movement(uuid,uuid,uuid,text,text,text,text,bigint,uuid) OWNER TO tavora_cash_writer;
REVOKE CREATE ON SCHEMA sales FROM tavora_cash_writer;
REVOKE tavora_cash_writer FROM postgres;
REVOKE ALL ON FUNCTION sales.open_cash_session(uuid,uuid,uuid,jsonb,uuid),
  sales.record_cash_movement(uuid,uuid,uuid,text,text,text,text,bigint,uuid)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sales.open_cash_session(uuid,uuid,uuid,jsonb,uuid),
  sales.record_cash_movement(uuid,uuid,uuid,text,text,text,text,bigint,uuid) TO authenticated;

CREATE FUNCTION api.open_cash_session(
  p_tenant_id uuid,p_branch_id uuid,p_register_id uuid,p_opening_amounts jsonb,p_operation_id uuid
) RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.open_cash_session(p_tenant_id,p_branch_id,p_register_id,p_opening_amounts,p_operation_id) $$;

CREATE FUNCTION api.record_cash_movement(
  p_tenant_id uuid,p_branch_id uuid,p_cash_session_id uuid,p_direction text,p_currency text,p_amount text,
  p_reason text,p_expected_version bigint,p_operation_id uuid
) RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.record_cash_movement(p_tenant_id,p_branch_id,p_cash_session_id,p_direction,p_currency,
  p_amount,p_reason,p_expected_version,p_operation_id) $$;

CREATE FUNCTION api.cash_session_state(p_tenant_id uuid,p_branch_id uuid,p_cash_session_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $$
  SELECT jsonb_build_object('sessionId',s.id,'registerId',s.register_id,'status',s.status,
    'version',s.version::text,'businessDate',s.business_date,'openedAt',s.opened_at,
    'balances',(SELECT jsonb_agg(jsonb_build_object('currency',b.currency,
      'opening',round(b.amount,2)::text,'available',round(b.amount+COALESCE((
        SELECT sum(m.amount_delta) FROM sales.cash_movements m
        WHERE m.tenant_id=b.tenant_id AND m.branch_id=b.branch_id AND m.cash_session_id=b.cash_session_id AND m.currency=b.currency
      ),0),2)::text) ORDER BY b.currency)
      FROM sales.cash_opening_balances b
      WHERE b.tenant_id=s.tenant_id AND b.branch_id=s.branch_id AND b.cash_session_id=s.id))
  FROM sales.cash_sessions s
  WHERE s.tenant_id=p_tenant_id AND s.branch_id=p_branch_id AND s.id=p_cash_session_id
$$;

REVOKE ALL ON FUNCTION api.open_cash_session(uuid,uuid,uuid,jsonb,uuid),
  api.record_cash_movement(uuid,uuid,uuid,text,text,text,text,bigint,uuid),api.cash_session_state(uuid,uuid,uuid)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION api.open_cash_session(uuid,uuid,uuid,jsonb,uuid),
  api.record_cash_movement(uuid,uuid,uuid,text,text,text,text,bigint,uuid),api.cash_session_state(uuid,uuid,uuid)
  TO authenticated;
