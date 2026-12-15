# Luma sample game. The first six input words form the game/shader ABI.
.equ TICK, inputs
.equ PX, inputs+4
.equ PY, inputs+8
.equ GX, inputs+12
.equ GY, inputs+16
.equ SCORE, inputs+20
.section .rodata
.ifdef WINDOWS
.include "src/windows.S"
.section .rodata
actions: .asciz "probe","frame","cpu","emit","pack","simulate","verify",""
.else
actions: .asciz "play","frame","cpu","emit","pack","simulate","verify",""
.endif
demo: .asciz "examples/relay.luma"
default_ppm: .asciz "frame.ppm"
target_option: .ascii "--target="
.equ OPTION_LEN, .-target_option
default_image: .asciz "relay.sm120.img"
.ifdef WINDOWS
usage: .asciz "Usage: luma [emit|pack|frame|cpu] [kernel.luma] [output] or luma probe"
.else
usage: .asciz "Usage: luma [emit|pack|frame|cpu|play] [kernel.luma] [output]"
.endif
emit_usage: .asciz "emit [--target=smNN] [kernel.luma] [output.bin]\nsimulate [--target=smNN] kernel.bin [output.ppm]\nverify [kernel.luma]\nSM targets: 70 72 75 80 86 87 89 90 100 101 103 120 (default) 121"
pack_usage: .asciz "pack kernel.luma output.img [0xIMAGE_VA 0xFRAME_VA 0xDESCRIPTOR]"
relocated_msg: .asciz "Offline SM120 image relocated. No device submission."
preview_msg: .asciz "CPU reference preview. Hardware submission unavailable."
write_mode: .asciz "wb"
ppm_header: .asciz "P6\n%u %u\n255\n"
.bss
rgb: .zero PIXELS*3

.global main
.text
main:
.ifdef WINDOWS
    push rdi
    push rsi
    sub rsp, 8
    mov edi, ecx
    mov rsi, rdx
    call run
    add rsp, 8
    pop rsi
    pop rdi
    ret
.endif
function run
    mov r12d, edi
    mov r13, rsi
    mov ebx, 3
    mov qword ptr [rbp-48], offset target120
    mov r14d, offset demo
    mov r15d, offset bin120
    cmp edi, 1
    je .Lload
    mov rdi, [r13+8]
    mov esi, offset actions
    call lookup
    cmp eax, 6
    ja .Lusage
    mov ebx, eax
    jne .Lnot_verify
    cmp r12d, 3
    ja .Lusage
    jmp .Largs
.Lnot_verify:
    cmp ebx, 4
    jne .Lnot_image
    mov r15d, offset default_image
    jmp .Largs
.Lnot_image:
    cmp ebx, 5
    je .Ltarget_args
    cmp ebx, 3
    jne .Lnot_emit
.Ltarget_args:
    cmp r12d, 2
    je .Ltarget_ready
    mov rdi, [r13+16]
    mov esi, offset target_option
    mov ecx, offset OPTION_LEN
    repe cmpsb
    jne .Ltarget_ready
    mov esi, offset targets
    call lookup
    test eax, eax
    js .Lusage
    dec r12d
    add r13, 8
    imul eax, SM_STRIDE
    add eax, offset profiles
    mov [rbp-48], rax
    mov r15d, [rax+SM_FILENAME]
.Ltarget_ready:
    cmp ebx, 5
    jne .Largs
    cmp r12d, 3
    jb .Lusage
    jmp .Limage_args
.Lnot_emit:
.ifdef WINDOWS
    test ebx, ebx
    jnz .Limage_args
    cmp r12d, 2
    jne .Lusage
    call probe
    jmp .Lquit
.endif
.Limage_args:
    mov r15d, offset default_ppm
.Largs:
    cmp r12d, 2
    je .Lload
    mov r14, [r13+16]
    cmp r12d, 3
    je .Lload
    cmp r12d, 4
    je .Loutput_path
    cmp ebx, 4
    jne .Lusage
    cmp r12d, 7
    jne .Lpack_usage
.Loutput_path:
    test ebx, ebx
    jz .Lusage
    mov r15, [r13+24]
.Lload:
    mov dword ptr [PX], 153
    mov dword ptr [PY], 194
    mov dword ptr [GX], 346
    mov dword ptr [GY], 160
    mov rdi, r14
    cmp ebx, 5
    jne .Lload_text
    call read_source
    mov edx, eax
    mov esi, offset source
    mov rdi, [rbp-48]
    call simulate
    test eax, eax
    jnz .Lquit
    mov edi, offset simulated
    mov rax, [rbp-48]
    mov esi, [rax+SM_VERSION]
    xor eax, eax
    host printf
    jmp .Lsave_frame
.Lload_text:
    call parse
    test eax, eax
    jnz .Lquit
    call reference
    cmp ebx, 6
    jne .Lrender
    call verify_targets
    jmp .Lquit
.Lrender:
    test ebx, ebx
    jz .Lplay
    cmp ebx, 3
    jae .Lemit
    mov edi, offset preview_msg
    host puts
