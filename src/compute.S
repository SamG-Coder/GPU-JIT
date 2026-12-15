# EGL provides an offscreen context. GL specializes the emitted binary
# for the active device and runs one compute invocation per pixel.
.equ SSBO, 0x90d2
.equ BUFFER_SIZE, FRAME_BYTES+HEADER*4
.section .rodata
egl_cfg: .long 0x3033,1,0x3040,8,0x3038
egl_ctx: .long 0x3098,4,0x30fb,3,0x3038
device_env: .asciz "LUMA_EGL_DEVICE"
device_query: .asciz "eglQueryDevicesEXT"
spirv_ext: .asciz "GL_ARB_gl_spirv"
int64_ext: .asciz "GL_ARB_gpu_shader_int64"
entry: .asciz "main"
renderer_msg: .asciz "Compute device: %s\n"
profile_msg: .asciz "iflt %u: %u / %u invocations\n"
jit_msg: .asciz "Verified JIT: %u bytes, bitfield extracts=%u, selects=%u, wide products=%u\n"
rejected_msg: .asciz "Optimized kernel rejected, retaining baseline"
cpu_msg: .asciz "Using scalar x86-64 renderer"
.bss
display: .zero 8
devices: .zero 16*8
config: .zero 8
context: .zero 8
count: .zero 4
buffer: .zero 4
program: .zero 4
shader: .zero 4
status: .zero 4
log_text: .zero 4096
baseline: .zero FRAME_BYTES
promoted: .zero 4
int64_supported: .zero 4

function compute_init
    # Allow headless and multi-GPU hosts to select a physical EGL device.
    mov edi, offset device_env
    call getenv
    test rax, rax
    jz .Ldefault_display
    mov rdi, rax
    cmp byte ptr [rdi], 0
    je .Lno_compute
    mov esi, offset number_end
    mov edx, 10
    call strtoul
    cmp rax, 16
    jae .Lno_compute
    mov rbx, rax
    mov rcx, [number_end]
    cmp byte ptr [rcx], 0
    jne .Lno_compute
    mov edi, offset device_query
    call eglGetProcAddress
    test rax, rax
    jz .Lno_compute
    mov edi, 16
    mov esi, offset devices
    mov edx, offset count
    call rax
    test eax, eax
    jz .Lno_compute
    cmp ebx, [count]
    jae .Lno_compute
    mov edi, 0x313f                   # EGL_PLATFORM_DEVICE_EXT
    mov rsi, [devices+rbx*8]
    xor edx, edx
    call eglGetPlatformDisplay
    test rax, rax
    jz .Lno_compute
    jmp .Linit_display
.Ldefault_display:
    xor edi, edi
    call eglGetDisplay
    mov [display], rax
    mov rdi, rax
    xor esi, esi
    xor edx, edx
    call eglInitialize
    test eax, eax
    jnz .Legl_ready
    mov edi, 0x31dd                   # EGL_PLATFORM_SURFACELESS_MESA
    xor esi, esi
    xor edx, edx
    call eglGetPlatformDisplay
.Linit_display:
    mov [display], rax
    mov rdi, rax
    xor esi, esi
    xor edx, edx
    call eglInitialize
    test eax, eax
    jz .Lno_compute
.Legl_ready:
    mov edi, 0x30a2
    call eglBindAPI
    test eax, eax
    jz .Lno_compute
    mov rdi, [display]
    mov esi, offset egl_cfg
    mov edx, offset config
    mov ecx, 1
    mov r8d, offset count
    call eglChooseConfig
    test eax, eax
    jz .Lno_compute
    cmp dword ptr [count], 0
    je .Lno_compute
    mov rdi, [display]
    mov rsi, [config]
    xor edx, edx
    mov ecx, offset egl_ctx
    call eglCreateContext
    test rax, rax
    jz .Lno_compute
    mov [context], rax
    mov rcx, rax
    xor esi, esi
    xor edx, edx
    mov rdi, [display]
    call eglMakeCurrent
    test eax, eax
    jz .Lno_compute
    mov edi, 0x1f01
    call glGetString
    mov rsi, rax
    mov edi, offset renderer_msg
    xor eax, eax
    call printf
    mov edi, 0x821d
    mov esi, offset count
    call glGetIntegerv
    xor ebx, ebx
    xor r12d, r12d
.Lscan_ext:
    cmp ebx, [count]
    jae .Lfeatures
    mov edi, 0x1f03
    mov esi, ebx
    call glGetStringi
    mov r13, rax
    mov rdi, rax
    mov esi, offset spirv_ext
    call strcmp
    test eax, eax
    jnz .Lcheck_wide
    mov r12d, 1
.Lcheck_wide:
    mov rdi, r13
    mov esi, offset int64_ext
    call strcmp
    test eax, eax
    jnz .Ladvance_ext
    mov dword ptr [int64_supported], 1
.Ladvance_ext:
    inc ebx
    jmp .Lscan_ext
.Lfeatures:
    test r12d, r12d
    jz .Lno_compute
    mov edi, 1
    mov esi, offset buffer
    call glGenBuffers
    mov edi, SSBO
    xor esi, esi
    mov edx, [buffer]
    call glBindBufferBase
    mov edi, SSBO
    mov esi, BUFFER_SIZE
    xor edx, edx
    mov ecx, 0x88ea
    call glBufferData
    call glGetError
    test eax, eax
    jnz .Lno_compute
    xor edi, edi
    call build_program
    mov [program], eax
    test eax, eax
    jnz .Lready
