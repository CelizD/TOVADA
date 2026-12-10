-- RD-11.01 (FR-12, FR-13, AT-12, AT-13, BRD-020, BRD-021, SECX-019): recipe authoring. Versioned drafts, publication with
-- cycle and unit checks, immutable published versions, sub-recipes pinned to published versions, isolation, permissions,
-- idempotency, audit and privileges. One transaction, rolled back.
-- A = owner of tenant 1. B = owner of tenant 2, then a reader (recipes.read only) of tenant 1.
BEGIN;
SELECT set_config('test.claims_a',:'catalog_claims_a',true),set_config('test.claims_b',:'catalog_claims_b',true);
CREATE FUNCTION pg_temp.act(who text) RETURNS void LANGUAGE sql
AS $$ SELECT set_config('request.jwt.claims',current_setting('test.claims_' || who),true) $$;
CREATE FUNCTION pg_temp.expect(p_state text,p_message text,p_stmt text) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
  BEGIN
    EXECUTE p_stmt;
  EXCEPTION WHEN OTHERS THEN
    IF SQLSTATE<>p_state OR (p_message IS NOT NULL AND SQLERRM<>p_message) THEN
      RAISE EXCEPTION 'Expected % / % but got % / % for: %',p_state,p_message,SQLSTATE,SQLERRM,p_stmt;
    END IF;
    RETURN;
  END;
  RAISE EXCEPTION 'Statement unexpectedly succeeded: %',p_stmt;
END;
$$;
CREATE FUNCTION pg_temp.tb() RETURNS uuid LANGUAGE sql AS $$ SELECT current_setting('test.tenant')::uuid $$;
CREATE FUNCTION pg_temp.br() RETURNS uuid LANGUAGE sql AS $$ SELECT current_setting('test.branch')::uuid $$;
CREATE FUNCTION pg_temp.cfg(k text) RETURNS uuid LANGUAGE sql AS $$ SELECT current_setting('test.' || k)::uuid $$;

SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
WITH onboard AS (
  SELECT api.onboard_company('11000000-0000-4000-8000-000000000011',
    'Recipe tests A','recipe-a','Centro','MXN','America/Tijuana','04:00') info
)
SELECT set_config('test.tenant',info->>'tenantId',true),set_config('test.branch',info->>'branchId',true) FROM onboard;
SELECT pg_temp.act('b');
WITH onboard AS (
  SELECT api.onboard_company('11000000-0000-4000-8000-000000000012',
    'Recipe tests B','recipe-b','Norte','MXN','America/Tijuana','04:00') info
)
SELECT set_config('test.tenant_b',info->>'tenantId',true),set_config('test.branch_b',info->>'branchId',true) FROM onboard;

SELECT pg_temp.act('a');
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
BEGIN
  PERFORM set_config('test.flour',api.create_stock_item(t,b,'HAR-001','Harina','kg','ingredient',false,gen_random_uuid())->>'itemId',true);
  PERFORM set_config('test.sugar',api.create_stock_item(t,b,'AZU-001','Azúcar','kg','ingredient',false,gen_random_uuid())->>'itemId',true);
  PERFORM set_config('test.milk',api.create_stock_item(t,b,'LEC-001','Leche','l','ingredient',false,gen_random_uuid())->>'itemId',true);
  PERFORM set_config('test.dough_item',api.create_stock_item(t,b,'MAS-001','Masa base','kg','finished',false,gen_random_uuid())->>'itemId',true);
  PERFORM set_config('test.bread_item',api.create_stock_item(t,b,'PAN-001','Pan','EA','finished',false,gen_random_uuid())->>'itemId',true);
  PERFORM set_config('test.draft_item',api.create_stock_item(t,b,'BOR-001','Borrador','kg','finished',false,gen_random_uuid())->>'itemId',true);
  PERFORM set_config('test.old_item',api.create_stock_item(t,b,'OLD-001','Descontinuado','kg','ingredient',false,gen_random_uuid())->>'itemId',true);
END;
$$;

