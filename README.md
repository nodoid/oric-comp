# oc — a BASIC compiler for the Oric-1, Oric Atmos and Oric Stratos

`oc` compiles Oric BASIC programs into standalone 6502 machine code and writes
a standard Oric tape image (`.tap`) with the autorun flag set. The compiled
program does not need the BASIC ROM at run time -- the four sound effects
`ZAP`, `PING`, `SHOOT` and `EXPLODE` are the exceptions, because they *are* ROM
routines: maths, strings, `PRINT`, `FOR`/`NEXT`, `GOSUB`/`RETURN`,
`ON ... GOTO/GOSUB`, `DATA`/`READ` and the rest are implemented by a small
machine-code runtime linked into every image.

```
$ make
$ ./build/oc examples/hello.bas
oc: examples/hello.bas -> examples/hello.tap
    tape name   HELLO
    load/run at $0500-$248C (8077 bytes)
    in Oricutron: insert the tape (it autoruns); on a real Oric: CLOADM""
```

## Author and licence

Written by Paul F. Johnson.

Released under the DILLIGAF licence — see [LICENSE](LICENSE). Do what you like
with it; if it breaks, that is your problem.

## Requirements

* A C99 compiler (`cc`) and `make`. Nothing else — the 6502 assembler is part
  of the compiler, and the machine-code runtime is assembled by it while the
  program is compiled, so no cross-assembler or link step is needed.
* An Oric with 48K or more (Oric-1 48K, Atmos, Stratos; on a Telestrat use the
  Oric compatibility mode), or Oricutron.

## Quick start

```sh
git clone <this repository> oric-comp
cd oric-comp
make                 # builds build/oc and examples/*.bas into build/*.tap
make test            # compiles every example and checks the error paths

./build/oc examples/hello.bas -o build/hello.tap --asm build/hello.asm
```

The string heap starts at the end of the program and stops at `$A000` for a
program that uses `HIRES` (so the bitmap is never overwritten) and at `$BB00`
otherwise. A program that keeps its own data in high memory can lower the
ceiling with `--heap HH`, the high byte of the first address it must not touch,
and raise the starting point with `--heap-start HH`: `oc1` is built with
`--heap 0xB5 --heap-start 0xA0` because it writes the code it compiles below
the bitmap and needs its own heap out of the way, above it.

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

## Oricutron for the tests

`make emulator` clones Oricutron into `vendor/oricutron` (gitignored, never
committed), applies [`tools/oricutron-oc-hooks.patch`](tools/oricutron-oc-hooks.patch),
builds it with CMake and SDL2, and copies the ROMs from an installed copy
(`ORICUTRON_ROMDIR`, default `/Applications/Oricutron/roms`). The patch is
small and touches `main.c` (plus a macOS stub in `gui_x11.c`) so the test
harness can run a compiled tape without typing `CLOADM""` into the ROM:

| Variable | Effect |
| --- | --- |
| `ORIC_RUN=<tape>` | load the machine-code block and start it at its load address, skipping the ROM |
| `ORIC_WARP=1` | run as fast as the host allows |
| `ORIC_DUMP=<frame>` | print the text screen at that frame (`ORIC_DUMP_AT=addr,rows,cols` for another page) |
| `ORIC_PEEK=addr,len` | hex dump of memory at the dump point |
| `ORIC_SNAP=addr,len,file` | write raw memory to a file at the dump point |
| `ORIC_RENDER=file.ppm` | render the HIRES bitmap, with its row colours, to a PPM |
| `ORIC_MARK=addr,value` | stop when `mem[addr]` holds that value, printing `MARKER frame=N` |
| `ORIC_EXIT=1` | quit once the dump has been printed |

`ORIC_RENDER` is how the screenshots in this README and in
[docs/language.md](docs/language.md) were produced. The emulator needs the
software renderer on this macOS/arm64 (`-R soft`); the tests pass that flag.

A stock Oricutron still works for playing the tapes by hand:
`oricutron -m atmos -t build/hello.tap`, then `CLOADM""` at the BASIC prompt if
your build does not autorun the tape.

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

![The compiled game, rendered from the emulated bitmap by the test harness](docs/pacman-compiled.png)

