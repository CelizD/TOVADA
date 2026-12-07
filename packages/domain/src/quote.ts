import { formatMoney, parseMoney, type Currency } from './money';

export type QuoteLineInput = Readonly<{
  id: string;
  currency: Currency;
  quantity: string;
  unitPrice: string;
  unitModifierAmounts: readonly string[];
  lineDiscount: string;
  tax: Readonly<{ rate: string; inclusive: boolean }>;
}>;

export type QuoteResult = Readonly<{
  currency: Currency;
  subtotal: string;
  tax: string;
  total: string;
  lines: readonly Readonly<{
    id: string;
    orderDiscount: string;
    subtotal: string;
    tax: string;
    total: string;
  }>[];
}>;

type Decimal = { numerator: bigint; denominator: bigint };
const zero: Decimal = { numerator: 0n, denominator: 1n };
const cent: Decimal = { numerator: 1n, denominator: 100n };
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

function fraction(numerator: bigint, denominator: bigint): Decimal {
  let a = numerator < 0n ? -numerator : numerator;
  let b = denominator;
  while (b !== 0n) {
    [a, b] = [b, a % b];
  }
  return { numerator: numerator / a, denominator: denominator / a };
}

function decimal(input: string, scale: number): Decimal {
  if (
    typeof input !== 'string' ||
    !/^(0|[1-9][0-9]{0,13})(?:\.[0-9]+)?$/.test(input)
  )
    throw new RangeError('Invalid quote decimal');
  const [whole, digits = ''] = input.split('.');
  if (digits.length > scale) throw new RangeError('Invalid quote precision');
  const denominator = 10n ** BigInt(digits.length);
  return fraction(BigInt(whole + digits), denominator);
}

function add(left: Decimal, right: Decimal): Decimal {
  return fraction(
    left.numerator * right.denominator + right.numerator * left.denominator,
    left.denominator * right.denominator,
  );
}

function subtract(left: Decimal, right: Decimal): Decimal {
  return add(left, { ...right, numerator: -right.numerator });
}

function multiply(left: Decimal, right: Decimal): Decimal {
  return fraction(
    left.numerator * right.numerator,
    left.denominator * right.denominator,
  );
}

function divide(left: Decimal, right: Decimal): Decimal {
  return fraction(
    left.numerator * right.denominator,
    left.denominator * right.numerator,
  );
}

function compare(left: Decimal, right: Decimal): bigint {
  return (
    left.numerator * right.denominator - right.numerator * left.denominator
  );
}

function roundMinor(value: Decimal): bigint {
  return (
    (value.numerator * 200n + value.denominator) / (2n * value.denominator)
  );
}

function apportion(
  shares: { id: string; amount: Decimal; maximum?: bigint }[],
  target: bigint,
): Map<string, bigint> {
  const sorted = shares
    .map(({ id, amount, maximum }) => {
      const whole = amount.numerator / amount.denominator;
      return {
        id,
        whole,
        remainder: subtract(amount, fraction(whole, 1n)),
        maximum,
      };
    })
    .sort((left, right) => {
      const remainder = compare(right.remainder, left.remainder);
      if (remainder !== 0n) return remainder > 0n ? 1 : -1;
      return left.id < right.id ? -1 : left.id === right.id ? 0 : 1;
    });
  let missing = target - sorted.reduce((total, item) => total + item.whole, 0n);
  for (const item of sorted) {
    if (missing <= 0n) break;
    if (item.maximum === undefined || item.whole < item.maximum) {
      item.whole += 1n;
      missing -= 1n;
    }
  }
  if (missing !== 0n)
    throw new RangeError('Quote allocation exceeds eligible amount');
  return new Map(sorted.map(({ id, whole }) => [id, whole]));
}

export function quoteCart(
  currency: Currency,
  lines: readonly QuoteLineInput[],
  orderDiscount = '0.00',
): QuoteResult {
  const discountMinor = parseMoney(currency, orderDiscount).minor;
  if (lines.length > 200 || discountMinor < 0n)
    throw new RangeError('Invalid quote limits');

  const ids = new Set<string>();
  const priced = lines.map((line) => {
    if (!uuid.test(line.id) || ids.has(line.id))
      throw new RangeError('Invalid or duplicate quote line');
    ids.add(line.id);
    if (line.currency !== currency) throw new RangeError('Currency mismatch');
    const quantity = decimal(line.quantity, 6);
    if (quantity.numerator <= 0n)
      throw new RangeError('Quantity must be positive');
    if (line.unitModifierAmounts.length > 100)
      throw new RangeError('Too many modifier amounts');
    const unit = line.unitModifierAmounts.reduce(
      (sum, value) => add(sum, decimal(value, 6)),
      decimal(line.unitPrice, 6),
    );
    const gross = multiply(quantity, unit);
    const eligible = subtract(gross, decimal(line.lineDiscount, 6));
    const rate = decimal(line.tax.rate, 8);
    if (eligible.numerator < 0n || rate.numerator > rate.denominator)
      throw new RangeError('Invalid discount or rate');
    return { id: line.id, eligible, rate, inclusive: line.tax.inclusive };
  });
  const eligible = priced.reduce((sum, line) => add(sum, line.eligible), zero);
  const discount = multiply(fraction(discountMinor, 1n), cent);
  if (compare(discount, eligible) > 0n)
    throw new RangeError('Discount exceeds eligible amount');

  const assigned = apportion(
    priced.map((line) => ({
      id: line.id,
      amount:
        discountMinor === 0n
          ? zero
          : multiply(
              divide(line.eligible, eligible),
              fraction(discountMinor, 1n),
            ),
      maximum: (line.eligible.numerator * 100n) / line.eligible.denominator,
    })),
    discountMinor,
  );

  const calculated = priced.map((line) => {
    const net = subtract(
      line.eligible,
      multiply(fraction(assigned.get(line.id) ?? 0n, 1n), cent),
    );
    const base = line.inclusive
      ? divide(net, add(fraction(1n, 1n), line.rate))
      : net;
    const tax = line.inclusive
      ? subtract(net, base)
      : multiply(base, line.rate);
    return { id: line.id, base, tax };
  });
  const subtotal = calculated.reduce((sum, line) => add(sum, line.base), zero);
  const tax = calculated.reduce((sum, line) => add(sum, line.tax), zero);
  const subtotalMinor = roundMinor(subtotal);
  const totalMinor = roundMinor(add(subtotal, tax));
  const taxMinor = totalMinor - subtotalMinor;

  const bases = apportion(
    calculated.map((line) => ({
      id: line.id,
      amount: divide(line.base, cent),
    })),
    subtotalMinor,
  );
  const taxes = apportion(
    calculated.map((line) => ({ id: line.id, amount: divide(line.tax, cent) })),
    taxMinor,
  );
  const display = (minor: bigint) => formatMoney({ currency, minor });
  return {
    currency,
    subtotal: display(subtotalMinor),
    tax: display(taxMinor),
    total: display(totalMinor),
    lines: calculated.map(({ id }) => {
      const base = bases.get(id) ?? 0n;
      const tax = taxes.get(id) ?? 0n;
      return {
        id,
        orderDiscount: display(assigned.get(id) ?? 0n),
        subtotal: display(base),
        tax: display(tax),
        total: display(base + tax),
      };
    }),
  };
}
