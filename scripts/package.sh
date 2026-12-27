#!/bin/sh
# Repack the freshly built mainline kernel into an AVB-signed SM-A127F boot
# image, create the empty DTBO partition image, and package OrangeFox zips,
# Odin tars and restore assets. Runs on the GitHub Actions x86_64 runner.
set -eu

ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT="$ROOT/artifacts"
WORK="$ROOT/package-work"
REPACK="$WORK/repack"

rm -rf "$OUT" "$WORK"
mkdir -p "$OUT" "$WORK" "$REPACK"

IMAGE="$ROOT/linux/out/arch/arm64/boot/Image"
DTB="$ROOT/linux/out/arch/arm64/boot/dts/exynos/exynos850-a127f.dtb"
RAMDISK="$ROOT/console-ramdisk.cpio.gz"
STOCK_DTBO_GZ="$ROOT/assets/dtbo-stock.img.gz"

for f in "$IMAGE" "$DTB" "$RAMDISK" "$STOCK_DTBO_GZ"; do
    [ -f "$f" ] || { echo "missing build input: $f" >&2; exit 1; }
done

echo "== Kernel image size"
ls -l "$IMAGE"
IMAGE_SIZE=$(stat -c%s "$IMAGE")
echo "Image bytes: $IMAGE_SIZE"

cp "$IMAGE" "$OUT/Image"
cp "$DTB" "$OUT/exynos850-a127f.dtb"
gzip -dc "$STOCK_DTBO_GZ" > "$WORK/dtbo-stock.img"

echo "== DTBO images"
python3 "$ROOT/scripts/make_dtbo.py" wrap "$DTB" "$WORK/boot-dtb.dtbo" 0 0xff
cp "$WORK/boot-dtb.dtbo" "$OUT/boot-dtb-a127f.dtbo"
python3 "$ROOT/scripts/make_dtbo.py" empty "$OUT/dtbo-empty.img" 8388608
cp "$WORK/dtbo-stock.img" "$OUT/dtbo-stock.img"

echo "== Downloading stock boot donor and packaging tools"
STOCK_BOOT="$WORK/stock-boot.img"
MAGISK="$WORK/Magisk-v29.0.apk"
curl -fsSL --retry 5 --retry-delay 3 -o "$STOCK_BOOT" \
    "https://github.com/mixailkokos/android_kernel_samsung_a12s/releases/download/S/boot.img"
curl -fsSL --retry 5 --retry-delay 3 -o "$MAGISK" \
    "https://github.com/topjohnwu/Magisk/releases/download/v29.0/Magisk-v29.0.apk"
unzip -p "$MAGISK" lib/x86_64/libmagiskboot.so > "$WORK/magiskboot"
chmod +x "$WORK/magiskboot"
curl -fsSL --retry 5 --retry-delay 3 \
    "https://android.googlesource.com/platform/external/avb/+/refs/heads/main/avbtool.py?format=TEXT" \
    | base64 -d > "$WORK/avbtool.py"
curl -fsSL --retry 5 --retry-delay 3 \
    "https://android.googlesource.com/platform/external/avb/+/refs/heads/main/test/data/testkey_rsa4096.pem?format=TEXT" \
    | base64 -d > "$WORK/testkey_rsa4096.pem"

echo "== Unpacking stock boot.img"
cp "$STOCK_BOOT" "$REPACK/boot.img"
cd "$REPACK"
"$WORK/magiskboot" unpack -h boot.img > unpack-stock.log 2>&1 || { cat unpack-stock.log; exit 1; }
cat unpack-stock.log
[ -f dtb ] || { echo "stock boot.img has no dtb slot" >&2; exit 1; }
[ -f ramdisk.cpio ] || { echo "stock boot.img has no ramdisk" >&2; exit 1; }

echo "== Replacing kernel, ramdisk and DTB slot"
cp "$IMAGE" kernel
cp "$RAMDISK" ramdisk.cpio
cp "$WORK/boot-dtb.dtbo" dtb