A HIRES program must end below `$A000`, because the bitmap it draws into starts
there and would otherwise overwrite the running code. `oc` accepts images up to
`$B200` and enforces the tighter limit itself for programs that contain
`HIRES`: one that grows past `$A000` is refused with
`program is too large for HIRES: N bytes, ... (M over)`. This example is 23,030
bytes and ends at `$5EF5`, comfortably inside the limit; the test suite checks
the refusal with a padded program that is grown past `$A000`.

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
| maze drawn (399 cells) | 154.8 s | 24.2 s | 6.4× |
| planned route, 26 moves | 209.2 s | 35.8 s | **5.8×** |
| the 25 moves after the first | 49.8 s | 11.1 s | 4.5× |
| one game tick | 1.99 s | 0.44 s | 4.5× |

So the compiled game completes the same planned route in **35.8 s where the
interpreted BASIC takes 209.2 s** — nearly six times faster — and a single move
costs 0.44 s instead of 2 s. The interpreted side is slow enough that the route
takes over three minutes of Oric time, which is why the same game is not
playable as plain BASIC.

The compiled column was re-measured twice for this commit (1211 frames to the
end of the maze, 1789 to the end of the route). The table above is the second
run: the first build with the five-byte copy sites went through
`rt_pair_table` as a packed run of four-byte records, which needed the site's
index scaled by four before anything was copied, and that build read 2310
frames — twice the original measurement of this unchanged source. Splitting
the table into four parallel byte arrays indexed by X removed the scaling and
shortened the fetch, which bought back about a third of the loss and made the
image slightly smaller as well (21,006 to 20,978 bytes). What is left of the
gap is the five-byte call itself, which is the price of the image.

The smaller fixed workload used earlier in this README, a 400 iteration
`POKE`/add loop, measures 245 frames (4.90 s) interpreted and 23 frames
(0.46 s) compiled in the same emulator: **10.7×**.

Text output was the other thing a program spends its time on, so it was
measured too: 200 `PRINT i;` items (`;` so the screen does not scroll, which
would swamp the result) took 24 frames and now take 17, and 200 five-digit
`PRINT 12345;` items 40 frames and now 33.  Three changes did that: the
runtime keeps the cursor's screen address in zero page and steps it as it
writes, instead of working out `row*40+column` for every character; string
output walks its pointer with one load per character rather than two plus the
`Y` shuffle; and integer parts below 256 -- loop counters, scores, line
numbers -- are formatted with 8-bit subtraction instead of 16-bit.

Scrolling was the other half of that bill: a 200-line `PRINT i` loop, which
scrolls 173 times, took 216 frames and takes 180.  The 27 rows below the top
one are contiguous, so the scroll is now one 1080-byte block move from `$BBA8`
to `$BB80` instead of 27 separate 40-byte copies, each with a row address to
work out.

To reproduce either side, compile the timing build and run it, or type it into
the ROM and run it:

```sh
./build/oc examples/basic/pacman.bas -o build/pac-route.tap
oricutron -m atmos -t build/pac-route.tap        # compiled, ~36 s of Oric time
```

The same file runs unchanged in the Oric's own BASIC: type it in at the `READY`
prompt, as the measurement did. It is deliberately not in
`examples/` itself, so `make` and the test suite keep compiling only the
compiled examples.

Two notes on method. The timings above are Oricutron frames of the same
emulated machine, so both sides carry the same 20,000 cycles per 50 Hz frame
and are directly comparable; they are emulated Oric time, not host time (with
`ORIC_WARP=1` the emulator runs much faster than the real machine). The typing
overhead for the interpreted runs is removed by subtracting the boot-only run,
and the compiled side is stopped by the timing build's own marker: the harness
hooks print the frame count when `ORIC_MARK=48580,165` sees `POKE 48580,165`,
which is the line the game reaches when the route is finished.

The interpreted column is the earlier hand-typed ROM BASIC run — driving an
emulated `READY` prompt needs a keyboard, so it was not re-run; the source it
ran is the same file that is in the repository.

For a Stratos/Telestrat in Oric mode, use the same tape — the compiler makes no
ROM calls (only a program that uses one of the four ROM sound effects does) and
does not depend on the machine's disk or banked systems.

## Compiling on the Oric itself

