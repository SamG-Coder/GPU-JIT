# NVIDIA 128-bit SASS encoder, Volta through Blackwell.
# 15 x 270 CTAs of 32 threads. CB0 contains a 64-bit framebuffer
# address followed by six input words at the target's parameter base.
# R0..15 are virtual registers, R16..23 are inputs, R24:25 is the
# output pointer. R26..31 are scratch. R32..62 hold outer predicates.
#
# Each instruction occupies 16 bytes. Serialize dependent ALU ops with
# a 15-cycle stall. S2R and LDC use dependency barrier 0, waited on by
# the next instruction. These conservative schedules need device tests.
.equ ALU_CONTROL, 0x003fde0000000000
.equ LOAD_CONTROL, 0x00321e0000000000
.equ STORE_CONTROL, 0x0033de0000000000

.section .rodata
.balign 16
.macro insn low, high, control=ALU_CONTROL
    .quad \low, (\high | \control)
.endm
.macro kernel_entry params, descriptor
    insn 0x00000000001a7919, 0x2100, LOAD_CONTROL  # S2R R26, SR_TID.X
    insn 0x00000000001b7919, 0x2500, LOAD_CONTROL  # S2R R27, SR_CTAID.X
    insn 0x0000000000117919, 0x2600, LOAD_CONTROL  # S2R R17, SR_CTAID.Y
    insn 0x000000201b107824, 0x078e001a           # x = R27 * 32 + R26
    insn 0x000001e0111f7824, 0x078e0010           # index = y * 480 + x
    insn (0x00000000ff187b82 + (\params << 38)), 0x0a00, LOAD_CONTROL # LDC.64 R24
    insn 0x000000041f187825, 0x078e0018           # IMAD.WIDE.U32 R24, R31, 4, R24
    .if \descriptor == 0x358
    # The uniform pipe requires an unused read barrier (7).
    insn 0x00006b00ff0477ac, 0x08000a00, 0x002e1e0000000000 # LDCU.64 UR4, c[0][0x358]
    .elseif \descriptor
    insn (0x0000000000047ab9 + (\descriptor << 38)), 0x0a00, 0x002e1e0000000000 # ULDC.64 UR4
    .endif
    .irp index,0,1,2,3,4,5
        .quad 0x00000000ff127b82 + ((\params+8) << 38) + (\index << 40) + (\index << 16), LOAD_CONTROL | 0x800
    .endr
    insn 0x00000001001e7802, 0x0f00               # MOV R30, 1
    .irp reg,0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15
        .quad 0x000000ff00007202 + (\reg << 16), ALU_CONTROL | 0x0f00
    .endr
.endm

sm75_entry:
    kernel_entry 0x160, 0
.equ SM75_ENTRY_BYTES, .-sm75_entry
sm80_entry:
    kernel_entry 0x160, 0x118
sm90_entry:
    kernel_entry 0x210, 0x208
sm120_entry:
    kernel_entry 0x380, 0x358
.equ SM120_ENTRY_BYTES, .-sm120_entry

# Register-register encodings indexed by Luma opcode. Place a, d and b
# in bytes 3, 2 and 4 respectively. Subtraction negates b using bit 63.
binary_templates:
    insn 0, 0
    insn 0x7210, 0x07ffe0ff                  # IADD3
    insn 0x8000000000007210, 0x07ffe0ff     # IADD3 with -b
    insn 0x7224, 0x078e00ff                  # IMAD.U32
    insn 0x7212, 0x078ec0ff                  # LOP3 a & b
    insn 0x7212, 0x078efcff                  # LOP3 a | b
    insn 0x7212, 0x078e3cff                  # LOP3 a ^ b
    insn 0x7819, 0x000006ff                  # SHF.L.U32
    insn 0x7819, 0x00011600                  # SHF.R.U32.HI
    insn 0x7227, 0x078e00ff                  # IMAD.HI.U32

.macro kernel_exit sm
    .if \sm < 80
    insn 0x0000000018007386, 0x0010e900, STORE_CONTROL  # STG.E.SYS [R24], src
    .else
    insn 0x0000000018007986, 0x0c101904, STORE_CONTROL  # STG.E with UR4 descriptor
    .endif
    insn 0x794d, 0x03800000                            # EXIT
    .if \sm < 90
    insn 0xfffffff000007947, 0x0383ffff, 0x000fc00000000000
    .else
    insn 0xfffffffc00fc7947, 0x0383ffff, 0x000fc00000000000
    .endif
.endm
sm75_exit:  kernel_exit 75
sm80_exit:  kernel_exit 80
sm120_exit: kernel_exit 120
.equ EXIT_BYTES, .-sm120_exit

# One registry drives CLI lookup, code generation and differential testing.
.macro all_targets emit_record
    .irp sm,70,72,75,80,86,87,89,90,100,101,103,120,121
        \emit_record \sm
    .endr