python3 - <<'PY'
lines = open('header').read().splitlines()
cmdline = ('androidboot.hardware=exynos850 androidboot.selinux=permissive '
           'loop.max_part=7 console=tty0 fbcon=map:0 loglevel=8 '
           'ignore_loglevel panic=0 clk_ignore_unused pd_ignore_unused '
           'regulator_ignore_unused')
assert len(cmdline) < 500, 'cmdline unexpectedly long'
out = []
found = False
for line in lines:
    if line.startswith('cmdline='):
        line = 'cmdline=' + cmdline
        found = True
    out.append(line)
assert found, 'cmdline= not found in boot header'
open('header', 'w').write('\n'.join(out) + '\n')
print(open('header').read())
PY

echo "== Repacking boot image"
PATCHVBMETAFLAG=true "$WORK/magiskboot" repack boot.img repacked-unsigned.img > repack.log 2>&1 || { cat repack.log; exit 1; }
cat repack.log

python3 - <<'PY'
d = open('repacked-unsigned.img', 'rb').read()
marker = b'SEANDROIDENFORCE'
i = d.rfind(marker)
assert i > 0, 'SEANDROIDENFORCE marker not found in repacked image'
payload = d[:i + len(marker)]
open('payload.img', 'wb').write(payload)
print('boot payload size:', len(payload))
PY

echo "== Signing with AVB (SHA256_RSA4096, flags 3)"
BOOT_PART_SIZE=$(stat -c%s "$STOCK_BOOT")
echo "Stock boot partition size: $BOOT_PART_SIZE"
PAYLOAD_SIZE=$(stat -c%s payload.img)
if [ "$PAYLOAD_SIZE" -gt "$BOOT_PART_SIZE" ]; then
    echo "ERROR: boot payload ($PAYLOAD_SIZE) exceeds partition ($BOOT_PART_SIZE)" >&2
    exit 1
fi
python3 "$WORK/avbtool.py" add_hash_footer \
    --image payload.img \
    --partition_size "$BOOT_PART_SIZE" \
    --partition_name boot \
    --algorithm SHA256_RSA4096 \
    --key "$WORK/testkey_rsa4096.pem" \
    --flags 3
cp payload.img "$OUT/boot-mainline-a127f.img"
FINAL_SIZE=$(stat -c%s "$OUT/boot-mainline-a127f.img")
echo "Final signed boot image size: $FINAL_SIZE (partition $BOOT_PART_SIZE)"
[ "$FINAL_SIZE" -eq "$BOOT_PART_SIZE" ] || { echo "unexpected final boot image size" >&2; exit 1; }

echo "== Verifying signed boot image"
rm -rf "$WORK/verify-sign" "$WORK/verify-unpack"
mkdir -p "$WORK/verify-sign" "$WORK/verify-unpack"
cp "$OUT/boot-mainline-a127f.img" "$WORK/verify-sign/boot.img"
python3 "$WORK/avbtool.py" verify_image --image "$WORK/verify-sign/boot.img" --key "$WORK/testkey_rsa4096.pem"
python3 "$WORK/avbtool.py" info_image --image "$WORK/verify-sign/boot.img" | head -n 32

cd "$WORK/verify-unpack"
"$WORK/magiskboot" unpack -h "$OUT/boot-mainline-a127f.img" > unpack.log 2>&1 || { cat unpack.log; exit 1; }
cmp kernel "$IMAGE"
cmp dtb "$WORK/boot-dtb.dtbo"
grep -q 'console=tty0' header
grep -q 'clk_ignore_unused' header
gzip -t ramdisk.cpio
gzip -dc ramdisk.cpio | cpio -t > ramdisk-list.txt 2>/dev/null
grep -qE '^(\./)?init$' ramdisk-list.txt
grep -qE '^(\./)?bin/busybox$' ramdisk-list.txt