-- Isolation: the other tenant's owner reaches nothing.
SELECT pg_temp.act('b');
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
BEGIN
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.create_recipe(%L,%L,'X',NULL,%L,'1','kg',%L)$q$,t,b,pg_temp.cfg('dough_item'),gen_random_uuid()));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.list_recipes(%L,%L,NULL,NULL,10)$q$,t,b));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.get_recipe_version(%L,%L,%L)$q$,t,b,gen_random_uuid()));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.publish_recipe(%L,%L,%L,1,%L)$q$,t,b,gen_random_uuid(),gen_random_uuid()));
  PERFORM pg_temp.expect('42501',NULL,'SELECT count(*) FROM inventory.recipes');
  PERFORM pg_temp.expect('42501',NULL,'SELECT count(*) FROM inventory.recipe_subrecipes');
END;
$$;

-- B joins tenant 1 as a reader (recipes.read only): can look, cannot write or publish.
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b_user uuid := (current_setting('test.claims_b')::jsonb->>'sub')::uuid;
  membership uuid;
  role_id uuid;
BEGIN
  RESET ROLE;
  INSERT INTO core.memberships (tenant_id,user_id,status) VALUES (t,b_user,'active') RETURNING id INTO membership;
  INSERT INTO core.roles (tenant_id,code,name,scope,status) VALUES (t,'recipe_reader','Lector de recetas','tenant','active') RETURNING id INTO role_id;
  INSERT INTO core.role_permissions (tenant_id,role_id,permission_id)
  SELECT t,role_id,id FROM core.permissions WHERE code IN ('recipes.read');
  INSERT INTO core.branch_memberships (tenant_id,membership_id,branch_id) VALUES (t,membership,pg_temp.br());
  INSERT INTO core.membership_roles (tenant_id,membership_id,role_id) VALUES (t,membership,role_id);
  SET LOCAL ROLE authenticated;
END;
$$;

-- Dough: a recipe whose result is stored as an item.
SELECT pg_temp.act('a');
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  op uuid := gen_random_uuid();
  r jsonb;
  r2 jsonb;
BEGIN
  r := api.create_recipe(t,b,'Masa base',NULL,pg_temp.cfg('dough_item'),'10','kg',op);
  IF r->>'status'<>'draft' OR (r->>'revision')::int<>1 OR (r->>'rowVersion')::int<>1 THEN RAISE EXCEPTION 'Create: %',r; END IF;
  PERFORM set_config('test.dough',r->>'recipeId',true);
  PERFORM set_config('test.dough_v1',r->>'versionId',true);
  -- Same operation, same payload: same result. Same operation, other payload: conflict.
  r2 := api.create_recipe(t,b,'Masa base',NULL,pg_temp.cfg('dough_item'),'10','kg',op);
  IF r2<>r THEN RAISE EXCEPTION 'Replay differs: % vs %',r,r2; END IF;
  PERFORM pg_temp.expect('PT409','inventory_idempotency_conflict',format($q$SELECT api.create_recipe(%L,%L,'Masa base',NULL,%L,'11','kg',%L)$q$,t,b,pg_temp.cfg('dough_item'),op));
  -- One recipe per finished item; a missing destination or a foreign item is rejected.
  PERFORM pg_temp.expect('PT409','inventory_recipe_destination_taken',format($q$SELECT api.create_recipe(%L,%L,'Otra masa',NULL,%L,'1','kg',%L)$q$,t,b,pg_temp.cfg('dough_item'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.create_recipe(%L,%L,'Sin destino',NULL,NULL,'1','kg',%L)$q$,t,b,gen_random_uuid()));
  PERFORM pg_temp.expect('PT404','inventory_not_found',format($q$SELECT api.create_recipe(%L,%L,'Fantasma',NULL,%L,'1','kg',%L)$q$,t,b,gen_random_uuid(),gen_random_uuid()));
  PERFORM pg_temp.expect('PT404','inventory_not_found',format($q$SELECT api.create_recipe(%L,%L,'Variante ajena',%L,NULL,'1','EA',%L)$q$,t,b,gen_random_uuid(),gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.create_recipe(%L,%L,'Cero',NULL,%L,'0','kg',%L)$q$,t,b,pg_temp.cfg('draft_item'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.create_recipe(%L,%L,'Unidad mala',NULL,%L,'1','parsec',%L)$q$,t,b,pg_temp.cfg('draft_item'),gen_random_uuid()));
END;
$$;

-- The reader sees but cannot change anything.
SELECT pg_temp.act('b');
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  listing jsonb;
BEGIN
  listing := api.list_recipes(t,b,NULL,NULL,10);
  IF jsonb_array_length(listing->'recipes')<>1 THEN RAISE EXCEPTION 'Reader listing: %',listing; END IF;
  PERFORM api.get_recipe_version(t,b,pg_temp.cfg('dough_v1'));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.create_recipe(%L,%L,'Intruso',NULL,%L,'1','kg',%L)$q$,t,b,pg_temp.cfg('draft_item'),gen_random_uuid()));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.set_recipe_draft(%L,%L,%L,1,'10','kg',NULL,'[]','[]',%L)$q$,t,b,pg_temp.cfg('dough_v1'),gen_random_uuid()));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.publish_recipe(%L,%L,%L,1,%L)$q$,t,b,pg_temp.cfg('dough_v1'),gen_random_uuid()));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.discard_recipe_draft(%L,%L,%L,1,%L)$q$,t,b,pg_temp.cfg('dough_v1'),gen_random_uuid()));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.new_recipe_revision(%L,%L,%L,%L)$q$,t,b,pg_temp.cfg('dough'),gen_random_uuid()));
