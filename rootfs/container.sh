#!/usr/bin/env bash
set -euo pipefail
mkdir -p /tmp/src/out
cd /tmp/src
cp -a /input/{Makefile,*.mk,*.patch,*.py,board,kernel.config,overlay} .
tar -xpf /transport/work.tar -C out
mv out/.source-hashes .
(cd /toolchain && sha256sum -c SHA256SUMS)
tar xf /toolchain/rootfs-gcc.tar.gz -C /tmp
export PATH="$(echo /tmp/gcc-arm-*/bin):$PATH"
python3 -B run.py "$1"
