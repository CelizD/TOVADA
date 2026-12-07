'use client';

import {
  startTransition,
  useActionState,
  useEffect,
  useState,
  type FormEvent,
} from 'react';
import {
  draftCart,
  draftLine,
  type DraftLine,
  type PosProduct,
} from '../../lib/pos-cart';
import Link from 'next/link';
import { z } from 'zod';
import type { PosDraftEdit } from '../../lib/pos-order';
import { calculatePosQuote, savePosOrderDraft } from './actions';
import { useOnline } from './use-online';

const saveAttempt = z.object({ fingerprint: z.string(), key: z.uuid() });

export function PosCart({
  tenant,
  branch,
  storageKey,
  products,
  edit,
  originalLines,
  query,
  firstHref,
  nextHref,
}: {
  tenant: string;
  branch: string;
  storageKey: string;
  products: PosProduct[];
  edit: PosDraftEdit | null;
  originalLines: DraftLine[];
  query: string;
  firstHref: string | null;
  nextHref: string | null;
}) {
  const [lines, setLines] = useState<DraftLine[]>(originalLines);
  const [ready, setReady] = useState(false);
  const [selectedId, setSelectedId] = useState('');
  const [panel, setPanel] = useState<'catalog' | 'cart'>(
    edit ? 'cart' : 'catalog',
  );
  const online = useOnline();
  const [error, setError] = useState('');
  const [lastQuote, setLastQuote] = useState('');
  const [result, submit, quoting] = useActionState(
    calculatePosQuote.bind(null, tenant, branch),
    null,
  );
  const [saveResult, save, saving] = useActionState(
    savePosOrderDraft.bind(null, tenant, branch, edit),
    null,
  );
  const [lastSave, setLastSave] = useState('');
  const pending = quoting || saving;
  const selected = products.find((product) => product.id === selectedId);
  const fingerprint = JSON.stringify(lines);
  const current = fingerprint === lastQuote ? result : null;
  const saved = fingerprint === lastSave ? saveResult : null;

  useEffect(() => {
    try {
      const stored = sessionStorage.getItem(storageKey);
      if (stored !== null) {
        const state: unknown = JSON.parse(stored);
        const restored = draftCart.safeParse(state);
        if (restored.success) setLines(restored.data);
      }
    } catch {
      setError('No se pudo recuperar el carrito de esta pestaña.');
    }
    setReady(true);
  }, [storageKey]);

  function update(next: DraftLine[]) {
    setLines(next);
    setLastQuote('');
    try {
      sessionStorage.setItem(storageKey, JSON.stringify(next));
    } catch {
      setError('El navegador no pudo conservar el carrito al recargar.');
    }
  }

  function add(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!selected || lines.length >= 200) return;
    const data = new FormData(event.currentTarget);
    const modifiers = selected.groups.flatMap((group) =>
      group.options.flatMap((option) => {
        const value = String(data.get(option.id) ?? '');
        if (!/^(0|[1-9][0-9]?)$|^100$/.test(value)) return [];
        return Array.from({ length: Number(value) }, () => option.id);
      }),
    );
    const line = draftLine.safeParse({
      id: crypto.randomUUID(),
      variantId: selected.id,
      quantity: data.get('quantity'),
      modifierIds: modifiers,
      label: selected.name,
    });
    if (!line.success || !/[1-9]/.test(line.data.quantity)) {
      setError('Indica una cantidad positiva y revisa los modificadores.');
      return;
    }
    setError('');
    update([...lines, line.data]);
  }

  function changeQuantity(event: FormEvent<HTMLFormElement>, line: DraftLine) {
    event.preventDefault();
    const data = new FormData(event.currentTarget);
    const updated = draftLine.safeParse({
      ...line,
      quantity: data.get('quantity'),
    });
    if (!updated.success || !/[1-9]/.test(updated.data.quantity)) {
      setError('Indica una cantidad positiva.');
      return;
    }
    setError('');
    update(
      lines.map((currentLine) =>
        currentLine.id === line.id ? updated.data : currentLine,
      ),
    );
  }

  function quote() {
    if (!navigator.onLine) return;
    const data = new FormData();
    data.set('cart', fingerprint);
    setLastQuote(fingerprint);
    startTransition(() => submit(data));
  }

  function saveDraft() {
    if (!navigator.onLine) return;
    const attemptKey = storageKey + ':save';
    let key = crypto.randomUUID();
    try {
      const attempt = saveAttempt.safeParse(
        JSON.parse(sessionStorage.getItem(attemptKey) ?? 'null'),
      );
      if (attempt.success && attempt.data.fingerprint === fingerprint)
        key = attempt.data.key;
      sessionStorage.setItem(attemptKey, JSON.stringify({ fingerprint, key }));
    } catch {
      setError(
        'Habilita el almacenamiento de sesión para conservar el identificador de reintento.',
      );
      return;
    }
    setError('');
    const data = new FormData();
    data.set('cart', fingerprint);
    data.set('key', key);
    setLastSave(fingerprint);
    startTransition(() => save(data));
  }

  return (
    <div className="grid gap-4 lg:grid-cols-[minmax(0,3fr)_minmax(0,2fr)]">
      <nav
        className="sticky top-0 z-10 flex gap-3 bg-background py-2 lg:hidden"
        aria-label="Vistas del punto de venta"
      >
        <button
          type="button"
          aria-pressed={panel === 'catalog'}
          aria-controls="pos-catalog"
          className="min-h-11 flex-1 rounded border px-3 aria-pressed:bg-primary aria-pressed:text-primary-foreground"
          onClick={() => setPanel('catalog')}
        >
          Catálogo
        </button>
        <button
          type="button"
          aria-pressed={panel === 'cart'}
          aria-controls="pos-current-cart"
          className="min-h-11 flex-1 rounded border px-3 aria-pressed:bg-primary aria-pressed:text-primary-foreground"
          onClick={() => setPanel('cart')}
        >
          Carrito ({lines.length})
        </button>
      </nav>
      {!online && (
        <p role="status" className="rounded border bg-muted p-3 lg:col-span-2">
          Sin conexión. El carrito se conserva en esta pestaña. Podrás cotizar y
          guardar cuando vuelva la conexión.
        </p>
      )}
      <section
        id="pos-catalog"
        className={
          panel === 'catalog'
            ? 'min-w-0 space-y-3'
            : 'hidden min-w-0 space-y-3 lg:block'
        }
      >
        <h2>Catálogo</h2>
        <form action="/pos" className="flex flex-wrap items-end gap-2">
          {edit && (
            <>
              <input type="hidden" name="pedido" value={edit.id} />
              <input type="hidden" name="editar" value="1" />
            </>
          )}
          <label className="grid min-w-0 flex-1 gap-1">
            Buscar por nombre o SKU
            <input
              key={query}
              name="buscar"
              type="search"
              maxLength={100}
              defaultValue={query}
              className="min-h-11 w-full rounded border px-3"
            />
          </label>
          <button
            className="min-h-11 rounded border px-3"
            type="submit"
            disabled={!online}
          >
            Buscar
          </button>
        </form>
        {products.length === 0 ? (
          <p>
            {query
              ? 'No se encontraron variantes con esa búsqueda.'
              : 'No hay variantes disponibles para punto de venta en esta sucursal.'}
          </p>
        ) : (
          <form onSubmit={add} className="grid gap-3">
            <fieldset
              disabled={!ready || pending || lines.length >= 200}
              className="grid gap-3"
            >
              <ul
                className="grid gap-2 min-[440px]:grid-cols-2"
                aria-label="Variantes disponibles"
              >
                {products.map((product) => (
                  <li key={product.id} className="min-w-0">
                    <button
                      type="button"
                      aria-pressed={selectedId === product.id}
                      className="grid min-h-14 w-full gap-1 rounded border p-3 text-left break-words aria-pressed:border-primary aria-pressed:bg-muted"
                      onClick={() => setSelectedId(product.id)}
                    >
                      <span className="font-medium">{product.name}</span>
                      <span className="text-sm text-muted-foreground">
                        {product.sku}
                      </span>
                      <span>
                        {product.amount.replace(/0{4}$/, '')} {product.currency}
                      </span>
                    </button>
                  </li>
                ))}
              </ul>
              {selected && (
                <div className="grid gap-3" key={selected.id}>
                  <p>
                    {selected.amount.replace(/0{4}$/, '')} {selected.currency}{' '}
                    por unidad
                  </p>
                  <label className="grid gap-1">
                    Cantidad
                    <input
                      className="min-h-11 w-full rounded border p-2"
                      name="quantity"
                      inputMode="decimal"
                      defaultValue="1"
                      required
                    />
                  </label>
                  {selected.groups.map((group) => (
                    <fieldset key={group.id} className="grid gap-2">
                      <legend>
                        {group.name} ({group.minimum}–{group.maximum})
                      </legend>
                      {group.options.map((option) => (
                        <label className="grid gap-1" key={option.id}>
                          {option.name} · {option.amount.replace(/0{4}$/, '')}{' '}
                          {selected.currency}
                          <input
                            className="min-h-11 w-full rounded border p-2"
                            name={option.id}
                            type="number"
                            min={0}
                            max={group.maximum}
                            defaultValue={0}
                            required
                          />
                        </label>
                      ))}
                    </fieldset>
                  ))}
                  <button className="min-h-11 justify-self-start rounded bg-primary px-4 text-primary-foreground">
                    Agregar variante
                  </button>
                </div>
              )}
            </fieldset>
          </form>
        )}
        {(firstHref || nextHref) && (
          <nav
            className="flex flex-wrap gap-3"
            aria-label="Páginas de variantes"
          >
            {firstHref && (
              <Link
                className="inline-flex min-h-11 items-center underline"
                href={firstHref}
              >
                Primera página
              </Link>
            )}
            {nextHref && (
              <Link
                className="inline-flex min-h-11 items-center underline"
                href={nextHref}
              >
                Más variantes
              </Link>
            )}
          </nav>
        )}
      </section>
      <section
        id="pos-current-cart"
        className={
          panel === 'cart'
            ? 'min-w-0 space-y-3'
            : 'hidden min-w-0 space-y-3 lg:block'
        }
      >
        <h2>
          {edit
            ? `Editar pedido borrador · versión ${edit.version}`
            : 'Carrito de cotización'}
        </h2>
        {lines.length ? (
          <ul className="grid gap-2">
            {lines.map((line) => (
              <li key={line.id}>
                {line.label} × {line.quantity}{' '}
                <button
                  className="min-h-11 min-w-11 underline"
                  type="button"
                  disabled={pending}
                  aria-label={`Quitar ${line.label}`}
                  onClick={() =>
                    update(lines.filter((item) => item.id !== line.id))
                  }
                >
                  Quitar
                </button>
                {edit && (
                  <form
                    onSubmit={(event) => changeQuantity(event, line)}
                    className="flex flex-wrap items-end gap-2"
                  >
                    <label className="grid gap-1">
                      {'Cantidad para ' + line.label}
                      <input
                        className="min-h-11 w-full rounded border p-2"
                        name="quantity"
                        defaultValue={line.quantity}
                        inputMode="decimal"
                        required
                      />
                    </label>
                    <button
                      type="submit"
                      className="min-h-11 min-w-11 underline"
                      disabled={pending}
                    >
                      Actualizar cantidad
                    </button>
                  </form>
                )}
              </li>
            ))}
          </ul>
        ) : (
          <p>El carrito está vacío.</p>
        )}
        <button
          type="button"
          className="min-h-11 rounded border px-3"
          disabled={!online || pending || !lines.length}
          onClick={quote}
        >
          {quoting ? 'Calculando…' : 'Calcular cotización'}
        </button>
        <button
          type="button"
          className="ml-2 min-h-11 rounded bg-primary px-3 text-primary-foreground disabled:opacity-50"
          disabled={
            !online ||
            pending ||
            !lines.length ||
            Boolean(saved && 'id' in saved)
          }
          onClick={saveDraft}
        >
          {saving
            ? 'Guardando…'
            : edit
              ? 'Guardar cambios al borrador'
              : 'Guardar pedido borrador'}
        </button>
        {saved && 'error' in saved && <p role="alert">{saved.error}</p>}
        {saved && 'id' in saved && (
          <p role="status">
            Pedido borrador guardado.{' '}
            <Link className="underline" href={`/pos?pedido=${saved.id}`}>
              Abrir borrador guardado
            </Link>
          </p>
        )}
        {current && 'error' in current && <p role="alert">{current.error}</p>}
        {current && 'quote' in current && (
          <dl aria-label="Totales de cotización">
            <dt>Subtotal</dt>
            <dd>
              {current.quote.subtotal} {current.quote.currency}
            </dd>
            <dt>Impuestos</dt>
            <dd>
              {current.quote.tax} {current.quote.currency}
            </dd>
            <dt>Total de cotización</dt>
            <dd>
              {current.quote.total} {current.quote.currency}
            </dd>
          </dl>
        )}
      </section>
      {error && (
        <p role="alert" className="lg:col-span-2">
          {error}
        </p>
      )}
    </div>
  );
}