[`oric/oc1.bas`](oric/oc1.bas) is a compiler that runs on the Oric: it is
itself a BASIC program, compiled by `oc` into a machine-code tape, and it
compiles another (small) BASIC program into machine code in RAM and runs it
with `CALL`. It handles `LET` and arithmetic expressions, `PRINT` of strings
and numbers (with `;` between items), `:` statement separators, `IF/THEN`,
`GOTO`, `GOSUB`/`RETURN`, `FOR`/`NEXT`/`STEP`, `POKE`,
`PEEK`, `CALL`, `CLS`, `END`, `REM`, the ROM sound effects `ZAP`, `PING`,
`SHOOT` and `EXPLODE`, and the graphics statements `HIRES`, `TEXT`, `PLOT`
(with or without `x,y`), `DRAW`, `CURSET` and `CURMOV`, with a shunting-yard
expression compiler and a patch list for forward references. The code it
produces calls the small helper library in [`asm/mini.asm`](asm/mini.asm)
(assembled and poked in at `$9C00`), so `make mini` must have been run once.
The four ROM effects are emitted as plain `JSR`s, without the wait wrapper `oc`
adds, so a program it compiles plays them straight after each other.

```sh
make mini                                         # the helper library
./build/oc oric/oc1.bas -o build/oc1.tap --heap 0xB5 --heap-start 0xA0
oricutron -m atmos -t build/oc1.tap
```

Set `DEMO=0` to type a program at the prompt instead of compiling the
built-in demo.

### A graphics program to type in

A program that uses the graphics the on-Oric compiler knows, to type at the
`DEMO=0` prompt (a blank line starts the compile):

```basic
10 HIRES
20 CURSET 120,0
30 DRAW 0,190
40 CURSET 120,199
50 DRAW 0,9
60 CURSET 0,100
70 DRAW 239,100
80 PLOT 239,199
90 FOR K=1 TO 8
100 FOR J=1 TO 30000
110 NEXT J
120 NEXT K
130 TEXT
140 END
```

It clears the whole bitmap, draws two steep diagonals down to the left edge, a
horizontal line across the middle and a pixel in the bottom right corner --
`DRAW x,y` always starts at the graphics cursor and leaves it at `(x,y)`, so
the `CURSET`s decide where each line begins.  The empty `FOR` loops hold the
picture for about eight seconds, because the bottom 24 rows of the bitmap are
the text screen and `TEXT` clears them: without the delay the picture would be
on screen for a moment and then the text screen would be back.  These
fourteen lines were run as a replacement demo in Oricutron: the pixels come out
where the listing says, and the built-in demo's own `DRAW` and `HIRES` are
checked by `make test`.

Build `oc1` itself with the heap out of the bitmap's way:

```sh
make mini
./build/oc oric/oc1.bas -o build/oc1.tap --heap 0xB5 --heap-start 0xA0
```

Memory map used by the generated program, all of it below the bitmap: variables
at `$9600`, loop limits at `$9640`, the operand stack at `$9680`, code at
`$96C0`, and the helper library poked at `$9C00` with string literals growing
down towards the code.  The compiler itself is loaded at `$0500` and ends below
`$9600`; its own string heap starts at `$A000`, above the bitmap, because the
bitmap is only needed once compiling is finished.  That is what `--heap-start`
is for: `oc1` is built with `--heap 0xB5 --heap-start 0xA0`.

`HIRES` therefore clears the whole bitmap, `$A000` to `$BF3F`, and the compiled
program draws on all 240 x 200 pixels.  `TEXT` gets back to the text screen
without reloading, and the generated code closes with an `RTS`, so a program
that does not reach an `END` returns to the `CALL` instead of running on into
the RAM above the code.

### Status: it runs

