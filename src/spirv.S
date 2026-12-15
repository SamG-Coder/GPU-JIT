# SPIR-V 1.0, OpenGL compute. IDs 1..24 are reserved below, 32..47
# are function variables and 48..55 are the immutable Luma inputs.
.macro spv opcode, count, args:vararg
    .long (\count << 16) | \opcode, \args
.endm
.section .rodata
.balign 4
preamble:
    .long 0x07230203, 0x10000, 0, 0, 0
    spv 17, 2, 1                       # Shader
memory_model:
    spv 14, 3, 0, 1                    # Logical GLSL450
    spv 15, 6, 5, 1, 0x6e69616d, 0, 2 # GLCompute main
    spv 16, 6, 1, 17, 16, 2, 1         # LocalSize
    spv 71, 4, 2, 11, 28               # GlobalInvocationId
    spv 71, 4, 8, 6, 4                 # ArrayStride
    spv 72, 5, 9, 0, 35, 0             # member Offset
    spv 71, 3, 9, 3                    # BufferBlock
    spv 71, 4, 11, 33, 0               # Binding
    spv 71, 4, 11, 34, 0               # DescriptorSet
    spv 21, 4, 3, 32, 0                # uint
    spv 19, 2, 4                       # void
    spv 20, 2, 5                       # bool
    spv 23, 4, 6, 3, 3                 # uvec3
    spv 32, 4, 7, 1, 6                 # Input uvec3*
    spv 29, 3, 8, 3                    # uint[]
    spv 30, 3, 9, 8                    # SSBO struct
    spv 32, 4, 10, 2, 9
    spv 32, 4, 12, 2, 3
    spv 33, 3, 13, 4                   # void()
    spv 30, 4, 25, 3, 3                # low/high uint product
    spv 32, 4, 14, 7, 3                # Function uint*
    spv 43, 4, 3, 15, 0
    spv 43, 4, 3, 16, 1
    spv 43, 4, 3, 17, WIDTH
    spv 43, 4, 3, 18, HEADER
    spv 59, 4, 7, 2, 1
    spv 59, 4, 10, 11, 2
.equ PRE_SIZE, .-preamble
wide_types:
    spv 21, 4, 26, 64, 0
    spv 43, 4, 3, 27, 32
.equ WIDE_SIZE, .-wide_types
prologue:
    spv 54, 5, 4, 1, 0, 13
    spv 248, 2, 24
    .irp id,32,33,34,35,36,37,38,39,40,41,42,43,44,45,46,47
        spv 59, 5, 14, \id, 7, 15
    .endr
    spv 61, 4, 6, 19, 2
    spv 81, 5, 3, 48, 19, 0
    spv 81, 5, 3, 49, 19, 1
    spv 132, 5, 3, 20, 49, 17
    spv 128, 5, 3, 21, 20, 48
    spv 128, 5, 3, 22, 21, 18
    spv 65, 6, 12, 23, 11, 15, 22
.equ PRO_SIZE, .-prologue
binary_ops: .long 0,128,130,132,199,197,198,196,194

.bss
.balign 16
# Constants grow downward, instructions upward. Each IR record needs
# at most 3 constants and fewer than 64 instruction words.
.zero PRE_SIZE + 8 + WIDE_SIZE + MAX_OPS * 3 * 16
code_start: .zero 1024 + MAX_OPS * 64 * 4
merge_ids: .zero MAX_IF * 4
module: .zero 8
module_size: .zero 4
tier: .zero 4
extracts: .zero 4
selects: .zero 4
wide_products: .zero 4
predicate: .zero 4
hits: .zero MAX_IF * 4

# rdi = code cursor, rsi = constant cursor, r8d = next free ID.
.macro emit words:vararg
    .irp word,\words
        mov dword ptr [rdi], \word
        add rdi, 4
    .endr
.endm
.text
constant:
    sub rsi, 16
    mov dword ptr [rsi], 0x4002b
    mov dword ptr [rsi+4], 3
    mov [rsi+8], r8d
    mov [rsi+12], eax
    mov eax, r8d
    inc r8d
    ret

