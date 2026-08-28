; ============================================================================
; boot.asm — SimpleOS FAT12 引导扇区 (512 bytes)
; 功能: 加载根目录 → 查找 KERNEL.BIN → 加载 FAT → 加载内核 → 跳转内核
; ============================================================================
bits 16
org 0x7C00

    jmp short start
    nop

; ---------------------------------------------------------------------------
; BIOS Parameter Block (FAT12 / 1.44MB)
; ---------------------------------------------------------------------------
OEMLabel        db "SIMPLEOS"
BytesPerSector  dw 512
SectorsPerCluster db 1
ReservedSectors dw 1
FATs            db 2
RootEntries     dw 224
TotalSectors    dw 2880
MediaType       db 0xF0
SectorsPerFAT   dw 9
SectorsPerTrack dw 18
Heads           dw 2
HiddenSectors   dd 0
TotalSectorsBig dd 0
DriveNumber     db 0
Unused          db 0
BootSignature   db 0x29
VolumeID        dd 0xDEADBEEF
VolumeLabel     db "SIMPLEOS   "
FileSystem      db "FAT12   "

; ---------------------------------------------------------------------------
start:
    cli
    cld
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x7C00
    sti

    mov si, msg_load
    call bputs

    ; ---- 加载根目录 (LBA 19, 14 扇区) 到 0x0400:0 ----
    mov ax, 19
    mov cx, 14
    mov bx, 0x0400
    mov es, bx
    xor bx, bx
    call read_sectors

    ; ---- 搜索 KERNEL.BIN ----
    mov cx, [RootEntries]
    xor di, di
.search:
    push di
    push cx
    mov si, kernel_name
    mov cx, 11
    rep cmpsb
    pop cx
    pop di
    je .found
    add di, 32
    loop .search

    mov si, msg_nokernel
    call bputs
    jmp $

.found:
    ; 保存首簇号
    mov ax, [es:di+0x1A]
    mov [kernel_cluster], ax
    ; 保存文件大小, 计算扇区数 = (size + 511) / 512
    mov ax, [es:di+0x1C]
    mov dx, [es:di+0x1E]
    add ax, 511
    adc dx, 0
    mov bx, 512
    div bx
    mov [kernel_sectors], ax

    ; ---- 加载 FAT (LBA 1, 9 扇区) 到 0x0200:0 ----
    mov ax, 1
    mov cx, [SectorsPerFAT]
    mov bx, 0x0200
    mov es, bx
    xor bx, bx
    call read_sectors

    ; ---- 加载内核到 0x2000:0 (单次连续读取) ----
    mov bx, 0x2000
    mov es, bx
    xor bx, bx
    mov ax, [kernel_cluster]
    sub ax, 2
    add ax, 33                  ; LBA = (cluster-2) + data_start(33)
    mov cx, [kernel_sectors]
    call read_sectors

    mov si, msg_ok
    call bputs
    mov dl, 0
    jmp 0x2000:0x0000

; ===========================================================================
; 子程序
; ===========================================================================

; ---------------------------------------------------------------------------
; bputs: 以 DS:SI 打印字符串到 VGA (int 0x10 / AH=0x0E)
; ---------------------------------------------------------------------------
bputs:
    lodsb
    or al, al
    jz .done
    mov ah, 0x0E
    xor bx, bx
    int 0x10
    jmp bputs
.done:
    ret

; ---------------------------------------------------------------------------
; read_sectors: 从 LBA=AX 读 CX 扇区到 ES:BX
;   使用 BP 独立保存扇区计数, 避免被 lba_to_chs 破坏 DX
; ---------------------------------------------------------------------------
read_sectors:
    push ax
    push bx
    push cx
    push dx
    push si
    push bp
    mov si, ax                  ; SI = 起始 LBA
    mov bp, cx                  ; BP = 扇区计数
.loop:
    mov ax, si
    call lba_to_chs             ; 设置 CH/CL/DH
    mov ax, 0x0201
    mov dl, 0                   ; DL=驱动器 A, DH=磁头(由 lba_to_chs 设置)
    int 0x13
    jc .retry
    inc si
    add bx, 512
    jnc .no_ov
    mov ax, es
    add ax, 0x1000
    mov es, ax
.no_ov:
    dec bp
    jnz .loop
    pop bp
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret
.retry:
    xor ax, ax
    int 0x13                    ; 重置磁盘控制器
    jmp .loop

; ---------------------------------------------------------------------------
; lba_to_chs: LBA(AX) → CHS(CH=柱面, CL=扇区, DH=磁头)
;   注意: 不 push/pop DX, 因为调用者需要 DX 中的磁头号
; ---------------------------------------------------------------------------
lba_to_chs:
    push ax
    push bx
    xor dx, dx
    div word [SectorsPerTrack]  ; AX = LBA/18 (柱面*磁头), DX = 余数
    mov cl, dl
    inc cl                       ; CL = 扇区 (1-based)
    xor dx, dx
    div word [Heads]             ; AX = 柱面, DX = 磁头
    mov ch, al
    mov dh, dl                   ; DH = 磁头
    mov al, ah
    and al, 0xC0
    or cl, al                    ; CL = 扇区 | 柱面高2位
    pop bx
    pop ax
    ret

; ===========================================================================
; 数据
; ===========================================================================
kernel_cluster  dw 0
kernel_sectors  dw 0
kernel_name     db "KERNEL  BIN"
msg_load        db "Booting SimpleOS...", 0x0D, 0x0A, 0
msg_nokernel    db "ERROR: KERNEL.BIN not found!", 0x0D, 0x0A, 0
msg_ok          db "Kernel loaded.", 0x0D, 0x0A, 0

times 510 - ($ - $$) db 0
dw 0xAA55
