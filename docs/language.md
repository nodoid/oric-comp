# Oric BASIC language reference (as compiled by oc)

This describes exactly what the compiler accepts and what the generated code
does. Where the compiled behaviour differs from the Oric BASIC interpreter the
difference is called out.

## Program layout

A program is a sequence of numbered lines. Line numbers must be between 0 and
63999, unique, and in any order. Execution starts at the lowest line in the
file and falls through lines in the order they appear in the source. `:`
separates statements on one line. `REM` and `'` comment out the rest of a line.

Keywords may be written without spaces around them, as on the Oric:
`PRINT"HI"`, `FORI=1TO10`, `IFX=1THEN100`. Because BASIC keywords are split
greedily, a variable name may not begin with a keyword (`TOTAL` is read as
`TO` + `TAL`, exactly as the interpreter does).

## Numbers

All values are signed 16.16 fixed point in a 32-bit word: the top 16 bits are
the integer part, the bottom 16 bits the fraction (1/65536). Range:
`-32768.0` to `32767.99998`. Sixteen bit intermediate results wrap on overflow;
only division overflow raises `?OV ERROR`.

Number literals may be decimal (`12`, `1.5`, `2E3`), hexadecimal (`$FF`,
`&HFF`) or binary (`%1010`).

`PRINT` formatting follows BASIC: a leading space before non-negative numbers,
a trailing space, and up to four fraction digits with trailing zeros removed.
`0.5` prints as ` .5`, zero prints as ` 0 `. Fraction digits are truncated, not
rounded.

## Variables

Names are made of letters and digits, are case-insensitive, and keep their full
length (`TOTAL` and `TOT` are distinct here; the interpreter only keeps two
significant characters). A `$` suffix makes a string variable.

Numeric variables are four bytes, string variables a two byte pointer; both are
statically allocated and zero initialised.

## Arrays

`DIM A(10)` allocates eleven elements, subscripts 0 to 10, as on the Oric.
Two dimensions are supported: `DIM G(3,3)`, `DIM N$(2,4)`. An array used
without `DIM` is auto-dimensioned to ten. For two-dimensional numeric arrays
the storage is row major with the second subscript varying fastest.

Subscripts are converted to integers (floored); an index below zero or above
the dimension raises `?BS ERROR`. `DIM` dimensions must be constants.

## Strings

String literals use double quotes; write `""` for an embedded quote. Strings
are NUL terminated, limited to 255 characters, and live in a heap that grows
upwards from the end of the program image. The heap is never collected, so a
program that builds strings forever will eventually stop with `?OS ERROR`.
Comparisons are lexicographic on the ASCII bytes, shorter string first when one
is a prefix of the other.

## Statements

### PRINT

```
PRINT [item {;|,} ...]
```

Items may be numbers, strings, or the functions `TAB(n)` and `SPC(n)`.
`;` prints the next item immediately; `,` moves to the next eight-column print
zone. A trailing `;` or `,` suppresses the newline. `PRINT` with no items emits
a newline.

### LET / assignment

`LET A=1` and `A=1` are equivalent. Assignment targets are scalars or array
elements. The types must match: a string expression cannot be assigned to a
numeric variable and vice versa.

### IF / THEN / ELSE

```
IF condition THEN statements [ELSE statements]
IF condition THEN line [ELSE line]
```

A line number after `THEN` or `ELSE` is an implicit `GOTO`. Conditions are
numeric; zero is false and anything else is true.

### GOTO / GOSUB / RETURN / ON

`GOTO n` jumps to line `n`. `GOSUB n` records a return address on the compiler
runtime's own subroutine stack; `RETURN` pops it. A `RETURN` without a matching
`GOSUB` raises `?RG ERROR`.

`ON x GOTO n1,n2,...` and `ON x GOSUB n1,n2,...` select by the integer part of
`x` (1 is the first line). Out-of-range values (including 0 and negatives) fall
through to the next statement, as the Oric does.

`GOTO` out of a subroutine leaves its return address on the subroutine stack;
this is the same limitation as classic BASIC and is not diagnosed.

### FOR / NEXT

