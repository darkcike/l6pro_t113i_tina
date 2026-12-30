#!/bin/bash
# 唯一真相是仓库里的 flash_tools/，本脚本只做单向复制：仓库 -> Windows 分发目录。
# 严禁反向操作。要改内容，改仓库里的文件，然后跑这个脚本。
#
# 不用 set -e：文件被占用时要继续检查完并明确报出来，不能中途静默退出。

SRC="$(cd "$(dirname "$0")/../../flash_tools" && pwd)"
DST="${1:-/mnt/d/T113刷机包}"

[ -d "$SRC" ] || { echo "找不到源目录 $SRC"; exit 1; }
mkdir -p "$DST" || exit 1

echo "源(真相): $SRC"
echo "目标     : $DST"
echo ""

python3 "$(dirname "$0")/检查编码.py" || { echo "编码检查未通过，已中止同步"; exit 1; }
echo ""

# adb.exe 常被运行中的烧录脚本占用，先停掉 adb 服务
if [ -x "$DST/adb.exe" ]; then
    "$DST/adb.exe" kill-server >/dev/null 2>&1
fi

echo "--- 复制 ---"
COPY_FAIL=0
cd "$SRC" || exit 1
while IFS= read -r f; do
    rel="${f#./}"
    mkdir -p "$DST/$(dirname "$rel")" 2>/dev/null
    if cp "$SRC/$rel" "$DST/$rel" 2>/dev/null; then
        :
    else
        printf "  [跳过] %s  (文件被占用，稍后按 md5 判定是否要紧)\n" "$rel"
        COPY_FAIL=1
    fi
done < <(find . -type f)
[ "$COPY_FAIL" = "0" ] && echo "  全部复制成功"

echo ""
echo "--- 逐文件校验 md5 ---"
MISMATCH=0
while IFS= read -r f; do
    rel="${f#./}"
    a=$(md5sum "$SRC/$rel" 2>/dev/null | cut -d' ' -f1)
    b=$(md5sum "$DST/$rel" 2>/dev/null | cut -d' ' -f1)
    if [ "$a" = "$b" ] && [ -n "$a" ]; then
        printf "  [一致] %s\n" "$rel"
    else
        printf "  [不符] %s\n" "$rel"
        MISMATCH=1
    fi
done < <(find . -type f)

echo ""
echo "--- 目标目录里不属于仓库的文件（固件、APP 包等，属正常）---"
cd "$DST" || exit 1
while IFS= read -r f; do
    rel="${f#./}"
    [ -f "$SRC/$rel" ] || printf "  [额外] %s\n" "$rel"
done < <(find . -type f)

echo ""
# 判定以 md5 为准：复制被占用跳过、但内容本来就一致的，不算失败
if [ "$MISMATCH" = "0" ]; then
    if [ "$COPY_FAIL" = "1" ]; then
        echo "=== 同步完成，全部一致 ==="
        echo "    (有文件因被占用未复制，但内容本来就相同，不影响)"
    else
        echo "=== 同步完成，全部一致 ==="
    fi
    exit 0
else
    echo "!!! 同步失败：有文件内容不符 !!!"
    [ "$COPY_FAIL" = "1" ] && echo "!!! 请关闭正在运行的烧录窗口后重跑 !!!"
    echo "!!! 分发目录当前不可用于产线 !!!"
    exit 1
fi
