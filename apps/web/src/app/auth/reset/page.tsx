import { resetPassword } from '../actions';

export default async function ResetPage({
  searchParams,
}: {
  searchParams: Promise<{ status?: string }>;
}) {
  const { status } = await searchParams;
  return (
    <main className="foundation-page space-y-6" id="main-content">
      <h1>Restablecer contraseña</h1>
      {status && (
        <p role="status">Usa una contraseña válida y verifica que coincidan.</p>
      )}
      <form action={resetPassword} className="grid max-w-sm gap-3">
        <label htmlFor="new-password">
          Nueva contraseña (mínimo 12 caracteres)
        </label>
        <input
          className="rounded border p-2"
          id="new-password"
          name="password"
          type="password"
          autoComplete="new-password"
          minLength={12}
          required
        />
        <label htmlFor="confirmation">Confirmar contraseña</label>
        <input
          className="rounded border p-2"
          id="confirmation"
          name="confirmation"
          type="password"
          autoComplete="new-password"
          minLength={12}
          required
        />
        <button className="justify-self-start underline">
          Actualizar contraseña
        </button>
      </form>
    </main>
  );
}
