#!/usr/bin/env bash
set -euo pipefail

HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
LUCID_ROOT=${LUCID_ROOT:-"${HERE}/../Lucid"}
LUCID_ROOT=$(cd -- "${LUCID_ROOT}" 2>/dev/null && pwd) || {
	echo "Lucid checkout not found; set LUCID_ROOT to its path" >&2
	exit 1
}
BUILD_ROOT=${BUILD_ROOT:-/tmp/lucid-regression-build}
SNAPSHOT_DIR=/tmp/lucid_snapshot
SNAPSHOT_ARCHIVE=/tmp/lucid_snapshot.tar.gz
GUI_CONFIG="${BUILD_ROOT}/bochsrc_gui.txt"

[[ -n "${DISPLAY:-}" ]] || {
	echo "DISPLAY is not set; the snapshot Bochs build requires an X display" >&2
	exit 1
}
[[ -x "${LUCID_ROOT}/bins/gui-bochs" ]] || {
	echo "missing ${LUCID_ROOT}/bins/gui-bochs; build the Lucid binaries first" >&2
	exit 1
}
[[ -f "${BUILD_ROOT}/lucid-regression.iso" ]] || {
	echo "missing ${BUILD_ROOT}/lucid-regression.iso; run build.sh first" >&2
	exit 1
}
[[ ! -e "${SNAPSHOT_DIR}" ]] || {
	echo "${SNAPSHOT_DIR} already exists; move or remove it before snapshotting" >&2
	exit 1
}
[[ ! -e "${SNAPSHOT_ARCHIVE}" ]] || {
	echo "${SNAPSHOT_ARCHIVE} already exists; move or remove it before snapshotting" >&2
	exit 1
}

sed -e "s|@LUCID_ROOT@|${LUCID_ROOT}|g" \
	-e "s|@ASSET_DIR@|${BUILD_ROOT}|g" \
	"${HERE}/bochsrc_gui.txt.in" > "${GUI_CONFIG}"

"${LUCID_ROOT}/bins/gui-bochs" -q -f "${GUI_CONFIG}"
[[ -f "${SNAPSHOT_DIR}/config" ]] || {
	echo "GUI Bochs exited without creating ${SNAPSHOT_DIR}" >&2
	exit 1
}

# The static PIE Bochs used by Lucid has no SDL2 display module.
sed -i 's/^display_library: sdl2/# display_library: sdl2/' \
	"${SNAPSHOT_DIR}/config"

"${HERE}/utils/snapshot_archiver.py" pack \
	"${SNAPSHOT_DIR}" "${SNAPSHOT_ARCHIVE}"

echo "Native snapshot created at ${SNAPSHOT_DIR}"
echo "Portable snapshot archive created at ${SNAPSHOT_ARCHIVE}"
echo "To ship it, copy the archive into ${HERE}/artifacts as snapshot.tar.gz."
