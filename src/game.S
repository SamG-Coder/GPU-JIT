# Luma sample game. The first six input words form the game/shader ABI.
.equ TICK, inputs
.equ PX, inputs+4
.equ PY, inputs+8
.equ GX, inputs+12
.equ GY, inputs+16
.equ SCORE, inputs+20
.section .rodata
actions: .asciz "play","frame","cpu","verify",""
demo: .asciz "examples/relay.luma"
default_ppm: .asciz "frame.ppm"
usage: .asciz "Usage: luma [play|frame|cpu|verify] [kernel.luma] [output.ppm]"
verified: .asciz "Reference matches profiling and optimized kernels"
mismatch: .asciz "Verification failed: pixel mismatch or compute JIT unavailable"
no_window: .asciz "A 24-bit X11 display is required for play. Try frame for headless rendering."
write_mode: .asciz "wb"
ppm_header: .asciz "P6\n%u %u\n255\n"
window_title: .asciz "Luma  /  Relay     •     Score %u     •     Move with arrows or WASD     •     Esc to exit"
wm_delete: .asciz "WM_DELETE_WINDOW"
.bss
rgb: .zero PIXELS*3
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

.global main
function main
    mov r12d, edi
    mov r13, rsi
    xor ebx, ebx
    mov r14d, offset demo
    mov r15d, offset default_ppm
    cmp edi, 1
    je .Lload
    mov rdi, [r13+8]
    mov esi, offset actions
    call lookup
    cmp eax, 3
    ja .Lusage
    mov ebx, eax
    cmp r12d, 2
    je .Lload
    mov r14, [r13+16]
    cmp r12d, 3
    je .Lload
    cmp r12d, 4
    ja .Lusage
    cmp ebx, 1
    jb .Lusage
    cmp ebx, 2
    ja .Lusage
    mov r15, [r13+24]
.Lload:
    mov rdi, r14
    call parse
    test eax, eax
    jnz .Lquit
    mov dword ptr [PX], 153
    mov dword ptr [PY], 194
    mov dword ptr [GX], 346
    mov dword ptr [GY], 160
    cmp ebx, 2
    je .Ldraw
    call staging_init
    call compute_init
.Ldraw:
    test ebx, ebx
    jz .Lplay
    call render
    cmp ebx, 3
    je .Lverify
    mov rdi, r15
    call save_ppm
    jmp .Lcleanup
.Lverify:
    cmp dword ptr [promoted], 1
    jne .Lwrong
    call check_frame
    test eax, eax
    jnz .Lwrong
    mov dword ptr [TICK], 71
    mov dword ptr [PX], 320
    mov dword ptr [PY], 150
    mov dword ptr [SCORE], 7
    call render
    cmp dword ptr [program], 0
    je .Lwrong
    call check_frame
    test eax, eax
    jnz .Lwrong
    mov edi, offset verified
    call puts
    xor eax, eax
    jmp .Lcleanup
.Lwrong:
    mov edi, offset mismatch
    call puts
    mov eax, 1
    jmp .Lcleanup
.Lplay:
    call play
.Lcleanup:
    mov ebx, eax
    call compute_close
    call staging_close
    mov eax, ebx
.Lquit:
    return
.Lusage:
    mov edi, offset usage
    call puts
    mov eax, 2
    return

function check_frame
    mov rbx, [frame]
    mov qword ptr [frame], offset baseline
    call reference
    mov [frame], rbx
    mov rdi, rbx
    mov esi, offset baseline
    mov edx, FRAME_BYTES
    call memcmp
    return

function save_ppm
    mov r12, rdi
    mov esi, offset write_mode
    call fopen
    test rax, rax
    jz .Lwrite_error
    mov rbx, rax
    mov rdi, rax
    mov esi, offset ppm_header
    mov edx, WIDTH
    mov ecx, HEIGHT
    xor eax, eax
    call fprintf
    mov rsi, [frame]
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
    mov rcx, rbx
    call fwrite
    mov r13, rax
    mov rdi, rbx
    call fclose
    test eax, eax
    jnz .Lwrite_error
    cmp r13, PIXELS
    jne .Lwrite_error
    return
.Lwrite_error:
    mov rdi, r12
    call perror
    mov eax, 1
    return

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
    call render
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
    mov rsi, [frame]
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
