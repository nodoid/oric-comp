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
tables. It is not cycle accurate and does not model the VIA, PSG, disk or
cassette hardware, because compiled programs do not use them.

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
* `INPUT`, graphics, sound and cassette/disk commands are rejected at compile
  time.
