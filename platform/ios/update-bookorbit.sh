#!/bin/bash
# Replace the bundled BookOrbit plugin (plugins/bookorbit.koplugin) with the
# one from a BookOrbit release, then reapply our patch.
#
# usage: platform/ios/update-bookorbit.sh v3.13.0

set -euo pipefail

TAG="${1:?usage: $0 <bookorbit release tag>}"
REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
DEST="${REPO_ROOT}/plugins/bookorbit.koplugin"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT

git clone -q --depth 1 --branch "${TAG}" https://github.com/bookorbit/bookorbit.git "${TMP}/src"
NEW="${TMP}/src/koreader-plugin/bookorbit.koplugin"
patch -d "${NEW}" -p0 --no-backup-if-mismatch <"${REPO_ROOT}/platform/ios/bookorbit-bundled.patch"
rm -rf "${DEST}"
cp -R "${NEW}" "${DEST}"
echo "[*] Bundled BookOrbit plugin from ${TAG}: $(grep -m1 '^local PLUGIN_VERSION' "${DEST}/main.lua")"
