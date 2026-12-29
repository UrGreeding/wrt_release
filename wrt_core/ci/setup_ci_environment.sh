#!/usr/bin/env bash
set -euo pipefail

source /etc/os-release
if [[ ${ID:-} != ubuntu || ${VERSION_CODENAME:-} != noble || $(dpkg --print-architecture) != amd64 ]]; then
    echo "CI build setup requires Ubuntu 24.04 (amd64)." >&2
    exit 1
fi

export DEBIAN_FRONTEND=noninteractive
source "$(dirname "${BASH_SOURCE[0]}")/apt_retry.sh"
printf 'APT::Install-Recommends "false";\n' > /etc/apt/apt.conf.d/99-wrt-ci

if ! command -v curl >/dev/null || ! dpkg-query -W -f='${Status}' ca-certificates 2>/dev/null | grep -q 'install ok installed'; then
    apt-get update -y
    apt-get install -y ca-certificates curl
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

curl -fsSL --connect-timeout 10 --max-time 60 --retry 2 \
    https://build-scripts.immortalwrt.org/init_build_environment.sh \
    -o "$tmp/init.sh"

sed -i -E '/^[[:blank:]]*apt full-upgrade -y /d' "$tmp/init.sh"
# 上游脚本里的下载不带重试，GitHub 偶尔返回 503 就整个失败（12-26 定时编译 M2）；
# 给真正下载文件的 curl（-fsL / -fLO）加上重试，连通性探测的不动。
# 连不上（退出码 7）默认不算可重试的错，要 --retry-all-errors（12-28 AX6 连不上 apt.llvm.org）。
sed -i -E 's/\<curl (-fsL|-fLO) /curl \1 --retry 8 --retry-delay 10 --retry-all-errors --connect-timeout 20 /' "$tmp/init.sh"

TMPDIR="$tmp" bash -e "$tmp/init.sh"
apt-get install -y dos2unix libfuse-dev
if ! command -v rustup >/dev/null 2>&1; then
    if ! apt-get install -y rustup; then
        echo "Warning: rustup could not be installed; Rust host source-build fallback will be used." >&2
    fi
fi

for tool in gcc g++ clang llvm-config llc llvm-strip go node yarn gh ccache upx padjffs2 po2lmo; do
    command -v "$tool" >/dev/null || { echo "Missing WRT build tool: $tool" >&2; exit 1; }
done
if command -v rustup >/dev/null 2>&1 && rustup --version; then
    :
else
    echo "Warning: rustup is unavailable; Rust host source-build fallback will be used." >&2
fi
llvm-config --version
apt-get clean
