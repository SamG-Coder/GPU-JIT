# One instruction per line. An operand indexes values[] or carries an
# immediate in a separate word, so every uint32 constant is representable.
.equ OP_MOV, 0
.equ OP_ADD, 1
.equ OP_SUB, 2
.equ OP_MUL, 3
.equ OP_AND, 4
.equ OP_OR, 5
.equ OP_XOR, 6
.equ OP_SHL, 7
.equ OP_SHR, 8
.equ OP_MULHI, 9
.equ OP_IF, 10
.equ OP_END, 11
.equ OP_OUT, 12
.equ DST, 4
.equ SRC_A, 8
.equ SRC_B, 12
.equ LIT_A, 16
.equ LIT_B, 20
.equ AFTER, 24
.equ SITE, 28
.equ STRIDE, 32

.section .rodata
op_names: .asciz "mov","add","sub","mul","and","or","xor","shl","shr","mulhi","iflt","end","out",""
reg_names: .asciz "r0","r1","r2","r3","r4","r5","r6","r7","r8","r9","r10","r11","r12","r13","r14","r15","x","y","tick","px","py","gx","gy","score",""
mode_read: .asciz "rb"
parse_error: .asciz "Invalid instruction or block near line %u\n"
file_error: .asciz "Cannot read kernel (expected 1..65535 bytes of text)"
.bss
ir: .zero STRIDE * MAX_OPS
blocks: .zero MAX_IF * 8
site_count: .zero 4
line_number: .zero 4
next_line: .zero 8
next_token: .zero 8
number_end: .zero 8
source: .zero 65536

# Find an exact token in a double-NUL terminated dictionary.
.text
lookup:
    xor eax, eax
.Ltry_name:
    xor ecx, ecx
.Lletter:
    mov dl, [rsi+rcx]
    cmp dl, [rdi+rcx]
    jne .Lskip
    inc ecx
    test dl, dl
    jnz .Lletter
    ret
.Lskip:
    inc rsi
    cmp byte ptr [rsi-1], 0
    jne .Lskip
    inc eax
    cmp byte ptr [rsi], 0
    jne .Ltry_name
    mov eax, -1
    ret

token:
    mov rdi, [next_token]
first_token:
    xor eax, eax
.Lscan_token:
    mov dl, [rdi]
    test dl, dl
    jz .Ltoken_end
    cmp dl, ' '
    je .Ldelimiter
    cmp dl, ','
    je .Ldelimiter
    cmp dl, 9
    je .Ldelimiter
    cmp dl, 13
    je .Ldelimiter
    test rax, rax
    cmovz rax, rdi
    inc rdi
    jmp .Lscan_token
.Ldelimiter:
    mov byte ptr [rdi], 0
    inc rdi
    test rax, rax
    jz .Lscan_token
.Ltoken_end:
    mov [next_token], rdi
    ret

# Return register index in eax and literal in edx. Reject signed values,
# trailing junk and values wider than a word.
function operand
    call token
    test rax, rax
    jz .Lbad_arg
    mov rbx, rax
    mov rdi, rax
    mov esi, offset reg_names
    call lookup
    xor edx, edx
    cmp eax, IMM
    jb .Larg_done
    movzx eax, byte ptr [rbx]
    sub eax, '0'
    cmp eax, 9
    ja .Lbad_arg
    mov edx, 10
    cmp word ptr [rbx], 0x7830
    jne .Lnumber
    mov edx, 16
.Lnumber:
    mov rdi, rbx
    mov esi, offset number_end
.ifdef WINDOWS
    host _strtoui64
.else
    host strtoul
.endif
    mov rcx, [number_end]
    cmp byte ptr [rcx], 0
    jne .Lbad_arg
    mov edx, eax
    cmp rax, rdx
    jne .Lbad_arg
    mov eax, IMM
    jmp .Larg_done
.Lbad_arg:
    mov eax, -1
.Larg_done:
    return

# Read either source text or a raw SASS stream. A full buffer means
# oversized input. Leave room for the text parser's trailing NUL.
function read_source
    mov esi, offset mode_read
    host fopen
    test rax, rax
    jz .Lread_empty
    mov rbx, rax
    mov rcx, rax
    mov edi, offset source
    mov esi, 1
    mov edx, 65536
    host fread
    mov r12, rax
    mov rdi, rbx
    host ferror
    mov r13d, eax
    mov rdi, rbx
    host fclose
    test r13d, r13d
    jnz .Lread_empty
    cmp r12, 65536
    jae .Lread_empty
    mov eax, r12d
    return
.Lread_empty:
    xor eax, eax
    return

function parse
    call read_source
    test eax, eax
    jz .Lread_fail
    mov edx, eax
    mov edi, offset source
    xor esi, esi
    host memchr
    test rax, rax
    jnz .Lread_fail
    mov qword ptr [next_line], offset source
    mov r12d, offset ir
    xor r13d, r13d                  # nesting depth
    xor r14d, r14d                  # saw out
.Lline:
    mov rbx, [next_line]
    test rbx, rbx
    jz .Leof
    inc dword ptr [line_number]
    mov rdi, rbx
    mov esi, 10
    host strchr
    test rax, rax
    jz .Llast_line
    mov byte ptr [rax], 0
    inc rax