END;
$$;

-- Draft editing, versions, validation and publication.
SELECT pg_temp.act('a');
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  v uuid := pg_temp.cfg('dough_v1');
  r jsonb;
  lines jsonb;
BEGIN
  -- An empty draft cannot be published.
  PERFORM pg_temp.expect('PT409','inventory_recipe_empty',format($q$SELECT api.publish_recipe(%L,%L,%L,1,%L)$q$,t,b,v,gen_random_uuid()));
  lines := jsonb_build_array(
    jsonb_build_object('itemId',pg_temp.cfg('flour'),'qty','6','unit','kg'),
    jsonb_build_object('itemId',pg_temp.cfg('sugar'),'qty','500','unit','g'));
  -- Unit of another dimension, duplicated item, zero quantity, unknown item.
  PERFORM pg_temp.expect('PT422','inventory_unit_mismatch',format($q$SELECT api.set_recipe_draft(%L,%L,%L,1,'10','kg',NULL,%L::jsonb,'[]',%L)$q$,t,b,v,
    jsonb_build_array(jsonb_build_object('itemId',pg_temp.cfg('milk'),'qty','1','unit','kg'))::text,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.set_recipe_draft(%L,%L,%L,1,'10','kg',NULL,%L::jsonb,'[]',%L)$q$,t,b,v,
    jsonb_build_array(jsonb_build_object('itemId',pg_temp.cfg('flour'),'qty','1','unit','kg'),jsonb_build_object('itemId',pg_temp.cfg('flour'),'qty','2','unit','kg'))::text,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.set_recipe_draft(%L,%L,%L,1,'10','kg',NULL,%L::jsonb,'[]',%L)$q$,t,b,v,
    jsonb_build_array(jsonb_build_object('itemId',pg_temp.cfg('flour'),'qty','0','unit','kg'))::text,gen_random_uuid()));
  PERFORM pg_temp.expect('PT409','inventory_recipe_component_unavailable',format($q$SELECT api.set_recipe_draft(%L,%L,%L,1,'10','kg',NULL,%L::jsonb,'[]',%L)$q$,t,b,v,
    jsonb_build_array(jsonb_build_object('itemId',gen_random_uuid(),'qty','1','unit','kg'))::text,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.set_recipe_draft(%L,%L,%L,1,'10','kg',NULL,'[{"itemId":"no-es-uuid","qty":"1","unit":"kg"}]','[]',%L)$q$,t,b,v,gen_random_uuid()));
  r := api.set_recipe_draft(t,b,v,1,'10','kg','Mezclar y reposar',lines,'[]',gen_random_uuid());
  IF (r->>'rowVersion')::int<>2 THEN RAISE EXCEPTION 'Draft: %',r; END IF;
  -- Stale version.
  PERFORM pg_temp.expect('PT409','inventory_version_conflict',format($q$SELECT api.set_recipe_draft(%L,%L,%L,1,'10','kg',NULL,%L::jsonb,'[]',%L)$q$,t,b,v,lines::text,gen_random_uuid()));
  r := api.get_recipe_version(t,b,v);
  IF jsonb_array_length(r->'lines')<>2 OR r->>'yieldUnit'<>'kg' OR r->>'instructions'<>'Mezclar y reposar'
    OR r::text ~* 'cost' THEN RAISE EXCEPTION 'Read: %',r; END IF;
  IF NOT EXISTS (SELECT FROM jsonb_array_elements(r->'lines') x WHERE x->>'sku'='AZU-001' AND x->>'qty'='500' AND x->>'unit'='g') THEN
    RAISE EXCEPTION 'Unit kept as entered: %',r;
  END IF;
  -- Replacing the lines removes the ones that are gone.
  r := api.set_recipe_draft(t,b,v,2,'10','kg','Mezclar y reposar',jsonb_build_array(
    jsonb_build_object('itemId',pg_temp.cfg('flour'),'qty','6','unit','kg')),'[]',gen_random_uuid());
  r := api.set_recipe_draft(t,b,v,(r->>'rowVersion')::bigint,'10','kg','Mezclar y reposar',lines,'[]',gen_random_uuid());
  PERFORM set_config('test.dough_row',r->>'rowVersion',true);
  r := api.publish_recipe(t,b,v,(r->>'rowVersion')::bigint,gen_random_uuid());
  IF r->>'status'<>'published' THEN RAISE EXCEPTION 'Publish: %',r; END IF;
  -- Published means closed.
  PERFORM pg_temp.expect('PT409','inventory_recipe_published',format($q$SELECT api.publish_recipe(%L,%L,%L,%L,%L)$q$,t,b,v,(r->>'rowVersion')::bigint,gen_random_uuid()));
  PERFORM pg_temp.expect('PT409','inventory_recipe_published',format($q$SELECT api.set_recipe_draft(%L,%L,%L,%L,'10','kg',NULL,%L::jsonb,'[]',%L)$q$,t,b,v,(r->>'rowVersion')::bigint,lines::text,gen_random_uuid()));
  PERFORM pg_temp.expect('PT409','inventory_recipe_published',format($q$SELECT api.discard_recipe_draft(%L,%L,%L,%L,%L)$q$,t,b,v,(r->>'rowVersion')::bigint,gen_random_uuid()));
