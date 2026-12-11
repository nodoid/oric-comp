"""End to end tests: BASIC source -> tape image -> emulated Oric screen."""

import os
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, ROOT)
sys.path.insert(0, HERE)

import emu6502                                     # noqa: E402
from oricbasic import tap                          # noqa: E402
from oricbasic.compiler import ORG, compile_text   # noqa: E402
from oricbasic.lexer import BasicError             # noqa: E402


def normalise(text):
    lines = []
    for line in text.splitlines():
        words = " ".join(line.split())
        if words:
            lines.append(words)
    return lines


def run_basic(source, typed=None, shift=False):
    result = compile_text(source)
    machine = emu6502.Machine()
    machine.load(result.code, ORG)
    if typed:
        machine.type_text(typed, shift=shift)
    cpu = machine.cpu
    cpu.pc = ORG
    halt = result.symbols["rt_halt"]
    for step in range(6_000_000):
        if cpu.pc == halt:
            return machine, result
        cpu.step()
    raise AssertionError("program did not halt at step %d" % step)


class CompileTest(unittest.TestCase):
    def test_hello_world(self):
        machine, _ = run_basic("""
10 CLS
20 PRINT "HELLO FROM OC"
30 FOR I=1 TO 5
40 PRINT I;" SQUARED IS ";I*I
50 NEXT I
60 END
""")
        self.assertEqual(normalise(machine.screen_text()), [
            "HELLO FROM OC",
            "1 SQUARED IS 1",
            "2 SQUARED IS 4",
            "3 SQUARED IS 9",
            "4 SQUARED IS 16",
            "5 SQUARED IS 25",
        ])

    def test_gosub_on_gosub_and_if(self):
        machine, _ = run_basic("""
10 CLS
20 X=2
30 ON X GOSUB 1000,2000,3000
40 PRINT "BACK"
50 GOSUB 4000
60 IF X=2 THEN PRINT "TWO" ELSE PRINT "NOT TWO"
70 IF X=3 THEN 500
80 PRINT "FALL"
90 GOTO 600
100 GOTO 10
500 PRINT "WRONG"
600 PRINT "END"
610 END
1000 PRINT "ONE":RETURN
2000 PRINT "TWO SUB":RETURN
3000 PRINT "THREE":RETURN
4000 PRINT "FOUR":RETURN
""")
        self.assertEqual(normalise(machine.screen_text()),
                         ["TWO SUB", "BACK", "FOUR", "TWO", "FALL", "END"])

    def test_arrays_data_and_functions(self):
        machine, _ = run_basic("""
10 CLS
20 DIM A(5),B$(3)
30 FOR I=0 TO 5
40 A(I)=I*I
50 NEXT I
60 FOR I=5 TO 0 STEP -1
70 PRINT A(I);
80 NEXT I
90 PRINT
100 DATA 10,20,30,"ORIC"
110 READ P,Q,R,S$
120 PRINT P;Q;R;S$
130 RESTORE
140 READ P
150 PRINT "AGAIN";P
160 B$(0)="ATMOS"
170 B$(1)="STRATOS"
180 PRINT B$(0)+" AND "+B$(1)
190 DEF FNX(N)=N*N+1
200 PRINT FNX(7)
210 PRINT LEN(B$(0));MID$(B$(0),2,3)
220 END
""")
        self.assertEqual(normalise(machine.screen_text()), [
            "25 16 9 4 1 0",
            "10 20 30 ORIC",
            "AGAIN 10",
            "ATMOS AND STRATOS",
            "50",
            "5 TMO",
        ])

    def test_comparisons_and_logic(self):
        machine, _ = run_basic("""
10 CLS
20 IF 3>2 AND 2<3 THEN PRINT "YES"
30 IF NOT 0 THEN PRINT "NOT ZERO"
40 PRINT 7 MOD 3;" ";2^10;" ";SQR(9);" ";ABS(-4);" ";SGN(-2)
50 IF "ABC"<"ABD" THEN PRINT "STRING CMP"
60 END
""")
        self.assertEqual(normalise(machine.screen_text()),
                         ["YES", "NOT ZERO", "1 1024 3 4 -1", "STRING CMP"])

    def test_print_separators(self):
        machine, _ = run_basic("""
10 CLS
20 PRINT "A";"B"
30 PRINT "C","D"
40 PRINT TAB(5);"E"
50 PRINT SPC(3);"F"
60 END
""")
        rows = machine.screen_rows()
        self.assertEqual(rows[0].rstrip(), "AB")
        self.assertEqual(rows[1].rstrip(), "C       D")
        self.assertEqual(rows[2].rstrip(), "     E")
        self.assertEqual(rows[3].rstrip(), "   F")

    def test_tap_image(self):
        result = compile_text("10 PRINT\n20 END\n")
        image = tap.build_tap("TEST", result.code, start=ORG)
        self.assertEqual(image[:4], b"\x16\x16\x16\x24")
        files = tap.read_tap(image)
        self.assertEqual(len(files), 1)
        entry = files[0]
        self.assertTrue(entry["autorun"])
        self.assertEqual(entry["start"], ORG)
        self.assertEqual(entry["end"], ORG + len(result.code) - 1)
        self.assertEqual(entry["name"], "TEST")
        self.assertEqual(entry["data"], result.code)

    def test_unsupported_commands_are_reported(self):
        with self.assertRaises(BasicError) as caught:
            compile_text("10 INK 1\n")
        self.assertIn("not supported", str(caught.exception))

    def test_sound_programs_the_psg(self):
        machine, _ = run_basic("""
10 CLS
20 SOUND 1,200,1
30 PRINT "DONE"
40 END
""")
        writes = machine.psg_writes
        self.assertIn((2, 200), writes)          # channel B period low
        self.assertIn((3, 0), writes)            # channel B period high
        self.assertIn((7, 0x7C), writes)         # tones on, ports as Oric needs
        self.assertIn((9, 12), writes)           # channel B volume
        self.assertEqual(writes[-1], (9, 0))     # note off before returning
        self.assertEqual(machine.screen_text().strip(), "DONE")

    def test_play_emits_the_note_periods(self):
        machine, _ = run_basic("""
10 CLS
20 PLAY "O4C4D4R4"
30 END
""")
        writes = machine.psg_writes
        self.assertEqual(writes[0], (0, 239))    # C4 tone period low
        self.assertEqual(writes[1], (1, 0))
        self.assertIn((0, 213), writes)          # D4
        self.assertIn((0, 239), writes)
        # exactly two notes sound, and the rest leaves all channels silent
        self.assertEqual(sum(1 for _, value in writes if value == 12), 2)
        self.assertEqual(writes[-3:], [(8, 0), (9, 0), (10, 0)])

    def test_play_rejects_bad_music(self):
        with self.assertRaises(BasicError) as caught:
            compile_text('10 PLAY "O4Z4"\n')
        self.assertIn("PLAY", str(caught.exception))
        with self.assertRaises(BasicError) as caught:
            compile_text("10 M$=\"C4\":PLAY M$\n")
        self.assertIn("string literal", str(caught.exception))

    def test_input_numbers_strings_and_get(self):
        machine, _ = run_basic("""
10 CLS
20 INPUT "NAME";N$
30 PRINT "HI ";N$
40 INPUT "AGE";A
50 PRINT A*2
60 GET K$
70 PRINT "KEY ";K$
80 END
""", typed="BOB\r21\rZ")
        self.assertEqual(normalise(machine.screen_text()),
                         ["NAME? BOB", "HI BOB", "AGE? 21", "42", "KEY Z"])

    def test_input_rejects_bad_numbers(self):
        machine, _ = run_basic("""
10 CLS
20 INPUT A
30 PRINT A
40 END
""", typed="ABC\r7\r")
        rows = normalise(machine.screen_text())
        self.assertEqual(rows[0], "? ABC")
        self.assertIn("?REDO FROM START", rows)
        self.assertEqual(rows[-1], "7")

    def test_input_shifted_letters(self):
        machine, _ = run_basic("""
10 CLS
20 INPUT N$
30 PRINT N$
40 END
""", typed="abc\r", shift=True)
        self.assertEqual(normalise(machine.screen_text()), ["? abc", "abc"])

    def test_key_dollar_is_empty_without_a_press(self):
        machine, _ = run_basic("""
10 CLS
20 A$=KEY$
30 PRINT "LEN";LEN(A$)
40 END
""")
        self.assertEqual(normalise(machine.screen_text()), ["LEN 0"])

    def test_hires_plot_draw_circle(self):
        machine, _ = run_basic("""
10 CLS
20 HIRES
30 PLOT 0,0
40 PLOT 5,1
50 PLOT 6,1
60 DRAW 20,1
70 CIRCLE 5
80 END
""")
        self.assertEqual(machine.mem[0xBFDF], 0x1E)
        for x, y in [(0, 0), (5, 1), (6, 1), (10, 1), (20, 1),
                     (25, 1), (15, 1), (20, 6)]:
            self.assertEqual(machine.hires_pixel(x, y), 1, "(%d,%d)" % (x, y))
        for x, y in [(100, 100), (0, 1), (5, 2)]:
            self.assertEqual(machine.hires_pixel(x, y), 0, "(%d,%d)" % (x, y))

    def test_draw_diagonal(self):
        machine, _ = run_basic("""
10 CLS
20 HIRES
30 DRAW 10,10
40 END
""")
        for x, y in [(0, 0), (5, 5), (10, 10), (3, 4), (10, 0)]:
            expected = 1 if x == y else 0
            self.assertEqual(machine.hires_pixel(x, y), expected,
                             "(%d,%d)" % (x, y))

    def test_cls_returns_to_text_mode(self):
        machine, _ = run_basic("""
10 CLS
20 HIRES
30 CLS
40 END
""")
        self.assertEqual(machine.mem[0xBFDF], 0x1A)

    def test_missing_line_is_reported(self):
        with self.assertRaises(BasicError) as caught:
            compile_text("10 GOTO 500\n")
        self.assertIn("missing line", str(caught.exception))

    def test_next_without_for(self):
        with self.assertRaises(BasicError) as caught:
            compile_text("10 NEXT I\n")
        self.assertIn("NEXT without FOR", str(caught.exception))

    def test_rnd_covers_the_whole_range(self):
        machine, _ = run_basic("""
10 CLS
20 HI=0
30 FOR I=1 TO 200
40 R=RND(1)
50 IF R<LO THEN LO=R
60 IF R>HI THEN HI=R
70 NEXT I
80 PRINT LO;HI
90 END
""")
        low, high = machine.screen_text().split()
        self.assertLess(float(low), 0.05)
        self.assertGreater(float(high), 0.95)

    def test_subscript_keeps_saved_operand(self):
        machine, _ = run_basic("""
10 CLS:DIM A(3)
20 A(0)=5:A(1)=3:A(2)=9:A(3)=1
30 FOR I=0 TO 2
40 FOR J=0 TO 2-I
50 IF A(J)<=A(J+1) THEN 80
60 T=A(J):A(J)=A(J+1):A(J+1)=T
70 SW=SW+1
80 NEXT J
90 NEXT I
100 FOR I=0 TO 3:PRINT A(I);:NEXT I
110 PRINT:PRINT SW
120 END
""")
        self.assertEqual(normalise(machine.screen_text()), ["1 3 5 9", "4"])

    def test_hires_blanks_its_text_lines_and_keeps_the_mode(self):
        machine, _ = run_basic("""
10 CLS
20 PRINT "TEXT BEFORE HIRES"
30 HIRES
40 END
""")
        self.assertEqual([row.strip() for row in machine.screen_rows()[25:]],
                         ["", "", ""])
        self.assertEqual(machine.mem[0xBFDF], 0x1E)
        machine, _ = run_basic("""
10 CLS
20 HIRES
30 PRINT "ONE":PRINT "TWO":PRINT "THREE"
40 END
""")
        self.assertEqual([row.strip() for row in machine.screen_rows()[25:]],
                         ["TWO", "THREE", ""])
        self.assertEqual(machine.mem[0xBFDF], 0x1E)

    def test_string_assignment_and_concat(self):
        machine, _ = run_basic("""
10 CLS
20 A$="ORIC"
30 B$=" AT"
40 C$=A$+B$+"MOS"
50 PRINT C$
60 PRINT LEFT$(C$,4);"/";RIGHT$(C$,4);"/";MID$(C$,2,2)
70 END
""")
        self.assertEqual(normalise(machine.screen_text()),
                         ["ORIC ATMOS", "ORIC/TMOS/RI"])

    def test_hires_program_must_end_below_the_bitmap(self):
        # $A000 is where HIRES draws, so a HIRES program that grows past it
        # would overwrite itself; the compiler refuses it with a clear error.
        filler = ",".join(["1"] * 6600)
        source = "10 HIRES\n20 DATA %s\n30 END\n" % filler
        with self.assertRaisesRegex(ValueError, r"too large for HIRES.*\$A000"):
            compile_text(source)
        # The same size without HIRES is still accepted.
        plain = compile_text("10 DATA %s\n20 END\n" % filler)
        self.assertGreater(plain.end_address, 0xA000)
        self.assertLessEqual(plain.end_address, 0xB000)


if __name__ == "__main__":
    unittest.main()
