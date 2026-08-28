#!/bin/bash
# run.sh — 在 QEMU 中运行 SimpleOS
# 用法: ./run.sh [选项]
#   -d  启用调试 (等待 GDB 连接, 端口 1234)
#   -m  内存大小 (默认 16M)
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"

IMG="simpleos.img"
MEM="16"
DEBUG=0

# 解析参数
while getopts "dm:" opt; do
    case $opt in
        d) DEBUG=1 ;;
        m) MEM="$OPTARG" ;;
        *) echo "用法: $0 [-d] [-m 内存大小M]"; exit 1 ;;
    esac
done

if [ ! -f "$IMG" ]; then
    echo "错误: 找不到 $IMG, 请先运行 ./build.sh"
    exit 1
fi

# 检测 QEMU (macOS brew 安装)
QEMU=""
for bin in qemu-system-i386 qemu-system-x86_64; do
    if command -v "$bin" &> /dev/null; then
        QEMU="$bin"
        break
    fi
    # Homebrew 路径
    if [ -x "/opt/homebrew/bin/$bin" ]; then
        QEMU="/opt/homebrew/bin/$bin"
        break
    fi
    if [ -x "/usr/local/bin/$bin" ]; then
        QEMU="/usr/local/bin/$bin"
        break
    fi
done

if [ -z "$QEMU" ]; then
    echo "错误: 未找到 QEMU"
    echo "  macOS: brew install qemu"
    echo "  Ubuntu: sudo apt install qemu-system-x86"
    exit 1
fi

echo "使用 QEMU: $QEMU"
echo "镜像: $IMG"
echo "内存: ${MEM}M"
echo ""

# 构建 QEMU 参数
QEMU_ARGS=(
    -m "$MEM"
    -drive "if=floppy,format=raw,file=${IMG}"
    -boot a
    -name "SimpleOS v1.0"
)

# 显示相关
if [ "$DEBUG" -eq 1 ]; then
    QEMU_ARGS+=(-s -S)
    echo "调试模式: GDB 连接端口 1234"
    echo "  gdb -ex 'target remote :1234'"
fi

# 运行
exec "$QEMU" "${QEMU_ARGS[@]}"
