"""Decode the offline Relay dispatch using the NVCEC0 QMD v5 and NVC56F layouts."""
import struct
import sys
from pathlib import Path


dispatch = Path(sys.argv[1]).read_bytes()
template = Path(sys.argv[2]).read_bytes()
base = 0x1234567800
qmd = int.from_bytes(dispatch[:384], "little")


def field(high, low):
    return (qmd >> low) & ((1 << (high - low + 1)) - 1)


assert field(471, 468) == 5
assert field(455, 448) == 0xC0
assert (field(1279, 1248), field(1295, 1280), field(1327, 1312)) == (15, 270, 1)
assert (field(1103, 1088), field(1119, 1104), field(1127, 1120)) == (32, 1, 1)
assert field(1076, 1024) << 4 == base + 0x600
assert field(1936, 1888) << 8 == base + 0x600
assert field(1085, 1077) == (len(dispatch) - 0x600) // 256
assert field(1394, 1344) << 6 == base + 0x200
assert field(1407, 1395) << 4 == 1024
assert field(1859, 1856) == 9  # valid and invalidate
assert field(291, 288) == 13  # enabled, two words, system barrier
assert field(536, 480) == base + 0x198
assert field(607, 544) == 1

fifo, completion = struct.unpack_from("<QQ", dispatch, 0x190)
assert fifo & ((1 << 40) - 1) == base + 0x180
assert fifo >> 42 == 4
assert (fifo >> 41) & 1 == 1
assert completion == 0
for offset, method, argument in [(0x180, 0x2B4, base >> 8), (0x188, 0x2C0, 9)]:
    header, data = struct.unpack_from("<II", dispatch, offset)
    assert header >> 29 == 1
    assert (header >> 16) & 0x1FFF == 1
    assert (header >> 13) & 7 == 1
    assert (header & 0xFFF) << 2 == method
    assert data == argument

assert struct.unpack_from("<Q", dispatch, 0x558)[0] == 0x0123456789ABCDEF
assert struct.unpack_from("<Q", dispatch, 0x580)[0] == 0x100001000000
assert dispatch[0x588:] == template[0x588:]
print("Decoded QMD, push buffer, FIFO entry and completion fields")
