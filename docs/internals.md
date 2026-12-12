# Compiler internals

This document describes how `oc` turns BASIC into a running Oric program:
the pipeline, the memory layout of a compiled image, the runtime calling
conventions, the tape format, and the test strategy.

## Pipeline

```
BASIC text
  -> src/lex.c       tokens, with keyword stuffing undone
  -> src/parse.c     AST (statements and expressions)
  -> src/gen.c       one assembly source text
  -> src/asm.c       machine code + symbol table, then the tape image
  -> src/main.c      command line, size checks, output files
```

`oc` is a single C99 program; there is no external assembler, linker or
interpreter in the build path. The assembler is a multi-pass design with an
iterative layout loop: each pass computes label addresses, then the loop
repeats until the symbol table and encoding are stable. Branches that cannot
reach their target as a relative branch are widened permanently to an inverted
branch over an absolute `JMP`; because widths only grow, the layout converges
(ten passes are allowed, and every program in `examples/` and `tests/`
converges in two).

### Runtime modules

The 6502 runtime is kept in `asm/` and is embedded in the compiler as C string
literals by the `Makefile` (`build/*_blob.c`), so the binary is self-contained.
It is split so an image only pays for what it uses:

| Module | Linked when |
| --- | --- |
| `asm/runtime.asm` | always |
| `asm/ext.asm` | the program uses `INK`, `PAPER`, `FILL`, `CALL`, `WAIT`, `POS`, `FRE`, `POINT` or `SCRN$` |
| `asm/math.asm` | the program uses `SIN`, `COS`, `TAN`, `ATN`, `EXP` or `LOG` |

That matters because a HIRES program has to fit below the bitmap at `$A000`:
`examples/pacman.bas` uses neither module and compiles to 23,030 of the 39,680
bytes available.

## Memory map of a compiled program

The image is loaded at `$0500` and executed there.

| Address | Contents |
| --- | --- |
| `$0500` | entry stub: `SEI`, `CLD`, reset stack, set heap and DATA pointers, `JSR rt_init`, jump to the first BASIC line |
| after the stub | code for each BASIC line, in source order, with `L_<line>` labels |
| | compiled `DEF FN` bodies (`FN_<name>`) |
| | the runtime (`asm/runtime.asm`), then `asm/ext.asm` and `asm/math.asm` when used |
| | scalar variables (`v_<name>`, 4 bytes numeric or 2 bytes string) |
| | arrays (`a_<name>`), statically sized from `DIM` or the default ten |
| | string literals (`s_<n>`), NUL terminated |
| | the `DATA` table and the `RESTORE line` index |
| | `heap_start:` — string heap grows up from here |

The heap does not run to the end of memory: the stub sets `rt_heap_hi`, the
high byte of the first address the heap must not reach, before calling
`rt_init`. `rt_alloc` fails with `?OS ERROR` once `rt_heap` would cross it.
The compiler emits `$A0` for a program that uses `HIRES` (so the bitmap at
`$A000` is safe) and `$BB` otherwise (so text programs get everything up to
the screen at `$BB80`); `--heap HH` overrides both, which is what lets `oc1`
bracket a heap it cannot use the usual space for. `rt_heap_max` is only the
default high byte quoted in the runtime's own tables.

`--heap-start HH` moves the *other* end: with it the stub loads `rt_heap` with
`$HH00` instead of `heap_start`, so the heap can live in RAM the program will
only need later. `oc1` uses it to put its own heap at `$A000`-`$B4FF`, above
the bitmap, because everything it compiles has to fit below the bitmap: during
compilation the bitmap is just RAM, and by the time a compiled `HIRES` runs the
compiler's heap is dead. That is what makes a full 200-row canvas possible on a
48K machine.

Other memory used at run time:

* CPU stack: the normal `$0100` page (reset to `$FF` at entry).
* Zero page: `$E6`–`$FF`, reserved for the runtime's pointers:
  `rt_sa`, `rt_sb`, `rt_ptr`, `rt_tmp`, `rt_ptr2`, `rt_tmp2`, `rt_dst`,
  `rt_src`, `rt_bufp`, `rt_data_ptr`, `rt_pixptr` and `rt_scr` (the cursor's
  screen address, stepped by `rt_putc` and re-derived by `rt_sync`).
