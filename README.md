# oc — a BASIC compiler for the Oric-1, Oric Atmos and Oric Stratos

`oc` compiles Oric BASIC programs into standalone 6502 machine code and writes
a standard Oric tape image (`.tap`) with the autorun flag set. The compiled
program does not need the BASIC ROM at run time: maths, strings, `PRINT`,
`FOR`/`NEXT`, `GOSUB`/`RETURN`, `ON ... GOTO/GOSUB`, `DATA`/`READ` and the rest
are implemented by a small machine-code runtime linked into every image.

```
$ python3 oc.py examples/hello.bas
oc: examples/hello.bas -> examples/hello.tap
    tape name   HELLO
    load/run at $0500-$22E7 (7656 bytes)
    in Oricutron: insert the tape (it autoruns); on a real Oric: CLOADM""
```

## Author and licence

Written by Paul F. Johnson.

Released under the DILLIGAF licence — see [LICENSE](LICENSE). Do what you like
with it; if it breaks, that is your problem.

## Requirements

* Python 3.7 or newer. Nothing else — the 6502 assembler is part of the
  project, so no cross-assembler or link step is needed.
* An Oric with 48K or more (Oric-1 48K, Atmos, Stratos; on a Telestrat use the
  Oric compatibility mode), or Oricutron.

## Quick start

```sh
git clone <this repository> oric-comp
cd oric-comp
make                 # builds examples/*.bas into build/*.tap
make test            # runs the full test suite

python3 oc.py examples/hello.bas -o build/hello.tap --asm build/hello.asm
```

### Running in Oricutron

