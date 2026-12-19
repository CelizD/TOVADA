'use client';

import { useEffect, useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { Moon, Sun, RefreshCw } from 'lucide-react';
import { useTheme } from 'next-themes';
import { z } from 'zod';

import { Button } from '@/components/ui/button';

const healthSchema = z.object({
  status: z.literal('ok'),
  scope: z.literal('process'),
  phase: z.literal('01'),
});

async function health() {
  const response = await fetch('/api/v1/health', {
    cache: 'no-store',
  });

  if (!response.ok) {
    throw new Error('Health unavailable');
  }

  return healthSchema.parse(await response.json());
}

export function EnvironmentPanel() {
  const { resolvedTheme, setTheme } = useTheme();
  const [ready, setReady] = useState(false);

  useEffect(() => {
    setReady(true);
  }, []);

  const dark = ready && resolvedTheme === 'dark';

  const query = useQuery({
    queryKey: ['process-health'],
    queryFn: health,
    enabled: false,
  });

  return (
    <section aria-labelledby="status" className="space-y-4">
      <h2 id="status">Estado del servicio</h2>

      <p className="text-muted-foreground">
        Comprueba que el servicio web responde y cambia el tema de la pantalla.
      </p>

      <div className="flex flex-wrap gap-3">
        <Button
          type="button"
          variant="outline"
          size="lg"
          disabled={!ready}
          aria-pressed={dark}
          onClick={() => setTheme(dark ? 'light' : 'dark')}
          className="min-h-11 max-w-full"
        >
          {dark ? (
            <Sun size={18} aria-hidden="true" />
          ) : (
            <Moon size={18} aria-hidden="true" />
          )}
          Tema oscuro
        </Button>

        <Button
          type="button"
          size="lg"
          disabled={query.isFetching}
          onClick={() => void query.refetch()}
          className="min-h-11 max-w-full"
        >
          <RefreshCw
            size={18}
            aria-hidden="true"
            className={
              query.isFetching
                ? 'animate-spin motion-reduce:animate-none'
                : undefined
            }
          />
          Consultar estado
        </Button>
      </div>

      <p
        role="status"
        aria-live="polite"
        className="text-sm text-muted-foreground"
      >
        {query.isFetching
          ? 'Consultando…'
          : query.isError
            ? 'No se pudo verificar el proceso.'
            : query.data
              ? 'Proceso web disponible. No verifica la base de datos.'
              : 'Sin comprobación todavía.'}
      </p>
    </section>
  );
}
