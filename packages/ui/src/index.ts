export const tokens = {
  primary: 'var(--primary)',
  background: 'var(--background)',
  foreground: 'var(--foreground)',
  accent: 'var(--accent)',
  brandAccent: 'var(--brand-accent)',
  surface: 'var(--surface)',
  border: 'var(--border)',
  destructive: 'var(--destructive)',
  muted: 'var(--muted)',
  mutedForeground: 'var(--muted-foreground)',
  ring: 'var(--ring)',
  radius: 'var(--radius)',
  charts: [
    'var(--chart-1)',
    'var(--chart-2)',
    'var(--chart-3)',
    'var(--chart-4)',
    'var(--chart-5)',
  ],
} as const;

export type DesignTokens = typeof tokens;

export type Theme = 'light' | 'dark';
