#!/usr/bin/env python3
"""oc - an Oric BASIC cross compiler.

    python3 oc.py examples/hello.bas
    python3 oc.py examples/hello.bas -o build/hello.tap --asm build/hello.asm

The output is an Oric tape image with the autorun flag set, so inserting it in
Oricutron starts the compiled program by itself; on a real Oric you type
CLOADM"" and it starts the same way.

Written by Paul F. Johnson. Licence: DILLIGAF (see LICENSE).
"""

from __future__ import annotations

import argparse
import os
import sys

from oricbasic import tap
from oricbasic.assembler import AsmError
from oricbasic.compiler import ORG, compile_text
from oricbasic.lexer import BasicError


def default_name(path):
    stem = os.path.splitext(os.path.basename(path))[0]
    cleaned = "".join(char for char in stem.upper() if char.isalnum())[:17]
    return cleaned or "PROGRAM"


def main(argv=None):
    parser = argparse.ArgumentParser(
        prog="oc", description="Compile Oric BASIC into a machine code tape image.")
    parser.add_argument("source", help="BASIC program (.bas)")
    parser.add_argument("-o", "--output", help="output .tap file")
    parser.add_argument("--name", help="tape name (max 17 characters)")
    parser.add_argument("--asm", help="write the generated assembly listing here")
    parser.add_argument("--bin", help="also write the raw code image here")
    parser.add_argument("--no-autorun", action="store_true",
                        help="do not set the tape autorun flag")
    args = parser.parse_args(argv)

    try:
        with open(args.source, "r") as handle:
            text = handle.read()
    except OSError as error:
        print("oc: %s" % error, file=sys.stderr)
        return 1

    name = args.name or default_name(args.source)
    output = args.output or (os.path.splitext(args.source)[0] + ".tap")

    try:
        result = compile_text(text)
    except BasicError as error:
        print("oc: error: %s" % error, file=sys.stderr)
        return 1
    except AsmError as error:
        print("oc: internal assembler error: %s" % error, file=sys.stderr)
        return 1
    except ValueError as error:
        print("oc: error: %s" % error, file=sys.stderr)
        return 1

    image = tap.build_tap(name, result.code, start=ORG,
                          autorun=not args.no_autorun)

    try:
        directory = os.path.dirname(output)
        if directory:
            os.makedirs(directory, exist_ok=True)
        with open(output, "wb") as handle:
            handle.write(image)
        if args.asm:
            directory = os.path.dirname(args.asm)
            if directory:
                os.makedirs(directory, exist_ok=True)
            with open(args.asm, "w") as handle:
                handle.write(result.assembly)
        if args.bin:
            directory = os.path.dirname(args.bin)
            if directory:
                os.makedirs(directory, exist_ok=True)
            with open(args.bin, "wb") as handle:
                handle.write(result.code)
    except OSError as error:
        print("oc: %s" % error, file=sys.stderr)
        return 1

    print("oc: %s -> %s" % (args.source, output))
    print("    tape name   %s" % name)
    print("    load/run at $%04X-$%04X (%d bytes)"
          % (ORG, result.end_address, result.size))
    print('    in Oricutron: insert the tape (it autoruns); on a real Oric: CLOADM""')
    return 0


if __name__ == "__main__":
    sys.exit(main())
