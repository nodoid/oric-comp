"""A small, self-contained 6502 assembler.

The compiler emits assembly text (a readable listing) and this module turns it
into machine code.  Keeping the assembler in Python means the project needs no
external toolchain to build an Oric tape image.

Supported syntax
----------------
    label:              define a label at the current address
    .org $0500          set the assembly address (gaps are zero filled)
    .byte 1,$02,"text"  bytes, including quoted strings
    .word expr,...      16 bit little-endian words
    .res n              reserve n zero bytes
    .text "abc"         ASCII bytes, no terminator
    lda #$10            instructions, with the usual 6502 addressing modes
    jmp (vector)

Expressions support decimal, $hex, %binary, 'c' character literals, labels,
``*`` (current address), unary ``<`` (low byte) and ``>`` (high byte), and the
operators ``+ - * / & |``.
"""

from __future__ import annotations

import re


class AsmError(Exception):
    def __init__(self, message, lineno=None):
        if lineno is not None:
            message = "line %d: %s" % (lineno, message)
        super().__init__(message)


# mnemonic -> {addressing mode: opcode}.  Official NMOS 6502 opcodes only.
OPS = {
    "adc": {"imm": 0x69, "zp": 0x65, "zpx": 0x75, "abs": 0x6D, "abx": 0x7D,
            "aby": 0x79, "inx": 0x61, "iny": 0x71},
    "and": {"imm": 0x29, "zp": 0x25, "zpx": 0x35, "abs": 0x2D, "abx": 0x3D,
            "aby": 0x39, "inx": 0x21, "iny": 0x31},
    "asl": {"acc": 0x0A, "zp": 0x06, "zpx": 0x16, "abs": 0x0E, "abx": 0x1E},
    "bcc": {"rel": 0x90}, "bcs": {"rel": 0xB0}, "beq": {"rel": 0xF0},
    "bmi": {"rel": 0x30}, "bne": {"rel": 0xD0}, "bpl": {"rel": 0x10},
    "bvc": {"rel": 0x50}, "bvs": {"rel": 0x70},
    "bit": {"zp": 0x24, "abs": 0x2C},
    "brk": {"imp": 0x00},
    "clc": {"imp": 0x18}, "cld": {"imp": 0xD8}, "cli": {"imp": 0x58},
    "clv": {"imp": 0xB8},
    "cmp": {"imm": 0xC9, "zp": 0xC5, "zpx": 0xD5, "abs": 0xCD, "abx": 0xDD,
            "aby": 0xD9, "inx": 0xC1, "iny": 0xD1},
    "cpx": {"imm": 0xE0, "zp": 0xE4, "abs": 0xEC},
    "cpy": {"imm": 0xC0, "zp": 0xC4, "abs": 0xCC},
    "dec": {"zp": 0xC6, "zpx": 0xD6, "abs": 0xCE, "abx": 0xDE},
    "dex": {"imp": 0xCA}, "dey": {"imp": 0x88},
    "eor": {"imm": 0x49, "zp": 0x45, "zpx": 0x55, "abs": 0x4D, "abx": 0x5D,
            "aby": 0x59, "inx": 0x41, "iny": 0x51},
    "inc": {"zp": 0xE6, "zpx": 0xF6, "abs": 0xEE, "abx": 0xFE},
    "inx": {"imp": 0xE8}, "iny": {"imp": 0xC8},
    "jmp": {"abs": 0x4C, "ind": 0x6C},
    "jsr": {"abs": 0x20},
    "lda": {"imm": 0xA9, "zp": 0xA5, "zpx": 0xB5, "abs": 0xAD, "abx": 0xBD,
            "aby": 0xB9, "inx": 0xA1, "iny": 0xB1},
    "ldx": {"imm": 0xA2, "zp": 0xA6, "zpy": 0xB6, "abs": 0xAE, "aby": 0xBE},
    "ldy": {"imm": 0xA0, "zp": 0xA4, "zpx": 0xB4, "abs": 0xAC, "abx": 0xBC},
    "lsr": {"acc": 0x4A, "zp": 0x46, "zpx": 0x56, "abs": 0x4E, "abx": 0x5E},
    "nop": {"imp": 0xEA},
    "ora": {"imm": 0x09, "zp": 0x05, "zpx": 0x15, "abs": 0x0D, "abx": 0x1D,
            "aby": 0x19, "inx": 0x01, "iny": 0x11},
    "pha": {"imp": 0x48}, "php": {"imp": 0x08}, "pla": {"imp": 0x68},
    "plp": {"imp": 0x28},
    "rol": {"acc": 0x2A, "zp": 0x26, "zpx": 0x36, "abs": 0x2E, "abx": 0x3E},
    "ror": {"acc": 0x6A, "zp": 0x66, "zpx": 0x76, "abs": 0x6E, "abx": 0x7E},
    "rti": {"imp": 0x40}, "rts": {"imp": 0x60},
    "sbc": {"imm": 0xE9, "zp": 0xE5, "zpx": 0xF5, "abs": 0xED, "abx": 0xFD,
            "aby": 0xF9, "inx": 0xE1, "iny": 0xF1},
    "sec": {"imp": 0x38}, "sed": {"imp": 0xF8}, "sei": {"imp": 0x78},
    "sta": {"zp": 0x85, "zpx": 0x95, "abs": 0x8D, "abx": 0x9D, "aby": 0x99,
            "inx": 0x81, "iny": 0x91},
    "stx": {"zp": 0x86, "zpy": 0x96, "abs": 0x8E},
    "sty": {"zp": 0x84, "zpx": 0x94, "abs": 0x8C},
    "tax": {"imp": 0xAA}, "tay": {"imp": 0xA8}, "tsx": {"imp": 0xBA},
    "txa": {"imp": 0x8A}, "txs": {"imp": 0x9A}, "tya": {"imp": 0x98},
}

