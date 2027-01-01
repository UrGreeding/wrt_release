#!/usr/bin/env bash
# 自加插件修补（wrt_core/modules/my_extra.sh）的离线测试。
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
MAKE_BIN=${MAKE_BIN:-make}

# shellcheck source=../wrt_core/modules/my_extra.sh
source "$ROOT/wrt_core/modules/my_extra.sh"

# OpenClash INCLUDE_CORE：Build/Compile 会被展开两次，内核下载地址里必须是真正的架构名。
oc_dir="$WORK/luci-app-openclash"
mkdir -p "$oc_dir"
cp "$ROOT/tests/fixtures/openclash.Makefile" "$oc_dir/Makefile"

fix_openclash_core_arch "$oc_dir" >/dev/null
url_line=$(grep -E 'clash-.*CORE_ARCH\.tar\.gz' "$oc_dir/Makefile" | sed -E 's/[[:space:]]*&&[[:space:]]*\\$//')
[[ -n "$url_line" ]] || { echo "FAIL: OpenClash Makefile 里找不到内核下载地址" >&2; exit 1; }

# 照 OpenWrt package.mk 的写法：Build/Compile 放进一个 define 里再 eval，等于展开两次。
cat >"$WORK/expand.mk" <<MK
define Build/Compile
	CORE_ARCH="linux-arm64"; echo $url_line
endef
define Build/DefaultTargets
built:
	\$(Build/Compile)
endef
\$(eval \$(Build/DefaultTargets))
MK
expand_mk="$WORK/expand.mk"
# Windows 上 Git Bash 和 MSYS2 的 /tmp 不是同一个地方，换成盘符路径给 make。
command -v cygpath >/dev/null 2>&1 && expand_mk=$(cygpath -m "$expand_mk")
got=$("$MAKE_BIN" -s -f "$expand_mk" built)
expected="https://raw.githubusercontent.com/vernesong/OpenClash/core/master/meta/clash-linux-arm64.tar.gz"
if [[ "$got" != "$expected" ]]; then
    echo "FAIL: OpenClash 内核下载地址展开成了 $got" >&2
    exit 1
fi

before=$(cat "$oc_dir/Makefile")
fix_openclash_core_arch "$oc_dir" >/dev/null
[[ "$(cat "$oc_dir/Makefile")" == "$before" ]] || { echo "FAIL: 重复修补改动了 Makefile" >&2; exit 1; }
echo "PASS: OpenClash INCLUDE_CORE 内核下载地址经两次展开后是 clash-linux-arm64，重复修补不再改动"

# netspeedtest：packages 里没有的 Python 依赖要去掉，有的不动。
ns_dir="$WORK/luci-app-netspeedtest"
new_pkgs="$WORK/packages-new"   # 新版：pkg-resources 没了，email 并进 urllib
old_pkgs="$WORK/packages-old"   # 旧版：两个都有
mkdir -p "$ns_dir" "$new_pkgs/lang/python/python3/files" "$old_pkgs/lang/python/python3/files" "$old_pkgs/lang/python/python-setuptools"
printf 'define Package/python3-urllib\nendef\n' >"$new_pkgs/lang/python/python3/files/python3-package-urllib.mk"
printf 'define Package/python3-email\nendef\n' >"$old_pkgs/lang/python/python3/files/python3-package-email.mk"
printf 'define Package/python3-pkg-resources\n$(call Package/python-setuptools/Default)\nendef\n' >"$old_pkgs/lang/python/python-setuptools/Makefile"

deps_of() { sed -n '/^LUCI_DEPENDS:=/,/^LUCI_PKGARCH/p' "$1/Makefile"; }

cp "$ROOT/tests/fixtures/netspeedtest.Makefile" "$ns_dir/Makefile"
fix_netspeedtest_python_deps "$ns_dir" "$new_pkgs" >/dev/null
deps=$(deps_of "$ns_dir")
for gone in python3-pkg-resources python3-email; do
    grep -q "+$gone" <<<"$deps" && { echo "FAIL: 新版 packages 下 netspeedtest 还依赖 $gone" >&2; exit 1; }
done
for kept in python3-light python3-xml python3-urllib python3-codecs python3-openssl jq ookla-speedtest homebox; do
    grep -q "+$kept" <<<"$deps" || { echo "FAIL: netspeedtest 的依赖 $kept 被误删" >&2; exit 1; }