# eax = operand, edx = literal. Return SSA ID in eax.
load_id:
    cmp eax, IMM
    jne .Lreg_id
    mov eax, edx
    jmp constant
.Lreg_id:
    add eax, 32
    cmp eax, 48
    jae .Lloaded
    emit 0x4003d,3,r8d,eax
    mov eax, r8d
    inc r8d
.Lloaded:
    ret

function compile
    mov [tier], edi                   # 0 = profile, 1 = optimized
    mov dword ptr [extracts], 0
    mov dword ptr [selects], 0
    mov dword ptr [wide_products], 0
    mov edi, offset code_start
    mov esi, offset prologue
    mov ecx, PRO_SIZE
    rep movsb
    mov esi, offset code_start
    mov r8d, 64
    mov ebx, 0
.Luniform:
    mov eax, ebx
    call constant
    emit 0x60041,12,r8d,11,15,eax
    lea eax, [rbx+50]
    emit 0x4003d,3,eax,r8d
    inc r8d
    inc ebx
    cmp ebx, 6
    jb .Luniform
    mov r12d, offset ir
    xor r13d, r13d
.Llower:
    mov ebx, [r12]
    cmp ebx, OP_END
    je .Lmerge
    mov eax, [r12+SRC_A]
    mov edx, [r12+LIT_A]
    call load_id
    mov r14d, eax
    cmp ebx, OP_OUT
    je .Lfinish
    cmp ebx, OP_MOV
    je .Lwrite_id
    mov eax, [r12+SRC_B]
    mov edx, [r12+LIT_B]
    call load_id
    mov r15d, eax
    cmp ebx, OP_IF
    je .Lbranch
    cmp ebx, OP_MULHI
    je .Lhigh_product

    # Fuse shr d,a,k / and d,d,(2^n-1) if the field fits.
    cmp ebx, OP_SHR
    jne .Lbinary
    cmp dword ptr [tier], 1
    jne .Lbinary
    cmp dword ptr [r12+STRIDE], OP_AND
    jne .Lbinary
    mov eax, [r12+DST]
    cmp [r12+STRIDE+DST], eax
    jne .Lbinary
    cmp [r12+STRIDE+SRC_A], eax
    jne .Lbinary
    cmp dword ptr [r12+STRIDE+SRC_B], IMM
    jne .Lbinary
    mov eax, [r12+STRIDE+LIT_B]
    test eax, eax
    jz .Lbinary
    lea ecx, [rax+1]
    test eax, ecx
    jnz .Lbinary
    bsr eax, eax
    inc eax
    mov ecx, [r12+LIT_B]
    add ecx, eax
    cmp ecx, 32
    ja .Lbinary
    call constant
    emit 0x600cb,3,r8d,r14d,r15d,eax
    inc dword ptr [extracts]
    add r12, STRIDE
    jmp .Lresult
.Lhigh_product:
    # With Int64, reuse the full product when both halves are requested.
    # Only fuse if the first destination does not overwrite an operand.
    cmp dword ptr [int64_supported], 0
    je .Lextended
    cmp dword ptr [tier], 1
    jne .Lextended
    cmp dword ptr [r12+STRIDE], OP_MUL
    jne .Lextended
    mov eax, [r12+DST]
    cmp eax, [r12+SRC_A]
    je .Lextended
    cmp eax, [r12+SRC_B]
    je .Lextended
    mov rdx, [r12+SRC_A]
    cmp rdx, [r12+STRIDE+SRC_A]
    jne .Lextended
    mov rdx, [r12+LIT_A]
    cmp rdx, [r12+STRIDE+LIT_A]
    jne .Lextended
    inc dword ptr [wide_products]
    emit 0x40071,26,r8d,r14d
    mov r14d, r8d
    inc r8d
    emit 0x40071,26,r8d,r15d
    mov r15d, r8d
    inc r8d
    emit 0x50084,26,r8d,r14d,r15d
    mov r14d, r8d
    inc r8d
    emit 0x500c2,26,r8d,r14d,27
    mov r15d, r8d
    inc r8d
    emit 0x40071,3,r8d,r15d
    add eax, 32
    emit 0x3003e,eax,r8d
    inc r8d
    add r12, STRIDE
    emit 0x40071,3,r8d,r14d
    jmp .Lresult
