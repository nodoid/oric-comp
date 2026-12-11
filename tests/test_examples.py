"""Compile every shipped example and run the resulting tape image."""

import glob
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


# Examples that keep running by themselves: they are driven with a few key
# presses for a fixed cycle budget instead of being traced to rt_halt.
INTERACTIVE = {"pacman.bas"}


def trace_halt(blob, halt_address, typed=None):
    entry = tap.read_tap(blob)[0]
    machine = emu6502.Machine()
    machine.load(entry["data"], entry["start"])
    if typed:
        machine.type_text(typed)
    cpu = machine.cpu
    cpu.pc = entry["start"]
    for _ in range(6_000_000):
        if cpu.pc == halt_address:
            return machine
        cpu.step()
    raise AssertionError("program did not reach rt_halt")


class ExampleTest(unittest.TestCase):
    def test_examples_build_and_run(self):
        for path in sorted(glob.glob(os.path.join(ROOT, "examples", "*.bas"))):
            with self.subTest(example=os.path.basename(path)):
                with open(path) as handle:
                    source = handle.read()
                result = compile_text(source)
                image = tap.build_tap("TEST", result.code, start=ORG)
                entry = tap.read_tap(image)[0]
                self.assertEqual(entry["start"], ORG)
                self.assertTrue(entry["autorun"])
                name = os.path.basename(path)
                if name in INTERACTIVE:
                    # The game loop returns only when a life is lost, so run it
                    # for a while and check that it is playing: a maze in the
                    # bitmap and no runtime error on the screen.
                    machine = emu6502.Machine()
                    machine.load(entry["data"], entry["start"])
                    machine.type_text("DDDD", press=20000, gap=20000,
                                      start_delay=3_500_000)
                    cpu = machine.cpu
                    cpu.pc = entry["start"]
                    for _ in range(6_000_000):
                        cpu.step()
                    self.assertNotIn("ERROR", machine.screen_text())
                    walls = machine.mem[0xA040:0xA040 + 40 * 160].count(255)
                    self.assertGreater(walls, 50, "maze was not drawn")
                    continue
                # The demo asks for a name and a decoration before it runs.
                typed = "BOB\r1" if name == "demo.bas" else None
                machine = trace_halt(image, result.symbols["rt_halt"], typed)
                self.assertTrue(machine.screen_text().strip(),
                                "example produced no output")

    def test_extra_semantics(self):
        source = """
10 CLS
20 ON 3 GOTO 100,200,300
100 PRINT "ONE":END
200 PRINT "TWO":END
300 PRINT "THREE"
310 RESTORE 400
320 READ N$
330 PRINT N$
340 POKE 40960,65
350 PRINT PEEK(40960)
360 PRINT VAL("-2.5")
370 GOSUB 500
380 END
400 DATA "RESTORED"
500 PRINT "SUB"
510 RETURN
"""
        result = compile_text(source)
        image = tap.build_tap("T", result.code, start=ORG)
        machine = trace_halt(image, result.symbols["rt_halt"])
        rows = [line.strip() for line in machine.screen_rows() if line.strip()]
        self.assertEqual(rows, ["THREE", "RESTORED", "65", "-2.5", "SUB"])


if __name__ == "__main__":
    unittest.main()
