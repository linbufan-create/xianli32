# D1: real compiled C on xianli32 (COM1 top-pin smoke)

This example is the accepted **D1 narrow slice**: freestanding 32-bit integer C
compiled by a real toolchain, placed at physical address 0, and executed by the
real xianli32 S4a5 RTL/SoC. The program talks to the 16550-compatible COM1
through real `in`/`out` instructions. The authoritative result is the serial
stream decoded **only from the top-level `uart_txd_o` output pin**.

It is not a boot demonstration, not a Linux/userland demonstration, and not a
claim that every x86 instruction or every RTL feature is covered.

## Layout (published files only)

| Path | Role |
|---|---|
| `src/demo.c` | Frozen C workload and byte-port UART helpers. The only inline asm is two wrappers, `inb` and `outb`. |
| `src/boot.S` | Frozen 53-byte platform adapter: flat ring0 setup, BSS clear, call `c_main`, `hlt`. No demo algorithm lives here. |
| `src/link.ld` | Frozen flat i386 linker script, code at 0, stack top `0x0003F000`, discards unwind sections. |
| `bin/demo.bin` | Frozen accepted flat binary, 3140 bytes, sha256 `ac405a9cb1ed907600441d82ef83da1ce38849bde0735850e99185ff5f9439c5`. |
| `bin/demo.elf` | Frozen accepted ELF32-i386 (20968 bytes) from the original D1 build. |
| `sim/tb_xianli32_d1_c_demo.sv` | Frozen minimal simulation harness: preloads the image into the real SoC and decodes the top UART pin. |
| `expected/demo_uart.expected.txt` | Frozen 413-byte LF-only expected pin stream (23 lines). |
| `scripts/build_guest.py` | Portability wrapper: rebuild the same binary with Zig 0.17.1, verify its exact hash against the frozen binary. |
| `scripts/build_sim.py` | Build this TB with the candidate root's `rtl/` via Verilator. Jobs default to 2. |
| `scripts/run_sim.py` | Run a labelled RTL simulation, keeping raw trace, summary and stdout under the work directory. |
| `scripts/verify_uart.py` | Independent fixed-expectation checker using only top-pin RX records. |
| `scripts/run_demo.py` | Runs clean rebuild, simulation(s), pin verification and run-to-run identity. |

Generated `build/`, logs and temporary simulator objects are **not** part of the
published payload. Use `--work DIR` to put generated files in a validation or
temporary directory. The example scripts locate the clean candidate's shared
`rtl/` through their own file paths. The Zig executable and Verilator install are
caller-supplied parameters, not fixed locations in these example scripts. The
separate historical regression scripts under the candidate root `scripts/` still
depend on host-installed Verilator/MSYS2, NASM (Strawberry or another install)
and Python; see `D2B_CANDIDATE_REPORT.md` section 3.5. Neither the examples nor
that historical report promises that the whole tree is free of absolute paths or
portable to another machine without preparing those host tools.

## Prerequisites and accepted toolchain

The original accepted D1 run used Zig `0.17.1` (`zig cc` = Clang `22.1.8`),
GNU binutils `2.47.20260726`, Verilator `5.054`, and Python `3.15.2` on
Windows. Rebuilding this example needs Python 3, Zig 0.17.1 and Verilator with a
working host C++ compiler for the generated model. GNU binutils are not needed
by the minimal example scripts.

`build_guest.py` pins the Zig version and refuses a different one rather than
silently producing a different toolchain result. Supply the executable with
`--zig PATH`, `ZIG` or `D1_ZIG` (or put `zig` on PATH). Supply Verilator with
`--verilator PATH` or `VERILATOR_BIN`; supply its installation root with
`--verilator-root PATH` or `VERILATOR_ROOT`. In the command examples below,
`<ZIG>`, `<VERILATOR>` and `<VERILATOR_ROOT>` are placeholders for the caller's
own host tool locations; no personal install path is assumed by the example
scripts.

Compiler flags:

```
zig cc -target x86-freestanding-none -march=i386 -O2 -ffreestanding -fno-builtin
  -fno-pic -fno-pie -fno-stack-protector -fno-asynchronous-unwind-tables
  -fno-unwind-tables -mno-red-zone -mno-sse -mno-mmx -mno-80387 -msoft-float
  -Wall -Wextra -c src/demo.c -o demo.o
```

`boot.S` is compiled with the same flags. Link:

```
zig cc -target x86-freestanding-none -march=i386 -O2 -nostdlib -fno-pic -fno-pie
  -no-pie -static -Wl,-T,src/link.ld -Wl,--build-id=none -o demo.elf boot.o demo.o
zig objcopy -O binary demo.elf demo.bin
```

The accepted binary has no unresolved helper symbols, no relocations, and no
x87/SSE/MMX/AVX instructions. Its loadable flat image is 3140 bytes covering
VMA `0x0..0xC44` (`.text` `0x0..0xA46`, `.rodata` `0xA50..0xBB7`, `.data`
`0xBC0..0xC44`, `.bss` follows). The frozen ELF contains debug info. A clean
rebuild from a different build directory produces the **same flat binary**
(same bytes and sha256); the rebuilt ELF can have a different whole-file sha256
because DWARF records the compilation directory. The rebuild script compares
the binary, not the path-dependent debug string.

## Run

From this `examples/d1_c_demo` directory, replace the `<...>` placeholders with
the caller's tool and work locations (choose any work directory outside the
published payload), then run:

```powershell
python scripts\run_demo.py --work '<WORK_ROOT>/d1_validation' --runs 2 --jobs 2 `
  --zig '<ZIG>' `
  --verilator '<VERILATOR>' `
  --verilator-root '<VERILATOR_ROOT>'
