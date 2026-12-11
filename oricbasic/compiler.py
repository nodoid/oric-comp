"""Shared compilation pipeline used by the CLI and the tests."""

from __future__ import annotations

from .assembler import Assembler
from .codegen import ORG, generate
from .lexer import tokenize
from .parser import parse

# The compiled image must stay clear of the Oric text screen at $BB80.
IMAGE_LIMIT = 0xB000

# The HIRES bitmap starts at $A000, so a program that draws with HIRES has to
# end below it: running past $A000 means the screen overwrites the code.
HIRES_LIMIT = 0xA000


class Result:
    def __init__(self, code, assembly, symbols, codegen):
        self.code = code
        self.assembly = assembly
        self.symbols = symbols
        self.codegen = codegen

    @property
    def size(self):
        return len(self.code)

    @property
    def end_address(self):
        return ORG + len(self.code) - 1


def uses_hires(tokens):
    """True when the program contains a HIRES statement."""
    return any(t.kind == "keyword" and t.value == "HIRES"
               for _number, line in tokens for t in line)


def compile_text(text):
    tokens = tokenize(text)
    program = parse(tokens)
    assembly, codegen = generate(program)
    code, symbols = Assembler().assemble(assembly, org=ORG)
    if ORG + len(code) > IMAGE_LIMIT:
        raise ValueError(
            "program is too large: %d bytes, the compiler allows %d"
            % (len(code), IMAGE_LIMIT - ORG))
    if ORG + len(code) > HIRES_LIMIT and uses_hires(tokens):
        raise ValueError(
            "program is too large for HIRES: %d bytes, but the bitmap starts at "
            "$A000 and would overwrite the code, so a HIRES program may use at "
            "most %d bytes (%d over)"
            % (len(code), HIRES_LIMIT - ORG, ORG + len(code) - HIRES_LIMIT))
    return Result(code, assembly, symbols, codegen)
