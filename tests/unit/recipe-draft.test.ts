import { expect, test } from 'vitest';
import { inventoryCommands } from '../../apps/web/src/lib/inventory-api';
import {
  draftBody,
  draftErrors,
  formFromVersion,
  type DraftForm,
} from '../../apps/web/src/lib/recipe-draft';

const a = '11111111-1111-4111-8111-111111111111';
const b = '22222222-2222-4222-8222-222222222222';
const v = '33333333-3333-4333-8333-333333333333';

const valid: DraftForm = {
  yieldQty: '2',
  yieldUnit: 'kg',
  instructions: ' Amasar ',
  lines: [{ itemId: a, qty: '1.5', unit: 'kg', yield: '0.9' }],
  subrecipes: [{ versionId: v, qty: '0.5', unit: 'kg', mode: 'stored' }],
};

test('a valid draft has no errors and builds a body the command accepts', () => {
  expect(draftErrors(valid)).toEqual([]);
  const body = draftBody(valid, 3);
  expect(body.instructions).toBe('Amasar');
  expect(inventoryCommands.setRecipeDraft.body.safeParse(body).success).toBe(
    true,
  );
});

test('empty instructions are sent as null', () => {
  expect(
    draftBody({ ...valid, instructions: '  ' }, 1).instructions,
  ).toBeNull();
});

test('invalid drafts are reported and never turned into a body', () => {
  const bad: DraftForm = {
    ...valid,
    yieldQty: '0',
    lines: [
      { itemId: '', qty: '-1', unit: 'g', yield: '1.5' },
      { itemId: a, qty: '1', unit: 'g', yield: '1' },
      { itemId: a, qty: '1', unit: 'g', yield: '1' },
    ],
    subrecipes: [{ versionId: '', qty: 'x', unit: 'g', mode: 'virtual' }],
  };
  const errors = draftErrors(bad);
  expect(errors).toEqual(
    expect.arrayContaining([
      'El rendimiento debe ser un número mayor que cero.',
      'Ingrediente 1: elige un artículo.',
      'Ingrediente 1: la cantidad debe ser mayor que cero.',
      'Ingrediente 1: el rendimiento debe estar entre 0 (sin incluir) y 1.',
      'Un artículo solo puede aparecer una vez como ingrediente.',
      'Subreceta 1: elige una receta.',
      'Subreceta 1: la cantidad debe ser mayor que cero.',
    ]),
  );
  expect(() => draftBody(bad, 1)).toThrow('invalid_draft');
});

test('decimals beyond six places, repeated subrecipes and long text are rejected', () => {
  expect(
    draftErrors({
      ...valid,
      lines: [{ itemId: a, qty: '0.1234567', unit: 'kg', yield: '1' }],
    }),
  ).toContain('Ingrediente 1: la cantidad debe ser mayor que cero.');
  expect(
    draftErrors({
      ...valid,
      subrecipes: [valid.subrecipes[0]!, valid.subrecipes[0]!],
    }),
  ).toContain('Una subreceta solo puede aparecer una vez.');
  expect(draftErrors({ ...valid, instructions: 'x'.repeat(2001) })).toContain(
    'Las instrucciones admiten hasta 2000 caracteres.',
  );
});

test('a stored version loads into the form and survives a round trip', () => {
  const form = formFromVersion({
    yieldQty: '2.000000',
    yieldUnit: 'kg',
    instructions: null,
    lines: [{ itemId: b, qty: '1.000000', unit: 'kg', yield: '1.000000' }],
    subrecipes: [],
  });
  expect(form.instructions).toBe('');
  expect(draftErrors(form)).toEqual([]);
  expect(draftBody(form, 1).lines[0]?.itemId).toBe(b);
});
