
# syntax=docker/dockerfile:1

# ==================================================
# TAVORA - Build stage
# ==================================================

FROM node:22-trixie-slim@sha256:f0960f8dc047f358e3fb428f36ccba21732194fa5f0cac849f401e63e62fb9e6 AS build

WORKDIR /app

ENV NEXT_TELEMETRY_DISABLED=1

RUN apt-get update \
    && apt-get upgrade -y \
    && rm -rf /var/lib/apt/lists/*

RUN corepack enable

COPY . .

RUN pnpm install --frozen-lockfile

RUN pnpm --filter @tavora/web build

RUN mkdir -p apps/web/public

# ==================================================
# TAVORA - Minimal production runtime
# ==================================================

FROM debian:13-slim@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0 AS runtime

WORKDIR /app

ENV NODE_ENV=production \
    NEXT_TELEMETRY_DISABLED=1 \
    HOSTNAME=0.0.0.0 \
    PORT=3000

# Security updates and required native libraries
RUN apt-get update \
    && apt-get upgrade -y \
    && apt-get install -y --no-install-recommends \
        ca-certificates \
        libstdc++6 \
        libgcc-s1 \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

# Copy Node.js without package managers
COPY --from=build /usr/local/bin/node /usr/local/bin/node

# Verify Node.js runtime
RUN node --version \
    && ldd /usr/local/bin/node

# Create unprivileged application user
RUN groupadd --gid 1000 tavora \
    && useradd \
        --uid 1000 \
        --gid 1000 \
        --create-home \
        --shell /usr/sbin/nologin \
        tavora

# Copy standalone application
COPY --from=build --chown=1000:1000 \
    /app/apps/web/.next/standalone ./

# Copy static assets
COPY --from=build --chown=1000:1000 \
    /app/apps/web/.next/static ./apps/web/.next/static

# Copy public assets
COPY --from=build --chown=1000:1000 \
    /app/apps/web/public ./apps/web/public

USER 1000:1000

EXPOSE 3000

HEALTHCHECK --interval=30s \
    --timeout=5s \
    --start-period=20s \
    --retries=3 \
    CMD node -e "fetch('http://127.0.0.1:3000/api/v1/health').then(r=>{if(!r.ok)process.exit(1)}).catch(()=>process.exit(1))"

CMD ["node", "apps/web/server.js"]