```

Equivalent individual steps, useful for inspecting each artifact:

```powershell
python scripts\build_guest.py --work '<WORK_ROOT>/d1_validation' --zig '<ZIG>'
python scripts\build_sim.py --work '<WORK_ROOT>/d1_validation' --jobs 2 --verilator '<VERILATOR>' --verilator-root '<VERILATOR_ROOT>'
python scripts\run_sim.py --work '<WORK_ROOT>/d1_validation' --label run1
python scripts\verify_uart.py --work '<WORK_ROOT>/d1_validation' --label run1
python scripts\run_sim.py --work '<WORK_ROOT>/d1_validation' --label run2
python scripts\verify_uart.py --work '<WORK_ROOT>/d1_validation' --label run2
```

The work directory receives `guest/` (objects, rebuilt ELF/bin/hex),
`obj_d1/` (Verilator output), and `logs/` (`verilator_build.log`,
`compile_c.log`, `compile_boot.log`, `link.log`, `objcopy.log`,
`trace_<label>.log`, `summary_<label>.txt`, `sim_<label>.stdout.log`,
`uart_<label>.bin`, `uart_<label>.txt`, `verify_<label>.json`). Default work is
`examples/d1_c_demo/build`, which is generated and never shipped as evidence.

## What the RTL actually runs

The candidate root's `rtl/xianli32_soc.sv` is instantiated with its real UART
pins and bring-up RAM. The harness parameters are `MEM_AW=16`,
`TRACE_LEVEL=TRACE_FULL`, `UART_DEFAULT_DIVISOR=12`, `BOOT_ROM_ENABLE=0`,
`WAKEABLE_HLT=1`. No RTL is edited and no internal UART signal produces the
authoritative output.

Simulation-only boot substitute (the D1 exemption): while `rst_n` is held low,
the harness writes 785 little-endian words from the rebuilt `demo.image.hex`
through the SoC boot-write port and places a 16-byte reset trampoline at
physical `0xFFFFFFF0..0xFFFFFFFF`:

```
cli; xor ax,ax; mov ss,ax; mov sp,0x7000; mov ds,ax; jmp far 0:0
```

The harness also poisons the 100-byte BSS clear span `0xC44..0xCA7` with
`0xA5`. After reset release there is no force/deposit: the real CPU fetches the
trampoline, jumps to physical 0, executes the frozen `boot.S`, which builds
the GDT, enters flat 32-bit ring0 protected mode, sets `SS:ESP`, clears BSS
itself, and calls `c_main`. These preload/trampoline details are **not** a
full boot gate or boot-ROM replacement; full boot is outside D1's scope.

The C workload is real guest code: recursive Fibonacci, sieve of Eratosthenes
on a stack array, LCG fill plus signed insertion sort, signed/unsigned
multiply/divide/remainder, switch dispatch, function pointers through a
read-only table, and a mixed-width struct checksum. It prints 21 named 32-bit
words as uppercase hex, folds them with FNV-1a, prints `CHECKSUM=...`, then
`XIANLI32 C DEMO PASS`. The fixed expectation in `expected/` comes from the
independent host semantic model and native x64 run of the same C, not from a
DUT self-report. `verify_uart.py` recomputes FNV-1a from the pin bytes.

Expected pin output: **413 bytes, 23 LF-terminated lines**, ASCII sha256
`80e2afbca7a028c63171541aa33e01af1290545683bc7a723791e544aeb4d178`,
reported and independently recomputed `CHECKSUM=095C788E`, final line
`XIANLI32 C DEMO PASS`. The 21 words are pinned in `scripts/_common.py`.

## UART decoding and boundary

The 16550-compatible UART is driven only by guest `outb` writes to THR `0x3F8`
after polling LSR `0x3FD`; it is programmed for divisor 12 and 8-N-1. The TB
decoder samples **only the top-level `uart_txd_o` pin**: detect the falling
start edge, sample the middle of each data bit LSB-first, check the stop bit,
record the byte. Each nominal bit cell is 16 x divisor 12 = **192 clocks**; in
the decoder's nominal sampling grid, one 8-N-1 frame from start-edge sample to
mid-stop sample is 9.5 cells = 1824 clocks. The measured transmit start phase
can differ from this nominal grid; see the bounded timing section below.

### UART start-phase boundary (bounded by the tested slice)

The RTL's 16x baud tick generator is free-running from reset and is not
restarted at TX start. Let `D` be the effective divisor (`12` for the frozen D1
baseline), `T = 16D` clocks the nominal bit cell, and `r` in `0..D-1` clocks the
base-clock phase measured at the first TX start. The official independent
timing audit (verification v3.16) covered 8-N-1 only, this set of divisor
configurations, and FIFO-prefilled two-byte consecutive transmission; it
measured 6760 cases with 0 anomalies. **In that slice only:**

- First-frame start low width is `T-r` clocks. The base-clock phase `r` covered
  `0..D-1` (every phase for `D=1..96`, plus large-divisor endpoints), so the
  first start is as short as `T-(D-1)` clocks, less than `1/16` bit-cell short.
  For `D=12` it was `181..192` clocks, at most 11 clocks short; `D=65535` gave
  `983026..1048560`.
- All 16 data bits across the two frames were exactly `T` clocks wide.
- The first stop-high-to-second-start gap was `T+1` clocks.
- The queued second frame's start low width was `T-1` clocks for `D>=2` and
  `T` clocks for `D=1`.
- First-start to second-start was `10T-r+1` clocks (`159D+2..160D+1` for
  `D>=2`).

These statements are limited to the first two frames of that measured
configuration. They do not guarantee a third frame, arbitrary traffic,
long-term constant frame spacing, other formats or divisors, electrical
timing, or board-level receivers. This example does not sign a strict
constant-cycle transmitter guarantee.

D1 fixed-baseline observation: in the frozen D1 baseline traffic at `D=12`,
each recorded run had 412 byte start-to-start intervals and all were 1920
clocks (first gap 1920, plus 411 later gaps of 1920). The independent mutant
observed a first gap of 1912 and 411 later gaps of 1920. Those are observations
for the fixed D1 traffic and measured phase slice; they are not a rule for
arbitrary continuous bytes or later frames.
`verify_uart.py` is the preserved D1 fixed-baseline checker with its original
narrow timing checks; it is not a general UART timing conformance checker.
For the baseline, `frame_err=0` and `rx_overflow=0` are required. After the last
declared byte, the harness waits a silent window (default 20000 cycles after
HLT) and requires no extra pin activity or bytes.

This is an 8-N-1 logic-level pin decode at the specified baud. Electrical
thresholds, clock drift, break detection and modem pins are outside D1.

## Scope and limitations

- Real toolchain output, real RTL: verified D1 evidence had 2 identical baseline
  RTL runs (87710 trace events each, halt rise cycle 1541707) and a one-byte
  data-initializer mutant that changed the pin output/checksum and exactly four
  lines, ruling out a constant/folded printed expectation. The one-command
  example ships only the frozen baseline; its reproducibility is checked by a
  clean rebuild plus two pin-verified runs in the candidate validation.
- Guest runs flat ring0 with interrupts disabled (`IF=0`) and no IDT. No
  exception handler, user mode, paging-based protection, scheduling or
  interrupt-service path is exercised. The fail-fast checks require zero
  exception entries and no interrupt entry.
- Only the integer instruction subset actually emitted by this compilation is
  exercised, plus the small hand-written setup. General x86 compatibility,
  x87/SSE, self-modifying code, DMA/FIFO UART modes and full Linux boot are not
  claimed.
- No real serial wire/FTDI/COM-port hardware is involved; the authority is the
  SoC top-level `uart_txd_o` pin inside the RTL simulation.
