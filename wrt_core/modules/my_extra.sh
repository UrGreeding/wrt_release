#!/usr/bin/env bash
# 自己加的插件（兆能 M2、红米 AX6 共用）：来源、必须拉到的目录、拉完后的修补。
# 放在单独文件里，跟原版对齐时 custom_feed.sh 只多几行挂接，冲突最少。
# 要不要编进固件由 deconfig/common/zn_m2_custom.config、redmi_ax6_custom.config 各自决定，这里只负责把源码拉进 custom_feed。

# Vantage 主题用自己的 fork（米家设备图标、弹窗时背景不动；平时合并原作者 anothaDev 的更新）。
# luci_fixes.sh 的 update_vantage 读这个变量，没设就用原作者的仓库。
VANTAGE_REPO_URL="https://github.com/UrGreeding/luci-theme-vantage.git"

# 来源，格式同 custom_feed.sh：标签|仓库|分支|要拉的目录
my_extra_feed_sources() {
    printf '%s\n' \
        "vernesong/OpenClash|https://github.com/vernesong/OpenClash.git|dev|luci-app-openclash" \
        "laipeng668/luci-app-gecoosac|https://github.com/laipeng668/luci-app-gecoosac.git|main|gecoosac luci-app-gecoosac" \
        "danchexiaoyang/luci-app-onliner|https://github.com/danchexiaoyang/luci-app-onliner.git|main|luci-app-onliner" \
        "brvphoenix/luci-app-wrtbwmon|https://github.com/brvphoenix/luci-app-wrtbwmon.git|master|luci-app-wrtbwmon" \
        "kenzok8/small-package (my)|https://github.com/kenzok8/small-package.git||wrtbwmon luci-app-packet-capture" \
        "sirpdboy/luci-app-timecontrol|https://github.com/sirpdboy/luci-app-timecontrol.git|main|luci-app-timecontrol" \
        "sirpdboy/netspeedtest|https://github.com/sirpdboy/netspeedtest.git|main|luci-app-netspeedtest homebox ookla-speedtest" \
        "4IceG/luci-app-guest-wifi-js|https://github.com/4IceG/luci-app-guest-wifi-js.git|main|luci-app-guest-wifi-js" \
        "linkease/openwrt-app-actions|https://github.com/linkease/openwrt-app-actions.git|main|applications/luci-app-ap-modem"
}

my_extra_required_dirs() {
    printf '%s\n' \
        luci-app-openclash gecoosac luci-app-gecoosac luci-app-onliner \
        luci-app-wrtbwmon wrtbwmon luci-app-packet-capture luci-app-timecontrol \
        luci-app-netspeedtest homebox ookla-speedtest luci-app-guest-wifi-js luci-app-ap-modem
}

# gecoosac 的 Build/Prepare 会复制仓库根目录的 ../LICENSE，只拉包目录时没有这个文件。
fix_gecoosac_license_copy() {
    local makefile_path="$1/Makefile"

    if [ ! -f "$makefile_path" ]; then
        echo "错误：gecoosac Makefile 不存在：$makefile_path" >&2
        return 1
    fi
    if grep -q '\.\./LICENSE' "$makefile_path"; then
        sed -i '/\.\.\/LICENSE/d' "$makefile_path"
        echo "已移除 gecoosac Makefile 对仓库根目录 LICENSE 的引用。"
    fi
}

# guest-wifi-js 依赖 +dnsmasq，固件用的是 dnsmasq-full，两个装在一起会冲突。
fix_guest_wifi_dnsmasq_dep() {
    local makefile_path="$1/Makefile"

    if [ ! -f "$makefile_path" ]; then
        echo "错误：luci-app-guest-wifi-js Makefile 不存在：$makefile_path" >&2
        return 1
    fi
    if grep -qE '^[[:space:]]*LUCI_DEPENDS:=.*\+dnsmasq([[:space:]]|$)' "$makefile_path"; then
        sed -i -E '/^[[:space:]]*LUCI_DEPENDS:=/ s/\+dnsmasq([[:space:]]|$)/+dnsmasq-full\1/' "$makefile_path"
        echo "已把 luci-app-guest-wifi-js 的 dnsmasq 依赖改成 dnsmasq-full。"
    fi
}

# OpenClash 的 INCLUDE_CORE 下载内核那段写在 Build/Compile 里，OpenWrt 会把它展开两次，
# 作者写的 $$CORE_ARCH 第一次变成 $CORE_ARCH、第二次 $C 被吃掉成了 ORE_ARCH，下载地址 404。
# 改成 $$$$CORE_ARCH（已经是 $$$$ 的不动，作者修了以后这里自动不起作用）。
fix_openclash_core_arch() {
    local makefile_path="$1/Makefile"

    if [ ! -f "$makefile_path" ]; then
        echo "错误：luci-app-openclash Makefile 不存在：$makefile_path" >&2
        return 1
    fi
    if grep -qE '(^|[^$])\$\$CORE_ARCH' "$makefile_path"; then
        sed -i -E 's/(^|[^$])\$\$CORE_ARCH/\1$$$$CORE_ARCH/g' "$makefile_path"
        echo "已修正 OpenClash Makefile 里内核架构变量的转义（\$\$CORE_ARCH → \$\$\$\$CORE_ARCH）。"
    fi
}

