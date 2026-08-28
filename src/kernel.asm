; ============================================================================
; kernel.asm — SimpleOS 16-bit 内核
; 加载地址: 0x2000:0x0000 (物理 0x20000)
; 功能: TTY 终端 / FAT12 文件系统 / RTC 时间 / 用户登录 / Shell / 蓝屏 Panic
; 编译: nasm -f bin kernel.asm -o KERNEL.BIN
; ============================================================================
bits 16
org 0x0000

; ============================================================================
; 内存布局
;   0x2000:0x0000  内核代码/数据 (DS=CS=SS=0x2000)
;   0x3000:0x0000  FAT 缓存 (9 扇区)
;   0x4000:0x0000  根目录缓存 (14 扇区)
;   0x5000:0x0000  文件数据缓存
; ============================================================================
FAT_SEG     equ 0x3000
ROOT_SEG    equ 0x4000
FILEBUF_SEG equ 0x5000

; FAT12 参数 (与 boot.asm 一致)
ROOT_START_LBA  equ 19
ROOT_SECTORS    equ 14
DATA_START_LBA  equ 33

; ============================================================================
; 入口
; ============================================================================
start:
    cli
    cld
    mov ax, cs
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0xFFFE
    sti

    mov [boot_drive], dl

    ; 安装中断处理
    call install_ivt

    ; 初始化 TTY
    call tty_clear

    ; 打印启动横幅
    mov si, banner
    call tty_puts
    mov si, banner2
    call tty_puts

    ; 加载 FAT 和根目录
    mov si, msg_fs_loading
    call tty_puts
    call fat_init
    mov si, msg_fs_ok
    call tty_puts

    ; [调试] 进入登录
    mov si, msg_login_start
    call tty_puts

    ; 登录循环
    call login_loop

    ; Shell 主循环
    call shell_loop

    jmp $

; ============================================================================
; 中断向量表安装
; ============================================================================
install_ivt:
    push ds
    xor ax, ax
    mov ds, ax

    ; int 0x00 (除零) -> panic
    mov word [0x00*4], panic_isr
    mov [0x00*4+2], cs

    ; int 0x06 (无效操作码) -> panic
    mov word [0x06*4], panic_isr
    mov [0x06*4+2], cs

    ; int 0xFE (用户 panic 指令) -> panic
    mov word [0xFE*4], panic_isr
    mov [0xFE*4+2], cs

    pop ds
    ret

; ============================================================================
; TTY 驱动
; ============================================================================

; 打印字符 AL
tty_putc:
    push ax
    push bx
    cmp al, 0x0A
    jne .put
    mov al, 0x0D
    mov ah, 0x0E
    xor bx, bx
    int 0x10
    mov al, 0x0A
.put:
    mov ah, 0x0E
    xor bx, bx
    int 0x10
    pop bx
    pop ax
    ret

; 打印字符串 DS:SI
tty_puts:
    lodsb
    or al, al
    jz .done
    call tty_putc
    jmp tty_puts
.done:
    ret

; 换行
tty_newline:
    mov al, 0x0D
    call tty_putc
    mov al, 0x0A
    call tty_putc
    ret

; 清屏
tty_clear:
    push ax
    push bx
    push cx
    push dx
    mov ax, 0x0600        ; 上滚全屏
    xor cx, cx
    mov dx, 0x184F         ; 25行80列
    xor bx, bx
    mov bh, 0x07           ; 黑底白字
    int 0x10
    mov ah, 0x02
    xor bx, bx
    xor dx, dx
    int 0x10               ; 光标归位
    pop dx
    pop cx
    pop bx
    pop ax
    ret

; 读取一行到 DS:DI, 最大长度 CX, 返回长度在 AX
tty_readline:
    push cx
    push di
    mov bx, 0              ; 字符计数
.loop:
    xor ax, ax
    int 0x16               ; 等待键盘输入
    cmp al, 0x0D           ; 回车
    je .done
    cmp al, 0x08           ; 退格
    je .backspace
    cmp al, 0x1B           ; ESC 清空行
    je .escape
    ; 可打印字符
    cmp bx, cx
    jae .loop              ; 已满, 忽略
    stosb
    inc bx
    call tty_putc
    jmp .loop
