# Lucid syscall-loop benchmark

This benchmark provides a deterministic, kernel-heavy workload for measuring
Lucid and Bochs performance changes. It is separate from the crash regression:
the workload is expected to run indefinitely without a crash or timeout.

The init process performs all setup before taking the snapshot. It creates and
opens `/dev/null`, initializes Lucid's fixed 16 KiB fuzz-input descriptor, and
then executes the sole snapshot instruction. Each fuzz iteration performs 1,024
fixed-size `write()` calls using that buffer. Every call crosses from userspace
into the kernel and returns to userspace. The sole reset instruction executes
after the final call returns.

The kernel does not interpret the payload, so mutations cannot change the
amount or kind of work performed. This keeps the benchmark path stable while
still exercising Lucid's ordinary seed, mutation, coverage, target, and
snapshot-reset loop.

## Run the checked-in snapshot

From this directory:

```sh
./run-benchmark.sh
```

The default run lasts 20 seconds. It passes only if Lucid remains alive,
reports multiple statistics intervals and nonzero iteration throughput,
reports no crash or timeout, and spends more than 90% of measured CPU time in
the target in every displayed interval. Results and the full Lucid log remain
under `/tmp/lucid-syscall-benchmark-results.*`.

Override the measurement duration with `DURATION=60`. If the Lucid checkout is
not the sibling directory `../Lucid`, set `LUCID_ROOT=/path/to/Lucid`.

The 20-second acceptance run on the reference system sustained approximately
180–200 iterations/s. Its seven reported intervals spent 90.9–92.0% of CPU
time in the target, with zero crashes and zero timeouts. Treat throughput as a
hardware-specific baseline; the target-percentage threshold is enforced.

## Rebuild and test the guest

The guest uses Linux 6.12.96, a minimal configuration derived from
`tinyconfig`, and a statically linked init program as its entire userspace. It
has no disk image. GRUB packages the kernel and raw newc initramfs into an ISO
that Bochs can boot.

```sh
BUILD_ROOT=/tmp/lucid-syscall-benchmark-build ./build.sh
BUILD_ROOT=/tmp/lucid-syscall-benchmark-build ./qemu-test.sh
```

The QEMU test verifies that all 1,024 writes return to userspace successfully.
QEMU treats Lucid's snapshot and reset instructions as ordinary register
exchanges, so it can validate the complete
userspace-to-kernel-to-userspace path.

To create a replacement snapshot, ensure `/tmp/lucid_snapshot` and
`/tmp/lucid_snapshot.tar.gz` do not exist and an X display is available, then
run:

```sh
DISPLAY=:0 BUILD_ROOT=/tmp/lucid-syscall-benchmark-build ./create-snapshot.sh
```

Copy `/tmp/lucid_snapshot.tar.gz` to `artifacts/snapshot.tar.gz` and the
rebuilt ISO to `artifacts/lucid-syscall-benchmark.iso`, then regenerate the
manifest:

```sh
(cd artifacts && \
  sha256sum lucid-syscall-benchmark.iso snapshot.tar.gz > SHA256SUMS)
```

## Pinned inputs and limitations

- Linux: 6.12.96
- Linux archive SHA-256:
  `7d2e1b5d5ab36b3a01856e71782dad2a54e634fb2b37c0a42998def3bbf957c1`
- Input signature: `0x4c554349442d5544502d42454e434831`
- Maximum input and write size: 16,384 bytes
- Writes per fuzz iteration: 1,024
- Guest memory: 64 MiB

The build requires network access to download the pinned kernel archive.
Snapshot creation requires Lucid's `gui-bochs` and an X display. The checked-in
archive is unpacked into a temporary runtime directory and its saved paths are
rewritten by `run-benchmark.sh`. The snapshot remains tied to the Bochs patch
level and machine configuration used to create it.
The build script fixes the kernel banner's builder identity and timestamp so
local usernames and hostnames are not embedded in the shipped guest.
Raw guest instruction and decoder-cache counters remain future instrumentation;
this benchmark currently uses Lucid's existing throughput and CPU-time metrics.
