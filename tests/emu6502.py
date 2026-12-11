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
        self.cycles = 0
        self.read_hook = None
        self.write_hook = None

    # -- memory and stack -------------------------------------------------

    def read(self, address):
        address &= 0xFFFF
        if self.read_hook is not None:
            value = self.read_hook(address)
            if value is not None:
                return value
        return self.mem[address]

    def write(self, address, value):
        address &= 0xFFFF
        value &= 0xFF
        self.mem[address] = value
        if self.write_hook is not None:
            self.write_hook(address, value)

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
        self.cycles += 1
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

# Oric HIRES bitmap.
HIRES_BASE = 0xA000
HIRES_WIDTH = 240
HIRES_HEIGHT = 200

# VIA registers used by the keyboard.
VIA_PB = 0x0300
VIA_DDRB = 0x0302
VIA_DDRA = 0x0303
VIA_PCR = 0x030C
VIA_ORA2 = 0x030F

# Unshifted key positions, (row, column), matching the Oric matrix.
KEY_POSITIONS = {
    "7": (0, 0), "N": (0, 1), "5": (0, 2), "V": (0, 3), "1": (0, 5),
    "X": (0, 6), "3": (0, 7),
    "J": (1, 0), "T": (1, 1), "R": (1, 2), "F": (1, 3), "Q": (1, 6),
    "D": (1, 7),
    "M": (2, 0), "6": (2, 1), "B": (2, 2), "4": (2, 3), "Z": (2, 5),
    "2": (2, 6), "C": (2, 7),
    " ": (3, 0), ",": (3, 1), ".": (3, 2),
    "K": (4, 0), "9": (4, 1), ";": (4, 2), "-": (4, 3), "\\": (4, 6),
    "'": (4, 7),
    "U": (5, 0), "I": (5, 1), "O": (5, 2), "P": (5, 3), "]": (5, 6),
    "[": (5, 7),
    "Y": (6, 0), "H": (6, 1), "G": (6, 2), "E": (6, 3), "A": (6, 5),
    "S": (6, 6), "W": (6, 7),
    "8": (7, 0), "L": (7, 1), "0": (7, 2), "/": (7, 3), "=": (7, 7),
    "\r": (7, 5),
}
SHIFT_KEYS = {(3, 4), (7, 4)}


class Machine:
    """A 6502 plus the Oric text screen, for headless test runs."""

    def __init__(self):
        self.cpu = CPU()
        self.mem = self.cpu.mem
        # a freshly booted Oric has the text screen filled with spaces
        self.mem[SCREEN_BASE:SCREEN_BASE + SCREEN_WIDTH * SCREEN_HEIGHT] = \
            b" " * (SCREEN_WIDTH * SCREEN_HEIGHT)
        self.output = []
        # Keyboard model: the PSG selects a column, VIA port B a row.
        self.keys = set()
        self.key_events = []      # (start cycle, end cycle, {(row, col)})
        self.pb = 0xFF
        # Sound chip: 16 registers, port A (register 14) selecting a keyboard
        # column.  A register number is latched when PCR pulses $FF then $DD,
        # data when it pulses $FD then $DD.
        self.psg = bytearray(16)
        self.psg[7] = 0xFF
        self.psg[14] = 0xFF
        self.psg_reg = 0
        self.psg_latch = 0
        self.psg_writes = []
        self.pcr = 0
        self.cpu.read_hook = self._read_io
        self.cpu.write_hook = self._write_io

    def load(self, program, org=0x0500):
        self.mem[org:org + len(program)] = program

    def run_at(self, address=0x0500, max_instructions=5_000_000):
        self.cpu.pc = address
        self.cpu.run(max_instructions)

    def screen_rows(self):
        rows = []
        for row in range(SCREEN_HEIGHT):
            base = SCREEN_BASE + row * SCREEN_WIDTH
            # Bytes with bits 5 and 6 clear are serial attributes (colour,
            # text style, video mode).  They occupy a cell but show as blank.
            text = "".join(" " if (self.mem[base + col] & 0x60) == 0
                           else chr(self.mem[base + col] & 0x7F)
                           for col in range(SCREEN_WIDTH))
            rows.append(text.rstrip())
        return rows

    def screen_text(self):
        rows = self.screen_rows()
        while rows and not rows[-1]:
            rows.pop()
        return "\n".join(rows)

    # -- keyboard / VIA model ---------------------------------------------

    def _active_keys(self):
        now = self.cpu.cycles
        keys = set(self.keys)
        for start, end, chord in self.key_events:
            if start <= now < end:
                keys |= chord
        return keys

    def _read_io(self, address):
        if address == VIA_PB:
            row = self.pb & 0x07
            column_mask = self.psg[14]
            pressed = any(row == key_row and not (column_mask >> key_col) & 1
                          for key_row, key_col in self._active_keys())
            return (self.pb & 0xF8) | (0x08 if pressed else 0)
        return None

    def _write_io(self, address, value):
        if address == VIA_PB:
            # PB3 is an input on the Oric, so its latch bit is not set by a write.
            self.pb = value & 0xF7
        elif address == VIA_ORA2:
            self.psg_latch = value
        elif address == VIA_PCR:
            if value == 0xDD and self.pcr != 0xDD:
                if self.pcr == 0xFF:
                    self.psg_reg = self.psg_latch & 0x0F
                else:
                    self.psg[self.psg_reg] = self.psg_latch
                    self.psg_writes.append((self.psg_reg, self.psg_latch))
            self.pcr = value

    def type_text(self, text, press=25000, gap=40000, shift=False,
                  start_delay=150000):
        """Schedule the characters of text as keyboard events."""
        now = max([event[1] for event in self.key_events] +
                  [self.cpu.cycles]) + start_delay
        for char in text:
            if shift and char.isalpha():
                chord = {KEY_POSITIONS[char.upper()]} | SHIFT_KEYS
            else:
                chord = {KEY_POSITIONS[char]}
            self.key_events.append((now, now + press, chord))
            now += press + gap
        return now

    # -- HIRES helpers -----------------------------------------------------

    def hires_byte(self, x, y):
        return self.mem[HIRES_BASE + y * 40 + x // 6]

    def hires_pixel(self, x, y):
        if not (0 <= x < HIRES_WIDTH and 0 <= y < HIRES_HEIGHT):
            raise ValueError("pixel outside the HIRES screen")
        return 1 if self.hires_byte(x, y) & (0x20 >> (x % 6)) else 0
