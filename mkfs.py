#!/usr/bin/env python3
"""
mkfs.py — 创建 SimpleOS FAT12 软盘镜像 (1.44MB)

用法: python3 mkfs.py [boot.bin] [KERNEL.BIN] [output.img]

将引导扇区写入 sector 0, 初始化 FAT12, 并写入 KERNEL.BIN 及测试文件
(USERS.TXT, README.TXT, HELLO.TXT)。
"""
import struct
import sys
import os

# ---- FAT12 参数 (1.44MB 软盘) ----
BYTES_PER_SECTOR = 512
SECTORS_PER_CLUSTER = 1
RESERVED_SECTORS = 1
NUM_FATS = 2
ROOT_ENTRIES = 224
TOTAL_SECTORS = 2880
SECTORS_PER_FAT = 9
SECTORS_PER_TRACK = 18
NUM_HEADS = 2
MEDIA_TYPE = 0xF0

# 计算布局
ROOT_DIR_SECTORS = (ROOT_ENTRIES * 32) // BYTES_PER_SECTOR  # 14
FAT1_START = RESERVED_SECTORS                                   # 1
FAT2_START = FAT1_START + SECTORS_PER_FAT                       # 10
ROOT_DIR_START = FAT2_START + SECTORS_PER_FAT                   # 19
DATA_START = ROOT_DIR_START + ROOT_DIR_SECTORS                  # 33

def create_fat12_image(boot_path, kernel_path, output_path):
    # 创建空镜像
    image = bytearray(TOTAL_SECTORS * BYTES_PER_SECTOR)

    # ---- 1. 写入引导扇区 (含 BPB) ----
    with open(boot_path, 'rb') as f:
        boot = f.read()
    if len(boot) != 512:
        print(f"警告: boot.bin 大小为 {len(boot)} 字节, 期望 512")
    image[0:512] = boot[:512]

    # 确保 BPB 中的关键参数正确 (覆盖写入, 以防 boot.bin 有误)
    # 这些偏移对应 boot.asm 中的 BPB
    struct.pack_into('<H', image, 11, BYTES_PER_SECTOR)
    image[13] = SECTORS_PER_CLUSTER
    struct.pack_into('<H', image, 14, RESERVED_SECTORS)
    image[16] = NUM_FATS
    struct.pack_into('<H', image, 17, ROOT_ENTRIES)
    struct.pack_into('<H', image, 19, TOTAL_SECTORS)
    image[21] = MEDIA_TYPE
    struct.pack_into('<H', image, 22, SECTORS_PER_FAT)
    struct.pack_into('<H', image, 24, SECTORS_PER_TRACK)
    struct.pack_into('<H', image, 26, NUM_HEADS)

    # ---- 2. 初始化 FAT ----
    fat = bytearray(SECTORS_PER_FAT * BYTES_PER_SECTOR)
    # FAT[0] = 介质描述符 0xF00, FAT[1] = 0xFFF (EOF 标记)
    fat[0] = MEDIA_TYPE          # 0xF0
    fat[1] = 0xFF                # FAT[0] 高4位 = 0xF, FAT[1] 低8位 = 0xFF
    fat[2] = 0xFF                # FAT[1] 高4位 = 0xF

    # 写入 FAT1 和 FAT2
    fat1_offset = FAT1_START * BYTES_PER_SECTOR
    fat2_offset = FAT2_START * BYTES_PER_SECTOR
    image[fat1_offset:fat1_offset + len(fat)] = fat
    image[fat2_offset:fat2_offset + len(fat)] = fat

    # ---- 3. 准备文件列表 ----
    files = []

    # KERNEL.BIN
    with open(kernel_path, 'rb') as f:
        kernel_data = f.read()
    files.append(('KERNEL', 'BIN', kernel_data))

    # USERS.TXT — 用户数据库
    users_data = b"admin:admin\nuser:1234\nguest:guest\n"
    files.append(('USERS', 'TXT', users_data))

    # README.TXT
    readme_data = (
        b"SimpleOS v1.0 - A simple 16-bit operating system\n"
        b"========================================\n"
        b"\n"
        b"Features:\n"
        b"  - FAT12 filesystem\n"
        b"  - RTC time/date\n"
        b"  - User login system\n"
        b"  - TTY terminal with shell\n"
        b"  - Blue Screen of Death (user-triggered panic)\n"
        b"\n"
        b"Default users:\n"
        b"  admin / admin\n"
        b"  user  / 1234\n"
        b"  guest / guest\n"
        b"\n"
        b"Type 'help' in the shell for available commands.\n"
        b"Type 'panic' to trigger a kernel panic (Blue Screen).\n"
    )
    files.append(('README', 'TXT', readme_data))

    # HELLO.TXT
    hello_data = b"Hello, SimpleOS!\nThis is a test file on the FAT12 filesystem.\n"
    files.append(('HELLO', 'TXT', hello_data))

    # ---- 4. 写入文件数据到数据区, 更新 FAT 和根目录 ----
    next_cluster = 2  # 第一个可用簇号 (簇 0 和 1 保留)
    root_entries = []

    for name, ext, data in files:
        first_cluster = next_cluster
        file_size = len(data)

        # 计算需要的簇数
        num_clusters = (file_size + BYTES_PER_SECTOR - 1) // BYTES_PER_SECTOR
        if num_clusters == 0:
            num_clusters = 1

        # 写入数据到连续簇
        offset = 0
        for i in range(num_clusters):
            cluster = next_cluster
            lba = DATA_START + (cluster - 2)
            sector_offset = lba * BYTES_PER_SECTOR
            chunk = data[offset:offset + BYTES_PER_SECTOR]
            image[sector_offset:sector_offset + len(chunk)] = chunk
            offset += len(chunk)

            # 更新 FAT 链
            if i < num_clusters - 1:
                next_cluster += 1
                set_fat_entry(fat, cluster, next_cluster)
            else:
                set_fat_entry(fat, cluster, 0xFFF)  # EOF

        next_cluster += 1

        # 创建根目录项
        entry = create_dir_entry(name, ext, first_cluster, file_size)
        root_entries.append(entry)

    # ---- 5. 写入根目录 ----
    root_offset = ROOT_DIR_START * BYTES_PER_SECTOR
    for i, entry in enumerate(root_entries):
        image[root_offset + i * 32: root_offset + (i + 1) * 32] = entry

    # ---- 6. 将更新后的 FAT 写回镜像 (FAT1 + FAT2) ----
    image[fat1_offset:fat1_offset + len(fat)] = fat
    image[fat2_offset:fat2_offset + len(fat)] = fat

    # ---- 7. 保存镜像 ----
    with open(output_path, 'wb') as f:
        f.write(image)

    print(f"镜像已创建: {output_path}")
    print(f"  大小: {len(image)} 字节 ({len(image)//512} 扇区)")
    print(f"  文件数: {len(files)}")
    for name, ext, data in files:
        print(f"    {name}.{ext} ({len(data)} 字节)")


