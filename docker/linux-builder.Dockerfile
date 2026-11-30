# Środowisko budowania binarki Linuksa na najstarszym wspieranym systemie (glibc 2.35),
# żeby .deb i AppImage działały na Debianie 12, Ubuntu 22.04 i nowszych.
FROM ubuntu:22.04
ENV RUSTUP_HOME=/usr/local/rustup \
    CARGO_HOME=/usr/local/cargo \
    PATH=/usr/local/cargo/bin:$PATH
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl build-essential pkg-config \
    && rm -rf /var/lib/apt/lists/* \
    && curl -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal --default-toolchain stable \
    && chmod -R a+rwX /usr/local/rustup /usr/local/cargo
