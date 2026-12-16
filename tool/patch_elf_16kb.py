#!/usr/bin/env python3
"""Set PT_LOAD p_align to 16384 for Play 16KB page-size compliance."""

from __future__ import annotations

import struct
import sys
from pathlib import Path

PT_LOAD = 1
TARGET_ALIGN = 16384


def _patch_elf64(data: bytearray) -> int:
    e_phoff = struct.unpack_from("<Q", data, 0x20)[0]
    e_phentsize = struct.unpack_from("<H", data, 0x36)[0]
    e_phnum = struct.unpack_from("<H", data, 0x38)[0]
    patched = 0
    for i in range(e_phnum):
        off = e_phoff + i * e_phentsize
        if struct.unpack_from("<I", data, off)[0] != PT_LOAD:
            continue
        p_align = struct.unpack_from("<Q", data, off + 0x30)[0]
        if p_align < TARGET_ALIGN:
            struct.pack_into("<Q", data, off + 0x30, TARGET_ALIGN)
            patched += 1
    return patched


def _patch_elf32(data: bytearray) -> int:
    e_phoff = struct.unpack_from("<I", data, 0x1C)[0]
    e_phentsize = struct.unpack_from("<H", data, 0x2A)[0]
    e_phnum = struct.unpack_from("<H", data, 0x2C)[0]
    patched = 0
    for i in range(e_phnum):
        off = e_phoff + i * e_phentsize
        if struct.unpack_from("<I", data, off)[0] != PT_LOAD:
            continue
        p_align = struct.unpack_from("<I", data, off + 0x1C)[0]
        if p_align < TARGET_ALIGN:
            struct.pack_into("<I", data, off + 0x1C, TARGET_ALIGN)
            patched += 1
    return patched


def patch_file(path: Path) -> int:
    raw = bytearray(path.read_bytes())
    if raw[:4] != b"\x7fELF":
        raise ValueError(f"Not ELF: {path}")
    ei_class = raw[4]
    if ei_class == 1:
        patched = _patch_elf32(raw)
    elif ei_class == 2:
        patched = _patch_elf64(raw)
    else:
        raise ValueError(f"Unknown ELF class: {ei_class}")
    if patched:
        path.write_bytes(raw)
    return patched


def main() -> int:
    if len(sys.argv) < 2:
        print("Usage: patch_elf_16kb.py <file.so> [...]", file=sys.stderr)
        return 1
    total = 0
    for arg in sys.argv[1:]:
        n = patch_file(Path(arg))
        print(f"{arg}: patched {n} PT_LOAD segment(s)")
        total += n
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