`oc1` compiles its built-in demo (eight lines of BASIC held in `DATA`), emits
them at `$96C0` and `CALL`s them, and the generated program prints `14`, `5`,
`1`, `11`, `0`, `1`, `3` and `5` on separate rows: `2+3*4`, `10-3-2`,
`7/2 MOD 2`, `2<3;7=7` (two values on one row), `4>9` and
`FOR I=1 TO 5 STEP 2:PRINT I:NEXT I` (a stepped loop on one line).  The last
line, `70 PING:SHOOT:ZAP:EXPLODE`, prints nothing: it compiles to the four
`JSR`s into the ROM's sound routines. Getting
there needed the temp stack at `$B700` to use
absolute addressing (`AD`/`8D`, not the zero-page `A5`/`85`), `CALL` to jump to
the indirect `JMP` in the helper library (`mini_call`; it used to be a
three-byte trampoline poked at `$BB70`, which is inside the bitmap), the
closing `RTS` to be the byte
`$60` rather than the four characters `\140` it had been written as, which used
to send a finished program wandering through RAM after its last statement (once
its code was long enough it cleared the screen or hung, which is why 36
statements used to print nothing), the helper library assembled
for the address it is poked at (`$9C00`, not `$9A00`), its number printer to
preserve `X` across the divider while `mini_putc` must not use the string
pointer as scratch, and the expression parser to keep the incoming operator
across a reduction (it was overwritten by the operator being popped), reduce
before pushing the new left operand, and rank comparisons below `+ -` and
those below `* / MOD` in its precedence table. Comparisons were only ever
half-written: they now pop the left operand into the temp slot, branch before
clearing the accumulator (which used to wipe the flags), OR both halves of the
result for `=`/`<>` (the zero flag only saw the high byte), and jump past the
`LDA #1` block when the test is false. Statements after a `:` were never
reached at all: the handler for it sat below a `RETURN` in the file, so `oc1`
fell into the next statement instead; and a numeric `PRINT` item ended the
statement, so `;` only worked between strings. Both now go through the item
loop, guarded against an item that consumes no input. Reading a variable also
loaded its low byte twice (`W` was never moved on to `VA+1`), so `A=7:PRINT A`
printed `1799`; and `FOR`/`NEXT` never looped at all, because `FOR` emitted a
stray `ORA ($85,X)` (a mangled `ADC $10`) and `NEXT` compared the wrong way
round with `SBC abs,X`, so any loop landed in the weeds. `NEXT` now adds the
step kept in the loop entry and then compares variable-minus-limit, looping
again when that difference is zero or its sign differs from the step's (`EOR`
of the two high bytes and `BPL`). The step is compiled as an expression, so
`FOR I=1 TO 9 STEP S` counts by whatever `S` holds, negative steps included.
The keyword dispatch reads two slices rather than five and takes them with
`MID$` lengths instead of `LEFT$(MID$(...))`, so it no longer copies the rest
of the line at every statement, and `9000` now fetches the current character
once into `C$` for the scanner to reuse, which cut the `MID$` calls per
character from about ten to one. That heap relief, plus tightening the target data map, is what lets
the demo carry a loop: loop limits sit at `$9640` and the operand stack at
`$9680`, so the code area starts at `$96C0` and runs 1,344 bytes to the helper
library, of which the demo uses 738.

Generated code was the other fat client: an assignment copied two or four
bytes with a twelve or thirteen byte inline loop, and a compiler that mostly
shuffles variables spent a third of its image on those loops. Copy sites now
load an index into `rt_pair_table` -- a deduplicated list of source and
destination address pairs -- and call `rt_copy2` or `rt_copy4`, five bytes a
site. Constants take the same route: whole numbers load through `rt_fp_zero`
and `rt_fp_one`, everything else is a four-byte table entry fetched by
`rt_const_ra`, so a literal costs five bytes instead of up to twenty. Together
that took the image from 42,015 to 29,880 bytes. It costs a little speed: the
demo compiles in about 390 frames where it used to take 300, which is why the
test run gives it 450.

Known limits: the compiler image is 36,782 bytes and stops at `$94AD`, 339
bytes below the generated program's variables at `$9600`, which the test suite
checks; the 44,288-byte limit `oc` enforces is 7,506 bytes away. Three caps
bite at run time: at most 100 source lines (`DIM S$(100)`, and a 101st stops
with `?BS`); the 1,344 bytes between `$96C0` and the helper library at `$9C00`,
which the generated code shares with the program's string literals (those are
stored downwards from the library base), so the demo's 738 bytes fit and
anything larger stops with `?CODE SPACE` rather than running into the library;
and the compiler's own heap, 5,248 bytes from `$A000` to `$B4FF`, which is
where the bytes that limit how much it can compile go: the eight-line demo uses
about 1.5 KB and 60 lines of `PRINT 1` about 2.2 KB.  Source lines themselves are
no longer capped -- `LEN` counts in 16 bits and `MID$`, `LEFT$` and `RIGHT$`
measure their argument the same way, so a single 327-character line compiles --
and the never-freed string heap has about 15 KB free.  `PRINT` ends with a
newline unless the last item is followed by `;` or `,`, which leaves the cursor
where it stopped. Self-compilation is
still out of reach. That needs two changes:

* the parser must work on character codes in a numeric array rather than on
  `MID$`/`LEFT$` substrings, so it allocates no strings at all;
* the code generator should emit a compact threaded form interpreted by
  `mini.asm`, which shrinks both the compiler and its output enough for two
  copies to fit in 48 KB.

