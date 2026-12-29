#!/usr/bin/env python3
"""Give a program a fixed Mach-O UUID: fixed-uuid.py <program> <uuid>. Before signing.

macOS files the home network permission of an app it doesn't find in
LaunchServices under its program's UUID, and the linker makes a new one for
every build. Coldfall Desks (see Keeper in ColdfallCore) runs from a copy in a
hidden folder, so each new version of it was asked about again, and blocked
until answered (2026-12-28). With one UUID for good it is asked about once."""
import struct, sys, uuid
path, want = sys.argv[1], uuid.UUID(sys.argv[2]).bytes
b = bytearray(open(path, "rb").read())
if struct.unpack_from("<I", b, 0)[0] != 0xFEEDFACF: sys.exit(f"{path}: not a thin 64-bit program")
at, found = 32, 0
for _ in range(struct.unpack_from("<I", b, 16)[0]):
    cmd, size = struct.unpack_from("<II", b, at)
    if cmd == 0x1B: b[at + 8:at + 24] = want; found += 1
    at += size
if found != 1: sys.exit(f"{path}: expected one UUID, found {found}")
open(path, "wb").write(b)
