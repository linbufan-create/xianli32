#!/usr/bin/env python3
"""Rebuild the frozen D1 freestanding C guest with a parameterized Zig toolchain.

No host C library or runtime is linked. All generated files go under --work
(default: a generated build/ directory beside this example); source/bin/ are
never overwritten.
"""
import argparse
import hashlib
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path
from _common import EX, CC_FLAGS, LINK_FLAGS, ZIG_VERSION, BIN_LEN, BIN_SHA256


def sha(p):
    return hashlib.sha256(Path(p).read_bytes()).hexdigest()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--zig", default=os.environ.get("ZIG") or os.environ.get("D1_ZIG") or shutil.which("zig"),
                    help="path to zig executable (or set ZIG / put zig on PATH)")
    ap.add_argument("--work", default=str(EX / "build"), help="generated-output directory")
    a = ap.parse_args()
    if not a.zig:
        ap.error("Zig not found: pass --zig or set ZIG")
    zig = Path(a.zig).resolve()
    work = Path(a.work).resolve()
    out = work / "guest"
    obj = out / "obj"
    logs = work / "logs"
    obj.mkdir(parents=True, exist_ok=True)
    logs.mkdir(parents=True, exist_ok=True)
    if not (EX / "src" / "demo.c").is_file():
        raise SystemExit("missing frozen src/demo.c")
    commands = []

    def run(args, log_name):
        cmd = [str(c) for c in args]
        r = subprocess.run(cmd, cwd=str(work), capture_output=True, text=True, encoding="utf-8", errors="replace")
        (logs / log_name).write_text("$ " + " ".join(cmd) + "\n" + r.stdout +
                                     ("\n[stderr]\n" + r.stderr if r.stderr.strip() else "") +
                                     f"\n[exit {r.returncode}]\n", encoding="utf-8")
        commands.append({"log": log_name, "exit": r.returncode, "argv": cmd})
        if r.returncode != 0:
            print(r.stdout, r.stderr, file=sys.stderr)
            raise SystemExit(f"command failed ({r.returncode}); see {logs / log_name}")
        return r

    ver = run([zig, "version"], "zig_version.log").stdout.strip()
    ccver = run([zig, "cc", "--version"], "zig_cc_version.log").stdout.strip()
    if ver != ZIG_VERSION:
        raise SystemExit(f"Zig version mismatch: expected {ZIG_VERSION}, got {ver!r}")
    demo_o, boot_o = obj / "demo.o", obj / "boot.o"
    elf, binp = out / "demo.elf", out / "demo.bin"
    run([zig, "cc", *CC_FLAGS, "-c", EX / "src" / "demo.c", "-o", demo_o], "compile_c.log")
    run([zig, "cc", *CC_FLAGS, "-c", EX / "src" / "boot.S", "-o", boot_o], "compile_boot.log")
    run([zig, "cc", *LINK_FLAGS, "-Wl,-T," + str(EX / "src" / "link.ld"), "-Wl,--build-id=none",
         "-o", elf, boot_o, demo_o], "link.log")
    run([zig, "objcopy", "-O", "binary", elf, binp], "objcopy.log")
    data = binp.read_bytes()
    if len(data) != BIN_LEN or sha(binp) != BIN_SHA256:
        raise SystemExit(f"rebuilt bin mismatch: len={len(data)} sha256={sha(binp)}")
    frozen = EX / "bin" / "demo.bin"
    if data != frozen.read_bytes():
        raise SystemExit("rebuilt bin differs from frozen bin/demo.bin")
    padded = data + b"\x00" * ((-len(data)) % 4)
    hexp = out / "demo.image.hex"
    hexp.write_text("\n".join(f"{int.from_bytes(padded[i:i+4], 'little'):08x}"
                              for i in range(0, len(padded), 4)) + "\n", encoding="ascii")
    info = {"zig": str(zig), "zig_version": ver, "zig_cc_version": ccver, "cc_flags": CC_FLAGS,
            "link_flags": LINK_FLAGS + ["-Wl,-T," + str(EX / "src" / "link.ld"), "-Wl,--build-id=none"],
            "sources": {n: sha(EX / "src" / n) for n in ("demo.c", "boot.S", "link.ld")},
            "rebuilt_bin_bytes": len(data), "rebuilt_bin_sha256": sha(binp),
            "rebuilt_bin_equals_frozen": True, "rebuilt_elf_bytes": elf.stat().st_size,
            "rebuilt_elf_sha256": sha(elf), "image_words": len(padded) // 4,
            "image_hex_sha256": sha(hexp), "commands": commands}
    (logs / "build_guest.json").write_text(json.dumps(info, indent=2), encoding="utf-8")
    print(f"zig {ver}: {ccver.splitlines()[0] if ccver else ''}")
    print(f"rebuilt demo.bin: {len(data)} bytes sha256={sha(binp)} (== frozen bin/demo.bin)")
    print(f"rebuilt demo.elf: {elf.stat().st_size} bytes sha256={sha(elf)} (debug path may differ)")
    print(f"image: {hexp} ({len(padded)//4} words); work={work}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
