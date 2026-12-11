# Compiler internals

This document describes how `oc` turns BASIC into a running Oric program:
the pipeline, the memory layout of a compiled image, the runtime calling
conventions, the tape format, and the test strategy.

## Pipeline

```
BASIC text
  -> oricbasic.lexer.tokenize      tokens, with keyword stuffing undone
  -> oricbasic.parser.parse        AST (statements and expressions)
  -> oricbasic.codegen.generate    one assembly source text
  -> oricbasic.assembler           machine code + symbol table
  -> oricbasic.tap.build_tap       Oric tape image
```

Everything is pure Python; there is no external assembler, linker or C
compiler in the build path. The assembler is a two-plus pass design with an
iterative layout loop: each pass computes label addresses, then the loop
repeats until the symbol table and encoding are stable. Branches that cannot
reach their target as a relative branch are widened permanently to an inverted
branch over an absolute `JMP`; because widths only grow, the layout converges.

## Memory map of a compiled program

The image is loaded at `$0500` and executed there.

| Address | Contents |
| --- | --- |
| `$0500` | entry stub: `SEI`, `CLD`, reset stack, set heap and DATA pointers, `JSR rt_init`, jump to the first BASIC line |
| after the stub | code for each BASIC line, in source order, with `L_<line>` labels |
| | compiled `DEF FN` bodies (`FN_<name>`) |
| | the runtime (`oricbasic/runtime.asm`) |
| | scalar variables (`v_<name>`, 4 bytes numeric or 2 bytes string) |
| | arrays (`a_<name>`), statically sized from `DIM` or the default ten |
| | string literals (`s_<n>`), NUL terminated |
| | the `DATA` table and the `RESTORE line` index |
| | `heap_start:` — string heap grows up from here |

The heap and the whole image must stay below `$B000`, leaving room for the
text screen at `$BB80` and the ROM workspace. Programs larger than about 43K
are rejected at compile time.

Other memory used at run time:

* CPU stack: the normal `$0100` page (reset to `$FF` at entry).
* Zero page: `$E8`–`$FF`, reserved for the runtime's pointers:
  `rt_sa`, `rt_sb`, `rt_ptr`, `rt_tmp`, `rt_ptr2`, `rt_tmp2`, `rt_dst`,
  `rt_src`, `rt_bufp`, `rt_data_ptr`.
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

`rt_alloc` bump-allocates from `rt_heap` and fails with `?OS ERROR` at
`$B000`. Strings are never freed.

## Control flow

* `GOTO` compiles to `JMP L_n`.
* `GOSUB` pushes a return address on a software stack (`rt_gosub_stack`,
  64 entries) with `rt_gosub_push` and jumps; `RETURN` is `JMP rt_return`,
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

## Graphics

HIRES pixels live at `$A000 + y*40 + x/6`. Within a byte the six pixels are
bits 5 down to 0, bit 5 being the leftmost, and a set bit means ink. A byte
whose bits 5 and 6 are both clear would be a serial attribute to the ULA, so
every pixel byte keeps bit 6 set and a cleared screen is filled with `$40`.

`rt_set_pixel` divides x by six by repeated subtraction, computes the row
offset with `rt_mul16`, ORs in the mask and stores the byte. `rt_draw` is a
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
character with `$7F`, advances the cursor, wraps at 40 columns, and scrolls
the screen up (27 rows of 40 bytes moved, last row blanked) at row 28.
`rt_cls` fills all 1120 characters with spaces.

Numbers are formatted by `rt_fmt_num` into a 16-byte buffer: the integer part
is converted by repeated subtraction of 10000/1000/100/10/1; the fraction is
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
not call the ROM, does not need the BASIC program area, and uses only RAM from
`$0500` upwards, so the same image works on an Oric-1 48K, an Atmos, and a
Stratos/Telestrat running Oric software.

## Tests

`tests/emu6502.py` is a small NMOS 6502 interpreter with a model of the Oric
text screen at `$BB80` (screen memory is pre-filled with spaces like a freshly
booted machine). It is deliberately independent of the compiler's opcode
tables. It is not cycle accurate and does not model the disk or cassette
hardware, because compiled programs do not use them.

The emulator also models the small part of the hardware the runtime touches:
writes to `$0300` latch the keyboard row, reads of `$0300` return the sense
bit for the scheduled key events, and `$030F`/`$030C` drive a 16 register
PSG model (register numbers and data are distinguished by the previous value
of the control register), so column selection and sound register writes can
both be checked. `Machine.type_text()` schedules press/release windows in CPU cycles,
which is how `INPUT`, `GET` and `KEY$` are tested without a GUI.

`tests/test_oricutron.py` is optional: when `ORICUTRON` is set (or `oricutron`
is on `PATH`) it boots the real emulator with a generated tape under the dummy
SDL driver and fails if the emulator exits or rejects the image. It skips
when the emulator or its ROMs are missing. The installed Oricutron build
autoruns machine-code tapes, so the same tape path is exercised that a user
sees, not just tape acceptance.

The suite has three layers:

1. `tests/test_assembler.py`-style coverage comes indirectly through every
   other test: each compile exercises the assembler and breaks if a label is
   missing or a branch cannot be encoded.
2. `tests/test_runtime.py` assembles the runtime with hand-written drivers to
   test arithmetic, formatting, strings and function evaluation in isolation.
3. `tests/test_compile.py` and `tests/test_examples.py` compile BASIC, build a
   tape image, decode it again, load the payload and run it to the runtime's
   halt loop, comparing screen text.

## Extending the compiler

To add a function:

1. Add the identifier to `FUNCTION_KEYWORDS` in `oricbasic/lexer.py`.
2. Implement it in `CodeGen.gen_num_func` (numeric) or `gen_str` (string).
3. Write the 6502 routine in `oricbasic/runtime.asm`, respecting the `rt_ra`,
   `rt_ia`, `rt_sa` conventions.
4. Add a test to `tests/test_compile.py`.

Statements follow the same pattern: a `stmt_<NAME>` parser method returning an
AST node, a `do_<Node>` method in the code generator, and runtime support if
needed.

## Known limitations

* 16.16 fixed point arithmetic, so the numeric range is ±32768 with five
  significant decimal digits; `PRINT` shows four fraction digits.
* At most two array dimensions, constant `DIM` sizes up to 255.
* String heap is bump allocated, so string heavy loops can exhaust memory.
* `DEF FN` is not recursive; parameters are numeric.
* `GOTO` into a loop body bypasses the `FOR` record, and leaving a subroutine
  with `GOTO` leaks its return address. Both are classic compiled-BASIC
  limitations and are documented rather than hidden.
* Colour and cassette/disk commands are rejected at compile time.
