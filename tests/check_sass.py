"""Evaluate nvdisasm's SM120 listing for the initial game state.

Optional cross-check with nvdisasm and NumPy. Models integer results for
this encoder's subset, independently of the Luma IR and instruction bits.
"""
import re
import subprocess
import sys
from pathlib import Path

import numpy as np


def check(binary, frame):
    listing = subprocess.check_output(["nvdisasm", "-b", "SM120", binary], text=True)
    index = np.arange(480 * 270, dtype=np.uint64)
    specials = {"SR_TID.X": index % 32, "SR_CTAID.X": index % 480 // 32, "SR_CTAID.Y": index // 480}
    inputs = [0, 153, 194, 346, 160, 0]
    constants = {0x380: 0, **{0x388 + i * 4: n for i, n in enumerate(inputs)}}
    regs = {"RZ": np.uint64(0), "PT": True}
    stored = None
    exited = False

    def value(token):
        if token.startswith("0x"):
            return np.uint64(int(token, 16))
        if token.startswith("-"):
            return np.uint64(1 << 32) - regs[token[1:]]
        return regs[token]

    for line in listing.splitlines():
        if "*/" not in line:
            continue
        text = line.split("*/")[1].strip().rstrip(";").strip()
        conditional = text.startswith("@P0 ")
        op, _, args = text.removeprefix("@P0 ").partition(" ")
        if op == "EXIT":
            exited = True
            break
        dst, *src = args.split(", ")
        if op == "S2R":
            result = specials[src[0]]
        elif op == "LDCU.64":
            assert args == "UR4, c[0x0][0x358]"
            continue
        elif op in ("LDC", "LDC.64"):
            offset = int(re.findall(r"0x[0-9a-f]+", src[0])[-1], 16)
            result = np.uint64(constants[offset])
        elif op == "MOV":
            result = value(src[0])
        elif op == "IADD3":
            result = value(src[2]) + value(src[3]) + value(src[4])
        elif op in ("IMAD.U32", "IMAD.WIDE.U32", "IMAD.HI.U32"):
            result = value(src[0]) * value(src[1]) + value(src[2])
            if op == "IMAD.HI.U32":
                result >>= np.uint64(32)
        elif op == "LOP3.LUT":
            assert src[2] == "RZ" and src[4] == "!PT"
            fn = {"0xc0": np.bitwise_and, "0xfc": np.bitwise_or, "0x3c": np.bitwise_xor}[src[3]]
            result = fn(value(src[0]), value(src[1]))
        elif op == "SHF.L.U32":
            assert src[2] == "RZ"
            result = value(src[0]) << value(src[1])
        elif op == "SHF.R.U32.HI":
            assert src[0] == "RZ"
            result = value(src[2]) >> value(src[1])
        elif op in ("ISETP.LT.U32.AND", "ISETP.NE.U32.AND"):
            compare = np.less if ".LT." in op else np.not_equal
            regs[dst] = compare(value(src[1]), value(src[2])) & value(src[3])
            continue
        elif op == "SEL":
            result = np.where(value(src[2]), value(src[0]), value(src[1]))
        elif op == "STG.E":
            assert dst == "desc[UR4][R24.64]"
            np.testing.assert_array_equal(regs["R24"], index * 4)
            stored = value(src[0])
            continue
        else:
            raise ValueError(text)
        if conditional:
            result = np.where(regs["P0"], result, regs[dst])
        regs[dst] = result & np.uint64(0xffffffff)

    assert exited and stored is not None
    rgb = np.frombuffer(Path(frame).read_bytes().split(b"\n", 3)[3], dtype=np.uint8)
    expected = rgb.reshape(-1, 3).astype(np.uint64) @ np.array([65536, 256, 1], dtype=np.uint64)
    np.testing.assert_array_equal(stored & np.uint64(0xffffff), expected)
    print("Decoded SM120 program matches all 129600 reference pixels and addresses")


if __name__ == "__main__":
    check(*sys.argv[1:])