.backspace:
    or bx, bx
    jz .loop
    dec bx
    dec di
    mov byte [di], 0
    ; 退格显示
    mov al, 0x08
    call tty_putc
    mov al, ' '
    call tty_putc
    mov al, 0x08
    call tty_putc
    jmp .loop
.escape:
    ; 清除已输入
    mov cx, bx
    or cx, cx
    jz .loop
.clr:
    mov al, 0x08
    call tty_putc
    mov al, ' '
    call tty_putc
    mov al, 0x08
    call tty_putc
    dec di
    mov byte [di], 0
    loop .clr
    xor bx, bx
    jmp .loop
.done:
    mov al, 0
    stosb                  ; null 终止
    mov ax, bx
    pop di
    pop cx
    call tty_newline
    ret

; ---------------------------------------------------------------------------
; tty_readpass: 读取密码行到 DS:DI, 最大长度 CX, 回显 *
; ---------------------------------------------------------------------------
tty_readpass:
    push cx
    push di
    mov bx, 0
.loop:
    xor ax, ax
    int 0x16
    cmp al, 0x0D
    je .done
    cmp al, 0x08
    je .backspace
    cmp al, 0x1B
    je .escape
    cmp bx, cx
    jae .loop
    stosb
    inc bx
    mov al, '*'
    call tty_putc
    jmp .loop
.backspace:
    or bx, bx
    jz .loop
    dec bx
    dec di
    mov byte [di], 0
    mov al, 0x08
    call tty_putc
    mov al, ' '
    call tty_putc
    mov al, 0x08
    call tty_putc
    jmp .loop
.escape:
    mov cx, bx
    or cx, cx
    jz .loop
.clr:
    mov al, 0x08
    call tty_putc
    mov al, ' '
    call tty_putc
    mov al, 0x08
    call tty_putc
    dec di
    mov byte [di], 0
    loop .clr
    xor bx, bx
    jmp .loop
.done:
    mov al, 0
    stosb
    mov ax, bx
    pop di
    pop cx
    call tty_newline
    ret

; 以十六进制打印 AL
tty_hex:
    push ax
    push cx
    mov cl, 4
    shr al, cl
    call .nibble
    pop cx
    pop ax
    and al, 0x0F
.nibble:
    add al, '0'
    cmp al, '9'
    jbe .p
    add al, 7
.p:
    call tty_putc
    ret

; 以十六进制打印 AX (4位)
tty_hex16:
    xchg al, ah
    call tty_hex
    xchg al, ah
    call tty_hex
    ret

; ============================================================================
; 磁盘 I/O (LBA)
; ============================================================================

; 读 CX 个扇区, 起始 LBA=AX, 到 ES:BX
disk_read:
    push ax
    push bx
    push cx
    push dx
    push si
    push bp
    mov byte [disk_retries], 5
    mov si, ax                  ; SI = 起始 LBA
    mov bp, cx                  ; BP = 扇区计数 (独立于 DX)
.loop:
    mov ax, si
    call lba_chs                ; 设置 CH/CL/DH
    mov ax, 0x0201
    mov dl, [boot_drive]        ; DL=驱动器, DH=磁头(保留)
    int 0x13
    jc .retry
    inc si
    add bx, 512
    jnc .nov
    mov ax, es
    add ax, 0x1000
    mov es, ax
.nov:
    dec bp                      ; 计数器递减 (用 BP)
    jnz .loop
    pop bp
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret
.retry:
    dec byte [disk_retries]
    jz .disk_fatal
    xor ax, ax
    int 0x13
    jmp .loop
.disk_fatal:
    mov si, msg_disk_err
    call tty_puts
    cli
    hlt
    jmp $

; LBA(AX) -> CHS, 输出 CH/DH/CL
lba_chs:
    push ax
    push bx
    xor dx, dx
    div word [sec_per_track]
    mov cl, dl
    inc cl
    xor dx, dx
    div word [heads]
    mov ch, al
    mov dh, dl
    mov al, ah
    and al, 0xC0
    or cl, al
    pop bx
    pop ax
    ret

