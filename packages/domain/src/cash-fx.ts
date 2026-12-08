import { formatMoney, parseMoney, type Currency } from './money';

export type CashFxQuoteInput = Readonly<{
  baseCurrency: Currency;
  tenderCurrency: Currency;
  outstanding: string;
  tendered: string;
  change: string;
  rate: string;
}>;

// Pure quote only. The caller must supply an authorized, valid rate snapshot.
// Rate direction: base units per one unit of tender currency.
export function quoteForeignCash(input: CashFxQuoteInput) {
  const { baseCurrency, tenderCurrency, rate } = input;
  const debt = parseMoney(baseCurrency, input.outstanding).minor;
  const tendered = parseMoney(tenderCurrency, input.tendered).minor;
  const change = parseMoney(tenderCurrency, input.change).minor;
  if (baseCurrency === tenderCurrency) {
    throw new RangeError('Foreign currency required');
  }
  if (!/^(?:0|[1-9][0-9]{0,13})(?:\.[0-9]{1,10})?$/.test(rate)) {
    throw new RangeError('Invalid FX rate');
  }
  const [whole, fraction = ''] = rate.split('.');
  const scale = 10n ** BigInt(fraction.length);
  const numerator = BigInt(whole + fraction);
  if (numerator <= 0n || debt <= 0n || tendered <= 0n) {
    throw new RangeError('Invalid FX payment');
  }
  if (change < 0n || change >= tendered) {
    throw new RangeError('Invalid cash change');
  }
  const net = tendered - change;
  const raw = net * numerator;
  // FE-003: round once, half-up, in the order currency's minor units.
  const applied = (2n * raw + scale) / (2n * scale);
  if (applied <= 0n || applied > debt) {
    throw new RangeError('Invalid FX application');
  }
  return {
    baseCurrency,
    tenderCurrency,
    rate,
    tendered: formatMoney({ currency: tenderCurrency, minor: tendered }),
    change: formatMoney({ currency: tenderCurrency, minor: change }),
    net: formatMoney({ currency: tenderCurrency, minor: net }),
    applied: formatMoney({ currency: baseCurrency, minor: applied }),
    remaining: formatMoney({ currency: baseCurrency, minor: debt - applied }),
  };
}
