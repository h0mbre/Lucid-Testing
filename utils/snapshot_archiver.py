#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 h0mbre

"""
Create and extract portable, compressed Lucid snapshot archives.

The archive contains the contents of the supplied native Bochs snapshot
directory, not the directory itself. This preserves the layout expected by
Lucid while replacing the many native snapshot files with one portable file.

Examples:

    python3 utils/snapshot_archiver.py pack \
        /tmp/lucid_snapshot \
        /tmp/lucid_snapshot.tar.gz

    python3 utils/snapshot_archiver.py unpack \
        /tmp/lucid_snapshot.tar.gz \
        /tmp/lucid_snapshot
"""

import argparse
import gzip
import os
from pathlib import Path, PurePosixPath
import shutil
import stat
import sys
import tarfile
import tempfile


# Keep malformed or hostile archives from creating an unreasonable number of
# files or expanding without an upper bound.
MAX_ARCHIVE_MEMBERS = 4096
MAX_UNPACKED_SIZE = 128 * 1024 * 1024 * 1024


class SnapshotArchiveError(Exception):
    """Report a snapshot archive error without a Python traceback."""


def archive_paths(source: Path) -> list[Path]:
    """Return every archive member in a stable, reproducible order."""

    paths = sorted(source.rglob("*"), key=lambda path: path.relative_to(source).as_posix())

    if len(paths) > MAX_ARCHIVE_MEMBERS:
        raise SnapshotArchiveError(
            f"snapshot has {len(paths)} entries; limit is {MAX_ARCHIVE_MEMBERS}"
        )

    for path in paths:
        if path.is_symlink():
            raise SnapshotArchiveError(f"symbolic links are not supported: {path}")

        if not path.is_dir() and not path.is_file():
            raise SnapshotArchiveError(f"unsupported filesystem entry: {path}")

    return paths


def normalized_tar_info(path: Path, archive_name: str) -> tarfile.TarInfo:
    """Create deterministic metadata for a file or directory."""

    info = tarfile.TarInfo(archive_name)
    info.uid = 0
    info.gid = 0
    info.uname = ""
    info.gname = ""
    info.mtime = 0

    if path.is_dir():
        info.type = tarfile.DIRTYPE
        info.mode = 0o755
        return info

    info.type = tarfile.REGTYPE
    info.size = path.stat().st_size
    info.mode = 0o755 if os.access(path, os.X_OK) else 0o644
    return info


def pack_snapshot(source: Path, archive: Path) -> None:
    """Compress a snapshot directory into a deterministic tar.gz archive."""

    if not source.is_dir():
        raise SnapshotArchiveError(f"snapshot directory does not exist: {source}")

    paths = archive_paths(source)
    if not paths:
        raise SnapshotArchiveError(f"snapshot directory is empty: {source}")

    archive_parent = archive.parent
    archive_parent.mkdir(parents=True, exist_ok=True)

    # Write beside the destination and rename only after the archive is complete.
    temporary_file = tempfile.NamedTemporaryFile(
        prefix=f".{archive.name}.",
        suffix=".tmp",
        dir=archive_parent,
        delete=False,
    )
    temporary_path = Path(temporary_file.name)
    temporary_file.close()

    try:
        with temporary_path.open("wb") as output:
            # An empty embedded filename and zero timestamp make gzip output
            # independent of the host path and creation time.
            with gzip.GzipFile(filename="", mode="wb", fileobj=output, mtime=0) as compressed:
                with tarfile.open(fileobj=compressed, mode="w", format=tarfile.PAX_FORMAT) as tar:
                    for path in paths:
                        archive_name = path.relative_to(source).as_posix()
                        info = normalized_tar_info(path, archive_name)

                        if path.is_file():
                            with path.open("rb") as contents:
                                tar.addfile(info, contents)
                        else:
                            tar.addfile(info)

        # NamedTemporaryFile starts at 0600; snapshots are repository artifacts
        # and should remain readable after being copied between users.
        temporary_path.chmod(0o644)
        os.replace(temporary_path, archive)
    except Exception:
        temporary_path.unlink(missing_ok=True)
        raise