Oricutron is installed in `/Applications/Oricutron` with a launcher at
`/opt/homebrew/bin/oricutron` (see [Oricutron on this machine](#oricutron-on-this-machine)).

```sh
oricutron -m atmos -t build/hello.tap
```

With the build installed here the tape starts by itself a moment after the
ROM has booted. Stock upstream Oricutron instead stops at the BASIC prompt and
expects you to type

```
CLOADM""
```

(`CLOADM""` accepts the next file on the tape whatever its name; you can also
use `CLOADM"HELLO"`). The ROM loads the code to `$0500` and, because the tape
header carries the autorun flag (`$C7` in header byte 3), jumps straight into
it. The screen clears or fills as the program directs.

The same image can be written to a real cassette, or dragged into most Oric
emulators; the format is the ordinary Oric-1/Atmos tape block format.

## Oricutron on this machine

Oricutron 1.2.0 (upstream commit `002279f`) is built from source in
`build/vendor/oricutron` (gitignored) and installed as:

* `/Applications/Oricutron/oricutron` — the binary, `oricutron.cfg`, `roms/`,
  `images/`, the licence and the user guide.
* `/opt/homebrew/bin/oricutron` — a launcher script on `PATH`.

The local patches to upstream are:

* the macOS `chdir` in `main()` is gone, so relative tape and disk paths work;
* a machine-code tape whose header carries the autorun flag is loaded directly
  and started once the ROM has booted, instead of typing `CLOADM""` through the
  queued key injection (which cannot produce the shifted quote and so always
  failed with `?SYNTAX ERROR`).

* `ORIC_TYPE="..."` types a scripted string into the ROM keyboard buffer once
  BASIC is up, `ORIC_MARK="addr,value"` stops the emulator with
  `MARKER frame=N cycles=C` when `mem[addr]` holds that value, `ORIC_WARP=1`
  runs as fast as the host allows (frame counting is unchanged, so timing runs
  stay valid) and `ORIC_DUMP=<frame>` prints the text screen at that frame for
  debugging. The speed comparison in the Pac-Man section is scripted with
  these variables.

The installed configuration uses `rendermode = software`: the OpenGL renderer
crashes in `libGL`'s `glMatrixMode` on this macOS/arm64, and `-R soft` selects
the working renderer if you use your own config file.

## Demo

[`examples/demo.bas`](examples/demo.bas) uses the whole language: it asks for
a name and a decoration with `INPUT` and `GET`, then runs a prime sieve, a
bubble sort over `DATA`, string functions, `DEF FN`, `SOUND`/`PLAY` and a
HIRES scene whose extra decoration is the one chosen at the prompt.

![Text screen of the demo](docs/demo-text.png)

![HIRES screen of the demo](docs/demo-hires.png)

The screenshots are the emulated Oric screen after the tape has run (name
`BOB`, decoration 1), rendered by the test harness rather than grabbed from
Oricutron.

## Pac-Man example

[`examples/pacman.bas`](examples/pacman.bas) is a playable Pac-Man in about
110 BASIC statements. It builds the 19×20 cell maze from `DATA`, draws it by
`POKE`ing the HIRES bitmap directly, and sets the colour of each character
row through the ULA ink attribute (the first byte of every 40-byte bitmap row):
the maze is blue above the middle and green below it, Pac-Man is white, the
three ghosts are red, yellow and magenta, and their rows light up as they move.
Ghosts chase Pac-Man along the corridors, pellets score 10, the four big
pellets score 40 and turn the ghosts blue for a while so they can be eaten for
200, and three lives are kept. Sound comes from `SOUND`/`PLAY`: a blip per
pellet, a jingle when a ghost is eaten, a death tune and a level-cleared tune.
A five-entry high score table is drawn at the top of the program and again at
game over, with the score inserted in order.

The score itself is drawn in the empty strip under the maze, in a small `DATA`
driven digit font, and is redrawn whenever it changes. Left alone for a few
seconds the game plays itself: Pac-Man starts steering in random directions,
eating pellets while the ghosts chase him, so the screen is never still.

```sh
make
oricutron -m atmos -t build/pacman.tap
```

Keys are `A` left, `D` right, `W` up, `S` down.

![HIRES screen of the Pac-Man example](docs/pacman-hires.png)

A HIRES program must end below `$A000`, because the bitmap it draws into starts
there and would otherwise overwrite the running code. `oc` accepts images up to
`$B000` and enforces the tighter limit itself for programs that contain
`HIRES`: one that grows past `$A000` is refused with
`program is too large for HIRES: N bytes, ... (M over)`. This example is
39,438 bytes and ends at `$9F0D`.

### Interpreted versus compiled speed

Everything below was measured in Oricutron, on the same emulated machine and
the same 50 Hz frame clock, so the two sides are directly comparable. The
test program is the same game source
([`examples/basic/pacman.bas`](examples/basic/pacman.bas)) in both cases: it
does not read the keyboard, it follows a fixed "planned route" (eight cells
left along the bottom corridor, then eighteen cells up the left corridor) and
pokes a marker when the route is done, which stops the emulator and reports the
frame count.

| stage | ROM BASIC (interpreted) | compiled with `oc` | speed-up |
| --- | --- | --- | --- |
| boot (+ typing the program) | 4.1 s | 4.0 s | — |
| maze drawn (399 cells) | 154.8 s | 14.3 s | 10.8× |
| planned route, 26 moves | 209.2 s | 22.6 s | **9.3×** |
| the 25 moves after the first | 49.8 s | 7.7 s | 6.5× |
| one game tick | 1.99 s | 0.31 s | 6.5× |

So the compiled game completes the same planned route in **22.6 s where the
interpreted BASIC takes 209.2 s** — about nine times faster — and a single
move costs 0.31 s instead of 2 s. The interpreted side is slow enough that the
route takes over three minutes of Oric time, which is why the same game is not
playable as plain BASIC.

The smaller fixed workload used earlier in this README, a 400 iteration
`POKE`/add loop, measures 245 frames (4.90 s) interpreted and 21 frames
(0.42 s) compiled in the same emulator: **11.7×**.

To reproduce either side, compile the timing build and run it, or type it into
the ROM and run it:

```sh
python3 oc.py examples/basic/pacman.bas -o build/pac-route.tap
oricutron -m atmos -t build/pac-route.tap        # compiled, ~23 s of Oric time
```

The same file runs unchanged in the Oric's own BASIC (`CLOAD`-free: type it in,
or feed it with `ORIC_TYPE` as the measurement does). It is deliberately not in
`examples/` itself, so `make` and the test suite keep compiling only the
compiled examples.

Two notes on method. The timings above are emulator frames, and Oricutron
counts 20,000 CPU cycles per 50 Hz frame; the bundled test model in
`tests/emu6502.py` reports fewer cycles for the same code (roughly a third of
Oricutron's count), so cycle figures from that model are only useful for
comparing two programs inside it, not for absolute times. The typing overhead
for the interpreted runs is removed by subtracting the boot-only run, and the
"maze drawn" probe (`POKE 48581,1`) confirms each run reached the end of the
route rather than stopping on an error.

For a Stratos/Telestrat in Oric mode, use the same tape — the compiler makes no
ROM calls and does not depend on the machine's disk or banked systems.

## What is compiled

| Area | Supported |
| --- | --- |
| Statements | `PRINT` (`;` `,` `TAB` `SPC`), `LET`, `IF/THEN/ELSE`, `GOTO`, `GOSUB`, `RETURN`, `ON ... GOTO`, `ON ... GOSUB`, `FOR/NEXT/STEP`, `DIM`, `DATA`, `READ`, `RESTORE [line]`, `DEF FN`, `POKE`, `CLS`/`TEXT`, `REM`, `END`/`STOP` |
| Input | `INPUT` (with an optional prompt), `GET`, `KEY$` (non blocking key read) |
| Graphics | `HIRES`, `PLOT`, `DRAW`, `CIRCLE` on the 240×200 Oric HIRES screen |
| Sound | `SOUND channel,period,duration` and `PLAY "music"` on the AY-3-8912 |
| Numbers | signed 16.16 fixed point, 32 bit arithmetic: `+ - * / ^ MOD`, comparisons, bitwise `AND`/`OR`/`NOT` |
| Strings | literals, `+` concatenation, comparisons, `LEN`, `ASC`, `VAL`, `CHR$`, `STR$`, `LEFT$`, `MID$`, `RIGHT$` |
| Numeric functions | `ABS`, `SGN`, `INT`, `SQR`, `RND`, `PEEK` |
| Arrays | one and two dimensional, numeric and string |
| Control | `ON` out of range falls through to the next statement, as on the Oric |

A full reference, including exact semantics and deviations from the
interpreter, is in [docs/language.md](docs/language.md). How the compiler and
runtime work is in [docs/internals.md](docs/internals.md).

### Not supported

`FILL`, `INK`, `PAPER`, `CALL`, `LOAD`/`SAVE`,
`CLOAD`/`CSAVE`, `LIST`/`RUN`/`NEW`, `TRON`/`TROFF`, `WAIT`, `SHOOT`/`ZAP`,
and the trigonometric functions (`SIN`, `COS`, `TAN`, `ATN`, `EXP`, `LOG`) are
rejected at compile time with a clear error naming the command. Nothing is
silently mistranslated: if a program uses an unsupported statement the compile
fails instead of producing code that misbehaves on the Oric.

Graphics are monochrome: pixels are set in the current ink colour on a black
background, with no `INK`/`PAPER`/`PATTERN` control. `PRINT` while in HIRES
mode writes to the three text lines under the bitmap, and scrolling them is
not supported.

Other deliberate differences from the interpreter:

* all numeric values are 16.16 fixed point, so the range is
  `-32768` to `32767.99998` with about five decimal digits, not the
  interpreter's five-byte floating point;
* `INPUT` reads one value per line: `INPUT A,B` prompts for `A`, presses
  RETURN, then prompts for `B`, where the interpreter would accept `1,2` on a
  single line;
* `PRINT` of a number shows at most four decimal places, truncated;
* variables are case-insensitive but otherwise distinct by their full name
  (`TOTAL` and `TOT` are different variables, whereas the interpreter's
  two-character significance would merge them);
* compiled programs run with interrupts disabled, so the ROM's interrupt
  driven keyboard scan and cursor blink stop; `INPUT`, `GET` and `KEY$` read
  the keyboard matrix themselves, and screen output is written directly to
  `$BB80`.

## Repository layout

```
oc.py                  command line compiler
oricbasic/lexer.py     BASIC tokeniser (keyword stuffing, hex, DATA, REM)
oricbasic/parser.py    recursive descent parser producing an AST
oricbasic/codegen.py   6502 code generation
oricbasic/runtime.asm  6502 runtime library (assembled into every program)
oricbasic/assembler.py self-contained two-pass 6502 assembler
oricbasic/tap.py       Oric tape image writer/reader
oricbasic/compiler.py  shared compile pipeline
examples/              BASIC example programs
tests/                 unit, runtime and end-to-end tests
tests/emu6502.py       6502 emulator + Oric text screen used by the tests
docs/                  language and internals documentation
```

`make` writes intermediate listings and binaries to `build/`, which is ignored
by git (along with `__pycache__` and object files).

## Testing

```sh
make test
```

The tests assemble the runtime, compile BASIC programs, write tape images,
reload them and execute the machine code on the bundled 6502 emulator,
comparing what appears in emulated Oric screen memory and HIRES bitmap. That
exercises the lexer, parser, code generator, assembler, tape writer and runtime
together, including the keyboard matrix (simulated VIA/PSG) for `INPUT`.

If Oricutron is installed, `ORICUTRON=/path/to/oricutron make test` also boots
the real emulator with a compiled tape and fails if it rejects the image or
crashes; without Oricutron present the test is skipped.

The compiler and its runtime have been run end to end in Oricutron on this
machine: the tape autoruns into `$0500` and the example programs draw their
text and HIRES screens there as well as in the bundled emulator.