.Lsave_frame:
    mov rdi, r15
    call save_ppm
    jmp .Lquit
.Lemit:
    mov rdi, [rbp-48]
    call compile_sass
    cmp ebx, 4
    jne .Lreport
    call build_image
    cmp r12d, 7
    jne .Lreport
    lea rdi, [r13+32]
    call relocate_image
    test eax, eax
    jnz .Lpack_usage
    mov edi, offset relocated_msg
    host puts
.Lreport:
    mov rax, [rbp-48]
    mov edi, [rax+SM_REPORT]
    mov esi, [native_size]
    mov edx, [select_count]
    mov ecx, [fusion_count]
    xor eax, eax
    host printf
    mov rdi, r15
    mov esi, ebx
    call save_native
    jmp .Lquit
.Lplay:
.ifdef WINDOWS
    jmp .Lusage
.else
    mov edi, offset preview_msg
    host puts
    call play
.endif
.Lquit:
    return
.Lusage:
    mov edi, offset usage
    host puts
    mov edi, offset emit_usage
    host puts
.Lpack_usage:
    mov edi, offset pack_usage
    host puts
    mov eax, 2
    return

function save_native
    mov r12, rdi
    mov r15d, esi
    mov esi, offset write_mode
    host fopen
    test rax, rax
    jz .Lwrite_error
    mov rbx, rax
    mov edi, offset native_code
    mov esi, 1
    mov edx, [native_size]
    cmp r15d, 4
    jne .Lsave_data
    mov edi, offset launch_image
    add edx, offset CODE_OFFSET
    jmp .Lsave_data

function save_ppm
    mov r12, rdi
    mov esi, offset write_mode
    host fopen
    test rax, rax
    jz .Lwrite_error
    mov rbx, rax
    mov rdi, rax
    mov esi, offset ppm_header
    mov edx, WIDTH
    mov ecx, HEIGHT
    xor eax, eax
    host fprintf
    mov esi, offset frame
    mov edi, offset rgb
    mov ecx, PIXELS
.Lrgb:
    lodsd
    mov [rdi+2], al
    mov [rdi+1], ah
    shr eax, 16
    mov [rdi], al
    add rdi, 3
    dec ecx
    jnz .Lrgb
    mov edi, offset rgb
    mov esi, 3
    mov edx, PIXELS
.Lsave_data:
    mov r14d, edx
    mov rcx, rbx
    host fwrite
    mov r13, rax
    mov rdi, rbx
    host fclose
    test eax, eax
    jnz .Lwrite_error
    cmp r13, r14
    jne .Lwrite_error
    return
.Lwrite_error:
    mov rdi, r12
    host perror
    mov eax, 1
    return

.ifndef WINDOWS
.section .rodata
no_window: .asciz "A 24-bit X11 display is required for play. Try frame for headless rendering."
window_title: .asciz "Luma  /  Relay     •     Score %u     •     Move with arrows or WASD     •     Esc to exit"
wm_delete: .asciz "WM_DELETE_WINDOW"
.bss
title: .zero 160
xdisplay: .zero 8
window: .zero 8
gc: .zero 8
image: .zero 8
close_atom: .zero 8
event: .zero 192
screen: .zero 4
keys: .zero 4
scaled: .zero FRAME_BYTES*4
now: .zero 16
.data
seed: .long 0x915eff1e

function update_title
    mov edi, offset title
    mov esi, 160
    mov edx, offset window_title
    mov ecx, [SCORE]
    xor eax, eax
    call snprintf
    mov rdi, [xdisplay]
    mov rsi, [window]
    mov edx, offset title
    call XStoreName
    return

function play
    xor edi, edi
    call XOpenDisplay
    test rax, rax
    jz .Lwindow_error
    mov r12, rax
    mov [xdisplay], rax
    mov rdi, rax
    call XDefaultScreen
    mov [screen], eax
    mov esi, eax
    mov rdi, r12
    call XDefaultDepth
    cmp eax, 24
    jne .Lwindow_error
    mov rdi, r12
    call XDefaultRootWindow
    mov rsi, rax
    mov rdi, r12
    xor edx, edx
    xor ecx, ecx
    mov r8d, WIDTH*2
    mov r9d, HEIGHT*2
    sub rsp, 8
    push 0
    push 0
    push 0
    call XCreateSimpleWindow
    add rsp, 32
    mov r13, rax
    mov [window], rax
    call update_title
    mov rdi, r12
    mov esi, offset wm_delete
    xor edx, edx
    call XInternAtom
    mov [close_atom], rax
    mov rdi, r12
    mov rsi, r13
    mov edx, offset close_atom
    mov ecx, 1
    call XSetWMProtocols
    mov rdi, r12
    mov rsi, r13
    mov edx, 0x200003                 # key press/release + focus
    call XSelectInput
    mov rdi, r12
    mov rsi, r13
    call XMapWindow
    mov rdi, r12
    mov esi, [screen]
    call XDefaultGC
    mov [gc], rax
    mov rdi, r12
    mov esi, [screen]
    call XDefaultVisual
    mov rsi, rax
    mov rdi, r12
    mov edx, 24
    mov ecx, 2                        # ZPixmap
    xor r8d, r8d
    mov r9d, offset scaled
    push WIDTH*8
    push 32
    push HEIGHT*2
    push WIDTH*2
    call XCreateImage
    add rsp, 32
    test rax, rax
    jz .Lwindow_error
    mov [image], rax