python3 - <<'PY'
import struct
d = open('dtb', 'rb').read()
magic, total, hsize, esize, count, eoff, page, ver = struct.unpack('>8I', d[:32])
assert magic == 0xd7b7ab1e, 'boot dtb slot is not a DTBO container'
assert count == 1 and total == len(d), 'unexpected boot dtb container layout'
size, off, eid, rev, c0, c1, c2, c3 = struct.unpack_from('>8I', d, eoff)
assert (c0, c1) == (0, 0xff), 'unexpected boot dtb custom flags'
inner = d[off:off + size]
assert inner[:4] == b'\xd0\x0d\xfe\xed', 'inner boot dtb is not an FDT'
assert b'Samsung Galaxy A12 (SM-A127F)' in inner
assert b'simple-framebuffer' in inner
assert b'ramoops@f0010000' in inner
assert b'dss-header@f0000000' in inner
print('Boot DTB container verified: inner mainline FDT %d bytes' % len(inner))
PY

python3 - <<'PY'
import struct
p = '../../artifacts/dtbo-empty.img'
d = open(p, 'rb').read()
magic, total, hsize, esize, count, eoff, page, ver = struct.unpack('>8I', d[:32])
assert magic == 0xd7b7ab1e and count == 2 and len(d) == 8388608
got = []
for i in range(count):
    size, off, eid, rev, c0, c1, c2, c3 = struct.unpack_from('>8I', d, eoff + i * esize)
    assert d[off:off + 4] == b'\xd0\x0d\xfe\xed'
    got.append((c0, c1))
assert got == [(0, 0), (1, 0x20)], got
print('Empty DTBO partition image verified, rev ranges:', got)
PY

echo "== Creating OrangeFox flashable zips"
cd "$WORK"
python3 - "$OUT" "$WORK" <<'PY'
import os
import pathlib
import shutil
import sys
import zipfile

out, work = sys.argv[1], sys.argv[2]

TEMPLATE = r'''#!/sbin/sh
OUTFD="$2"
ZIPFILE="$3"
ui_print() { echo "ui_print $1" >&$OUTFD; echo "ui_print" >&$OUTFD; echo "$1"; }
ui_print "__LABEL__"
TMP=/tmp/a127f_flash
rm -rf "$TMP"
mkdir -p "$TMP"
if command -v unzip >/dev/null 2>&1; then UNZIP="unzip"; else UNZIP="busybox unzip"; fi
(cd "$TMP" && $UNZIP -o "$ZIPFILE" >/dev/null 2>&1) || { ui_print "unzip failed"; exit 1; }

BOOT=/dev/block/by-name/boot
[ -e "$BOOT" ] || BOOT=/dev/block/bootdevice/by-name/boot
[ -e "$BOOT" ] || BOOT=/dev/block/platform/12100000.dwmmc0/by-name/boot
DTBO=/dev/block/by-name/dtbo
[ -e "$DTBO" ] || DTBO=/dev/block/bootdevice/by-name/dtbo
[ -e "$DTBO" ] || DTBO=/dev/block/platform/12100000.dwmmc0/by-name/dtbo
[ -e "$BOOT" ] || { ui_print "boot partition not found"; exit 1; }
[ -e "$DTBO" ] || { ui_print "dtbo partition not found"; exit 1; }

ui_print "Writing __BOOTFILE__ -> $BOOT"
dd if="$TMP/__BOOTFILE__" of="$BOOT" bs=4096 2>/dev/null || cat "$TMP/__BOOTFILE__" > "$BOOT" || { ui_print "boot write failed"; exit 1; }
ui_print "Writing __DTBOFILE__ -> $DTBO"
dd if="$TMP/__DTBOFILE__" of="$DTBO" bs=4096 2>/dev/null || cat "$TMP/__DTBOFILE__" > "$DTBO" || { ui_print "dtbo write failed"; exit 1; }
sync
ui_print "DTBO header: $(dd if="$DTBO" bs=1 count=4 2>/dev/null | od -An -tx1)"
rm -rf "$TMP"
ui_print "__DONE__"
exit 0
'''

jobs = [
    (
        'flash-mainline-a127f.zip',
        'boot-mainline-a127f.img',
        'dtbo-empty.img',
        'Flashing mainline Linux 7.4 (SM-A127F) + empty DTBO...',
        'Done! Reboot -> System.',
    ),
    (
        'restore-stock.zip',
        'stock-boot.img',
        'dtbo-stock.img',
        'Restoring stock boot + stock DTBO (SM-A127F)...',
        'Done! Stock Android boot restored.',
    ),
]

