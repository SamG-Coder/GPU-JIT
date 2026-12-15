# Luma

Luma is a Linux x86-64 game engine prototype written in GNU assembly with Intel syntax. Its sample game, Relay, runs a custom assembly program for every pixel. The runtime compiles that program into SPIR-V in memory, profiles its branches, and tests a specialized version on the active OpenGL device.

## Run Relay

On Debian or Ubuntu, install `build-essential`, `libegl1`, `libgl1`, `libx11-6` and an OpenGL implementation for your device. Mesa's `libgl1-mesa-dri` and `libegl-mesa0` provide software rendering for headless tests.

Run from the project root.

```sh
make
./build/luma play
```

Steer with **WASD** or the **arrow keys**. Collect gold beacons to increase the score in the title bar. Press **Esc** to exit. Relay draws at 480×270 and presents at 960×540 on a 24-bit X11 display.

## Test the compiler

```sh
make test
./build/luma verify examples/relay.luma
./build/luma frame examples/relay.luma build/compute.ppm
./build/luma cpu examples/relay.luma build/reference.ppm
cmp build/compute.ppm build/reference.ppm
```

`verify` requires OpenGL 4.3 compute and `GL_ARB_gl_spirv`. It checks the profiling and optimized kernels against the scalar interpreter, then changes the game inputs and checks the optimized code again. It exits with an error when compute or specialization fails. The `frame` and `play` commands can fall back to the interpreter. All modes dynamically link EGL, GL, X11 and libc.

Check the **Compute device** line for the actual renderer. Mesa llvmpipe executes the SPIR-V on the CPU. To select a device directly on a headless or multi-GPU host, try `LUMA_EGL_DEVICE=0 ./build/luma verify`. The index refers to EGL device enumeration and can differ from the order reported by other tools.

## Write a kernel

Save this as `bands.luma` and run `./build/luma play bands.luma`.

```asm
# A moving red gradient with a blue lower half
add r0 x tick
shr r0 r0 1
and r0 r0 255
shl r0 r0 16
iflt 134 y
    or r0 r0 0x88
end
out r0
```

Each invocation has 16 zeroed registers (`r0` through `r15`). Read-only inputs are `x`, `y`, `tick`, player coordinates `px py`, beacon coordinates `gx gy`, and `score`. Values are unsigned 32-bit words. Literals accept decimal and `0x` hexadecimal. Arithmetic wraps modulo 2³². Separate operands with whitespace or commas and start comments with `#`.

| Instruction | Result |
| --- | --- |
| `mov d a` | Copy a into d |
| `add d a b`, `sub d a b`, `mul d a b` | Sum, difference or low product |
| `mulhi d a b` | High half of the unsigned 64-bit product |
| `and d a b`, `or d a b`, `xor d a b` | Bitwise operations |
| `shl d a k`, `shr d a k` | Logical shift by an immediate from 0 through 31 |
| `iflt a b` … `end` | Execute the block when a is less than b |
| `out a` | Final top-level instruction, with color in the low 24 bits as `0xRRGGBB` |

The parser accepts up to 65,535 bytes, 512 instructions and 32 conditional blocks per kernel. Branches can nest. The language has no loops or user-accessible pointers.

## Runtime and driver coverage

- `src/language.S` parses source into fixed-size instruction records and implements scalar execution.
- `src/spirv.S` emits SPIR-V 1.0. The first kernel counts entries to every conditional block. For single assignments reached by 10–90% of the frame, the next kernel uses a select. It also recognizes shift-and-mask pairs that fit a bitfield extract.
- `src/compute.S` checks the active device's advertised features. When `GL_ARB_gpu_shader_int64` is available, the compiler can combine adjacent `mulhi` and `mul` operations with identical operands into a single wide product. The runtime compares every output word on the first frame before adopting the new program. Instruction selection is limited to encoded rules. Supporting an unfamiliar opcode requires a new lowering rule.
- `src/drm.S` uses Linux render-node ioctls directly to allocate and map a CPU-visible staging buffer. It handles NVIDIA Nouveau, Intel i915 and Xe, and AMDGPU. Staging uses the first compatible node independently of the compute device, with system RAM as the fallback. NVIDIA's proprietary driver can run the OpenGL compute path with system RAM staging.
- `src/game.S` owns the loop, input, collision checks, scoring, X11 presentation and PPM export.

Linux kernel drivers still manage the hardware. The installed OpenGL driver translates SPIR-V into native instructions and handles command submission. Native vendor instruction encoders, independent command queues, and kernel drivers remain future work.
