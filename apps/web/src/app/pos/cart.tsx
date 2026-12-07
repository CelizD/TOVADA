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
import { calculatePosQuote } from './actions';

export function PosCart({
  tenant,
  branch,
  storageKey,
  products,
}: {
  tenant: string;
  branch: string;
  storageKey: string;
  products: PosProduct[];
}) {
  const [lines, setLines] = useState<DraftLine[]>([]);
  const [ready, setReady] = useState(false);
  const [selectedId, setSelectedId] = useState('');
  const [error, setError] = useState('');
  const [lastQuote, setLastQuote] = useState('');
  const [result, submit, pending] = useActionState(
    calculatePosQuote.bind(null, tenant, branch),
    null,
  );
  const selected = products.find((product) => product.id === selectedId);
  const fingerprint = JSON.stringify(lines);
  const current = fingerprint === lastQuote ? result : null;

  useEffect(() => {
    try {
      const state: unknown = JSON.parse(
        sessionStorage.getItem(storageKey) ?? '[]',
      );
      const restored = draftCart.safeParse(state);
      setLines(restored.success ? restored.data : []);
    } catch {
      setLines([]);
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

  function quote() {
    const data = new FormData();
    data.set('cart', fingerprint);
    setLastQuote(fingerprint);
    startTransition(() => submit(data));
  }

  return (
    <div className="grid gap-8 lg:grid-cols-2">
      <section className="space-y-3">
        <h2>Agregar al carrito</h2>
        {products.length === 0 ? (
          <p>
            No hay variantes disponibles para punto de venta en esta sucursal.
          </p>
        ) : (
          <form onSubmit={add} className="grid gap-3">
            <fieldset
              disabled={!ready || pending || lines.length >= 200}
              className="grid gap-3"
            >
              <label className="grid gap-1">
                Variante
                <select
                  className="rounded border p-2"
                  value={selectedId}
                  onChange={(event) => setSelectedId(event.currentTarget.value)}
                  required
                >
                  <option value="">Selecciona una variante</option>
                  {products.map((product) => (
                    <option key={product.id} value={product.id}>
                      {product.name} · {product.sku}
                    </option>
                  ))}
                </select>
              </label>
              {selected && (
                <div className="grid gap-3" key={selected.id}>
                  <p>
                    {selected.amount.replace(/0{4}$/, '')} {selected.currency}{' '}
                    por unidad
                  </p>
                  <label className="grid gap-1">
                    Cantidad
                    <input
                      className="rounded border p-2"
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
                            className="rounded border p-2"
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
                  <button className="justify-self-start underline">
                    Agregar variante
                  </button>
                </div>
              )}
            </fieldset>
          </form>
        )}
        {error && <p role="alert">{error}</p>}
      </section>
      <section className="space-y-3">
        <h2>Carrito de cotización</h2>
        {lines.length ? (
          <ul className="grid gap-2">
            {lines.map((line) => (
              <li key={line.id}>
                {line.label} × {line.quantity}{' '}
                <button
                  className="underline"
                  type="button"
                  disabled={pending}
                  aria-label={`Quitar ${line.label}`}
                  onClick={() =>
                    update(lines.filter((item) => item.id !== line.id))
                  }
                >
                  Quitar
                </button>
              </li>
            ))}
          </ul>
        ) : (
          <p>El carrito está vacío.</p>
        )}
        <button
          type="button"
          className="underline"
          disabled={pending || !lines.length}
          onClick={quote}
        >
          {pending ? 'Calculando…' : 'Calcular cotización'}
        </button>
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
    </div>
  );
}