.endm
.macro target_name sm
    .asciz "sm\sm"
.endm
.macro target_strings sm
bin\sm: .asciz "relay.sm\sm\().bin"
report\sm: .asciz "SM\sm: %u bytes, selects=%u, fused multiply-adds=%u\n"
.endm
.equ SM_VERSION, 0
.equ SM_ENTRY, 4
.equ SM_ENTRY_SIZE, 8
.equ SM_EXIT, 12
.equ SM_FILENAME, 16
.equ SM_REPORT, 20
.equ SM_STRIDE, 24
.macro target_record sm
target\sm:
    .long \sm
    .if \sm < 80
        .long sm75_entry, SM75_ENTRY_BYTES, sm75_exit
    .elseif \sm < 90
        .long sm80_entry, SM120_ENTRY_BYTES, sm80_exit
    .elseif \sm < 100
        .long sm90_entry, SM120_ENTRY_BYTES, sm120_exit
    .else
        .long sm120_entry, SM120_ENTRY_BYTES, sm120_exit
    .endif
    .long bin\sm, report\sm
.endm
targets:
    all_targets target_name
    .byte 0
    all_targets target_strings
.balign 4
profiles:
    all_targets target_record
profiles_end:

.bss
.balign 16
# The 128 bytes after the QMD hold dispatch data for relocated images.
launch_image: .zero 384
push_buffer: .zero 16
fifo_entry: .zero 8
completion: .zero 8
    .zero 96
cb0: .zero 1024
# Two literal loads, one saved predicate and one ALU op per IR record.
.equ CODE_CAPACITY, SM120_ENTRY_BYTES + MAX_OPS*4*16 + EXIT_BYTES + 128
native_code: .zero CODE_CAPACITY
native_size: .zero 4
select_count: .zero 4
fusion_count: .zero 4
.equ CODE_OFFSET, native_code-launch_image
.equ CB0_OFFSET, cb0-launch_image
.equ COMPLETION_OFFSET, completion-launch_image
.equ PUSH_OFFSET, push_buffer-launch_image

.text
# Field numbers follow NVIDIA open-gpu-doc classes/compute/clcec0qmd.h.
# Only serialize fields known before device context creation.
function build_image
    mov dword ptr [launch_image+16], (2 << 23) | (63 << 16) # GRID_CTA, group 63
    mov byte ptr [launch_image+56], 0xc0     # SM 12.0
    mov byte ptr [launch_image+58], 0x50     # QMD major 5, minor 0
    mov byte ptr [launch_image+59], 0x38     # data, instruction, constant invalidation
    mov byte ptr [launch_image+78], 1        # CWD system memory barrier
    mov word ptr [launch_image+136], 32      # CTA x
    mov word ptr [launch_image+138], 1       # CTA y
    mov byte ptr [launch_image+140], 1       # CTA z
    mov word ptr [launch_image+141], 64      # register count
    mov dword ptr [launch_image+156], WIDTH/32
    mov word ptr [launch_image+160], HEIGHT
    mov word ptr [launch_image+164], 1
    mov dword ptr [launch_image+172], (1024 >> 4) << 19  # CB0 size in 16-byte units
    mov byte ptr [launch_image+232], 8       # invalidate CB0, valid bit awaits binding
    mov edi, offset cb0+0x388
    mov esi, offset inputs
    mov ecx, 6
    rep movsd
    return

# Parse a nonzero 64-bit word in 0x notation. At most 16 hex digits.
hex_word:
    xor eax, eax
    cmp word ptr [rdi], 0x7830
    jne .Lhex_done
    mov ecx, 2
.Lhex_digit:
    movzx edx, byte ptr [rdi+rcx]
    test edx, edx
    jz .Lhex_done
    cmp ecx, 18
    jae .Lhex_invalid
    sub edx, '0'
    cmp edx, 9
    jbe .Lhex_append
    or edx, 32
    sub edx, 'a'-'0'
    cmp edx, 5
    ja .Lhex_invalid
    add edx, 10
.Lhex_append:
    shl rax, 4
    or rax, rdx
    inc ecx
    jmp .Lhex_digit
.Lhex_invalid:
    xor eax, eax
.Lhex_done:
    ret