def safe_member_name(name: str) -> PurePosixPath:
    """Validate an archive member before creating anything on disk."""

    path = PurePosixPath(name)

    if not name or path.is_absolute() or ".." in path.parts:
        raise SnapshotArchiveError(f"unsafe archive path: {name!r}")

    if any(part in ("", ".") for part in path.parts):
        raise SnapshotArchiveError(f"invalid archive path: {name!r}")

    return path


def validate_archive(tar: tarfile.TarFile) -> list[tuple[tarfile.TarInfo, PurePosixPath]]:
    """Validate the complete archive before extracting its first member."""

    members = tar.getmembers()
    if not members:
        raise SnapshotArchiveError("snapshot archive is empty")

    if len(members) > MAX_ARCHIVE_MEMBERS:
        raise SnapshotArchiveError(
            f"archive has {len(members)} entries; limit is {MAX_ARCHIVE_MEMBERS}"
        )

    validated = []
    names = set()
    total_size = 0

    for member in members:
        path = safe_member_name(member.name)
        canonical_name = path.as_posix()

        if canonical_name in names:
            raise SnapshotArchiveError(f"duplicate archive path: {canonical_name}")
        names.add(canonical_name)

        if not member.isdir() and not member.isfile():
            raise SnapshotArchiveError(
                f"unsupported archive entry type: {canonical_name}"
            )

        total_size += member.size
        if total_size > MAX_UNPACKED_SIZE:
            raise SnapshotArchiveError(
                f"archive expands beyond {MAX_UNPACKED_SIZE} bytes"
            )

        validated.append((member, path))

    return validated


def unpack_snapshot(archive: Path, destination: Path) -> None:
    """Safely recreate a snapshot directory from an archive."""

    if not archive.is_file():
        raise SnapshotArchiveError(f"snapshot archive does not exist: {archive}")

    if destination.exists():
        raise SnapshotArchiveError(f"destination already exists: {destination}")

    destination_parent = destination.parent
    destination_parent.mkdir(parents=True, exist_ok=True)
    temporary_directory = Path(
        tempfile.mkdtemp(prefix=f".{destination.name}.", dir=destination_parent)
    )

    try:
        with tarfile.open(archive, mode="r:gz") as tar:
            members = validate_archive(tar)

            for member, relative_path in members:
                output_path = temporary_directory.joinpath(*relative_path.parts)

                if member.isdir():
                    output_path.mkdir(parents=True, exist_ok=True)
                    continue

                output_path.parent.mkdir(parents=True, exist_ok=True)
                contents = tar.extractfile(member)
                if contents is None:
                    raise SnapshotArchiveError(
                        f"could not read archive member: {member.name}"
                    )

                with contents, output_path.open("wb") as output:
                    shutil.copyfileobj(contents, output)

                # Preserve only whether a file is executable; discard all other
                # permission and ownership metadata from the archive.
                mode = 0o755 if member.mode & stat.S_IXUSR else 0o644
                output_path.chmod(mode)

        os.replace(temporary_directory, destination)
    except Exception:
        shutil.rmtree(temporary_directory, ignore_errors=True)
        raise


def parse_args() -> argparse.Namespace:
    """Parse the pack or unpack command."""

    parser = argparse.ArgumentParser(
        description="Create or extract a compressed Lucid snapshot archive."
    )
    commands = parser.add_subparsers(dest="command", required=True)

    pack = commands.add_parser("pack", help="archive a snapshot directory")
    pack.add_argument("source", type=Path, help="directory whose contents will be archived")
    pack.add_argument("archive", type=Path, help="output .tar.gz archive")

    unpack = commands.add_parser("unpack", help="extract a snapshot archive")
    unpack.add_argument("archive", type=Path, help="input .tar.gz archive")
    unpack.add_argument("destination", type=Path, help="new output directory")

    return parser.parse_args()


def main() -> int:
    """Run the requested snapshot archive operation."""

    args = parse_args()

    try:
        if args.command == "pack":
            pack_snapshot(args.source.resolve(), args.archive.resolve())
            print(f"Packed snapshot: {args.archive}")
        else:
            unpack_snapshot(args.archive.resolve(), args.destination.resolve())
            print(f"Unpacked snapshot: {args.destination}")
    except (OSError, tarfile.TarError, SnapshotArchiveError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1

    return 0


if __name__ == "__main__":
    sys.exit(main())