* Text screen: `$BB80` to `$BFDF` (40 × 28 characters). The four attribute
  bytes at `$BFE0`–`$BFE3` are cleared at startup.
* HIRES bitmap: `$A000` to `$BF3F`, 200 rows of 40 bytes. `$BFDF` is the ULA
  video mode attribute: attribute values 24–27 select text and 28–31 select
  HIRES, with bit 1 choosing 60 Hz over 50 Hz. The runtime writes `$1E`
  (HIRES, 50 Hz) and `$1A` (text, 50 Hz). The three
  text lines at the bottom of a HIRES screen read from `$BB80` onwards, which
  is why text output there uses cursor row 25 and the bitmap rows 176–199 are
  shared with it.
* Compiled programs run with interrupts disabled, so the ROM's 50 Hz handler
  never touches the zero page or the screen while the program runs.

## Calling conventions

Numeric expressions are evaluated into the 4-byte fixed point accumulator
`rt_ra`; the operand for a binary operation is placed in `rt_rb` and a runtime
routine is called:

| Operation | Routine |
| --- | --- |
| `+` | `rt_fp_add` |
| `-` | `rt_fp_sub` |
| `*` | `rt_fp_mul` (32×32 shift-add, take bits 16–47) |
| `/` | `rt_fp_div` (48-bit restoring division of `ra<<16`, rounded) |
| `MOD` | `rt_fp_mod` (`a - INT(a/b)*b`) |
| `^` | `rt_fp_pow` (`rt_ia` holds the integer exponent) |
| comparisons | `rt_fp_cmp` → A = 0, 1, 2 for `<`, `=`, `>` |

Generated code spills the left operand of a nested operator into
`rt_t0`..`rt_t7`, so the expression evaluator needs no stack; expressions
nested more than eight deep are rejected. `rt_ia`/`rt_ia2` hold 16-bit
integers (subscripts, exponents, addresses) and `rt_ai`/`rt_ai2` are scratch
for array address computation.

Strings use `rt_sa` and `rt_sb` (two-byte pointers). A zero pointer means the
empty string and is normalised by `rt_fix_sa`/`rt_fix_sb`.

`rt_alloc` bump-allocates from `rt_heap` and fails with `?OS ERROR` when the
heap reaches `rt_heap_hi`: `$BB` in text mode, `$A0` for a program that uses
`HIRES`, or whatever `--heap` chose. Strings are never freed.

## Control flow

* `GOTO` compiles to `JMP L_n`.
* `GOSUB` pushes a return address on a software stack (`rt_gosub_stack`,
  63 entries) with `rt_gosub_push` and jumps; `RETURN` is `JMP rt_return`,
  which pops and does an indirect jump. This keeps the CPU stack out of
  BASIC's control flow, so `GOTO` out of a subroutine cannot crash the
  machine; it leaks one subroutine stack entry instead.
* `FOR` pushes a 12-byte record (variable address, limit, step, body address)
  on `rt_for_stack` (16 levels). `rt_for_test` performs the entry test and
  pops when the loop is skipped; `rt_for_next` adds the step, compares, and
  either jumps back to the body with an indirect jump or pops and returns to
  the instruction after `NEXT`. Because the body address is stored, `NEXT`
  needs no `JSR` and `GOTO` out of a loop cannot corrupt the CPU stack.
* `ON ... GOTO/GOSUB` converts the selector to an integer and emits a compare
  chain; out-of-range selectors jump past the chain to the next statement.
  Each `GOSUB` target pushes its own return address.

## Keyboard

The Oric keyboard is a passive 8 × 8 matrix. `rt_key_scan` selects a row with
VIA port B bits 0–2, selects a column with the PSG's I/O port (register 14,
active low) and reads VIA port B bit 3. The PSG is addressed through the VIA's
port A and its `BC1`/`BDIR` lines on `CA2`/`CB2`, so the routine pulses the
peripheral control register (`$030C`) around each write to `$030F` in the same
sequence used by OSDK's ROM-free keyboard sample.

The map is indexed `row*8 + column`, columns 0–7 being `PA0`–`PA7`:

