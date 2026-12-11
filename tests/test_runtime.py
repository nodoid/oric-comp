"""Direct tests of the generated 6502 runtime.

These tests assemble the runtime with a hand written driver and run it on the
bundled 6502 emulator, checking the text that appears in Oric screen memory.
They catch assembler and runtime bugs before the BASIC front end is involved.
"""

import os
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, ROOT)
sys.path.insert(0, HERE)

from oricbasic.assembler import Assembler          # noqa: E402
import emu6502                                     # noqa: E402


def fixed(value):
    return int(round(value * 65536)) & 0xFFFFFFFF


def store(label, value, offset=0):
    """Assembly that stores a 32 bit little-endian value into label+offset."""
    lines = []
    for index in range(4):
        lines.append("        lda #$%02X" % ((value >> (8 * index)) & 0xFF))
        lines.append("        sta %s+%d" % (label, offset + index))
    return "\n".join(lines)


class RuntimeTest(unittest.TestCase):
    def assemble_and_run(self, driver):
        with open(os.path.join(ROOT, "oricbasic", "runtime.asm")) as handle:
            runtime = handle.read()
        source = (".org $0500\nstart:\n" + driver + "\n        jmp rt_halt\n" + runtime
                  + "\nheap_start:\n")
        code, symbols = Assembler().assemble(source, org=0x0500)
        machine = emu6502.Machine()
        machine.load(code, 0x0500)
        cpu = machine.cpu
        cpu.pc = 0x0500
        halt = symbols["rt_halt"]
        for _ in range(3_000_000):
            if cpu.pc == halt:
                break
            cpu.step()
        else:
            self.fail("program did not halt")
        return machine, symbols

    def test_arithmetic_and_printing(self):
        driver = "\n".join([
            "        lda #<heap_start",
            "        sta rt_heap",
            "        lda #>heap_start",
            "        sta rt_heap+1",
            "        jsr rt_init",
            store("rt_ra", fixed(1.5)),
            store("rt_rb", fixed(2.25)),
            "        jsr rt_fp_add",
            "        jsr rt_print_num",
            "        jsr rt_newline",
            store("rt_ra", fixed(10)),
            store("rt_rb", fixed(4)),
            "        jsr rt_fp_div",
            "        jsr rt_print_num",
            "        jsr rt_newline",
            store("rt_ra", fixed(-2.5)),
            "        jsr rt_print_num",
            "        jsr rt_newline",
            store("rt_ra", fixed(2)),
            "        jsr rt_fp_sqr",
            "        jsr rt_print_num",
            "        jsr rt_newline",
            store("rt_ra", fixed(7)),
            store("rt_rb", fixed(3)),
            "        jsr rt_fp_mod",
            "        jsr rt_print_num",
            "        jsr rt_newline",
            store("rt_ra", fixed(2)),
            store("rt_ia", 10),
            "        jsr rt_fp_pow",
            "        jsr rt_print_num",
            "        jsr rt_newline",
            "",
        ])
        machine, _ = self.assemble_and_run(driver)
        self.assertEqual(machine.screen_text().splitlines(),
                         [" 3.75", " 2.5", "-2.5", " 1.4142", " 1", " 1024"])

    def test_strings(self):
        driver = "\n".join([
            "        lda #<heap_start",
            "        sta rt_heap",
            "        lda #>heap_start",
            "        sta rt_heap+1",
            "        jsr rt_init",
            "        lda #<lit_cd",
            "        sta rt_sa",
            "        lda #>lit_cd",
            "        sta rt_sa+1",
            "        lda #<lit_ab",
            "        sta rt_sb",
            "        lda #>lit_ab",
            "        sta rt_sb+1",
            "        jsr rt_concat",
            "        jsr rt_print_str",
            "        jsr rt_newline",
            store("rt_ra", fixed(12.25)),
            "        jsr rt_str_str",
            "        jsr rt_print_str",
            "        jsr rt_newline",
            "        lda #<lit_val",
            "        sta rt_sa",
            "        lda #>lit_val",
            "        sta rt_sa+1",
            "        jsr rt_str_val",
            "        jsr rt_print_num",
            "        jsr rt_newline",
            "        lda #<lit_ab",
            "        sta rt_sa",
            "        lda #>lit_ab",
            "        sta rt_sa+1",
            "        lda #2",
            "        sta rt_ia",
            "        lda #0",
            "        sta rt_ia+1",
            "        lda #1",
            "        sta rt_ia2",
            "        lda #0",
            "        sta rt_ia2+1",
            "        jsr rt_str_mid",
            "        jsr rt_print_str",
            "        jsr rt_newline",
            "        jmp rt_halt",
            "lit_cd: .byte \"CD\",0",
            "lit_ab: .byte \"AB\",0",
            "lit_val: .byte \"3.5\",0",
            "",
        ])
        machine, _ = self.assemble_and_run(driver)
        self.assertEqual(machine.screen_text().splitlines(),
                         ["ABCD", "12.25", " 3.5", "B"])

    def test_fmt_edges(self):
        driver = "\n".join([
            "        lda #<heap_start",
            "        sta rt_heap",
            "        lda #>heap_start",
            "        sta rt_heap+1",
            "        jsr rt_init",
            store("rt_ra", fixed(0)),
            "        jsr rt_print_num",
            store("rt_ra", fixed(-0.5)),
            "        jsr rt_print_num",
            store("rt_ra", fixed(100)),
            "        jsr rt_print_num",
            "        jsr rt_newline",
            "",
        ])
        machine, _ = self.assemble_and_run(driver)
        self.assertEqual(machine.screen_text(), " 0 -.5  100")


if __name__ == "__main__":
    unittest.main()
