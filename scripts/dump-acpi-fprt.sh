#!/bin/bash
# dump-acpi-fprt.sh — extract the ACPI description of a SPI fingerprint reader.
#
#   sudo ./dump-acpi-fprt.sh [HID]
#
# Default HID is FTE6600; FTE3600/FTE4800/FTE6900 also work.
# Prints the device block (Device (...) with its _CRS resources) and the GNUM() pin
# encoding, so you can tell GpioInt (interrupt) from GpioIo (reset) ordering
# instead of guessing GPIO indexes.
#
# Read-only: it copies firmware tables to a work dir and decompiles them. Nothing is loaded.

set -u
HID="${1:-FTE6600}"
WORK="${WORK:-$HOME/fp-acpi}"
TABLES=/sys/firmware/acpi/tables

[ "$(id -u)" -eq 0 ] || { echo "需要 root（$TABLES/* 只有 root 可读）" >&2; exit 1; }

mkdir -p "$WORK" && cd "$WORK" || exit 1
for t in "$TABLES"/*; do
    case "$(basename "$t")" in
        DSDT|SSDT*) cp -f "$t" "./$(basename "$t").bin" ;;
    esac
done

if ! command -v iasl >/dev/null; then
    echo "缺少 iasl：Debian/Ubuntu 上 apt-get install -y acpica-tools，Arch 上 pacman -S acpica" >&2
    ls -l "$WORK"/*.bin 2>/dev/null
    exit 2
fi

# DSDT needs the SSDTs as externals; order does not matter.
iasl -e SSDT*.bin -d DSDT.bin >/dev/null 2>&1
for f in SSDT*.bin; do iasl -d "$f" >/dev/null 2>&1; done

echo "=== 哪些表提到 $HID ==="
grep -il "$HID" ./*.dsl || { echo "没找到 $HID（试试别的 HID，或确认传感器是 SPI 型号）"; exit 3; }

for f in $(grep -il "$HID" ./*.dsl); do
    ln=$(grep -n "\"$HID\"" "$f" | head -1 | cut -d: -f1)
    [ -n "${ln:-}" ] || continue
    start=$(head -n "$ln" "$f" | grep -n 'Device (' | tail -1 | cut -d: -f1)
    start=${start:-$ln}
    echo
    echo "=== $f 里 $HID 的设备块（第 $start 行起，80 行）==="
    sed -n "${start},$((start+79))p" "$f"
    echo
    echo "=== 该文件里所有 GNUM() 引脚编码（GNUM(x)=GINF(group,6)+pad；group=(x&0xFF0000)>>16；pad=x&0xFFFF）==="
    grep -nE 'GNUM *\(0x' "$f" | head -20
done

echo
echo "判读：_CRS 里 GpioInt 在前、GpioIo 在后 → gpio index 0 是中断脚、index 1 才是复位脚。"
echo "      驱动若用 devm_gpiod_get_index(dev, NULL, 0, GPIOD_OUT_LOW) 要复位脚，必然拿到中断脚并被拒（-ENOENT/-EIO）。"
