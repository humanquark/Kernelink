#!/usr/bin/env python3
"""Fail if a built kernel module uses a symbol absent from GKI KMI STG."""
import re
import subprocess
import sys


def main():
    if len(sys.argv) != 3:
        print("usage: check-kmi.py <module.ko> <abi_gki_aarch64.stg>", file=sys.stderr)
        return 2
    ko, stg = sys.argv[1], sys.argv[2]
    stg_text = open(stg, "r", errors="ignore").read()
    kmi = set()
    for block in re.finditer(r"elf_symbol\s*\{(.*?)\n\}", stg_text, re.S):
        m = re.search(r'\bname:\s*"([^"]+)"', block.group(1))
        if m:
            kmi.add(m.group(1))

    nm = "llvm-nm"
    try:
        out = subprocess.check_output([nm, "-u", ko], text=True, stderr=subprocess.DEVNULL)
    except Exception:
        nm = "nm"
        out = subprocess.check_output([nm, "-u", ko], text=True, stderr=subprocess.DEVNULL)

    undef = set()
    for line in out.splitlines():
        parts = line.split()
        if len(parts) >= 2:
            undef.add(parts[-1])
    missing = sorted(x for x in undef if x not in kmi)
    if missing:
        print("KMI check failed; symbols absent from " + stg + ":")
        for sym in missing:
            print("  " + sym)
        return 1
    print("KMI check passed: %d undefined symbols, all in GKI elf symbol list" % len(undef))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
