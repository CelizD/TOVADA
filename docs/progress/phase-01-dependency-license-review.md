# Phase 01 — dependency and license review

Evidence: CI #31, commit c8f55c0726219d35ff4f0bd7d9bfa9e489367497.
https://github.com/CelizD/TOVADA/actions/runs/47708029352/artifacts/16011534468

The downloaded archive SHA256 was independently checked against GitHub:
805d2511b8d9a61dbcdf89a662b5847fca5445de35ddcc12a442207d59ac36c9.
All entries in its SHA256SUMS.txt matched.

## Dependency decisions

- shadcn 4.24.1: build-time dependency, retained for CSS and tooling.
- cn: direct dependency removed; application uses clsx and tailwind-merge. cn 0.2.6 remains a transitive development dependency of shadcn and its registry.
- sharp 0.35.6: optional production dependency of Next 15.5.29. Retain; do not remove native variants by hand without validating Next image processing and tracing.
- TypeScript 5.8.3: development dependency and tooling peer. Retain for type validation. Its runtime SBOM presence requires inspection of actual traced files before any pruning.

## License review

The SPDX report contains 149 records, 8 with NOASSERTION: tavora-web, @tavora/web, tavora, babel-packages, busboy, constants-browserify, ignore-loader and querystring-es3. The first three are first-party/image identifiers; the other five require upstream version and license mapping. NOASSERTION is not a license grant.

MIT: 103; ISC: 10; Apache-2.0: 9; BSD-3-Clause: 4; GPL-2.0-or-later OR LGPL-2.1-or-later: 4; GPL-2.0-only: 2; MIT OR MPL-2.0: 2; GPL-3.0-or-later: 2; LGPL-3.0-or-later: 2; CC0-1.0: 2; CC-BY-4.0: 1.

Inter OFL text is copied from the installed upstream package and its HTTP response is compared byte-for-byte in CI. Preserve upstream notices; determine obligations for redistribution of DHI base and native libraries before distributing images to customers. No legal clearance or residual-risk acceptance is implied.

## Validation

Docker E2E report: 17 expected passes, zero unexpected, flaky or skipped. Both scanner steps and explicit zero-result gates passed. Image ID: sha256:daad5d0d86dd889b5ee97f5cbeea586df096071caf6ce8ee71c14cb254bc5258.

Remaining: resolve unknown third-party license records, document distribution obligations, inspect runtime tracing, signed provenance, final source manifest and owner approval. Phase 02 remains unauthorized.
