FROM ubuntu:22.04

ENV DEBIAN_FRONTEND=noninteractive

# ── System packages ────────────────────────────────────────────────────────────
RUN apt-get update && apt-get install -y \
    # Python
    python3 python3-pip \
    # Build tools (needed by GHCup and cabal)
    build-essential curl git wget xz-utils \
    # GHC / cabal runtime deps
    libgmp-dev zlib1g-dev libffi-dev \
    # X11 / GUI libraries for CoppeliaSim
    libgl1 libxrender1 libxext6 libxi6 libxrandr2 \
    libxcursor1 libxinerama1 libfreetype6 libglib2.0-0 \
    libdbus-1-3 libfontconfig1 libsm6 libice6 \
    libxkbcommon-x11-0 \
    # ZMQ remote API dependency (simZMQ plugin)
    libsodium23 \
    # Misc utilities
    nano unzip \
    && rm -rf /var/lib/apt/lists/*

# ── GHCup + GHC 9.6 + cabal ───────────────────────────────────────────────────
ENV BOOTSTRAP_HASKELL_NONINTERACTIVE=1
ENV BOOTSTRAP_HASKELL_GHC_VERSION=9.6.7
ENV BOOTSTRAP_HASKELL_CABAL_VERSION=recommended
ENV BOOTSTRAP_HASKELL_INSTALL_NO_STACK=1

RUN curl --proto '=https' --tlsv1.2 -sSf https://get-ghcup.haskell.org | sh

ENV PATH="/root/.ghcup/bin:/root/.cabal/bin:$PATH"

# Warm up the package index so the first `cabal build` inside the container is faster
RUN cabal update

# ── Python dependencies ────────────────────────────────────────────────────────
COPY docker/requirements-sim.txt /tmp/requirements-sim.txt
RUN pip3 install --no-cache-dir -r /tmp/requirements-sim.txt

# ── CoppeliaSim Edu ───────────────────────────────────────────────────────────
# Place the CoppeliaSim_Edu_*.tar.xz archive in the FURBO root before building.
WORKDIR /opt
COPY CoppeliaSim_Edu_*.tar.xz /opt/
RUN tar -xf CoppeliaSim_Edu_*.tar.xz && \
    rm CoppeliaSim_Edu_*.tar.xz && \
    mv /opt/CoppeliaSim_Edu_* /opt/coppeliasim

ENV COPPELIASIM_ROOT=/opt/coppeliasim
RUN printf '%s\n' \
    '#!/bin/bash' \
    'export LD_LIBRARY_PATH=/opt/coppeliasim${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}' \
    'exec /opt/coppeliasim/coppeliaSim.sh "$@"' \
    > /usr/local/bin/coppeliaSim && chmod +x /usr/local/bin/coppeliaSim

# ── Entrypoint ─────────────────────────────────────────────────────────────────
COPY docker/entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

WORKDIR /furbo

EXPOSE 5000

CMD ["/entrypoint.sh"]
