# syntax=docker/dockerfile:1
FROM dhi.io/node:22-alpine3.23-dev@sha256:eb976f20c3fa32d780d359657bc0ec6a158d19771579ca5488b8af1fc9cb0391 AS build
USER root
WORKDIR /app
ENV NEXT_TELEMETRY_DISABLED=1
RUN corepack enable \
    && corepack prepare pnpm@10.11.0 --activate
COPY . .
RUN pnpm install --frozen-lockfile
RUN --network=none pnpm --filter @tavora/web build
RUN mkdir -p /app/apps/web/public \
    && mkdir -p /app/apps/web/public/licenses \
    && cp /app/apps/web/node_modules/@fontsource-variable/inter/LICENSE /app/apps/web/public/licenses/inter-OFL-1.1.txt \
    && test -s /app/apps/web/public/licenses/inter-OFL-1.1.txt \
    && mkdir -p /tmp/tavora-runtime-cache

FROM dhi.io/node:22-alpine3.23@sha256:10b13d7c4def4b1e1df849a6a53e5b58d0ce7d20911785ab26272648d1ac86a2 AS runtime
WORKDIR /app
ENV NODE_ENV=production \
    NEXT_TELEMETRY_DISABLED=1 \
    HOSTNAME=0.0.0.0 \
    PORT=3000 \
    HOME=/tmp
COPY --from=build --chown=0:0 /app/apps/web/.next/standalone ./
COPY --from=build --chown=0:0 /app/apps/web/.next/static ./apps/web/.next/static
COPY --from=build --chown=0:0 /app/apps/web/public ./apps/web/public
COPY --from=build --chown=1000:1000 /tmp/tavora-runtime-cache ./apps/web/.next/cache
USER 1000:1000
EXPOSE 3000
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
    CMD ["node", "-e", "fetch('http://127.0.0.1:3000/api/v1/health').then(r=>{if(!r.ok)process.exit(1)}).catch(()=>process.exit(1))"]
ENTRYPOINT ["node"]
CMD ["apps/web/server.js"]