.Lno_compute:
    mov edi, offset cpu_msg
    call puts
.Lready:
    return

function build_program
    call compile
    mov edi, 0x91b9                   # GL_COMPUTE_SHADER
    call glCreateShader
    mov [shader], eax
    mov edi, 1
    mov esi, offset shader
    mov edx, 0x9551                   # GL_SHADER_BINARY_FORMAT_SPIR_V
    mov rcx, [module]
    mov r8d, [module_size]
    call glShaderBinary
    mov edi, [shader]
    mov esi, offset entry
    xor edx, edx
    xor ecx, ecx
    xor r8d, r8d
    call glSpecializeShaderARB
    mov edi, [shader]
    mov esi, 0x8b81
    mov edx, offset status
    call glGetShaderiv
    cmp dword ptr [status], 1
    jne .Lshader_fail
    call glCreateProgram
    mov ebx, eax
    mov edi, eax
    mov esi, [shader]
    call glAttachShader
    mov edi, ebx
    call glLinkProgram
    mov edi, ebx
    mov esi, 0x8b82
    mov edx, offset status
    call glGetProgramiv
    cmp dword ptr [status], 1
    je .Lshader_done
    mov edi, ebx
    mov esi, 4096
    xor edx, edx
    mov ecx, offset log_text
    call glGetProgramInfoLog
    mov edi, ebx
    call glDeleteProgram
    jmp .Llog
.Lshader_fail:
    mov edi, [shader]
    mov esi, 4096
    xor edx, edx
    mov ecx, offset log_text
    call glGetShaderInfoLog
.Llog:
    mov edi, offset log_text
    call puts
    xor ebx, ebx
.Lshader_done:
    mov edi, [shader]
    call glDeleteShader
    call glGetError
    mov eax, ebx
    return

# edi = linked program, rsi = destination pixels
function dispatch
    mov rbx, rsi
    call glUseProgram
    mov edi, SSBO
    xor esi, esi
    mov edx, HEADER*4
    mov ecx, offset inputs
    call glBufferSubData
    mov edi, WIDTH/16
    mov esi, HEIGHT/2
    mov edx, 1
    call glDispatchCompute
    mov edi, 0x200                    # GL_BUFFER_UPDATE_BARRIER_BIT
    call glMemoryBarrier
    mov edi, SSBO
    mov esi, HEADER*4
    mov edx, FRAME_BYTES
    mov rcx, rbx
    call glGetBufferSubData
    call glGetError
    return

function render
    mov edi, [program]
    test edi, edi
    jz .Lcpu_frame
    mov rsi, [frame]
    call dispatch
    test eax, eax
    jnz .Lfailed_dispatch
    cmp dword ptr [promoted], 0
    jne .Lrender_done

    # Collect one complete frame of per-site counts, then try the
    # specialized instruction sequence against identical input.
    mov edi, SSBO
    mov esi, 8*4
    mov edx, MAX_IF*4
    mov ecx, offset hits
    call glGetBufferSubData
    call glGetError
    test eax, eax
    jnz .Lfailed_dispatch
    xor ebx, ebx
.Lreport_site:
    cmp ebx, [site_count]
    jae .Lpromote
    mov edi, offset profile_msg
    mov esi, ebx
    mov edx, [hits+rbx*4]
    mov ecx, PIXELS
    xor eax, eax
    call printf
    inc ebx
    jmp .Lreport_site
.Lpromote:
    mov dword ptr [promoted], -1
    mov edi, 1
    call build_program
    test eax, eax
    jz .Lrejected
    mov ebx, eax
    mov edi, eax
    mov esi, offset baseline
    call dispatch
    test eax, eax
    jnz .Lbad_candidate
    mov rdi, [frame]
    mov esi, offset baseline
    mov edx, FRAME_BYTES
    call memcmp
    test eax, eax
    jnz .Lbad_candidate
    mov edi, [program]
    call glDeleteProgram
    mov [program], ebx
    mov dword ptr [promoted], 1
    mov edi, offset jit_msg
    mov esi, [module_size]
    mov edx, [extracts]
    mov ecx, [selects]
    mov r8d, [wide_products]
    xor eax, eax
    call printf
    jmp .Lrender_done
.Lbad_candidate:
    mov edi, ebx
    call glDeleteProgram
.Lrejected:
    mov edi, offset rejected_msg
    call puts
    jmp .Lrender_done
.Lfailed_dispatch:
    mov dword ptr [program], 0
    mov edi, offset cpu_msg
    call puts
.Lcpu_frame:
    call reference
.Lrender_done:
    return

function compute_close
    cmp qword ptr [display], 0
    je .Lcompute_done
    cmp qword ptr [context], 0
    je .Lterminate
    mov rdi, [display]
    xor esi, esi
    xor edx, edx
    xor ecx, ecx
    call eglMakeCurrent
    mov rdi, [display]
    mov rsi, [context]
    call eglDestroyContext
.Lterminate:
    mov rdi, [display]
    call eglTerminate
.Lcompute_done:
    return
