.intel_syntax noprefix
# SysV AMD64. Keep the stack aligned at every external call.
.macro function name
    .text
    .type \name, @function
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
.equ HEADER, 64
.equ MAX_OPS, 512
.equ MAX_IF, 32
.equ IMM, 24

.bss
.balign 64
inputs: .zero HEADER * 4
fallback: .zero FRAME_BYTES
values: .zero 25 * 4
.data
frame: .quad fallback

.include "src/language.S"
.include "src/spirv.S"
.include "src/compute.S"
.include "src/drm.S"
.include "src/game.S"
.section .note.GNU-stack,"",@progbits