done
grep -q 'iperf3-ssl),+iperf3-ssl,+iperf3)' <<<"$deps" || { echo "FAIL: iperf3 那段依赖被改坏" >&2; exit 1; }
before=$(cat "$ns_dir/Makefile")
fix_netspeedtest_python_deps "$ns_dir" "$new_pkgs" >/dev/null
[[ "$(cat "$ns_dir/Makefile")" == "$before" ]] || { echo "FAIL: 重复修补改动了 netspeedtest Makefile" >&2; exit 1; }

cp "$ROOT/tests/fixtures/netspeedtest.Makefile" "$ns_dir/Makefile"
fix_netspeedtest_python_deps "$ns_dir" "$old_pkgs" >/dev/null
cmp -s "$ROOT/tests/fixtures/netspeedtest.Makefile" "$ns_dir/Makefile" || { echo "FAIL: 旧版 packages 里依赖都在，netspeedtest Makefile 不该改" >&2; exit 1; }
echo "PASS: netspeedtest 只去掉 packages 里没有的 Python 依赖，其余依赖和旧版源码不受影响"

# 访问光猫插件在仓库 applications/ 下，要挪到 feed 顶层；重复修补不出错。
feed="$WORK/feed"
mkdir -p "$feed/applications/luci-app-ap-modem/root"
echo 'include $(TOPDIR)/feeds/luci/luci.mk' >"$feed/applications/luci-app-ap-modem/Makefile"
flatten_ap_modem_dir "$feed" >/dev/null
[[ -f "$feed/luci-app-ap-modem/Makefile" && -d "$feed/luci-app-ap-modem/root" ]] || { echo "FAIL: luci-app-ap-modem 没挪到 feed 顶层" >&2; exit 1; }
[[ ! -e "$feed/applications" ]] || { echo "FAIL: 空的 applications 目录没删" >&2; exit 1; }
flatten_ap_modem_dir "$feed" >/dev/null || { echo "FAIL: 重复修补 luci-app-ap-modem 出错" >&2; exit 1; }
rm -rf "$feed/luci-app-ap-modem"
if flatten_ap_modem_dir "$feed" 2>/dev/null; then echo "FAIL: luci-app-ap-modem 不存在时应该报错" >&2; exit 1; fi
echo "PASS: luci-app-ap-modem 挪到 feed 顶层，重复修补不出错，缺失时报错"

# 编译时间：刷机后第一次开机写进系统信息，并刷新软件包清单的时间（浏览器才会换新界面文件）。
bd="$WORK/build"
mkdir -p "$bd/package/base-files/files" "$WORK/root/usr/lib/opkg"
add_build_stamp "$bd" 1797950000 >/dev/null
stamp="$bd/package/base-files/files/etc/uci-defaults/995_build_stamp"
[[ -f "$stamp" ]] || { echo "FAIL: 没生成 995_build_stamp" >&2; exit 1; }
printf 'NAME="LibWrt"\nOPENWRT_BUILD_DATE="1797347403"\nOPENWRT_ARCH="aarch64"\n' >"$WORK/root/usr/lib/os-release"
echo 'Package: x' >"$WORK/root/usr/lib/opkg/status"
vt="$WORK/root/usr/share/ucode/luci/template/themes/vantage"; mkdir -p "$vt"
printf '<link rel="stylesheet" href="{{ media }}/vantage.css?v=1.4.1">\n<script src="{{ resource }}/menu-vantage.js?v=1.4.1"></script>\n' >"$vt/header.ut"
printf '<link rel="stylesheet" href="{{ media }}/vantage.css?v=1.4.1-1700000000">\n' >"$vt/sysauth.ut"
touch -d '2026-12-15 15:10:03' "$WORK/root/usr/lib/opkg/status"
# 在一个假的根目录里跑：把脚本里的绝对路径换成假根目录下的
sed "s#/usr/lib/#$WORK/root/usr/lib/#g; s#/lib/apk/#$WORK/root/lib/apk/#g; s#/usr/share/ucode/#$WORK/root/usr/share/ucode/#g" "$stamp" >"$WORK/stamp.sh"
sh "$WORK/stamp.sh" || { echo "FAIL: 995_build_stamp 运行出错" >&2; exit 1; }
grep -qx 'OPENWRT_BUILD_DATE="1797950000"' "$WORK/root/usr/lib/os-release" || { echo "FAIL: 编译时间没写进 os-release" >&2; exit 1; }
grep -qx 'OPENWRT_ARCH="aarch64"' "$WORK/root/usr/lib/os-release" || { echo "FAIL: os-release 其他内容被改了" >&2; exit 1; }
age=$(( $(date +%s) - $(date -r "$WORK/root/usr/lib/opkg/status" +%s) ))
(( age >= 0 && age < 60 )) || { echo "FAIL: 软件包清单的时间没刷新" >&2; exit 1; }
grep -q 'vantage.css?v=1.4.1-1797950000"' "$vt/header.ut" && grep -q 'menu-vantage.js?v=1.4.1-1797950000"' "$vt/header.ut" || { echo "FAIL: 主题样式的版本号没接上编译时间" >&2; cat "$vt/header.ut" >&2; exit 1; }
grep -qx '<link rel="stylesheet" href="{{ media }}/vantage.css?v=1.4.1-1797950000">' "$vt/sysauth.ut" || { echo "FAIL: 已有的编译时间没换成新的" >&2; cat "$vt/sysauth.ut" >&2; exit 1; }
[[ ! -e "$WORK/root/lib/apk/db/installed" ]] || { echo "FAIL: 没有 apk 的固件上不该新建 apk 清单" >&2; exit 1; }

