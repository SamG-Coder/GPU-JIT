# GPU-JIT

GPU-JIT is a **GPU JIT driver, library and SDK** in development, written in x86-64 assembly. Its goal is to let applications compile kernels at runtime, specialize them using execution profiles and submit native instructions directly to NVIDIA, Intel and AMD GPUs.

**Luma** is the SDK's assembly language and command-line compiler. It emits 128-bit SASS instructions directly for NVIDIA Turing SM75 (T4) and Blackwell SM120 (desktop GeForce RTX 5080). Compilation uses no graphics API or vendor shader compiler.

## What you can use today

| Component | Current capabilities |
| --- | --- |
| JIT compiler | Parse Luma kernels, profile branches on the CPU, specialize conditional moves and fuse eligible multiply-add pairs. |
| Driver | Detect the RTX 5080 on Windows and encode Blackwell launch descriptors, command packets and completion signals offline. T4 support currently covers raw instruction emission. |
| Library | Use the assembly source for parsing, reference execution and native code generation. A public API for embedding these routines is planned. |
| SDK | Compile kernels with the `luma` CLI, inspect raw machine code, package launch images and compare decoded instructions with CPU reference output. |

Direct execution still requires device initialization, memory mapping and queue submission. Intel and AMD backends are planned. [Relay](examples/relay.luma) is a sample kernel used to exercise the toolchain.

## Build the SDK

### Windows x64

Run in PowerShell at the repository root with MinGW-w64 GCC on PATH. The archive build already includes the executable. For LLVM-MinGW use `clang` in place of `gcc`. Both builds use the low image base for the assembly's 32-bit absolute addresses.

```powershell
New-Item -ItemType Directory -Force build | Out-Null
gcc -x assembler '-Wa,--defsym,WINDOWS=1' '-Wl,--image-base,0x400000' -s src/luma.S -o build/luma.exe -lcfgmgr32
.\build\luma.exe probe
.\build\luma.exe emit examples/relay.luma build/relay.bin
.\build\luma.exe pack examples/relay.luma build/relay.img
.\build\luma.exe frame examples/relay.luma build/relay.ppm
.\tests\windows.ps1
```

`probe` reads the Windows Plug and Play device list for the desktop PCI ID 10DE:2C02. Exit codes are 0 for present, 1 for absent and 2 for enumeration failure. The test script checks output hashes, optionally decodes the binary with NVIDIA's `nvdisasm.exe -b SM120`, and runs the PCI check. Device presence and successful disassembly leave hardware execution untested.

### Linux x86-64

Install GCC, GNU Make and the X11 runtime library. Run from the repository root.

```sh
make
./build/luma emit examples/relay.luma build/relay.bin
./build/luma pack examples/relay.luma build/relay.img
make test
```

`make windows` cross-compiles with MinGW-w64. The Linux test suite checks deterministic output, parser failures and edge cases. When SM120-capable `nvdisasm` and Python with NumPy are available, it also models the decoded integer operations, predicates and pixel addresses against the reference frame.

## Target the NVIDIA T4

Use `emit --target=sm75` for Turing. The following commands compile Relay, decode the raw SASS with NVIDIA's disassembler and compare the modeled output to the CPU reference with NumPy. All four commands run offline.

```sh
./build/luma emit --target=sm75 examples/relay.luma build/relay.sm75.bin
nvdisasm -b SM75 build/relay.sm75.bin > build/relay.sm75.sass
./build/luma frame examples/relay.luma build/relay.ppm
python3 tests/check_sass.py build/relay.sm75.bin build/relay.ppm SM75
```

The T4 kernel expects a 64-bit framebuffer pointer at constant buffer 0 offset `0x160` followed by six 32-bit input words at `0x168`. It writes one pixel per thread with `STG.E.SYS`. Both targets use a 15 × 270 grid of 32-thread blocks.

For Blackwell, use `emit --target=sm120` or the default `emit`. The `pack` command produces Blackwell images only.

## Compile a kernel

Save this as `bands.luma`. Each invocation computes one pixel.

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

Run these commands from the repository root. In PowerShell, use `.\build\luma.exe` in place of `./build/luma`.