`tests/run-tests.sh` builds `oc1` with `--heap 0xB5 --heap-start 0xA0`, checks
that its image ends below `$9600`, runs it on Oricutron and checks that its
compiled demo prints `14`, `5`, `1`, `11`, `0`, `1`, `3` and `5` (seen as
`1451110135` once the rows are joined).

## What is compiled

| Area | Supported |
| --- | --- |
| Statements | `PRINT` (`;` `,` `TAB` `SPC`), `LET`, `IF/THEN/ELSE`, `GOTO`, `GOSUB`, `RETURN`, `ON ... GOTO`, `ON ... GOSUB`, `FOR/NEXT/STEP`, `REPEAT/UNTIL`, `DIM`, `DATA`, `READ`, `RESTORE [line]`, `DEF FN`, `POKE`, `DOKE`, `CLS`/`TEXT`, `REM`, `END`/`STOP`, `INK`, `PAPER`, `FILL [pattern]`, `INVERSE`, `LORES`, `CHAR [x,y,]code`, `CALL`, `WAIT`, `RUN`, `NEW`, `LIST`, `CONT` |
| Input | `INPUT` (with an optional prompt), `GET`, `KEY$` (non blocking key read) |
| Graphics | `HIRES`, `PLOT`, `DRAW`, `CIRCLE`, `CURSET`, `CURMOV`, `PATTERN`, `INK`, `PAPER`, `FILL`, `POINT(x,y)` on the 240×200 Oric HIRES screen |
| Sound | `SOUND channel,period,duration` and `PLAY "music"` on the AY-3-8912, plus the ROM effects `ZAP`, `PING`, `SHOOT` and `EXPLODE`, which play to the end before the next statement |
| Numbers | signed 16.16 fixed point, 32 bit arithmetic: `+ - * / ^ MOD`, comparisons, bitwise `AND`/`OR`/`NOT` |
| Strings | literals, `+` concatenation, comparisons, `LEN`, `ASC`, `VAL`, `CHR$`, `STR$`, `HEX$`, `LEFT$`, `MID$`, `RIGHT$`, `SCRN$(x,y)` |
| Numeric functions | `ABS`, `SGN`, `INT`, `SQR`, `RND`, `PEEK`, `DEEK`, `POS`, `FRE`, `SIN`, `COS`, `TAN`, `ATN`, `EXP`, `LOG` |
| Constants | `PI`, `TRUE`, `FALSE` |
| Arrays | one and two dimensional, numeric and string |
| Control | `ON` out of range falls through to the next statement, as on the Oric |

The maths functions keep their 16.16 fixed point results to within a unit in
the fourth decimal place (`SIN`, `COS`, `TAN`, `ATN`, `EXP`, `LOG` are
computed on the Oric by a small series library). That library, and the code for
`INK`/`PAPER`/`FILL`/`CALL`/`WAIT`/`POS`/`FRE`/`POINT`/`SCRN$`, is appended to
the image only when a program uses it, so programs that do not pay for the
space they do not need.

A full reference, including exact semantics and deviations from the
interpreter, is in [docs/language.md](docs/language.md). How the compiler and
runtime work is in [docs/internals.md](docs/internals.md).

### Not supported

`LOAD`/`SAVE`, `CLOAD`/`CSAVE` and `TRON`/`TROFF` are rejected at compile time
with a clear error naming the command: a compiled program has no BASIC text to
save and no variables to trace. The four predefined sounds are supported:
`ZAP`, `PING`, `SHOOT` and `EXPLODE` compile to a `JSR` into the BASIC ROM plus
a short runtime wait, so each sound is heard before the next statement cuts it
off, but they do need the Oric-1/Atmos ROM present.

Some of the statements that are supported are simpler than the interpreter's,
because the program is compiled rather than interpreted:

* `INK n` and `PAPER n` (0–7) colour the bitmap from then on; `POKE`ing the
  attribute byte of a row still works;
* `FILL [pattern]` fills the whole HIRES bitmap with the current ink and the
  pattern (all pixels when none was given, as `PATTERN` sets it); in text mode
  it clears the screen, like `CLS`;
* `CALL addr` calls the machine-code routine at `addr`, keeping `A`, `X`, `Y`
  and the flags intact across the call;
* `WAIT addr,mask[,xor]` waits until `(PEEK(addr) XOR xor) AND mask` is
  non-zero;
* `RUN` reinitialises the runtime and jumps to the first line, `NEW` clears the
  screen and stops, and `LIST`/`CONT` compile to nothing — there is no BASIC
  text to list and no interrupted program to continue.

