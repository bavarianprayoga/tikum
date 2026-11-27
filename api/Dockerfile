# syntax=docker/dockerfile:1

# ---------- base: Node + pnpm (version pinned by package.json "packageManager") ----------
FROM node:24-alpine AS base
ENV PNPM_HOME=/pnpm
ENV PATH=$PNPM_HOME:$PATH
RUN corepack enable
WORKDIR /usr/src/app

# ---------- deps: install all dependencies (cached on lockfile) ----------
FROM base AS deps
COPY package.json pnpm-lock.yaml ./
RUN --mount=type=cache,id=pnpm,target=/pnpm/store \
    pnpm install --frozen-lockfile

# ---------- dev: hot-reload server, source is bind-mounted by compose ----------
FROM deps AS dev
ENV NODE_ENV=development
EXPOSE 3000
CMD ["pnpm", "start:dev"]

# ---------- build: compile TypeScript to dist/ ----------
FROM deps AS build
COPY . .
RUN pnpm build

# ---------- prod-deps: production-only node_modules ----------
FROM base AS prod-deps
COPY package.json pnpm-lock.yaml ./
RUN --mount=type=cache,id=pnpm,target=/pnpm/store \
    pnpm install --frozen-lockfile --prod

# ---------- prod: small runtime image ----------
FROM node:24-alpine AS prod
ENV NODE_ENV=production
WORKDIR /usr/src/app
COPY --chown=node:node package.json ./
COPY --chown=node:node --from=prod-deps /usr/src/app/node_modules ./node_modules
COPY --chown=node:node --from=build /usr/src/app/dist ./dist
USER node
EXPOSE 3000
CMD ["node", "dist/main"]
