#!/usr/bin/env python3
"""Give a program a fixed Mach-O UUID: fixed-uuid.py <program> <uuid>. Before signing.

The linker makes a new one for every build. macOS checks the home network
permission of a program by looking up the installed app with its identifier
and comparing these. Coldfall Desks (see Keeper in ColdfallCore) shares
Coldfall's identifier but runs from a copy in a hidden folder, so with ids of
their own each new version was asked about again, and its desks blocked until
answered. With one id for both, for good, it was asked once and then held
through new builds of both (tried on macOS 27.2, 2026-12-28)."""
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
