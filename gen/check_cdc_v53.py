#!/usr/bin/env python3
"""v5.3: checks that each asynchronous pin of the chip reaches only the first register of the three samplers.
    python gen/check_cdc_v53.py [rtl_folder]"""
import sys
from pathlib import Path

import check_cdc_v52 as base
from gen_seu_v53 import FILES, TOP

base.FILES, base.TOP = FILES, TOP
if __name__ == "__main__":
    ok = base.check(Path(sys.argv[1]) if len(sys.argv) > 1 else base.ROOT / "rtl")
    print("Asynchronous pins ->", "PASS" if ok else "FAIL")
    raise SystemExit(not ok)
