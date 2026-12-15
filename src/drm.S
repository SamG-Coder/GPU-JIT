# Linux x86-64 DRM UAPI. Each candidate gets a dedicated fd. Closing it
# releases every GEM handle, including objects left by a failed mapping.
# The mapped buffer is CPU staging for readback and presentation.
.equ DRM_VERSION,       0xc0406400
.equ AMDGPU_CREATE,     0xc0206440
.equ AMDGPU_MMAP,       0xc0086441
.equ I915_CREATE,       0xc010645b
.equ I915_MMAP_OFFSET,  0xc0206464
.equ XE_DEVICE_QUERY,   0xc0286440
.equ XE_CREATE,         0xc0386441
.equ XE_MMAP_OFFSET,    0xc0286442
.equ NOUVEAU_NEW,       0xc0306480
.equ MAP_BYTES, (FRAME_BYTES + 65535) & -65536
.section .rodata
render_node: .asciz "/dev/dri/renderD%u"
driver_names: .asciz "nouveau","i915","xe","amdgpu",""
drivers: .quad nouveau,i915,xe,amdgpu
mapped_msg: .asciz "Staging: %s (%s)\n"
host_msg: .asciz "Staging: system RAM"
.bss
node: .zero 64
driver: .zero 32
.balign 8
request: .zero 64
regions: .zero 4096

.text
clear_request:
    mov edi, offset request
    xor eax, eax
    mov ecx, 8
    rep stosq
    ret
# r12d holds the open node throughout each backend.
drm_ioctl:
    mov edi, r12d
    mov edx, offset request
    xor eax, eax
    jmp ioctl

function staging_init
    mov ebx, 128
.Lnode:
    mov edi, offset node
    mov esi, 64
    mov edx, offset render_node
    mov ecx, ebx
    xor eax, eax
    call snprintf
    mov edi, offset node
    mov esi, 0x80002                  # O_RDWR | O_CLOEXEC
    xor eax, eax
    call open
    test eax, eax
    js .Lnext_node
    mov r12d, eax
    call clear_request
    mov qword ptr [request+16], 31
    mov qword ptr [request+24], offset driver
    mov esi, DRM_VERSION
    call drm_ioctl
    test eax, eax
    jnz .Lclose_node
    mov rax, [request+16]
    cmp rax, 31
    ja .Lclose_node
    mov byte ptr [driver+rax], 0
    mov edi, offset driver
    mov esi, offset driver_names
    call lookup
    cmp eax, 3
    ja .Lclose_node
    mov r13d, eax
    call clear_request
    call [drivers+r13*8]
    cmp rax, -1
    je .Lclose_node
    mov r9, rax
    mov r8d, r12d
    mov ecx, 1                        # MAP_SHARED
    mov edx, 3                        # PROT_READ | PROT_WRITE
    mov esi, MAP_BYTES
    xor edi, edi
    call mmap
    cmp rax, -1
    je .Lclose_node
    mov [frame], rax
    mov edi, offset mapped_msg
    mov esi, offset node
    mov edx, offset driver
    xor eax, eax
    call printf
.Lclose_node:
    mov edi, r12d
    call close
    cmp qword ptr [frame], offset fallback
    jne .Lstaged
.Lnext_node:
    inc ebx
    cmp ebx, 192
    jb .Lnode
    mov edi, offset host_msg
    call puts
.Lstaged:
    return

staging_close:
    mov rdi, [frame]
    cmp rdi, offset fallback
    je .Lhost
    mov esi, MAP_BYTES
    jmp munmap
.Lhost:
    ret

# Backends return an mmap offset, or -1 on failure. The request
# layout changes between calls even on the same driver.
function nouveau
    mov dword ptr [request+4], 12     # GART | MAPPABLE
    mov qword ptr [request+8], MAP_BYTES
    mov esi, NOUVEAU_NEW
    call drm_ioctl
    test eax, eax
    jnz .Lmap_fail
    mov rax, [request+24]             # info.map_handle
    return

function amdgpu
    mov qword ptr [request], MAP_BYTES
    mov qword ptr [request+8], 4096
    mov qword ptr [request+16], 2     # GTT
    mov esi, AMDGPU_CREATE
    call drm_ioctl
    test eax, eax
    jnz .Lmap_fail
    # The create output and mmap input both begin with the handle.
    mov dword ptr [request+4], 0
    mov esi, AMDGPU_MMAP
    call drm_ioctl
    test eax, eax
    jnz .Lmap_fail
    mov rax, [request]
    return

function i915
    mov qword ptr [request], MAP_BYTES
    mov esi, I915_CREATE
    call drm_ioctl
    test eax, eax
    jnz .Lmap_fail
    mov ebx, [request+8]
    call clear_request
    mov [request], ebx
    mov qword ptr [request+16], 2     # write-back on integrated GPUs
    mov esi, I915_MMAP_OFFSET
    call drm_ioctl
    test eax, eax
    jz .Li915_ok
    mov qword ptr [request+16], 4     # fixed caching on discrete GPUs
    mov esi, I915_MMAP_OFFSET
    call drm_ioctl
    test eax, eax
    jnz .Lmap_fail
.Li915_ok:
    mov rax, [request+8]
    return

function xe
    mov dword ptr [request+8], 1      # XE_DEVICE_QUERY_MEM_REGIONS
    mov esi, XE_DEVICE_QUERY
    call drm_ioctl
    test eax, eax
    jnz .Lmap_fail
    mov ebx, [request+12]
    cmp ebx, 4096
    ja .Lmap_fail
    cmp ebx, 96
    jb .Lmap_fail
    mov qword ptr [request+16], offset regions
    mov esi, XE_DEVICE_QUERY
    call drm_ioctl
    test eax, eax
    jnz .Lmap_fail
    mov edx, [regions]
    mov eax, 8
.Lfind_sysmem:
    test edx, edx
    jz .Lmap_fail
    lea ecx, [rax+88]
    cmp ecx, ebx
    ja .Lmap_fail
    cmp word ptr [regions+rax], 0
    je .Lsysmem
    mov eax, ecx
    dec edx
    jmp .Lfind_sysmem
.Lsysmem:
    movzx ecx, word ptr [regions+rax+2]
    cmp ecx, 32
    jae .Lmap_fail
    mov ebx, 1
    shl ebx, cl
    call clear_request
    mov qword ptr [request+8], MAP_BYTES
    mov [request+16], ebx
    mov word ptr [request+32], 1      # XE_GEM_CPU_CACHING_WB
    mov esi, XE_CREATE
    call drm_ioctl
    test eax, eax
    jnz .Lmap_fail
    mov ebx, [request+28]
    call clear_request
    mov [request+8], ebx
    mov esi, XE_MMAP_OFFSET
    call drm_ioctl
    test eax, eax
    jnz .Lmap_fail
    mov rax, [request+16]
    return
.Lmap_fail:
    mov rax, -1
    return
