-- RD-07.04 (cut B): double-entry ledger for cash events. ADR-019 (owner-approved provisionally; the
-- accountant's validation is pending, so every value below is configurable data, not code).
-- Entries are published by AFTER INSERT triggers on the cash subledger, in the same transaction as the cash
-- fact (FE-030, FE-092): a failed entry rolls the cash operation back. Entries and lines are immutable.
-- Not posted yet (outside the cash scope or without an event to hang them on): revenue recognition at
-- fulfilment (ADR-007; until then payments and their refunds sit in 2120), tips, FX revaluation.

DO $$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='tavora_ledger_writer') THEN
    CREATE ROLE tavora_ledger_writer NOLOGIN;
  END IF;
END;
$$;
GRANT authenticated TO tavora_ledger_writer;
-- Schema access only; every table stays closed to clients except the column grants and policies below.
GRANT USAGE ON SCHEMA finance TO authenticated;

-- Owners also receive finance.read and finance.post (both already exist in the catalogue).
CREATE POLICY onboarding_read_finance_permissions ON core.permissions FOR SELECT TO tavora_onboarder
  USING (code IN ('finance.read','finance.post'));
CREATE OR REPLACE FUNCTION core.grant_cash_owner_permissions()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $$
BEGIN
  INSERT INTO core.role_permissions (tenant_id,role_id,permission_id,created_by)
  SELECT NEW.tenant_id,NEW.id,id,NEW.created_by FROM core.permissions
  WHERE code IN ('cash.read','cash.open','cash.adjust','cash.close','payments.capture',
    'refunds.request','refunds.approve','refunds.execute','finance.read','finance.post')
  -- A conflict target would require SELECT on role_permissions for the insert-only onboarder.
  ON CONFLICT DO NOTHING;
  RETURN NULL;
END;
$$;
INSERT INTO core.role_permissions (tenant_id,role_id,permission_id)
SELECT r.tenant_id,r.id,p.id FROM core.roles r CROSS JOIN core.permissions p
WHERE r.code='owner' AND r.scope='tenant' AND r.status='active' AND p.code IN ('finance.read','finance.post')
ON CONFLICT (tenant_id,role_id,permission_id) DO NOTHING;

CREATE TABLE finance.accounts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES core.tenants(id),
  code text NOT NULL CHECK (code ~ '^[0-9]{4}$'),
  name text NOT NULL CHECK (btrim(name)<>''),
  nature text NOT NULL CHECK (nature IN ('asset','contra_asset','liability','equity','income','contra_income',
    'cost','expense','result')),
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active','archived')),
  created_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  UNIQUE (tenant_id,code),
  UNIQUE (tenant_id,id)
);

CREATE TABLE finance.accounting_periods (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES core.tenants(id),
  period_start date NOT NULL,
  period_end date NOT NULL,
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open','closed')),
  created_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  CHECK (period_end>=period_start),
  UNIQUE (tenant_id,period_start)
);

CREATE TABLE finance.exchange_rates (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  currency text NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
  rate numeric(20,10) NOT NULL CHECK (rate>0),
  rate_type text NOT NULL DEFAULT 'accounting' CHECK (rate_type IN ('sale','accounting','settlement')),
  source text NOT NULL CHECK (char_length(btrim(source)) BETWEEN 3 AND 80),
  effective_from timestamptz NOT NULL,
  valid_until timestamptz NOT NULL,
  authorized_by uuid NOT NULL,
  operation_id uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  CHECK (valid_until>effective_from),
  UNIQUE (tenant_id,operation_id),
  UNIQUE (tenant_id,branch_id,currency,rate_type,effective_from),
  FOREIGN KEY (tenant_id,branch_id) REFERENCES core.branches(tenant_id,id),
  FOREIGN KEY (tenant_id,authorized_by) REFERENCES core.memberships(tenant_id,id)
);
CREATE INDEX exchange_rate_lookup ON finance.exchange_rates(tenant_id,branch_id,currency,effective_from DESC);
CREATE INDEX exchange_rate_authorizer ON finance.exchange_rates(tenant_id,authorized_by);

