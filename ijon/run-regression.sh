#!/usr/bin/env bash
set -euo pipefail

HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
LUCID_ROOT=${LUCID_ROOT:-"${HERE}/../../Lucid"}
LUCID_ROOT=$(cd -- "${LUCID_ROOT}" 2>/dev/null && pwd) || {
	echo "Lucid checkout not found; set LUCID_ROOT to its path" >&2
	exit 1
}
ARTIFACTS="${HERE}/artifacts"
RESULT_ROOT=${RESULT_ROOT:-"/tmp/lucid-ijon-results.$(date +%s).$$"}
RUNTIME="${RESULT_ROOT}/runtime"
RUNTIME_SNAPSHOT="${RUNTIME}/snapshot"
OUTPUT="${RESULT_ROOT}/output"
LOG="${RESULT_ROOT}/lucid.log"
TIME_LIMIT=${TIME_LIMIT:-90}
LUCID_PID=

stop_lucid()
{
	if [[ -n "${LUCID_PID}" ]] && kill -0 "${LUCID_PID}" 2>/dev/null; then
		kill -INT -- "-${LUCID_PID}" 2>/dev/null || true
		for _ in {1..10}; do
			kill -0 "${LUCID_PID}" 2>/dev/null || break
			sleep 0.05
		done
		if kill -0 "${LUCID_PID}" 2>/dev/null; then
			kill -KILL -- "-${LUCID_PID}" 2>/dev/null || true
		fi
		wait "${LUCID_PID}" 2>/dev/null || true
	fi
}
trap stop_lucid EXIT INT TERM

for file in \
	"${LUCID_ROOT}/bins/lucid-fuzz" \
	"${LUCID_ROOT}/bins/lucid-bochs" \
	"${LUCID_ROOT}/bins/BIOS-bochs-latest" \
	"${LUCID_ROOT}/bins/VGABIOS-lgpl-latest" \
	"${ARTIFACTS}/lucid-ijon.iso" \
	"${ARTIFACTS}/SHA256SUMS" \
	"${ARTIFACTS}/snapshot/config" \
	"${HERE}/seeds/initial_seed"; do
	[[ -e "${file}" ]] || {
		echo "missing required IJON regression asset: ${file}" >&2
		exit 1
	}
done

(cd "${ARTIFACTS}" && sha256sum --check --quiet SHA256SUMS)

mkdir -p "${RUNTIME}" "${RUNTIME_SNAPSHOT}"
sed -e "s|@LUCID_ROOT@|${LUCID_ROOT}|g" \
	-e "s|@ASSET_DIR@|${ARTIFACTS}|g" \
	"${HERE}/bochsrc_nogui.txt.in" > "${RUNTIME}/bochsrc.txt"

# Make the saved Bochs configuration independent of either repository's path.
for file in "${ARTIFACTS}"/snapshot/*; do
	[[ ${file##*/} == config ]] || ln -s "${file}" "${RUNTIME_SNAPSHOT}/"
done
sed \
	-e "s|^romimage:.*|romimage: file=\"${LUCID_ROOT}/bins/BIOS-bochs-latest\", address=0x00000000, options=none, flash_data=none|" \
	-e "s|^vgaromimage:.*|vgaromimage: file=\"${LUCID_ROOT}/bins/VGABIOS-lgpl-latest\"|" \
	-e "s|^ata0-master:.*|ata0-master: type=cdrom, path=\"${ARTIFACTS}/lucid-ijon.iso\", status=inserted, model=\"Generic 1234\", biosdetect=auto|" \
	-e "s|^log:.*|log: ${RUNTIME}/bochs-fuzz.log|" \
	"${ARTIFACTS}/snapshot/config" > "${RUNTIME_SNAPSHOT}/config"

cd "${LUCID_ROOT}"
setsid "${LUCID_ROOT}/bins/lucid-fuzz" \
	--input-max-size 96 \
	--input-signature 0x4c554349442d494a4f4e2d5445535431 \
	--seeds-dir "${HERE}/seeds" \
	--output-dir "${OUTPUT}" \
	--output-limit 20 \
	--fuzzers 1 \
	--stat-interval 2 \
	--sync-interval 1800 \
	--icount-timeout 100 \
	--mutator toy \
	--mutator-seed 4919 \
	--bochs-image "${LUCID_ROOT}/bins/lucid-bochs" \
	--bochs-config "${RUNTIME}/bochsrc.txt" \
	--bochs-snapshot-dir "${RUNTIME_SNAPSHOT}" \
	> "${LOG}" 2>&1 &
LUCID_PID=$!

deadline=$((SECONDS + TIME_LIMIT))
crash=
while (( SECONDS < deadline )); do
	crash=$(find "${OUTPUT}/crashes" -maxdepth 1 -type f -name '*.crash' \
		-print -quit 2>/dev/null || true)
	[[ -z "${crash}" ]] || break
	if ! kill -0 "${LUCID_PID}" 2>/dev/null; then
		wait "${LUCID_PID}" || true
		echo "Lucid exited before producing a crash; log: ${LOG}" >&2
		exit 1
	fi
	sleep 0.1
done

if [[ -z "${crash}" ]]; then
	echo "no crash within ${TIME_LIMIT}s; log: ${LOG}" >&2
	exit 1
fi

stop_lucid
LUCID_PID=

grep -F "Saved crash input" "${LOG}" >/dev/null
grep -F "discovered IJON feedback: SET, MAX, INC, STATE, EVENT" "${LOG}" >/dev/null
grep -F "discovered IJON feedback: SET" "${LOG}" >/dev/null
grep -F "discovered IJON feedback: MAX" "${LOG}" >/dev/null
grep -F "discovered IJON feedback: INC" "${LOG}" >/dev/null
grep -F "discovered IJON feedback: STATE" "${LOG}" >/dev/null
[[ $(stat -c %s "${crash}") -eq 96 ]]

# Verify both the exact solution and the ordered IJON-only progression that
# retained each prefix before the final crash.
python3 - "${crash}" "${LOG}" <<'PY'
import pathlib
import re
import sys

data = pathlib.Path(sys.argv[1]).read_bytes()
expected = {
    0: 0x13,
    4: 0x37,
    8: 0xc0,
    12: 0xde,
    16: 0x42,
}
if any(data[offset] != value for offset, value in expected.items()):
    raise SystemExit("crash input does not contain every expected roadblock value")

log = pathlib.Path(sys.argv[2]).read_text()
discoveries = re.findall(r"discovered IJON feedback: (SET|MAX|INC|STATE|EVENT)\b", log)

# The dry-run seed initializes every primitive at its zero/dummy state.  The
# useful non-crashing inputs must then advance one primitive at a time in
# prefix order.  EVENT is reached by the crashing input, whose handler does
# not separately report IJON feedback.
position = 0
for expected_kind in ("SET", "MAX", "INC", "STATE"):
    try:
        position = discoveries.index(expected_kind, position) + 1
    except ValueError:
        raise SystemExit(
            f"missing standalone {expected_kind} IJON prefix discovery; "
            f"observed {discoveries}"
        )
PY

echo "PASS: IJON retained all five prefixes and Lucid reached the crash."
echo "Crash input: ${crash}"
echo "Lucid log: ${LOG}"
echo
grep -E 'discovered IJON feedback|Redqueen increased edge count|Saved crash input' "${LOG}"
