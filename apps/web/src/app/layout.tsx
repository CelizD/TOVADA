import type { Metadata } from 'next';
import type { ReactNode } from 'react';

import '@fontsource-variable/inter';
import './globals.css';

import { Providers } from './providers';

export const metadata: Metadata = {
  title: 'TAVORA',
  description: 'Sistema integral de gestión gastronómica.',
  applicationName: 'TAVORA',
};

export default function Layout({ children }: { children: ReactNode }) {
  return (
    <html lang="es-MX" suppressHydrationWarning>
      <body className="min-h-screen font-sans antialiased">
        <Providers>{children}</Providers>
      </body>
    </html>
  );
}