An Oric bitmap row carries a single attribute byte, so a row is drawn in one
colour: the last `INK`/`PAPER` used on that row wins, and per-pixel `PATTERN`
control is not possible. Graphics are otherwise the eight Oric colours.
`PRINT` while in HIRES mode writes to the three text lines under the bitmap,
and scrolling them is not supported.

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
asm/runtime.asm        6502 runtime library (assembled into every program)
asm/ext.asm             INK/PAPER/FILL/CALL/WAIT/POS/FRE/POINT/SCRN$ support
asm/math.asm            SIN/COS/TAN/ATN/EXP/LOG, linked only when used
asm/mini.asm            helper library poked in by oric/oc1.bas (make mini)
oric/oc1.bas           on-Oric compiler (work in progress, see above)
src/oc.h               shared declarations (tokens, AST, buffer, errors)
src/lex.c              BASIC tokeniser (keyword stuffing, hex, DATA, REM)
src/parse.c            recursive descent parser producing an AST
src/gen.c              6502 code generation
src/asm.c              self-contained 6502 assembler and tape writer
src/main.c             command line
tools/asmdump.c         assembles a routine into BASIC DATA lines (make mini)
tools/oricutron-oc-hooks.patch  the emulator hooks the tests use
tests/run-tests.sh      make test: compiles everything, runs the checks
tests/features.bas      program covering the newer statements and functions
tests/heap.bas          heap ceiling check (with heaptiny.bas, the failure)
examples/               BASIC example programs
docs/                   language and internals documentation
```

The runtime sources are embedded in the `oc` binary as C string literals by
the `Makefile`, so the compiler is a single self-contained executable: it needs
no external assembler, no cross-compiler and no files on disk at run time.
`make` writes the compiler, the example tapes and the intermediate listings to
`build/`, which is ignored by git (along with object files).

## Testing

```sh
make test
```

`make test` runs `tests/run-tests.sh`, which compiles every program in
`examples/`, `tests/` and `oric/`, then checks that the statements that are
deliberately unsupported (`LOAD`, `SAVE`, `CLOAD`, `CSAVE`, `TRON`, `TROFF`)
are refused with the right message, and that a HIRES program which would grow
into the bitmap at `$A000` is rejected. That exercises the
lexer, parser, code generator, assembler and tape writer together on every
example, including `examples/pacman.bas` and the padded program that must be
refused.

When `vendor/oricutron/oricutron` exists (built by `make emulator`) the script
also runs the programs on the emulator and checks what they produce:

* `hello.bas`, `arrays.bas` and `tests/features.bas` must print their expected
text, which covers `INK`, `POINT`, `FILL`, `DEEK`/`DOKE`, `HEX$`,
`REPEAT`/`UNTIL`, the maths functions, `CALL`, `WAIT`, `FRE`, `POS`,
`LIST`/`CONT`, `RUN` and `NEW`;
* `tests/graphics.bas` must leave the bitmap bytes that `PATTERN`, `FILL`,
  `CURSET`, `CURMOV`, `CIRCLE` and `DRAW` should have written, read back from
  a snapshot of `$A000`, and `tests/text.bas` must have put bit 7 on its
  `INVERSE` text, its `CHAR` character at row 2 column 39, and `$19` in the
  ULA mode register;
* `tests/heap.bas` must print `HEAPOK` at the default ceiling, and
  `tests/heaptiny.bas`, compiled with `--heap 0x10`, must stop with the `?OS
  ERROR` heap check instead;
* `oric/oc1.bas` must compile its built-in demo and print `1451110135` on the
  screen, i.e. `14`, `5`, `1`, `11`, `0`, `1`, `3` and `5` on separate rows
  (the last three come from a `FOR` loop); the code it generates at `$96C0`
  for the demo's `PING:SHOOT:ZAP:EXPLODE` line must hold the four `JSR`s into
  the ROM, its graphics line must leave `$7F $7F $60` in row 0 from
  `DRAW 12,0`, pixels `$42` at row 10 and `$41` at row 20, and a pixel at row
  150 (outside the old 136-row canvas), then return to the text screen with
  `TEXT`, all read back from one memory snapshot;
* `examples/pacman.bas` must have a blue maze row above the middle of the
  screen and a green one below it, checked by reading the bitmap attributes.

Without that build (or without its ROMs) the screen checks are skipped and the
compile checks still run.
