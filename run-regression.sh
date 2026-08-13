#!/usr/bin/env bash
set -euo pipefail

HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
LUCID_ROOT=${LUCID_ROOT:-"${HERE}/../Lucid"}
LUCID_ROOT=$(cd -- "${LUCID_ROOT}" 2>/dev/null && pwd) || {
	echo "Lucid checkout not found; set LUCID_ROOT to its path" >&2
	exit 1
}
ARTIFACTS="${HERE}/artifacts"
RESULT_ROOT=${RESULT_ROOT:-"/tmp/lucid-regression-results.$(date +%s).$$"}
RUNTIME="${RESULT_ROOT}/runtime"
RUNTIME_SNAPSHOT="${RUNTIME}/snapshot"
OUTPUT="${RESULT_ROOT}/output"
LOG="${RESULT_ROOT}/lucid.log"
TIME_LIMIT=${TIME_LIMIT:-60}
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
	"${ARTIFACTS}/lucid-regression.iso" \
	"${ARTIFACTS}/SHA256SUMS" \
	"${ARTIFACTS}/snapshot.tar.gz" \
	"${HERE}/utils/snapshot_archiver.py" \
	"${HERE}/seeds/initial_seed"; do
	[[ -e "${file}" ]] || {
		echo "missing required regression asset: ${file}" >&2
		exit 1
	}
done

(cd "${ARTIFACTS}" && sha256sum --check --quiet SHA256SUMS)

mkdir -p "${RUNTIME}"
"${HERE}/utils/snapshot_archiver.py" unpack \
	"${ARTIFACTS}/snapshot.tar.gz" "${RUNTIME_SNAPSHOT}"
sed -e "s|@LUCID_ROOT@|${LUCID_ROOT}|g" \
	-e "s|@ASSET_DIR@|${ARTIFACTS}|g" \
	"${HERE}/bochsrc_nogui.txt.in" > "${RUNTIME}/bochsrc.txt"

# Make the saved Bochs configuration independent of either repository's path.
sed \
	-e "s|^romimage:.*|romimage: file=\"${LUCID_ROOT}/bins/BIOS-bochs-latest\", address=0x00000000, options=none, flash_data=none|" \
	-e "s|^vgaromimage:.*|vgaromimage: file=\"${LUCID_ROOT}/bins/VGABIOS-lgpl-latest\"|" \
	-e "s|^ata0-master:.*|ata0-master: type=cdrom, path=\"${ARTIFACTS}/lucid-regression.iso\", status=inserted, model=\"Generic 1234\", biosdetect=auto|" \
	-e "s|^log:.*|log: ${RUNTIME}/bochs-fuzz.log|" \
	"${RUNTIME_SNAPSHOT}/config" > "${RUNTIME}/snapshot.config"
mv "${RUNTIME}/snapshot.config" "${RUNTIME_SNAPSHOT}/config"

cd "${LUCID_ROOT}"
setsid "${LUCID_ROOT}/bins/lucid-fuzz" \
	--input-max-size 96 \
	--input-signature 0x4c554349442d524547524553532d3031 \
	--seeds-dir "${HERE}/seeds" \
	--output-dir "${OUTPUT}" \
	--output-limit 20 \
	--fuzzers 1 \
	--stat-interval 2 \
	--sync-interval 1800 \
	--icount-timeout 50 \
	--mutator toy \
	--mutator-seed 4919 \
	--redqueen \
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

grep -F "Redqueen increased edge count 15 -> 17" "${LOG}" >/dev/null
grep -F "Saved crash input" "${LOG}" >/dev/null
[[ $(stat -c %s "${crash}") -eq 96 ]]

# Every indirect roadblock selects its success destination only when the
# corresponding byte has a clear low bit.
od -An -tu1 -j16 -N8 "${crash}" |
	awk '{
		for (i = 1; i <= NF; i++)
			if ($i % 2)
				exit 1
		count += NF
	}
	END { if (count != 8) exit 1 }'

echo "PASS: Lucid solved all comparison and indirect-call roadblocks."
echo "Crash input: ${crash}"
echo "Lucid log: ${LOG}"
echo
grep -E 'Redqueen increased edge count|Saved crash input' "${LOG}"
