# CPU interpreter for the raw SASS subset emitted by Luma.
# Match every fixed bit, including the scheduling fields. Decode once,
# then reuse the handler list across all threads. No file data is executed.
.section .rodata
bad_sass: .asciz "Cannot read or decode this SM%u raw kernel\n"
verified: .asciz "SM%u: %u pixels match the 32-bit reference\n"
mismatch: .asciz "SM%u: first mismatch at pixel %u\n"
simulated: .asciz "SM%u: simulated on CPU\n"

# Variable fields in each 128-bit encoding. ALU destinations are R0..15.
.equ DEST_REG,  0x00000000000f0000
.equ SOURCE_A,  0x000000001f000000
.equ SOURCE_B,  0x0000001f00000000
.equ ALU_REGS, DEST_REG | SOURCE_A | SOURCE_B
.macro pattern handler, low, high, low_fields, high_fields=0
    .quad \low, (ALU_CONTROL | \high)
    .quad ~(\low_fields), ~(\high_fields)
    .quad \handler
.endm
.macro predicated handler, opcode, high, fields, extra=0
    pattern \handler, \opcode, \high, \fields, \extra
    pattern \handler, (\opcode ^ 0x7000), \high, \fields, \extra
.endm
.equ PATTERN_SIZE, 40
patterns:
    pattern .Lsim_literal, 0x001c7802, 0xf00, 0xffffffff00010000
    predicated .Lsim_mov, 0x7202, 0xf00, (DEST_REG | SOURCE_B)
    predicated .Lsim_add, 0x7210, 0x07ffe0ff, ALU_REGS
    predicated .Lsim_sub, 0x8000000000007210, 0x07ffe0ff, ALU_REGS
    predicated .Lsim_mad, 0x7224, 0x078e00ff, ALU_REGS
    predicated .Lsim_mad, 0x7224, 0x078e0000, ALU_REGS, 0x1f
    predicated .Lsim_and, 0x7212, 0x078ec0ff, ALU_REGS
    predicated .Lsim_or, 0x7212, 0x078efcff, ALU_REGS
    predicated .Lsim_xor, 0x7212, 0x078e3cff, ALU_REGS
    predicated .Lsim_shl, 0x7819, 0x000006ff, ALU_REGS
    predicated .Lsim_shr, 0xff007819, 0x00011600, (DEST_REG | SOURCE_B), 0x1f
    predicated .Lsim_high, 0x7227, 0x078e00ff, ALU_REGS
    pattern .Lsim_wide, 0x001a7225, 0x078e00ff, (SOURCE_A | SOURCE_B)
    pattern .Lsim_sel, 0x7207, 0, ALU_REGS
    pattern .Lsim_sel, 0x000000ff1e207207, 0, 0x001f0000
    pattern .Lsim_lt, 0x720c, 0x03f01070, (SOURCE_A | SOURCE_B)
    pattern .Lsim_nested, 0x720c, 0x00701070, (SOURCE_A | SOURCE_B)
    pattern .Lsim_restore, 0x000000ff2000720c, 0x03f05070, SOURCE_A
patterns_end:

.bss
.balign 16
sim_regs: .zero 256*4                    # R255 (RZ) stays zero
sim_handlers: .zero (CODE_CAPACITY / 16)*8
expected_frame: .zero FRAME_BYTES

# rdi = target profile, rsi = raw stream, edx = byte count.
# The entry, store and exit have fixed semantics. Check their bytes before
# folding them into the grid loop. The store's source is the only variable.
function simulate
    mov r12, rdi
    test edx, 127
    jnz .Lbad_sass
    cmp edx, offset CODE_CAPACITY
    ja .Lbad_sass
    mov ecx, [r12+SM_ENTRY_SIZE]
    mov eax, offset EXIT_BYTES
    add eax, ecx
    cmp edx, eax
    jb .Lbad_sass
    lea r13, [rsi+rdx]
    mov edi, [r12+SM_ENTRY]
    repe cmpsb
    jne .Lbad_sass
    mov r14, rsi                         # first dynamic instruction
    mov ecx, 7                           # at most seven NOPs for alignment
.Lsim_padding:
    cmp qword ptr [r13-16], 0x7918
    jne .Lsim_exit
    mov rax, 0x000fc00000000000
    cmp [r13-8], rax
    jne .Lbad_sass
    sub r13, 16
    dec ecx
    jnz .Lsim_padding
.Lsim_exit:
    sub r13, offset EXIT_BYTES
    cmp r13, r14
    jb .Lbad_sass
    mov edi, [r12+SM_EXIT]
    mov eax, [rdi]
    cmp [r13], eax
    jne .Lbad_sass
    movzx r15d, byte ptr [r13+4]
    cmp r15d, 23
    jbe .Lsim_tail
    cmp r15d, 28                         # literal output
    jne .Lbad_sass
.Lsim_tail:
    lea rsi, [r13+5]
    add rdi, 5
    mov ecx, offset EXIT_BYTES
    sub ecx, 5
    repe cmpsb
    jne .Lbad_sass

    mov rsi, r14
    mov edi, offset sim_handlers
.Ldecode_slot:
    cmp rsi, r13
    je .Lsim_grid
    mov ebx, offset patterns
