#!/usr/bin/env bash
set -euo pipefail

KERNEL_VERSION=6.12.96
KERNEL_ARCHIVE="linux-${KERNEL_VERSION}.tar.xz"
KERNEL_URL="https://cdn.kernel.org/pub/linux/kernel/v6.x/${KERNEL_ARCHIVE}"
KERNEL_SHA256=7d2e1b5d5ab36b3a01856e71782dad2a54e634fb2b37c0a42998def3bbf957c1

# Keep the shipped kernel artifacts free of the local builder's identity and
# give repeated builds a stable kernel version banner.
export KBUILD_BUILD_USER=lucid
export KBUILD_BUILD_HOST=builder
export KBUILD_BUILD_VERSION=1
export KBUILD_BUILD_TIMESTAMP="2026-07-29 00:00:00 UTC"

HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
BUILD_ROOT=${BUILD_ROOT:-/tmp/lucid-regression-build}
SOURCE_DIR="${BUILD_ROOT}/linux-${KERNEL_VERSION}"
KERNEL_OUT="${BUILD_ROOT}/kernel-build"
INITRAMFS_ROOT="${BUILD_ROOT}/initramfs-root"
ISO_ROOT="${BUILD_ROOT}/iso-root"

need()
{
	command -v "$1" >/dev/null 2>&1 || {
		echo "missing required command: $1" >&2
		exit 1
	}
}

for command in curl sha256sum tar patch make gcc cpio grub-mkrescue xorriso; do
	need "${command}"
done

if [[ -e "${BUILD_ROOT}" ]]; then
	echo "${BUILD_ROOT} already exists; choose a fresh BUILD_ROOT or remove your old build" >&2
	exit 1
fi

available_kib=$(df -Pk /tmp | awk 'NR == 2 { print $4 }')
if (( available_kib < 5 * 1024 * 1024 )); then
	echo "less than 5 GiB is available; refusing to start the kernel build" >&2
	exit 1
fi

mkdir -p "${BUILD_ROOT}" "${KERNEL_OUT}" "${INITRAMFS_ROOT}" \
	"${ISO_ROOT}/boot/grub"

curl --fail --location --output "${BUILD_ROOT}/${KERNEL_ARCHIVE}" \
	"${KERNEL_URL}"
printf '%s  %s\n' "${KERNEL_SHA256}" "${BUILD_ROOT}/${KERNEL_ARCHIVE}" |
	sha256sum --check

tar -C "${BUILD_ROOT}" -xf "${BUILD_ROOT}/${KERNEL_ARCHIVE}"
patch -d "${SOURCE_DIR}" -p1 < "${HERE}/kernel.patch"

make -C "${SOURCE_DIR}" O="${KERNEL_OUT}" tinyconfig
"${SOURCE_DIR}/scripts/kconfig/merge_config.sh" -m -O "${KERNEL_OUT}" \
	"${KERNEL_OUT}/.config" "${HERE}/kernel.config"
make -C "${SOURCE_DIR}" O="${KERNEL_OUT}" olddefconfig

make -C "${SOURCE_DIR}" O="${KERNEL_OUT}" -j"$(nproc)" bzImage

gcc -static -Os -s -Wall -Wextra -o "${INITRAMFS_ROOT}/init" \
	"${HERE}/init.c"
(
	cd "${INITRAMFS_ROOT}"
	find . -print0 |
		LC_ALL=C sort -z |
		cpio --null --create --format=newc --owner=0:0 --reproducible \
			> "${BUILD_ROOT}/initramfs.cpio"
)

cp "${KERNEL_OUT}/arch/x86/boot/bzImage" "${ISO_ROOT}/boot/bzImage"
cp "${BUILD_ROOT}/initramfs.cpio" "${ISO_ROOT}/boot/initramfs.cpio"
cp "${HERE}/grub.cfg" "${ISO_ROOT}/boot/grub/grub.cfg"
grub-mkrescue -o "${BUILD_ROOT}/lucid-regression.iso" "${ISO_ROOT}"

echo
echo "Built ${BUILD_ROOT}/lucid-regression.iso"
sha256sum "${BUILD_ROOT}/lucid-regression.iso"
