# Lucid IJON regression

This snapshot is a minimal Linux 6.12.96 test for Lucid's five generic IJON
feedback primitives. Custom syscall 470 copies one 96-byte input before taking
the snapshot, then evaluates five branchless prefix roadblocks and reaches a
single common reset point. Each roadblock is retained by exactly one primitive,
in this order:

- SET retains the first correct byte;
- MAX retains the second correct byte;
- INC retains the third correct byte;
- STATE retains the fourth correct byte;
- EVENT retains the fifth correct byte and reaches the crash.

All non-crashing inputs execute the same guest control flow, and the equality
helper emits neither comparison instructions nor input-dependent branches.
Ordinary edge coverage therefore cannot retain partial solutions and Redqueen
cannot solve the gates as magic comparisons. Passing every roadblock executes
Lucid's crash instruction. The shipped seed is 96 bytes long and contains none
of the answers. The acceptance test uses the toy/default mutator.

From this directory, with the Lucid and Lucid-Testing repositories beside each
other:

```sh
./run-regression.sh
```

A pass requires the exact crashing input and standalone SET, MAX, INC, STATE,
and EVENT discoveries in prefix order.

To rebuild the Linux guest and validate ordinary execution:

```sh
BUILD_ROOT=/tmp/lucid-ijon-rebuild ./build.sh
BUILD_ROOT=/tmp/lucid-ijon-rebuild ./qemu-test.sh
```

The build reuses the repository's minimal `../kernel.config`. To replace the
snapshot, set `DISPLAY`, remove `/tmp/lucid_snapshot` and
`/tmp/lucid_snapshot.tar.gz`, run `create-snapshot.sh`, then copy
`/tmp/lucid_snapshot.tar.gz` to `artifacts/snapshot.tar.gz`, copy the generated
ISO into `artifacts/`, and regenerate the manifest:

```sh
(cd artifacts && sha256sum lucid-ijon.iso snapshot.tar.gz > SHA256SUMS)
```

`run-regression.sh` validates and unpacks the archive into its temporary
runtime directory and rewrites the saved configuration paths before starting
Lucid.
