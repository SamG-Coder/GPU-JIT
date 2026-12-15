# Read-only Windows Plug and Play discovery. No GPU driver API is used.
.section .rodata
pci_bus: .asciz "PCI"
desktop_id: .ascii "PCI\\VEN_10DE&DEV_2C02"
.equ ID_LENGTH, .-desktop_id
found_msg: .asciz "RTX 5080 desktop detected (10DE:2C02), target SM120"
absent_msg: .asciz "RTX 5080 desktop (10DE:2C02) absent"
pnp_error: .asciz "PCI device enumeration failed (CONFIGRET %u)\n"
.bss
id_bytes: .zero 4
.text
.equ PRESENT_PCI, 0x101

function probe
    mov edi, offset id_bytes
    mov esi, offset pci_bus
    mov edx, PRESENT_PCI
    host CM_Get_Device_ID_List_SizeA
    test eax, eax
    jnz .Lpnp_fail
    mov edi, [id_bytes]
    host malloc
    test rax, rax
    jz .Lpnp_alloc
    mov r12, rax
    mov edi, offset pci_bus
    mov rsi, r12
    mov edx, [id_bytes]
    mov ecx, PRESENT_PCI
    host CM_Get_Device_ID_ListA
    mov ebx, eax
    test ebx, ebx
    jnz .Lpnp_read_fail
    mov r13, r12
.Lpci_id:
    cmp byte ptr [r13], 0
    je .Lmissing
    mov rdi, r13
    mov esi, offset desktop_id
    mov edx, offset ID_LENGTH
    host _strnicmp
    test eax, eax
    jz .Lfound
    mov rdi, r13
    host strlen
    lea r13, [r13+rax+1]
    jmp .Lpci_id
.Lmissing:
    mov ebx, 1
    mov edi, offset absent_msg
    jmp .Lpnp_result
.Lfound:
    mov edi, offset found_msg
.Lpnp_result:
    host puts
    mov rdi, r12
    host free
    mov eax, ebx
    return
.Lpnp_read_fail:
    mov rdi, r12
    host free
    mov eax, ebx
    jmp .Lpnp_fail
.Lpnp_alloc:
    mov eax, 2                          # CR_OUT_OF_MEMORY
.Lpnp_fail:
    mov esi, eax
    mov edi, offset pnp_error
    xor eax, eax
    host printf
    mov eax, 2
    return
