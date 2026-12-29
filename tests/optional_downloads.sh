#!/usr/bin/env bash
# 用不到的软件、临时连不上的网站不能拖垮编译：PassWall 补丁按机型跳过，装工具时连不上会重试。
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

source "$ROOT/wrt_core/modules/config.sh"
source "$ROOT/wrt_core/modules/passwall_fixes.sh"
BASE_CONFIG_FILE="$WORK/base.config"; CONFIG_FILE="$WORK/dev.config"; CONFIG_FRAGMENT_DIR="$WORK"
echo 'CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Haproxy=y' >"$BASE_CONFIG_FILE"
: >"$CONFIG_FILE"
printf 'CONFIG_PACKAGE_luci-app-passwall=y\n' >"$WORK/on.config"
printf 'CONFIG_PACKAGE_luci-app-passwall=n\n' >"$WORK/off.config"
printf '# CONFIG_PACKAGE_luci-app-passwall is not set\n' >"$WORK/unset.config"
selected() { EFFECTIVE_CONFIG_FRAGMENTS=("$@"); config_selects_package luci-app-passwall; }
selected && fail "没写 PassWall 却算选中（把 INCLUDE_ 选项当成它了）"
selected on || fail "写了 =y 却算没选"
selected on off && fail "后面写了 =n 还算选中"
selected on unset && fail "后面写了 is not set 还算选中"
selected off on || fail "最后写了 =y 却算没选"

# 真实机型：M2、AX6 不装，proxy 片段里装
BASE_CONFIG_FILE="$ROOT/wrt_core/deconfig/common/compile_base.config"; CONFIG_FRAGMENT_DIR="$ROOT/wrt_core/deconfig/common"
for dev in zn_m2_immwrt redmi_ax6_libwrt; do
    CONFIG_FILE="$ROOT/wrt_core/deconfig/$dev.config"
    IFS=, read -r -a frags < <(sed -n 's/\r$//; s/^CONFIG_FRAGMENTS=//p' "$ROOT/wrt_core/compilecfg/$dev.ini")
    selected "${frags[@]}" && fail "$dev 不该装 PassWall"
    selected "${frags[@]}" proxy || fail "$dev 加上 proxy 片段应该装 PassWall"
done
echo "PASS: 按合并后的配置判断有没有装 PassWall"

# 没装：源码不存在、补丁对不上都不影响；装了：照旧报错
get_custom_feed_worktree_dir() { echo "$WORK/feed"; }
BASE_PATH="$ROOT/wrt_core"
PASSWALL_SELECTED=0 apply_passwall_fixes >/dev/null 2>&1 || fail "没装 PassWall 时补丁失败还会中断编译"
if (PASSWALL_SELECTED=1; apply_passwall_fixes) >/dev/null 2>&1; then fail "装了 PassWall，补丁打不上却没报错"; fi
if (unset PASSWALL_SELECTED; apply_passwall_fixes) >/dev/null 2>&1; then fail "没说装没装时应该照旧打补丁"; fi
grep -q 'PASSWALL_SELECTED=\$PASSWALL_SELECTED "\$BASE_PATH/update.sh"' "$ROOT/build.sh" || fail "build.sh 没把结果传给 update.sh"
echo "PASS: 没装 PassWall 的机型跳过补丁，装了的照旧检查"

# 装编译工具的脚本：把 setup_ci_environment.sh 里那条 sed 用在样本上，再真的连一个没人听的端口
rule=$(grep -E "^sed -i -E 's/.<curl " "$ROOT/wrt_core/ci/setup_ci_environment.sh") || fail "找不到加重试的那条 sed"
tmp="$WORK"
printf 'curl -fsL "http://127.0.0.1:1/key" -o "/dev/null"\ncurl -s "http://127.0.0.1:1/probe"\n' >"$tmp/init.sh"
eval "$rule"
[[ $(sed -n 2p "$tmp/init.sh") == 'curl -s "http://127.0.0.1:1/probe"' ]] || fail "连通性探测的 curl 不该改"
cmd=$(sed -n 1p "$tmp/init.sh" | sed -E 's/--retry [0-9]+/--retry 1/; s/--retry-delay [0-9]+/--retry-delay 1/; s/ -fsL / -fL /')
out=$(bash -c "$cmd" 2>&1 || true)
[[ $(grep -c 'Failed to connect' <<<"$out") == 2 ]] || fail "连不上时没有重试：$out"
echo "PASS: 下载编译工具时连不上会重试"

# apt：前几次连不上、后来连上的要能装成；上游脚本是另一个 bash，也要生效
mkdir -p "$WORK/bin"
cat >"$WORK/bin/apt" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$APT_LOG"
[[ $(wc -l <"$APT_LOG") -gt $APT_FAIL ]]
STUB
chmod +x "$WORK/bin/apt"; cp "$WORK/bin/apt" "$WORK/bin/apt-get"
grep -q '^source .*/apt_retry\.sh"$' "$ROOT/wrt_core/ci/setup_ci_environment.sh" || fail "装工具的脚本没用上 apt 重试"
source "$ROOT/wrt_core/ci/apt_retry.sh"
export APT_LOG="$WORK/apt.log" APT_RETRY_WAIT=0
try_apt() { : >"$APT_LOG"; APT_FAIL=$1 PATH="$WORK/bin:$PATH" bash -e -c "$2" >/dev/null 2>&1; }
calls() { wc -l <"$APT_LOG" | tr -d ' '; }
try_apt 2 'apt install -y clang' && [[ $(calls) == 3 ]] || fail "apt install 连不上时没有重试"
try_apt 2 'apt-get install -y clang' && [[ $(calls) == 3 ]] || fail "apt-get install 连不上时没有重试"
try_apt 1 'apt update -y' && [[ $(calls) == 2 ]] && grep -q 'Error-Mode=any' "$APT_LOG" || fail "apt update 连不上时没有重试"
try_apt 99 'apt install -y clang' && fail "一直装不上却当成功了"
[[ $(calls) == 6 ]] || fail "重试次数不对：$(calls)"
try_apt 6 'apt update -y' && [[ $(tail -n 1 "$APT_LOG") == 'update -y' ]] || fail "有源一直更新不了时应该退回只警告"
try_apt 0 'apt clean -y' && [[ $(cat "$APT_LOG") == 'clean -y' ]] || fail "其他子命令应该原样执行"
echo "PASS: apt 装软件、更新列表连不上会重试"
