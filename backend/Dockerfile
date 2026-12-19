# syntax=docker/dockerfile:1

# ---- Stage 1: install production dependencies only ----
FROM node:24.24.0-alpine@sha256:deb5d6677935319519001805859a80efb24b45a7e9e291f574809f3b938eba6f AS deps
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --omit=dev --ignore-scripts --no-audit --no-fund \
    && npm cache clean --force

# ---- Stage 2: minimal runtime ----
FROM node:24.24.0-alpine@sha256:deb5d6677935319519001805859a80efb24b45a7e9e291f574809f3b938eba6f AS runtime
ENV NODE_ENV=production \
    PORT=5000
WORKDIR /app
# The runtime never installs packages, so remove npm, npx and corepack: fewer CVEs (npm bundles
# its own tar, glob, etc.) and no package manager for an attacker to use.
# busybox is upgraded past CVE-2026-124747 (HIGH): the base image still ships 1.38.0-r9, and the
# fix is in 1.38.0-r12. Drop this line once the base image is rebuilt with the fix.
RUN apk upgrade --no-cache busybox \
    && rm -rf /usr/local/lib/node_modules/npm /usr/local/lib/node_modules/corepack \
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
