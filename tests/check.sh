#!/bin/sh
set -eu
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

sdk=$PWD/build/luma
targets="70 72 75 80 86 87 89 90 100 101 103 120 121"
disassembler=
if command -v nvdisasm >/dev/null && python3 -c 'import numpy' 2>/dev/null; then
    disassembler=$(nvdisasm --help)
fi

check_kernel() {
    ./build/luma frame "$1" "$dir/cpu.ppm"
    ./build/luma verify "$1" >"$dir/verified"
    for sm in $targets; do
        grep -qx "SM$sm: 129600 pixels match the 32-bit reference" "$dir/verified"
        ./build/luma emit --target=sm"$sm" "$1" "$dir/sm$sm.bin"
        # Only the binary is supplied to the simulator. No PATH or source tree.
        (cd "$dir" && PATH= "$sdk" simulate --target=sm"$sm" "sm$sm.bin" "sm$sm.ppm")
        cmp "$dir/sm$sm.ppm" "$dir/cpu.ppm"
        case "$disassembler" in
            *"'SM$sm'"*) python3 tests/check_sass.py "$dir/sm$sm.bin" "$dir/cpu.ppm" "SM$sm" ;;
        esac
    done
    ./build/luma emit "$1" "$dir/raw.bin"
    cmp "$dir/raw.bin" "$dir/sm120.bin"
    ./build/luma pack "$1" "$dir/image.bin"
    dd if="$dir/image.bin" bs=512 skip=3 status=none | cmp - "$dir/raw.bin"
}
check_kernel examples/relay.luma
sha256sum -c <<EOF
c5261bd75004c79f406347042bb11c3154c3500acc9b1004e6c58192df3a088e  $dir/cpu.ppm
29fcc30e59449cdb4bda25758735b2c583721d68f327fad1317f5eee496f72ad  $dir/raw.bin
933765fb786fc829a51f01ff710ba4d49603bc7a12712b1b2043d54d3f5409cb  $dir/sm75.bin
6bd7c918f16bcc8bc90c812b489978154aecc55cb53a726ec2a3bc61548732f0  $dir/image.bin
EOF
./build/luma pack examples/relay.luma "$dir/dispatch.bin" 0x1234567800 0x100001000000 0x0123456789abcdef
if command -v python3 >/dev/null; then
    python3 tests/check_dispatch.py "$dir/dispatch.bin" "$dir/image.bin"
fi

# Reject malformed, overlapping and out-of-range placements before opening output.
bad_layout() {
    result=0
    ./build/luma pack examples/relay.luma "$dir/dispatch.bin" "$@" >"$dir/errors" || result=$?
    test "$result" = 2
}
bad_layout 0x1001 0x200000 0x1
bad_layout 0x1000 0x200001 0x1
bad_layout 0x1000 0x28fc 0x1
bad_layout 0x2000 0x1000 0x1
bad_layout 0xffffffff00 0x200000 0x1
bad_layout 0x1000 0x1fffffffffffffc 0x1
bad_layout 0x1000 0x200000 0x10000000000000000
bad_layout 0x1000 0x200000 0xGG
bad_layout 0x1000 0x200000 0x0
bad_layout 0x1000 0x200000
sha256sum -c <<EOF
e288575103c9589e5d913ade26abf11a788c431e8c5c9f1b42dc181eb4d11937  $dir/dispatch.bin
EOF

# Cover aliasing, overflow, full-width masks, nesting and predication.
check_kernel tests/edges.luma
sha256sum -c <<EOF
c5c4543533db697fbcbc7ebd51aa6da4170f5cd071a4fd60843741631bb34d45  $dir/raw.bin
636261fa49b079229d2bdb62f6c7ec119d45f84427a0ff0325ebb94d144dddab  $dir/sm75.bin
EOF

cp tests/edges.luma "$dir/--draft.luma"
(cd "$dir" && "$sdk" emit --draft.luma draft.bin)
cmp "$dir/draft.bin" "$dir/raw.bin"

# Reject mismatched profiles, malformed bodies and truncated streams before
# opening the output. SM70 and SM75 share a header but differ on IMAD.HI.
bad_binary() {
    result=0
    ./build/luma simulate "$@" "$dir/bad.ppm" >"$dir/errors" || result=$?
    test "$result" = 1
    test ! -e "$dir/bad.ppm"
}
bad_binary "$dir/sm75.bin"
bad_binary --target=sm70 "$dir/sm75.bin"
bad_binary "$dir/image.bin"
head -c 512 "$dir/raw.bin" >"$dir/short.bin"
bad_binary "$dir/short.bin"
cp "$dir/raw.bin" "$dir/corrupt.bin"
printf '\377' | dd of="$dir/corrupt.bin" bs=1 seek=496 conv=notrunc status=none
bad_binary "$dir/corrupt.bin"

# Changing a literal in the binary must change the output without recompiling.
printf 'out 1\n' >"$dir/literal.luma"
./build/luma emit "$dir/literal.luma" "$dir/literal.bin"
printf '\002' | dd of="$dir/literal.bin" bs=1 seek=500 conv=notrunc status=none
printf 'out 2\n' >"$dir/expected.luma"
./build/luma frame "$dir/expected.luma" "$dir/expected.ppm"
./build/luma simulate "$dir/literal.bin" "$dir/literal.ppm"
cmp "$dir/expected.ppm" "$dir/literal.ppm"

result=0
./build/luma emit --target=sm99 examples/relay.luma "$dir/bad.bin" >"$dir/errors" || result=$?
test "$result" = 2
test ! -e "$dir/bad.bin"

reject() {
    printf '%b\n' "$1" >"$dir/bad.luma"
    result=0
    ./build/luma cpu "$dir/bad.luma" "$dir/bad.ppm" >"$dir/errors" || result=$?
    test "$result" = 1
    grep -q 'Invalid instruction' "$dir/errors"
}
reject 'mov px 4\nout px'
reject 'mov r16 5\nout r16'
reject 'out 0x100000000'
reject 'shl r1 x 32\nout r1'
reject 'shr r1 y x\nout r1'
reject 'iflt x 42\nout 2'
reject 'end\nout 0'
reject 'mov r0 5'
reject 'out 1\nout 2'
reject 'out 5 garbage'
reject 'out -1'
echo 'Kernel checks passed'
