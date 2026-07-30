#!/usr/bin/env bash
set -euo pipefail

HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
BUILD_ROOT=${BUILD_ROOT:-/tmp/lucid-regression-build}
KERNEL="${BUILD_ROOT}/kernel-build/arch/x86/boot/bzImage"
INITRAMFS="${BUILD_ROOT}/initramfs.cpio"

for file in "${KERNEL}" "${INITRAMFS}"; do
	[[ -f "${file}" ]] || {
		echo "missing ${file}; run ${HERE}/build.sh first" >&2
		exit 1
	}
done

run_case()
{
	local mode=$1
	local log="${BUILD_ROOT}/qemu-${mode}.log"

	timeout 20s qemu-system-x86_64 \
		-machine pc,accel=tcg -m 64M -smp 1 \
		-nographic -no-reboot \
		-kernel "${KERNEL}" -initrd "${INITRAMFS}" \
		-append "console=ttyS0 rdinit=/init panic=-1 -- ${mode}" \
		> "${log}" 2>&1 || [[ $? -eq 124 ]]

	grep -F "LUCID_INIT: syscall returned 0 errno=0" "${log}" >/dev/null
	echo "${mode}: returned normally"
}

run_case short
run_case partial
run_case indirect
run_case correct

grep -F "LUCID_REGRESSION_CRASH: all roadblocks passed" \
	"${BUILD_ROOT}/qemu-correct.log" >/dev/null
if grep -F "LUCID_REGRESSION_CRASH" \
	"${BUILD_ROOT}/qemu-short.log" "${BUILD_ROOT}/qemu-partial.log" \
	"${BUILD_ROOT}/qemu-indirect.log" \
	>/dev/null; then
	echo "an incorrect QEMU test input unexpectedly reached the crash point" >&2
	exit 1
fi

echo "correct: reached the patched-Bochs crash instruction"