```
row 0  '7' 'N' '5' 'V' --  '1' 'X' '3'
row 1  'J' 'T' 'R' 'F' --  ESC 'Q' 'D'
row 2  'M' '6' 'B' '4' --  'Z' '2' 'C'
row 3  SP  ',' '.' --  --  --  --  --
row 4  'K' '9' ';' '-' --  --  '\'  '''
row 5  'U' 'I' 'O' 'P' --  DEL ']' '['
row 6  'Y' 'H' 'G' 'E' --  'A' 'S' 'W'
row 7  '8' 'L' '0' '/' --  RET --  '='
```

`rt_keymap_shift` holds the shifted characters: lower case letters and the
symbols above the digits. Both shift keys (row 3 and row 7, column 4) set a
flag; the whole matrix is scanned first so a shift seen after the character
still applies. Arrow, CTRL, FCTN and CAPS have no ASCII code and read as zero.
`rt_wait_key` blocks until a key goes down and then until it is released,
followed by a short debounce delay, so holding a key types one character.
`rt_input_line` accumulates up to 78 characters in `rt_iline`, echoing them
through `rt_putc` and handling `DELETE`; `rt_input_check` validates a number
before `rt_str_to_num` converts it.

## Sound

The AY-3-8912 sits behind the VIA's port A: a value is put on `$030F` and the
peripheral control register (`$030C`) is pulsed to latch it. `$FF` then `$DD`
latch the value as a register number, `$FD` then `$DD` write it as data;
`rt_psg_select` and `rt_psg_write` wrap those two sequences. Register 7 is set
to `$7C`: tone on all three channels, noise off, the keyboard port (register
14) an output and the printer port an input, which is what the keyboard scan
needs as well.

`rt_sound` writes the 12 bit period to the channel's two registers, mutes all
three volumes, sets the played channel to 12 and leaves the note on while
`rt_snd_wait` burns the duration. Because interrupts stay off there is no
timer to end the note, so the routine sets the volume back to zero before
returning; `SOUND` and `PLAY` are blocking. The wait is a two-level loop of
about 3000 iterations per tick, roughly a fiftieth of a second at 1 MHz, and
the compiler emits one `rt_sound` call per note for `PLAY` after converting
the note names to periods in Python.

The four predefined effects are the exception to the ROM-free rule: `ZAP`,
`PING`, `SHOOT` and `EXPLODE` are the ROM's own routines, at `$FAE1`, `$FA9F`,
`$FAB5` and `$FACB`.  `$FA86` copies fourteen bytes into AY registers 0-13 and
returns, using only `$14`/`$15` as a pointer, and `$F590` pulses the VIA and
restores the interrupt state with `PHP`/`PLP`, so the calls are safe with
interrupts off.  The compiler calls one wrapper per effect (`rt_fx_zap` ..
`rt_fx_explode`), which calls the ROM entry, waits two to eight ticks through
`rt_snd_wait` and then zeroes the three channel volumes.  Without that wait the
ROM's hardware envelope would keep sounding into the next statement and a
repeated effect would cut the previous one off; with it, `PING:SHOOT` plays
both.  `ZAP` runs a delay loop of its own inside the ROM, which is why its
wrapper waits for two ticks only.

## Graphics

HIRES pixels live at `$A000 + y*40 + x/6`. Within a byte the six pixels are
bits 5 down to 0, bit 5 being the leftmost, and a set bit means ink. A byte
whose bits 5 and 6 are both clear would be a serial attribute to the ULA, so
every pixel byte keeps bit 6 set and a cleared screen is filled with `$40`.

`rt_plot` copies its arguments into the graphics cursor (`rt_gx`, `rt_gy`)
before setting the pixel, which is why `DRAW` and `CIRCLE` continue from where
the last `PLOT` left off; `rt_curmov` sets the cursor without drawing, and
`CURSET` compiles to that call plus a branch on its third argument, so whether
the pixel is drawn is decided at run time.  `rt_fill` takes its pixel byte
from `rt_pat`, which
`rt_pattern` sets from the low six bits of the argument plus bit 6; `rt_init`
leaves it at `$FF` so a program that never uses `PATTERN` fills solid.

