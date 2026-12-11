"""A small NMOS 6502 emulator used by the test suite.

This is deliberately independent of the compiler's own assembler tables in
spirit (it decodes a hard-coded opcode list) so that a mistake in one does not
hide a mistake in the other.  It models 64K of RAM and nothing else: enough to
run compiled BASIC programs headlessly and read the Oric text screen back.

No illegal opcodes, no cycle-accurate timing, no decimal mode arithmetic (the
compiled runtime executes CLD, so ADC/SBC are always binary).
"""

from __future__ import annotations

C = 0x01
Z = 0x02
I = 0x04
D = 0x08
B = 0x10
U = 0x20
V = 0x40
N = 0x80

# opcode -> (mnemonic, addressing mode)
OPCODES = {}


def _op(code, name, mode):
    OPCODES[code] = (name, mode)


for mnemonic, modes in {
    "adc": {"69": "imm", "65": "zp", "75": "zpx", "6D": "abs", "7D": "abx",
            "79": "aby", "61": "inx", "71": "iny"},
    "and": {"29": "imm", "25": "zp", "35": "zpx", "2D": "abs", "3D": "abx",
            "39": "aby", "21": "inx", "31": "iny"},
    "asl": {"0A": "acc", "06": "zp", "16": "zpx", "0E": "abs", "1E": "abx"},
    "bit": {"24": "zp", "2C": "abs"},
    "cmp": {"C9": "imm", "C5": "zp", "D5": "zpx", "CD": "abs", "DD": "abx",
            "D9": "aby", "C1": "inx", "D1": "iny"},
    "cpx": {"E0": "imm", "E4": "zp", "EC": "abs"},
    "cpy": {"C0": "imm", "C4": "zp", "CC": "abs"},
    "dec": {"C6": "zp", "D6": "zpx", "CE": "abs", "DE": "abx"},
    "eor": {"49": "imm", "45": "zp", "55": "zpx", "4D": "abs", "5D": "abx",
            "59": "aby", "41": "inx", "51": "iny"},
    "inc": {"E6": "zp", "F6": "zpx", "EE": "abs", "FE": "abx"},
    "jmp": {"4C": "abs", "6C": "ind"},
    "jsr": {"20": "abs"},
    "lda": {"A9": "imm", "A5": "zp", "B5": "zpx", "AD": "abs", "BD": "abx",
            "B9": "aby", "A1": "inx", "B1": "iny"},
    "ldx": {"A2": "imm", "A6": "zp", "B6": "zpy", "AE": "abs", "BE": "aby"},
    "ldy": {"A0": "imm", "A4": "zp", "B4": "zpx", "AC": "abs", "BC": "abx"},
    "lsr": {"4A": "acc", "46": "zp", "56": "zpx", "4E": "abs", "5E": "abx"},
    "ora": {"09": "imm", "05": "zp", "15": "zpx", "0D": "abs", "1D": "abx",
            "19": "aby", "01": "inx", "11": "iny"},
    "rol": {"2A": "acc", "26": "zp", "36": "zpx", "2E": "abs", "3E": "abx"},
    "ror": {"6A": "acc", "66": "zp", "76": "zpx", "6E": "abs", "7E": "abx"},
    "sbc": {"E9": "imm", "E5": "zp", "F5": "zpx", "ED": "abs", "FD": "abx",
            "F9": "aby", "E1": "inx", "F1": "iny"},
    "sta": {"85": "zp", "95": "zpx", "8D": "abs", "9D": "abx", "99": "aby",
            "81": "inx", "91": "iny"},
    "stx": {"86": "zp", "96": "zpy", "8E": "abs"},
    "sty": {"84": "zp", "94": "zpx", "8C": "abs"},
}.items():
    for code, mode in modes.items():
        _op(int(code, 16), mnemonic, mode)

