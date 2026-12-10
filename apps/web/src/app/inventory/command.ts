export const commandMessages: Record<string, string> = {
  FORBIDDEN: 'No tienes permiso para esta acción.',
  NOT_FOUND: 'El registro ya no está disponible. Actualiza la pantalla.',
  VALIDATION_FAILED: 'Revisa los datos: formato, cantidades y longitudes.',
  VERSION_CONFLICT:
    'Otra persona cambió este registro. Actualiza e inténtalo de nuevo.',
  INVALID_STATE:
    'La operación no es válida en el estado actual (por ejemplo, ya existe o el saldo no alcanza).',
  IDEMPOTENCY_CONFLICT:
    'Esta operación ya se envió con otros datos. Inténtalo de nuevo.',
};

export type CommandOutcome<T> =
  | { ok: true; data: T }
  | { ok: false; message: string };

/** One POST with a fresh Idempotency-Key. Never reports success before the server confirms it. */
export async function postCommand<T = Record<string, unknown>>(
  path: string,
  tenant: string,
  branch: string,
  body: unknown,
): Promise<CommandOutcome<T>> {
  try {
    const response = await fetch(path, {
      method: 'POST',
      headers: {
        'X-Tenant-Id': tenant,
        'X-Branch-Id': branch,
        'Content-Type': 'application/json',
        'Idempotency-Key': crypto.randomUUID(),
      },
      body: JSON.stringify(body),
    });
    if (response.ok) {
      return { ok: true, data: ((await response.json()) as { data: T }).data };
    }
    let code: unknown;
    try {
      code = ((await response.json()) as { code?: unknown }).code;
    } catch {
      code = undefined;
    }
    return {
      ok: false,
      message:
        commandMessages[String(code)] ??
        'No se pudo completar la operación. Inténtalo de nuevo.',
    };
  } catch {
    return {
      ok: false,
      message: 'Sin respuesta. Verifica el estado antes de repetir.',
    };
  }
}

export async function getData<T>(
  path: string,
  tenant: string,
  branch: string,
): Promise<T> {
  const response = await fetch(path, {
    headers: { 'X-Tenant-Id': tenant, 'X-Branch-Id': branch },
    cache: 'no-store',
  });
  if (!response.ok) throw new Error('unavailable');
  return ((await response.json()) as { data: T }).data;
}