`rt_set_pixel` divides x by six by repeated subtraction, computes the row
offset with `rt_mul16`, ORs in the mask and stores the byte. Pixel `x` is bit
`x mod 6` of byte `x/6` of its 40 byte row, which is what the ULA expects; the
first of those bytes is also the row's attribute, so pixels 0 to 5 of a row
share a byte with the colour, as they do on the real machine. Once a program
has used `INK` or `PAPER`, `rt_set_pixel` also writes the row's attribute (the
ink, or `$10` OR the paper colour when paper was chosen last) before setting
the bit. Programs
that never use `INK`/`PAPER` leave attributes untouched, so a program that
`POKE`s its own colours, like Pac-Man, keeps working, and the `rt_ink_set` flag
is what distinguishes the two cases. `rt_point` uses the same addressing and
mask table, so it always agrees with `PLOT`. `rt_draw` is a
Bresenham line using a signed 16 bit error term (`rt_cmp_signed` compares the
values, `rt_dx`/`rt_dy`/`rt_sx`/`rt_sy` hold the deltas and directions) and
leaves the cursor at the end point. `rt_circle` is the midpoint circle
algorithm: it walks `x` down from the radius while `y` climbs, keeps the error
term in `rt_cerr`, and plots eight symmetric points per step through
`rt_plot_off`. Coordinates that fall outside the bitmap are dropped by the
bounds check in `rt_set_pixel` rather than clipped, and a radius above 199 is
clamped so a stray value cannot spin for ever.

`HIRES` fills `$A000`–`$BF3F` with `$40`, blanks the three text lines at
`$BF68`–`$BFDF` with spaces and writes `$1E` to `$BFDF`; `CLS` writes `$1A` to
`$BFDF`, so both return the machine to a sane mode. Because the bottom right
cell of the text screen is the mode byte, blanking row 27 while in HIRES mode
writes `$1E` back afterwards.

## DATA and RESTORE

`DATA` compiles to a byte table:

```
byte 0        numeric item, followed by 4 fixed point bytes
byte 1        string item, followed by a 2 byte literal pointer
byte 2        end of DATA
```

`rt_read_num`/`rt_read_str` check the tag, copy the value and advance
`rt_data_ptr`; a tag mismatch gives `?FC ERROR`, the end tag `?OD ERROR`.
A parallel table of `(line, address)` pairs is pointed to by
`rt_data_lines_ptr` for `RESTORE line`; it is terminated by `$FFFF`.

## Screen output

`PRINT` writes characters directly into text memory at
`$BB80 + row*40 + column`, so no ROM call is needed. `rt_putc` masks the
character with `$7F`, ORs in `rt_inv` (which `INVERSE` sets to `$80`), advances
the cursor, wraps at 40 columns, and scrolls the screen up at row 28: the 1080
bytes below the top row are contiguous, so that is one block copy from `$BBA8`
to `$BB80` rather than 27 row copies, and then row 27 is blanked.  The address is kept in `rt_scr` and stepped
one byte per character, rather than recomputed from the row table and the
column; `rt_sync` re-derives it whenever something else moves the cursor
(`newline`, `TAB`, `PRINT ,`, `CLS`, `CHAR`, `HIRES`).  That and walking strings
with one load per character are why `PRINT` is about a third faster than it was
for short lines.  `rt_char_pos` is the `CHAR x,y,c` form: it
checks the coordinates, puts the cursor there and writes one character through
the same path.  `rt_lores` writes `$18 + n` to the ULA mode register at
`$BFDF` and clears the graphics cursor, but leaves text memory alone, so the
screen keeps its contents where `CLS` would have cleared it.

Numbers are formatted by `rt_fmt_num` into a 16-byte buffer: the integer part
is converted by repeated subtraction of 10000/1000/100/10/1, or of 100/10/1 in
8-bit arithmetic when it is below 256, which is where most printed numbers come
from; the fraction is
multiplied by ten four times, taking the carry out of the 16-bit fraction each
time, then trailing zeros are trimmed. `rt_print_num` adds the BASIC leading
and trailing spaces.

## Tape image

`oc` writes a standard Oric tape file:

```
$16 $16 $16                 leader
$24                         sync
9-byte header               [0]=0 [1]=0
                            [2]=$80 (machine code / memory block)
                            [3]=$C7 (autorun) or 0
                            [4..5]=end address, high then low
                            [6..7]=start address, high then low
                            [8]=0
name, NUL terminated        at most 17 characters
data                        end - start + 1 bytes
```

The autorun byte is what makes `CLOADM""` jump to `$0500` after loading; the
same convention is used by OSDK and by cc65's `__AUTORUN__=$C7`. The code does
not need the BASIC program area and uses only RAM from `$0500` upwards, so the
same image works on an Oric-1 48K, an Atmos, and a Stratos/Telestrat running
Oric software.  It calls the ROM only for `ZAP`, `PING`, `SHOOT` and
`EXPLODE`, which are ROM routines by definition.

## Tests

`make test` runs `tests/run-tests.sh`, which needs only the compiler it has
just built:

1. each statement that is deliberately unsupported (`LOAD`, `SAVE`, `CLOAD`,
   `CSAVE`, `TRON`, `TROFF`) must fail with the message that names it, and a
   generated program that would grow a HIRES image past `$A000` must be
   refused;
2. every program in `examples/` and `tests/` must compile to a non-empty tape,
   which exercises the lexer, parser, code generator, assembler and tape
   writer on real sources, including the large Pac-Man program;
3. if `vendor/oricutron/oricutron` exists (built by `make emulator`), the
   programs are booted there and their output is checked: `hello.bas`,
   `arrays.bas` and `tests/features.bas` for their text, `oric/oc1.bas` for the
   lines its on-Oric compilation produces and for the four ROM `JSR`s its
   effect line compiles to (read back with a memory snapshot of `$96C0`, taken
   along with the bitmap), and
   `examples/pacman.bas` for the attribute bytes of two maze rows (blue above
   the middle, green below).
   Without that build the step is skipped and says so, so the suite still runs
   on a machine with no emulator.

The emulator is used through a small patch to its `main.c` (see the README):
`ORIC_RUN` loads a machine-code tape and starts it at its load address instead
of booting the ROM, `ORIC_DUMP` prints a screen page at a given frame,
`ORIC_SNAP` writes memory to a file and `ORIC_RENDER` turns the bitmap into a
PPM with the row attributes applied. That is enough to check real 6502
execution of the generated code without a keyboard or a display.

`tests/features.bas` is the behaviour test for the newer statements and
functions: it draws with `INK`, checks the attribute byte with `PEEK`, round
trips `PLOT`/`POINT`, runs `FILL`, calls a one-byte `RTS` through `CALL`, waits
on a byte it has just poked, plays the four ROM effects, round trips `DOKE`
through `DEEK`, prints `HEX$` of two values, counts with `REPEAT`/`UNTIL`,
prints `PI`, `TRUE`, `FALSE`, `FRE` and `POS`, and finishes with `RUN` (guarded
so it restarts once) and `NEW`, printing a marker after each so a screen check
can see that they jumped where they should.  `tests/graphics.bas` covers the
other side of the graphics code: its bitmap is read back from an `ORIC_SNAP`
of `$A000` and four bytes are compared.

## The on-Oric compiler

`oric/oc1.bas` is the start of a self-hosted toolchain: a BASIC program,
compiled by `oc`, that compiles BASIC on the Oric. It works in one pass over
the source lines:

1. **read** the source into `S$()` — from `DATA` for the built-in demo, or from
   `INPUT` when `DEMO=0`;
2. **parse and emit** line by line: each statement is recognised by its first
   two characters (`GOSUB`/`RETURN` need three, because they share theirs with
   `GOTO`/`REM`), and translated into 6502 code
   emitted through short string templates (`E$="..." / GOSUB 5000`).  This
   keeps the emitter tiny: a byte of output costs about 13 bytes of compiler
   code instead of the 34 it cost when each byte was poked separately.  The
   two slices come from `MID$` with a length, not `LEFT$(MID$(...))`, so the
   dispatch no longer copies the rest of the line at every statement -- the
   never-freed string heap is what caps how much source fits.  A `:` in front
   of a statement is skipped by the dispatcher, so `PRINT 1:PRINT 2` compiles
   as two statements, and `PRINT` items carry on after a `;`, so numbers and
   strings can share a row;
