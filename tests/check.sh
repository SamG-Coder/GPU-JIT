#!/bin/sh
set -eu
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

./build/luma verify
./build/luma cpu examples/relay.luma "$dir/cpu.ppm"
./build/luma frame examples/relay.luma "$dir/compute.ppm" >"$dir/frame.log"
cmp "$dir/cpu.ppm" "$dir/compute.ppm"
sha256sum "$dir/cpu.ppm"

# Cover aliasing, overflow, full-width masks, nesting and predication.
cat >"$dir/edges.luma" <<'EOF'
sub r0 x 500
mulhi r0 r0 0xffffffff
mul r1 r0 0xffffffff
shr r2 r1 0
and r2 r2 0xffffffff
iflt x 240
  iflt y 180
    xor r2 r2 tick
  end
end
shr r3 r1 31
and r3 r3 3
add r4 r2 r3
sub r5 r4 0xffffffff
or r6 r5 score
out r6
EOF
./build/luma verify "$dir/edges.luma" >"$dir/edges.log"
grep -F 'iflt 0: 64800 / 129600' "$dir/edges.log"
grep -F 'iflt 1: 43200 / 129600' "$dir/edges.log"
grep -F 'bitfield extracts=1, selects=1' "$dir/edges.log"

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