```
FOR i=a TO b [STEP c]
...
NEXT [i[,j...]]
```

The limit and step are evaluated once, at entry; changing the variable's limit
inside the loop has no effect (the interpreter behaves the same way for the
limit, but re-evaluates nothing either). A positive step ends the loop when the
variable is greater than the limit, a negative step when it is less. The body
is not executed at all if the initial test fails. `NEXT` may name several
variables, closing several loops; the names must match the open `FOR`s.

`FOR`/`NEXT` state lives in the runtime's own stack (16 nested loops), so a
`GOTO` out of a loop does not corrupt the CPU stack. A `NEXT` with no open
`FOR` raises `?NF ERROR`.

### REPEAT / UNTIL

```
REPEAT
...
UNTIL condition
```

The body always runs at least once; `UNTIL` jumps back to its `REPEAT` while
the condition is false, and falls through when it is true. Loops may nest to 32
deep, and unlike `FOR`/`NEXT` they need no runtime stack: each one is a label
and one branch. An `UNTIL` with no open `REPEAT`, or a `REPEAT` still open
at the end of the program, is a compile error.

### DIM / DATA / READ / RESTORE

`DATA` items may be numbers, quoted strings, or bare words (taken as strings).
`READ` fills variables or array elements in order. Reading past the end raises
`?OD ERROR`; reading a string into a numeric variable (or vice versa) raises
`?FC ERROR`.

`RESTORE` rewinds to the first `DATA` item. `RESTORE n` rewinds to the first
`DATA` item on line `n`; if that line has no `DATA`, the read pointer is left
where it was.

### DEF FN

```
DEF FNX(N)=N*N+1
PRINT FNX(7)
```

Parameters are numeric, passed by value into fixed slots. `FN` definitions may
appear anywhere in the program; the body is compiled once, out of line.
Recursion is not supported.

### POKE / PEEK / DOKE / DEEK

`POKE address,value` writes the low byte of `value`; `PEEK(address)` returns a
byte as a number. `DOKE address,value` writes both bytes, low first, and
`DEEK(address)` reads them back. `address` is converted to an integer, and a
`DEEK` value above 32767 comes back negative because it goes through the same
16-bit integer conversion as `AND` and `OR`.

### CLS / TEXT

Both switch back to text mode, clear the text screen (forty by twenty-eight
characters at `$BB80`) and home the cursor.

### INVERSE / LORES / CHAR

```
INVERSE n
LORES [n]
CHAR [x,y,]code
```

`INVERSE 1` writes every following character with bit 7 set, which the ULA
shows in inverse video; `INVERSE 0` turns it off again. `CHAR code` prints that
character at the cursor, and `CHAR x,y,code` prints it at column `x`, row `y`
first, leaving the cursor just after it.

`LORES n` (0 to 3, 2 when omitted) puts the ULA back into a low-resolution text
mode by writing `$18 + n` to the mode register at `$BFDF`, which is what the
interpreter does. Unlike `TEXT` and `CLS` it does not clear or repaint the
screen, so characters already there stay as they are.

### INPUT

```
INPUT ["prompt";] variable [, variable...]
```

Waits for a line from the keyboard. Without a prompt it prints `? `; with one
it prints the prompt text followed by `? `. Characters are echoed as they are
typed, `DELETE` erases, and `RETURN` ends the line. Numeric variables receive
the number; anything that is not a number prints `?REDO FROM START` and asks
again. String variables receive the line as typed, with a surrounding pair of
quotes removed if present; the text is copied onto the string heap, so it is
not overwritten by a later `INPUT`.

Each variable in the list is read from its own line, so `INPUT A,B` asks for
`A`, waits for `RETURN`, then asks for `B`. The interpreter would accept
`1,2` on one line; that is the one deliberate difference here.

The keyboard is read straight from the matrix, so compiled programs do not
need the ROM's interrupt driven keyboard handler. Unshifted letters produce
capitals and SHIFT produces lower case letters and the shifted symbols, as
printed on the Oric keycaps. Caps lock is not modelled.

### GET / KEY$