for code, name, mode in [
    (0x00, "brk", "imp"), (0x08, "php", "imp"), (0x10, "bpl", "rel"),
    (0x18, "clc", "imp"),
    (0x20, "jsr", "abs"), (0x28, "plp", "imp"), (0x30, "bmi", "rel"),
    (0x38, "sec", "imp"), (0x40, "rti", "imp"), (0x48, "pha", "imp"),
    (0x4C, "jmp", "abs"), (0x50, "bvc", "rel"), (0x58, "cli", "imp"),
    (0x60, "rts", "imp"), (0x68, "pla", "imp"), (0x6C, "jmp", "ind"),
    (0x70, "bvs", "rel"), (0x78, "sei", "imp"), (0x88, "dey", "imp"),
    (0x8A, "txa", "imp"), (0x90, "bcc", "rel"), (0x98, "tya", "imp"),
    (0x9A, "txs", "imp"), (0xA0, "ldy", "imm"), (0xA2, "ldx", "imm"),
    (0xA8, "tay", "imp"), (0xAA, "tax", "imp"), (0xB0, "bcs", "rel"),
    (0xB8, "clv", "imp"), (0xBA, "tsx", "imp"), (0xC0, "cpy", "imm"),
    (0xC8, "iny", "imp"), (0xCA, "dex", "imp"), (0xD0, "bne", "rel"),
    (0xD8, "cld", "imp"), (0xE0, "cpx", "imm"), (0xE8, "inx", "imp"),
    (0xEA, "nop", "imp"), (0xF0, "beq", "rel"), (0xF8, "sed", "imp"),
]:
    _op(code, name, mode)


class CPUError(Exception):
    pass


