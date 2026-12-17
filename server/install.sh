#!/bin/sh
# Run from a checkout including the pinned submodules. Never print the token.
set -eu
cd "$(dirname "$0")/.."
umask 077
if [ ! -f Vendor/OrcaSlicer/version.inc ] || [ ! -f Vendor/BambuStudio/src/libslic3r/PrintConfig.cpp ]; then
  echo "Initialize the pinned Vendor/OrcaSlicer and Vendor/BambuStudio submodules first." >&2
  exit 1
fi
if [ ! -e server/slicer_token ]; then
  ( set -C; openssl rand -hex 32 > server/slicer_token )
fi
test -f server/slicer_token && test ! -L server/slicer_token || exit 1
chmod 600 server/slicer_token
if [ ! -f server/.env ]; then
  uid=$(id -u)
  gid=$(id -g)
  if [ "$uid" = 0 ]; then
    uid=10001
    gid=10001
  fi
  ( set -C; printf 'SLICER_UID=%s\nSLICER_GID=%s\nSLICER_BIND=%s\nSLICER_PORT=%s\n' "$uid" "$gid" "${SLICER_BIND:-127.0.0.1}" "${SLICER_PORT:-8080}" > server/.env )
fi
if [ "$(id -u)" = 0 ]; then
  chown 10001:10001 server/slicer_token
fi
docker build --build-arg "BUILD_JOBS=${BUILD_JOBS:-4}" -t mobile-slicer-engine:local -f server/Engine.Dockerfile .
docker compose --env-file server/.env -f server/compose.yaml up -d --build --wait
printf '%s\n' 'Mobile Slicer is running. Use the address configured in server/.env.' 'Enter the value in server/slicer_token in the app. Keep it private.'
