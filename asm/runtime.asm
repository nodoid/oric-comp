; ---------------------------------------------------------------------------
; oc runtime - support code for programs compiled by oc
;
; Numbers are signed 16.16 fixed point, stored little-endian in four bytes.
; Strings are NUL terminated, allocated upwards from heap_start and never
; freed.  All output goes straight to the Oric text screen at $BB80.
;
; Zero page locations used (interrupts are disabled by the compiled program,
; so the ROM's zero page workspace is not in use):
;   rt_sa  string accumulator (pointer)
;   rt_sb  string secondary pointer
;   rt_ptr general 16 bit pointer
;   rt_tmp general 16 bit scratch
;   rt_ptr2 general 16 bit pointer
;   rt_tmp2 general 16 bit scratch
;   rt_dst destination pointer (heap allocations / screen copies)
;   rt_src source pointer
; ---------------------------------------------------------------------------

rt_sa   = $F0
rt_sb   = $F2
rt_ptr  = $F4
rt_tmp  = $F6
rt_ptr2 = $F8
rt_tmp2 = $FA
rt_dst  = $FC
rt_src  = $FE
rt_bufp = $E8
rt_data_ptr = $EA
rt_pixptr = $E6
rt_scr  = $EC

rt_screen   = $BB80
; Default heap ceiling high byte; the compiler stub sets rt_heap_hi for each
; program: $BB in text mode (the screen starts at $BB80) and $A0 in HIRES
; mode (the bitmap starts at $A000).
rt_heap_max = $BB
rt_attr     = $BFE0

; ---------------------------------------------------------------------------
; Start up: interrupts off, cursor home, stacks clear, RNG seeded.
; The generated stub sets rt_heap to heap_start before calling this.
; ---------------------------------------------------------------------------
rt_init:
        sei
        cld
        lda #0
        sta rt_cursor_x
        sta rt_cursor_y
        sta rt_for_sp
        sta rt_gosub_sp
        sta rt_inv
        lda #<$BB80
        sta rt_scr
        lda #>$BB80
        sta rt_scr+1
        lda #$A5
        sta rt_rnd_seed
        lda #$3C
        sta rt_rnd_seed+1
        sta rt_attr
        sta rt_attr+1
        sta rt_attr+2
        sta rt_attr+3
        lda #$FF
        sta rt_pat
        rts

rt_halt:
        jmp rt_halt

; ---------------------------------------------------------------------------
; Screen output
; ---------------------------------------------------------------------------

; rt_addr_row: X = row, returns rt_ptr = screen + row*40.
rt_addr_row:
        txa
        asl a
        tay
        lda rt_rows,y
        clc
        adc #$80
        sta rt_ptr
        lda rt_rows+1,y
        adc #$BB
        sta rt_ptr+1
        rts

; rt_sync: rt_scr = the screen address of the cursor.  rt_putc keeps rt_scr
; stepped as it writes, so this only has to run when the cursor is moved by
; something other than a character: newline, tab, comma, cls, char, hires.
rt_sync:
        lda rt_cursor_y
        tax
        jsr rt_addr_row
        lda rt_cursor_x
        clc
        adc rt_ptr
        sta rt_scr
        lda rt_ptr+1
        adc #0
        sta rt_scr+1
        rts

; rt_putc: A = character. Writes at the cursor and advances it.  The screen
; pointer is kept in rt_scr and stepped here, which is what a PRINT of a long
; line spends most of its time in: working out row*40+col for every character
; was about half of the cost of writing it.
rt_putc:
        pha
        and #$7F
        ora rt_inv
        ldy #0
        sta (rt_scr),y
        inc rt_scr
        bne rt_putc_nc
        inc rt_scr+1
rt_putc_nc:
        inc rt_cursor_x
        lda rt_cursor_x
        cmp #40
        bcc rt_putc_done
        jsr rt_newline
rt_putc_done:
        pla
        rts

; rt_newline: carriage return / line feed with scrolling.
rt_newline:
        lda #0
        sta rt_cursor_x
        inc rt_cursor_y
        lda rt_cursor_y
        cmp #28
        bcc rt_newline_done
        jsr rt_scroll
        lda #27
        sta rt_cursor_y
rt_newline_done:
        jmp rt_sync

; rt_scroll: move rows 1..27 up by one, blank the last row.  The rows are
; contiguous, so this is a single block move of 1080 bytes from $BBA8 (row 1)
; to $BB80 (row 0) rather than 27 separate 40-byte copies, each with its own
; row address to work out.  A PRINT loop that fills the screen spends most of
; its time here, and this is about twice as fast.
rt_scroll:
        lda #$80
        sta rt_tmp
        lda #$BB
        sta rt_tmp+1
        lda #$A8
        sta rt_ptr
        lda #$BB
        sta rt_ptr+1
        ldx #4                  ; four whole pages: 1024 of the 1080 bytes
rt_scroll_page:
        ldy #0
rt_scroll_copy:
        lda (rt_ptr),y
        sta (rt_tmp),y
        iny
        bne rt_scroll_copy
        inc rt_ptr+1
        inc rt_tmp+1
        dex
        bne rt_scroll_page
        ldy #0                  ; the last 56 bytes, up to $BFDF
rt_scroll_tail:
        lda (rt_ptr),y
        sta (rt_tmp),y
        iny
        cpy #56
        bne rt_scroll_tail
        lda #$B8                ; row 27 is $BFB8 to $BFDF
        sta rt_tmp
        lda #$BF
        sta rt_tmp+1
        ldy #0
        lda #32
rt_scroll_blank:
        sta (rt_tmp),y
        iny
        cpy #40
        bne rt_scroll_blank
        ; The last cell of row 27 doubles as the ULA mode byte, so blanking it
        ; would drop a HIRES screen back to text mode.
        lda rt_mode
        beq rt_scroll_done
        lda #$1E
        sta $BFDF
rt_scroll_done:
        rts

; rt_cls: clear the text screen and home the cursor.
rt_cls:
        lda #<rt_screen
        sta rt_ptr
        lda #>rt_screen
        sta rt_ptr+1
        ldx #4
rt_cls_page:
        ldy #0
        lda #32
rt_cls_byte:
        sta (rt_ptr),y
        iny
        bne rt_cls_byte
        inc rt_ptr+1
        dex
        bne rt_cls_page
        ldy #0
        lda #32
rt_cls_tail:
        sta (rt_ptr),y
        iny
        cpy #96
        bne rt_cls_tail
        lda #0
        sta rt_cursor_x
        sta rt_cursor_y
        sta rt_mode
        lda #<$BB80
        sta rt_scr
        lda #>$BB80
        sta rt_scr+1
        ; Video mode attribute: 24-27 select TEXT, 28-31 select HIRES, and
        ; $1A is text at 50Hz, the speed of a PAL Atmos.
        lda #$1A
        sta $BFDF
        rts

; rt_print_str: print the NUL terminated string at rt_sa.  The walk uses
; rt_ptr2 rather than Y, because rt_putc uses Y itself; that is one load per
; character instead of two plus the Y shuffle.  It must not use rt_ptr, which
; a line wrap overwrites when rt_putc re-syncs the screen pointer.
rt_print_str:
        lda rt_sa
        ora rt_sa+1
        beq rt_print_str_done
        lda rt_sa
        sta rt_ptr2
        lda rt_sa+1
        sta rt_ptr2+1
        ldy #0
rt_print_str_loop:
        lda (rt_ptr2),y
        beq rt_print_str_done
        jsr rt_putc
        inc rt_ptr2
        bne rt_print_str_loop
        inc rt_ptr2+1
        jmp rt_print_str_loop
rt_print_str_done:
        rts

; rt_print_spaces: print the number of spaces in rt_ia.
rt_print_spaces:
        lda rt_ia
        ora rt_ia+1
        beq rt_spaces_done
rt_spaces_loop:
        lda #32
        jsr rt_putc
        lda rt_ia
        sec
        sbc #1
        sta rt_ia
        lda rt_ia+1
        sbc #0
        sta rt_ia+1
        lda rt_ia
        ora rt_ia+1
        bne rt_spaces_loop
rt_spaces_done:
        rts

; rt_print_tab: move the cursor to column rt_ia.
rt_print_tab:
        lda rt_ia+1
        bne rt_tab_far
        lda rt_ia
        cmp #40
        bcs rt_tab_far
        sta rt_cursor_x
        jmp rt_sync
rt_tab_far:
        lda #39
        sta rt_cursor_x
        jmp rt_sync

; rt_print_comma: advance to the next 8 column print zone.
rt_print_comma:
        lda rt_cursor_x
        clc
        adc #8
        and #$F8
        sta rt_cursor_x
        cmp #40
        bcs rt_comma_done
        jmp rt_sync
rt_comma_done:
        jmp rt_newline

; ---------------------------------------------------------------------------
; Fixed point arithmetic.  rt_ra is the accumulator, rt_rb the operand.
; ---------------------------------------------------------------------------

rt_neg_ra:
        sec
        lda #0
        sbc rt_ra+0
        sta rt_ra+0
        lda #0
        sbc rt_ra+1
        sta rt_ra+1
        lda #0
        sbc rt_ra+2
        sta rt_ra+2
        lda #0
        sbc rt_ra+3
        sta rt_ra+3
        rts

rt_abs_ra:
        lda rt_ra+3
        bpl rt_abs_ra_done
        jsr rt_neg_ra
rt_abs_ra_done:
        rts

rt_abs_rb:
        lda rt_rb+3
        bpl rt_abs_rb_done
        sec
        lda #0
        sbc rt_rb+0
        sta rt_rb+0
        lda #0
        sbc rt_rb+1
        sta rt_rb+1
        lda #0
        sbc rt_rb+2
        sta rt_rb+2
        lda #0
        sbc rt_rb+3
        sta rt_rb+3
rt_abs_rb_done:
        rts

rt_fp_add:
        clc
        lda rt_ra+0
        adc rt_rb+0
        sta rt_ra+0
        lda rt_ra+1
        adc rt_rb+1
        sta rt_ra+1
        lda rt_ra+2
        adc rt_rb+2
        sta rt_ra+2
        lda rt_ra+3
        adc rt_rb+3
        sta rt_ra+3
        rts

rt_fp_sub:
        sec
        lda rt_ra+0
        sbc rt_rb+0
        sta rt_ra+0
        lda rt_ra+1
        sbc rt_rb+1
        sta rt_ra+1
        lda rt_ra+2
        sbc rt_rb+2
        sta rt_ra+2
        lda rt_ra+3
        sbc rt_rb+3
        sta rt_ra+3
        rts

; rt_fp_cmp: A = 0 if ra < rb, 1 if equal, 2 if ra > rb.
rt_fp_cmp:
        lda rt_ra+3
        eor rt_rb+3
        bpl rt_cmp_same_sign
        lda rt_ra+3
        bmi rt_cmp_less
        jmp rt_cmp_greater
rt_cmp_same_sign:
        lda rt_ra+3
        cmp rt_rb+3
        bcc rt_cmp_less
        bne rt_cmp_greater
        lda rt_ra+2
        cmp rt_rb+2
        bcc rt_cmp_less
        bne rt_cmp_greater
        lda rt_ra+1
        cmp rt_rb+1
        bcc rt_cmp_less
        bne rt_cmp_greater
        lda rt_ra+0
        cmp rt_rb+0
        bcc rt_cmp_less
        bne rt_cmp_greater
        lda #1
        rts
rt_cmp_less:
        lda #0
        rts
rt_cmp_greater:
        lda #2
        rts

rt_fp_mul:
        lda rt_ra+3
        eor rt_rb+3
        sta rt_sign
        jsr rt_abs_ra
        jsr rt_abs_rb
        lda rt_ra+0
        sta rt_ma+0
        lda rt_ra+1
        sta rt_ma+1
        lda rt_ra+2
        sta rt_ma+2
        lda rt_ra+3
        sta rt_ma+3
        lda #0
        sta rt_ma+4
        sta rt_ma+5
        sta rt_ma+6
        sta rt_ma+7
        lda rt_rb+0
        sta rt_mb+0
        lda rt_rb+1
        sta rt_mb+1
        lda rt_rb+2
        sta rt_mb+2
        lda rt_rb+3
        sta rt_mb+3
        lda #0
        sta rt_mp+0
        sta rt_mp+1
        sta rt_mp+2
        sta rt_mp+3
        sta rt_mp+4
        sta rt_mp+5
        sta rt_mp+6
        sta rt_mp+7
        ldx #32
rt_mul_loop:
        lda rt_mb+0
        and #1
        beq rt_mul_skip
        clc
        lda rt_mp+0
        adc rt_ma+0
        sta rt_mp+0
        lda rt_mp+1
        adc rt_ma+1
        sta rt_mp+1
        lda rt_mp+2
        adc rt_ma+2
        sta rt_mp+2
        lda rt_mp+3
        adc rt_ma+3
        sta rt_mp+3
        lda rt_mp+4
        adc rt_ma+4
        sta rt_mp+4
        lda rt_mp+5
        adc rt_ma+5
        sta rt_mp+5
        lda rt_mp+6
        adc rt_ma+6
        sta rt_mp+6
        lda rt_mp+7
        adc rt_ma+7
        sta rt_mp+7
rt_mul_skip:
        lsr rt_mb+3
        ror rt_mb+2
        ror rt_mb+1
        ror rt_mb+0
        asl rt_ma+0
        rol rt_ma+1
        rol rt_ma+2
        rol rt_ma+3
        rol rt_ma+4
        rol rt_ma+5
        rol rt_ma+6
        rol rt_ma+7
        dex
        bne rt_mul_loop
        lda rt_mp+2
        sta rt_ra+0
        lda rt_mp+3
        sta rt_ra+1
        lda rt_mp+4
        sta rt_ra+2
        lda rt_mp+5
        sta rt_ra+3
        lda rt_sign
        bpl rt_mul_done
        jsr rt_neg_ra
rt_mul_done:
        rts

rt_fp_div:
        lda rt_rb+0
        ora rt_rb+1
        ora rt_rb+2
        ora rt_rb+3
        bne rt_div_ok
        jmp rt_err_dd
rt_div_ok:
        lda rt_ra+3
        eor rt_rb+3
        sta rt_sign
        jsr rt_abs_ra
        jsr rt_abs_rb
        lda #0
        sta rt_dvd+0
        sta rt_dvd+1
        sta rt_rem+0
        sta rt_rem+1
        sta rt_rem+2
        sta rt_rem+3
        sta rt_rem+4
        sta rt_rem+5
        sta rt_quo+0
        sta rt_quo+1
        sta rt_quo+2
        sta rt_quo+3
        lda rt_ra+0
        sta rt_dvd+2
        lda rt_ra+1
        sta rt_dvd+3
        lda rt_ra+2
        sta rt_dvd+4
        lda rt_ra+3
        sta rt_dvd+5
        lda rt_rb+0
        sta rt_dvs+0
        lda rt_rb+1
        sta rt_dvs+1
        lda rt_rb+2
        sta rt_dvs+2
        lda rt_rb+3
        sta rt_dvs+3
        lda #0
        sta rt_dvs+4
        sta rt_dvs+5
        ldx #48
rt_div_loop:
        asl rt_dvd+0
        rol rt_dvd+1
        rol rt_dvd+2
        rol rt_dvd+3
        rol rt_dvd+4
        rol rt_dvd+5
        rol rt_rem+0
        rol rt_rem+1
        rol rt_rem+2
        rol rt_rem+3
        rol rt_rem+4
        rol rt_rem+5
        asl rt_quo+0
        rol rt_quo+1
        rol rt_quo+2
        rol rt_quo+3
        bcc rt_div_shifted
        jmp rt_div_overflow
rt_div_shifted:
        lda rt_rem+5
        cmp rt_dvs+5
        bcc rt_div_next
        bne rt_div_sub
        lda rt_rem+4
        cmp rt_dvs+4
        bcc rt_div_next
        bne rt_div_sub
        lda rt_rem+3
        cmp rt_dvs+3
        bcc rt_div_next
        bne rt_div_sub
        lda rt_rem+2
        cmp rt_dvs+2
        bcc rt_div_next
        bne rt_div_sub
        lda rt_rem+1
        cmp rt_dvs+1
        bcc rt_div_next
        bne rt_div_sub
        lda rt_rem+0
        cmp rt_dvs+0
        bcc rt_div_next
rt_div_sub:
        sec
        lda rt_rem+0
        sbc rt_dvs+0
        sta rt_rem+0
        lda rt_rem+1
        sbc rt_dvs+1
        sta rt_rem+1
        lda rt_rem+2
        sbc rt_dvs+2
        sta rt_rem+2
        lda rt_rem+3
        sbc rt_dvs+3
        sta rt_rem+3
        lda rt_rem+4
        sbc rt_dvs+4
        sta rt_rem+4
        lda rt_rem+5
        sbc rt_dvs+5
        sta rt_rem+5
        inc rt_quo+0
rt_div_next:
        dex
        bne rt_div_loop
        ; round the quotient: if (remainder << 1) >= divisor, round up
        lda rt_rem+0
        sta rt_dvd+0
        lda rt_rem+1
        sta rt_dvd+1
        lda rt_rem+2
        sta rt_dvd+2
        lda rt_rem+3
        sta rt_dvd+3
        lda rt_rem+4
        sta rt_dvd+4
        lda rt_rem+5
        sta rt_dvd+5
        asl rt_dvd+0
        rol rt_dvd+1
        rol rt_dvd+2
        rol rt_dvd+3
        rol rt_dvd+4
        rol rt_dvd+5
        ldy #5
rt_div_round_cmp:
        lda rt_dvd,y
        cmp rt_dvs,y
        bcc rt_div_round_done
        bne rt_div_round_up
        dey
        bpl rt_div_round_cmp
rt_div_round_up:
        inc rt_quo+0
        bne rt_div_round_done
        inc rt_quo+1
        bne rt_div_round_done
        inc rt_quo+2
        bne rt_div_round_done
        inc rt_quo+3
rt_div_round_done:
        lda rt_quo+0
        sta rt_ra+0
        lda rt_quo+1
        sta rt_ra+1
        lda rt_quo+2
        sta rt_ra+2
        lda rt_quo+3
        sta rt_ra+3
        lda rt_sign
        bpl rt_div_done
        jsr rt_neg_ra
rt_div_done:
        rts
rt_div_overflow:
        jmp rt_err_ov

; rt_fp_int: floor(ra) into ra.
rt_fp_int:
        lda #0
        sta rt_ra+0
        sta rt_ra+1
        rts

; rt_fp_to_int: floor(ra) into rt_ia.
rt_fp_to_int:
        lda rt_ra+2
        sta rt_ia+0
        lda rt_ra+3
        sta rt_ia+1
        rts

; rt_int_to_fp: signed integer in rt_ia into ra.
rt_int_to_fp:
        lda rt_ia+0
        sta rt_ra+2
        lda rt_ia+1
        sta rt_ra+3
        lda #0
        sta rt_ra+0
        sta rt_ra+1
        rts

; rt_fp_sgn: -1, 0 or 1 into ra.
rt_fp_sgn:
        lda rt_ra+0
        ora rt_ra+1
        ora rt_ra+2
        ora rt_ra+3
        beq rt_sgn_zero
        lda rt_ra+3
        bmi rt_sgn_neg
        lda #1
        ldx #0
        sta rt_ia+0
        stx rt_ia+1
        jmp rt_int_to_fp
rt_sgn_neg:
        lda #$FF
        sta rt_ia+0
        sta rt_ia+1
        jmp rt_int_to_fp
rt_sgn_zero:
        lda #0
        sta rt_ra+0
        sta rt_ra+1
        sta rt_ra+2
        sta rt_ra+3
        rts

; rt_fp_mod: ra = ra MOD rb (floor based, as Oric BASIC).
rt_fp_mod:
        lda rt_ra+0
        sta rt_pma+0
        lda rt_ra+1
        sta rt_pma+1
        lda rt_ra+2
        sta rt_pma+2
        lda rt_ra+3
        sta rt_pma+3
        lda rt_rb+0
        sta rt_pmb+0
        lda rt_rb+1
        sta rt_pmb+1
        lda rt_rb+2
        sta rt_pmb+2
        lda rt_rb+3
        sta rt_pmb+3
        jsr rt_fp_div
        jsr rt_fp_int
        lda rt_pmb+0
        sta rt_rb+0
        lda rt_pmb+1
        sta rt_rb+1
        lda rt_pmb+2
        sta rt_rb+2
        lda rt_pmb+3
        sta rt_rb+3
        jsr rt_fp_mul
        lda rt_ra+0
        sta rt_pmb+0
        lda rt_ra+1
        sta rt_pmb+1
        lda rt_ra+2
        sta rt_pmb+2
        lda rt_ra+3
        sta rt_pmb+3
        lda rt_pma+0
        sta rt_ra+0
        lda rt_pma+1
        sta rt_ra+1
        lda rt_pma+2
        sta rt_ra+2
        lda rt_pma+3
        sta rt_ra+3
        lda rt_pmb+0
        sta rt_rb+0
        lda rt_pmb+1
        sta rt_rb+1
        lda rt_pmb+2
        sta rt_rb+2
        lda rt_pmb+3
        sta rt_rb+3
        jsr rt_fp_sub
        rts

; rt_fp_pow: ra = ra ^ rt_ia (integer exponent).
rt_fp_pow:
        lda rt_ia+0
        ora rt_ia+1
        bne rt_pow_nonzero
        lda #0
        sta rt_ra+0
        sta rt_ra+1
        lda #1
        sta rt_ra+2
        lda #0
        sta rt_ra+3
        rts
rt_pow_nonzero:
        lda rt_ra+0
        sta rt_powb+0
        lda rt_ra+1
        sta rt_powb+1
        lda rt_ra+2
        sta rt_powb+2
        lda rt_ra+3
        sta rt_powb+3
        lda #0
        sta rt_powneg
        lda rt_ia+1
        bpl rt_pow_abs
        lda #1
        sta rt_powneg
        sec
        lda #0
        sbc rt_ia+0
        sta rt_powcnt+0
        lda #0
        sbc rt_ia+1
        sta rt_powcnt+1
        jmp rt_pow_start
rt_pow_abs:
        lda rt_ia+0
        sta rt_powcnt+0
        lda rt_ia+1
        sta rt_powcnt+1
rt_pow_start:
        lda #0
        sta rt_ra+0
        sta rt_ra+1
        lda #1
        sta rt_ra+2
        lda #0
        sta rt_ra+3
rt_pow_loop:
        lda rt_powcnt+0
        ora rt_powcnt+1
        beq rt_pow_finish
        lda rt_powb+0
        sta rt_rb+0
        lda rt_powb+1
        sta rt_rb+1
        lda rt_powb+2
        sta rt_rb+2
        lda rt_powb+3
        sta rt_rb+3
        jsr rt_fp_mul
        lda rt_powcnt+0
        sec
        sbc #1
        sta rt_powcnt+0
        lda rt_powcnt+1
        sbc #0
        sta rt_powcnt+1
        jmp rt_pow_loop
rt_pow_finish:
        lda rt_powneg
        beq rt_pow_done
        lda #0
        sta rt_rb+0
        sta rt_rb+1
        lda #1
        sta rt_rb+2
        lda #0
        sta rt_rb+3
        jsr rt_fp_div
rt_pow_done:
        rts

; rt_fp_sqr: square root by Newton iteration.
rt_fp_sqr:
        lda rt_ra+3
        bpl rt_sqr_ok
        jmp rt_err_fc
rt_sqr_ok:
        lda rt_ra+0
        ora rt_ra+1
        ora rt_ra+2
        ora rt_ra+3
        bne rt_sqr_work
        rts
rt_sqr_work:
        lda rt_ra+0
        sta rt_sqrx+0
        lda rt_ra+1
        sta rt_sqrx+1
        lda rt_ra+2
        sta rt_sqrx+2
        lda rt_ra+3
        sta rt_sqrx+3
        lsr rt_ra+3
        ror rt_ra+2
        ror rt_ra+1
        ror rt_ra+0
        lda #0
        sta rt_rb+0
        sta rt_rb+1
        lda #1
        sta rt_rb+2
        lda #0
        sta rt_rb+3
        jsr rt_fp_add
        lda rt_ra+0
        sta rt_sqry+0
        lda rt_ra+1
        sta rt_sqry+1
        lda rt_ra+2
        sta rt_sqry+2
        lda rt_ra+3
        sta rt_sqry+3
        lda #24
        sta rt_loop
rt_sqr_loop:
        lda rt_sqrx+0
        sta rt_ra+0
        lda rt_sqrx+1
        sta rt_ra+1
        lda rt_sqrx+2
        sta rt_ra+2
        lda rt_sqrx+3
        sta rt_ra+3
        lda rt_sqry+0
        sta rt_rb+0
        lda rt_sqry+1
        sta rt_rb+1
        lda rt_sqry+2
        sta rt_rb+2
        lda rt_sqry+3
        sta rt_rb+3
        jsr rt_fp_div
        lda rt_sqry+0
        sta rt_rb+0
        lda rt_sqry+1
        sta rt_rb+1
        lda rt_sqry+2
        sta rt_rb+2
        lda rt_sqry+3
        sta rt_rb+3
        jsr rt_fp_add
        lsr rt_ra+3
        ror rt_ra+2
        ror rt_ra+1
        ror rt_ra+0
        lda rt_ra+0
        sta rt_sqry+0
        lda rt_ra+1
        sta rt_sqry+1
        lda rt_ra+2
        sta rt_sqry+2
        lda rt_ra+3
        sta rt_sqry+3
        dec rt_loop
        bne rt_sqr_loop
        lda rt_sqry+0
        sta rt_ra+0
        lda rt_sqry+1
        sta rt_ra+1
        lda rt_sqry+2
        sta rt_ra+2
        lda rt_sqry+3
        sta rt_ra+3
        rts

; rt_rnd: ra = pseudo random fraction in [0,1).
;
; The 16 bit LFSR is clocked eight times per call: one shift per call would
; leave the top bits almost unchanged, so successive values (and therefore
; consecutive PLOT calls) would visibly drift along a line.
rt_rnd:
        ldx #8
rt_rnd_step:
        lda rt_rnd_seed+0
        lsr rt_rnd_seed+1
        ror rt_rnd_seed+0
        lsr a
        bcc rt_rnd_next
        lda rt_rnd_seed+1
        eor #$B4
        sta rt_rnd_seed+1
rt_rnd_next:
        dex
        bne rt_rnd_step
        lda rt_rnd_seed+0
        sta rt_ra+0
        lda rt_rnd_seed+1
        sta rt_ra+1
        lda #0
        sta rt_ra+2
        sta rt_ra+3
        rts

; rt_fp_val / rt_fp_str used by VAL() and STR$()
rt_str_to_num:
        lda #0
        sta rt_neg
        sta rt_ia
        sta rt_ia+1
        sta rt_fracn
        sta rt_fracv
        sta rt_fracv+1
        jsr rt_fix_sa
        lda rt_sa
        sta rt_src
        lda rt_sa+1
        sta rt_src+1
        ldy #0
rt_val_skip:
        lda (rt_src),y
        cmp #32
        bne rt_val_sign
        iny
        jmp rt_val_skip
rt_val_sign:
        cmp #'-'
        bne rt_val_plus
        lda #1
        sta rt_neg
        iny
        jmp rt_val_int
rt_val_plus:
        cmp #'+'
        bne rt_val_int
        iny
rt_val_int:
        lda (rt_src),y
        cmp #'0'
        bcc rt_val_dot
        cmp #'9'+1
        bcs rt_val_dot
        sec
        sbc #'0'
        sta rt_digit
        jsr rt_val_mul10_int
        clc
        lda rt_ia
        adc rt_digit
        sta rt_ia
        lda rt_ia+1
        adc #0
        sta rt_ia+1
        iny
        jmp rt_val_int
rt_val_dot:
        lda (rt_src),y
        cmp #'.'
        bne rt_val_finish
        iny
rt_val_frac:
        lda (rt_src),y
        cmp #'0'
        bcc rt_val_finish
        cmp #'9'+1
        bcs rt_val_finish
        lda rt_fracn
        cmp #4
        bcs rt_val_frac_next
        sec
        lda (rt_src),y
        sbc #'0'
        sta rt_digit
        jsr rt_val_mul10_frac
        clc
        lda rt_fracv
        adc rt_digit
        sta rt_fracv
        lda rt_fracv+1
        adc #0
        sta rt_fracv+1
        inc rt_fracn
rt_val_frac_next:
        iny
        jmp rt_val_frac
rt_val_finish:
        jsr rt_int_to_fp
        lda rt_neg
        beq rt_val_frac_add
        jsr rt_neg_ra
rt_val_frac_add:
        lda rt_fracn
        beq rt_val_done
        lda rt_ra+0
        sta rt_pma+0
        lda rt_ra+1
        sta rt_pma+1
        lda rt_ra+2
        sta rt_pma+2
        lda rt_ra+3
        sta rt_pma+3
        lda #4
        sec
        sbc rt_fracn
        asl a
        tay
        lda rt_pow10,y
        sta rt_ia
        lda rt_pow10+1,y
        sta rt_ia+1
        jsr rt_int_to_fp
        lda rt_ra+0
        sta rt_rb+0
        lda rt_ra+1
        sta rt_rb+1
        lda rt_ra+2
        sta rt_rb+2
        lda rt_ra+3
        sta rt_rb+3
        lda rt_fracv
        sta rt_ia
        lda rt_fracv+1
        sta rt_ia+1
        jsr rt_int_to_fp
        jsr rt_fp_div
        lda rt_neg
        beq rt_val_add_frac
        jsr rt_neg_ra
rt_val_add_frac:
        lda rt_pma+0
        sta rt_rb+0
        lda rt_pma+1
        sta rt_rb+1
        lda rt_pma+2
        sta rt_rb+2
        lda rt_pma+3
        sta rt_rb+3
        jsr rt_fp_add
rt_val_done:
        rts

rt_val_mul10_int:
        lda rt_ia
        sta rt_tmp
        lda rt_ia+1
        sta rt_tmp+1
        asl rt_ia
        rol rt_ia+1
        lda rt_ia
        sta rt_ia2
        lda rt_ia+1
        sta rt_ia2+1
        asl rt_ia
        rol rt_ia+1
        asl rt_ia
        rol rt_ia+1
        clc
        lda rt_ia
        adc rt_ia2
        sta rt_ia
        lda rt_ia+1
        adc rt_ia2+1
        sta rt_ia+1
        rts

rt_val_mul10_frac:
        lda rt_fracv
        sta rt_tmp
        lda rt_fracv+1
        sta rt_tmp+1
        asl rt_fracv
        rol rt_fracv+1
        lda rt_fracv
        sta rt_ia2
        lda rt_fracv+1
        sta rt_ia2+1
        asl rt_fracv
        rol rt_fracv+1
        asl rt_fracv
        rol rt_fracv+1
        clc
        lda rt_fracv
        adc rt_ia2
        sta rt_fracv
        lda rt_fracv+1
        adc rt_ia2+1
        sta rt_fracv+1
        rts

; ---------------------------------------------------------------------------
; Number formatting
; ---------------------------------------------------------------------------

; rt_fmt_num: ra -> NUL terminated text at rt_num_buf, pointer in rt_sa.
rt_fmt_num:
        lda #<rt_num_buf
        sta rt_bufp
        lda #>rt_num_buf
        sta rt_bufp+1
        lda rt_ra+0
        ora rt_ra+1
        ora rt_ra+2
        ora rt_ra+3
        bne rt_fmt_nonzero
        lda #'0'
        jsr rt_buf_putc
        jmp rt_fmt_end
rt_fmt_nonzero:
        lda rt_ra+3
        bpl rt_fmt_positive
        lda #'-'
        jsr rt_buf_putc
        jsr rt_neg_ra
rt_fmt_positive:
        lda #0
        sta rt_leading
        lda rt_ra+2
        sta rt_ia+0
        lda rt_ra+3
        sta rt_ia+1
        lda rt_ia+0
        ora rt_ia+1
        beq rt_fmt_fraction
        jsr rt_fmt_int
rt_fmt_fraction:
        lda rt_ra+0
        ora rt_ra+1
        beq rt_fmt_end
        lda #'.'
        jsr rt_buf_putc
        jsr rt_fmt_frac
rt_fmt_end:
        ldy #0
        lda #0
        sta (rt_bufp),y
        lda #<rt_num_buf
        sta rt_sa
        lda #>rt_num_buf
        sta rt_sa+1
        rts

; append A to the number buffer
rt_buf_putc:
        ldy #0
        sta (rt_bufp),y
        inc rt_bufp
        bne rt_buf_putc_done
        inc rt_bufp+1
rt_buf_putc_done:
        rts

; print the integer part in rt_ia, suppressing leading zeros.  Integer parts
; below 256, which is most loop counters, scores and line numbers, take the
; byte-wide path: the same repeated subtraction, but 8 bit and so about half
; the cost of the 16 bit one.
rt_fmt_int:
        lda rt_ia+1
        beq rt_fmt_int8
        ldx #0
rt_fmt_digit_loop:
        lda rt_pow10,x
        sta rt_tmp2
        lda rt_pow10+1,x
        sta rt_tmp2+1
        lda #0
        sta rt_digit
rt_fmt_sub_loop:
        lda rt_ia+1
        cmp rt_tmp2+1
        bcc rt_fmt_digit_done
        bne rt_fmt_do_sub
        lda rt_ia+0
        cmp rt_tmp2
        bcc rt_fmt_digit_done
rt_fmt_do_sub:
        sec
        lda rt_ia+0
        sbc rt_tmp2
        sta rt_ia+0
        lda rt_ia+1
        sbc rt_tmp2+1
        sta rt_ia+1
        inc rt_digit
        jmp rt_fmt_sub_loop
rt_fmt_digit_done:
        lda rt_digit
        bne rt_fmt_show_digit
        lda rt_leading
        beq rt_fmt_next_digit
rt_fmt_show_digit:
        lda rt_digit
        ora #$30
        jsr rt_buf_putc
        lda #1
        sta rt_leading
rt_fmt_next_digit:
        inx
        inx
        cpx #10
        bne rt_fmt_digit_loop
        lda rt_leading
        bne rt_fmt_int_done
        lda #'0'
        jsr rt_buf_putc
rt_fmt_int_done:
        rts

; rt_fmt_int8: the integer part of a value below 256, in rt_ia.
rt_fmt_int8:
        ldx #0
rt_fmt_int8_loop:
        lda rt_pow8,x
        sta rt_tmp2
        lda #0
        sta rt_digit
rt_fmt_int8_sub:
        lda rt_ia
        cmp rt_tmp2
        bcc rt_fmt_int8_done
        sbc rt_tmp2
        sta rt_ia
        inc rt_digit
        jmp rt_fmt_int8_sub
rt_fmt_int8_done:
        lda rt_digit
        bne rt_fmt_int8_show
        lda rt_leading
        beq rt_fmt_int8_next
rt_fmt_int8_show:
        lda rt_digit
        ora #$30
        jsr rt_buf_putc
        lda #1
        sta rt_leading
rt_fmt_int8_next:
        inx
        cpx #3
        bne rt_fmt_int8_loop
        lda rt_leading
        bne rt_fmt_int8_exit
        lda #'0'
        jsr rt_buf_putc
rt_fmt_int8_exit:
        rts

; print up to four fraction digits, trimming trailing zeros
rt_fmt_frac:
        lda #4
        sta rt_fracdigits
rt_fmt_frac_loop:
        lda rt_ra+0
        asl a
        sta rt_m10+0
        lda rt_ra+1
        rol a
        sta rt_m10+1
        lda #0
        rol a
        sta rt_m10+2
        lda rt_m10+0
        sta rt_m8+0
        lda rt_m10+1
        sta rt_m8+1
        lda rt_m10+2
        sta rt_m8+2
        asl rt_m8+0
        rol rt_m8+1
        rol rt_m8+2
        asl rt_m8+0
        rol rt_m8+1
        rol rt_m8+2
        clc
        lda rt_m8+0
        adc rt_m10+0
        sta rt_m8+0
        lda rt_m8+1
        adc rt_m10+1
        sta rt_m8+1
        lda rt_m8+2
        adc rt_m10+2
        sta rt_m8+2
        lda rt_m8+2
        clc
        adc #'0'
        jsr rt_buf_putc
        lda rt_m8+0
        sta rt_ra+0
        lda rt_m8+1
        sta rt_ra+1
        dec rt_fracdigits
        bne rt_fmt_frac_loop
rt_fmt_trim:
        lda rt_bufp
        sec
        sbc #1
        sta rt_tmp
        lda rt_bufp+1
        sbc #0
        sta rt_tmp+1
        ldy #0
        lda (rt_tmp),y
        cmp #'0'
        bne rt_fmt_trim_dot
        lda rt_tmp
        sta rt_bufp
        lda rt_tmp+1
        sta rt_bufp+1
        jmp rt_fmt_trim
rt_fmt_trim_dot:
        cmp #'.'
        bne rt_fmt_trim_done
        lda rt_tmp
        sta rt_bufp
        lda rt_tmp+1
        sta rt_bufp+1
rt_fmt_trim_done:
        rts

; rt_print_num: print ra in BASIC style (leading and trailing space).
rt_print_num:
        jsr rt_fmt_num
        lda rt_num_buf
        cmp #'-'
        beq rt_print_num_go
        lda #32
        jsr rt_putc
rt_print_num_go:
        jsr rt_print_str
        lda #32
        jsr rt_putc
        rts

; ---------------------------------------------------------------------------
; Strings.  rt_sa and rt_sb hold pointers; 0 means the empty string.
; ---------------------------------------------------------------------------

; rt_copy2 / rt_copy4: copy two or four bytes between the address pair in
; rt_pair_table at entry X.  An inline copy costs twelve or thirteen bytes at
; every site; the indexed call costs five, and most sites repeat a handful of
; pairs.
rt_copy2:
        jsr rt_pair_src
        ldy #1
rt_copy2_loop:
        lda (rt_tmp),y
        sta (rt_dst),y
        dey
        bpl rt_copy2_loop
        rts

rt_copy4:
        jsr rt_pair_src
        ldy #3
rt_copy4_loop:
        lda (rt_tmp),y
        sta (rt_dst),y
        dey
        bpl rt_copy4_loop
        rts

; rt_pair_src: X = entry, leaves that entry's source in rt_tmp and its
; destination in rt_dst.  The table is four parallel byte arrays, so the entry
; number indexes all four of them as it stands.
rt_pair_src:
        lda rt_pair_table,x
        sta rt_tmp
        lda rt_pair_srchi,x
        sta rt_tmp+1
        lda rt_pair_dst,x
        sta rt_dst
        lda rt_pair_dsthi,x
        sta rt_dst+1
        rts
; rt_fp_zero / rt_fp_one: the two constants nearly every expression wants.
rt_fp_zero:
        lda #0
        sta rt_ra
        sta rt_ra+1
        sta rt_ra+2
        sta rt_ra+3
        rts

rt_fp_one:
        jsr rt_fp_zero
        lda #$01
        sta rt_ra+2
        rts

; rt_const_ra: entry X of rt_pair_table holds four constant bytes, low byte
; first, and they become rt_ra.
rt_const_ra:
        lda rt_pair_table,x
        sta rt_ra
        lda rt_pair_srchi,x
        sta rt_ra+1
        lda rt_pair_dst,x
        sta rt_ra+2
        lda rt_pair_dsthi,x
        sta rt_ra+3
        rts


rt_alloc:
        ; X = number of characters (without terminator)
        lda rt_heap
        sta rt_dst
        lda rt_heap+1
        sta rt_dst+1
        txa
        clc
        adc rt_heap
        sta rt_heap
        bcc rt_alloc_nc
        inc rt_heap+1
rt_alloc_nc:
        lda rt_heap
        clc
        adc #1
        sta rt_heap
        bcc rt_alloc_nc2
        inc rt_heap+1
rt_alloc_nc2:
        lda rt_heap+1
        cmp rt_heap_hi
        bcc rt_alloc_ok
        jmp rt_err_os
rt_alloc_ok:
        txa
        clc
        adc rt_dst
        sta rt_ptr
        lda rt_dst+1
        adc #0
        sta rt_ptr+1
        ldy #0
        lda #0
        sta (rt_ptr),y
        rts

; rt_fix_sa: replace a null rt_sa with the empty string.
rt_fix_sa:
        lda rt_sa
        ora rt_sa+1
        bne rt_fix_sa_done
        lda #<rt_empty_str
        sta rt_sa
        lda #>rt_empty_str
        sta rt_sa+1
rt_fix_sa_done:
        rts

rt_fix_sb:
        lda rt_sb
        ora rt_sb+1
        bne rt_fix_sb_done
        lda #<rt_empty_str
        sta rt_sb
        lda #>rt_empty_str
        sta rt_sb+1
rt_fix_sb_done:
        rts

; rt_strlen_sa: Y = length of rt_sa.
rt_strlen_sa:
        jsr rt_fix_sa
        lda rt_sa
        sta rt_src
        lda rt_sa+1
        sta rt_src+1
        ldy #0
rt_strlen_loop:
        lda (rt_src),y
        beq rt_strlen_done
        iny
        bne rt_strlen_loop
rt_strlen_done:
        rts

; rt_strlen16_sa: rt_ia = length of rt_sa, 16 bit, so LEN is right for
; strings longer than 255 bytes.
rt_strlen16_sa:
        jsr rt_fix_sa
        lda #0
        sta rt_ia
        sta rt_ia+1
        lda rt_sa
        sta rt_src
        lda rt_sa+1
        sta rt_src+1
rt_strlen16_loop:
        ldy #0
        lda (rt_src),y
        beq rt_strlen16_done
        inc rt_src
        bne rt_strlen16_nc
        inc rt_src+1
rt_strlen16_nc:
        inc rt_ia
        bne rt_strlen16_loop
        inc rt_ia+1
        jmp rt_strlen16_loop
rt_strlen16_done:
        rts

; rt_strlen_sb: Y = length of rt_sb.
rt_strlen_sb:
        jsr rt_fix_sb
        lda rt_sb
        sta rt_src
        lda rt_sb+1
        sta rt_src+1
        ldy #0
rt_strlen_sb_loop:
        lda (rt_src),y
        beq rt_strlen_sb_done
        iny
        bne rt_strlen_sb_loop
rt_strlen_sb_done:
        rts

; rt_concat: rt_sa = rt_sb + rt_sa
rt_concat:
        jsr rt_fix_sa
        jsr rt_fix_sb
        jsr rt_strlen_sb
        sty rt_len1
        jsr rt_strlen_sa
        sty rt_len2
        tya
        clc
        adc rt_len1
        bcs rt_concat_long
        sta rt_len3
        cmp #200
        bcs rt_concat_long
        ldx rt_len3
        jsr rt_alloc
        lda rt_dst
        sta rt_tmp2
        lda rt_dst+1
        sta rt_tmp2+1
        lda rt_sb
        sta rt_src
        lda rt_sb+1
        sta rt_src+1
        ldy #0
rt_concat_copy1:
        cpy rt_len1
        beq rt_concat_copy2_start
        lda (rt_src),y
        sta (rt_dst),y
        iny
        jmp rt_concat_copy1
rt_concat_copy2_start:
        lda rt_dst
        clc
        adc rt_len1
        sta rt_dst
        lda rt_dst+1
        adc #0
        sta rt_dst+1
        lda rt_sa
        sta rt_src
        lda rt_sa+1
        sta rt_src+1
        ldy #0
rt_concat_copy2:
        cpy rt_len2
        beq rt_concat_done
        lda (rt_src),y
        sta (rt_dst),y
        iny
        jmp rt_concat_copy2
rt_concat_done:
        lda rt_tmp2
        sta rt_sa
        lda rt_tmp2+1
        sta rt_sa+1
        rts
rt_concat_long:
        jmp rt_err_ls

; rt_str_cmp: compare rt_sa with rt_sb -> A = 0/1/2
rt_str_cmp:
        jsr rt_fix_sa
        jsr rt_fix_sb
        lda rt_sa
        sta rt_src
        lda rt_sa+1
        sta rt_src+1
        lda rt_sb
        sta rt_ptr
        lda rt_sb+1
        sta rt_ptr+1
        ldy #0
rt_cmp_str_loop:
        lda (rt_src),y
        sta rt_tmp2
        lda (rt_ptr),y
        sta rt_tmp2+1
        lda rt_tmp2
        cmp rt_tmp2+1
        bcc rt_cmp_str_less
        bne rt_cmp_str_greater
        lda rt_tmp2
        beq rt_cmp_str_equal
        iny
        bne rt_cmp_str_loop
rt_cmp_str_equal:
        lda #1
        rts
rt_cmp_str_less:
        lda #0
        rts
rt_cmp_str_greater:
        lda #2
        rts

; rt_str_chr: ra -> one character string in rt_sa
rt_str_chr:
        jsr rt_fp_to_int
        ldx #1
        jsr rt_alloc
        ldy #0
        lda rt_ia
        sta (rt_dst),y
        lda rt_dst
        sta rt_sa
        lda rt_dst+1
        sta rt_sa+1
        rts

; The slicing routines measure their argument with rt_strlen16_sa and clamp
; in 16 bits, so they work on strings longer than 255 bytes.  The result is
; still limited to 255 bytes by rt_alloc (X is one byte), so a longer request
; is clamped rather than refused.

; rt_str_left: rt_sa = left(rt_sa, rt_ia)
rt_str_left:
        lda rt_ia
        sta rt_tmp
        lda rt_ia+1
        sta rt_tmp+1
        jsr rt_strlen16_sa
        lda rt_tmp+1
        cmp rt_ia+1
        bcc rt_left_have
        bne rt_left_all
        lda rt_tmp
        cmp rt_ia
        bcc rt_left_have
rt_left_all:
        lda rt_ia
        sta rt_tmp
        lda rt_ia+1
        sta rt_tmp+1
rt_left_have:
        lda rt_tmp+1
        beq rt_left_alloc
        lda #$FF
        sta rt_tmp
        lda #0
        sta rt_tmp+1
rt_left_alloc:
        ldx rt_tmp
        jsr rt_alloc
        lda rt_sa
        sta rt_src
        lda rt_sa+1
        sta rt_src+1
        ldy #0
rt_left_loop:
        cpy rt_tmp
        beq rt_left_done
        lda (rt_src),y
        sta (rt_dst),y
        iny
        jmp rt_left_loop
rt_left_done:
        lda rt_dst
        sta rt_sa
        lda rt_dst+1
        sta rt_sa+1
        rts

; rt_str_right: rt_sa = right(rt_sa, rt_ia)
rt_str_right:
        lda rt_ia
        sta rt_tmp
        lda rt_ia+1
        sta rt_tmp+1
        jsr rt_strlen16_sa
        lda rt_tmp+1
        cmp rt_ia+1
        bcc rt_right_have
        bne rt_right_all
        lda rt_tmp
        cmp rt_ia
        bcc rt_right_have
rt_right_all:
        lda rt_ia
        sta rt_tmp
        lda rt_ia+1
        sta rt_tmp+1
rt_right_have:
        lda rt_tmp+1
        beq rt_right_alloc
        lda #$FF
        sta rt_tmp
        lda #0
        sta rt_tmp+1
rt_right_alloc:
        lda rt_ia
        sec
        sbc rt_tmp
        sta rt_ia2
        lda rt_ia+1
        sbc rt_tmp+1
        sta rt_ia2+1
        ldx rt_tmp
        jsr rt_alloc
        lda rt_sa
        clc
        adc rt_ia2
        sta rt_src
        lda rt_sa+1
        adc rt_ia2+1
        sta rt_src+1
        ldy #0
rt_right_loop:
        cpy rt_tmp
        beq rt_right_done
        lda (rt_src),y
        sta (rt_dst),y
        iny
        jmp rt_right_loop
rt_right_done:
        lda rt_dst
        sta rt_sa
        lda rt_dst+1
        sta rt_sa+1
        rts

; rt_str_mid: rt_sa = mid(rt_sa, rt_ia, rt_ia2)
rt_str_mid:
        lda rt_ia
        sta rt_tmp
        lda rt_ia+1
        sta rt_tmp+1
        lda rt_ia2
        sta rt_tmp2
        lda rt_ia2+1
        sta rt_tmp2+1
        jsr rt_strlen16_sa
        lda rt_tmp
        ora rt_tmp+1
        beq rt_mid_empty
        lda rt_tmp+1
        cmp rt_ia+1
        bcc rt_mid_start_ok
        bne rt_mid_empty
        lda rt_tmp
        cmp rt_ia
        bcc rt_mid_start_ok
        beq rt_mid_start_ok
        jmp rt_mid_empty
rt_mid_start_ok:
        lda rt_ia
        sec
        sbc rt_tmp
        sta rt_ia2
        lda rt_ia+1
        sbc rt_tmp+1
        sta rt_ia2+1
        inc rt_ia2
        bne rt_mid_rem_ok
        inc rt_ia2+1
rt_mid_rem_ok:
        lda rt_tmp2
        and rt_tmp2+1
        cmp #$FF
        beq rt_mid_clamp
        lda rt_tmp2+1
        cmp rt_ia2+1
        bcc rt_mid_use_count
        bne rt_mid_clamp
        lda rt_tmp2
        cmp rt_ia2
        bcs rt_mid_clamp
rt_mid_use_count:
        lda rt_tmp2
        sta rt_ia2
        lda rt_tmp2+1
        sta rt_ia2+1
rt_mid_clamp:
        lda rt_ia2+1
        beq rt_mid_alloc
        lda #$FF
        sta rt_ia2
        lda #0
        sta rt_ia2+1
rt_mid_alloc:
        ldx rt_ia2
        jsr rt_alloc
        lda rt_sa
        clc
        adc rt_tmp
        sta rt_src
        lda rt_sa+1
        adc rt_tmp+1
        sta rt_src+1
        lda rt_src
        sec
        sbc #1
        sta rt_src
        lda rt_src+1
        sbc #0
        sta rt_src+1
        ldy #0
rt_mid_loop:
        cpy rt_ia2
        beq rt_mid_done
        lda (rt_src),y
        sta (rt_dst),y
        iny
        jmp rt_mid_loop
rt_mid_done:
        lda rt_dst
        sta rt_sa
        lda rt_dst+1
        sta rt_sa+1
        rts
rt_mid_empty:
        lda #<rt_empty_str
        sta rt_sa
        lda #>rt_empty_str
        sta rt_sa+1
        rts

; rt_str_asc: ra = first character code of rt_sa
rt_str_asc:
        jsr rt_fix_sa
        lda rt_sa
        sta rt_src
        lda rt_sa+1
        sta rt_src+1
        ldy #0
        lda (rt_src),y
        sta rt_ia
        lda #0
        sta rt_ia+1
        jsr rt_int_to_fp
        rts

; rt_str_len: ra = length of rt_sa
rt_str_len:
        jsr rt_strlen16_sa
        jsr rt_int_to_fp
        rts

; rt_str_val: ra = numeric value of rt_sa
rt_str_val:
        jsr rt_str_to_num
        rts

; rt_str_str: rt_sa = STR$(ra)
rt_str_str:
        jsr rt_fmt_num
        rts

; rt_str_hex: rt_sa = HEX$(ra), four upper case digits.
rt_str_hex:
        jsr rt_fp_to_int
        ldx #4
        jsr rt_alloc
        lda rt_dst
        sta rt_sa
        lda rt_dst+1
        sta rt_sa+1
        ldy #0
        lda rt_ia+1
        jsr rt_hex_byte
        lda rt_ia
        jsr rt_hex_byte
        rts

; rt_hex_byte: write A as two hex digits at (rt_dst),y and advance y.
rt_hex_byte:
        pha
        lsr a
        lsr a
        lsr a
        lsr a
        jsr rt_hex_digit
        pla
        and #$0F
rt_hex_digit:
        cmp #10
        bcc rt_hex_add
        clc
        adc #7
rt_hex_add:
        clc
        adc #48
        sta (rt_dst),y
        iny
        rts

; ---------------------------------------------------------------------------
; PEEK / POKE
; ---------------------------------------------------------------------------
rt_peek:
        jsr rt_fp_to_int
        lda rt_ia
        sta rt_ptr
        lda rt_ia+1
        sta rt_ptr+1
        ldy #0
        lda (rt_ptr),y
        sta rt_ia
        lda #0
        sta rt_ia+1
        jsr rt_int_to_fp
        rts

rt_poke:
        lda rt_ia
        sta rt_ptr
        lda rt_ia+1
        sta rt_ptr+1
        lda rt_ia2
        sta rt_tmp2
        lda #0
        sta rt_tmp2+1
        ldy #0
        lda rt_tmp2
        sta (rt_ptr),y
        rts

; rt_deek: read two bytes, low first, and return them as a number.  A value
; above 32767 reads back negative, like the 16 bit integer conversion DEEK
; shares with AND/OR.
rt_deek:
        jsr rt_fp_to_int
        lda rt_ia
        sta rt_ptr
        lda rt_ia+1
        sta rt_ptr+1
        ldy #0
        lda (rt_ptr),y
        sta rt_ia
        iny
        lda (rt_ptr),y
        sta rt_ia+1
        jsr rt_int_to_fp
        rts

; rt_doke: write rt_ia2 to the address in rt_ia, low byte first.
rt_doke:
        lda rt_ia
        sta rt_ptr
        lda rt_ia+1
        sta rt_ptr+1
        ldy #0
        lda rt_ia2
        sta (rt_ptr),y
        iny
        lda rt_ia2+1
        sta (rt_ptr),y
        rts

; ---------------------------------------------------------------------------
; FOR / NEXT stack.  Entry layout: var(2) limit(4) step(4) body(2)
; ---------------------------------------------------------------------------

; rt_for_push: entry described by rt_for_var, rt_rb (limit), rt_ra (step),
; rt_for_body.
rt_for_push:
        lda rt_for_sp
        clc
        adc #12
        cmp #(16*12)
        bcs rt_for_full
        sta rt_for_sp
        lda #<rt_for_stack
        clc
        adc rt_for_sp
        sta rt_src
        lda #>rt_for_stack
        adc #0
        sta rt_src+1
        lda rt_src
        sec
        sbc #12
        sta rt_src
        lda rt_src+1
        sbc #0
        sta rt_src+1
        ldy #0
        lda rt_for_var
        sta (rt_src),y
        iny
        lda rt_for_var+1
        sta (rt_src),y
        iny
        lda rt_rb+0
        sta (rt_src),y
        iny
        lda rt_rb+1
        sta (rt_src),y
        iny
        lda rt_rb+2
        sta (rt_src),y
        iny
        lda rt_rb+3
        sta (rt_src),y
        iny
        lda rt_ra+0
        sta (rt_src),y
        iny
        lda rt_ra+1
        sta (rt_src),y
        iny
        lda rt_ra+2
        sta (rt_src),y
        iny
        lda rt_ra+3
        sta (rt_src),y
        iny
        lda rt_for_body
        sta (rt_src),y
        iny
        lda rt_for_body+1
        sta (rt_src),y
        rts
rt_for_full:
        jmp rt_err_os

; rt_for_entry: rt_src = address of the top FOR entry, Y = 0
rt_for_entry:
        lda rt_for_sp
        cmp #12
        bcs rt_for_entry_ok
        jmp rt_err_nf
rt_for_entry_ok:
        sec
        sbc #12
        sta rt_tmp
        lda #<rt_for_stack
        clc
        adc rt_tmp
        sta rt_src
        lda #>rt_for_stack
        adc #0
        sta rt_src+1
        rts

; rt_for_pop: discard the top FOR entry.
rt_for_pop:
        lda rt_for_sp
        sec
        sbc #12
        sta rt_for_sp
        rts

; load the loop variable pointed to by the entry into ra
rt_for_load_var:
        ldy #0
        lda (rt_src),y
        sta rt_tmp2
        iny
        lda (rt_src),y
        sta rt_tmp2+1
        ldy #0
        lda (rt_tmp2),y
        sta rt_ra+0
        iny
        lda (rt_tmp2),y
        sta rt_ra+1
        iny
        lda (rt_tmp2),y
        sta rt_ra+2
        iny
        lda (rt_tmp2),y
        sta rt_ra+3
        rts

rt_for_store_var:
        ldy #0
        lda (rt_src),y
        sta rt_tmp2
        iny
        lda (rt_src),y
        sta rt_tmp2+1
        ldy #0
        lda rt_ra+0
        sta (rt_tmp2),y
        iny
        lda rt_ra+1
        sta (rt_tmp2),y
        iny
        lda rt_ra+2
        sta (rt_tmp2),y
        iny
        lda rt_ra+3
        sta (rt_tmp2),y
        rts

; rt_for_check: A = 0 to continue, 1 when the loop is finished.
rt_for_check:
        jsr rt_for_entry
        jsr rt_for_load_var
        ldy #2
        lda (rt_src),y
        sta rt_rb+0
        iny
        lda (rt_src),y
        sta rt_rb+1
        iny
        lda (rt_src),y
        sta rt_rb+2
        iny
        lda (rt_src),y
        sta rt_rb+3
        jsr rt_fp_cmp
        sta rt_looptmp
        ldy #9
        lda (rt_src),y
        bmi rt_for_check_neg
        lda rt_looptmp
        cmp #2
        beq rt_for_check_done
        lda #0
        rts
rt_for_check_neg:
        lda rt_looptmp
        cmp #0
        beq rt_for_check_done
        lda #0
        rts
rt_for_check_done:
        lda #1
        rts

; rt_for_test: called once by FOR.  A = 0 finished, 1 run the body.
rt_for_test:
        jsr rt_for_check
        cmp #0
        bne rt_for_test_done
        lda #0
        rts
rt_for_test_done:
        jsr rt_for_pop
        lda #1
        rts

; rt_for_next: called by NEXT.  Jumps back to the body, or returns when done.
rt_for_next:
        jsr rt_for_entry
        jsr rt_for_load_var
        ldy #6
        lda (rt_src),y
        sta rt_rb+0
        iny
        lda (rt_src),y
        sta rt_rb+1
        iny
        lda (rt_src),y
        sta rt_rb+2
        iny
        lda (rt_src),y
        sta rt_rb+3
        jsr rt_fp_add
        jsr rt_for_store_var
        jsr rt_for_check
        cmp #0
        bne rt_for_next_done
        ldy #10
        lda (rt_src),y
        sta rt_ptr
        iny
        lda (rt_src),y
        sta rt_ptr+1
        jmp (rt_ptr)
rt_for_next_done:
        jsr rt_for_pop
        rts

; ---------------------------------------------------------------------------
; GOSUB / RETURN
; ---------------------------------------------------------------------------
rt_gosub_push:
        ldy rt_gosub_sp
        sta rt_gosub_stack,y
        iny
        txa
        sta rt_gosub_stack,y
        iny
        cpy #126
        bcs rt_gosub_full
        sty rt_gosub_sp
        rts
rt_gosub_full:
        jmp rt_err_os

rt_return:
        ldy rt_gosub_sp
        beq rt_return_err
        dey
        lda rt_gosub_stack,y
        sta rt_ptr+1
        dey
        lda rt_gosub_stack,y
        sta rt_ptr
        sty rt_gosub_sp
        jmp (rt_ptr)
rt_return_err:
        jmp rt_err_rg

; ---------------------------------------------------------------------------
; DATA / READ / RESTORE
; ---------------------------------------------------------------------------
rt_read_num:
        ldy #0
        lda (rt_data_ptr),y
        cmp #0
        beq rt_read_num_ok
        cmp #2
        beq rt_read_od
        jmp rt_err_fc
rt_read_num_ok:
        ldy #1
        lda (rt_data_ptr),y
        sta rt_ra+0
        iny
        lda (rt_data_ptr),y
        sta rt_ra+1
        iny
        lda (rt_data_ptr),y
        sta rt_ra+2
        iny
        lda (rt_data_ptr),y
        sta rt_ra+3
        lda #5
        jmp rt_data_advance

rt_read_str:
        ldy #0
        lda (rt_data_ptr),y
        cmp #1
        beq rt_read_str_ok
        cmp #2
        beq rt_read_od
        jmp rt_err_fc
rt_read_str_ok:
        ldy #1
        lda (rt_data_ptr),y
        sta rt_sa
        iny
        lda (rt_data_ptr),y
        sta rt_sa+1
        lda #3
        jmp rt_data_advance

rt_data_advance:
        clc
        adc rt_data_ptr
        sta rt_data_ptr
        bcc rt_data_adv_done
        inc rt_data_ptr+1
rt_data_adv_done:
        rts
rt_read_od:
        jmp rt_err_od

; rt_restore_line: rt_ia holds the line number.
rt_restore_line:
        lda rt_data_lines_ptr
        sta rt_ptr
        lda rt_data_lines_ptr+1
        sta rt_ptr+1
rt_restore_scan:
        ldy #0
        lda (rt_ptr),y
        cmp #$FF
        bne rt_restore_check
        iny
        lda (rt_ptr),y
        cmp #$FF
        beq rt_restore_none
        dey
rt_restore_check:
        iny
        lda (rt_ptr),y
        cmp rt_ia+1
        bne rt_restore_next
        dey
        lda (rt_ptr),y
        cmp rt_ia
        bne rt_restore_next
        ldy #2
        lda (rt_ptr),y
        sta rt_data_ptr
        iny
        lda (rt_ptr),y
        sta rt_data_ptr+1
        rts
rt_restore_next:
        clc
        lda rt_ptr
        adc #4
        sta rt_ptr
        bcc rt_restore_scan
        inc rt_ptr+1
        jmp rt_restore_scan
rt_restore_none:
        rts

; ---------------------------------------------------------------------------
; Logical / bitwise helpers (BASIC AND, OR, NOT work on integers)
; ---------------------------------------------------------------------------
rt_truthy:
        lda rt_ra+0
        ora rt_ra+1
        ora rt_ra+2
        ora rt_ra+3
        beq rt_truthy_false
        lda #1
        rts
rt_truthy_false:
        lda #0
        rts

; rt_set_bool: A = 0/1 -> ra = 0.0/1.0
rt_set_bool:
        pha
        lda #0
        sta rt_ra+0
        sta rt_ra+1
        sta rt_ra+3
        pla
        sta rt_ra+2
        rts

rt_and:
        lda rt_ia+0
        and rt_ia2+0
        sta rt_ia+0
        lda rt_ia+1
        and rt_ia2+1
        sta rt_ia+1
        rts

rt_or:
        lda rt_ia+0
        ora rt_ia2+0
        sta rt_ia+0
        lda rt_ia+1
        ora rt_ia2+1
        sta rt_ia+1
        rts

rt_not:
        lda rt_ia+0
        eor #$FF
        sta rt_ia+0
        lda rt_ia+1
        eor #$FF
        sta rt_ia+1
        rts

; rt_mul16: ia = (ia * ia2) mod 65536
rt_mul16:
        lda #0
        sta rt_t2+0
        sta rt_t2+1
        ldx #16
rt_mul16_loop:
        lda rt_ia2+0
        and #1
        beq rt_mul16_skip
        clc
        lda rt_t2+0
        adc rt_ia+0
        sta rt_t2+0
        lda rt_t2+1
        adc rt_ia+1
        sta rt_t2+1
rt_mul16_skip:
        asl rt_ia+0
        rol rt_ia+1
        lsr rt_ia2+1
        ror rt_ia2+0
        dex
        bne rt_mul16_loop
        lda rt_t2+0
        sta rt_ia+0
        lda rt_t2+1
        sta rt_ia+1
        rts

; ---------------------------------------------------------------------------
; Sound
;
; The AY-3-8912 is written through VIA port A: a value goes to ORA2 and a
; $FF then $DD pulse on PCR latches it as a register number, while a $FD then
; $DD pulse writes data.  Register 7 bit 6 keeps the keyboard port (register
; 14) an output and bit 7 keeps the printer port an input.
;
; SOUND blocks for its duration: the compiled program runs with interrupts
; off, so there is no timer to stop the note, and the routine silences the
; channel itself before returning.
; ---------------------------------------------------------------------------

; rt_psg_select: A = register number.
rt_psg_select:
        sta $030F
        lda #$FF
        sta $030C
        lda #$DD
        sta $030C
        rts

; rt_psg_write: A = data for the selected register.
rt_psg_write:
        sta $030F
        lda #$FD
        sta $030C
        lda #$DD
        sta $030C
        rts

; rt_sound: rt_snd_ch = channel (3 = silence), rt_snd_per = period,
; rt_snd_dur = duration in 1/50 s ticks.
rt_sound:
        lda #$FF
        sta $0303
        lda rt_snd_ch
        cmp #3
        bcs rt_snd_silent
        asl a
        sta rt_snd_base
        jsr rt_psg_select
        lda rt_snd_per
        jsr rt_psg_write
        lda rt_snd_base
        clc
        adc #1
        jsr rt_psg_select
        lda rt_snd_per+1
        and #$0F
        jsr rt_psg_write
        lda #7
        jsr rt_psg_select
        lda #$7C
        jsr rt_psg_write
        ldx #8
rt_snd_mute:
        txa
        jsr rt_psg_select
        lda #0
        jsr rt_psg_write
        inx
        cpx #11
        bne rt_snd_mute
        lda rt_snd_base
        lsr a
        clc
        adc #8
        jsr rt_psg_select
        lda #12
        jsr rt_psg_write
        jsr rt_snd_wait
        lda rt_snd_base
        lsr a
        clc
        adc #8
        jsr rt_psg_select
        lda #0
        jsr rt_psg_write
        rts
rt_snd_silent:
        ldx #8
rt_snd_quiet:
        txa
        jsr rt_psg_select
        lda #0
        jsr rt_psg_write
        inx
        cpx #11
        bne rt_snd_quiet
        jsr rt_snd_wait
        rts

; rt_snd_wait: burn rt_snd_dur ticks of roughly 1/50 s.
rt_snd_wait:
        lda rt_snd_dur
        ora rt_snd_dur+1
        beq rt_snd_wait_done
rt_snd_wait_outer:
        ldy #0
        ldx #12
rt_snd_wait_inner:
        dey
        bne rt_snd_wait_inner
        dex
        bne rt_snd_wait_inner
        lda rt_snd_dur
        bne rt_snd_wait_low
        dec rt_snd_dur+1
rt_snd_wait_low:
        dec rt_snd_dur
        lda rt_snd_dur
        ora rt_snd_dur+1
        bne rt_snd_wait_outer
rt_snd_wait_done:
        rts

; rt_fx_zap .. rt_fx_explode: the ROM's four predefined sounds.  The ROM
; entry points program the AY registers and return, so one JSR starts the
; effect; the runtime then waits out its decay and mutes the channels, so a
; second effect statement does not cut the first one off.  $FA86 (shared by
; all four) only borrows $14/$15, which the runtime leaves alone.  The tick
; counts stand in for the manual's "WAIT 5" to "WAIT 8".
rt_fx_zap:
        jsr $FAE1
        ldx #2
        bne rt_fx_after
rt_fx_ping:
        jsr $FA9F
        ldx #6
        bne rt_fx_after
rt_fx_shoot:
        jsr $FAB5
        ldx #6
        bne rt_fx_after
rt_fx_explode:
        jsr $FACB
        ldx #8
rt_fx_after:
        stx rt_snd_dur
        lda #0
        sta rt_snd_dur+1
        jsr rt_snd_wait
        ldx #8
rt_fx_mute:
        txa
        jsr rt_psg_select
        lda #0
        jsr rt_psg_write
        inx
        cpx #11
        bne rt_fx_mute
        rts

; ---------------------------------------------------------------------------
; Keyboard
;
; The Oric keyboard is an 8x8 matrix.  VIA port B bits 0-2 select the row,
; the PSG's I/O port (register 14) selects the column (active low) and VIA
; port B bit 3 reads the selected key (1 = pressed).  The key map is indexed
; row*8 + column, columns 0-7 being PA0-PA7.  Nothing here needs interrupts,
; so it works with the ROM's keyboard handler switched off.
; ---------------------------------------------------------------------------

rt_via_pb   = $0300
rt_via_ddrb = $0302
rt_via_ddra = $0303
rt_via_pcr  = $030C
rt_via_ora2 = $030F

; rt_key_init: set up the ports and latch PSG register 14 (keyboard column).
rt_key_init:
        lda #$FF
        sta rt_via_ddra
        lda #$F7
        sta rt_via_ddrb
        lda #$0E
        sta rt_via_ora2
        lda #$FF
        sta rt_via_pcr
        lda #$DD
        sta rt_via_pcr
        rts

; rt_key_scan: scan the whole matrix.  Returns A = ASCII code of the first
; mapped key held down, or 0.  Shift is honoured (shift gives the lower case
; letters and the shifted symbols, as the Oric keyboard legend shows).
rt_key_scan:
        lda #$FF
        sta rt_kindex
        lda #0
        sta rt_kshift
        jsr rt_key_init
        ldx #0
rt_ks_row:
        stx rt_krow
        txa
        asl a
        asl a
        asl a
        sta rt_krow8
        lda rt_via_pb
        and #$F8
        sta rt_ktmp
        txa
        ora rt_ktmp
        sta rt_via_pb
        ldy #0
rt_ks_col:
        lda #$0E
        jsr rt_psg_select
        lda rt_key_masks,y
        jsr rt_psg_write
        nop
        nop
        nop
        lda rt_via_pb
        and #$08
        beq rt_ks_next
        cpx #3
        bne rt_ks_chk_rshift
        cpy #4
        bne rt_ks_mapped
        lda #1
        sta rt_kshift
        jmp rt_ks_next
rt_ks_chk_rshift:
        cpx #7
        bne rt_ks_mapped
        cpy #4
        bne rt_ks_mapped
        lda #1
        sta rt_kshift
        jmp rt_ks_next
rt_ks_mapped:
        lda rt_kindex
        cmp #$FF
        bne rt_ks_next
        tya
        ora rt_krow8
        sta rt_kindex
rt_ks_next:
        iny
        cpy #8
        bcc rt_ks_col
        ldx rt_krow
        inx
        cpx #8
        bcc rt_ks_row
        lda rt_via_pb
        and #$F8
        sta rt_via_pb
        lda rt_kindex
        cmp #$FF
        beq rt_ks_none
        tay
        lda rt_kshift
        beq rt_ks_plain
        lda rt_keymap_shift,y
        rts
rt_ks_plain:
        lda rt_keymap,y
        rts
rt_ks_none:
        lda #0
        rts

; rt_key_masks: column select masks for PSG port A, column 0 first.
rt_key_masks:
        .byte $FE,$FD,$FB,$F7,$EF,$DF,$BF,$7F

; Unshifted key map, row 0 first.  Zero means the key has no ASCII code.
rt_keymap:
        .byte 55,78,53,86,0,49,88,51
        .byte 74,84,82,70,0,27,81,68
        .byte 77,54,66,52,0,90,50,67
        .byte 32,44,46,0,0,0,0,0
        .byte 75,57,59,45,0,0,92,39
        .byte 85,73,79,80,0,127,93,91
        .byte 89,72,71,69,0,65,83,87
        .byte 56,76,48,92,0,13,0,61

; Shifted key map: letters go to lower case, digits to symbols.
rt_keymap_shift:
        .byte 38,110,37,118,0,33,120,35
        .byte 106,116,114,102,0,27,113,100
        .byte 109,94,98,36,0,122,64,99
        .byte 32,60,62,0,0,0,0,0
        .byte 107,40,59,95,0,0,124,39
        .byte 117,105,111,112,0,127,125,123
        .byte 121,104,103,101,0,97,115,119
        .byte 42,108,41,124,0,13,0,61

; rt_wait_key: block until a key is pressed and released.  Returns A = ASCII.
rt_wait_key:
        jsr rt_key_scan
        beq rt_wait_key
        sta rt_kchar
rt_wait_key_up:
        jsr rt_key_scan
        bne rt_wait_key_up
        lda #8
        sta rt_ktmp
rt_wait_debounce:
        ldx #$FF
rt_wait_debounce_x:
        dex
        bne rt_wait_debounce_x
        dec rt_ktmp
        bne rt_wait_debounce
        lda rt_kchar
        rts

; rt_key_str: non blocking key read, result in rt_sa (empty when no key).
rt_key_str:
        jsr rt_key_scan
        beq rt_key_str_empty
        pha
        ldx #1
        jsr rt_alloc
        pla
        ldy #0
        sta (rt_dst),y
        lda rt_dst
        sta rt_sa
        lda rt_dst+1
        sta rt_sa+1
        rts
rt_key_str_empty:
        lda #0
        sta rt_sa
        sta rt_sa+1
        rts

; rt_get_char: wait for a key, no echo, result as a one character string.
rt_get_char:
        jsr rt_wait_key
        pha
        ldx #1
        jsr rt_alloc
        pla
        ldy #0
        sta (rt_dst),y
        lda rt_dst
        sta rt_sa
        lda rt_dst+1
        sta rt_sa+1
        rts

; ---------------------------------------------------------------------------
; INPUT
; ---------------------------------------------------------------------------

; rt_input_prompt: print the prompt in rt_sa followed by "? ".
rt_input_prompt:
        jsr rt_print_str
; rt_input_question: print the "? " prompt.
rt_input_question:
        lda #'?'
        jsr rt_putc
        lda #32
        jmp rt_putc

; rt_input_line: read and echo a line into rt_iline, terminated on RETURN.
rt_input_line:
        lda #0
        sta rt_ilen
rt_il_loop:
        jsr rt_wait_key
        cmp #13
        beq rt_il_done
        cmp #127
        beq rt_il_back
        cmp #32
        bcc rt_il_loop
        cmp #127
        bcs rt_il_loop
        ldx rt_ilen
        cpx #78
        bcs rt_il_loop
        sta rt_iline,x
        inc rt_ilen
        jsr rt_putc
        jmp rt_il_loop
rt_il_back:
        ldx rt_ilen
        beq rt_il_loop
        dec rt_ilen
        lda rt_cursor_x
        beq rt_il_loop
        dec rt_cursor_x
        jsr rt_sync
        lda #32
        jsr rt_putc
        jmp rt_il_loop
rt_il_done:
        ldx rt_ilen
        lda #0
        sta rt_iline,x
        jsr rt_newline
        rts

; rt_input_check: carry set when rt_iline is not a valid number.
rt_input_check:
        ldy #0
        ldx #0
        lda #0
        sta rt_kdot
rt_ic_loop:
        lda rt_iline,y
        beq rt_ic_end
        cmp #32
        beq rt_ic_next
        cmp #'-'
        beq rt_ic_sign
        cmp #'+'
        beq rt_ic_sign
        cmp #'.'
        beq rt_ic_dot
        cmp #'0'
        bcc rt_ic_bad
        cmp #'9'+1
        bcs rt_ic_bad
        inx
        jmp rt_ic_next
rt_ic_sign:
        cpx #0
        bne rt_ic_bad
        jmp rt_ic_next
rt_ic_dot:
        lda rt_kdot
        bne rt_ic_bad
        lda #1
        sta rt_kdot
        jmp rt_ic_next
rt_ic_next:
        iny
        jmp rt_ic_loop
rt_ic_end:
        cpx #0
        beq rt_ic_bad
        clc
        rts
rt_ic_bad:
        sec
        rts

; rt_input_num: read a number into rt_ra, re-prompting on bad input.
rt_input_num:
rt_in_retry:
        jsr rt_input_line
        jsr rt_input_check
        bcc rt_in_ok
        lda #<rt_msg_redo
        sta rt_sa
        lda #>rt_msg_redo
        sta rt_sa+1
        jsr rt_print_str
        jsr rt_newline
        jsr rt_input_question
        jmp rt_in_retry
rt_in_ok:
        lda #<rt_iline
        sta rt_sa
        lda #>rt_iline
        sta rt_sa+1
        jsr rt_str_to_num
        rts

; rt_input_str: read a line into a fresh heap string, result in rt_sa.
rt_input_str:
        jsr rt_input_line
        lda #<rt_iline
        sta rt_src
        lda #>rt_iline
        sta rt_src+1
        ldx rt_ilen
        cpx #2
        bcc rt_is_go
        ldy #0
        lda (rt_src),y
        cmp #34
        bne rt_is_go
        txa
        sec
        sbc #2
        tax
        inc rt_src
        bne rt_is_go
        inc rt_src+1
rt_is_go:
        cpx #0
        beq rt_is_empty
        jsr rt_alloc
        ldy #0
rt_is_copy:
        cpx #0
        beq rt_is_done
        lda (rt_src),y
        sta (rt_dst),y
        iny
        dex
        jmp rt_is_copy
rt_is_done:
        lda rt_dst
        sta rt_sa
        lda rt_dst+1
        sta rt_sa+1
        rts
rt_is_empty:
        lda #0
        sta rt_sa
        sta rt_sa+1
        rts

rt_msg_redo:
        .byte "?REDO FROM START",0

; rt_inverse: INVERSE n.  The ULA shows a character in inverse video when bit
; 7 of the character is set, so all that is needed is the bit to OR in when a
; character is written.
rt_inverse:
        lda #0
        sta rt_inv
        lda rt_ia
        ora rt_ia+1
        beq rt_inverse_done
        lda #$80
        sta rt_inv
rt_inverse_done:
        rts

; rt_lores: A = the LORES number (0-3).  LORES uses the text screen at $BB80
; and differs only in how the ULA interprets the attribute bytes, so the mode
; register is written and the graphics cursor forgotten; the screen is left as
; it is, unlike TEXT/CLS.
rt_lores:
        and #3
        ora #$18
        sta $BFDF
        lda #0
        sta rt_mode
        sta rt_gx
        sta rt_gx+1
        sta rt_gy
        sta rt_gy+1
        rts

; rt_char_pos: write the character in rt_scratch at column rt_ia, row rt_ia2,
; leaving the cursor after it (CHAR x,y,code).
rt_char_pos:
        lda rt_ia
        cmp #40
        bcs rt_char_pos_done
        lda rt_ia2
        cmp #28
        bcs rt_char_pos_done
        lda rt_ia
        sta rt_cursor_x
        lda rt_ia2
        sta rt_cursor_y
        jsr rt_sync
        lda rt_scratch
        jmp rt_putc
rt_char_pos_done:
        rts

; ---------------------------------------------------------------------------
; HIRES graphics
;
; The bitmap is 240 x 200 pixels at $A000, 40 bytes per row, the six low
; bits of a byte being six pixels with bit 5 leftmost and a set bit meaning
; ink.  A byte with both bits 5 and 6 clear is a serial attribute rather than
; pixels, so every pixel byte keeps bit 6 set.
; ---------------------------------------------------------------------------

; rt_hires: clear the bitmap and switch the ULA to HIRES.
rt_hires:
        jsr rt_hires_clear
        lda #$1E
        sta $BFDF
        lda #1
        sta rt_mode
        lda #0
        sta rt_gx
        sta rt_gx+1
        sta rt_gy
        sta rt_gy+1
        sta rt_cursor_x
        lda #25
        sta rt_cursor_y
        jmp rt_sync

rt_hires_clear:
        lda #$00
        sta rt_ptr
        lda #$A0
        sta rt_ptr+1
        ldx #31
rt_hc_page:
        ldy #0
rt_hc_byte:
        lda #$40
        sta (rt_ptr),y
        iny
        bne rt_hc_byte
        inc rt_ptr+1
        dex
        bne rt_hc_page
        ldy #0
rt_hc_tail:
        lda #$40
        sta (rt_ptr),y
        iny
        cpy #64
        bne rt_hc_tail
        ; Clear the three text lines shown under the bitmap.
        lda #$68
        sta rt_tmp
        lda #$BF
        sta rt_tmp+1
        ldx #120
        ldy #0
        lda #32
rt_hc_text:
        sta (rt_tmp),y
        inc rt_tmp
        bne rt_hc_text_next
        inc rt_tmp+1
rt_hc_text_next:
        dex
        bne rt_hc_text
        rts

; rt_curmov: move the graphics cursor to rt_ia, rt_ia2 without drawing.
; DRAW and CIRCLE work from this cursor, so CURMOV sets up a shape without
; leaving a pixel behind the way PLOT does.
rt_curmov:
        lda rt_ia
        sta rt_gx
        lda rt_ia+1
        sta rt_gx+1
        lda rt_ia2
        sta rt_gy
        lda rt_ia2+1
        sta rt_gy+1
        rts

; rt_pattern: the byte FILL writes to the bitmap (rt_ia, kept to the six pixel
; bits plus the bit 6 every visible HIRES byte needs).
rt_pattern:
        lda rt_ia
        and #$3F
        ora #$40
        sta rt_pat
        rts

; rt_plot: plot a pixel at rt_ia, rt_ia2 and make it the graphics cursor.
rt_plot:
        lda rt_ia
        sta rt_gx
        lda rt_ia+1
        sta rt_gx+1
        lda rt_ia2
        sta rt_gy
        lda rt_ia2+1
        sta rt_gy+1
        jmp rt_set_pixel

; rt_set_pixel: set the pixel at the graphics cursor (rt_gx, rt_gy).
rt_set_pixel:
        lda rt_gy+1
        bne rt_sp_done
        lda rt_gy
        cmp #200
        bcs rt_sp_done
        lda rt_gx+1
        bne rt_sp_done
        lda rt_gx
        ldx #0
rt_sp_div6:
        cmp #6
        bcc rt_sp_div6_done
        sbc #6
        inx
        jmp rt_sp_div6
rt_sp_div6_done:
        sta rt_irem
        stx rt_icol
        lda rt_gy
        sta rt_ia
        lda rt_gy+1
        sta rt_ia+1
        lda #40
        sta rt_ia2
        lda #0
        sta rt_ia2+1
        jsr rt_mul16
        ; Pixel x is bit (x mod 6) of byte x/6 of its 40 byte row.  The first
        ; byte of a row is also the ULA attribute, so pixels 0-5 of a row share
        ; it with the colour: that is the Oric's own quirk, not a shortcut.
        lda rt_ia
        clc
        adc #$00
        sta rt_pixptr
        lda rt_ia+1
        adc #$A0
        sta rt_pixptr+1
        lda rt_ia
        clc
        adc rt_icol
        sta rt_ia
        lda rt_ia+1
        adc #0
        sta rt_ia+1
        lda rt_ia
        clc
        adc #$00
        sta rt_ptr
        lda rt_ia+1
        adc #$A0
        sta rt_ptr+1
        ; Colour the row when the program has used INK or PAPER.
        lda rt_ink_set
        beq rt_sp_pixel
        lda rt_paper
        beq rt_sp_ink
        ora #$10
        jmp rt_sp_have
rt_sp_ink:
        lda rt_ink
rt_sp_have:
        sta rt_attr_byte
rt_sp_pixel:
        ldy rt_irem
        lda rt_pixel_masks,y
        ldy #0
        ora (rt_ptr),y
        ora #$40
        sta (rt_ptr),y
        ; Pixels 0-5 of a row share the attribute byte, so put the colour back
        ; afterwards when the program has used INK or PAPER: the pixel cannot
        ; exist there anyway, and the row keeps the colour it was drawn in.
        lda rt_ink_set
        beq rt_sp_done
        lda rt_attr_byte
        ldy #0
        sta (rt_pixptr),y
rt_sp_done:
        rts

rt_pixel_masks:
        .byte $20,$10,$08,$04,$02,$01

; rt_draw: draw a line from the graphics cursor to rt_ia, rt_ia2.
rt_draw:
        lda rt_ia
        sta rt_x1
        lda rt_ia+1
        sta rt_x1+1
        lda rt_ia2
        sta rt_y1
        lda rt_ia2+1
        sta rt_y1+1
        lda rt_gx
        sta rt_x0
        lda rt_gx+1
        sta rt_x0+1
        lda rt_gy
        sta rt_y0
        lda rt_gy+1
        sta rt_y0+1
        jsr rt_draw_dx
        jsr rt_draw_dy
        lda rt_dx
        clc
        adc rt_dy
        sta rt_err
        lda rt_dx+1
        adc rt_dy+1
        sta rt_err+1
rt_draw_loop:
        lda rt_x0
        sta rt_gx
        lda rt_x0+1
        sta rt_gx+1
        lda rt_y0
        sta rt_gy
        lda rt_y0+1
        sta rt_gy+1
        jsr rt_set_pixel
        lda rt_x0
        cmp rt_x1
        bne rt_draw_steps
        lda rt_x0+1
        cmp rt_x1+1
        bne rt_draw_steps
        lda rt_y0
        cmp rt_y1
        bne rt_draw_steps
        lda rt_y0+1
        cmp rt_y1+1
        bne rt_draw_steps
        rts
rt_draw_steps:
        lda rt_err
        asl a
        sta rt_e2
        lda rt_err+1
        rol a
        sta rt_e2+1
        lda rt_e2
        sta rt_cmpa
        lda rt_e2+1
        sta rt_cmpa+1
        lda rt_dy
        sta rt_cmpb
        lda rt_dy+1
        sta rt_cmpb+1
        jsr rt_cmp_signed
        cmp #0
        beq rt_draw_no_y
        clc
        lda rt_err
        adc rt_dy
        sta rt_err
        lda rt_err+1
        adc rt_dy+1
        sta rt_err+1
        clc
        lda rt_x0
        adc rt_sx
        sta rt_x0
        lda rt_x0+1
        adc rt_sx+1
        sta rt_x0+1
rt_draw_no_y:
        lda rt_dx
        sta rt_cmpa
        lda rt_dx+1
        sta rt_cmpa+1
        lda rt_e2
        sta rt_cmpb
        lda rt_e2+1
        sta rt_cmpb+1
        jsr rt_cmp_signed
        cmp #0
        beq rt_draw_continue
        clc
        lda rt_err
        adc rt_dx
        sta rt_err
        lda rt_err+1
        adc rt_dx+1
        sta rt_err+1
        clc
        lda rt_y0
        adc rt_sy
        sta rt_y0
        lda rt_y0+1
        adc rt_sy+1
        sta rt_y0+1
rt_draw_continue:
        jmp rt_draw_loop

; rt_draw_dx: dx = |x1-x0|, sx = direction.
rt_draw_dx:
        sec
        lda rt_x1
        sbc rt_x0
        sta rt_dx
        lda rt_x1+1
        sbc rt_x0+1
        sta rt_dx+1
        bmi rt_ddx_neg
        lda #1
        sta rt_sx
        lda #0
        sta rt_sx+1
        rts
rt_ddx_neg:
        lda #$FF
        sta rt_sx
        sta rt_sx+1
        sec
        lda #0
        sbc rt_dx
        sta rt_dx
        lda #0
        sbc rt_dx+1
        sta rt_dx+1
        rts

; rt_draw_dy: dy = -|y1-y0|, sy = direction.
rt_draw_dy:
        sec
        lda rt_y1
        sbc rt_y0
        sta rt_dy
        lda rt_y1+1
        sbc rt_y0+1
        sta rt_dy+1
        bmi rt_ddy_neg
        lda #1
        sta rt_sy
        lda #0
        sta rt_sy+1
        sec
        lda #0
        sbc rt_dy
        sta rt_dy
        lda #0
        sbc rt_dy+1
        sta rt_dy+1
        rts
rt_ddy_neg:
        lda #$FF
        sta rt_sy
        sta rt_sy+1
        rts

; rt_cmp_signed: A = 1 when (rt_cmpa >= rt_cmpb), 0 otherwise.
rt_cmp_signed:
        sec
        lda rt_cmpa
        sbc rt_cmpb
        lda rt_cmpa+1
        sbc rt_cmpb+1
        bvc rt_cmp_ok
        eor #$80
rt_cmp_ok:
        bmi rt_cmps_less
        lda #1
        rts
rt_cmps_less:
        lda #0
        rts

; rt_circle: midpoint circle of radius rt_ia around the graphics cursor.
rt_circle:
        lda rt_ia
        sta rt_cr
        lda rt_ia+1
        sta rt_cr+1
        lda rt_cr+1
        bne rt_circle_clamp
        lda rt_cr
        cmp #200
        bcc rt_circle_ok
rt_circle_clamp:
        lda #199
        sta rt_cr
        lda #0
        sta rt_cr+1
rt_circle_ok:
        lda rt_gx
        sta rt_cx
        lda rt_gx+1
        sta rt_cx+1
        lda rt_gy
        sta rt_cy
        lda rt_gy+1
        sta rt_cy+1
        lda rt_cr
        sta rt_cxx
        lda rt_cr+1
        sta rt_cxx+1
        lda #0
        sta rt_cyy
        sta rt_cyy+1
        sta rt_cerr
        sta rt_cerr+1
rt_circle_loop:
        lda rt_cxx
        sta rt_cmpa
        lda rt_cxx+1
        sta rt_cmpa+1
        lda rt_cyy
        sta rt_cmpb
        lda rt_cyy+1
        sta rt_cmpb+1
        jsr rt_cmp_signed
        cmp #0
        beq rt_circle_done
        jsr rt_circle_plot8
        inc rt_cyy
        bne rt_circle_after_y
        inc rt_cyy+1
rt_circle_after_y:
        lda rt_cerr+1
        bmi rt_circle_y_step
        ora rt_cerr
        beq rt_circle_y_step
        lda rt_cxx
        sec
        sbc #1
        sta rt_cxx
        lda rt_cxx+1
        sbc #0
        sta rt_cxx+1
        sec
        lda rt_cyy
        sbc rt_cxx
        sta rt_ctmp
        lda rt_cyy+1
        sbc rt_cxx+1
        sta rt_ctmp+1
        asl rt_ctmp
        rol rt_ctmp+1
        inc rt_ctmp
        bne rt_circle_add
        inc rt_ctmp+1
        jmp rt_circle_add
rt_circle_y_step:
        lda rt_cyy
        asl a
        sta rt_ctmp
        lda rt_cyy+1
        rol a
        sta rt_ctmp+1
        inc rt_ctmp
        bne rt_circle_add
        inc rt_ctmp+1
rt_circle_add:
        clc
        lda rt_cerr
        adc rt_ctmp
        sta rt_cerr
        lda rt_cerr+1
        adc rt_ctmp+1
        sta rt_cerr+1
        jmp rt_circle_loop
rt_circle_done:
        rts

; rt_circle_plot8: plot the eight symmetric points of the current step.
rt_circle_plot8:
        jsr rt_circle_set_px
        jsr rt_circle_set_py
        jsr rt_plot_off
        jsr rt_circle_neg_py
        jsr rt_plot_off
        jsr rt_circle_neg_px
        jsr rt_plot_off
        jsr rt_circle_neg_py
        jsr rt_plot_off
        lda rt_px
        sta rt_ctmp
        lda rt_px+1
        sta rt_ctmp+1
        lda rt_py
        sta rt_px
        lda rt_py+1
        sta rt_px+1
        lda rt_ctmp
        sta rt_py
        lda rt_ctmp+1
        sta rt_py+1
        jsr rt_plot_off
        jsr rt_circle_neg_px
        jsr rt_plot_off
        jsr rt_circle_neg_py
        jsr rt_plot_off
        jsr rt_circle_neg_px
        jsr rt_plot_off
        rts

rt_circle_set_px:
        lda rt_cxx
        sta rt_px
        lda rt_cxx+1
        sta rt_px+1
        rts
rt_circle_set_py:
        lda rt_cyy
        sta rt_py
        lda rt_cyy+1
        sta rt_py+1
        rts
rt_circle_neg_px:
        sec
        lda #0
        sbc rt_px
        sta rt_px
        lda #0
        sbc rt_px+1
        sta rt_px+1
        rts
rt_circle_neg_py:
        sec
        lda #0
        sbc rt_py
        sta rt_py
        lda #0
        sbc rt_py+1
        sta rt_py+1
        rts

; rt_plot_off: plot (rt_cx + rt_px, rt_cy + rt_py).
rt_plot_off:
        clc
        lda rt_cx
        adc rt_px
        sta rt_gx
        lda rt_cx+1
        adc rt_px+1
        sta rt_gx+1
        clc
        lda rt_cy
        adc rt_py
        sta rt_gy
        lda rt_cy+1
        adc rt_py+1
        sta rt_gy+1
        jmp rt_set_pixel

; ---------------------------------------------------------------------------
; Errors
; ---------------------------------------------------------------------------
rt_error:
        pha
        jsr rt_newline
        lda #'?'
        jsr rt_putc
        pla
        asl a
        sta rt_tmp2
        tax
        lda rt_err_codes,x
        jsr rt_putc
        ldx rt_tmp2
        lda rt_err_codes+1,x
        jsr rt_putc
        lda #<rt_err_text
        sta rt_sa
        lda #>rt_err_text
        sta rt_sa+1
        jsr rt_print_str
        jmp rt_halt

rt_err_sn:
        lda #0
        jmp rt_error
rt_err_bs:
        lda #1
        jmp rt_error
rt_err_nf:
        lda #2
        jmp rt_error
rt_err_rg:
        lda #3
        jmp rt_error
rt_err_od:
        lda #4
        jmp rt_error
rt_err_dd:
        lda #5
        jmp rt_error
rt_err_fc:
        lda #6
        jmp rt_error
rt_err_os:
        lda #7
        jmp rt_error
rt_err_ls:
        lda #8
        jmp rt_error
rt_err_ov:
        lda #9
        jmp rt_error

rt_err_codes:
        .byte "SN"
        .byte "BS"
        .byte "NF"
        .byte "RG"
        .byte "OD"
        .byte "DD"
        .byte "FC"
        .byte "OS"
        .byte "LS"
        .byte "OV"
rt_err_text:
        .byte " ERROR",0
rt_empty_str:
        .byte 0

; ---------------------------------------------------------------------------
; Workspace
; ---------------------------------------------------------------------------
rt_ra        .res 4
rt_rb        .res 4
rt_ia        .res 2
rt_ia2       .res 2
rt_ai        .res 2
rt_ai2       .res 2
rt_scratch   .res 4
rt_scratch2  .res 2
rt_t0        .res 4
rt_t1        .res 4
rt_t2        .res 4
rt_t3        .res 4
rt_t4        .res 4
rt_t5        .res 4
rt_t6        .res 4
rt_t7        .res 4
rt_st0       .res 2
rt_st1       .res 2
rt_st2       .res 2
rt_st3       .res 2
rt_st4       .res 2
rt_st5       .res 2
rt_st6       .res 2
rt_st7       .res 2
rt_sign      .res 1
rt_ma        .res 8
rt_mb        .res 4
rt_mp        .res 8
rt_dvd       .res 6
rt_dvs       .res 6
rt_rem       .res 6
rt_quo       .res 4
rt_pma       .res 4
rt_pmb       .res 4
rt_powb      .res 4
rt_powcnt    .res 2
rt_powneg    .res 1
rt_sqrx      .res 4
rt_sqry      .res 4
rt_sqri      .res 1
rt_loop      .res 1
rt_cursor_x  .res 1
rt_cursor_y  .res 1
rt_heap      .res 2
rt_heap_hi   .res 1
rt_num_buf   .res 16
rt_leading   .res 1
rt_digit     .res 1
rt_fracdigits .res 1
rt_neg       .res 1
rt_fracn     .res 1
rt_fracv     .res 2
rt_num_sign  .res 1
rt_looptmp   .res 1
rt_m8        .res 3
rt_m10       .res 3
rt_len1      .res 1
rt_len2      .res 1
rt_len3      .res 1
rt_start     .res 1
rt_for_sp    .res 1
rt_for_var   .res 2
rt_for_body  .res 2
rt_for_stack .res 192
rt_gosub_sp  .res 1
rt_gosub_stack .res 128
rt_data_lines_ptr .res 2
rt_rnd_seed .res 2
rt_rows:
        .word 0,40,80,120,160,200,240,280
        .word 320,360,400,440,480,520,560,600
        .word 640,680,720,760,800,840,880,920
        .word 960,1000,1040,1080
rt_pow10:
        .word 10000,1000,100,10,1
rt_pow8:
        .byte 100,10,1

; Keyboard, INPUT and graphics workspace.
rt_mode     .res 1
rt_snd_ch   .res 2
rt_snd_per  .res 2
rt_snd_dur  .res 2
rt_snd_base .res 1
rt_krow     .res 1
rt_krow8    .res 1
rt_kindex   .res 1
rt_kshift   .res 1
rt_kchar    .res 1
rt_ktmp     .res 1
rt_kdot     .res 1
rt_ilen     .res 1
rt_iline    .res 80
rt_gx       .res 2
rt_gy       .res 2
rt_icol     .res 1
rt_irem     .res 1
rt_x0       .res 2
rt_y0       .res 2
rt_x1       .res 2
rt_y1       .res 2
rt_dx       .res 2
rt_dy       .res 2
rt_sx       .res 2
rt_sy       .res 2
rt_err      .res 2
rt_e2       .res 2
rt_cmpa     .res 2
rt_cmpb     .res 2
rt_cx       .res 2
rt_cy       .res 2
rt_px       .res 2
rt_py       .res 2
rt_cxx      .res 2
rt_cyy      .res 2
rt_cerr     .res 2
rt_cr       .res 2
rt_ctmp     .res 2

rt_inv       .res 1
rt_ink       .res 1
rt_paper     .res 1
rt_ink_set   .res 1
rt_attr_byte .res 1
rt_pat       .res 1