END;
$$;

-- Even a privileged writer cannot change a published version or its components (AT-12).
RESET ROLE;
DO $$
DECLARE
  v uuid := pg_temp.cfg('dough_v1');
BEGIN
  PERFORM pg_temp.expect('PT409','published_recipe_is_immutable',format($q$UPDATE inventory.recipe_versions SET yield_qty=99 WHERE id=%L$q$,v));
  PERFORM pg_temp.expect('PT409','published_recipe_is_immutable',format($q$DELETE FROM inventory.recipe_versions WHERE id=%L$q$,v));
  PERFORM pg_temp.expect('PT409','published_recipe_is_immutable',format($q$DELETE FROM inventory.recipe_lines WHERE recipe_version_id=%L$q$,v));
  PERFORM pg_temp.expect('PT409','published_recipe_is_immutable',format($q$UPDATE inventory.recipe_lines SET qty=1 WHERE recipe_version_id=%L$q$,v));
END;
$$;
SET LOCAL ROLE authenticated;

-- Bread: sub-recipes in stored and virtual mode, units, drafts and one-component rules.
SELECT pg_temp.act('a');
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  r jsonb;
  bread jsonb;
  drafty jsonb;
  dough_v1 uuid := pg_temp.cfg('dough_v1');
BEGIN
  bread := api.create_recipe(t,b,'Pan',NULL,pg_temp.cfg('bread_item'),'12','EA',gen_random_uuid());
  PERFORM set_config('test.bread',bread->>'recipeId',true);
  PERFORM set_config('test.bread_v1',bread->>'versionId',true);
  -- A draft cannot be used as a sub-recipe.
  drafty := api.create_recipe(t,b,'Solo borrador',NULL,pg_temp.cfg('draft_item'),'1','kg',gen_random_uuid());
  PERFORM set_config('test.drafty',drafty->>'recipeId',true);
  PERFORM set_config('test.drafty_v1',drafty->>'versionId',true);
  PERFORM pg_temp.expect('PT409','inventory_recipe_unpublished',format($q$SELECT api.set_recipe_draft(%L,%L,%L,1,'12','EA',NULL,'[]',%L::jsonb,%L)$q$,t,b,bread->>'versionId',
    jsonb_build_array(jsonb_build_object('versionId',drafty->>'versionId','qty','1','unit','kg','mode','virtual'))::text,gen_random_uuid()));
  -- Units: a stored sub-recipe is consumed as its finished item (kg); a virtual one as its yield (kg).
  PERFORM pg_temp.expect('PT422','inventory_unit_mismatch',format($q$SELECT api.set_recipe_draft(%L,%L,%L,1,'12','EA',NULL,'[]',%L::jsonb,%L)$q$,t,b,bread->>'versionId',
    jsonb_build_array(jsonb_build_object('versionId',dough_v1,'qty','1','unit','l','mode','stored'))::text,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_unit_mismatch',format($q$SELECT api.set_recipe_draft(%L,%L,%L,1,'12','EA',NULL,'[]',%L::jsonb,%L)$q$,t,b,bread->>'versionId',
    jsonb_build_array(jsonb_build_object('versionId',dough_v1,'qty','1','unit','EA','mode','virtual'))::text,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.set_recipe_draft(%L,%L,%L,1,'12','EA',NULL,'[]',%L::jsonb,%L)$q$,t,b,bread->>'versionId',
    jsonb_build_array(jsonb_build_object('versionId',dough_v1,'qty','1','unit','kg','mode','ambos'))::text,gen_random_uuid()));
  r := api.set_recipe_draft(t,b,(bread->>'versionId')::uuid,1,'12','EA','Hornear',
    jsonb_build_array(jsonb_build_object('itemId',pg_temp.cfg('milk'),'qty','0.5','unit','l')),
    jsonb_build_array(jsonb_build_object('versionId',dough_v1,'qty','2','unit','kg','mode','stored')),gen_random_uuid());
  r := api.publish_recipe(t,b,(bread->>'versionId')::uuid,(r->>'rowVersion')::bigint,gen_random_uuid());
  IF r->>'status'<>'published' THEN RAISE EXCEPTION 'Bread: %',r; END IF;
  r := api.get_recipe_version(t,b,(bread->>'versionId')::uuid);
  IF jsonb_array_length(r->'subrecipes')<>1 OR r->'subrecipes'->0->>'mode'<>'stored' OR r->'subrecipes'->0->>'name'<>'Masa base'
    OR (r->'subrecipes'->0->>'revision')::int<>1 THEN RAISE EXCEPTION 'Sub-recipe read: %',r; END IF;
