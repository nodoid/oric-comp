#!/bin/sh
# Compile the examples and the feature test, then run them on Oricutron.
#
#   make test
#   ORICUTRON=/path/to/oricutron make test
#
# Oricutron is only needed for the screen checks; without it the script still
# checks that every program compiles and that unsupported statements are
# rejected.

set -u
cd "$(dirname "$0")/.." || exit 1

OC=build/oc
[ -x "$OC" ] || { echo "tests: build the compiler first (make)"; exit 1; }

tmp=${TMPDIR:-/tmp}/oc-tests.$$
mkdir -p "$tmp" || exit 1
trap 'rm -rf "$tmp"' EXIT

status=0
fail() { echo "FAIL: $*"; status=1; }

# --- unsupported statements are rejected ------------------------------------
for kw in LOAD SAVE CLOAD CSAVE TRON TROFF; do
    printf '10 %s\n' "$kw" > "$tmp/k.bas"
    if "$OC" "$tmp/k.bas" -o "$tmp/k.tap" > "$tmp/k.log" 2>&1; then
        fail "$kw was accepted"
    elif ! grep -q "$kw is not supported" "$tmp/k.log"; then
        fail "$kw: unexpected error: $(cat "$tmp/k.log")"
    fi
done

# --- everything compiles ----------------------------------------------------
for f in examples/*.bas tests/*.bas oric/*.bas; do
    name=$(basename "$f" .bas)
    heap=""
    # oc1 writes the code it compiles below the bitmap (from $96C0), so its own
    # heap lives above the bitmap instead: $A000 up to $B500.
    [ "$name" = oc1 ] && heap="--heap 0xB5 --heap-start 0xA0"
    if "$OC" "$f" -o "$tmp/$name.tap" $heap > "$tmp/$name.log" 2>&1; then
        [ -s "$tmp/$name.tap" ] || fail "$name produced an empty tape"
    else
        fail "$f did not compile: $(cat "$tmp/$name.log")"
    fi
done

# oc1's own image has to stop below the variables of the program it compiles
# ($9600); the compiler and its output share RAM, so this is the one number that
# would silently break the layout if the compiler grew again.
end=$(sed -n 's/.*load\/run at \$0500-\$\([0-9A-F]*\).*/\1/p' "$tmp/oc1.log")
if [ -z "$end" ]; then
    fail "oc1: no load address in the compiler log"
elif [ $((0x$end)) -ge $((0x9600)) ]; then
    fail "oc1: the image ends at \$$end, past the generated variables at \$9600"
fi

# --- REPEAT and UNTIL must match -------------------------------------------
printf '10 UNTIL 1\n' > "$tmp/until.bas"
if "$OC" "$tmp/until.bas" -o "$tmp/until.tap" > "$tmp/until.log" 2>&1; then
    fail "UNTIL without REPEAT was accepted"
elif ! grep -q "UNTIL without REPEAT" "$tmp/until.log"; then
    fail "UNTIL without REPEAT: unexpected error: $(cat "$tmp/until.log")"
fi
printf '10 REPEAT\n' > "$tmp/repeat.bas"
if "$OC" "$tmp/repeat.bas" -o "$tmp/repeat.tap" > "$tmp/repeat.log" 2>&1; then
    fail "REPEAT without UNTIL was accepted"
elif ! grep -q "REPEAT without UNTIL" "$tmp/repeat.log"; then
    fail "REPEAT without UNTIL: unexpected error: $(cat "$tmp/repeat.log")"
fi

# --- a HIRES program that would overwrite the bitmap is refused -------------
{
    echo "10 HIRES"
    i=20
    while [ $i -lt 4810 ]; do
        echo "$i PRINT \"PADDING LINE $i WITH ENOUGH TEXT TO GROW THE IMAGE\""
        i=$((i + 10))
    done
} > "$tmp/big.bas"
if "$OC" "$tmp/big.bas" -o "$tmp/big.tap" > "$tmp/big.log" 2>&1; then
    fail "an oversized HIRES program was accepted"
elif ! grep -q "too large for HIRES" "$tmp/big.log"; then
    fail "oversized HIRES: unexpected error: $(cat "$tmp/big.log")"
fi

# --- --heap-start has to sit below the --heap ceiling ----------------------
if "$OC" "$tmp/big.bas" -o "$tmp/hs.tap" --heap 0xB5 --heap-start 0xC0 \
    > "$tmp/hs.log" 2>&1; then
    fail "a heap starting above its ceiling was accepted"
elif ! grep -q "must be below" "$tmp/hs.log"; then
    fail "--heap-start/--heap: unexpected error: $(cat "$tmp/hs.log")"
fi

# --- screen checks on Oricutron --------------------------------------------
# These need an Oricutron build with the oc test hooks (ORIC_RUN, ORIC_DUMP,
# ...).  `make emulator` puts one in vendor/oricutron; ORICUTRON can point at
# another.  Without one, or without its ROMs, the checks are skipped.
EMU=""
EMU_DIR=""
if [ -n "${ORICUTRON:-}" ] && [ -x "${ORICUTRON}" ]; then
    EMU=$ORICUTRON
    [ -n "${ORICUTRON_DIR:-}" ] && EMU_DIR=$ORICUTRON_DIR
