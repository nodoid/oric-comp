"""Oric-1 / Atmos tape image (.tap) writer.

A TAP file is the decoded byte stream the ROM cassette routines see:

    $16 * n     leader
    $24         sync
    9 bytes     header
    name        NUL terminated, at most 17 bytes
    data        end - start + 1 bytes

Header layout (as used by OSDK / Oricutron):

    [0]      always 0
    [1]      always 0 (non-zero marks an array file)
    [2]      $00 BASIC program, $80 machine code / memory block
    [3]      autorun flag, $C7 means "execute after loading"
    [4..5]   end address, big endian
    [6..7]   start address, big endian
    [8]      always 0
"""

from __future__ import annotations

LEADER_BYTE = 0x16
SYNC_BYTE = 0x24
KIND_BASIC = 0x00
KIND_MEMORY = 0x80
AUTORUN_FLAG = 0xC7
MAX_NAME = 17


class TapError(Exception):
    pass


def header(kind, autorun, start, end):
    return bytes([
        0,
        0,
        kind,
        AUTORUN_FLAG if autorun else 0x00,
        (end >> 8) & 0xFF, end & 0xFF,
        (start >> 8) & 0xFF, start & 0xFF,
        0,
    ])


def build_tap(name, data, start=0x0500, autorun=True, leaders=3,
              kind=KIND_MEMORY):
    """Return a one-file Oric TAP image holding ``data`` loaded at ``start``."""
    if not data:
        raise TapError("empty program")
    if len(name.encode("ascii")) > MAX_NAME:
        raise TapError("tape name longer than %d characters" % MAX_NAME)
    end = start + len(data) - 1
    if end > 0xFFFF:
        raise TapError("program does not fit in memory")
    return (bytes([LEADER_BYTE]) * leaders
            + bytes([SYNC_BYTE])
            + header(kind, autorun, start, end)
            + name.encode("ascii")
            + b"\x00"
            + bytes(data))


def read_tap(blob):
    """Decode a TAP image into a list of dicts (used by the tests)."""
    files = []
    pos = 0
    while pos < len(blob):
        leaders = 0
        while pos < len(blob) and blob[pos] == LEADER_BYTE:
            leaders += 1
            pos += 1
        if not leaders:
            raise TapError("missing leader at %d" % pos)
        if pos >= len(blob) or blob[pos] != SYNC_BYTE:
            raise TapError("missing sync at %d" % pos)
        pos += 1
        head = blob[pos:pos + 9]
        if len(head) < 9:
            raise TapError("truncated header")
        pos += 9
        end = (head[4] << 8) | head[5]
        start = (head[6] << 8) | head[7]
        nul = blob.index(b"\x00", pos)
        name = blob[pos:nul].decode("ascii", "replace")
        pos = nul + 1
        size = end - start + 1
        data = blob[pos:pos + size]
        if len(data) < size:
            raise TapError("truncated data")
        pos += size
        files.append({
            "leader": leaders,
            "kind": head[2],
            "autorun": head[3] != 0,
            "start": start,
            "end": end,
            "name": name,
            "data": data,
        })
    return files