`GET v$` waits for a single key press, without echoing it, and stores the
character in the string variable. `KEY$` does not wait: it returns a
one-character string containing the key that is down, or the empty string.
```
10 GET A$
20 PRINT A$
30 PRINT "WAITING: ";KEY$
```

### HIRES / PLOT / DRAW / CIRCLE

```
HIRES
PLOT x,y
DRAW x,y
CIRCLE r
```

`HIRES` clears the 240 by 200 bitmap at `$A000` and switches the ULA to HIRES
mode. The graphics cursor starts at 0,0; text output then goes to the three
text lines at the bottom of the screen.

`PLOT x,y` sets a pixel and moves the graphics cursor there. `DRAW x,y` draws
a straight line from the cursor to `x,y` and leaves the cursor at `x,y`.
`CIRCLE r` draws a circle of radius `r` centred on the current cursor.

Coordinates outside the screen (x outside 0..239, y outside 0..199) are
ignored; a radius above 199 is treated as 199. There is no way to erase a
single pixel other than clearing the screen.

`POINT(x,y)` returns 1 when the pixel at `x,y` is set and 0 when it is clear,
using the same addressing as `PLOT`, so `PLOT x,y: PRINT POINT(x,y)` prints 1.
`SCRN$(x,y)` reads a character from the *text* screen (`$BB80`), not the
bitmap, as on the Oric.

### CURSET / CURMOV / PATTERN

```
CURSET x,y[,m]
CURMOV x,y
PATTERN n
```

`CURSET` places the graphics cursor at `x,y` and, unless `m` is zero, plots
that pixel as well; `CURMOV` only moves the cursor. `DRAW` and `CIRCLE` work
from the cursor, so `CURMOV x,y: CIRCLE r` draws a circle centred on `x,y`
without leaving a pixel behind the way `PLOT` does.

`PATTERN n` sets the byte `FILL` writes: its low six bits are the pixels of the
byte, so `PATTERN 0` blanks the bitmap (keeping the bit 6 that makes a HIRES
byte visible) and `PATTERN 63` fills it solid. `FILL n` sets the pattern and
fills in one statement. Without a `PATTERN` the bitmap is filled solid, as
before.

### INK / PAPER

```
INK n
PAPER n
```

`n` is masked to 0 (black) to 7 (white). An Oric
bitmap row carries one attribute byte, so a row can only be drawn in one
colour: `INK` sets the colour a graphics row is drawn in, `PAPER` sets the
background colour of the row instead, and whichever of the two was used last
on that row wins. Rows that have not been drawn since the colour changed keep
their old attribute, so `INK 2: PLOT 10,10` colours row 10 green and leaves the
rest of the screen alone. `HIRES` and `CLS` clear the screen to black.

Because the attribute is the first byte of every 40 byte row, colour can still
be set directly while drawing: `POKE $A000 + y*40, ink` recolours row `y`
(1 red, 2 green, 3 yellow, 4 blue, 5 magenta, 6 cyan, 7 white).
[`examples/pacman.bas`](../examples/pacman.bas) does its coloured maze, Pac-Man
and ghosts that way.

![Rows drawn with INK and PAPER](ink-paper.png)

That image is the emulated screen after

```
10 HIRES
20 INK 2:DRAW 60,10
30 INK 4:DRAW 60,40:DRAW 10,40
40 INK 6:PLOT 100,100:DRAW 140,140
50 PAPER 3:PLOT 200,160:DRAW 230,190
60 INK 7:PLOT 120,20:DRAW 160,20
```

and it shows the rule: each row takes the colour of the last `INK` or `PAPER`
used on it, and rows that were not drawn keep the colour they had.

### FILL

`FILL` fills the whole bitmap in the current ink colour and the pattern set by
`PATTERN` (solid, if it was never used); `FILL n` sets the pattern to `n`
first. In text mode it clears the screen, like `CLS`.

Because the bitmap starts at `$A000`, a program that uses `HIRES` must end
below `$A000`: the screen would otherwise overwrite the running code. `oc`
enforces this — a `HIRES` program is limited to 39,680 bytes and a larger one
fails with

