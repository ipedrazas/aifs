# syntax=docker/dockerfile:1.10

# Base images are pinned by digest; Dependabot keeps them current.

# --- frontend --------------------------------------------------------------
# Built on the build platform only: the output is platform independent.
FROM --platform=$BUILDPLATFORM node:26-alpine@sha256:5f34ae846dc28d3666d2929d94301a3cf79ca946c36f467525ee869dfb171e33 AS web
WORKDIR /src/web
COPY web/package.json web/package-lock.json ./
RUN --mount=type=cache,target=/root/.npm npm ci --no-audit --no-fund
COPY web/ ./
RUN npm run build

# --- backend ---------------------------------------------------------------
# Cross-compiles on the build platform (no QEMU): CGO is off.
FROM --platform=$BUILDPLATFORM golang:1.27-alpine@sha256:8a75a689dd0c842764e6df05ff6d8a06fd2c2824f3668352f747bef28e6b39fa AS api
ARG TARGETOS
ARG TARGETARCH
ARG VERSION=dev
ARG COMMIT=unknown
WORKDIR /src/api
COPY api/go.mod api/go.sum ./
RUN --mount=type=cache,target=/go/pkg/mod go mod download
COPY api/ ./
COPY --from=web /src/web/dist/ ./internal/webui/dist/
RUN --mount=type=cache,target=/go/pkg/mod \
    --mount=type=cache,target=/root/.cache/go-build \
    CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH \
    go build -trimpath \
      -ldflags "-s -w \
        -X github.com/ipedrazas/aifs/api/internal/version.Version=${VERSION} \
        -X github.com/ipedrazas/aifs/api/internal/version.Commit=${COMMIT}" \
      -o /out/aifs ./cmd/aifs \
 && mkdir -p /out/data

# --- runtime ---------------------------------------------------------------
FROM gcr.io/distroless/static-debian13:nonroot@sha256:8ce6dd87e9823c5b48dcfb2c8604714ccb351ce59607327bcc4957448da279b5
LABEL org.opencontainers.image.title="AI Fashion Studio" \
      org.opencontainers.image.source="https://github.com/ipedrazas/aifs" \
      org.opencontainers.image.licenses=""
COPY --from=api /out/aifs /usr/local/bin/aifs
# The data directory must exist and belong to the nonroot user (65532) so a
# fresh named volume inherits that ownership.
COPY --from=api --chown=65532:65532 /out/data /data
ENV AIFS_ADDR=:8080 \
    AIFS_DATA_DIR=/data \
    AIFS_ENV=production
USER 65532:65532
VOLUME ["/data"]
EXPOSE 8080
HEALTHCHECK --interval=15s --timeout=5s --start-period=10s --retries=3 \
  CMD ["/usr/local/bin/aifs", "healthcheck"]
ENTRYPOINT ["/usr/local/bin/aifs"]
CMD ["serve"]
