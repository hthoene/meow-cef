"""Packs a folder as .tar.xz, the format of the official builds, on every system in the same way."""

import lzma
import pathlib
import sys
import tarfile


def without_owner(entry):
    entry.uid = entry.gid = 0
    entry.uname = entry.gname = ""
    return entry


folder, archive = map(pathlib.Path, sys.argv[1:])
with tarfile.open(archive, "w:xz", preset=9 | lzma.PRESET_EXTREME) as file:
    file.add(folder, folder.name, filter=without_owner)