```
oc: error: program is too large for HIRES: 40967 bytes, but the bitmap starts at
$A000 and would overwrite the code, so a HIRES program may use at most 39680
bytes (1287 over)
```

without `HIRES` a program may use 43,776 bytes.

### SOUND / PLAY

```
SOUND channel,period,duration
PLAY "music"
```

`SOUND` programs one channel of the AY-3-8912: `channel` is 0, 1 or 2,
`period` is the 12 bit tone period (frequency is `62500 / period` Hz, so
middle A is about 142), and `duration` is in fiftieths of a second. A channel
number of 3 or more is treated as a rest: nothing sounds, but the delay still
runs.

`PLAY` takes a literal music string and calls `SOUND` for each note:

* notes `A` to `G` (either case) with an optional `#`/`+` (sharp) or `-`
  (flat);
* a length digit `1` to `8` after a note, `1` longest and `8` shortest,
  default `4`;
* `R` for a rest, with the same optional length;
* `O1` to `O6` to choose the octave, default 4, where `O4C` is middle C.

Spaces are ignored. Anything else is a compile error.

Both statements block for the length of the note. Compiled programs run with
interrupts disabled, so there is no timer to end a note; instead the runtime
waits out the duration, then sets the channel volume to zero. `PLAY` must be
given a string literal (not a variable), and the interpreter's tempo `T`,
volume `V`, tie `&` and envelope `@` commands are not implemented.

### ZAP / PING / SHOOT / EXPLODE

```
ZAP
PING
SHOOT
EXPLODE
```

The Oric's four predefined sound effects, taken with no arguments. Each one
compiles to a `JSR` into the ROM at the address the interpreter uses
(`ZAP` $FAE1, `PING` $FA9F, `SHOOT` $FAB5, `EXPLODE` $FACB): the ROM writes the
AY registers and returns. Only the ROM's `$14`/`$15` scratch is borrowed, and
the ROM routine saves the interrupt state, so calling them with interrupts off
is safe.

The runtime then waits for the sound -- about a tenth of a second for `PING`
and `SHOOT`, a little longer for `EXPLODE` -- and mutes the channels before
the next statement runs, which is the job the manuals do by hand with `WAIT 5`
to `WAIT 8`. The effects are therefore blocking, like `SOUND`: `PING:SHOOT`
plays both sounds rather than cutting the first one off, and no `WAIT` is
needed between them. `ZAP` already blocks inside the ROM while it sweeps its
tone, so it only waits for a couple of ticks afterwards.

### CALL / WAIT

```
CALL address
WAIT address,mask[,xor]
```

`CALL` calls the machine code at `address`; `A`, `X`, `Y` and the processor
flags are saved and restored around the call, so only the routine's effect on
memory is visible to BASIC. The routine must end with `RTS`.

`WAIT` spins until `(PEEK(address) XOR xor) AND mask` is non-zero, `xor`
defaulting to zero. Interrupts are disabled, so it sees whatever the keyboard
hardware or a `POKE` from another part-time routine has left in memory.

### RUN / NEW / LIST / CONT

`RUN` reinitialises the runtime (variables, arrays, the `FOR`/`GOSUB` stacks,
`DATA` and the string heap) and jumps to the first line of the program. `NEW`
clears the screen and stops; the loader has already replaced the BASIC program,
so there is nothing to forget. `LIST` and `CONT` compile to nothing: a compiled
program has no BASIC text to list and no interrupted program to continue.

### END / STOP

Stop the program. The runtime spins in a tight loop with interrupts disabled;
reset the machine (or close the emulator) to leave. The screen content is left
visible.

## Functions

