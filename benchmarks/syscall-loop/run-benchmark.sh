#!/usr/bin/env bash
set -euo pipefail

HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
LUCID_ROOT=${LUCID_ROOT:-"${HERE}/../../../Lucid"}
LUCID_ROOT=$(cd -- "${LUCID_ROOT}" 2>/dev/null && pwd) || {
	echo "Lucid checkout not found; set LUCID_ROOT to its path" >&2
	exit 1
}
ARTIFACTS="${HERE}/artifacts"
RESULT_ROOT=${RESULT_ROOT:-"/tmp/lucid-syscall-benchmark-results.$(date +%s).$$"}
RUNTIME="${RESULT_ROOT}/runtime"
RUNTIME_SNAPSHOT="${RUNTIME}/snapshot"
OUTPUT="${RESULT_ROOT}/output"
LOG="${RESULT_ROOT}/lucid.log"
PLAIN_LOG="${RESULT_ROOT}/lucid.plain.log"
DURATION=${DURATION:-20}
LUCID_PID=

stop_lucid()
{
	if [[ -n "${LUCID_PID}" ]] && kill -0 "${LUCID_PID}" 2>/dev/null; then
		kill -INT -- "-${LUCID_PID}" 2>/dev/null || true
		for _ in {1..20}; do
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
	"${ARTIFACTS}/lucid-syscall-benchmark.iso" \
	"${ARTIFACTS}/SHA256SUMS" \
	"${ARTIFACTS}/snapshot.tar.gz" \
	"${HERE}/../../utils/snapshot_archiver.py" \
	"${HERE}/seeds/initial_seed"; do
	[[ -e "${file}" ]] || {
		echo "missing required benchmark asset: ${file}" >&2
		exit 1
	}
done

(cd "${ARTIFACTS}" && sha256sum --check --quiet SHA256SUMS)

mkdir -p "${RUNTIME}"
"${HERE}/../../utils/snapshot_archiver.py" unpack \
	"${ARTIFACTS}/snapshot.tar.gz" "${RUNTIME_SNAPSHOT}"
sed -e "s|@LUCID_ROOT@|${LUCID_ROOT}|g" \
	-e "s|@ASSET_DIR@|${ARTIFACTS}|g" \
	"${HERE}/bochsrc_nogui.txt.in" > "${RUNTIME}/bochsrc.txt"

# Make the saved Bochs configuration independent of either repository's path.
sed \
	-e "s|^romimage:.*|romimage: file=\"${LUCID_ROOT}/bins/BIOS-bochs-latest\", address=0x00000000, options=none, flash_data=none|" \
	-e "s|^vgaromimage:.*|vgaromimage: file=\"${LUCID_ROOT}/bins/VGABIOS-lgpl-latest\"|" \
	-e "s|^ata0-master:.*|ata0-master: type=cdrom, path=\"${ARTIFACTS}/lucid-syscall-benchmark.iso\", status=inserted, model=\"Generic 1234\", biosdetect=auto|" \
	-e "s|^log:.*|log: ${RUNTIME}/bochs-fuzz.log|" \
	"${RUNTIME_SNAPSHOT}/config" > "${RUNTIME}/snapshot.config"
mv "${RUNTIME}/snapshot.config" "${RUNTIME_SNAPSHOT}/config"

cd "${LUCID_ROOT}"
setsid "${LUCID_ROOT}/bins/lucid-fuzz" \
	--input-max-size 16384 \
	--input-signature 0x4c554349442d5544502d42454e434831 \
	--seeds-dir "${HERE}/seeds" \
	--output-dir "${OUTPUT}" \
	--output-limit 20 \
	--fuzzers 1 \
	--stat-interval 2 \
	--sync-interval 1800 \
	--icount-timeout 250 \
	--mutator toy \
	--mutator-seed 4919 \
	--bochs-image "${LUCID_ROOT}/bins/lucid-bochs" \
	--bochs-config "${RUNTIME}/bochsrc.txt" \
	--bochs-snapshot-dir "${RUNTIME_SNAPSHOT}" \
	> "${LOG}" 2>&1 &
LUCID_PID=$!

deadline=$((SECONDS + DURATION))
while (( SECONDS < deadline )); do
	if ! kill -0 "${LUCID_PID}" 2>/dev/null; then
		wait "${LUCID_PID}" || true
		echo "Lucid exited during the benchmark; log: ${LOG}" >&2
		exit 1
	fi
	sleep 0.2
done

stop_lucid
LUCID_PID=

# Strip terminal colors so validation examines the displayed numeric values.
sed $'s/\033\\[[0-9;]*m//g' "${LOG}" > "${PLAIN_LOG}"

stats_count=$(grep -c '\[lucid stats ' "${PLAIN_LOG}" || true)
(( stats_count >= 2 )) || {
	echo "Lucid did not report enough statistics intervals; log: ${LOG}" >&2
	exit 1
}
grep -E 'perf:.*iters: .*iters/s: [1-9][0-9]*([.][0-9]+)?' \
	"${PLAIN_LOG}" >/dev/null || {
	echo "Lucid did not report nonzero iteration throughput; log: ${LOG}" >&2
	exit 1
}
if grep -E 'globals:.*crashes: [1-9]|globals:.*timeouts: [1-9]' \
	"${PLAIN_LOG}" >/dev/null; then
	echo "Lucid reported a crash or timeout; log: ${LOG}" >&2
	exit 1
fi
if find "${OUTPUT}/crashes" -maxdepth 1 -type f -name '*.crash' \
	-print -quit 2>/dev/null | grep -q .; then
	echo "Lucid saved an unexpected crash; log: ${LOG}" >&2
	exit 1
fi

# Require every displayed interval to spend more than 90% of CPU time in
# the target so regressions cannot pass on the strength of one good interval.
awk '
	/^cpu:/ {
		found = 1
		for (field = 1; field <= NF; field++) {
			if ($field == "target:") {
				value = $(field + 1)
				sub(/%$/, "", value)
				if (value <= 90.0)
					below_target = 1
			}
		}
	}
	END {
		exit !(found && !below_target)
	}
' "${PLAIN_LOG}" || {
	echo "Lucid did not remain above 90% target CPU time; log: ${LOG}" >&2
	exit 1
}

echo "PASS: Lucid sustained the syscall-loop benchmark above 90% target CPU time for ${DURATION}s."
echo "Lucid log: ${LOG}"
echo
grep 'perf:' "${PLAIN_LOG}" | tail -1
grep 'cpu:' "${PLAIN_LOG}" | tail -1
