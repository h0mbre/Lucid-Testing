# Lucid-Testing

The [`ijon/`](ijon/) regression exercises Lucid's generic SET, MAX, INC,
STATE, and EVENT semantic-feedback primitives with a minimal Linux kernel
snapshot. Its five branchless prefix gates deliberately provide no useful edge
or Redqueen feedback, so only successive IJON discoveries can retain the
partial inputs needed to reach the crash. Run `ijon/run-regression.sh` after
building the matching Lucid binaries.

This repository contains a deliberately tiny, deterministic full-system target
for regression-testing [Lucid](https://github.com/h0mbre/Lucid). The shipped
snapshot boots Linux 6.12.96, invokes custom syscall 470 once, and stops
immediately before target execution.

The syscall follows Lucid's normal kernel-harness shape:

- all initialization and the user copy happen once before the snapshot;
- `xchg dx, dx` is the single snapshot instruction;
- eight equality checks guard fixed offsets in a 96-byte input;
- eight function-pointer roadblocks use bytes 16 through 23; odd bytes call one
  common failure target, while even bytes call a unique success target;
- every failed roadblock returns to the one `xchg bx, bx` reset chokepoint;
- passing all roadblocks executes `xchg sp, sp`, which patched Bochs reports as
  a crash.

The function-pointer dispatcher has no conditional branch. Each successful
stage is therefore visible only through the destination of its indirect CALL,
making this a regression test for Lucid's indirect control-flow coverage.

The initial seed is 96 bytes and contains none of the answers. Redqueen is part
of Lucid's normal new-coverage workflow; it does not require a separate command
line switch.

The separate [syscall-loop benchmark](benchmarks/syscall-loop/README.md)
provides a longer, kernel-heavy fuzzing path for measuring Lucid and Bochs
performance changes. Every iteration makes 1,024 fixed-size `/dev/null`
`write()` calls with a mutated 16 KiB buffer and is not expected to crash.

## Run the shipped acceptance test

By default, `Lucid-Testing` expects a built Lucid checkout beside it:

```sh
Lucid/
Lucid-Testing/
```

From the Lucid-Testing repository root:

```sh
./run-regression.sh
```

If the Lucid checkout is elsewhere, set `LUCID_ROOT=/path/to/Lucid`.

On the reference system the crash appears in about 40 seconds. The wrapper
allows 60 seconds, stops Lucid
once the crash is present, preserves the crash and log under
`/tmp/lucid-regression-results.*`, and prints:

```text
PASS: Lucid solved all comparison and indirect-call roadblocks.
```

The test uses one fuzzer, the toy/default mutator with a fixed seed, and Lucid's
automatic Redqueen stage. A pass requires the final comparison-related
Redqueen transition, all eight indirect-call bytes to select their success
destinations, and a 96-byte `.crash`; compilation or snapshot loading alone is
not a pass.

## Known solution

`known_input.hex` records the exact 96 bytes used for the positive QEMU test.
The checked values are little-endian:

| Offset | Width | Value |
|---:|---:|---:|
| 0 | 32 | `0xdeadbeef` |
| 4 | 32 | `0x13371337` |
| 8 | 64 | `0xdeadbeefdeadbeef` |
| 24 | 64 | `0x0123456789abcdef` |
| 40 | 64 | `0x0badf00dcafebabe` |
| 56 | 64 | `0xfeedface8badf00d` |
| 72 | 64 | `0xc001d00dc0decafe` |
| 88 | 64 | `0x8a7b6c5d4e3f2011` |

Bytes 16 through 23 must each have a clear low bit to select the eight indirect
success destinations. The known solution uses zero for all eight bytes.

## Rebuild and validate the guest

The build starts from upstream `tinyconfig`, applies `kernel.config`, and needs
no BusyBox or disk image. The statically linked `init.c` is the complete
userspace. GRUB and the ISO only deliver the kernel and raw newc initramfs.

Install or otherwise provide GCC, make, binutils, curl, patch, cpio,
`grub-mkrescue`, and xorriso. Then use a fresh temporary directory:

```sh
BUILD_ROOT=/tmp/lucid-regression-rebuild \
  ./build.sh
BUILD_ROOT=/tmp/lucid-regression-rebuild \
  ./qemu-test.sh
```

The QEMU test runs short, partial, comparison-correct-but-indirect-failing, and
fully correct inputs. Only the correct case prints `LUCID_REGRESSION_CRASH`,
after executing the instruction that patched Bochs intercepts.

To make a replacement snapshot, build Lucid's binaries first, ensure an X
display is available, ensure `/tmp/lucid_snapshot` and
`/tmp/lucid_snapshot.tar.gz` do not exist, and run:

```sh
DISPLAY=:0 BUILD_ROOT=/tmp/lucid-regression-rebuild \
  ./create-snapshot.sh
```

Copy the replacement ISO to `artifacts/lucid-regression.iso` and
`/tmp/lucid_snapshot.tar.gz` to `artifacts/snapshot.tar.gz`. The runner
validates and unpacks the compressed native Bochs snapshot into its temporary
runtime directory, then rewrites the saved configuration with the current
Lucid and artifact paths.

After copying the replacement ISO and snapshot, regenerate the integrity
manifest:

```sh
(cd artifacts && \
  sha256sum lucid-regression.iso snapshot.tar.gz > SHA256SUMS)
```

`run-regression.sh` verifies this manifest before starting Lucid.

## Pinned inputs and reference versions

- Linux: 6.12.96
- Linux archive SHA-256:
  `7d2e1b5d5ab36b3a01856e71782dad2a54e634fb2b37c0a42998def3bbf957c1`
- Lucid source baseline: `a63c2c32849cf9a62435a263595aa1c8f3cb71e4`
- Required Lucid change: the indirect CALL/JMP coverage instrumentation in
  `patches/bochs.patch`
- Lucid build toolchain: Rust 1.97.0, pinned by the repository Dockerfile
- Bochs source: `a9d2e8f41990c05db4a1a2f52383fc7ae51d819b`
- Reference host: GCC 13.3.0, binutils 2.42, QEMU 8.2.2,
  GRUB 2.12, GNU cpio 2.15, xorriso 1.5.6

The guest rebuild downloads the pinned kernel archive and therefore needs
network access. Snapshot creation additionally depends on an X display and the
repository's already-built `gui-bochs`. The checked-in archive contains an
x86_64/Bochs state artifact; it is not expected to be portable to a different
Bochs patch level or machine configuration. The runner makes it portable
across host paths. Rebuilding is procedurally reproducible,
but the ISO is not bit-for-bit reproducible because filesystem and bootloader
metadata contain build timestamps; the exact checked-in artifacts are pinned
by `artifacts/SHA256SUMS`. The build script fixes the kernel banner's builder
identity and timestamp so local usernames and hostnames are not embedded in
the shipped guest.

## Snapshot archive utility

`utils/snapshot_archiver.py` stores a native Bochs snapshot directory as one
deterministic gzip-compressed tar archive and validates archives before
extracting them. It can also be used directly:

```sh
./utils/snapshot_archiver.py pack \
  /tmp/lucid_snapshot /tmp/lucid_snapshot.tar.gz
./utils/snapshot_archiver.py unpack \
  /tmp/lucid_snapshot.tar.gz /tmp/unpacked_lucid_snapshot
```
