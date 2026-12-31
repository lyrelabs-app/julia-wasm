# build/Dockerfile
# Reproducible multi-Julia container builder producing dist-pages/ (GitHub Pages demo)
# and dist-wasm/ (SHA-256 verified multi-profile standalone WASM bundle).
FROM debian:bookworm-slim

ARG BINARYEN_VERSION=121
ARG NODE_MAJOR=24
ARG JULIA_CHANNELS="1.13.6 1.13.4 1.12.7"

RUN apt-get update && apt-get install -y --no-install-recommends \
    bash ca-certificates curl git gnupg make patch pkg-config python3 tar xz-utils \
    && mkdir -p /etc/apt/keyrings \
    && curl -fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key \
       | gpg --dearmor -o /etc/apt/keyrings/nodesource.gpg \
    && echo "deb [signed-by=/etc/apt/keyrings/nodesource.gpg] https://deb.nodesource.com/node_${NODE_MAJOR}.x nodistro main" \
       > /etc/apt/sources.list.d/nodesource.list \
    && apt-get update && apt-get install -y --no-install-recommends nodejs \
    && rm -rf /var/lib/apt/lists/*

RUN ARCH="$(uname -m)" \
    && case "$ARCH" in \
         x86_64)  BARCH="x86_64-linux" ;; \
         aarch64) BARCH="aarch64-linux" ;; \
         *) echo "Unsupported arch: $ARCH" && exit 1 ;; \
       esac \
    && curl -fsSL "https://github.com/WebAssembly/binaryen/releases/download/version_${BINARYEN_VERSION}/binaryen-version_${BINARYEN_VERSION}-${BARCH}.tar.gz" \
       | tar -xz -C /opt \
    && ln -sf /opt/binaryen-version_${BINARYEN_VERSION}/bin/wasm-opt /usr/local/bin/wasm-opt

ENV PATH="/root/.juliaup/bin:${PATH}"
RUN curl -fsSL https://install.julialang.org | sh -s -- --yes --default-channel 1.13.6 \
    && for ch in ${JULIA_CHANNELS}; do juliaup add "$ch"; done

WORKDIR /src
COPY . /src/

ENV WORK_DIR=/tmp/julia-wasm-work \
    OUT_PAGES=/out/dist-pages \
    OUT_WASM=/out/dist-wasm \
    BUILD_PROFILES="wasmgc:1.13.6:safe:Oz,whisk:1.13.4:full-compiler:O2,legacy-keno:1.3.0-wasm:no:O2" \
    WHISK_BUILD_SUBSTRATE=0

CMD ["bash", "/src/scripts/build.sh"]
