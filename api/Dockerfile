# The API image. Build from the repository root, where the pnpm workspace and
# its lockfile live: `docker build -f api/Dockerfile -t tikum-api .`
# Debian 13 slim: Node.js supports glibc on arm64 and x64 as tier 1, musl
# (Alpine) on x64 only as tier 2 (nodejs/node BUILDING.md § Platform list).
ARG NODE_IMAGE=node:24-trixie-slim

FROM ${NODE_IMAGE} AS build
WORKDIR /repo
# The pnpm version pinned in package.json#packageManager.
COPY package.json pnpm-lock.yaml pnpm-workspace.yaml ./
RUN npm install --global "$(node -p "require('./package.json').packageManager")"
COPY api/package.json api/
RUN pnpm install --frozen-lockfile --filter api
COPY api/ api/
# dist/, then a copy of the api package with production dependencies only.
RUN pnpm --filter api build \
 && pnpm --filter api deploy --prod /deploy

FROM ${NODE_IMAGE}
ENV NODE_ENV=production
WORKDIR /app
COPY --from=build /deploy/package.json ./
COPY --from=build /deploy/node_modules ./node_modules
COPY --from=build /repo/api/dist ./dist
# Category photos for the invite page's link preview (app.controller.ts).
COPY --from=build /repo/api/assets ./assets
USER node
EXPOSE 3000
# GET /v1/health checks the database too (conventions.md § Health check).
# Every 2 s during the start period, so a deploy sees a healthy container
# within seconds of the API listening.
# The slim image has neither curl nor wget, and starting node for each probe
# took more CPU than the API itself, so bash makes the request.
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --start-interval=2s --retries=3 \
  CMD ["bash", "-c", "exec 3<>/dev/tcp/127.0.0.1/${PORT:-3000} && printf 'GET /v1/health HTTP/1.0\\r\\n\\r\\n' >&3 && read -r _ status _ <&3 && [ \"$status\" = 200 ]"]
# node itself is PID 1, so `docker stop`'s SIGTERM reaches the shutdown hooks,
# which stop pg-boss before the pool closes.
CMD ["node", "dist/main.js"]