def set_fat_entry(fat, cluster, value):
    """设置 FAT12 条目"""
    offset = cluster * 3 // 2
    if cluster % 2 == 0:
        # 偶簇: 低 12 位
        fat[offset] = value & 0xFF
        fat[offset + 1] = (fat[offset + 1] & 0xF0) | ((value >> 8) & 0x0F)
    else:
        # 奇簇: 高 12 位
        fat[offset] = (fat[offset] & 0x0F) | ((value << 4) & 0xF0)
        fat[offset + 1] = (value >> 4) & 0xFF


def create_dir_entry(name, ext, first_cluster, file_size):
    """创建 32 字节 FAT 目录项"""
    entry = bytearray(32)
    # 文件名 (8字节, 空格填充)
    name_bytes = name.encode('ascii').ljust(8, b' ')[:8]
    entry[0:8] = name_bytes
    # 扩展名 (3字节, 空格填充)
    ext_bytes = ext.encode('ascii').ljust(3, b' ')[:3]
    entry[8:11] = ext_bytes
    # 属性 (0x20 = 归档文件)
    entry[11] = 0x20
    # 保留 (12-21)
    # 创建时间 (22-23) - 使用简单值
    entry[22] = 0x00
    entry[23] = 0x00
    # 创建日期 (24-25)
    entry[24] = 0x00
    entry[25] = 0x00
    # 最近访问日期 (26-27) - 忽略
    # EA 索引 (28-29) - 忽略
    # 修改时间 (30-31? 不对, 是 22-23 是创建, 这里用标准布局)
    # 标准 FAT12 目录项布局:
    # 0-10: 文件名
    # 11: 属性
    # 12: 保留
    # 13: 创建时间的 10ms 部分
    # 14-15: 创建时间
    # 16-17: 创建日期
    # 18-19: 最近访问日期
    # 20-21: EA 索引 (FAT12 忽略)
    # 22-23: 修改时间
    # 24-25: 修改日期
    # 26-27: 首簇号
    # 28-31: 文件大小
    # 修改时间 (22-23)
    entry[22] = 0x00
    entry[23] = 0x00
    # 修改日期 (24-25) - 2026-01-01
    # FAT 日期: year=year-1980 (7位), month (4位), day (5位)
    # 2026-1980 = 46 = 0b0101110
    year = 46
    month = 1
    day = 1
    fat_date = (year << 9) | (month << 5) | day
    struct.pack_into('<H', entry, 24, fat_date)
    # 首簇号 (26-27)
    struct.pack_into('<H', entry, 26, first_cluster)
    # 文件大小 (28-31)
    struct.pack_into('<I', entry, 28, file_size)
    return entry


if __name__ == '__main__':
    base = os.path.dirname(os.path.abspath(__file__))
    boot = sys.argv[1] if len(sys.argv) > 1 else os.path.join(base, 'boot.bin')
    kernel = sys.argv[2] if len(sys.argv) > 2 else os.path.join(base, 'KERNEL.BIN')
    output = sys.argv[3] if len(sys.argv) > 3 else os.path.join(base, 'simpleos.img')

    if not os.path.exists(boot):
        print(f"错误: 找不到 {boot}, 请先运行 build.sh")
        sys.exit(1)
    if not os.path.exists(kernel):
        print(f"错误: 找不到 {kernel}, 请先运行 build.sh")
        sys.exit(1)

    create_fat12_image(boot, kernel, output)