BRANCHES = {"bcc", "bcs", "beq", "bmi", "bne", "bpl", "bvc", "bvs"}

BRANCH_INVERSE = {
    "bcc": "bcs", "bcs": "bcc", "beq": "bne", "bne": "beq",
    "bmi": "bpl", "bpl": "bmi", "bvc": "bvs", "bvs": "bvc",
}

UNKNOWN = 0xFFFF  # placeholder used while a forward label is still undefined


class _UnknownSymbol(Exception):
    pass


class _Expr:
    """Recursive descent evaluator for assembler operands."""

    TOKEN = re.compile(
        r"\s*(?:(\$[0-9a-fA-F]+)|(%[01]+)|(0x[0-9a-fA-F]+)"
        r"|(\d+)|('[^']')|([A-Za-z_.][A-Za-z0-9_.]*)|(.))"
    )

    def __init__(self, text, lookup, pc, lineno):
        self.text = text
        self.lookup = lookup
        self.pc = pc
        self.lineno = lineno
        self.tokens = self._tokenize(text)
        self.pos = 0

    def _tokenize(self, text):
        tokens = []
        pos = 0
        text = text.strip()
        while pos < len(text):
            match = self.TOKEN.match(text, pos)
            if not match:
                raise AsmError("cannot parse expression %r" % text, self.lineno)
            hex1, bin1, hex2, dec, char, name, other = match.groups()
            pos = match.end()
            if hex1 or hex2:
                tokens.append(("num", int(hex1 and hex1[1:] or hex2[2:], 16)))
            elif bin1:
                tokens.append(("num", int(bin1[1:], 2)))
            elif dec:
                tokens.append(("num", int(dec)))
            elif char:
                tokens.append(("num", ord(char[1])))
            elif name:
                tokens.append(("name", name))
            elif other and other.isspace():
                continue
            elif other:
                tokens.append(("op", other))
        return tokens

    def peek(self):
        return self.tokens[self.pos] if self.pos < len(self.tokens) else (None, None)

    def take(self):
        token = self.peek()
        self.pos += 1
        return token

    def evaluate(self):
        value = self._sum()
        if self.pos != len(self.tokens):
            raise AsmError("trailing characters in %r" % self.text, self.lineno)
        return value

    def _sum(self):
        value = self._product()
        while True:
            kind, tok = self.peek()
            if kind == "op" and tok in "+-|&":
                self.take()
                rhs = self._product()
                if tok == "+":
                    value += rhs
                elif tok == "-":
                    value -= rhs
                elif tok == "|":
                    value |= rhs
                else:
                    value &= rhs
            else:
                return value

    def _product(self):
        value = self._unary()
        while True:
            kind, tok = self.peek()
            if kind == "op" and tok in "*/":
                self.take()
                rhs = self._unary()
                if tok == "*":
                    value *= rhs
                else:
                    if rhs == 0:
                        raise AsmError("division by zero", self.lineno)
                    value //= rhs
            else:
                return value

    def _unary(self):
        kind, tok = self.peek()
        if kind == "op" and tok in "-<>~":
            self.take()
            value = self._unary()
            if tok == "-":
                return -value
            if tok == "<":
                return value & 0xFF
            if tok == ">":
                return (value >> 8) & 0xFF
            return ~value & 0xFFFF
        return self._atom()

    def _atom(self):
        kind, tok = self.take()
        if kind == "num":
            return tok
        if kind == "name":
            if tok == "a" or tok == "A":
                raise AsmError("'a' is only valid as an accumulator operand", self.lineno)
            try:
                return self.lookup(tok)
            except _UnknownSymbol:
                raise
        if kind == "op" and tok == "(":
            value = self._sum()
            kind, tok = self.take()
            if kind != "op" or tok != ")":
                raise AsmError("missing ')'", self.lineno)
            return value
        if kind == "op" and tok == "*":
            return self.pc
        raise AsmError("unexpected token %r" % (tok,), self.lineno)