; 读扇区到指定段:偏移
; AX=LBA, CX=count, DX=segment, DI=offset
disk_read_to:
    push es
    push bx
    mov es, dx
    mov bx, di
    call disk_read
    pop bx
    pop es
    ret

; ============================================================================
; FAT12 文件系统
; ============================================================================

; 加载 FAT 和根目录到缓存
fat_init:
    ; FAT 到 0x3000:0 (9 扇区, 起始 LBA=1)
    mov ax, 1
    mov cx, 9
    mov dx, FAT_SEG
    xor di, di
    call disk_read_to
    ; 根目录到 0x4000:0 (14 扇区)
    mov ax, ROOT_START_LBA
    mov cx, ROOT_SECTORS
    mov dx, ROOT_SEG
    xor di, di
    call disk_read_to
    ret

; 输入 AX=簇号, 输出 AX=下一簇号 (FAT 在 FAT_SEG:0)
fat_next_cluster:
    push bx
    push dx
    push es
    mov bx, FAT_SEG
    mov es, bx
    mov bx, ax
    shr bx, 1
    add bx, ax
    mov dx, [es:bx]
    test ax, 1
    jz .even
.odd:
    mov ax, dx
    shr ax, 4
    jmp .done
.even:
    mov ax, dx
    and ax, 0x0FFF
.done:
    pop es
    pop dx
    pop bx
    ret

; 在根目录查找文件
; 输入 DS:SI = 11字节文件名 (8.3 大写, 空格填充)
; 输出 AX = 首簇号 (0=未找到)
fat_find_file:
    push bx
    push cx
    push dx
    push di
    push es
    mov bx, ROOT_SEG
    mov es, bx
    xor di, di
    mov cx, 224              ; 根目录项数
.loop:
    ; 检查是否有效
    mov al, [es:di]
    or al, al
    jz .notfound             ; 0x00 = 目录结束
    cmp al, 0xE5
    je .next                 ; 0xE5 = 已删除
    ; 检查属性 (偏移 0x0B), 跳过卷标
    test byte [es:di+0x0B], 0x08
    jnz .next
    ; 比较文件名 (11 字节)
    push di
    push si
    push cx
    mov cx, 11
    cld
    rep cmpsb
    pop cx
    pop si
    pop di
    je .found
.next:
    add di, 32
    loop .loop
.notfound:
    xor ax, ax
    jmp .done
.found:
    mov ax, [es:di+0x1A]
.done:
    pop es
    pop di
    pop dx
    pop cx
    pop bx
    ret

; 读取文件到 FILEBUF_SEG:0
; 输入 AX=首簇号
; 输出 AX=文件大小(字节)
fat_read_file:
    push cx
    push dx
    push si
    push es
    mov dx, FILEBUF_SEG
    mov es, dx
    xor bx, bx               ; BX = 缓冲区偏移 / 已读字节数
    mov si, ax               ; SI = 当前簇号
.loop:
    ; 簇 -> LBA
    mov ax, si
    sub ax, 2
    add ax, DATA_START_LBA
    ; 读 1 扇区到 ES:BX
    mov cx, 1
    call disk_read
    add bx, 512              ; 推进缓冲区
    ; 下一簇
    mov ax, si
    call fat_next_cluster
    mov si, ax
    cmp ax, 0xFF8
    jae .done
    jmp .loop
.done:
    mov ax, bx               ; 返回总字节数
    pop es
    pop si
    pop dx
    pop cx
    ret

; 列出根目录所有文件
fat_list_files:
    push es
    push di
    push cx
    mov ax, ROOT_SEG
    mov es, ax
    xor di, di
    mov cx, 224
.loop:
    mov al, [es:di]
    or al, al
    jz .done
    cmp al, 0xE5
    je .next
    test byte [es:di+0x0B], 0x08
    jnz .next
    ; 打印文件名 (8+3)
    push cx
    push di
    mov cx, 8
    call print_name_part
    mov al, '.'
    call tty_putc
    add di, 8
    mov cx, 3
    call print_name_part
    call tty_newline
    pop di
    pop cx