for zipname, bootfile, dtbofile, label, done in jobs:
    d = pathlib.Path(work) / ('zip_' + zipname.replace('.zip', ''))
    shutil.rmtree(d, ignore_errors=True)
    meta = d / 'META-INF' / 'com' / 'google' / 'android'
    meta.mkdir(parents=True, exist_ok=True)
    (meta / 'updater-script').write_text('# Dummy updater-script; update-binary is a shell script.\n')
    ub = meta / 'update-binary'
    ub.write_text(TEMPLATE.replace('__LABEL__', label).replace('__BOOTFILE__', bootfile).replace('__DTBOFILE__', dtbofile).replace('__DONE__', done))
    ub.chmod(0o755)
    if bootfile == 'stock-boot.img':
        shutil.copy2(os.path.join(work, 'stock-boot.img'), d / bootfile)
    else:
        shutil.copy2(os.path.join(out, bootfile), d / bootfile)
    if dtbofile == 'dtbo-stock.img':
        shutil.copy2(os.path.join(work, 'dtbo-stock.img'), d / dtbofile)
    else:
        shutil.copy2(os.path.join(out, dtbofile), d / dtbofile)
    zpath = os.path.join(out, zipname)
    with zipfile.ZipFile(zpath, 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
        for root, dirs, files in os.walk(d):
            for fn in sorted(files):
                full = os.path.join(root, fn)
                rel = os.path.relpath(full, d)
                info = zipfile.ZipInfo(rel)
                info.compress_type = zipfile.ZIP_DEFLATED
                mode = 0o755 if rel.endswith('update-binary') else 0o644
                info.external_attr = (0o100000 | mode) << 16
                with open(full, 'rb') as f:
                    zf.writestr(info, f.read())
    print('created', zpath, os.path.getsize(zpath))
PY

echo "== Creating Odin AP tars"
rm -rf "$WORK/tar-mainline" "$WORK/tar-boot" "$WORK/tar-dtbo" "$WORK/tar-restore" "$WORK/tar-vbmeta"
mkdir -p "$WORK/tar-mainline" "$WORK/tar-boot" "$WORK/tar-dtbo" "$WORK/tar-restore" "$WORK/tar-vbmeta"
cp "$OUT/boot-mainline-a127f.img" "$WORK/tar-mainline/boot.img"
cp "$OUT/dtbo-empty.img" "$WORK/tar-mainline/dtbo.img"
tar -C "$WORK/tar-mainline" -H ustar -cf "$OUT/mainline-a127f-odin.tar" boot.img dtbo.img
cp "$OUT/boot-mainline-a127f.img" "$WORK/tar-boot/boot.img"
tar -C "$WORK/tar-boot" -H ustar -cf "$OUT/boot-mainline-a127f.tar" boot.img
cp "$OUT/dtbo-empty.img" "$WORK/tar-dtbo/dtbo.img"
tar -C "$WORK/tar-dtbo" -H ustar -cf "$OUT/dtbo-empty.tar" dtbo.img
cp "$WORK/stock-boot.img" "$WORK/tar-restore/boot.img"
cp "$WORK/dtbo-stock.img" "$WORK/tar-restore/dtbo.img"
tar -C "$WORK/tar-restore" -H ustar -cf "$OUT/restore-stock-odin.tar" boot.img dtbo.img

python3 "$WORK/avbtool.py" make_vbmeta_image --flags 3 --padding_size 4096 --output "$WORK/tar-vbmeta/vbmeta.img"
tar -C "$WORK/tar-vbmeta" -H ustar -cf "$OUT/vbmeta_disabled.tar" vbmeta.img

echo "== Release docs and checksums"
cp "$ROOT/README.md" "$OUT/README.md"
cd "$OUT"
rm -f SHA256SUMS.txt
for f in $(ls -1 | grep -v '^SHA256SUMS.txt$' | sort); do
    sha256sum "$f"
done > SHA256SUMS.txt
cat SHA256SUMS.txt
ls -lh "$OUT"
