#!/usr/bin/env bash
# 编完检查 M2 的固件清单：两个版本都要有 USB；不带 Wi-Fi 的版本不能有无线驱动，并把文件名标上 nowifi。
# 用法：check_m2_firmware.sh <机型> <固件目录>
set -euo pipefail
model=$1 dir=$2
shopt -s nullglob
manifests=("$dir"/*.manifest)
[ ${#manifests[@]} = 1 ] || { echo "错误：固件清单应该正好 1 个，实际 ${#manifests[@]} 个" >&2; exit 1; }
manifest=${manifests[0]}
has() { grep -q "^$1 - " "$manifest"; }

bad=0
for pkg in kmod-usb3 kmod-usb-dwc3 kmod-usb-dwc3-qcom kmod-usb-storage kmod-usb-storage-uas kmod-fs-ext4 kmod-fs-exfat kmod-fs-vfat block-mount zram-swap; do
    has "$pkg" || { echo "错误：固件里少了 $pkg" >&2; bad=1; }
done
wifi=$(grep -E '^(kmod-(ath|cfg80211|mac80211|nss-wifi)|ath11k|ipq-wifi|wpad|hostapd|iw |wifi-scripts|wireless-regdb)' "$manifest" || true)
if [[ $model == *nowifi* ]]; then
    [ -z "$wifi" ] || { printf '错误：不带 Wi-Fi 的版本里还有无线的包：\n%s\n' "$wifi" >&2; bad=1; }
else
    [ -n "$wifi" ] || { echo "错误：带 Wi-Fi 的版本里没有无线驱动" >&2; bad=1; }
fi
[ "$bad" = 0 ] || exit 1

if [[ $model == *nowifi* ]]; then
    for f in "$dir"/*-zn_m2-* "$dir"/*-zn_m2.*; do
        name=${f##*/}
        mv "$f" "$dir/${name/-zn_m2/-zn_m2-nowifi}"
    done
fi
echo "M2 固件检查通过：$model"