elif [ -x vendor/oricutron/oricutron ] && [ -f vendor/oricutron/roms/basic11b.rom ]; then
    EMU=$PWD/vendor/oricutron/oricutron
    EMU_DIR=$PWD/vendor/oricutron
fi

run_screen() {   # <program> <dump frame> <expected string>...
    prog=$1
    frame=$2
    shift 2
    name=$(basename "$prog" .bas)
    out=$tmp/$name.out
    ( cd "${EMU_DIR:-.}" && SDL_AUDIODRIVER=dummy ORIC_WARP=1 ORIC_DUMP=$frame \
        ORIC_EXIT=1 ORIC_RUN="$tmp/$name.tap" \
        perl -e 'alarm 120; exec @ARGV' "$EMU" -m atmos -R soft ) \
        > "$out" 2>/dev/null
    if ! grep -q '^|' "$out"; then
        fail "$name: Oricutron produced no screen dump"
        return
    fi
    screen=$(grep '^|' "$out" | tr -d '|' | tr -d ' ' | tr -d '\n')
    for want in "$@"; do
        case $screen in
            *"$want"*) ;;
            *) fail "$name: expected '$want' on screen" ;;
        esac
    done
}

if [ -z "$EMU" ]; then
    echo "tests: no instrumented Oricutron (run make emulator), skipping the screen checks"