.Lextended:
    emit 0x50097,25,r8d,r14d,r15d     # OpUMulExtended
    mov edx, r8d
    inc r8d
    emit 0x50051,3,r8d,edx,1
    jmp .Lresult
.Lbinary:
    mov eax, [binary_ops+rbx*4]
    or eax, 0x50000
    emit eax,3,r8d,r14d,r15d
.Lresult:
    mov r14d, r8d
    inc r8d
.Lwrite_id:
    mov eax, [r12+DST]
    add eax, 32
    mov ecx, [predicate]
    test ecx, ecx
    jz .Lstore_id
    # Predicated single assignment. Preserve the old value on false.
    emit 0x4003d,3,r8d,eax
    mov edx, r8d
    inc r8d
    emit 0x600a9,3,r8d,ecx,r14d,edx
    mov r14d, r8d
    inc r8d
    mov dword ptr [predicate], 0
    add r12, STRIDE                   # skip end
.Lstore_id:
    emit 0x3003e,eax,r14d
    jmp .Lnext_ir
.Lbranch:
    emit 0x500b0,5,r8d,r14d,r15d      # OpULessThan
    mov ecx, r8d
    inc r8d
    mov ebx, [r12+SITE]
    cmp dword ptr [tier], 1
    jne .Lstructured
    lea eax, [r12+STRIDE*3]
    cmp eax, [r12+AFTER]
    jne .Lstructured
    cmp dword ptr [r12+STRIDE], OP_IF
    jae .Lstructured
    mov eax, [hits+rbx*4]
    cmp eax, PIXELS/10
    jb .Lstructured
    cmp eax, PIXELS*9/10
    ja .Lstructured
    inc dword ptr [selects]
    mov [predicate], ecx
    jmp .Lnext_ir
.Lstructured:
    mov [merge_ids+r13*4], r8d
    inc r13d
    lea edx, [r8+1]
    emit 0x300f7,r8d,0
    emit 0x400fa,ecx,edx,r8d
    emit 0x200f8,edx
    add r8d, 2
    cmp dword ptr [tier], 0
    jne .Lnext_ir
    lea eax, [rbx+8]
    call constant
    emit 0x60041,12,r8d,11,15,eax
    mov ecx, r8d
    inc r8d
    emit 0x700ea,3,r8d,ecx,16,15,16  # atomicAdd(counter,1)
    inc r8d
    jmp .Lnext_ir
.Lmerge:
    dec r13d
    mov eax, [merge_ids+r13*4]
    emit 0x200f9,eax
    emit 0x200f8,eax
.Lnext_ir:
    add r12, STRIDE
    jmp .Llower
.Lfinish:
    emit 0x3003e,23,r14d,0x100fd,0x10038
    sub rsi, PRE_SIZE
    cmp dword ptr [wide_products], 0
    je .Lheader
    sub rsi, 8 + WIDE_SIZE
.Lheader:
    mov [module], rsi
    sub rdi, rsi
    mov [module_size], edi
    mov rdi, rsi
    mov esi, offset preamble
    mov ecx, memory_model-preamble
    rep movsb
    cmp dword ptr [wide_products], 0
    je .Lcommon_types
    emit 0x20011,11                    # OpCapability Int64
.Lcommon_types:
    mov ecx, PRE_SIZE-(memory_model-preamble)
    rep movsb
    cmp dword ptr [wide_products], 0
    je .Lbound
    mov esi, offset wide_types
    mov ecx, WIDE_SIZE
    rep movsb
.Lbound:
    mov rax, [module]
    mov [rax+12], r8d
    return