.Llast_line:
    mov [next_line], rax
    mov rdi, rbx
    mov esi, '#'
    host strchr
    test rax, rax
    jz .Lstart_token
    mov byte ptr [rax], 0
.Lstart_token:
    mov rdi, rbx
    call first_token
    test rax, rax
    jz .Lline
    test r14d, r14d
    jnz .Lsyntax
    cmp r12, offset ir + MAX_OPS * STRIDE
    jae .Lsyntax
    mov rdi, rax
    mov esi, offset op_names
    call lookup
    mov r15d, eax
    mov [r12], eax
    cmp eax, OP_OUT
    ja .Lsyntax
    je .Lout
    cmp eax, OP_END
    je .Lend
    cmp eax, OP_IF
    je .Lif
    call operand
    cmp eax, 16
    jae .Lsyntax
    mov [r12+DST], eax
    jmp .Larg_a
.Lout:
    test r13d, r13d
    jnz .Lsyntax
    inc r14d
    jmp .Larg_a
.Lend:
    test r13d, r13d
    jz .Lsyntax
    dec r13d
    mov rax, [blocks+r13*8]
    lea edx, [r12+STRIDE]
    mov [rax+AFTER], edx
    jmp .Lcheck_end
.Lif:
    mov eax, [site_count]
    cmp eax, MAX_IF
    jae .Lsyntax
    mov [r12+SITE], eax
    inc dword ptr [site_count]
    mov [blocks+r13*8], r12
    inc r13d
.Larg_a:
    call operand
    cmp eax, IMM
    ja .Lsyntax
    mov [r12+SRC_A], eax
    mov [r12+LIT_A], edx
    cmp r15d, OP_MOV
    je .Lcheck_end
    cmp r15d, OP_OUT
    je .Lcheck_end
    call operand
    cmp eax, IMM
    ja .Lsyntax
    mov [r12+SRC_B], eax
    mov [r12+LIT_B], edx
    cmp r15d, OP_SHL
    jb .Lcheck_end
    cmp r15d, OP_SHR
    ja .Lcheck_end
    cmp eax, IMM
    jne .Lsyntax
    cmp edx, 31
    ja .Lsyntax
.Lcheck_end:
    call token
    test rax, rax
    jnz .Lsyntax
    add r12, STRIDE
    jmp .Lline
.Leof:
    test r14d, r14d
    jz .Lsyntax
    xor eax, eax
    return
.Lsyntax:
    mov edi, offset parse_error
    mov esi, [line_number]
    xor eax, eax
    host printf
    mov eax, 1
    return
.Lread_fail:
    mov edi, offset file_error
    host puts
    mov eax, 1
    return

# Scalar reference for profiling and the CPU preview.
.section .rodata
handlers: .quad .Lstore,.Ladd,.Lsub,.Lmul,.Land,.Lor,.Lxor,.Lshl,.Lshr,.Lmulhi,.Ltest,.Ladvance,.Lpixel
function reference
    mov edi, offset hits
    xor eax, eax
    mov ecx, MAX_IF
    rep stosd
    mov r12d, offset frame
    mov rsi, offset inputs
    mov rdi, offset values+18*4
    mov ecx, 6
    rep movsd
    mov dword ptr [values+17*4], 0
.Lrow:
    mov dword ptr [values+16*4], 0
.Lcolumn:
    mov edi, offset values
    mov ecx, 8
    xor eax, eax
    rep stosq
    mov esi, offset ir
.Lexecute:
    mov eax, [rsi+SRC_A]
    mov ecx, [rsi+SRC_B]
    mov edx, [values+rax*4]
    cmp eax, IMM
    cmove edx, [rsi+LIT_A]
    mov eax, [values+rcx*4]
    cmp ecx, IMM
    cmove eax, [rsi+LIT_B]
    mov ecx, eax
    mov eax, [rsi]
    jmp [handlers+rax*8]
.Ladd:
    add edx, ecx
    jmp .Lstore
.Lsub:
    sub edx, ecx
    jmp .Lstore
.Lmul:
    imul edx, ecx
    jmp .Lstore
.Lmulhi:
    mov eax, edx
    mul ecx
    jmp .Lstore
.Land:
    and edx, ecx
    jmp .Lstore
.Lor:
    or edx, ecx
    jmp .Lstore
.Lxor:
    xor edx, ecx
    jmp .Lstore
.Lshl:
    shl edx, cl
    jmp .Lstore
.Lshr:
    shr edx, cl
    jmp .Lstore
.Ltest:
    cmp edx, ecx
    jae .Lskip_block
    mov eax, [rsi+SITE]
    inc dword ptr [hits+rax*4]
    jmp .Ladvance
.Lskip_block:
    mov esi, [rsi+AFTER]
    jmp .Lexecute
.Lstore:
    mov eax, [rsi+DST]
    mov [values+rax*4], edx
.Ladvance:
    add esi, STRIDE
    jmp .Lexecute
.Lpixel:
    mov [r12], edx
    add r12, 4
    inc dword ptr [values+16*4]
    cmp dword ptr [values+16*4], WIDTH
    jb .Lcolumn
    inc dword ptr [values+17*4]
    cmp dword ptr [values+17*4], HEIGHT
    jb .Lrow
    return
