export const recipeUnits = ['g', 'kg', 'ml', 'l', 'EA'] as const;
export type RecipeUnit = (typeof recipeUnits)[number];

export type DraftLine = {
  itemId: string;
  qty: string;
  unit: RecipeUnit;
  yield: string;
};
export type DraftSubrecipe = {
  versionId: string;
  qty: string;
  unit: RecipeUnit;
  mode: 'stored' | 'virtual';
};
export type DraftForm = {
  yieldQty: string;
  yieldUnit: RecipeUnit;
  instructions: string;
  lines: DraftLine[];
  subrecipes: DraftSubrecipe[];
};

const decimalPattern = /^(0|[1-9][0-9]{0,13})(\.[0-9]{1,6})?$/;
export const isPositiveDecimal = (value: string) =>
  decimalPattern.test(value.trim()) && Number(value) > 0;
const isYield = (value: string) =>
  isPositiveDecimal(value) && Number(value) <= 1;

export const isRecipeUnit = (value: string | null): value is RecipeUnit =>
  value !== null && (recipeUnits as readonly string[]).includes(value);

/** Everything the person must fix before saving; empty means the draft can be sent. */
export function draftErrors(form: DraftForm): string[] {
  const errors: string[] = [];
  if (!isPositiveDecimal(form.yieldQty))
    errors.push('El rendimiento debe ser un número mayor que cero.');
  if (form.instructions.length > 2000)
    errors.push('Las instrucciones admiten hasta 2000 caracteres.');
  if (form.lines.length > 60) errors.push('Máximo 60 ingredientes.');
  if (form.subrecipes.length > 30) errors.push('Máximo 30 subrecetas.');
  form.lines.forEach((line, index) => {
    const n = index + 1;
    if (!line.itemId) errors.push(`Ingrediente ${n}: elige un artículo.`);
    if (!isPositiveDecimal(line.qty))
      errors.push(`Ingrediente ${n}: la cantidad debe ser mayor que cero.`);
    if (!isYield(line.yield))
      errors.push(
        `Ingrediente ${n}: el rendimiento debe estar entre 0 (sin incluir) y 1.`,
      );
  });
  const items = form.lines.map((l) => l.itemId).filter((v) => v !== '');
  if (new Set(items).size !== items.length)
    errors.push('Un artículo solo puede aparecer una vez como ingrediente.');
  form.subrecipes.forEach((sub, index) => {
    const n = index + 1;
    if (!sub.versionId) errors.push(`Subreceta ${n}: elige una receta.`);
    if (!isPositiveDecimal(sub.qty))
      errors.push(`Subreceta ${n}: la cantidad debe ser mayor que cero.`);
  });
  const subs = form.subrecipes.map((s) => s.versionId).filter((v) => v !== '');
  if (new Set(subs).size !== subs.length)
    errors.push('Una subreceta solo puede aparecer una vez.');
  return errors;
}

/** Body of the set-draft command. Throws if the draft is not valid, so an invalid body is never sent. */
export function draftBody(form: DraftForm, expectedVersion: number) {
  if (draftErrors(form).length > 0) throw new Error('invalid_draft');
  const instructions = form.instructions.trim();
  return {
    expectedVersion,
    yieldQty: form.yieldQty.trim(),
    yieldUnit: form.yieldUnit,
    instructions: instructions === '' ? null : instructions,
    lines: form.lines.map((l) => ({
      itemId: l.itemId,
      qty: l.qty.trim(),
      unit: l.unit,
      yield: l.yield.trim(),
    })),
    subrecipes: form.subrecipes.map((s) => ({
      versionId: s.versionId,
      qty: s.qty.trim(),
      unit: s.unit,
      mode: s.mode,
    })),
  };
}

export function formFromVersion(version: {
  yieldQty: string;
  yieldUnit: string | null;
  instructions: string | null;
  lines: { itemId: string; qty: string; unit: string; yield: string }[];
  subrecipes: {
    versionId: string;
    qty: string;
    unit: string;
    mode: 'stored' | 'virtual';
  }[];
}): DraftForm {
  const unit = (value: string | null): RecipeUnit =>
    isRecipeUnit(value) ? value : 'EA';
  return {
    yieldQty: version.yieldQty,
    yieldUnit: unit(version.yieldUnit),
    instructions: version.instructions ?? '',
    lines: version.lines.map((l) => ({
      itemId: l.itemId,
      qty: l.qty,
      unit: unit(l.unit),
      yield: l.yield,
    })),
    subrecipes: version.subrecipes.map((s) => ({
      versionId: s.versionId,
      qty: s.qty,
      unit: unit(s.unit),
      mode: s.mode,
    })),
  };
}
