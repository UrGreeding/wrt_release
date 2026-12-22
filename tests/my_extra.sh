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
