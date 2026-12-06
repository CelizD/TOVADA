
import type { Metadata } from "next";
import type { ReactNode } from "react";
import { Inter } from "next/font/google";

import "./globals.css";
import { Providers } from "./providers";

const inter = Inter({
  subsets: ["latin"],
  variable: "--font-inter",
  display: "swap",
});

export const metadata: Metadata = {
  title: "TAVORA",
  description: "Sistema integral de gestión gastronómica.",
  applicationName: "TAVORA",
};

export default function Layout({
  children,
}: {
  children: ReactNode;
}) {
  return (
    <html
      lang="es-MX"
      className={inter.variable}
      suppressHydrationWarning
    >
      <body className="min-h-screen font-sans antialiased">
        <Providers>{children}</Providers>
      </body>
    </html>
  );
}