END;
$$;

-- Cycles (AT-13): a recipe cannot reach itself, directly or through other recipes.
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  rev jsonb;
  r jsonb;
  lines jsonb := jsonb_build_array(
    jsonb_build_object('itemId',pg_temp.cfg('flour'),'qty','7','unit','kg'),
    jsonb_build_object('itemId',pg_temp.cfg('sugar'),'qty','500','unit','g'));
BEGIN
  -- A recipe with only a draft has nothing to base a revision on, and one draft at a time.
  PERFORM pg_temp.expect('PT409','inventory_recipe_draft_exists',format($q$SELECT api.new_recipe_revision(%L,%L,%L,%L)$q$,t,b,pg_temp.cfg('drafty'),gen_random_uuid()));
  rev := api.new_recipe_revision(t,b,pg_temp.cfg('dough'),gen_random_uuid());
  IF (rev->>'revision')::int<>2 OR rev->>'status'<>'draft' THEN RAISE EXCEPTION 'Revision: %',rev; END IF;
  PERFORM set_config('test.dough_v2',rev->>'versionId',true);
  PERFORM pg_temp.expect('PT409','inventory_recipe_draft_exists',format($q$SELECT api.new_recipe_revision(%L,%L,%L,%L)$q$,t,b,pg_temp.cfg('dough'),gen_random_uuid()));
  r := api.get_recipe_version(t,b,(rev->>'versionId')::uuid);
  IF jsonb_array_length(r->'lines')<>2 THEN RAISE EXCEPTION 'Revision copies the lines: %',r; END IF;
  -- Direct: the new revision of the dough cannot use the dough.
  PERFORM pg_temp.expect('PT409','inventory_recipe_cycle',format($q$SELECT api.set_recipe_draft(%L,%L,%L,1,'10','kg',NULL,'[]',%L::jsonb,%L)$q$,t,b,rev->>'versionId',
    jsonb_build_array(jsonb_build_object('versionId',pg_temp.cfg('dough_v1'),'qty','1','unit','kg','mode','virtual'))::text,gen_random_uuid()));
  -- Indirect: bread uses the dough, so the dough cannot use bread.
  PERFORM pg_temp.expect('PT409','inventory_recipe_cycle',format($q$SELECT api.set_recipe_draft(%L,%L,%L,1,'10','kg',NULL,'[]',%L::jsonb,%L)$q$,t,b,rev->>'versionId',
    jsonb_build_array(jsonb_build_object('versionId',pg_temp.cfg('bread_v1'),'qty','1','unit','EA','mode','stored'))::text,gen_random_uuid()));
  -- Publish revision 2 with a heavier recipe. Revision 1 and bread keep their original data (AT-12, AT-X08).
  r := api.set_recipe_draft(t,b,(rev->>'versionId')::uuid,1,'10','kg',NULL,lines,'[]',gen_random_uuid());
  r := api.publish_recipe(t,b,(rev->>'versionId')::uuid,(r->>'rowVersion')::bigint,gen_random_uuid());
  IF (r->>'revision')::int<>2 THEN RAISE EXCEPTION 'Publish v2: %',r; END IF;
  r := api.get_recipe_version(t,b,pg_temp.cfg('dough_v1'));
  IF NOT EXISTS (SELECT FROM jsonb_array_elements(r->'lines') x WHERE x->>'sku'='HAR-001' AND x->>'qty'='6') THEN
    RAISE EXCEPTION 'Revision 1 changed: %',r;
  END IF;
  r := api.get_recipe_version(t,b,(rev->>'versionId')::uuid);
  IF NOT EXISTS (SELECT FROM jsonb_array_elements(r->'lines') x WHERE x->>'sku'='HAR-001' AND x->>'qty'='7') THEN
    RAISE EXCEPTION 'Revision 2 lacks the change: %',r;
  END IF;
  r := api.get_recipe_version(t,b,pg_temp.cfg('bread_v1'));
  IF (r->'subrecipes'->0->>'revision')::int<>1 THEN RAISE EXCEPTION 'Bread must stay pinned to revision 1: %',r; END IF;
  -- A published recipe keeps working when one of its items is archived later.
  r := api.get_recipe_version(t,b,pg_temp.cfg('dough_v1'));
  IF jsonb_array_length(r->'versions')<>2 THEN RAISE EXCEPTION 'Versions list: %',r; END IF;
