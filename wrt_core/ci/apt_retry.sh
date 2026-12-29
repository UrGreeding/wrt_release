#!/usr/bin/env bash
# 编译机偶尔连不上 apt.llvm.org 这类软件源，apt 自己只试几秒就放弃，整台就编译失败
#（12-29 AX6）。装软件、更新列表失败时隔一会儿再试；其他子命令原样执行。
# 用 export -f 导出，上游 init 脚本里的 apt 也会走这里。
apt_with_retry() {
    local tool=$1 try max=${APT_RETRY_TIMES:-6} wait=${APT_RETRY_WAIT:-20}
    shift
    case ${1:-} in
    install) ;;
    # 更新列表时连不上只给警告、照样返回成功，要加这个选项才算失败
    update) set -- "$@" -o APT::Update::Error-Mode=any ;;
    *) command "$tool" "$@"; return ;;
    esac
    for ((try = 1; try <= max; try++)); do
        if command "$tool" "$@"; then return 0; fi
        [[ $try == "$max" ]] && break
        echo "$tool $1 第 $try 次失败，$wait 秒后再试" >&2
        sleep "$wait"
    done
    # 一直有源更新不了：退回原来的做法，只警告，真缺软件时后面安装会报错
    if [[ $1 == update ]]; then command "$tool" update -y; return; fi
    return 1
}
apt() { apt_with_retry apt "$@"; }
apt-get() { apt_with_retry apt-get "$@"; }
export -f apt_with_retry apt apt-get