# rdi points to image VA, framebuffer VA and opaque global descriptor strings.
# Encode for an already configured compute subchannel 1. All writes are
# to the host image. The GPU VAs are data and never host pointers.
function relocate_image
    mov rbx, rdi
    mov rdi, [rbx]
    call hex_word
    test rax, rax
    jz .Lbad_layout
    test al, al                              # PCAS encodes VA >> 8
    jnz .Lbad_layout
    mov r12, rax
    mov r14d, [native_size]
    add r14, offset CODE_OFFSET
    add r14, r12                             # exclusive image end
    jc .Lbad_layout
    mov rdx, 1 << 40                         # PCAS / GPFIFO address range
    cmp r14, rdx
    ja .Lbad_layout

    mov rdi, [rbx+8]
    call hex_word
    test rax, rax
    jz .Lbad_layout
    test al, 3
    jnz .Lbad_layout
    mov r13, rax
    add rax, FRAME_BYTES
    jc .Lbad_layout
    mov rdx, 1 << 57
    cmp rax, rdx
    ja .Lbad_layout
    cmp rax, r12
    jbe .Ldisjoint
    cmp r13, r14
    jb .Lbad_layout
.Ldisjoint:
    mov rdi, [rbx+16]
    call hex_word
    test rax, rax
    jz .Lbad_layout
    mov [cb0+0x358], rax
    mov [cb0+0x380], r13

    lea rax, [r12+CODE_OFFSET]
    shr rax, 4
    mov [launch_image+128], rax              # PROGRAM_ADDRESS_SHIFTED4
    shr rax, 4
    mov [launch_image+236], eax              # PROGRAM_PREFETCH_ADDR_SHIFTED
    mov eax, [native_size]
    shr eax, 8
    shl eax, 21
    or [launch_image+132], eax               # prefetch whole 256-byte units
    lea rax, [r12+CB0_OFFSET]
    shr rax, 6
    or [launch_image+168], rax               # preserve CB0 size in bits 51..63
    or byte ptr [launch_image+232], 1

    # QMD release 0 writes 64-bit value 1 after a system memory barrier.
    mov byte ptr [launch_image+36], 1 | (2 << 1) | (1 << 3)
    lea rax, [r12+COMPLETION_OFFSET]
    mov [launch_image+60], rax
    mov qword ptr [launch_image+68], 1

    # NVC56F DMA_INCR packets with one word each, NVCEC0 compute methods.
    .equ COMPUTE_PACKET, (1 << 29) | (1 << 16) | (1 << 13)
    mov dword ptr [push_buffer], COMPUTE_PACKET | (0x2b4 >> 2)
    mov rax, r12
    shr rax, 8
    mov [push_buffer+4], eax                 # SEND_PCAS_A
    mov dword ptr [push_buffer+8], COMPUTE_PACKET | (0x2c0 >> 2)
    mov dword ptr [push_buffer+12], 9         # SEND_SIGNALING_PCAS2_B PREFETCH_SCHEDULE
    lea rax, [r12+PUSH_OFFSET]
    mov rdx, (4 << 42) | (1 << 41)           # four words, subroutine level
    or rax, rdx
    mov [fifo_entry], rax
    xor eax, eax
    return
.Lbad_layout:
    mov eax, 1
    return

# eax = register or IMM, edx = literal, ecx = scratch register.
# Return a physical register in eax, materializing literals as needed.
sm_operand:
    cmp eax, IMM
    jne .Lreg_ready
    mov dword ptr [rdi], 0x7802
    mov [rdi+2], cl
    mov [rdi+4], edx
    mov rax, ALU_CONTROL | 0xf00
    mov [rdi+8], rax
    add rdi, 16
    mov eax, ecx
.Lreg_ready:
    ret

# rdi = target profile. The output buffer is reused across targets.
function compile_sass
    mov [rbp-48], rdi
    mov esi, [rdi+SM_ENTRY]
    mov ecx, [rdi+SM_ENTRY_SIZE]
    mov edi, offset native_code
    rep movsb
    mov r12d, offset ir
    xor r13d, r13d                         # nesting depth
    mov dword ptr [select_count], 0
    mov dword ptr [fusion_count], 0
.Llower:
    mov ebx, [r12]
    cmp ebx, OP_END
    je .Lrestore
    mov eax, [r12+SRC_A]
    mov edx, [r12+LIT_A]
    mov ecx, 28
    call sm_operand
    mov r14d, eax
    cmp ebx, OP_OUT
    je .Loutput
    cmp ebx, OP_MOV
    je .Lmove
    mov r15d, [r12+LIT_B]
    cmp ebx, OP_SHL
    je .Lbinary
    cmp ebx, OP_SHR
    je .Lbinary
    mov eax, [r12+SRC_B]
    mov edx, r15d
    mov ecx, 29
    call sm_operand
    mov r15d, eax
    cmp ebx, OP_IF
    je .Lcondition
.Lbinary:
    # SM70 lacks IMAD.HI. Form the pair in dead thread-ID registers,
    # then predicate the move to the destination like any other write.
    cmp ebx, OP_MULHI
    jne .Lbinary_template
    mov rax, [rbp-48]
    cmp dword ptr [rax+SM_VERSION], 70
    jne .Lbinary_template
    mov qword ptr [rdi], 0x001a7225         # IMAD.WIDE.U32 R26, a, b, RZ
    mov [rdi+3], r14b
    mov [rdi+4], r15b
    mov rax, ALU_CONTROL | 0x078e00ff
    mov [rdi+8], rax
    add rdi, 16
    mov r14d, 27
    jmp .Lsimple_move