.next:
    add di, 32
    loop .loop
.done:
    pop cx
    pop di
    pop es
    ret

; 打印 ES:DI 起 CX 个字符 (去掉尾部空格)
print_name_part:
    push ax
    push cx
    push di
.print:
    or cx, cx
    jz .done
    mov al, [es:di]
    cmp al, ' '
    je .done                 ; 遇到空格停止
    call tty_putc
    inc di
    dec cx
    jmp .print
.done:
    pop di
    pop cx
    pop ax
    ret

; 将用户输入的文件名 (如 "README.TXT") 转为 11 字节 FAT 格式
; 输入 DS:SI = 输入字符串, 输出 DS:DI = 11字节缓冲区
fat_name_convert:
    push ax
    push cx
    push si
    push di
    ; 清空 11 字节为空格
    mov cx, 11
    mov al, ' '
    rep stosb
    pop di
    pop si
    push di
    ; 复制主名 (最多8字节, 到 '.' 或结束)
    mov cx, 8
.name:
    lodsb
    cmp al, '.'
    je .ext
    or al, al
    jz .done_cvt
    ; 转大写
    cmp al, 'a'
    jb .ok
    cmp al, 'z'
    ja .ok
    sub al, 32
.ok:
    stosb
    loop .name
    ; 跳过剩余主名
.skip_name:
    lodsb
    cmp al, '.'
    je .ext
    or al, al
    jz .done_cvt
    jmp .skip_name
.ext:
    ; 定位到扩展名位置 (di+8 - 当前di)
    pop di
    push di
    add di, 8
    mov cx, 3
.ext_loop:
    lodsb
    or al, al
    jz .done_cvt
    cmp al, 'a'
    jb .ok2
    cmp al, 'z'
    ja .ok2
    sub al, 32
.ok2:
    stosb
    loop .ext_loop
.done_cvt:
    pop di
    pop cx
    pop ax
    ret

; ============================================================================
; RTC 时间 / 日期
; ============================================================================

; 读取 RTC 寄存器 AL -> AL
rtc_read:
    out 0x70, al
    in al, 0x71
    ret

; BCD -> 二进制
bcd_to_bin:
    push cx
    mov cl, 4
    mov ah, al
    shr ah, cl
    and al, 0x0F
    aad                  ; AX = AH*10 + AL
    pop cx
    ret

; 打印时间 HH:MM:SS
rtc_print_time:
    mov al, 0x00
    call rtc_read
    call bcd_to_bin
    mov bl, al           ; 秒
    mov al, 0x02
    call rtc_read
    call bcd_to_bin
    mov bh, al           ; 分
    mov al, 0x04
    call rtc_read
    call bcd_to_bin
    mov cl, al           ; 时
    ; 打印时
    mov al, cl
    call print_dec2
    mov al, ':'
    call tty_putc
    mov al, bh
    call print_dec2
    mov al, ':'
    call tty_putc
    mov al, bl
    call print_dec2
    ret

; 打印日期 YYYY-MM-DD
rtc_print_date:
    mov al, 0x07
    call rtc_read
    call bcd_to_bin
    mov bl, al           ; 日
    mov al, 0x08
    call rtc_read
    call bcd_to_bin
    mov bh, al           ; 月
    mov al, 0x09
    call rtc_read
    call bcd_to_bin
    mov cl, al           ; 年 (00-99)
    ; 假设 20xx 年
    mov si, str_20
    call tty_puts
    mov al, cl
    call print_dec2
    mov al, '-'
    call tty_putc
    mov al, bh
    call print_dec2
    mov al, '-'
    call tty_putc
    mov al, bl
    call print_dec2
    ret

; 打印 AL 中两位十进制 (补零)
print_dec2:
    push ax
    push cx
    xor ah, ah
    mov cl, 10
    div cl
    mov cl, ah           ; 余数
    add al, '0'
    call tty_putc
    mov al, cl
    add al, '0'
    call tty_putc
    pop cx
    pop ax
    ret

; ============================================================================
; 用户系统
; ============================================================================