| Function | Notes |
| --- | --- |
| `ABS(x)` | absolute value |
| `SGN(x)` | -1, 0 or 1 |
| `INT(x)` | floor, so `INT(-2.5)` is -3 |
| `SQR(x)` | square root, Newton iteration; negative input gives `?FC ERROR` |
| `RND[(x)]` | pseudo-random fraction `0 <= r < 1`; the argument is ignored |
| `PEEK(a)` | byte at address `a` |
| `DEEK(a)` | two bytes at `a`, low first; 32768..65535 read back negative |
| `POS(x)` | current text column; the argument is ignored |
| `FRE(x)` | bytes free between the heap and its ceiling (`$A000` in HIRES mode, `$BB00` in text mode, or the `--heap` value), clamped to 32767 |
| `POINT(x,y)` | 1 if the bitmap pixel is set, otherwise 0 |
| `SCRN$(x,y)` | the character at text row `y`, column `x`, as a string |
| `SIN(x)` `COS(x)` `TAN(x)` `ATN(x)` | radians; `SIN`, `COS` and `TAN` reduce the argument modulo 2*pi and fold it into -pi..pi, `ATN` returns -pi/2 to pi/2 |
| `EXP(x)` | e raised to `x` |
| `LOG(x)` | natural logarithm; a value at or below zero gives `?FC ERROR` |
| `PI` | 3.1415926, without brackets |
| `TRUE` / `FALSE` | 1 and 0, without brackets |
| `LEN(s$)` | characters in the string |
| `ASC(s$)` | code of the first character, 0 for an empty string |
| `VAL(s$)` | parses a leading signed decimal number, 0 if there is none |
| `CHR$(n)` | one character string |
| `STR$(n)` | number as text, no leading or trailing space |
| `HEX$(n)` | number as four upper case hex digits, e.g. `HEX$(255)` is `"00FF"` |
| `LEFT$(s$,n)` | first `n` characters |
| `RIGHT$(s$,n)` | last `n` characters |
| `MID$(s$,a[,n])` | `n` characters from position `a` (1 based); without `n`, to the end |
| `TAB(n)` | in `PRINT` only: move to column `n` |
| `SPC(n)` | in `PRINT` only: `n` spaces |
| `KEY$` | non blocking key read: one character string, or `""` |

## Operators

In precedence order, highest first:

```
^            power (integer exponent, negative exponents use 1/x)
- (unary)
* / MOD
+ -
= <> < <= > >=
NOT
AND OR
```

`AND`, `OR` and `NOT` operate on the 16-bit integer conversion of their
operands, as in Oric BASIC, so they can be used both for flags and for bit
masks. `^` converts its exponent to an integer; results are computed by
repeated multiplication.

## Error messages

Compile time errors are reported with the source line number and abort the
build; no tape is produced. Run-time errors print the Oric style message and
stop:

| Message | Meaning |
| --- | --- |
| `?SN ERROR` | internal/runtime syntax error (should not occur) |
| `?BS ERROR` | array subscript out of range |
| `?NF ERROR` | NEXT without FOR |
| `?RG ERROR` | RETURN without GOSUB |
| `?OD ERROR` | out of DATA |
| `?DD ERROR` | division by zero |
| `?FC ERROR` | illegal function call / type mismatch |
| `?OS ERROR` | out of memory (string heap or stack full) |
| `?LS ERROR` | string too long |
| `?OV ERROR` | arithmetic overflow in division |

## Differences from the interpreter, in one list

* fixed point numbers instead of five-byte floats;
* four fraction digits in `PRINT`, and the trigonometry is accurate to about
  one unit in the fourth decimal place rather than to five-byte float
  precision;
* full variable names, not two significant characters;
* `INPUT` prompts for each variable on its own line; the interpreter takes a
  comma separated list from a single line;
* cassette/disk commands and `TRON`/`TROFF` are compile errors; `LIST` and
  `CONT` do nothing;
* `ZAP`, `PING`, `SHOOT` and `EXPLODE` call the BASIC ROM rather than a runtime
  routine, so they need the Oric-1/Atmos ROM to be present;
* `SOUND` and `PLAY` block until the note finishes and `PLAY` only accepts a
  literal string; tempo, volume and envelope commands are not implemented;
* a bitmap row is drawn in one colour (the Oric's single attribute byte), and
  `PLOT` always sets pixels;
* `AND`/`OR` convert to 16-bit integers (the interpreter uses 16-bit
  integers too, but floats are rounded differently);
* `RND(x)` ignores `x`;
* interrupts stay disabled while the program runs.
