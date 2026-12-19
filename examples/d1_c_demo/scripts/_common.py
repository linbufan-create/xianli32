"""Shared path/constant definitions for the portable D1 C demo example."""
from pathlib import Path

EX = Path(__file__).resolve().parent.parent          # candidate/examples/d1_c_demo
CAND = EX.parents[1]                                 # candidate release root
RTL = CAND / "rtl"
TB = EX / "sim" / "tb_xianli32_d1_c_demo.sv"
EXPECTED_TXT = EX / "expected" / "demo_uart.expected.txt"
ZIG_VERSION = "0.17.1"

RTL_FILES = [
    "xianli32_pkg.sv", "xianli32_dec_pkg.sv", "xianli32_alu.sv", "xianli32_decoder.sv",
    "xianli32_mem.sv", "xianli32_muldiv.sv", "xianli32_mmu.sv", "xianli32_tlb.sv",
    "xianli32_core.sv", "xianli32_bringup_ram.sv", "xianli32_uart16550.sv",
    "xianli32_boot_rom.sv", "xianli32_pic8259.sv", "xianli32_pit8254.sv", "xianli32_soc.sv",
]

CC_FLAGS = [
    "-target", "x86-freestanding-none", "-march=i386", "-O2",
    "-ffreestanding", "-fno-builtin", "-fno-pic", "-fno-pie",
    "-fno-stack-protector", "-fno-asynchronous-unwind-tables",
    "-fno-unwind-tables", "-mno-red-zone", "-mno-sse", "-mno-mmx",
    "-mno-80387", "-msoft-float", "-Wall", "-Wextra",
]
LINK_FLAGS = [
    "-target", "x86-freestanding-none", "-march=i386", "-O2",
    "-nostdlib", "-fno-pic", "-fno-pie", "-no-pie", "-static",
]

BIN_LEN = 3140
BIN_SHA256 = "ac405a9cb1ed907600441d82ef83da1ce38849bde0735850e99185ff5f9439c5"
OUTPUT_LEN = 413
OUTPUT_SHA256 = "80e2afbca7a028c63171541aa33e01af1290545683bc7a723791e544aeb4d178"
END_LINE = "XIANLI32 C DEMO PASS"
NAMES = ["FIB16", "FIB10", "PRIME_CNT", "PRIME_SUM", "SORT_CS", "SORT_MIN",
         "SORT_MAX", "SMUL32_LO", "UMUL_LO", "UMUL_HI", "SMUL64_LO", "SMUL64_HI",
         "SDIV_Q", "SDIV_R", "SDIV_NEG_Q", "SDIV_NEG_R", "UDIV_Q", "UDIV_R",
         "SWITCH_CS", "FUNCPTR_CS", "STRUCT_CS"]
# Independently computed by the D1 host semantic model / native x64 variant.
EXPECTED_WORDS = [0x000003DB, 0x00000037, 0x0000002E, 0x00001083, 0xA9DB4C1F,
                  0x81CF8B52, 0x7F56AB15, 0xB69CF8C0, 0x77740B19, 0x0FD5BDED,
                  0xB69CF8C0, 0xFFFFFFFF, 0xFFFFD7BB, 0xFFFFFFE2, 0xFFFFD7BB,
                  0x0000001E, 0x0004F1B1, 0x00002797, 0xC8C3C847, 0x38E7DEAA,
                  0xC942C760]
EXPECTED_CHECKSUM = 0x095C788E


def fnv1a_words(words):
    h = 2166136261
    for v in words:
        h ^= (v & 0xFFFFFFFF)
        h = (h * 16777619) & 0xFFFFFFFF
    return h


def expected_bytes():
    lines = [f"{n}={v:08X}" for n, v in zip(NAMES, EXPECTED_WORDS)]
    lines += [f"CHECKSUM={EXPECTED_CHECKSUM:08X}", END_LINE]
    return ("\n".join(lines) + "\n").encode("ascii")