3. **expressions** use a shunting-yard loop over an operator stack (`OP()`),
   with `ACC` in `$10/$11` and a temporary in `$12/$13`.  Pending operators
   are reduced before the new left operand is pushed, and the precedence table
   (`7400`) ranks comparisons below `+ -` and those below `* / MOD`, so
   `2+3*4` is 14; `GOTO`/`GOSUB`/`IF` targets go through a patch list
   (`PP()`/`PT()`) resolved after the last line.  A comparison pops its left
   operand into the temp slot and branches before the accumulator is cleared
   (clearing it used to wipe the flags), and `=`/`<>` OR both halves of the
   result, because the zero flag only saw the high byte.  A variable read
   emits `LDA` of `$B500+2*VI` and of the byte after it, so its scratch word
   must be stepped on to `VA+1` between the two;
4. **close** the code with an `RTS`, so a program without an `END` returns
   instead of running into the RAM above it, and **run** it with `CALL 46976`.

`FOR` keeps the limit, the address of the body and the step in a six-byte
entry at `$B520`.  The step is compiled like any other operand and stored in
the entry at run time, except for a bare `FOR`, whose step of 1 is poked at
compile time.  `NEXT` adds the step to the variable, subtracts the limit, and
leaves the loop when the difference is zero or its sign differs from the
step's (`EOR` of the two high bytes, then `BPL`), jumping back to the body with
an absolute `JMP` patched from that entry.  Because the sign of the step is
what decides, `STEP S` counts up or down with whatever `S` holds.

The generated code calls the helper library in `asm/mini.asm` (`make mini`),
which provides CLS, character output, decimal printing, multiply, divide,
modulo, `CALL` and the graphics routines.  Everything it needs sits below the
bitmap: variables at `$9600`, loop limits at `$9640`, the operand stack at
`$9680`, the generated code at `$96C0` and the helper library poked at `$9C00`,
with string literals growing down from the library base towards the code.

### Fitting a full screen in 48K

The on-Oric compiler pokes the helper library at `$9C00` and keeps everything
it compiles below `$A000`, because `HIRES` clears the whole bitmap: `$A000` to
`$BF3F`, all 200 rows, with `PLOT` accepting any row below 200.  Doing that
needed two changes.

The first is `--heap-start`: the compiler's own string heap starts at `$A000`
instead of at the end of its image and stops where `--heap` says, so it uses
`$A000`-`$B4FF` (5,248 bytes).  The bitmap is ordinary RAM while a program is
being compiled and dead by the time a compiled `HIRES` runs, so this is free
space, and it is what leaves the whole area below `$A000` for the generated
program.  The compiler image ends at `$94AD`, 339 bytes below the variables at
`$9600`, and `tests/run-tests.sh` fails if it grows past them.

The second is that the old three-byte `JMP` trampoline at `$BB70` is gone: it
was inside the bitmap and `CLS` would have wiped it.  `CALL` sites now jump to
`mini_call` in the library, which is the same `JMP (m_tmp)`, assembled with
everything else.

`asm/mini.asm` must be assembled for base `$9C00` (that is what `make mini`
does) because its internal `JSR`s are absolute.  It is 871 bytes: CLS,
character output and decimal printing, multiply, divide, modulo, `CALL`, and
`HIRES`/`TEXT`/`PLOT`/`DRAW`/`CURSET`/`CURMOV`.  `DRAW` is an eight-way
Bresenham over 16-bit signed deltas, plotting through `mini_plot` and leaving
the graphics cursor at the far end of the line; a line whose ends are more than
255 pixels apart in either direction is ignored, which is further than the
canvas is wide.

