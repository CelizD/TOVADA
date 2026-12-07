import { z } from 'zod';

export const catalogKind = z.enum(['categories', 'products', 'variants']);
export type CatalogKind = z.infer<typeof catalogKind>;

export const catalogSections = {
  categories: {
    title: 'Categorías',
    label: 'Nueva categoría',
    view: 'my_catalog_categories',
    parent: 'categories',
    parentLabel: 'Categoría superior',
  },
  products: {
    title: 'Productos',
    label: 'Nuevo producto',
    view: 'my_catalog_products',
    parent: 'categories',
    parentLabel: 'Categoría',
  },
  variants: {
    title: 'Variantes',
    label: 'Nueva variante',
    view: 'my_catalog_variants',
    parent: 'products',
    parentLabel: 'Producto',
  },
} as const;

export const catalogItem = z.object({
  id: z.uuid(),
  name: z.string(),
  status: z.enum(['draft', 'active', 'archived']),
  sku: z.string().optional(),
});
export type CatalogItem = z.infer<typeof catalogItem>;

export const catalogLabels = {
  draft: 'Borrador',
  active: 'Activo',
  archived: 'Archivado',
};
