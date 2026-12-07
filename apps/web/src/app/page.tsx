import Link from 'next/link';
import { EnvironmentPanel } from '../components/environment-panel';

export default function Home() {
  return (
    <main className="foundation-page" id="main-content">
      <header>
        <p className="eyebrow">TAVORA / DESARROLLO</p>

        <h1>Gestión gastronómica integral</h1>

        <p>Repositorio y arquitectura base · Fase 01</p>
      </header>

      <EnvironmentPanel />
      <Link href="/auth">Iniciar sesión</Link>
    </main>
  );
}