class CPU:
    def __init__(self, mem=None):
        self.mem = bytearray(65536) if mem is None else mem
        self.a = 0
        self.x = 0
        self.y = 0
        self.sp = 0xFD
        self.pc = 0
        self.p = U | I
        self.instructions = 0

    # -- memory and stack -------------------------------------------------

    def read(self, address):
        return self.mem[address & 0xFFFF]

    def write(self, address, value):
        self.mem[address & 0xFFFF] = value & 0xFF

    def read16(self, address):
        return self.read(address) | (self.read(address + 1) << 8)

    def write16(self, address, value):
        self.write(address, value & 0xFF)
        self.write(address + 1, (value >> 8) & 0xFF)

    def push(self, value):
        self.write(0x100 + self.sp, value)
        self.sp = (self.sp - 1) & 0xFF

    def pull(self):
        self.sp = (self.sp + 1) & 0xFF
        return self.read(0x100 + self.sp)

    # -- flags ------------------------------------------------------------

    def flag(self, mask):
        return bool(self.p & mask)

    def set_flag(self, mask, condition):
        if condition:
            self.p |= mask
        else:
            self.p &= ~mask & 0xFF

    def _nz(self, value):
        value &= 0xFF
        self.set_flag(Z, value == 0)
        self.set_flag(N, value & 0x80)
        return value

    # -- operand decoding -------------------------------------------------

    def _fetch(self):
        value = self.read(self.pc)
        self.pc = (self.pc + 1) & 0xFFFF
        return value

    def _address(self, mode):
        if mode == "zp":
            return self._fetch()
        if mode == "zpx":
            return (self._fetch() + self.x) & 0xFF
        if mode == "zpy":
            return (self._fetch() + self.y) & 0xFF
        if mode == "abs":
            low = self._fetch()
            return low | (self._fetch() << 8)
        if mode == "abx":
            low = self._fetch()
            return (low | (self._fetch() << 8)) + self.x & 0xFFFF
        if mode == "aby":
            low = self._fetch()
            return (low | (self._fetch() << 8)) + self.y & 0xFFFF
        if mode == "inx":
            pointer = (self._fetch() + self.x) & 0xFF
            return self.read(pointer) | (self.read((pointer + 1) & 0xFF) << 8)
        if mode == "iny":
            pointer = self._fetch()
            base = self.read(pointer) | (self.read((pointer + 1) & 0xFF) << 8)
            return (base + self.y) & 0xFFFF
        raise CPUError("no address for mode %s" % mode)

    def _value(self, mode):
        if mode == "imm":
            return self._fetch()
        if mode == "acc":
            return self.a
        return self.read(self._address(mode))

    # -- arithmetic -------------------------------------------------------

    def _adc(self, value):
        carry = 1 if self.flag(C) else 0
        result = self.a + value + carry
        self.set_flag(V, (~(self.a ^ value) & (self.a ^ result) & 0x80) != 0)
        self.set_flag(C, result > 0xFF)
        self.a = self._nz(result & 0xFF)

    def _sbc(self, value):
        carry = 1 if self.flag(C) else 0
        result = self.a - value - (1 - carry)
        self.set_flag(V, ((self.a ^ value) & (self.a ^ result) & 0x80) != 0)
        self.set_flag(C, result >= 0)
        self.a = self._nz(result & 0xFF)

    def _compare(self, register, value):
        result = register - value
        self.set_flag(C, result >= 0)
        self._nz(result & 0xFF)

    # -- execution --------------------------------------------------------

    def step(self):
        if self.pc == 0xFFFF:
            raise CPUError("ran off the end of memory")
        opcode = self._fetch()
        if opcode not in OPCODES:
            raise CPUError("illegal opcode $%02X at $%04X" % (opcode, self.pc - 1))
        name, mode = OPCODES[opcode]
        self.instructions += 1
        handler = getattr(self, "_op_" + name)
        handler(mode)

    def _op_branch(self, mode, condition):
        offset = self._fetch()
        if offset & 0x80:
            offset -= 0x100
        if condition:
            self.pc = (self.pc + offset) & 0xFFFF

    def _op_lda(self, mode):
        self.a = self._nz(self._value(mode))

    def _op_ldx(self, mode):
        self.x = self._nz(self._value(mode))

    def _op_ldy(self, mode):
        self.y = self._nz(self._value(mode))

    def _op_sta(self, mode):
        self.write(self._address(mode), self.a)

    def _op_stx(self, mode):
        self.write(self._address(mode), self.x)

    def _op_sty(self, mode):
        self.write(self._address(mode), self.y)

    def _op_tax(self, mode):
        self.x = self._nz(self.a)

    def _op_tay(self, mode):
        self.y = self._nz(self.a)

    def _op_txa(self, mode):
        self.a = self._nz(self.x)

    def _op_tya(self, mode):
        self.a = self._nz(self.y)

    def _op_tsx(self, mode):
        self.x = self._nz(self.sp)

    def _op_txs(self, mode):
        self.sp = self.x

    def _op_adc(self, mode):
        self._adc(self._value(mode))

    def _op_sbc(self, mode):
        self._sbc(self._value(mode))

    def _op_and(self, mode):
        self.a = self._nz(self.a & self._value(mode))

    def _op_ora(self, mode):
        self.a = self._nz(self.a | self._value(mode))

    def _op_eor(self, mode):
        self.a = self._nz(self.a ^ self._value(mode))

    def _op_cmp(self, mode):
        self._compare(self.a, self._value(mode))

    def _op_cpx(self, mode):
        self._compare(self.x, self._value(mode))

    def _op_cpy(self, mode):
        self._compare(self.y, self._value(mode))

    def _op_bit(self, mode):
        value = self._value(mode)
        self.set_flag(Z, (self.a & value) == 0)
        self.set_flag(N, value & 0x80)
        self.set_flag(V, value & 0x40)

    def _rmw(self, mode, transform):
        if mode == "acc":
            self.a = transform(self.a)
        else:
            address = self._address(mode)
            self.write(address, transform(self.read(address)))

    def _op_asl(self, mode):
        def transform(value):
            self.set_flag(C, value & 0x80)
            return self._nz((value << 1) & 0xFF)

        self._rmw(mode, transform)

    def _op_lsr(self, mode):
        def transform(value):
            self.set_flag(C, value & 0x01)
            return self._nz(value >> 1)

        self._rmw(mode, transform)

    def _op_rol(self, mode):
        def transform(value):
            carry = 1 if self.flag(C) else 0
            self.set_flag(C, value & 0x80)
            return self._nz(((value << 1) | carry) & 0xFF)

        self._rmw(mode, transform)

    def _op_ror(self, mode):
        def transform(value):
            carry = 0x80 if self.flag(C) else 0
            self.set_flag(C, value & 0x01)
            return self._nz((value >> 1) | carry)

        self._rmw(mode, transform)

    def _op_inc(self, mode):
        address = self._address(mode)
        self.write(address, self._nz(self.read(address) + 1))

    def _op_dec(self, mode):
        address = self._address(mode)
        self.write(address, self._nz(self.read(address) - 1))

    def _op_inx(self, mode):
        self.x = self._nz(self.x + 1)

    def _op_iny(self, mode):
        self.y = self._nz(self.y + 1)

    def _op_dex(self, mode):
        self.x = self._nz(self.x - 1)

    def _op_dey(self, mode):
        self.y = self._nz(self.y - 1)

    def _op_jmp(self, mode):
        if mode == "ind":
            low = self._fetch()
            pointer = low | (self._fetch() << 8)
            target_low = self.read(pointer)
            target_high = self.read((pointer & 0xFF00) | ((pointer + 1) & 0xFF))
            self.pc = target_low | (target_high << 8)
        else:
            self.pc = self._address(mode)

    def _op_jsr(self, mode):
        target = self._address(mode)
        return_address = (self.pc - 1) & 0xFFFF
        self.push((return_address >> 8) & 0xFF)
        self.push(return_address & 0xFF)
        self.pc = target

    def _op_rts(self, mode):
        low = self.pull()
        high = self.pull()
        self.pc = ((low | (high << 8)) + 1) & 0xFFFF

    def _op_rti(self, mode):
        self.p = (self.pull() | U) & ~B & 0xFF
        low = self.pull()
        high = self.pull()
        self.pc = low | (high << 8)

    def _op_brk(self, mode):
        raise CPUError("BRK executed at $%04X" % (self.pc - 1))

    def _op_pha(self, mode):
        self.push(self.a)

    def _op_php(self, mode):
        self.push(self.p | B | U)

    def _op_pla(self, mode):
        self.a = self._nz(self.pull())

    def _op_plp(self, mode):
        self.p = (self.pull() | U) & ~B & 0xFF

    def _op_clc(self, mode):
        self.set_flag(C, False)

    def _op_sec(self, mode):
        self.set_flag(C, True)

    def _op_cld(self, mode):
        self.set_flag(D, False)

    def _op_sed(self, mode):
        self.set_flag(D, True)

    def _op_cli(self, mode):
        self.set_flag(I, False)

    def _op_sei(self, mode):
        self.set_flag(I, True)

    def _op_clv(self, mode):
        self.set_flag(V, False)

    def _op_nop(self, mode):
        pass

    def _op_bcc(self, mode):
        self._op_branch(mode, not self.flag(C))

    def _op_bcs(self, mode):
        self._op_branch(mode, self.flag(C))

    def _op_beq(self, mode):
        self._op_branch(mode, self.flag(Z))

    def _op_bne(self, mode):
        self._op_branch(mode, not self.flag(Z))

    def _op_bmi(self, mode):
        self._op_branch(mode, self.flag(N))

    def _op_bpl(self, mode):
        self._op_branch(mode, not self.flag(N))

    def _op_bvc(self, mode):
        self._op_branch(mode, not self.flag(V))

    def _op_bvs(self, mode):
        self._op_branch(mode, self.flag(V))

    # -- convenience ------------------------------------------------------

    def run(self, max_instructions=5_000_000):
        for _ in range(max_instructions):
            self.step()
        raise CPUError("instruction limit reached (infinite loop?)")