# netspeedtest 依赖 python3-pkg-resources、python3-email。新版 packages 里两个都没了：
# pkg_resources 随 setuptools 移除（它的脚本也没用到），python3-email 并进了 python3-urllib（它本来就依赖）。
# 依赖不存在时 opkg 装不上，整个固件打包失败；所以只去掉 packages 里找不到的那几个，旧版源码不受影响。
fix_netspeedtest_python_deps() {
    local makefile_path="$1/Makefile"
    local packages_dir="${2:-feeds/packages}"
    local dep

    if [ ! -f "$makefile_path" ]; then
        echo "错误：luci-app-netspeedtest Makefile 不存在：$makefile_path" >&2
        return 1
    fi
    if [ ! -d "$packages_dir" ]; then
        echo "错误：找不到 packages 源码目录：$packages_dir" >&2
        return 1
    fi
    for dep in python3-pkg-resources python3-email; do
        grep -qE "\+${dep}([[:space:]\\]|$)" "$makefile_path" || continue
        grep -rqsE "^define Package/${dep}([/[:space:]]|$)" "$packages_dir" && continue
        sed -i -E "s/[[:space:]]*\+${dep}([[:space:]\\]|$)/\1/" "$makefile_path"
        echo "已去掉 luci-app-netspeedtest 对 ${dep} 的依赖（packages 里没有这个包）。"
    done
}

# 访问光猫（iStore 的 luci-app-ap-modem）在仓库的 applications/ 下，拉下来后挪到 feed 顶层，
# 和其他插件一样一层目录。已经在顶层的（重复修补）不动。
flatten_ap_modem_dir() {
    local custom_feed_dir="$1"
    local nested="$custom_feed_dir/applications/luci-app-ap-modem"
    local target="$custom_feed_dir/luci-app-ap-modem"

    if [ -d "$nested" ]; then
        rm -rf "$target" && mv "$nested" "$target" || {
            echo "错误：无法把 luci-app-ap-modem 挪到 $target" >&2
            return 1
        }
        rmdir "$custom_feed_dir/applications" 2>/dev/null || true
        echo "已把 luci-app-ap-modem 挪到 feed 顶层。"
    fi
    if [ ! -f "$target/Makefile" ]; then
        echo "错误：luci-app-ap-modem Makefile 不存在：$target/Makefile" >&2
        return 1
    fi
}

# 在线设备（luci-app-onliner）：IP 一栏原来把 IPv4、IPv6 全叠在一起，一台手机常有两三个很长的 IPv6，
# 手机上把表格撑出屏幕。改成只显示 IPv4，IPv6 收进可以点开的“IPv6 (n)”；页面每 5 秒重画一次表格，
# 点开的那几台重画后还是点开的。表头“IPv4地址”改成“IP地址”。
fix_onliner_ipv6() {
    local f="$1/luasrc/view/onliner/onliner.htm"
    [[ -f "$f" ]] || { echo "错误：onliner 页面不存在：$f" >&2; return 1; }
    grep -q 'onliner-v6' "$f" && return 0
    if ! grep -q 'info.onlines\[i\].ipaddr.split("/").join("<br>");' "$f" || ! grep -q '/\* clear all rows \*/' "$f" || ! grep -q '<%:IPv4地址%>' "$f"; then
        echo "错误：onliner 页面和预期的不一样，没法改 IPv6 的显示：$f" >&2
        return 1
    fi
    sed -i \
        -e 's#/\* clear all rows \*/#var open6 = {};\n\t\t\t\tArray.prototype.forEach.call(ls.querySelectorAll("details.onliner-v6[open]"), function(d) { open6[d.getAttribute("data-mac")] = true; });\n\t\t\t\t/* clear all rows */#' \
        -e 's#tr.insertCell(-1).innerHTML = info.onlines\[i\].ipaddr.split("/").join("<br>");#var mac = info.onlines[i].macaddr, ips = info.onlines[i].ipaddr.split("/"), v4 = [], v6 = [];\n\t\t\t\t\tfor (var k = 0; k < ips.length; k++) (ips[k].indexOf(":") < 0 ? v4 : v6).push(ips[k]);\n\t\t\t\t\ttr.insertCell(-1).innerHTML = (v4.join("<br>") || "-") + (v6.length ? "<details class=onliner-v6 data-mac=" + mac + (open6[mac] ? " open" : "") + "><summary>IPv6 (" + v6.length + ")</summary>" + v6.join("<br>") + "</details>" : "");#' \
        -e 's#<%:IPv4地址%>#<%:IP地址%>#' "$f"
    grep -q 'onliner-v6' "$f" && grep -q '<%:IP地址%>' "$f" || { echo "错误：onliner 的 IPv6 修补没改上：$f" >&2; return 1; }
    echo "已把在线设备页的 IPv6 收起来。"
}