.Lbinary_template:
    mov eax, ebx
    shl eax, 4
    mov rdx, [binary_templates+rax]
    mov [rdi], rdx
    mov rdx, [binary_templates+rax+8]
    mov [rdi+8], rdx
    mov [rdi+3], r14b
    mov [rdi+4], r15b
    cmp ebx, OP_SHR
    jne .Ltry_imad
    mov byte ptr [rdi+3], 255              # high half is the right-shift input
    mov [rdi+8], r14b
.Ltry_imad:
    # mul d,a,b / add d,d,c becomes IMAD d,a,b,c if c survives mul.
    cmp ebx, OP_MUL
    jne .Lwrite
    cmp dword ptr [r12+STRIDE], OP_ADD
    jne .Lwrite
    mov eax, [r12+DST]
    cmp [r12+STRIDE+DST], eax
    jne .Lwrite
    cmp [r12+STRIDE+SRC_A], eax
    jne .Lwrite
    mov ecx, [r12+STRIDE+SRC_B]
    cmp ecx, IMM
    je .Lwrite
    cmp eax, ecx
    je .Lwrite
    mov [rdi+8], cl
    add r12, STRIDE
    inc dword ptr [fusion_count]
    jmp .Lwrite
.Lmove:
    # Prefer SEL for conditional moves where both paths are common
    # on the CPU profile frame. The old destination is the false value.
    test r13d, r13d
    jz .Lsimple_move
    mov rax, [blocks+r13*8-8]
    mov eax, [rax+SITE]
    mov eax, [hits+rax*4]
    cmp eax, PIXELS/10
    jb .Lsimple_move
    cmp eax, PIXELS*9/10
    ja .Lsimple_move
    mov qword ptr [rdi], 0x7207
    mov rax, ALU_CONTROL
    mov [rdi+8], rax
    mov [rdi+3], r14b
    mov eax, [r12+DST]
    mov [rdi+2], al
    mov [rdi+4], al
    inc dword ptr [select_count]
    jmp .Lissued
.Lsimple_move:
    mov qword ptr [rdi], 0x7202
    mov [rdi+4], r14b
    mov rax, ALU_CONTROL | 0xf00
    mov [rdi+8], rax
.Lwrite:
    mov eax, [r12+DST]
    mov [rdi+2], al
    test r13d, r13d
    jz .Lissued
    and byte ptr [rdi+1], 0x0f              # PT -> @P0
    jmp .Lissued
.Lcondition:
    mov [blocks+r13*8], r12
    mov rax, ALU_CONTROL | 0x03f01070        # ISETP.LT.U32.AND P0, PT, a, b, PT
    test r13d, r13d
    jz .Lcompare
    # Save the outer mask as 0/1 and AND it into the nested predicate.
    mov rdx, 0x000000ff1e007207
    mov [rdi], rdx
    lea ecx, [r13+31]
    mov [rdi+2], cl
    mov rdx, ALU_CONTROL
    mov [rdi+8], rdx
    add rdi, 16
    mov rax, ALU_CONTROL | 0x00701070        # ISETP ... P0
.Lcompare:
    mov qword ptr [rdi], 0x720c
    mov [rdi+3], r14b
    mov [rdi+4], r15b
    mov [rdi+8], rax
    inc r13d
    jmp .Lissued
.Lrestore:
    dec r13d
    jz .Lnext_ir
    mov rax, 0x000000ff0000720c
    mov [rdi], rax
    lea eax, [r13+31]
    mov [rdi+3], al
    mov rax, ALU_CONTROL | 0x03f05070        # ISETP.NE.U32.AND P0, PT, saved, RZ, PT
    mov [rdi+8], rax
.Lissued:
    add rdi, 16
.Lnext_ir:
    add r12, STRIDE
    jmp .Llower
.Loutput:
    # Keep the STG address across the copy. LLVM can misassemble a
    # subtracted label difference in the destination displacement.
    mov rdx, rdi
    mov rsi, [rbp-48]
    mov esi, [rsi+SM_EXIT]
    mov ecx, offset EXIT_BYTES
    rep movsb
    mov [rdx+4], r14b
.Lpad:
    mov eax, edi
    sub eax, offset native_code
    test eax, 127
    jz .Lcomplete
    mov qword ptr [rdi], 0x7918               # NOP
    mov rdx, 0x000fc00000000000
    mov [rdi+8], rdx
    add rdi, 16
    jmp .Lpad
.Lcomplete:
    mov [native_size], eax
    return
