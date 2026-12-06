
import tseslint from "typescript-eslint";
import nextPlugin from "@next/eslint-plugin-next";
import { fileURLToPath } from "node:url";

const webRoot = fileURLToPath(
  new URL("./apps/web/", import.meta.url)
);

export default tseslint.config(
  {
    ignores: [
      "**/node_modules/**",
      "**/.next/**",
      "**/dist/**",
      "**/coverage/**",
      "**/playwright-report/**",
      "**/test-results/**",
      "**/next-env.d.ts",
      "**/*.tsbuildinfo",
    ],
  },

  ...tseslint.configs.recommended,

  {
    plugins: {
      "@next/next": nextPlugin,
    },

    settings: {
      next: {
        rootDir: webRoot,
      },
    },
  },

  {
    files: ["apps/web/**/*.{js,jsx,ts,tsx}"],

    rules: {
      ...nextPlugin.configs.recommended.rules,
      ...nextPlugin.configs["core-web-vitals"].rules,

      "@next/next/no-html-link-for-pages": [
        "error",
        `${webRoot}src/app`,
      ],
    },
  },

  {
    files: ["tests/local/foundation.cjs"],

    rules: {
      "@typescript-eslint/no-require-imports": "off",
    },
  }
);
