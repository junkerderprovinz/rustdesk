# syntax=docker/dockerfile:1@sha256:572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183
# RustDesk server for Unraid: hbbs (ID and rendezvous) and hbbr (relay) built from
# lejianwen's fork with the patches in patches/, on top of lejianwen's rustdesk-api
# image, which brings the web console, user login, the shared address book and the
# web client. s6-overlay runs all three.
ARG RUST_IMAGE=rust:1.100.1-alpine3.24@sha256:18f976945a72e7862f00f6aa3b3c96e4abb0db4316dbb098498b0eb1b936c915
ARG API_IMAGE=lejianwen/rustdesk-api:v2.7@sha256:ed35016339d3bcadf15c7bb3ae8490af1e3950c33f58fd2261ae009b94f5de45
ARG GO_IMAGE=golang:1.27-alpine@sha256:8a75a689dd0c842764e6df05ff6d8a06fd2c2824f3668352f747bef28e6b39fa

FROM ${RUST_IMAGE} AS server
# The patches in patches/ are made against this commit.
ARG SERVER_REPO=https://github.com/lejianwen/rustdesk-server.git
ARG SERVER_COMMIT=fb8b5b9cf494d045f0feb370d83913b1a7506388
# The build tools follow the pinned Rust image's Alpine release.
# hadolint ignore=DL3018
RUN apk add --no-cache git musl-dev perl make
WORKDIR /src
RUN git init -q . \
    && git remote add origin "${SERVER_REPO}" \
    && git fetch -q --depth 1 origin "${SERVER_COMMIT}" \
    && git checkout -q FETCH_HEAD \
    && git submodule update -q --init --depth 1
