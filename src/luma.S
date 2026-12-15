.intel_syntax noprefix
# Internal calls use SysV AMD64 on both targets.
.macro function name
    .text
.ifndef WINDOWS
    .type \name, @function
.endif
\name:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
.endm

# Map up to four integer arguments into Win64 registers and reserve
# shadow space. All call sites pass volatile arguments in SysV order.
.macro host target
.ifdef WINDOWS
    mov r9, rcx
    mov r8, rdx
    mov rdx, rsi
    mov rcx, rdi
    sub rsp, 32
    call \target
    add rsp, 32
.else
    call \target
.endif
.endm

.macro return
    lea rsp, [rbp-40]
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret
.endm

.equ WIDTH, 480
.equ HEIGHT, 270
.equ PIXELS, WIDTH * HEIGHT
.equ FRAME_BYTES, PIXELS * 4
.equ MAX_OPS, 512
.equ MAX_IF, 32
.equ IMM, 24

.bss
.balign 64
inputs: .long 0,0,0,0,0,0
hits: .zero MAX_IF*4
frame: .zero FRAME_BYTES
values: .zero 25 * 4

.include "src/language.S"
.include "src/sm120.S"
.include "src/simulate.S"
.include "src/game.S"
.ifndef WINDOWS
.section .note.GNU-stack,"",@progbits
.endif
