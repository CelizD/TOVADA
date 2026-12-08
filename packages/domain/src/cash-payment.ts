import { formatMoney, parseMoney, type Currency } from './money';

export function quoteCashPayment(
  currency: Currency,
  outstanding: string,
  applied: string,
  received: string,
) {
  const debt = parseMoney(currency, outstanding).minor;
  const amount = parseMoney(currency, applied).minor;
  const tender = parseMoney(currency, received).minor;
  if (amount <= 0n || amount > debt || tender < amount) {
    throw new RangeError('Invalid cash payment');
  }
  return {
    currency,
    applied: formatMoney({ currency, minor: amount }),
    received: formatMoney({ currency, minor: tender }),
    change: formatMoney({ currency, minor: tender - amount }),
    remaining: formatMoney({ currency, minor: debt - amount }),
  };
}
