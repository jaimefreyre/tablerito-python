#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
    echo "Uso: sh deploy.sh ghcr.io/usuario/repositorio@sha256:DIGEST" >&2
    exit 2
fi

if ! printf '%s\n' "$1" | grep -Eq '^ghcr\.io/[a-z0-9._/-]+@sha256:[a-f0-9]{64}$'; then
    echo "Indica una imagen de GHCR con un digest sha256 completo." >&2
    exit 2
fi

cd "$(dirname "$0")"
export TABLERITO_IMAGE="$1"
docker compose pull tablerito
docker compose up -d --no-build --pull never --wait --wait-timeout 90 tablerito