.Lmatch_pattern:
    mov rax, [rsi]
    xor rax, [rbx]
    test rax, [rbx+16]
    jnz .Lnext_pattern
    mov rax, [rsi+8]
    xor rax, [rbx+8]
    test rax, [rbx+24]
    jz .Lmatched
.Lnext_pattern:
    add rbx, PATTERN_SIZE
    cmp rbx, offset patterns_end
    jb .Lmatch_pattern
    jmp .Lbad_sass
.Lmatched:
    mov rax, [rbx+32]
    cmp dword ptr [r12+SM_VERSION], 70
    jne .Lsave_handler
    cmp rax, offset .Lsim_high
    je .Lbad_sass
.Lsave_handler:
    stosq
    add rsi, 16
    jmp .Ldecode_slot

.Lsim_grid:
    mov r10d, offset sim_regs
    mov edi, offset sim_regs+18*4
    mov esi, offset inputs
    mov ecx, 6
    rep movsd
    mov dword ptr [r10+17*4], 0
    mov r8d, offset frame
.Lsim_row:
    mov dword ptr [r10+16*4], 0
.Lsim_thread:
    xor eax, eax
    mov rdi, r10
    mov ecx, 8
    rep stosq
    # Clear scratch registers and saved predicates between threads.
    lea rdi, [r10+24*4]
    mov ecx, 20
    rep stosq
    mov dword ptr [r10+30*4], 1
    xor r9d, r9d                        # P0
    mov rsi, r14
    mov ebx, offset sim_handlers
.Lsim_issue:
    cmp rsi, r13
    je .Lsim_pixel
    test byte ptr [rsi+1], 0x70          # PT or @P0
    jnz .Lsim_operands
    test r9d, r9d
    jz .Lsim_next
.Lsim_operands:
    movzx r11d, byte ptr [rsi+2]
    movzx eax, byte ptr [rsi+3]
    mov eax, [r10+rax*4]
    movzx ecx, byte ptr [rsi+4]
    mov edx, [r10+rcx*4]
    jmp [rbx]
.Lsim_literal:
    mov eax, [rsi+4]
    jmp .Lsim_write
.Lsim_mov:
    mov eax, edx
    jmp .Lsim_write
.Lsim_add:
    add eax, edx
    jmp .Lsim_write
.Lsim_sub:
    sub eax, edx
    jmp .Lsim_write
.Lsim_mad:
    imul eax, edx
    movzx ecx, byte ptr [rsi+8]
    add eax, [r10+rcx*4]
    jmp .Lsim_write
.Lsim_high:
    mul edx
    mov eax, edx
    jmp .Lsim_write
.Lsim_wide:
    mul edx
    mov [r10+27*4], edx
    jmp .Lsim_write
.Lsim_and:
    and eax, edx
    jmp .Lsim_write
.Lsim_or:
    or eax, edx
    jmp .Lsim_write
.Lsim_xor:
    xor eax, edx
    jmp .Lsim_write
.Lsim_shl:
    shl eax, cl
    jmp .Lsim_write
.Lsim_shr:
    movzx eax, byte ptr [rsi+8]
    mov eax, [r10+rax*4]
    shr eax, cl
    jmp .Lsim_write
.Lsim_lt:
    cmp eax, edx
    setb r9b
    jmp .Lsim_next
.Lsim_nested:
    cmp eax, edx
    setb al
    and r9b, al
    jmp .Lsim_next
.Lsim_restore:
    test eax, eax
    setnz r9b
    jmp .Lsim_next
.Lsim_sel:
    test r9d, r9d
    cmovz eax, edx
.Lsim_write:
    mov [r10+r11*4], eax
.Lsim_next:
    add rsi, 16
    add rbx, 8
    jmp .Lsim_issue
.Lsim_pixel:
    mov eax, [r10+r15*4]
    mov [r8], eax
    add r8, 4
    inc dword ptr [r10+16*4]
    cmp dword ptr [r10+16*4], WIDTH
    jb .Lsim_thread
    inc dword ptr [r10+17*4]
    cmp dword ptr [r10+17*4], HEIGHT
    jb .Lsim_row
    xor eax, eax
    return
.Lbad_sass:
    mov edi, offset bad_sass
    mov esi, [r12+SM_VERSION]
    xor eax, eax
    host printf
    mov eax, 1
    return

# The reference pass has populated both the expected frame and branch counts.
function verify_targets
    mov esi, offset frame
    mov edi, offset expected_frame
    mov ecx, PIXELS
    rep movsd
    mov r12d, offset profiles
.Lverify_target:
    mov rdi, r12
    call compile_sass
    mov rdi, r12
    mov esi, offset native_code
    mov edx, [native_size]
    call simulate
    test eax, eax
    jnz .Lverify_done
    mov esi, offset frame
    mov edi, offset expected_frame
    mov ecx, PIXELS
    repe cmpsd
    jne .Lverify_mismatch
    mov edi, offset verified
    mov esi, [r12+SM_VERSION]
    mov edx, PIXELS
    xor eax, eax
    host printf
    add r12, SM_STRIDE
    cmp r12, offset profiles_end
    jb .Lverify_target
    xor eax, eax
.Lverify_done:
    return
.Lverify_mismatch:
    mov edi, offset mismatch
    mov esi, [r12+SM_VERSION]
    mov edx, PIXELS-1
    sub edx, ecx
    xor eax, eax
    host printf
    mov eax, 1
    return
