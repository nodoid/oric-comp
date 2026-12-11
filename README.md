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
    load/run at $0500-$21FE (7423 bytes)
    in Oricutron: insert the tape, then CLOADM""
```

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

```sh
oricutron -m atmos -t build/hello.tap
```

The Oric starts at the BASIC prompt. Type

```
CLOADM""
```

(`CLOADM""` accepts the next file on the tape whatever its name; you can also
use `CLOADM"HELLO"`). The ROM loads the code to `$0500` and, because the tape
header carries the autorun flag (`$C7` in header byte 3), jumps straight into
it. The screen clears or fills as the program directs.

The same image can be written to a real cassette, or dragged into most Oric
emulators; the format is the ordinary Oric-1/Atmos tape block format.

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
crashes. Oricutron offers no way to type `CLOADM""` from a script, so that
test checks boot and tape acceptance, not the autorun jump itself; without
Oricutron present it is skipped.

The compiler and its runtime have not been run inside Oricutron in this
environment (Oricutron is not installed here and its ROMs are not
distributable), so the end-to-end verification is against the emulator and the
documented tape layout. The images use the standard Oric tape block format and
the ROM's `CLOADM` autorun convention described above.