COPY patches/ /patches/
RUN git -c user.name=build -c user.email=build@localhost am -q /patches/*.patch
RUN --mount=type=cache,target=/usr/local/cargo/registry \
    --mount=type=cache,target=/src/target \
    cargo build --release --bin hbbs --bin hbbr --bin rustdesk-utils \
    && mkdir -p /out \
    && cp target/release/hbbs target/release/hbbr target/release/rustdesk-utils /out/

# rustdesk-api has had no release since v2.7, whose apimain was built with Go
# 1.23 and modules with known holes. It is built again here from the same
# commit with current Go and the modules below raised, and replaces the one in
# the image. SQLite needs cgo, so this stage runs on the target platform.
FROM ${GO_IMAGE} AS api
ARG CONSOLE_REPO=https://github.com/lejianwen/rustdesk-api.git
ARG CONSOLE_COMMIT=222792419f8b55c17b36bf5f423ec5ed7a53e2c4
# renovate: datasource=go depName=github.com/jackc/pgx/v5
ARG PGX_VERSION=v5.13.0
# renovate: datasource=go depName=github.com/go-jose/go-jose/v4
ARG JOSE_VERSION=v4.1.9
# renovate: datasource=go depName=github.com/golang-jwt/jwt/v5
ARG JWT_VERSION=v5.4.0
# renovate: datasource=go depName=github.com/sirupsen/logrus
ARG LOGRUS_VERSION=v1.10.2
# renovate: datasource=go depName=golang.org/x/crypto
ARG XCRYPTO_VERSION=v0.62.0
# renovate: datasource=go depName=golang.org/x/net
ARG XNET_VERSION=v0.65.0
# renovate: datasource=go depName=golang.org/x/text
ARG XTEXT_VERSION=v0.45.0
# renovate: datasource=go depName=golang.org/x/image
ARG XIMAGE_VERSION=v0.49.0
# renovate: datasource=go depName=golang.org/x/oauth2
ARG XOAUTH2_VERSION=v0.38.0
# renovate: datasource=go depName=github.com/gin-gonic/gin
ARG GIN_VERSION=v1.12.0
# renovate: datasource=go depName=github.com/Azure/go-ntlmssp
ARG NTLMSSP_VERSION=v0.1.1
# hadolint ignore=DL3018
RUN apk add --no-cache git gcc musl-dev
WORKDIR /src
RUN git init -q . \
    && git remote add origin "${CONSOLE_REPO}" \
    && git fetch -q --depth 1 origin "${CONSOLE_COMMIT}" \
    && git checkout -q FETCH_HEAD \
    && go get "github.com/jackc/pgx/v5@${PGX_VERSION}" \
       "github.com/go-jose/go-jose/v4@${JOSE_VERSION}" \
       "github.com/golang-jwt/jwt/v5@${JWT_VERSION}" \
       "github.com/sirupsen/logrus@${LOGRUS_VERSION}" \
       "golang.org/x/crypto@${XCRYPTO_VERSION}" \
       "golang.org/x/net@${XNET_VERSION}" \
       "golang.org/x/text@${XTEXT_VERSION}" \
       "golang.org/x/image@${XIMAGE_VERSION}" \
       "golang.org/x/oauth2@${XOAUTH2_VERSION}" \
       "github.com/gin-gonic/gin@${GIN_VERSION}" \
       "github.com/Azure/go-ntlmssp@${NTLMSSP_VERSION}" \
    && go mod tidy \
    && CGO_ENABLED=1 CGO_LDFLAGS=-static go build -trimpath -ldflags '-s -w' -o /out/apimain ./cmd/apimain.go

FROM ${API_IMAGE}
# renovate: datasource=github-releases depName=just-containers/s6-overlay versioning=loose
ARG S6_OVERLAY_VERSION=3.2.3.2
ARG TARGETARCH

# The API image ships the Alpine packages of its build date, so OpenSSL and
# friends miss later security fixes. Upgrading before the s6 download keeps that
# layer cached.
RUN apk upgrade --no-cache

LABEL org.opencontainers.image.source="https://github.com/junkerderprovinz/rustdesk"
LABEL org.opencontainers.image.description="Self-hosted RustDesk server with web console, address book and web client"
LABEL org.opencontainers.image.licenses="AGPL-3.0-only"

LABEL homepage.group="Network" \
      homepage.name="RustDesk" \
      homepage.icon="https://raw.githubusercontent.com/junkerderprovinz/unraid-apps/main/rustdesk/icon.png?v=2" \
      homepage.description="Remote desktop server with a web console" \
      glance.name="RustDesk" \
      glance.icon="https://raw.githubusercontent.com/junkerderprovinz/unraid-apps/main/rustdesk/icon.png?v=2" \
      glance.description="Remote desktop server with a web console"

RUN set -eux; \
    case "${TARGETARCH}" in \
      amd64) s6arch=x86_64 ;; \
      arm64) s6arch=aarch64 ;; \
      *) echo "unsupported architecture ${TARGETARCH}"; exit 1 ;; \
    esac; \
    base="https://github.com/just-containers/s6-overlay/releases/download/v${S6_OVERLAY_VERSION}"; \
    wget -q -O /tmp/noarch.tar.xz "${base}/s6-overlay-noarch.tar.xz"; \
    wget -q -O /tmp/arch.tar.xz "${base}/s6-overlay-${s6arch}.tar.xz"; \
    tar -C / -Jxpf /tmp/noarch.tar.xz; \
    tar -C / -Jxpf /tmp/arch.tar.xz; \
    rm /tmp/*.tar.xz; \
    ln -sf /run /var/run

# The console's Web Client button opens /webclient2/, which the image does not
# serve. The web client lives at /webclient/.
RUN grep -rl '/webclient2/' /app/resources/admin > /tmp/webclient2 \
    && while read -r f; do sed -i 's#/webclient2/#/webclient/#g' "$f"; done < /tmp/webclient2 \
    && rm /tmp/webclient2

# The api service writes server.js at start with this server's address and key.
RUN grep -q '<script src="/webclient-config/index.js"></script>' /app/resources/web/index.html \
    && sed -i 's#<script src="/webclient-config/index.js"></script>#&\n    <script src="server.js"></script>#' /app/resources/web/index.html

COPY --from=server /out/ /usr/bin/
COPY --from=api /out/apimain /app/apimain
COPY rootfs/ /
COPY .github/assets/banner-raw.txt /usr/local/share/banner-raw.txt
RUN tr -d '\r' < /usr/local/share/banner-raw.txt > /usr/local/share/banner.txt \
    && chmod +x /usr/local/bin/print-banner.sh /usr/bin/healthcheck.sh \
       /etc/s6-overlay/s6-rc.d/*/run /etc/s6-overlay/s6-rc.d/key-secret/up.real

# The *_KEY_FILE values are the path to the public key, not a secret.
# hadolint ignore=DL3064
ENV SERVER_VERSION=1.1.14-change-id \
    API_VERSION=2.7 \
    RELAY=relay.example.com \
    ENCRYPTED_ONLY=1 \
    MUST_LOGIN=N \
    RUSTDESK_API_KEY_FILE=/data/id_ed25519.pub \
    RUSTDESK_API_RUSTDESK_KEY_FILE=/data/id_ed25519.pub

EXPOSE 21114 21115 21116 21116/udp 21117 21118 21119
VOLUME ["/data", "/app/data"]
WORKDIR /app
HEALTHCHECK --interval=10s --timeout=5s CMD ["/usr/bin/healthcheck.sh"]
ENTRYPOINT ["/init"]
