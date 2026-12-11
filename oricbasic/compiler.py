"""Shared compilation pipeline used by the CLI and the tests."""

from __future__ import annotations

from .assembler import Assembler
from .codegen import ORG, generate
from .lexer import tokenize
from .parser import parse

# The compiled image must stay clear of the Oric text screen at $BB80.
IMAGE_LIMIT = 0xB000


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


def compile_text(text):
    program = parse(tokenize(text))
    assembly, codegen = generate(program)
    code, symbols = Assembler().assemble(assembly, org=ORG)
    if ORG + len(code) > IMAGE_LIMIT:
        raise ValueError(
            "program is too large: %d bytes, the compiler allows %d"
            % (len(code), IMAGE_LIMIT - ORG))
    return Result(code, assembly, symbols, codegen)