```sh
./build/luma emit bands.luma build/bands.bin
./build/luma pack bands.luma build/bands.img
./build/luma frame bands.luma build/bands.ppm
```

These commands use the default SM120 target. `emit` writes raw instructions. `pack` adds the launch descriptor and constant buffer. `frame` (alias `cpu`) runs the x86-64 reference interpreter and saves a PPM image. To inspect the emitted instructions, run `nvdisasm -b SM120 build/bands.bin` with an SM120-capable version of NVIDIA's disassembler.

### Luma instruction reference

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

## NVIDIA Blackwell backend

The parser builds fixed-size instruction records. The scalar reference run profiles the first frame, counting pixels that entered each conditional. The SM120 compiler uses these counts to select `SEL` for moves in blocks reached by 10–90% of pixels. It lowers other conditional writes to predicated instructions and saves nested masks in registers. Adjacent multiply and add operations can become `IMAD` when operand aliasing permits. New hardware instructions require explicit encoding rules.

`emit` writes a raw little-endian stream aligned to 128 bytes in length. The program uses a 15 × 270 grid of 32-thread blocks. Each thread writes one 32-bit word to a 480 × 270 framebuffer. By default, `pack` prefixes this code with an **unbound** Blackwell compute launch template.

| Offset | Contents |
| --- | --- |
| 0x000 | 384-byte QMD v5.0 with grid, block, register count and constant buffer size |
| 0x180 | Two PCAS method packets when relocated |
| 0x190 | GPFIFO entry when relocated |
| 0x198 | 64-bit completion word, initially zero |
| 0x200 | Constant buffer 0 (1,024 bytes) |
| 0x600 | Raw SM120 instructions |

CB0 offsets 0x358 and 0x380 hold the global memory descriptor and framebuffer GPU address. The six words at 0x388 hold tick, player x/y, beacon x/y and score. In the unbound template all addresses, the descriptor and the CB0 valid bit are zero.

### Offline relocation

Pass three extra arguments to `pack` for the image GPU virtual address, framebuffer GPU virtual address and opaque 64-bit global memory descriptor. This example uses synthetic values for testing.

```powershell
.\build\luma.exe pack examples/relay.luma build/relay.dispatch '0x1234567800' '0x100001000000' '0x0123456789abcdef'
```

Use nonzero hexadecimal words with a lowercase `0x` prefix. The image must fit below 2⁴⁰ and start on a 256-byte boundary. The 518,400-byte framebuffer must fit below 2⁵⁷, start on a 4-byte boundary and lie outside the image. The compiler checks the layout before opening the output. It treats the descriptor as opaque.

Relocation fills the program, prefetch and CB0 addresses, marks CB0 valid and encodes a release of 1 to the completion word. The FIFO entry points to four words that issue `SEND_PCAS_A` and `SEND_SIGNALING_PCAS2_B` on compute subchannel 1. This assumes an initialized channel and mapped memory. The command writes a file only. The Linux tests decode the fields and check layout errors. Hardware behavior remains unverified.

Direct execution needs a component with exclusive device access to initialize the card and its firmware, create GPU virtual memory mappings and a compute channel, bind the launch image, submit work and check completion. A normal Windows process cannot take control of a display GPU owned by the Windows graphics stack.

## Relay sample

Relay demonstrates the current pixel kernel interface. Its inputs include a frame counter, player position, beacon position and score. The SDK tests use its first frame to check generated instructions against the CPU reference.

On Linux, run `make play` for an interactive CPU preview on a 24-bit X11 display. Steer with WASD or the arrow keys, collect gold beacons and press Escape to exit.

## Hardware references

- [Blackwell compute descriptor fields](https://github.com/NVIDIA/open-gpu-doc/blob/master/classes/compute/clcec0qmd.h)
- [Blackwell compute methods](https://github.com/NVIDIA/open-gpu-doc/blob/master/classes/compute/clcec0.h)
- [FIFO entries and packet headers](https://github.com/NVIDIA/open-gpu-doc/blob/master/classes/host/clc56f.h)
- [NVIDIA compute capabilities](https://developer.nvidia.com/cuda-gpus)
- [NVIDIA GSP firmware and supported PCI IDs](https://github.com/NVIDIA/open-gpu-kernel-modules)