# 预编译过的主题模板是 ucode 字节码（头一个字节 0x1b），busybox sed 按行重写会把二进制改坏，
# 刷完机 LuCI 报 “Unable to compile … as ucode template”：这种文件必须一个字节都不动。
printf '\033ucb\002\000\000\000<link href="vantage.css?v=1.4.1">\000\000' >"$vt/footer.ut"
cp "$vt/footer.ut" "$WORK/footer.ut.orig"
sh "$WORK/stamp.sh" || { echo "FAIL: 995_build_stamp 处理字节码模板时出错" >&2; exit 1; }
cmp -s "$WORK/footer.ut.orig" "$vt/footer.ut" || { echo "FAIL: 预编译成字节码的主题模板被 sed 改坏了" >&2; exit 1; }

if add_build_stamp "$WORK/nowhere" 1 2>/dev/null; then echo "FAIL: 编译目录不对时应该报错" >&2; exit 1; fi
echo "PASS: 编译时间写进 os-release，软件包清单时间刷新，主题样式版本号接上编译时间，字节码模板不碰，没有 apk 时不乱建文件"

# 在线设备：IPv6 收进“IPv6 (n)”，点开的重画后还开着，表头改成“IP地址”；改完的脚本语法没坏。
onl="$WORK/onliner/luasrc/view/onliner"
mkdir -p "$onl"
cat >"$onl/onliner.htm" <<'HTM'
<script type="text/javascript">//<![CDATA[
	XHR.poll(5, '<%=REQUEST_URI%>', { status: 1 },
		function(x, info)
		{
			var ls = document.getElementById('online_status_table');
			if (ls)
			{
				/* clear all rows */
				while( ls.rows.length > 1 )
					ls.rows[0].parentNode.deleteRow(1);

				for( var i = 0; i < info.onlines.length; i++ )
				{
					var tr = ls.rows[0].parentNode.insertRow(-1);
					tr.insertCell(-1).innerHTML = info.onlines[i].hostname ? info.onlines[i].hostname : '?';
					tr.insertCell(-1).innerHTML = info.onlines[i].ipaddr.split("/").join("<br>");
					tr.insertCell(-1).innerHTML = info.onlines[i].macaddr;
				}
			}
		}
	);
//]]></script>
<th class="cbi-section-table-cell"><%:IPv4地址%></th>
HTM
fix_onliner_ipv6 "$WORK/onliner" >/dev/null || { echo "FAIL: onliner 修补出错" >&2; exit 1; }
f="$onl/onliner.htm"
grep -q 'details class=onliner-v6' "$f" && grep -q 'open6\[mac\]' "$f" && grep -q '<%:IP地址%>' "$f" && ! grep -q 'IPv4地址' "$f" ||
    { echo "FAIL: onliner 没改成 IPv6 收起 / 表头没改" >&2; exit 1; }
cp "$f" "$WORK/onliner-once.htm"
fix_onliner_ipv6 "$WORK/onliner" >/dev/null && cmp -s "$f" "$WORK/onliner-once.htm" || { echo "FAIL: 重复修补 onliner 改了第二次" >&2; exit 1; }
if command -v node >/dev/null; then
    sed -n '/CDATA\[/,/\]\]>/p' "$f" | sed '1d;$d; s#<%=REQUEST_URI%>##' >"$WORK/onliner.js"
    node --check "$WORK/onliner.js" || { echo "FAIL: 改完的 onliner 脚本语法坏了" >&2; exit 1; }
fi
echo 'something else' >"$f"
if fix_onliner_ipv6 "$WORK/onliner" 2>/dev/null; then echo "FAIL: onliner 页面和预期不一样时应该报错" >&2; exit 1; fi
echo "PASS: 在线设备的 IPv6 收起来，点开的重画后还开着，重复修补不出错，页面变了会报错"