; 当前用户名 (最多 16 字节)
current_user  times 17 db 0

; 登录循环
login_loop:
    mov si, str_login
    call tty_puts
    ; 读用户名
    mov di, input_buf
    mov cx, 16
    call tty_readline
    ; 复制到 current_user
    mov si, input_buf
    mov di, current_user
    call strcpy
    ; 读密码
    mov si, str_password
    call tty_puts
    mov di, pass_buf
    mov cx, 32
    call tty_readpass
    ; 验证用户
    call user_verify
    or ax, ax
    jnz .login_ok
    mov si, str_badlogin
    call tty_puts
    jmp login_loop
.login_ok:
    mov si, str_welcome
    call tty_puts
    mov si, current_user
    call tty_puts
    call tty_newline
    ret

; 验证用户名/密码
; 读取 USERS.TXT, 格式: username:password\n
; 成功 AX=1, 失败 AX=0
user_verify:
    push bx
    push cx
    push dx
    push si
    push di
    push es
    ; 查找 USERS.TXT
    mov si, fname_users
    call fat_find_file
    or ax, ax
    jz .fail
    ; 读取文件
    call fat_read_file
    mov dx, ax            ; 文件大小
    ; 遍历文件内容 (FILEBUF_SEG:0)
    mov ax, FILEBUF_SEG
    mov es, ax
    xor di, di
    add dx, di             ; DX = 文件结束偏移
.line_loop:
    cmp di, dx
    jae .fail
    ; 解析一行: username:password
    mov si, current_user
    call match_field      ; 匹配用户名到 ':'
    jc .next_line
    ; 匹配密码
    mov si, pass_buf
    call match_field      ; 匹配密码到 '\n' 或结束
    jc .next_line
    ; 成功!
    mov ax, 1
    jmp .done
.next_line:
    ; 跳到行尾
    mov al, [es:di]
    inc di
    cmp al, 0x0A
    je .line_loop
    cmp al, 0
    je .line_loop
    jmp .next_line
.fail:
    xor ax, ax
.done:
    pop es
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    ret

; 匹配 ES:DI 处的字段与 DS:SI 字符串, 直到分隔符 (':' 或 '\n')
; 成功: CF=0, DI 跳过分隔符; 失败: CF=1, DI 指向不匹配处
match_field:
    push ax
    push si
.loop:
    mov al, [es:di]
    cmp al, ':'
    je .sep
    cmp al, 0x0A
    je .sep
    cmp al, 0x0D
    je .sep
    or al, al
    jz .sep
    mov ah, [si]
    or ah, ah
    jz .fail              ; 输入字符串已结束但文件还有字符
    cmp al, ah
    jne .fail
    inc di
    inc si
    jmp .loop
.sep:
    ; 检查输入字符串也结束了
    mov al, [si]
    or al, al
    jnz .fail
    ; 跳过分隔符
    inc di
    clc
    jmp .done
.fail:
    stc
.done:
    pop si
    pop ax
    ret

; 列出所有用户 (从 USERS.TXT)
user_list:
    push es
    push bx
    push cx
    push dx
    push di
    mov si, fname_users
    call fat_find_file
    or ax, ax
    jz .nousers
    call fat_read_file
    mov dx, ax
    mov ax, FILEBUF_SEG
    mov es, ax
    xor di, di
    xor bx, bx
.loop:
    cmp bx, dx
    jae .done
    ; 打印用户名到 ':'
    mov al, [es:di]
    cmp al, ':'
    je .skip_rest
    cmp al, 0x0A
    je .newline
    or al, al
    jz .done
    call tty_putc
    inc di
    inc bx
    jmp .loop
.skip_rest:
    ; 跳到行尾
    mov al, [es:di]
    inc di
    inc bx
    cmp al, 0x0A
    je .newline
    or al, al
    jz .done
    jmp .skip_rest
.newline:
    call tty_newline
    jmp .loop
.nousers:
    mov si, str_nousers
    call tty_puts
.done:
    pop di
    pop dx
    pop cx
    pop bx
    pop es
    ret

; 字符串复制 DS:SI -> DS:DI
strcpy:
    push ax
    push si
    push di
