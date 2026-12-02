"""Check built FFmpeg DLLs before they are published. Standard library only.

    python check_build.py <folder holding the DLLs> <pyav_imports.json>

Reads the PE tables and bytes, loads nothing. Fails unless:
- every FFmpeg symbol PyAV's extension modules import is exported;
- the DLLs depend only on each other and on Windows;
- the embedded configuration enables only the allowed flags;
- no DLL contains FFTW code.
Prints each DLL's SHA-256.
"""

from __future__ import annotations

import hashlib
import json
import re
import struct
import sys
from pathlib import Path

# Everything the configuration may enable. Any other --enable flag fails.
ALLOWED_FLAGS = frozenset(
    {"shared", "w32threads", "cross-compile", "mediafoundation", "zlib", "libvpx"}
)
# Windows components a DLL may import from, besides the other FFmpeg DLLs.
_WINDOWS = re.compile(
    r"^(api-ms-win-[a-z0-9-]+|kernel32|ntdll|msvcrt|ucrtbase|user32|gdi32|advapi32|ole32|"
    r"oleaut32|shell32|shlwapi|bcrypt|secur32|ws2_32|winmm|avrt|psapi|mfplat|mf|mfuuid|"
    r"mfreadwrite|propsys|strmiids|uuid)\.dll$"
)


class Image:
    def __init__(self, data: bytes) -> None:
        self.data = data
        pe = struct.unpack_from("<I", data, 0x3C)[0]
        if data[:2] != b"MZ" or data[pe : pe + 4] != b"PE\0\0":
            raise ValueError("not a PE image")
        optional = pe + 24
        if struct.unpack_from("<H", data, optional)[0] != 0x20B:
            raise ValueError("not a 64-bit image")
        count = struct.unpack_from("<I", data, optional + 108)[0]
        self.directories = [
            struct.unpack_from("<I", data, optional + 112 + 8 * index)[0] for index in range(count)
        ]
        table = optional + struct.unpack_from("<H", data, pe + 20)[0]
        self.sections = [
            struct.unpack_from("<IIII", data, table + 40 * index + 8)
            for index in range(struct.unpack_from("<H", data, pe + 6)[0])
        ]

    def offset(self, rva: int) -> int:
        for virtual_size, address, raw_size, pointer in self.sections:
            if address <= rva < address + max(virtual_size, raw_size):
                return rva - address + pointer
        raise ValueError(f"address {rva:#x} is in no section")

    def text(self, rva: int) -> str:
        start = self.offset(rva)
        return self.data[start : self.data.index(b"\0", start)].decode("ascii")

    def imported_dlls(self) -> list[str]:
        names = []
        rva = self.directories[1]
        position = self.offset(rva) if rva else 0
        while rva:
            lookup, _stamp, _chain, name, first = struct.unpack_from("<IIIII", self.data, position)
            if not (lookup or name or first):
                break
            names.append(self.text(name))
            position += 20
        return names

    def exports(self) -> set[str]:
        rva = self.directories[0]
        if not rva:
            return set()
        base = self.offset(rva)
        count = struct.unpack_from("<I", self.data, base + 24)[0]
        table = self.offset(struct.unpack_from("<I", self.data, base + 32)[0])
        return {
            self.text(struct.unpack_from("<I", self.data, table + 4 * index)[0])
            for index in range(count)
        }


def main(argv: list[str]) -> int:
    if len(argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    folder = Path(argv[0])
    wanted = json.loads(Path(argv[1]).read_text(encoding="utf-8"))["imports"]
    dlls = {path.name.lower(): path.read_bytes() for path in sorted(folder.glob("*.dll"))}
    problems = []
    for name, symbols in wanted.items():
        if name not in dlls:
            problems.append(f"missing {name}")
            continue
        missing = sorted(set(symbols) - Image(dlls[name]).exports())
        problems += [f"{name} does not export {symbol}" for symbol in missing]
    for name, data in dlls.items():
        problems += [
            f"{name} imports {dependency}"
            for dependency in Image(data).imported_dlls()
            if dependency.lower() not in dlls and not _WINDOWS.match(dependency.lower())
        ]
        if re.search(rb"fftw_|FFTW", data):
            problems.append(f"{name} contains FFTW code")
        lines = re.findall(rb"[ -~]*--(?:enable|disable)-[ -~]*", data)
        if not lines:
            problems.append(f"{name} has no configuration string")
            continue
        configuration = max(lines, key=len).decode("ascii")
        problems += [
            f"{name}: configuration enables {flag}"
            for flag in sorted(set(re.findall(r"--enable-([a-z0-9-]+)", configuration)))
            if flag not in ALLOWED_FLAGS
        ]
        if b"LGPL version 2.1 or later" not in data:
            problems.append(f"{name} does not report LGPL version 2.1 or later")
        print(f"{hashlib.sha256(data).hexdigest()}  {name}")
    for problem in problems:
        print(f"FAIL: {problem}", file=sys.stderr)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