-- A shift enters the ledger only if its opening was published; earlier shifts are never half-posted.
CREATE TABLE finance.ledgered_cash_sessions (
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  cash_session_id uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  PRIMARY KEY (tenant_id,branch_id,cash_session_id),
  FOREIGN KEY (tenant_id,branch_id,cash_session_id) REFERENCES sales.cash_sessions(tenant_id,branch_id,id)
);

CREATE TABLE finance.journal_entries (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  cash_session_id uuid NOT NULL,
  business_date date NOT NULL,
  status text NOT NULL DEFAULT 'posted' CHECK (status='posted'),
  source_type text NOT NULL CHECK (source_type IN ('cash_session','cash_movement')),
  source_id uuid NOT NULL,
  posting_kind text NOT NULL CHECK (char_length(posting_kind) BETWEEN 1 AND 40),
  currency text NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
  fx_rate numeric(20,10) NOT NULL CHECK (fx_rate>0),
  reversal_of uuid,
  created_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  UNIQUE (tenant_id,id),
  UNIQUE (tenant_id,source_type,source_id,posting_kind),
  FOREIGN KEY (tenant_id,branch_id,cash_session_id) REFERENCES finance.ledgered_cash_sessions(tenant_id,branch_id,cash_session_id),
  FOREIGN KEY (tenant_id,reversal_of) REFERENCES finance.journal_entries(tenant_id,id)
);
CREATE INDEX journal_entry_session ON finance.journal_entries(tenant_id,branch_id,cash_session_id);
CREATE INDEX journal_entry_reversal ON finance.journal_entries(tenant_id,reversal_of) WHERE reversal_of IS NOT NULL;

CREATE TABLE finance.journal_lines (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  entry_id uuid NOT NULL,
  line_no smallint NOT NULL CHECK (line_no>0),
  account_id uuid NOT NULL,
  currency text NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
  original_amount numeric(20,6) NOT NULL CHECK (original_amount>0 AND original_amount=round(original_amount,2)),
  fx_rate numeric(20,10) NOT NULL CHECK (fx_rate>0),
  debit numeric(20,6) NOT NULL CHECK (debit>=0 AND debit=round(debit,2)),
  credit numeric(20,6) NOT NULL CHECK (credit>=0 AND credit=round(credit,2)),
  -- Exactly one side is positive (FE-030).
  CHECK ((debit>0 AND credit=0) OR (credit>0 AND debit=0)),
  UNIQUE (entry_id,line_no),
  FOREIGN KEY (tenant_id,entry_id) REFERENCES finance.journal_entries(tenant_id,id),
  FOREIGN KEY (tenant_id,account_id) REFERENCES finance.accounts(tenant_id,id)
);
CREATE INDEX journal_line_account ON finance.journal_lines(tenant_id,account_id);
CREATE INDEX journal_line_entry ON finance.journal_lines(tenant_id,entry_id);

ALTER TABLE finance.accounts ENABLE ROW LEVEL SECURITY;
ALTER TABLE finance.accounting_periods ENABLE ROW LEVEL SECURITY;
ALTER TABLE finance.exchange_rates ENABLE ROW LEVEL SECURITY;
ALTER TABLE finance.ledgered_cash_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE finance.journal_entries ENABLE ROW LEVEL SECURITY;
ALTER TABLE finance.journal_lines ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON finance.accounts,finance.accounting_periods,finance.exchange_rates,
  finance.ledgered_cash_sessions,finance.journal_entries,finance.journal_lines
  FROM PUBLIC,anon,authenticated,service_role;

-- Nothing in the ledger changes after it is written; corrections are compensating entries.
CREATE FUNCTION finance.guard_ledger_records() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $$
BEGIN
  RAISE EXCEPTION 'ledger_records_immutable' USING ERRCODE='42501';