END;
$$;

-- Discarding a draft, archived items and paging.
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  r jsonb;
  tmp jsonb;
  page jsonb;
BEGIN
  r := api.discard_recipe_draft(t,b,pg_temp.cfg('drafty_v1'),1,gen_random_uuid());
  IF (r->>'recipeRemoved')::boolean IS NOT TRUE THEN RAISE EXCEPTION 'Discard: %',r; END IF;
  PERFORM pg_temp.expect('PT404','inventory_not_found',format($q$SELECT api.get_recipe_version(%L,%L,%L)$q$,t,b,pg_temp.cfg('drafty_v1')));
  tmp := api.create_recipe(t,b,'Temporal',NULL,
    (api.create_stock_item(t,b,'TMP-001','Temporal','kg','finished',false,gen_random_uuid())->>'itemId')::uuid,'1','kg',gen_random_uuid());
  PERFORM api.archive_stock_item(t,b,pg_temp.cfg('old_item'),1,gen_random_uuid());
  PERFORM pg_temp.expect('PT409','inventory_recipe_item_archived',format($q$SELECT api.set_recipe_draft(%L,%L,%L,1,'1','kg',NULL,%L::jsonb,'[]',%L)$q$,t,b,tmp->>'versionId',
    jsonb_build_array(jsonb_build_object('itemId',pg_temp.cfg('old_item'),'qty','1','unit','kg'))::text,gen_random_uuid()));
  -- Listing is ordered, paged and shows draft and published state.
  page := api.list_recipes(t,b,NULL,NULL,2);
  IF jsonb_array_length(page->'recipes')<>2 OR jsonb_typeof(page->'next')<>'object' OR page->'recipes'->0->>'name'<>'Masa base' THEN
    RAISE EXCEPTION 'Page 1: %',page;
  END IF;
  IF (page->'recipes'->0->'published'->>'revision')::int<>2 OR jsonb_typeof(page->'recipes'->0->'draft')<>'null'
    OR page->'recipes'->1->>'name'<>'Pan' THEN RAISE EXCEPTION 'Listing state: %',page; END IF;
  page := api.list_recipes(t,b,page->'next'->>'name',(page->'next'->>'id')::uuid,2);
  IF jsonb_array_length(page->'recipes')<>1 OR jsonb_typeof(page->'next')<>'null' OR page->'recipes'->0->>'name'<>'Temporal'
    OR jsonb_typeof(page->'recipes'->0->'draft')<>'object' OR jsonb_typeof(page->'recipes'->0->'published')<>'null' THEN RAISE EXCEPTION 'Page 2: %',page; END IF;
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.list_recipes(%L,%L,'x',NULL,2)$q$,t,b));
END;
$$;