# Oric text screen geometry.
SCREEN_BASE = 0xBB80
SCREEN_WIDTH = 40
SCREEN_HEIGHT = 28


class Machine:
    """A 6502 plus the Oric text screen, for headless test runs."""

    def __init__(self):
        self.cpu = CPU()
        self.mem = self.cpu.mem
        # a freshly booted Oric has the text screen filled with spaces
        self.mem[SCREEN_BASE:SCREEN_BASE + SCREEN_WIDTH * SCREEN_HEIGHT] = \
            b" " * (SCREEN_WIDTH * SCREEN_HEIGHT)
        self.output = []

    def load(self, program, org=0x0500):
        self.mem[org:org + len(program)] = program

    def run_at(self, address=0x0500, max_instructions=5_000_000):
        self.cpu.pc = address
        self.cpu.run(max_instructions)

    def screen_rows(self):
        rows = []
        for row in range(SCREEN_HEIGHT):
            base = SCREEN_BASE + row * SCREEN_WIDTH
            text = "".join(chr(self.mem[base + col] & 0x7F)
                           for col in range(SCREEN_WIDTH))
            rows.append(text.rstrip())
        return rows

    def screen_text(self):
        rows = self.screen_rows()
        while rows and not rows[-1]:
            rows.pop()
        return "\n".join(rows)