def _split_operand(text):
    """Split ``expr,x`` style operands at the top level."""
    depth = 0
    in_quote = False
    for index, char in enumerate(text):
        if char == '"':
            in_quote = not in_quote
        elif in_quote:
            continue
        elif char in "([":
            depth += 1
        elif char in ")]":
            depth -= 1
        elif char == "," and depth == 0:
            return text[:index].strip(), text[index + 1:].strip().lower()
    return text.strip(), ""


class Assembler:
    def __init__(self):
        self.symbols = {}
        self.source_map = []  # (address, source line) for listings/debugging
        self.relaxed = set()  # line numbers of branches widened to jmp
        self.missing = set()  # names referenced but never defined

    # -- parsing ---------------------------------------------------------

    def _parse(self, text):
        statements = []
        for lineno, raw in enumerate(text.splitlines(), 1):
            line = raw.split(";", 1)[0].rstrip()
            if not line.strip():
                continue
            while True:
                match = re.match(r"\s*([A-Za-z_.][A-Za-z0-9_.]*)\s*:", line)
                if not match:
                    break
                statements.append(("label", match.group(1), None, lineno))
                line = line[match.end():].strip()
            if not line:
                continue
            equ = re.match(r"^([A-Za-z_.][A-Za-z0-9_.]*)\s*=\s*(.+)$", line)
            if equ:
                statements.append(("equ", equ.group(1), equ.group(2).strip(), lineno))
                continue
            stripped = line.strip()
            # support ca65 style "name .res 4" without a colon
            if not stripped.startswith("."):
                bare = re.match(r"^([A-Za-z_.][A-Za-z0-9_.]*)\s+(\.\w+.*)$", stripped)
                if bare and bare.group(1).lower() not in OPS:
                    statements.append(("label", bare.group(1), None, lineno))
                    stripped = bare.group(2)
            if stripped.startswith("."):
                parts = stripped.split(None, 1)
                statements.append(("dir", parts[0][1:].lower(),
                                   parts[1] if len(parts) > 1 else "", lineno))
                continue
            parts = stripped.split(None, 1)
            mnemonic = parts[0].lower()
            operand = parts[1].strip() if len(parts) > 1 else ""
            if mnemonic not in OPS:
                raise AsmError("unknown mnemonic %r" % parts[0], lineno)
            statements.append(("insn", mnemonic, operand, lineno))
        return statements

    # -- expression helpers ---------------------------------------------

    def _eval(self, expr, symbols, pc, lineno):
        def lookup(name):
            if name in symbols:
                return symbols[name]
            raise _UnknownSymbol(name)

        return _Expr(expr, lookup, pc, lineno).evaluate()

    def _eval_soft(self, expr, symbols, pc, lineno):
        try:
            return self._eval(expr, symbols, pc, lineno), True
        except _UnknownSymbol as error:
            self.missing.add(str(error))
            return UNKNOWN, False

    # -- encoding --------------------------------------------------------

    def _encode_insn(self, mnemonic, operand, pc, symbols, lineno=None):
        modes = OPS[mnemonic]
        operand = operand.strip()
        low = operand.lower()

        if mnemonic in BRANCHES:
            target, known = self._eval_soft(operand, symbols, pc, lineno)
            delta = 0 if not known else target - (pc + 2)
            out_of_range = known and not -128 <= delta <= 127
            if out_of_range:
                self.relaxed.add(lineno)
            if out_of_range or lineno in self.relaxed:
                # relax to "inverted branch over a JMP" (sizes only grow,
                # which keeps the layout iteration convergent)
                inverse = OPS[BRANCH_INVERSE[mnemonic]]["rel"]
                return bytes([inverse, 3, 0x4C,
                              target & 0xFF, (target >> 8) & 0xFF]), known
            return bytes([modes["rel"], delta & 0xFF]), known

        if not operand:
            if "imp" in modes:
                return bytes([modes["imp"]]), True
            if "acc" in modes:
                return bytes([modes["acc"]]), True
            raise AsmError("%s needs an operand" % mnemonic)
        if low == "a" and "acc" in modes:
            return bytes([modes["acc"]]), True

        if operand.startswith("#"):
            value, known = self._eval_soft(operand[1:], symbols, pc, None)
            if "imm" not in modes:
                raise AsmError("%s has no immediate mode" % mnemonic)
            if known and not -128 <= value <= 255:
                raise AsmError("immediate out of range: %d" % value)
            return bytes([modes["imm"], value & 0xFF]), known

        # Parenthesised: indirect modes.
        if operand.startswith("("):
            inner, suffix = _split_operand(operand)
            if inner.endswith(",x)"):
                value, known = self._eval_soft(inner[:-3], symbols, pc, None)
                if "inx" not in modes:
                    raise AsmError("%s has no (zp,x) mode" % mnemonic)
                if known and value > 0xFF:
                    raise AsmError("(zp,x) operand not in zero page: $%04X" % value)
                return bytes([modes["inx"], value & 0xFF]), known
            if inner.endswith(")") and inner.startswith("("):
                body = inner[1:-1]
                if suffix == "y":
                    value, known = self._eval_soft(body, symbols, pc, None)
                    if "iny" not in modes:
                        raise AsmError("%s has no (zp),y mode" % mnemonic)
                    if known and value > 0xFF:
                        raise AsmError("(zp),y operand not in zero page: $%04X" % value)
                    return bytes([modes["iny"], value & 0xFF]), known
                if not suffix:
                    value, known = self._eval_soft(body, symbols, pc, None)
                    if "ind" not in modes:
                        raise AsmError("%s has no indirect mode" % mnemonic)
                    return bytes([modes["ind"], value & 0xFF,
                                  (value >> 8) & 0xFF]), known
            raise AsmError("bad indirect operand %r" % operand)

        body, index = _split_operand(operand)
        value, known = self._eval_soft(body, symbols, pc, None)
        zp_ok = known and value < 0x100
        if index == "x":
            mode = "zpx" if zp_ok and "zpx" in modes else "abx"
        elif index == "y":
            mode = "zpy" if zp_ok and "zpy" in modes else "aby"
        elif not index:
            mode = "zp" if zp_ok and "zp" in modes else "abs"
        else:
            raise AsmError("bad index %r" % index)
        if mode not in modes:
            raise AsmError("%s has no %s mode" % (mnemonic, mode))
        if mode in ("zp", "zpx", "zpy"):
            return bytes([modes[mode], value & 0xFF]), known
        return bytes([modes[mode], value & 0xFF, (value >> 8) & 0xFF]), known

    @staticmethod
    def _parse_bytes(arg, lineno):
        out = bytearray()
        for item in _split_list(arg):
            if item.startswith('"') and item.endswith('"') and len(item) >= 2:
                out.extend(item[1:-1].encode("ascii"))
            else:
                raise AsmError(".byte only accepts numbers or strings here", lineno)
        return out

    # -- driver ----------------------------------------------------------

    def assemble(self, source, org=0x0500):
        """Assemble ``source``, returning (bytes, symbols)."""
        statements = self._parse(source)
        symbols = {}
        for _ in range(10):
            pc = org
            output = bytearray()
            new_symbols = {}
            unresolved = False
            self.missing = set()
            for kind, a, b, lineno in statements:
                if kind == "label":
                    if a in new_symbols:
                        raise AsmError("duplicate label %r" % a, lineno)
                    new_symbols[a] = pc
                elif kind == "equ":
                    value, known = self._eval_soft(b, symbols, pc, lineno)
                    unresolved = unresolved or not known
                    new_symbols[a] = value
                elif kind == "dir":
                    if a == "org":
                        value, known = self._eval_soft(b, symbols, pc, lineno)
                        unresolved = unresolved or not known
                        if not known:
                            value = pc
                        if value < pc:
                            raise AsmError(".org cannot move backwards", lineno)
                        output.extend(b"\x00" * (value - pc))
                        pc = value
                    elif a == "byte":
                        data = bytearray()
                        for item in _split_list(b):
                            if item.startswith('"'):
                                if not item.endswith('"'):
                                    raise AsmError("unterminated string", lineno)
                                data.extend(item[1:-1].encode("ascii"))
                            else:
                                value, known = self._eval_soft(item, symbols, pc, lineno)
                                unresolved = unresolved or not known
                                data.append(value & 0xFF)
                        output.extend(data)
                        pc += len(data)
                    elif a == "word":
                        for item in _split_list(b):
                            value, known = self._eval_soft(item, symbols, pc, lineno)
                            unresolved = unresolved or not known
                            output.extend(bytes([value & 0xFF, (value >> 8) & 0xFF]))
                            pc += 2
                    elif a == "text":
                        data = _unquote(b)
                        output.extend(data.encode("ascii"))
                        pc += len(data)
                    elif a == "res":
                        value, known = self._eval_soft(b, symbols, pc, lineno)
                        unresolved = unresolved or not known
                        output.extend(b"\x00" * int(value))
                        pc += int(value)
                    else:
                        raise AsmError("unknown directive .%s" % a, lineno)
                else:
                    encoded, known = self._encode_insn(a, b, pc, symbols, lineno)
                    unresolved = unresolved or not known
                    output.extend(encoded)
                    pc += len(encoded)

            if new_symbols == symbols and not unresolved:
                self.symbols = new_symbols
                return bytes(output), new_symbols
            symbols = dict(symbols)
            symbols.update(new_symbols)
            if unresolved:
                continue
        names = ", ".join(sorted(self.missing)) or "unknown"
        raise AsmError("assembly did not converge; undefined labels: %s" % names)


def _split_list(text):
    items = []
    depth = 0
    current = ""
    in_quote = False
    for char in text:
        if char == '"':
            in_quote = not in_quote
            current += char
        elif in_quote:
            current += char
        elif char in "([":
            depth += 1
            current += char
        elif char in ")]":
            depth -= 1
            current += char
        elif char == "," and depth == 0:
            items.append(current.strip())
            current = ""
        else:
            current += char
    if current.strip():
        items.append(current.strip())
    if not items:
        raise AsmError("expected a list")
    return items


def _unquote(text):
    text = text.strip()
    if not (text.startswith('"') and text.endswith('"') and len(text) >= 2):
        raise AsmError("expected a quoted string")
    return text[1:-1]
