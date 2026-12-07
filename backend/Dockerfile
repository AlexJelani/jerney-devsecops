# syntax=docker/dockerfile:1

# ---- Stage 1: install production dependencies only ----
FROM node:24.23.0-alpine@sha256:c20202e30389495313c0525dea9595a486ff2b09dda6bdf40bf95706e2498a54 AS deps
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --omit=dev --ignore-scripts --no-audit --no-fund \
    && npm cache clean --force

# ---- Stage 2: minimal runtime ----
FROM node:24.23.0-alpine@sha256:c20202e30389495313c0525dea9595a486ff2b09dda6bdf40bf95706e2498a54 AS runtime
ENV NODE_ENV=production \
    PORT=5000
WORKDIR /app
# The runtime never installs packages, so remove npm, npx and corepack: fewer CVEs (npm bundles
# its own tar, glob, etc.) and no package manager for an attacker to use.
RUN rm -rf /usr/local/lib/node_modules/npm /usr/local/lib/node_modules/corepack \
    /usr/local/bin/npm /usr/local/bin/npx /usr/local/bin/corepack
# App files stay owned by root and read-only to the runtime user.
COPY --from=deps /app/node_modules ./node_modules
COPY package.json ./
COPY src ./src
# The image's built-in non-root "node" user, by numeric id so Kubernetes can verify it.
USER 1000
# 5000: API (proxied by Nginx). 9464: Prometheus metrics (internal only, never proxied).
EXPOSE 5000 9464
HEALTHCHECK --interval=15s --timeout=3s --start-period=10s --retries=3 \
    CMD ["wget", "-q", "-O", "/dev/null", "http://127.0.0.1:5000/api/health"]
CMD ["node", "src/index.js"]