At 29 KB the runtime's string heap (it grows upwards from the end of the program
and is never freed) is no longer the wall: it has about 15 KB free, many times
what a source line needs.  String lengths are 16 bit throughout the slicing routines (`rt_strlen16_sa`,
used by `LEN`, `MID$`, `LEFT$` and `RIGHT$`), so a long literal reports its
real length and can be sliced past the 255th character; only the result of a
slice is clamped to 255 bytes, because `rt_alloc` takes its count in `X`.
Payload
copies are why the image is this small: `oc` emits `LDX #index`/`JSR rt_copy2`
or `rt_copy4` (five bytes) instead of a twelve or thirteen byte inline copy
loop, and constants take the same route through `rt_fp_zero`, `rt_fp_one` and
`rt_const_ra`, with `rt_pair_table` holding both address pairs and four-byte
values, deduplicated per program by `gen.c`.

The table is four parallel byte arrays (source low, source high, destination
low, destination high), not a packed run of four-byte records: the site's entry
number indexes all four with X as it stands, where a packed table had to be
scaled by four first.  That scaling, two shifts, two rotates and a carry chain
per call, cost about as much as the copy it was setting up, and unpacking it is
what made the game about a third faster again with a slightly smaller image.

What limits a program now is code space and heap, not strings: `oc1` compiles
at most 100 lines (`DIM S$(100)`, and a 101st stops with `?BS`; the `LN`/`AD`
tables cost ten bytes of image per line), the generated code starts at `$96C0`
and must stop before the helper library at `$9C00`, which leaves 1,344 bytes,
of which the demo uses 738, and the compiler's heap is 5,248 bytes, of which
the demo uses about 1.5 KB and 60 lines of `PRINT 1` about 2.2 KB.  String
literals used to have their own fixed area at `$B900`; they are written
downwards from the library base instead, which lets code and strings share the
whole 1,344 bytes.  Both the byte emitters (`?CODE SPACE`) and the string
allocator refuse to cross the boundary, so an oversized program stops with the
message instead of quietly corrupting itself.  60 lines of `PRINT 1` fit; 100
need about 1,600 bytes of code and stop with `?CODE SPACE`, and a program with
longer lines runs into the heap first.  Two changes are needed
before it can compile itself:

* parse character codes from a numeric array instead of `MID$` substrings, so
  the compiler allocates no strings;
* emit a threaded form interpreted by `mini.asm`, so the compiler and its
  output are each small enough that both fit in 48 KB at once.

## Extending the compiler

To add a function:

1. Add the identifier to the keyword table in `src/lex.c` (the
   `function_keywords` array, so it is stuffed like `CHR$` or `SIN`).
2. Parse it in `src/parse.c`: functions with arguments belong to the
   `parse_func` table, constants without brackets (`PI`, `TRUE`, `KEY$`) to the
   `no_argument` list.
3. Implement it in `src/gen.c`: `gen_num_func` for a numeric result, the
   `SCRN$` branch for a string, emitting `jsr` to a runtime routine.
4. Write the 6502 routine in `asm/runtime.asm` (or `asm/ext.asm` if only a few
   programs need it, setting the corresponding `uses_*` flag), respecting the
   `rt_ra`, `rt_ia`, `rt_sa` conventions.
5. Compile a program that uses it and check the result in Oricutron.

Statements follow the same pattern: a branch in `src/parse.c` that builds the
AST node, a `case` in `src/gen.c` that emits the code, and runtime support if
needed.

## Known limitations

* 16.16 fixed point arithmetic, so the numeric range is ±32768 with five
  significant decimal digits; `PRINT` shows four fraction digits.
* At most two array dimensions, constant `DIM` sizes up to 255.
* String heap is bump allocated, so string heavy loops can exhaust memory.
* A sliced string (`MID$`, `LEFT$`, `RIGHT$`, concatenation) is at most 255
  bytes, because `rt_alloc` takes its size in one register; longer requests
  are clamped rather than refused.
* `DEF FN` is not recursive; parameters are numeric.
* `GOTO` into a loop body bypasses the `FOR` record, and leaving a subroutine
  with `GOTO` leaks its return address. Both are classic compiled-BASIC
  limitations and are documented rather than hidden.
* Cassette/disk commands and `TRON`/`TROFF` are rejected at compile time, and
  `LIST` and `CONT` compile to nothing.
* The ROM sound effects assume an Oric-1/Atmos BASIC ROM at the usual
  addresses, and their audio stops when the program overwrites the AY
  registers itself.
