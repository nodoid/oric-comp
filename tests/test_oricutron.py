"""Optional smoke test against a real Oricutron install.

The rest of the suite runs generated code on tests/emu6502.py, which is our own
model.  When Oricutron is available this test boots it with a compiled tape so
a real emulator + real Oric ROM accepts the image.  It cannot type CLOADM""
(Oricutron offers no scripted keyboard input from the command line), so the
autorun jump itself is still covered by the ROM convention documented in
docs/internals.md.

Set ORICUTRON to the emulator binary, or have ``oricutron`` on PATH, and make
sure its ROMs are installed next to it.  Without those the test skips.
"""

import os
import shutil
import subprocess
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
import sys                                          # noqa: E402
sys.path.insert(0, ROOT)

from oricbasic import tap                          # noqa: E402
from oricbasic.compiler import ORG, compile_text   # noqa: E402

ORICUTRON = os.environ.get("ORICUTRON") or shutil.which("oricutron")

SMOKE = """
10 CLS
20 PRINT "ORICUTRON SMOKE TEST"
30 END
"""


@unittest.skipUnless(ORICUTRON,
                     "Oricutron not installed (set ORICUTRON to its path)")
class OricutronTest(unittest.TestCase):
    def test_emulator_accepts_compiled_tape(self):
        result = compile_text(SMOKE)
        image = tap.build_tap("OCSMOKE", result.code, start=ORG)
        workdir = tempfile.mkdtemp(prefix="oc-smoke-")
        self.addCleanup(shutil.rmtree, workdir, True)
        tape_path = os.path.join(workdir, "ocsmoke.tap")
        with open(tape_path, "wb") as handle:
            handle.write(image)

        env = dict(os.environ)
        env.setdefault("SDL_VIDEODRIVER", "dummy")
        env.setdefault("SDL_AUDIODRIVER", "dummy")
        # -R soft matters when SDL runs without a real display: the dummy
        # video driver cannot create an OpenGL context, so the default
        # renderer would fail before the emulator ever starts.
        command = [ORICUTRON, "-m", "atmos", "-R", "soft", "-t", tape_path,
                   "--turbotape", "on"]
        process = subprocess.Popen(command, stdout=subprocess.PIPE,
                                   stderr=subprocess.STDOUT, env=env,
                                   cwd=os.path.dirname(ORICUTRON) or None)
        try:
            time.sleep(5)
            alive = process.poll() is None
            output = b""
            if not alive:
                output = process.stdout.read() or b""
        finally:
            if process.poll() is None:
                process.terminate()
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    process.kill()
        text = output.decode("latin-1", "replace")

        # A missing ROM set or an unusable SDL video driver is an environment
        # problem, not a compiler problem.
        lowered = text.lower()
        if not alive and ("rom" in lowered or "sdl" in lowered
                          or "could not open" in lowered
                          or "no such file" in lowered):
            self.skipTest("Oricutron could not start here: %s" % text.strip())

        self.assertTrue(alive,
                        "Oricutron exited while loading the tape:\n%s" % text)


if __name__ == "__main__":
    unittest.main()
