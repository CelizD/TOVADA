import { formatMoney, parseMoney } from '@tavora/domain';

type Currency = 'MXN' | 'USD';

/** Turns what a person typed ("1240", "1240.5") into the exact two-decimal form, or null. */
export function normalizeAmount(text: string): string | null {
  const match = /^([0-9]{1,14})(?:\.([0-9]{1,2}))?$/.exec(text.trim());
  if (!match) return null;
  return `${match[1]}.${(match[2] ?? '').padEnd(2, '0')}`;
}

/**
 * Difference the person will see before confirming: counted minus the server-reported available cash.
 * Only a preview; the server recomputes the expected amount and the difference at close.
 */
export function previewDifference(
  currency: Currency,
  counted: string,
  available: string,
): { minor: bigint; text: string } | null {
  const normalized = normalizeAmount(counted);
  if (normalized === null) return null;
  try {
    const minor =
      parseMoney(currency, normalized).minor -
      parseMoney(currency, available).minor;
    return { minor, text: formatMoney({ currency, minor }) };
  } catch {
    return null;
  }
}

export function shiftMessage(code: unknown): string {
  switch (code) {
    case 'VERSION_CONFLICT':
      return 'El turno cambió mientras contabas (hubo un cobro o movimiento). Revisa el efectivo disponible y cuenta de nuevo.';
    case 'IDEMPOTENCY_CONFLICT':
      return 'Esta operación ya se registró con datos distintos. Actualiza el estado.';
    case 'INVALID_STATE':
      return 'El turno ya no está abierto, la caja ya tiene un turno abierto, falta una tasa de cambio vigente para la moneda o el periodo contable está cerrado.';
    case 'FORBIDDEN':
      return 'No tienes permiso para abrir o cerrar turnos en esta sucursal.';
    case 'NOT_FOUND':
      return 'La caja o el turno ya no están disponibles en esta sucursal.';
    case 'VALIDATION_FAILED':
      return 'Revisa los importes, que cada moneda del turno tenga conteo y el motivo de la diferencia.';
    default:
      return 'No se pudo completar la operación. Inténtalo de nuevo.';
  }
}