else
    run_screen examples/hello.bas 400 \
        "HELLOFROMOC" "1SQUAREDIS1" "5SQUAREDIS25" "DONE"
    run_screen examples/arrays.bas 400 "FIRSTAGAIN" "FNX(7)=50" "LEN="
    run_screen tests/features.bas 900 \
        "INK=5/PT=1/0/1" "PI=3.1415/SIN=0/COS=1" "ATN=.7854/EXP=2/LOG=.6931" \
        "TAN=0/TRUE=1/FALSE=0" "CALL=OK" "WAIT=OK" "FRE=1/POS=1" \
        "LIST/CONT=OK" "FX=OK" "DK=4660/HX=00FF/RP=4" "RUN=OK"
    # The heap ceiling is per program: the default works, a deliberately tiny
    # one must fail with the runtime error.
    "$OC" tests/heap.bas -o "$tmp/heap.tap" > /dev/null 2>&1
    "$OC" tests/heaptiny.bas -o "$tmp/heaptiny.tap" --heap 0x10 > /dev/null 2>&1
    run_screen tests/heap.bas 300 "HEAPOK"
    run_screen tests/heaptiny.bas 300 "?OSERROR"

    # oc1 runs: it compiles its built-in demo (2+3*4, 10-3-2, 7/2 MOD 2,
    # 2<3;7=7, 4>9, FOR I=1 TO 5 STEP 2:PRINT I:NEXT I) and the generated
    # program prints 14, 5, 1, 11, 0, 1, 3 and 5, one per line -- the 11 and
    # the 1 3 5 also cover `;`, `:` and a stepped loop.
    # The frame budget is generous: oc1 compiles the demo in about 600 frames.
    run_screen oric/oc1.bas 800 "1451110135"

    # The demo's last line, 70 PING:SHOOT:ZAP:EXPLODE, prints nothing, so read
    # back the code oc1 generated for it: the four ROM JSRs, in source order,
    # back to back in the code area at $96C0.  The same snapshot covers the
    # bitmap, where the demo's first line leaves its marks: DRAW 12,0 fills row
    # 0 bytes 0 and 1 and pixels 12 of byte 2; PLOT 10,10 sets row 10 byte 1;
    # CURSET 30,20 + CURMOV 5,0 + PLOT sets row 20 byte 5 (x=35, mask $01);
    # and PLOT 0,150 proves the canvas is the whole 200 rows, not 136.
    # Offsets are relative to $9600, the base of the generated variables.
    ( cd "${EMU_DIR:-.}" && SDL_AUDIODRIVER=dummy ORIC_WARP=1 ORIC_DUMP=800 \
        ORIC_SNAP="38400,10752,$tmp/oc1mem.bin" ORIC_EXIT=1 \
        ORIC_RUN="$tmp/oc1.tap" \
        perl -e 'alarm 120; exec @ARGV' "$EMU" -m atmos -R soft ) > /dev/null 2>&1
    if [ -f "$tmp/oc1mem.bin" ]; then
        codes=$(od -An -tx1 -j256 -N1344 "$tmp/oc1mem.bin" | tr -d ' \n')
        case $codes in
            *209ffa20b5fa20e1fa20cbfa*) ;;
            *) fail "oc1: the demo's effect line is not the four ROM JSRs" ;;
        esac
        for want in "2560:7f:DRAW 12,0 left" "2561:7f:DRAW 12,0 left" \
                    "2562:60:DRAW 12,0 left" "2961:42:PLOT 10,10 left" \
                    "3365:41:CURSET/CURMOV/PLOT left" "8560:60:PLOT 0,150 left"; do
            off=${want%%:*}
            rest=${want#*:}
            want_byte=${rest%%:*}
            what=${rest#*:}
            byte=$(od -An -tx1 -j$off -N1 "$tmp/oc1mem.bin" | tr -d ' ')
            [ "$byte" = "$want_byte" ] || fail "oc1: $what '$byte', expected $want_byte"
        done
    else
        fail "oc1: no memory snapshot"
    fi

    # graphics.bas: PATTERN 0 blanks the bitmap to $40, CURSET plots one pixel
    # and CURMOV seeds the cursor that CIRCLE and DRAW work from.  Offsets are
    # y*40 + x/6 within the bitmap.
    ( cd "${EMU_DIR:-.}" && SDL_AUDIODRIVER=dummy ORIC_WARP=1 ORIC_DUMP=150 \
        ORIC_SNAP="40960,8000,$tmp/graphics.bin" ORIC_EXIT=1 \
        ORIC_RUN="$tmp/graphics.tap" \
        perl -e 'alarm 120; exec @ARGV' "$EMU" -m atmos -R soft ) > /dev/null 2>&1
    if [ -f "$tmp/graphics.bin" ]; then
        byte=$(od -An -tx1 -j402 -N1 "$tmp/graphics.bin" | tr -d ' ')
        [ "$byte" = "60" ] || fail "graphics: CURSET pixel is '$byte', expected 60"
        byte=$(od -An -tx1 -j220 -N1 "$tmp/graphics.bin" | tr -d ' ')
        [ "$byte" = "40" ] || fail "graphics: blank bitmap byte is '$byte', expected 40"
        byte=$(od -An -tx1 -j803 -N1 "$tmp/graphics.bin" | tr -d ' ')
        [ "$byte" != "40" ] || fail "graphics: CIRCLE drew nothing at its cursor"
        byte=$(od -An -tx1 -j1207 -N1 "$tmp/graphics.bin" | tr -d ' ')
        [ "$byte" = "7f" ] || fail "graphics: DRAW row byte is '$byte', expected 7f"
    else
        fail "graphics: no bitmap snapshot"
    fi

    # text.bas: INVERSE 1 puts bit 7 on every character written, CHAR x,y,c
    # places one at an absolute position, and LORES 1 selects ULA mode $19.
    ( cd "${EMU_DIR:-.}" && SDL_AUDIODRIVER=dummy ORIC_WARP=1 ORIC_DUMP=80 \
        ORIC_PEEK="49119,1" ORIC_SNAP="48000,280,$tmp/text.bin" ORIC_EXIT=1 \
        ORIC_RUN="$tmp/text.tap" \
        perl -e 'alarm 120; exec @ARGV' "$EMU" -m atmos -R soft ) > "$tmp/text.out" 2>/dev/null
    if [ -f "$tmp/text.bin" ]; then
        byte=$(od -An -tx1 -j0 -N1 "$tmp/text.bin" | tr -d ' ')
        [ "$byte" = "c9" ] || fail "text: INVERSE left '$byte', expected c9"
        byte=$(od -An -tx1 -j119 -N1 "$tmp/text.bin" | tr -d ' ')
        [ "$byte" = "41" ] || fail "text: CHAR 39,2,65 wrote '$byte', expected 41"
    else
        fail "text: no text screen snapshot"
    fi
    grep -q "BFDF: 19" "$tmp/text.out" || fail "text: LORES 1 did not select ULA mode 19"

    # Pac-Man: the maze is blue above the middle and green below it, so check
    # the attribute byte of two rows of the bitmap.
    ( cd "${EMU_DIR:-.}" && SDL_AUDIODRIVER=dummy ORIC_WARP=1 ORIC_DUMP=1000 \
        ORIC_SNAP="40960,8000,$tmp/pacman.bin" ORIC_EXIT=1 \
        ORIC_RUN="$tmp/pacman.tap" \
        perl -e 'alarm 120; exec @ARGV' "$EMU" -m atmos -R soft ) \
        > "$tmp/pacman.out" 2>/dev/null
    if [ -f "$tmp/pacman.bin" ]; then
        blue=$(od -An -tu1 -j1200 -N1 "$tmp/pacman.bin" | tr -d ' ')
        green=$(od -An -tu1 -j6000 -N1 "$tmp/pacman.bin" | tr -d ' ')
        [ "$blue" = 4 ] || fail "pacman: row 30 attribute is '$blue', expected blue (4)"
        [ "$green" = 2 ] || fail "pacman: row 150 attribute is '$green', expected green (2)"
    else
        fail "pacman: no bitmap snapshot"
    fi
fi

if [ $status -eq 0 ]; then
    echo "all tests passed"
fi
exit $status
