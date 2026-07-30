#!/usr/bin/env bash
set -euo pipefail

HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
BUILD_ROOT=${BUILD_ROOT:-/tmp/lucid-syscall-benchmark-build}
KERNEL="${BUILD_ROOT}/kernel-build/arch/x86/boot/bzImage"
INITRAMFS="${BUILD_ROOT}/initramfs.cpio"
LOG="${BUILD_ROOT}/qemu-test.log"

for file in "${KERNEL}" "${INITRAMFS}"; do
	[[ -f "${file}" ]] || {
		echo "missing ${file}; run ${HERE}/build.sh first" >&2
		exit 1
	}
done

timeout 30s qemu-system-x86_64 \
	-machine pc,accel=tcg -m 64M -smp 1 \
	-nographic -no-reboot \
	-kernel "${KERNEL}" -initrd "${INITRAMFS}" \
	-append "console=ttyS0 rdinit=/init panic=-1" \
	> "${LOG}" 2>&1 || [[ $? -eq 124 ]]

grep -F "LUCID_SYSCALL_BENCH: ready for snapshot" "${LOG}" >/dev/null
grep -F "LUCID_SYSCALL_BENCH: PASS: 1024 fixed-size writes completed" \
	"${LOG}" >/dev/null
if grep -F "LUCID_SYSCALL_BENCH: FAIL:" "${LOG}" >/dev/null; then
	echo "syscall benchmark failed; log: ${LOG}" >&2
	exit 1
fi

echo "PASS: QEMU completed 1024 fixed-size /dev/null write syscalls."
echo "QEMU log: ${LOG}"