.Lgame_loop:
    call microseconds
    mov r14, rax
.Lpoll:
    mov rdi, r12
    call XPending
    test eax, eax
    jz .Lsimulate
    mov rdi, r12
    mov esi, offset event
    call XNextEvent
    mov eax, [event]
    cmp eax, 33
    je .Lmessage
    cmp eax, 10
    je .Lfocus_out
    cmp eax, 2
    je .Lkey
    cmp eax, 3
    jne .Lpoll
.Lkey:
    mov edi, offset event
    xor esi, esi
    call XLookupKeysym
    cmp eax, 0xff1b
    je .Lexit_game
    mov ecx, 1
    cmp eax, 'a'
    je .Lset_key
    cmp eax, 0xff51
    je .Lset_key
    mov ecx, 2
    cmp eax, 'd'
    je .Lset_key
    cmp eax, 0xff53
    je .Lset_key
    mov ecx, 4
    cmp eax, 'w'
    je .Lset_key
    cmp eax, 0xff52
    je .Lset_key
    mov ecx, 8
    cmp eax, 's'
    je .Lset_key
    cmp eax, 0xff54
    jne .Lpoll
.Lset_key:
    cmp dword ptr [event], 2
    jne .Lrelease
    or [keys], ecx
    jmp .Lpoll
.Lrelease:
    not ecx
    and [keys], ecx
    jmp .Lpoll
.Lfocus_out:
    mov dword ptr [keys], 0
    jmp .Lpoll
.Lmessage:
    mov rax, [close_atom]
    cmp [event+56], rax
    jne .Lpoll
    jmp .Lexit_game
.Lsimulate:
    call step
    call reference
    call present
    inc dword ptr [TICK]
    call microseconds
    sub rax, r14
    mov edi, 16667
    sub rdi, rax
    jle .Lgame_loop
    call usleep
    jmp .Lgame_loop
.Lexit_game:
    mov rdi, [image]
    mov qword ptr [rdi+16], 0         # XDestroyImage must not free .bss
    call XDestroyImage
    mov rdi, r12
    call XCloseDisplay
    xor eax, eax
    return
.Lwindow_error:
    mov edi, offset no_window
    call puts
    mov eax, 1
    return

function microseconds
    mov edi, 1                        # CLOCK_MONOTONIC
    mov esi, offset now
    call clock_gettime
    mov rax, [now+8]
    xor edx, edx
    mov ecx, 1000
    div rcx
    imul rcx, [now], 1000000
    add rax, rcx
    return

.macro move_axis pos, negative, positive, low, high
    mov eax, [\pos]
    test dword ptr [keys], \negative
    jz 1f
    sub eax, 3
1:
    test dword ptr [keys], \positive
    jz 2f
    add eax, 3
2:
    mov ecx, \low
    cmp eax, ecx
    cmovl eax, ecx
    mov ecx, \high
    cmp eax, ecx
    cmovg eax, ecx
    mov [\pos], eax
.endm

step:
    move_axis PX,1,2,13,466
    move_axis PY,4,8,126,255
    mov eax, [PX]
    sub eax, [GX]
    imul eax, eax
    mov edx, [PY]
    sub edx, [GY]
    imul edx, edx
    add eax, edx
    cmp eax, 15*15
    ja .Lmiss
    inc dword ptr [SCORE]
    imul eax, [seed], 1664525
    add eax, 1013904223
    mov [seed], eax
    movzx edx, ax
    imul edx, edx, 420
    shr edx, 16
    add edx, 30
    mov [GX], edx
    shr eax, 16
    imul eax, eax, 110
    shr eax, 16
    add eax, 136
    mov [GY], eax
    jmp update_title
.Lmiss:
    ret

function present
    mov esi, offset frame
    mov edi, offset scaled
    mov edx, HEIGHT
.Lscale_row:
    mov ecx, WIDTH
.Lscale_pixel:
    lodsd
    mov [rdi], eax
    mov [rdi+4], eax
    mov [rdi+WIDTH*8], eax
    mov [rdi+WIDTH*8+4], eax
    add rdi, 8
    dec ecx
    jnz .Lscale_pixel
    add rdi, WIDTH*8
    dec edx
    jnz .Lscale_row
    mov rdi, [xdisplay]
    mov rsi, [window]
    mov rdx, [gc]
    mov rcx, [image]
    xor r8d, r8d
    xor r9d, r9d
    push HEIGHT*2
    push WIDTH*2
    push 0
    push 0
    call XPutImage
    add rsp, 32
    mov rdi, [xdisplay]
    call XFlush
    return
.endif
