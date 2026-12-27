#!/usr/bin/env python3
"""Create the DTBO images Samsung's bootloader expects.

Two commands:
  wrap <input.fdt> <output.dtbo> <custom0> <custom1>
      Wrap one plain FDT (e.g. the mainline exynos850-a127f.dtb) into the
      one-entry DTBO container that goes into the boot image "dtb" slot.

  empty <output.img> [size]
      Build a valid, overlay-free DTBO partition image matching the stock
      SM-A127F hardware revision ranges (custom0/custom1 = 0/0 and 1/0x20),
      padded to the partition size (default 8 MiB).
"""
import os
import struct
import subprocess
import sys
import tempfile

DTBO_MAGIC = 0xD7B7AB1E
FDT_MAGIC = b"\xd0\x0d\xfe\xed"


def build_dtbo(entries):
    """entries: list of (blob, custom0, custom1, id, rev)."""
    header_size = 32
    entry_size = 32
    count = len(entries)
    offset = header_size + entry_size * count
    table = bytearray()
    blobs = bytearray()
    for blob, custom0, custom1, eid, rev in entries:
        if blob[:4] != FDT_MAGIC:
            raise SystemExit("entry blob is not an FDT (bad magic)")
        table += struct.pack(
            ">8I", len(blob), offset, eid, rev, custom0, custom1, 0, 0
        )
        blobs += blob
        offset += len(blob)
    total = header_size + len(table) + len(blobs)
    header = struct.pack(
        ">8I", DTBO_MAGIC, total, header_size, entry_size, count,
        header_size, 2048, 0
    )
    return bytes(header + table + blobs)


def compile_dts(src):
    with tempfile.TemporaryDirectory() as td:
        dts = os.path.join(td, "entry.dts")
        dtb = os.path.join(td, "entry.dtb")
        with open(dts, "w") as f:
            f.write(src)
        subprocess.run(
            ["dtc", "-q", "-I", "dts", "-O", "dtb", "-o", dtb, dts],
            check=True,
        )
        with open(dtb, "rb") as f:
            return f.read()


def empty_dtbo(size):
    entries = []
    # Same revision ranges as the stock SM-A127F DTBO entries, but empty.
    for rev, rev_end in ((0x00, 0x00), (0x01, 0x20)):
        src = (
            "/dts-v1/;\n\n"
            "/ {\n"
            '\tmodel = "Samsung Galaxy A12 (SM-A127F)";\n'
            '\tcompatible = "samsung,exynos850";\n'
            "\tdtbo-hw_rev = <%#x>;\n"
            "\tdtbo-hw_rev_end = <%#x>;\n"
            "};\n" % (rev, rev_end)
        )
        entries.append((compile_dts(src), rev, rev_end, 0, 0))
    img = build_dtbo(entries)
    if len(img) > size:
        raise SystemExit("empty DTBO (%d) larger than partition (%d)" % (len(img), size))
    return img + b"\x00" * (size - len(img))


def main():
    argv = sys.argv[1:]
    if len(argv) == 5 and argv[0] == "wrap":
        _, src, dst, c0, c1 = argv
        with open(src, "rb") as f:
            blob = f.read()
        img = build_dtbo([(blob, int(c0, 0), int(c1, 0), 0, 0)])
        with open(dst, "wb") as f:
            f.write(img)
        print("wrote %s (%d bytes, custom0=%s custom1=%s)" % (dst, len(img), c0, c1))
    elif len(argv) in (2, 3) and argv[0] == "empty":
        size = int(argv[2], 0) if len(argv) == 3 else 8 * 1024 * 1024
        img = empty_dtbo(size)
        with open(argv[1], "wb") as f:
            f.write(img)
        print("wrote %s (%d bytes, empty DTBO)" % (argv[1], len(img)))
    else:
        raise SystemExit(__doc__)


if __name__ == "__main__":
    main()
