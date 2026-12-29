#!/usr/bin/env bash
# M2 不带 Wi-Fi 的版本：只少无线，其余和带 Wi-Fi 的一样；两版都有 USB。
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
CFG="$ROOT/wrt_core/deconfig"

# 最后一次写的算数，得出每个包的最终设置
final() {
    local dev=$1 frag; local -a frags
    IFS=, read -r -a frags < <(sed -n 's/\r$//; s/^CONFIG_FRAGMENTS=//p' "$ROOT/wrt_core/compilecfg/$dev.ini")
    { cat "$CFG/$dev.config"; echo; cat "$CFG/common/compile_base.config"; for frag in "${frags[@]}"; do echo; cat "$CFG/common/$frag.config"; done; } |
        sed 's/\r$//' | awk -F= '/^CONFIG_PACKAGE_/ { v[$1]=$2 } END { for (k in v) if (v[k] != "n") print k "=" v[k] }' | sort
}
final zn_m2_immwrt >"$WORK/wifi"; final zn_m2_nowifi_immwrt >"$WORK/nowifi"
[ -z "$(comm -13 "$WORK/wifi" "$WORK/nowifi")" ] || fail "不带 Wi-Fi 的版本多了东西"
lost=$(comm -23 "$WORK/wifi" "$WORK/nowifi" | grep -vE 'ath11k|wifi|80211' || true)
[ -z "$lost" ] || fail "不带 Wi-Fi 的版本少了和无线无关的：$lost"
for v in wifi nowifi; do
    for pkg in kmod-usb-storage kmod-usb-storage-uas kmod-usb2 kmod-fs-ext4 kmod-fs-exfat block-mount zram-swap; do
        grep -qx "CONFIG_PACKAGE_$pkg=y" "$WORK/$v" || fail "$v 版少了 $pkg"
    done
done
grep -qx 'CONFIG_PACKAGE_zram-swap=y' "$CFG/common/redmi_ax6_custom.config" || fail "AX6 没加 zram"
echo "PASS: 不带 Wi-Fi 的版本只少无线，两版都有 USB 和 zram"

source "$ROOT/wrt_core/modules/my_extra.sh"
D="$WORK/src/target/linux/qualcommax"; mkdir -p "$D/dts" "$D/files/qcom"
new_board() { printf '#include "ipq6018.dtsi"\n#include "ipq6018-ess.dtsi"\n#include "ipq6018-common.dtsi"\n' >"$D/dts/ipq6000-cmiot.dtsi"; }
new_board; printf '#include "ipq6018.dtsi"\n&q6_region {\n};\n' >"$D/files/qcom/ipq6018-nowifi.dtsi"
cp "$D/dts/ipq6000-cmiot.dtsi" "$WORK/before"
NO_WIFI='' use_nowifi_memory "$WORK/src"; cmp -s "$WORK/before" "$D/dts/ipq6000-cmiot.dtsi" || fail "带 Wi-Fi 的版本也被改了"
NO_WIFI=1 use_nowifi_memory "$WORK/src" >/dev/null; NO_WIFI=1 use_nowifi_memory "$WORK/src" >/dev/null
[ "$(grep -c nowifi "$D/dts/ipq6000-cmiot.dtsi")" = 1 ] && grep -q '^#include "ipq6018-common.dtsi"' "$D/dts/ipq6000-cmiot.dtsi" || fail "内存布局没改对"
grep -q '^#include "ipq6018.dtsi"' "$D/files/qcom/ipq6018-nowifi.dtsi" || fail "nowifi 定义自己被改了"
echo '#include "other.dtsi"' >"$D/dts/ipq6000-cmiot.dtsi"
if NO_WIFI=1 use_nowifi_memory "$WORK/src" 2>/dev/null; then fail "硬件定义变了应该报错"; fi
new_board; rm "$D/files/qcom/ipq6018-nowifi.dtsi"
if NO_WIFI=1 use_nowifi_memory "$WORK/src" 2>/dev/null; then fail "源码没有 nowifi 定义应该报错"; fi
grep -q 'NO_WIFI=$(read_ini_by_key "NO_WIFI")' "$ROOT/build.sh" || fail "build.sh 没把 NO_WIFI 传下去"
echo "PASS: 只有不带 Wi-Fi 的版本改内存布局，重复改不出错，源码变了会报错"

check="$ROOT/wrt_core/ci/check_m2_firmware.sh"
mk() { rm -rf "$WORK/fw"; mkdir "$WORK/fw"; touch "$WORK/fw/x-zn_m2-squashfs-sysupgrade.bin"
    printf '%s - 1\n' kmod-usb3 kmod-usb-dwc3 kmod-usb-dwc3-qcom kmod-usb-storage kmod-usb-storage-uas kmod-fs-ext4 kmod-fs-exfat kmod-fs-vfat block-mount zram-swap iwinfo "$@" >"$WORK/fw/x-zn_m2.manifest"; }
mk; bash "$check" zn_m2_nowifi_immwrt "$WORK/fw" >/dev/null || fail "正常的不带 Wi-Fi 固件没通过"
[ -f "$WORK/fw/x-zn_m2-nowifi-squashfs-sysupgrade.bin" ] && [ -f "$WORK/fw/x-zn_m2-nowifi.manifest" ] || fail "文件名没标 nowifi"
mk kmod-ath11k; if bash "$check" zn_m2_nowifi_immwrt "$WORK/fw" 2>/dev/null; then fail "混进无线驱动没报错"; fi
mk kmod-ath11k; bash "$check" zn_m2_immwrt "$WORK/fw" >/dev/null || fail "正常的带 Wi-Fi 固件没通过"
[ -f "$WORK/fw/x-zn_m2-squashfs-sysupgrade.bin" ] || fail "带 Wi-Fi 的文件名不该改"
sed -i '/^kmod-usb-storage /d' "$WORK/fw/x-zn_m2.manifest"
if bash "$check" zn_m2_immwrt "$WORK/fw" 2>/dev/null; then fail "少了 USB 没报错"; fi
echo "PASS: 编完会检查 USB 和无线，文件名标清楚"

# 定时和默认：三个版本一起编；菜单里每一项都有对应的机型
wf="$(dirname "$0")/../.github/workflows/router_firmware.yml"
pick=$(sed -n '/case "\$TARGET" in/,/esac/p' "$wf" | tr -d '\r'); [ -n "$pick" ] || fail "没找到选机型的那段"
models_of() { TARGET=$1 bash -c "$pick"$'\n''echo "$models"'; }
def=$(sed -n "s/.*inputs.target || '\([^']*\)'.*/\1/p" "$wf")
all='["zn_m2_immwrt","zn_m2_nowifi_immwrt","redmi_ax6_libwrt"]'
[ "$(models_of "$def")" = "$all" ] || fail "定时编译不是三个一起：$(models_of "$def")"
tr -d '\r' <"$wf" | grep -q "^ *default: $def$" && tr -d '\r' <"$wf" | grep -q "^ *- $def$" || fail "手动的默认选项和定时不一致"
[ "$(models_of '只编 M2')" = '["zn_m2_immwrt"]' ] && [ "$(models_of '只编 M2（不带 Wi-Fi）')" = '["zn_m2_nowifi_immwrt"]' ] &&
	[ "$(models_of '只编 AX6')" = '["redmi_ax6_libwrt"]' ] || fail "单独编的选项不对"
echo "PASS: 定时和默认三个版本一起编，单独编的选项也对"
