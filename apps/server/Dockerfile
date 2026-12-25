# The website and server, as one small image. It serves plain HTTP on 5150 and
# keeps everything in Postgres; deploy/ puts that beside it, and Caddy in front.
#
#   docker build --tag tubernotes-server apps/server

FROM node:24-slim AS web
WORKDIR /web
COPY web/package.json web/package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY web .
RUN npm run build

FROM rust:1.100-slim-trixie AS build
WORKDIR /build
COPY Cargo.toml Cargo.lock ./
COPY src src
COPY migration migration
# Read by App::app_version.
ARG BUILD_SHA=dev
ENV BUILD_SHA=$BUILD_SHA
RUN --mount=type=cache,target=/usr/local/cargo/registry \
    --mount=type=cache,target=/build/target \
    cargo build --release --locked && cp target/release/tubernotes-server /tubernotes-server

FROM debian:trixie-slim
# The certificates are for sending mail.
RUN apt-get update \
 && apt-get install --yes --no-install-recommends ca-certificates \
 && rm -rf /var/lib/apt/lists/* \
 && useradd --system --uid 10001 tubernotes
WORKDIR /app
COPY --from=build /tubernotes-server /usr/local/bin/tubernotes-server
COPY config/production.yaml config/production.yaml
COPY --from=web /web/dist web/dist
# Not read here: deploy/update takes them out, so they match the build they run.
COPY deploy deploy
ENV LOCO_ENV=production
USER tubernotes
EXPOSE 5150
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --start-interval=1s \
  CMD ["bash", "-c", "exec 3<>/dev/tcp/127.0.0.1/${PORT:-5150} && printf 'GET /_readiness HTTP/1.0\\r\\n\\r\\n' >&3 && head -1 <&3 | grep -q ' 200 '"]
ENTRYPOINT ["tubernotes-server"]
CMD ["start"]