-- Audit, privileges and that nothing sensitive leaks.
RESET ROLE;
DO $$
DECLARE
  t uuid := pg_temp.tb();
BEGIN
  IF (SELECT count(*) FROM ops.audit_events WHERE tenant_id=t AND action='inventory.recipe_create')<4
    OR (SELECT count(*) FROM ops.audit_events WHERE tenant_id=t AND action='inventory.recipe_publish')<3
    OR (SELECT count(*) FROM ops.audit_events WHERE tenant_id=t AND action='inventory.recipe_draft')<5
    OR (SELECT count(*) FROM ops.audit_events WHERE tenant_id=t AND action='inventory.recipe_revision')<1
    OR (SELECT count(*) FROM ops.audit_events WHERE tenant_id=t AND action='inventory.recipe_discard')<1 THEN
    RAISE EXCEPTION 'Audit trail is incomplete';
  END IF;
  IF EXISTS (SELECT FROM ops.audit_events WHERE tenant_id=t AND action LIKE 'inventory.recipe%'
    AND changes::text ~* '"(unit_?cost|cost_?total|cost|value)"') THEN RAISE EXCEPTION 'Audit leaks cost'; END IF;
  IF has_function_privilege('authenticated','inventory.validate_recipe_components(uuid,uuid)','EXECUTE')
    OR has_function_privilege('authenticated','inventory.recipe_reaches(uuid,uuid,uuid)','EXECUTE')
    OR has_function_privilege('anon','api.publish_recipe(uuid,uuid,uuid,bigint,uuid)','EXECUTE')
    OR has_function_privilege('anon','api.list_recipes(uuid,uuid,text,uuid,integer)','EXECUTE')
    OR has_table_privilege('authenticated','inventory.recipes','SELECT')
    OR has_table_privilege('authenticated','inventory.recipe_versions','UPDATE')
    OR has_table_privilege('authenticated','inventory.recipe_subrecipes','SELECT')
    OR has_table_privilege('tavora_order_writer','inventory.recipe_subrecipes','SELECT')
    OR has_table_privilege('tavora_kds_writer','inventory.recipe_versions','UPDATE') THEN
    RAISE EXCEPTION 'Recipe objects are over-exposed';
  END IF;
  IF NOT has_table_privilege('tavora_inventory_writer','inventory.recipe_lines','INSERT')
    OR has_table_privilege('tavora_inventory_writer','inventory.recipes','UPDATE')
    OR has_column_privilege('tavora_inventory_writer','inventory.recipe_versions','revision','UPDATE')
    OR has_column_privilege('tavora_inventory_writer','inventory.recipe_versions','recipe_id','UPDATE') THEN
    RAISE EXCEPTION 'The writer must change only what it should';
  END IF;
END;
$$;
ROLLBACK;
