#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
pnpm exec tsc --strict --noUncheckedIndexedAccess --exactOptionalPropertyTypes --target ES2022 --module commonjs --outDir "$work" packages/domain/src/index.ts packages/contracts/src/index.ts packages/ui/src/index.ts
TAVORA_COMPILED="$work" node --test tests/local/*.cjs