.loop:
    lodsb
    stosb
    or al, al
    jz .done
    jmp .loop
.done:
    pop di
    pop si
    pop ax
    ret

; 字符串比较 DS:SI vs DS:DI, 相等 ZF=1
strcmp:
    push ax
    push si
    push di
.loop:
    lodsb
    mov ah, [di]
    inc di
    cmp al, ah
    jne .done
    or al, al
    jz .done
    jmp .loop
.done:
    pop di
    pop si
    pop ax
    ret

; ---------------------------------------------------------------------------
; cmd_match: 命令前缀匹配 SI=命令行, DI=命令名
;   命令名须完全匹配, 且其后为空格/null/回车
;   匹配则 ZF=1 (可用 je 跳转), 否则 ZF=0
; ---------------------------------------------------------------------------
cmd_match:
    push si
    push di
    mov ax, 1              ; 默认不匹配
.loop:
    mov al, [di]
    or al, al
    jz .name_end
    cmp al, [si]
    jne .done
    inc si
    inc di
    jmp .loop
.name_end:
    mov al, [si]
    cmp al, ' '
    je .match
    cmp al, 0
    je .match
    cmp al, 0x0D
    jne .done
.match:
    xor ax, ax             ; 匹配
.done:
    pop di
    pop si
    test ax, ax            ; 设置 ZF
    ret

; ============================================================================
; Shell
; ============================================================================

shell_loop:
    ; 打印提示符
    mov si, current_user
    call tty_puts
    mov al, '@'
    call tty_putc
    mov si, str_simpleos
    call tty_puts
    mov al, ':'
    call tty_putc
    mov si, str_prompt
    call tty_puts
    mov al, ' '
    call tty_putc
    ; 读命令
    mov di, cmd_buf
    mov cx, 128
    call tty_readline
    ; 解析执行
    call shell_exec
    jmp shell_loop

; 执行命令 (cmd_buf)
shell_exec:
    ; 跳过前导空格
    mov si, cmd_buf
    call skip_spaces
    ; 空命令
    mov al, [si]
    or al, al
    jz .done

    ; 比较命令
    mov di, cmd_help
    call cmd_match
    je .do_help

    mov di, cmd_ls
    call cmd_match
    je .do_ls

    mov di, cmd_cat
    call cmd_match
    je .do_cat

    mov di, cmd_time
    call cmd_match
    je .do_time

    mov di, cmd_date
    call cmd_match
    je .do_date

    mov di, cmd_whoami
    call cmd_match
    je .do_whoami

    mov di, cmd_users
    call cmd_match
    je .do_users

    mov di, cmd_login
    call cmd_match
    je .do_login

    mov di, cmd_logout
    call cmd_match
    je .do_logout

    mov di, cmd_panic
    call cmd_match
    je .do_panic

    mov di, cmd_clear
    call cmd_match
    je .do_clear

    mov di, cmd_echo
    call cmd_match
    je .do_echo

    mov di, cmd_ver
    call cmd_match
    je .do_ver

    mov di, cmd_reboot
    call cmd_match
    je .do_reboot

    ; 未知命令
    mov si, str_unknown
    call tty_puts
    mov si, cmd_buf
    call tty_puts
    call tty_newline
.done:
    ret

; ---- 命令实现 ----

.do_help:
    mov si, help_text
    call tty_puts
    ret

.do_ls:
    call fat_list_files
    ret

.do_cat:
    ; 获取参数 (文件名)
    mov si, cmd_buf + 3   ; 跳过 "cat"
    call skip_spaces
    mov al, [si]
    or al, al
    jz .cat_usage
    ; 转换文件名
    mov di, fat_name_buf
    call fat_name_convert
    ; 查找
    mov si, fat_name_buf
    call fat_find_file
    or ax, ax
    jz .cat_notfound
    ; 读取并打印
    push es
    push di
    push cx
    call fat_read_file
    mov cx, ax
    mov ax, FILEBUF_SEG
    mov es, ax
    xor di, di
.cat_print:
    or cx, cx
    jz .cat_done
    mov al, [es:di]
    call tty_putc
    inc di
    dec cx
    jmp .cat_print
