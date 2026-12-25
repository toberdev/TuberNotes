# The website and server, as one small image. It serves plain HTTP on 5150 and
# keeps its database in /data; deploy/ puts Caddy in front of it for HTTPS.
#
#   docker build --tag tubernotes-server apps/server

FROM rust:1.100-slim-trixie AS build
WORKDIR /build
COPY . .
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
 && useradd --system --uid 10001 tubernotes \
 && install --directory --owner=tubernotes --mode=0700 /data
WORKDIR /app
COPY --from=build /tubernotes-server /usr/local/bin/tubernotes-server
COPY config/production.yaml config/production.yaml
COPY assets assets
# Not read here: deploy/update takes them out, so they match the build they run.
COPY deploy deploy
ENV LOCO_ENV=production DATABASE_URL=sqlite:///data/tubernotes.sqlite?mode=rwc
USER tubernotes
VOLUME /data
EXPOSE 5150
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --start-interval=1s \
  CMD ["bash", "-c", "exec 3<>/dev/tcp/127.0.0.1/${PORT:-5150} && printf 'GET /_readiness HTTP/1.0\\r\\n\\r\\n' >&3 && head -1 <&3 | grep -q ' 200 '"]
ENTRYPOINT ["tubernotes-server"]
CMD ["start"]
