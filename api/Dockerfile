# ---- build: install everything, compile TypeScript, generate Prisma client ----
FROM node:26.13-alpine AS build
WORKDIR /app
RUN apk add --no-cache openssl
COPY package.json package-lock.json ./
RUN npm ci --ignore-scripts
COPY prisma ./prisma
COPY tsconfig.json ./
COPY src ./src
RUN npm run build && npm prune --omit=dev --ignore-scripts

# ---- runtime: only production deps, compiled JS and the schema ----
FROM node:26.13-alpine AS runtime
# Pull in OS security fixes released after the base image was built (Trivy gate).
RUN apk upgrade --no-cache && apk add --no-cache openssl tini
# The app never runs npm at runtime, so drop the package managers bundled with the
# base image (their own dependencies carry CVEs). Migrations call Prisma directly.
RUN rm -rf /usr/local/lib/node_modules/npm /usr/local/lib/node_modules/corepack \
      /usr/local/bin/npm /usr/local/bin/npx /usr/local/bin/corepack \
      /opt/yarn-* /usr/local/bin/yarn /usr/local/bin/yarnpkg
ENV NODE_ENV=production PORT=3000
WORKDIR /app
COPY --from=build --chown=node:node /app/node_modules ./node_modules
COPY --from=build --chown=node:node /app/dist ./dist
COPY --from=build --chown=node:node /app/prisma ./prisma
COPY --chown=node:node package.json ./
USER 1000:1000
EXPOSE 3000
HEALTHCHECK --interval=15s --timeout=3s --start-period=20s --retries=3 \
  CMD ["wget", "-q", "-O", "/dev/null", "http://127.0.0.1:3000/api/health"]
ENTRYPOINT ["/sbin/tini", "--"]
CMD ["node", "dist/server.js"]