END;
$$;
REVOKE ALL ON FUNCTION finance.guard_ledger_records() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER journal_entries_immutable BEFORE UPDATE OR DELETE ON finance.journal_entries
  FOR EACH ROW EXECUTE FUNCTION finance.guard_ledger_records();
CREATE TRIGGER journal_lines_immutable BEFORE UPDATE OR DELETE ON finance.journal_lines
  FOR EACH ROW EXECUTE FUNCTION finance.guard_ledger_records();
CREATE TRIGGER exchange_rates_immutable BEFORE UPDATE OR DELETE ON finance.exchange_rates
  FOR EACH ROW EXECUTE FUNCTION finance.guard_ledger_records();
CREATE TRIGGER ledgered_sessions_immutable BEFORE UPDATE OR DELETE ON finance.ledgered_cash_sessions
  FOR EACH ROW EXECUTE FUNCTION finance.guard_ledger_records();
CREATE TRIGGER accounts_not_deletable BEFORE DELETE ON finance.accounts
  FOR EACH ROW EXECUTE FUNCTION finance.guard_ledger_records();

-- Debits equal credits for every entry, checked when the transaction commits.
CREATE FUNCTION finance.check_entry_balance() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $$
BEGIN
  IF (SELECT COALESCE(sum(l.debit),0)-COALESCE(sum(l.credit),0) FROM finance.journal_lines l
      WHERE l.tenant_id=NEW.tenant_id AND l.entry_id=NEW.entry_id)<>0 THEN
    RAISE EXCEPTION 'ledger_entry_unbalanced' USING ERRCODE='23514';
  END IF;
  RETURN NULL;
END;
$$;
CREATE CONSTRAINT TRIGGER journal_lines_balanced AFTER INSERT ON finance.journal_lines
  DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION finance.check_entry_balance();

-- Least privilege for the ledger writer: writes the ledger, reads only what posting needs.
GRANT SELECT,INSERT ON finance.accounts,finance.exchange_rates,finance.ledgered_cash_sessions,
  finance.journal_entries,finance.journal_lines TO tavora_ledger_writer;
GRANT SELECT ON finance.accounting_periods TO tavora_ledger_writer;
GRANT SELECT (id,base_currency) ON core.tenants TO tavora_ledger_writer;
GRANT SELECT (id,tenant_id,branch_id,business_date) ON sales.cash_sessions TO tavora_ledger_writer;
GRANT SELECT (id,tenant_id,branch_id,cash_session_id,currency,amount_delta,kind) ON sales.cash_movements
  TO tavora_ledger_writer;
GRANT SELECT (tenant_id,branch_id,cash_session_id,currency,amount) ON sales.cash_opening_balances
  TO tavora_ledger_writer;
GRANT SELECT (tenant_id,branch_id,cash_session_id,currency,counted,difference) ON sales.cash_closures
  TO tavora_ledger_writer;
GRANT INSERT (tenant_id,branch_id,actor_id,action,resource_type,resource_id,result,reason_code,changes,
  request_id) ON ops.audit_events TO tavora_ledger_writer;
GRANT authenticated TO tavora_ledger_writer;