# 刷机后第一次开机：把真正的编译时间写进系统信息（OPENWRT_BUILD_DATE，后台和 Vantage 显示的“编译日期”），
# 再把软件包清单的时间改成现在。OpenWrt 编出来的文件时间都是源码最后一次提交的时间，同一份源码哪天编都一样，
# 而 LuCI 给界面文件加的版本号（luci.js?v=…）就是“LuCI 版本 + 软件包清单的时间”，不改的话刷了新固件浏览器还用旧的缓存；
# Vantage 主题模板里的 vantage.css?v=主题版本 也一样，接上编译时间。
# uci-defaults 每次刷机后跑一次，跑完自己删掉。
add_build_stamp() {
    local build_dir="$1" epoch="${2:-$(date +%s)}"
    [[ -d "$build_dir/package/base-files/files" ]] || { echo "add_build_stamp: 找不到 $build_dir/package/base-files/files" >&2; return 1; }
    [[ "$epoch" =~ ^[0-9]+$ ]] || { echo "add_build_stamp: 编译时间不对：$epoch" >&2; return 1; }
    local f="$build_dir/package/base-files/files/etc/uci-defaults/995_build_stamp"
    mkdir -p "$(dirname "$f")"
    cat >"$f" <<STAMP
#!/bin/sh
# 由 wrt_core/modules/my_extra.sh 生成：编译时间 $(TZ=UTC-8 date -d "@$epoch" '+%Y-%m-%d %H:%M' 2>/dev/null || echo "$epoch")（北京时间）
sed -i 's/^OPENWRT_BUILD_DATE=.*/OPENWRT_BUILD_DATE="$epoch"/' /usr/lib/os-release
for db in /usr/lib/opkg/status /lib/apk/db/installed; do
	[ -f "\$db" ] && touch "\$db"
done
# Vantage 主题自己的样式和脚本带的是主题版本号（vantage.css?v=1.4.1），版本没变浏览器就一直用旧缓存：接上编译时间。
# 固件里的模板可能已经被预编译成 ucode 字节码（文件头 0x1b = ESC），busybox sed 按行重写会把这种二进制改坏，
# 刷完机 LuCI 直接报 “Unable to compile … as ucode template”（2026-12-29 的 M2 不带 Wi-Fi 版就是这么崩的）：字节码一律跳过。
for t in /usr/share/ucode/luci/template/themes/vantage/*.ut; do
	[ -f "\$t" ] || continue
	[ "\$(head -c 1 "\$t" | od -An -tx1 | tr -d ' \n')" = "1b" ] && continue
	grep -q '\.\(css\|js\)?v=[0-9]' "\$t" || continue
	sed -i -E 's/(\.(css|js)\?v=[0-9][0-9A-Za-z.]*)(-[0-9]+)?"/\1-$epoch"/g' "\$t"
done
exit 0
STAMP
    chmod 0544 "$f"
}

# M2 不带 Wi-Fi 的版本（机型 ini 里 NO_WIFI=1）：改用源码自带的 ipq6018-nowifi.dtsi，
# 给无线芯片留的内存从 64MB 减到 8MB。源码作者自己的不带 Wi-Fi 版也是这样改的。USB 在 ipq6018-common.dtsi，不受影响。
use_nowifi_memory() {
    local dts_root="$1/target/linux/qualcommax" board nowifi
    [ "${NO_WIFI:-}" = 1 ] || return 0
    board="$dts_root/dts/ipq6000-cmiot.dtsi"
    nowifi=$(find "$dts_root" -name ipq6018-nowifi.dtsi 2>/dev/null | head -n 1)
    if [ -z "$nowifi" ] || ! grep -q '&q6_region' "$nowifi"; then
        echo "错误：源码里没有不带 Wi-Fi 的内存定义 ipq6018-nowifi.dtsi" >&2
        return 1
    fi
    grep -q '^#include "ipq6018-nowifi.dtsi"' "$board" 2>/dev/null && return 0
    if ! grep -q '^#include "ipq6018.dtsi"' "$board" 2>/dev/null; then
        echo "错误：M2 的硬件定义和预期不一样，没法改成不带 Wi-Fi：$board" >&2
        return 1
    fi
    sed -i 's/^#include "ipq6018\.dtsi"/#include "ipq6018-nowifi.dtsi"/' "$board" &&
        echo "已改成不带 Wi-Fi 的内存布局（少占 56MB）。"
}

my_extra_fix_packages() {
    local custom_feed_dir="$1"
    flatten_ap_modem_dir "$custom_feed_dir" &&
        fix_gecoosac_license_copy "$custom_feed_dir/gecoosac" &&
        fix_guest_wifi_dnsmasq_dep "$custom_feed_dir/luci-app-guest-wifi-js" &&
        fix_openclash_core_arch "$custom_feed_dir/luci-app-openclash" &&
        fix_netspeedtest_python_deps "$custom_feed_dir/luci-app-netspeedtest" &&
        fix_onliner_ipv6 "$custom_feed_dir/luci-app-onliner" &&
        use_nowifi_memory "${BUILD_DIR:?}" &&
        add_build_stamp "${BUILD_DIR:?}"
}
