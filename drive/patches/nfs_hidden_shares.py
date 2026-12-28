"""Build-time patch: let NFS changes name a shared drive that Drive's list leaves out.

Drive can hold a shared drive that ``GET v2/drives`` does not list but that
reads normally by ID (ours: Drive 4.7.13 leaves out one of nine). Upstream
checks the drives of an NFS client against that list alone, so it refuses to
add or edit any client that has such a drive. With this patch, an ID missing
from the list is read by itself, and counts only if Drive answers with that same
drive. Personal drives and unknown IDs are refused as before, and a read that
fails for any other reason stops the change.

Runs once, in the image build, against the installed unifi-core. It stops the
build unless the file is byte for byte the one it was written for, so a bump
that touches that file means checking whether upstream has fixed this (then
delete this file and its Dockerfile line) or updating the patch.
"""

import hashlib
import importlib.util
import py_compile
import sys
from pathlib import Path

MODULE = "unifi_core.drive.managers.file_service_manager"
UPSTREAM_SHA256 = "6bd698eb87245c6c8f11bf64a7b71cb5cd726a3219caeafca93c69092da770c9"

EDITS = [
    # Look up what the list leaves out, and say where else IDs can be found.
    (
        '''\
        drives = {drive.id: drive.name for drive in listed}
        unknown = [grant.id for grant in grants if grant.id not in drives]
        if unknown:
            raise UniFiValidationError(
                f"Unknown shared drive id(s): {', '.join(unknown)}. Use drive_list_shared_drives for valid ids."
            )
''',
        '''\
        drives = {drive.id: drive.name for drive in listed}
        for drive_id in dict.fromkeys(grant.id for grant in grants if grant.id not in drives):
            unlisted = await self._unlisted_drive(drive_id)
            if unlisted is not None:
                listed.append(unlisted)
                drives[drive_id] = unlisted.name
        unknown = [grant.id for grant in grants if grant.id not in drives]
        if unknown:
            raise UniFiValidationError(
                f"Unknown shared drive id(s): {', '.join(unknown)}. Use drive_list_shared_drives or "
                "drive_list_nfs_connections for valid ids."
            )
''',
    ),
    # The lookup itself, just above the method that uses it.
    (
        '''\
    async def _drive_names(self, grants: list[NfsSharedDriveAccess]) -> dict[str, str | None]:
''',
        '''\
    async def _unlisted_drive(self, drive_id: str):
        """A drive that Drive's list leaves out, read by ID; ``None`` if there is no such drive."""
        try:
            drive = await self._shared_drives.get_shared_drive(drive_id)
        except (UniFiNotFoundError, UniFiValidationError):
            return None
        return drive if drive.id == drive_id and drive.type in ("shared", "personal") else None

    async def _drive_names(self, grants: list[NfsSharedDriveAccess]) -> dict[str, str | None]:
''',
    ),
]


def main() -> None:
    path = Path(importlib.util.find_spec(MODULE).origin)
    source = path.read_bytes()
    digest = hashlib.sha256(source).hexdigest()
    if digest != UPSTREAM_SHA256:
        sys.exit(
            f"{path.name} is not the file this patch was written for (sha256 {digest}). "
            "See drive/patches/nfs_hidden_shares.py."
        )
    text = source.decode()
    for old, new in EDITS:
        if text.count(old) != 1:
            sys.exit(f"expected one place to patch in {path.name}, found {text.count(old)}")
        text = text.replace(old, new)
    path.write_text(text)
    # The runtime filesystem is read-only, so the bytecode has to be right now.
    py_compile.compile(str(path), doraise=True)
    print(f"patched {MODULE}")


if __name__ == "__main__":
    main()