.cat_done:
    call tty_newline
    pop cx
    pop di
    pop es
    ret
.cat_notfound:
    mov si, str_filenotfound
    call tty_puts
    ret
.cat_usage:
    mov si, str_cat_usage
    call tty_puts
    ret

.do_time:
    call rtc_print_time
    call tty_newline
    ret

.do_date:
    call rtc_print_date
    call tty_newline
    ret

.do_whoami:
    mov si, current_user
    call tty_puts
    call tty_newline
    ret

.do_users:
    call user_list
    ret

.do_login:
    call login_loop
    ret

.do_logout:
    mov byte [current_user], 0
    call login_loop
    ret

.do_panic:
    ; 用户触发 panic 指令
    mov si, str_panic_msg
    call tty_puts
    int 0xFE              ; 触发 panic 中断 -> 蓝屏
    ret

.do_clear:
    call tty_clear
    ret

.do_echo:
    mov si, cmd_buf + 4
    call skip_spaces
    call tty_puts
    call tty_newline
    ret

.do_ver:
    mov si, version_str
    call tty_puts
    ret

.do_reboot:
    cli
    mov al, 0xFE
    out 0x64, al             ; 键盘控制器 CPU 复位
    jmp $                     ; 等待复位

; 跳过 DS:SI 中的空格
skip_spaces:
    mov al, [si]
    cmp al, ' '
    jne .done
    inc si
    jmp skip_spaces
.done:
    ret

; ============================================================================
; Panic / 蓝屏 (BSOD)
; ============================================================================

panic_isr:
    ; 中断处理入口, 显示蓝屏
    cli
    ; 保存寄存器
    pusha
    push ds
    push es
    ; 设置 DS=CS
    mov ax, cs
    mov ds, ax
    ; 显示蓝屏
    call bsod_show
    ; 死循环
    jmp $

; 显示蓝屏
bsod_show:
    ; 设置蓝屏背景
    mov ax, 0x0600
    xor cx, cx
    mov dx, 0x184F
    mov bh, 0x1F           ; 蓝底白字 (属性字节: 背景1=蓝, 前景F=白亮)
    int 0x10
    ; 光标归位
    mov ah, 0x02
    xor bx, bx
    xor dx, dx
    int 0x10

    ; 打印蓝屏信息
    mov si, bsod_title
    call tty_puts
    call tty_newline
    call tty_newline

    mov si, bsod_msg1
    call tty_puts
    call tty_newline

    mov si, bsod_msg2
    call tty_puts
    call tty_newline
    call tty_newline

    ; 打印当前用户
    mov si, bsod_user
    call tty_puts
    mov si, current_user
    call tty_puts
    call tty_newline

    ; 打印触发时间
    mov si, bsod_time
    call tty_puts
    call rtc_print_time
    call tty_newline
    call tty_newline

    mov si, bsod_stop
    call tty_puts
    ; 打印一个错误码
    mov ax, 0xDEAD
    call tty_hex16
    mov al, ':'
    call tty_putc
    mov ax, 0xBEEF
    call tty_hex16
    call tty_newline
    call tty_newline

    mov si, bsod_halt
    call tty_puts
    ret

; ============================================================================
; 数据区
; ============================================================================

boot_drive      db 0
sec_per_track   dw 18
heads           dw 2
disk_retries    db 0                ; 磁盘读取重试计数

; 调试/状态消息
msg_fs_loading  db "[1/3] Loading FAT12 filesystem...", 0x0D, 0x0A, 0
msg_fs_ok       db "[2/3] Filesystem ready.", 0x0D, 0x0A, 0
msg_login_start db "[3/3] Starting login system.", 0x0D, 0x0A, 0x0D, 0x0A, 0
msg_disk_err    db "DISK ERROR: Read failed after retries. System halted.", 0x0D, 0x0A, 0