CREATE POLICY ledger_read_tenants ON core.tenants FOR SELECT TO tavora_ledger_writer USING (true);
CREATE POLICY ledger_read_sessions ON sales.cash_sessions FOR SELECT TO tavora_ledger_writer USING (true);
CREATE POLICY ledger_read_movements ON sales.cash_movements FOR SELECT TO tavora_ledger_writer USING (true);
CREATE POLICY ledger_read_openings ON sales.cash_opening_balances FOR SELECT TO tavora_ledger_writer USING (true);
CREATE POLICY ledger_read_closures ON sales.cash_closures FOR SELECT TO tavora_ledger_writer USING (true);
CREATE POLICY ledger_accounts_all ON finance.accounts FOR SELECT TO tavora_ledger_writer USING (true);
CREATE POLICY ledger_accounts_insert ON finance.accounts FOR INSERT TO tavora_ledger_writer WITH CHECK (true);
CREATE POLICY ledger_periods_read ON finance.accounting_periods FOR SELECT TO tavora_ledger_writer USING (true);
CREATE POLICY ledger_rates_read ON finance.exchange_rates FOR SELECT TO tavora_ledger_writer USING (true);
CREATE POLICY ledger_rates_insert ON finance.exchange_rates FOR INSERT TO tavora_ledger_writer
  WITH CHECK (api.has_permission(tenant_id,'finance.post',branch_id)
    AND authorized_by IN (SELECT m.id FROM core.memberships m
      WHERE m.tenant_id=exchange_rates.tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
CREATE POLICY ledger_markers_read ON finance.ledgered_cash_sessions FOR SELECT TO tavora_ledger_writer USING (true);
CREATE POLICY ledger_markers_insert ON finance.ledgered_cash_sessions FOR INSERT TO tavora_ledger_writer WITH CHECK (true);
CREATE POLICY ledger_entries_read ON finance.journal_entries FOR SELECT TO tavora_ledger_writer USING (true);
CREATE POLICY ledger_entries_insert ON finance.journal_entries FOR INSERT TO tavora_ledger_writer WITH CHECK (true);
CREATE POLICY ledger_lines_read ON finance.journal_lines FOR SELECT TO tavora_ledger_writer USING (true);
CREATE POLICY ledger_lines_insert ON finance.journal_lines FOR INSERT TO tavora_ledger_writer WITH CHECK (true);
CREATE POLICY audit_fx_rate ON ops.audit_events FOR INSERT TO tavora_ledger_writer
  WITH CHECK (action='finance.fx_rate' AND resource_type='exchange_rates' AND result='applied'
    AND reason_code='fx_rate_recorded' AND actor_user_id=(SELECT auth.uid()) AND session_id IS NOT NULL
    AND EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=audit_events.tenant_id
      AND m.id=audit_events.actor_id AND m.user_id=(SELECT auth.uid()) AND m.status='active')
    AND api.has_permission(tenant_id,'finance.post',branch_id));

-- Read access: finance.read, always bound to the branch of the row.
GRANT SELECT (tenant_id,branch_id,cash_session_id,business_date,source_type,source_id,posting_kind,currency,
  fx_rate,created_at,id) ON finance.journal_entries TO authenticated;
GRANT SELECT (tenant_id,entry_id,line_no,account_id,currency,original_amount,fx_rate,debit,credit)
  ON finance.journal_lines TO authenticated;
GRANT SELECT (tenant_id,id,code,name,nature,status) ON finance.accounts TO authenticated;
CREATE POLICY journal_entries_read ON finance.journal_entries FOR SELECT TO authenticated
  USING (api.has_permission(tenant_id,'finance.read',branch_id));
CREATE POLICY journal_lines_read ON finance.journal_lines FOR SELECT TO authenticated
  USING (EXISTS (SELECT FROM finance.journal_entries e WHERE e.tenant_id=journal_lines.tenant_id
    AND e.id=journal_lines.entry_id AND api.has_permission(e.tenant_id,'finance.read',e.branch_id)));
CREATE POLICY accounts_read ON finance.accounts FOR SELECT TO authenticated
  USING (EXISTS (SELECT FROM core.branches b WHERE b.tenant_id=accounts.tenant_id
    AND api.has_permission(b.tenant_id,'finance.read',b.id)));

-- Default chart of accounts (FE-030 plus 1105 from ADR-019). Seeded on first use; codes are data.
CREATE FUNCTION finance.ensure_default_accounts(p_tenant_id uuid) RETURNS void
LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
  INSERT INTO finance.accounts (tenant_id,code,name,nature)
  SELECT p_tenant_id,a.code,a.name,a.nature FROM (VALUES
    ('1100','Caja por moneda','asset'),('1105','Efectivo en caja fuerte o en tránsito','asset'),
    ('1110','Bancos','asset'),('1120','Cobros en tránsito PSP','asset'),('1130','Clientes por cobrar','asset'),
    ('1140','Inventario','asset'),('1141','Producción en proceso','asset'),('1142','Inventario en tránsito','asset'),
    ('1150','Impuesto recuperable','asset'),('1160','Anticipos a proveedores','asset'),
    ('1200','Activo fijo','asset'),('1290','Depreciación acumulada','contra_asset'),
    ('2100','Proveedores por pagar','liability'),('2110','Impuestos por pagar','liability'),
    ('2120','Anticipos de clientes','liability'),('2130','Tarjetas de regalo','liability'),
    ('2140','Propinas por entregar','liability'),('2150','Reembolsos por pagar','liability'),
    ('2160','Recepciones no facturadas','liability'),('2170','Nómina y otras obligaciones','liability'),
    ('3100','Capital y resultados','equity'),('4100','Ventas','income'),
    ('4190','Devoluciones y descuentos','contra_income'),('5100','Costo de venta','cost'),
    ('5200','Mermas anormales','expense'),('6100','Gastos operativos','expense'),
    ('6110','Comisiones de pago','expense'),('6120','Depreciación','expense'),
    ('6130','Diferencias de caja','result'),('7100','Diferencias cambiarias','result'),
    ('7200','Otros resultados','result')) a(code,name,nature)
  ON CONFLICT (tenant_id,code) DO NOTHING
$$;

-- Publishes one two-line entry of a single currency; base amounts use the rate in force right now.
CREATE FUNCTION finance.post_cash_entry(
  p_tenant_id uuid,p_branch_id uuid,p_cash_session_id uuid,p_source_type text,p_source_id uuid,
  p_kind text,p_currency text,p_amount numeric,p_debit_code text,p_credit_code text
) RETURNS void LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  base_currency text;
  day date;
  rate numeric(20,10) := 1;
  entry_id uuid := gen_random_uuid();
  base_amount numeric;
  debit_account uuid;
  credit_account uuid;
BEGIN
  IF p_amount IS NULL OR p_amount<=0 THEN RETURN; END IF;
  SELECT s.business_date INTO STRICT day FROM sales.cash_sessions s
  WHERE s.tenant_id=p_tenant_id AND s.branch_id=p_branch_id AND s.id=p_cash_session_id;
  IF EXISTS (SELECT FROM finance.accounting_periods p WHERE p.tenant_id=p_tenant_id AND p.status='closed'
    AND day BETWEEN p.period_start AND p.period_end) THEN
    RAISE EXCEPTION 'ledger_period_closed' USING ERRCODE='PT409';
  END IF;
  SELECT t.base_currency::text INTO STRICT base_currency FROM core.tenants t WHERE t.id=p_tenant_id;
  IF p_currency<>base_currency THEN
    SELECT r.rate INTO rate FROM finance.exchange_rates r
    WHERE r.tenant_id=p_tenant_id AND r.branch_id=p_branch_id AND r.currency=p_currency
      AND r.rate_type='accounting' AND r.effective_from<=statement_timestamp()
      AND r.valid_until>statement_timestamp()
    ORDER BY r.effective_from DESC LIMIT 1;
    IF NOT FOUND THEN RAISE EXCEPTION 'ledger_fx_rate_required' USING ERRCODE='PT409'; END IF;
  END IF;
  PERFORM finance.ensure_default_accounts(p_tenant_id);
  SELECT a.id INTO STRICT debit_account FROM finance.accounts a WHERE a.tenant_id=p_tenant_id AND a.code=p_debit_code;
  SELECT a.id INTO STRICT credit_account FROM finance.accounts a WHERE a.tenant_id=p_tenant_id AND a.code=p_credit_code;
  base_amount := round(p_amount*rate,2);
  INSERT INTO finance.journal_entries (id,tenant_id,branch_id,cash_session_id,business_date,source_type,source_id,
    posting_kind,currency,fx_rate)
  VALUES (entry_id,p_tenant_id,p_branch_id,p_cash_session_id,day,p_source_type,p_source_id,p_kind,p_currency,rate);
  INSERT INTO finance.journal_lines (tenant_id,entry_id,line_no,account_id,currency,original_amount,fx_rate,debit,credit)
  VALUES (p_tenant_id,entry_id,1,debit_account,p_currency,p_amount,rate,base_amount,0),
         (p_tenant_id,entry_id,2,credit_account,p_currency,p_amount,rate,0,base_amount);
END;
$$;

CREATE FUNCTION finance.post_cash_opening() RETURNS trigger
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
BEGIN
  INSERT INTO finance.ledgered_cash_sessions (tenant_id,branch_id,cash_session_id)
  VALUES (NEW.tenant_id,NEW.branch_id,NEW.cash_session_id) ON CONFLICT DO NOTHING;
  -- The opening fund moves from the safe to the drawer; it is not income.
  PERFORM finance.post_cash_entry(NEW.tenant_id,NEW.branch_id,NEW.cash_session_id,'cash_session',
    NEW.cash_session_id,'open:' || NEW.currency,NEW.currency,NEW.amount,'1100','1105');
  RETURN NULL;
END;
$$;

CREATE FUNCTION finance.post_cash_movement() RETURNS trigger
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  debit text;
  credit text;
BEGIN
  IF NOT EXISTS (SELECT FROM finance.ledgered_cash_sessions l WHERE l.tenant_id=NEW.tenant_id
    AND l.branch_id=NEW.branch_id AND l.cash_session_id=NEW.cash_session_id) THEN
    RETURN NULL;
  END IF;
  -- Payments are held as customer advances until fulfilment exists to recognise the sale (ADR-007).
  CASE NEW.kind
    WHEN 'payment' THEN debit := '1100'; credit := '2120';
    WHEN 'refund' THEN debit := '2120'; credit := '1100';
    WHEN 'manual_in' THEN debit := '1100'; credit := '1105';
    WHEN 'manual_out' THEN debit := '1105'; credit := '1100';
  END CASE;
  PERFORM finance.post_cash_entry(NEW.tenant_id,NEW.branch_id,NEW.cash_session_id,'cash_movement',NEW.id,
    'post',NEW.currency,abs(NEW.amount_delta),debit,credit);
  RETURN NULL;
END;
$$;

CREATE FUNCTION finance.post_cash_closure() RETURNS trigger
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
BEGIN
  IF NOT EXISTS (SELECT FROM finance.ledgered_cash_sessions l WHERE l.tenant_id=NEW.tenant_id
    AND l.branch_id=NEW.branch_id AND l.cash_session_id=NEW.cash_session_id) THEN
    RETURN NULL;
  END IF;
  -- The difference goes to 6130 (never netted into sales); the counted cash returns to the safe.
  IF NEW.difference>0 THEN
    PERFORM finance.post_cash_entry(NEW.tenant_id,NEW.branch_id,NEW.cash_session_id,'cash_session',
      NEW.cash_session_id,'difference:' || NEW.currency,NEW.currency,NEW.difference,'1100','6130');
  ELSIF NEW.difference<0 THEN
    PERFORM finance.post_cash_entry(NEW.tenant_id,NEW.branch_id,NEW.cash_session_id,'cash_session',
      NEW.cash_session_id,'difference:' || NEW.currency,NEW.currency,-NEW.difference,'6130','1100');
  END IF;
  PERFORM finance.post_cash_entry(NEW.tenant_id,NEW.branch_id,NEW.cash_session_id,'cash_session',
    NEW.cash_session_id,'return:' || NEW.currency,NEW.currency,NEW.counted,'1105','1100');
  RETURN NULL;
END;
$$;

CREATE TRIGGER cash_opening_ledger AFTER INSERT ON sales.cash_opening_balances
  FOR EACH ROW EXECUTE FUNCTION finance.post_cash_opening();
CREATE TRIGGER cash_movement_ledger AFTER INSERT ON sales.cash_movements
  FOR EACH ROW EXECUTE FUNCTION finance.post_cash_movement();
CREATE TRIGGER cash_closure_ledger AFTER INSERT ON sales.cash_closures
  FOR EACH ROW EXECUTE FUNCTION finance.post_cash_closure();

-- Manual exchange rate (ADR-019 alternative 1): authorised, dated, with a short validity and an audit trail.
CREATE FUNCTION finance.record_exchange_rate(
  p_tenant_id uuid,p_branch_id uuid,p_currency text,p_rate text,p_effective_from timestamptz,
  p_valid_until timestamptz,p_source text,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  actor uuid;
  base_currency text;
  prior record;
  stored record;
  amount numeric(20,10);
BEGIN
  IF p_branch_id IS NULL OR NOT api.has_permission(p_tenant_id,'finance.post',p_branch_id) THEN
    RAISE EXCEPTION 'fx_forbidden' USING ERRCODE='42501';
  END IF;
  SELECT t.base_currency::text INTO STRICT base_currency FROM core.tenants t WHERE t.id=p_tenant_id;
  IF p_operation_id IS NULL OR p_currency IS NULL OR p_currency !~ '^[A-Z]{3}$' OR p_currency=base_currency
    OR p_rate IS NULL OR p_rate !~ '^[0-9]{1,10}([.][0-9]{1,10})?$' OR p_effective_from IS NULL
    OR p_valid_until IS NULL OR p_valid_until<=p_effective_from OR p_valid_until>p_effective_from+interval '7 days'
    OR p_source IS NULL OR char_length(btrim(p_source)) NOT BETWEEN 3 AND 80 THEN
    RAISE EXCEPTION 'fx_invalid' USING ERRCODE='PT422';
  END IF;
  amount := p_rate::numeric;
  IF amount<=0 THEN RAISE EXCEPTION 'fx_invalid' USING ERRCODE='PT422'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('finance.fx:' || p_tenant_id || ':' || p_operation_id,0));
  SELECT r.* INTO prior FROM finance.exchange_rates r WHERE r.tenant_id=p_tenant_id AND r.operation_id=p_operation_id;
  IF FOUND THEN
    IF prior.branch_id<>p_branch_id OR prior.currency<>p_currency OR prior.rate<>amount
      OR prior.effective_from<>p_effective_from OR prior.valid_until<>p_valid_until
      OR prior.source<>btrim(p_source) THEN
      RAISE EXCEPTION 'fx_idempotency_conflict' USING ERRCODE='PT409';
    END IF;
    stored := prior;
  ELSE
    SELECT m.id INTO STRICT actor FROM core.memberships m
    WHERE m.tenant_id=p_tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active';
    BEGIN
      INSERT INTO finance.exchange_rates (tenant_id,branch_id,currency,rate,source,effective_from,valid_until,
        authorized_by,operation_id)
      VALUES (p_tenant_id,p_branch_id,p_currency,amount,btrim(p_source),p_effective_from,p_valid_until,actor,
        p_operation_id)
      RETURNING * INTO stored;
    EXCEPTION WHEN unique_violation THEN
      RAISE EXCEPTION 'fx_overlap' USING ERRCODE='PT409';
    END;
    INSERT INTO ops.audit_events (tenant_id,branch_id,actor_id,action,resource_type,resource_id,result,
      reason_code,changes,request_id)
    VALUES (p_tenant_id,p_branch_id,actor,'finance.fx_rate','exchange_rates',stored.id,'applied',
      'fx_rate_recorded',jsonb_build_object('after',jsonb_build_object('currency',p_currency,'rate',p_rate,
        'effectiveFrom',p_effective_from,'validUntil',p_valid_until)),p_operation_id);
  END IF;
  RETURN jsonb_build_object('rateId',stored.id,'currency',stored.currency,'rate',stored.rate::text,
    'effectiveFrom',stored.effective_from,'validUntil',stored.valid_until);
EXCEPTION WHEN no_data_found THEN
  RAISE EXCEPTION 'fx_forbidden' USING ERRCODE='42501';
END;
$$;

-- Current rates of one branch, for the people who may read or post finance data.
CREATE FUNCTION finance.current_exchange_rates(p_tenant_id uuid,p_branch_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
BEGIN
  IF p_branch_id IS NULL OR NOT (api.has_permission(p_tenant_id,'finance.read',p_branch_id)
    OR api.has_permission(p_tenant_id,'finance.post',p_branch_id)) THEN
    RAISE EXCEPTION 'fx_forbidden' USING ERRCODE='42501';
  END IF;
  RETURN (SELECT COALESCE(jsonb_agg(jsonb_build_object('currency',x.currency,'rate',x.rate::text,
    'effectiveFrom',x.effective_from,'validUntil',x.valid_until,'source',x.source) ORDER BY x.currency),'[]'::jsonb)
    FROM (SELECT DISTINCT ON (r.currency) r.* FROM finance.exchange_rates r
      WHERE r.tenant_id=p_tenant_id AND r.branch_id=p_branch_id AND r.rate_type='accounting'
        AND r.effective_from<=statement_timestamp() AND r.valid_until>statement_timestamp()
      ORDER BY r.currency,r.effective_from DESC) x);
END;
$$;

GRANT tavora_ledger_writer TO postgres;
GRANT CREATE ON SCHEMA finance TO tavora_ledger_writer;
ALTER FUNCTION finance.check_entry_balance() OWNER TO tavora_ledger_writer;
ALTER FUNCTION finance.ensure_default_accounts(uuid) OWNER TO tavora_ledger_writer;
ALTER FUNCTION finance.post_cash_entry(uuid,uuid,uuid,text,uuid,text,text,numeric,text,text) OWNER TO tavora_ledger_writer;
ALTER FUNCTION finance.post_cash_opening() OWNER TO tavora_ledger_writer;
ALTER FUNCTION finance.post_cash_movement() OWNER TO tavora_ledger_writer;
ALTER FUNCTION finance.post_cash_closure() OWNER TO tavora_ledger_writer;
ALTER FUNCTION finance.record_exchange_rate(uuid,uuid,text,text,timestamptz,timestamptz,text,uuid)
  OWNER TO tavora_ledger_writer;
ALTER FUNCTION finance.current_exchange_rates(uuid,uuid) OWNER TO tavora_ledger_writer;
REVOKE CREATE ON SCHEMA finance FROM tavora_ledger_writer;
-- Changed while postgres is still a member of the owner role (a non-owner REVOKE removes nothing).
REVOKE ALL ON FUNCTION finance.check_entry_balance(),finance.ensure_default_accounts(uuid),
  finance.post_cash_entry(uuid,uuid,uuid,text,uuid,text,text,numeric,text,text),
  finance.post_cash_opening(),finance.post_cash_movement(),finance.post_cash_closure(),
  finance.record_exchange_rate(uuid,uuid,text,text,timestamptz,timestamptz,text,uuid),
  finance.current_exchange_rates(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION finance.record_exchange_rate(uuid,uuid,text,text,timestamptz,timestamptz,text,uuid),
  finance.current_exchange_rates(uuid,uuid) TO authenticated;
REVOKE tavora_ledger_writer FROM postgres;

CREATE FUNCTION api.record_exchange_rate(
  p_tenant_id uuid,p_branch_id uuid,p_currency text,p_rate text,p_effective_from timestamptz,
  p_valid_until timestamptz,p_source text,p_operation_id uuid
) RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT finance.record_exchange_rate(p_tenant_id,p_branch_id,p_currency,p_rate,p_effective_from,
  p_valid_until,p_source,p_operation_id) $$;
CREATE FUNCTION api.current_exchange_rates(p_tenant_id uuid,p_branch_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $$ SELECT finance.current_exchange_rates(p_tenant_id,p_branch_id) $$;
REVOKE ALL ON FUNCTION api.record_exchange_rate(uuid,uuid,text,text,timestamptz,timestamptz,text,uuid),
  api.current_exchange_rates(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION api.record_exchange_rate(uuid,uuid,text,text,timestamptz,timestamptz,text,uuid),
  api.current_exchange_rates(uuid,uuid) TO authenticated;
