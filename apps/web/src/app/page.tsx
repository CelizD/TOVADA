import Link from 'next/link';
import { EnvironmentPanel } from '../components/environment-panel';

export default function Home() {
  return (
    <main className="foundation-page" id="main-content">
      <header>
        <p className="eyebrow">TAVORA</p>

        <h1>Gestión gastronómica integral</h1>

        <p>
          Punto de venta, cocina, inventario y catálogo para tu restaurante.
        </p>
      </header>

      <nav aria-label="Acceso">
        <Link className="underline" href="/auth">
          Iniciar sesión
        </Link>
      </nav>

      <EnvironmentPanel />
    </main>
  );
}
