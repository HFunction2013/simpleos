#!/bin/bash
# build.sh — 构建 SimpleOS 软盘镜像
# 用法: ./build.sh
# 依赖: nasm, python3
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"

echo "=== SimpleOS Build ==="

# 检查 nasm
if ! command -v nasm &> /dev/null; then
    echo "错误: 未找到 nasm"
    echo "  macOS: brew install nasm"
    echo "  Ubuntu: sudo apt install nasm"
    exit 1
fi

# 检查 python3
if ! command -v python3 &> /dev/null; then
    echo "错误: 未找到 python3"
    exit 1
fi

echo "[1/3] 编译引导扇区 (boot.asm)..."
nasm -f bin src/boot.asm -o boot.bin -l boot.lst
echo "      boot.bin = $(wc -c < boot.bin) 字节"

echo "[2/3] 编译内核 (kernel.asm)..."
nasm -f bin src/kernel.asm -o KERNEL.BIN -l kernel.lst
echo "      KERNEL.BIN = $(wc -c < KERNEL.BIN) 字节"

echo "[3/3] 构建 FAT12 软盘镜像..."
python3 mkfs.py boot.bin KERNEL.BIN simpleos.img

echo ""
echo "=== 构建完成 ==="
echo "镜像: simpleos.img"
echo "运行: ./run.sh"
