export type Currency = 'MXN' | 'USD';
export type Money = Readonly<{ currency: Currency; minor: bigint }>;
const MAX_MINOR = 9999999999999999n;
function assertMoney(value: Money): void {
  if (!value || (value.currency !== 'MXN' && value.currency !== 'USD'))
    throw new RangeError('Unsupported currency');
  if (
    typeof value.minor !== 'bigint' ||
    value.minor > MAX_MINOR ||
    value.minor < -MAX_MINOR
  )
    throw new RangeError('Amount out of range');
}
export function parseMoney(currency: Currency, amount: string): Money {
  if (currency !== 'MXN' && currency !== 'USD')
    throw new RangeError('Unsupported currency');
  if (
    typeof amount !== 'string' ||
    !/^-?(?:0|[1-9][0-9]{0,13})\.[0-9]{2}$/.test(amount)
  )
    throw new RangeError('Invalid decimal amount');
  const minor = BigInt(amount.replace('.', ''));
  return { currency, minor };
}
export function formatMoney(m: Money): string {
  assertMoney(m);
  const abs = (m.minor < 0n ? -m.minor : m.minor).toString().padStart(3, '0');
  return `${m.minor < 0n ? '-' : ''}${abs.slice(0, -2)}.${abs.slice(-2)}`;
}
export function addMoney(a: Money, b: Money): Money {
  assertMoney(a);
  assertMoney(b);
  if (a.currency !== b.currency) throw new RangeError('Currency mismatch');
  const minor = a.minor + b.minor;
  if (minor > MAX_MINOR || minor < -MAX_MINOR)
    throw new RangeError('Amount out of range');
  return { currency: a.currency, minor };
}