; 字符串
banner          db "  ____  _                 _        ____   _____ ", 0x0D, 0x0A
                db " / ___|(_)_ __ ___  _ __ | | ___  / ___| | ____|", 0x0D, 0x0A
                db " \___ \| | '_ ` _ \| '_ \| |/ _ \ \___ \ |  _|  ", 0x0D, 0x0A
                db "  ___) | | | | | | | |_) | |  __/  ___) || |___ ", 0x0D, 0x0A
                db " |____/|_|_| |_| |_| .__/|_|\___| |____/ |_____|", 0x0D, 0x0A
                db "                    |_|                            ", 0x0D, 0x0A, 0
banner2         db "SimpleOS v1.0 - 16-bit Real Mode OS", 0x0D, 0x0A
                db "Type 'help' for available commands.", 0x0D, 0x0A, 0x0D, 0x0A, 0

str_login       db "Login: ", 0
str_password    db "Password: ", 0
str_badlogin    db "Invalid username or password.", 0x0D, 0x0A, 0
str_welcome     db "Welcome, ", 0
str_simpleos    db "simpleos", 0
str_prompt      db "~$", 0
str_20          db "20", 0
str_unknown     db "Command not found: ", 0
str_filenotfound db "File not found.", 0x0D, 0x0A, 0
str_cat_usage   db "Usage: cat <filename>", 0x0D, 0x0A, 0
str_nousers     db "No users database found.", 0x0D, 0x0A, 0
str_panic_msg   db "Triggering kernel panic...", 0x0D, 0x0A, 0
version_str     db "SimpleOS v1.0 (16-bit) - FAT12 / RTC / TTY / Users", 0x0D, 0x0A, 0

; 命令名
cmd_help        db "help", 0
cmd_ls          db "ls", 0
cmd_cat         db "cat", 0
cmd_time        db "time", 0
cmd_date        db "date", 0
cmd_whoami      db "whoami", 0
cmd_users       db "users", 0
cmd_login       db "login", 0
cmd_logout      db "logout", 0
cmd_panic       db "panic", 0
cmd_clear       db "clear", 0
cmd_echo        db "echo", 0
cmd_ver         db "ver", 0
cmd_reboot      db "reboot", 0

; 帮助文本
help_text       db "Available commands:", 0x0D, 0x0A
                db "  help      - Show this help message", 0x0D, 0x0A
                db "  ls        - List files on disk", 0x0D, 0x0A
                db "  cat <f>   - Print file contents", 0x0D, 0x0A
                db "  time      - Show current time (RTC)", 0x0D, 0x0A
                db "  date      - Show current date (RTC)", 0x0D, 0x0A
                db "  whoami    - Print current user", 0x0D, 0x0A
                db "  users     - List all users", 0x0D, 0x0A
                db "  login     - Switch user (login again)", 0x0D, 0x0A
                db "  logout    - Logout and login as another user", 0x0D, 0x0A
                db "  panic     - Trigger kernel panic (Blue Screen)", 0x0D, 0x0A
                db "  clear     - Clear the screen", 0x0D, 0x0A
                db "  echo <s>  - Print text", 0x0D, 0x0A
                db "  ver       - Show version info", 0x0D, 0x0A
                db "  reboot    - Reboot the system", 0x0D, 0x0A, 0

; 蓝屏文本
bsod_title      db "  A problem has been detected and SimpleOS has been shut down", 0x0D, 0x0A
                db "  to prevent damage to your computer.", 0
bsod_msg1       db "  The user triggered a kernel panic instruction (INT 0xFE).", 0
bsod_msg2       db "  If this is the first time you've seen this Stop error screen,", 0x0D, 0x0A
                db "  restart your computer. If this screen appears again, check", 0x0D, 0x0A
                db "  that you are not intentionally triggering panic.", 0
bsod_user       db "  User: ", 0
bsod_time       db "  Time: ", 0
bsod_stop       db "  STOP: 0x", 0
bsod_halt       db "  System halted. Press reset button to restart.", 0

; 文件名
fname_users     db "USERS   TXT", 0   ; 11字节 + 0 (fat_find_file 只读11字节)

; 缓冲区
input_buf       times 128 db 0
pass_buf        times 128 db 0
cmd_buf         times 128 db 0
fat_name_buf    times 16 db 0

; 内核结束标记
kernel_end:
