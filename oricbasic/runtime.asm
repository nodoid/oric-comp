; ---------------------------------------------------------------------------
; oc runtime - support code for programs compiled by oc.py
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

rt_screen   = $BB80
rt_heap_max = $B000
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
        lda #$A5
        sta rt_rnd_seed
        lda #$3C
        sta rt_rnd_seed+1
        sta rt_attr
        sta rt_attr+1
        sta rt_attr+2
        sta rt_attr+3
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

; rt_putc: A = character. Writes at the cursor and advances it.
rt_putc:
        pha
        and #$7F
        pha
        lda rt_cursor_y
        tax
        jsr rt_addr_row
        lda rt_cursor_x
        clc
        adc rt_ptr
        sta rt_ptr
        lda rt_ptr+1
        adc #0
        sta rt_ptr+1
        pla
        ldy #0
        sta (rt_ptr),y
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
        rts

; rt_scroll: move rows 1..27 up by one, blank the last row.
rt_scroll:
        ldx #1
rt_scroll_row:
        stx rt_scroll_x
        jsr rt_addr_row
        lda rt_ptr
        sec
        sbc #40
        sta rt_tmp
        lda rt_ptr+1
        sbc #0
        sta rt_tmp+1
        ldy #0
rt_scroll_copy:
        lda (rt_ptr),y
        sta (rt_tmp),y
        iny
        cpy #40
        bne rt_scroll_copy
        ldx rt_scroll_x
        inx
        cpx #28
        bne rt_scroll_row
        ldx #27
        jsr rt_addr_row
        ldy #0
        lda #32
rt_scroll_blank:
        sta (rt_ptr),y
        iny
        cpy #40
        bne rt_scroll_blank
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
        rts

; rt_print_str: print the NUL terminated string at rt_sa.
rt_print_str:
        lda rt_sa
        ora rt_sa+1
        beq rt_print_str_done
        ldy #0
rt_print_str_loop:
        lda (rt_sa),y
        beq rt_print_str_done
        tya
        pha
        lda (rt_sa),y
        jsr rt_putc
        pla
        tay
        iny
        bne rt_print_str_loop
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
        rts
rt_tab_far:
        lda #39
        sta rt_cursor_x
        rts

; rt_print_comma: advance to the next 8 column print zone.
rt_print_comma:
        lda rt_cursor_x
        clc
        adc #8
        and #$F8
        sta rt_cursor_x
        cmp #40
        bcc rt_comma_done
        jsr rt_newline
rt_comma_done:
        rts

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
rt_rnd:
        lda rt_rnd_seed+0
        and #1
        beq rt_rnd_shift
        lda rt_rnd_seed+0
        eor #$00
        sta rt_rnd_seed+0
        lda rt_rnd_seed+1
        eor #$B4
        sta rt_rnd_seed+1
rt_rnd_shift:
        lsr rt_rnd_seed+1
        ror rt_rnd_seed+0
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

; print the integer part in rt_ia, suppressing leading zeros
rt_fmt_int:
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
        cmp #>rt_heap_max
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

; rt_str_left: rt_sa = left(rt_sa, rt_ia)
rt_str_left:
        jsr rt_strlen_sa
        sty rt_len2
        lda rt_ia+1
        bne rt_left_all
        lda rt_ia
        cmp rt_len2
        bcc rt_left_ok
rt_left_all:
        lda rt_len2
        sta rt_ia
        lda #0
        sta rt_ia+1
rt_left_ok:
        ldx rt_ia
        jsr rt_alloc
        lda rt_sa
        sta rt_src
        lda rt_sa+1
        sta rt_src+1
        ldy #0
rt_left_loop:
        cpy rt_ia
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
        jsr rt_strlen_sa
        sty rt_len2
        lda rt_ia+1
        bne rt_right_all
        lda rt_ia
        cmp rt_len2
        bcc rt_right_ok
rt_right_all:
        lda rt_len2
        sta rt_ia
        lda #0
        sta rt_ia+1
rt_right_ok:
        lda rt_len2
        sec
        sbc rt_ia
        sta rt_start
        ldx rt_ia
        jsr rt_alloc
        lda rt_sa
        clc
        adc rt_start
        sta rt_src
        lda rt_sa+1
        adc #0
        sta rt_src+1
        ldy #0
rt_right_loop:
        cpy rt_ia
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
        jsr rt_strlen_sa
        sty rt_len2
        lda rt_ia+1
        bne rt_mid_clamp
        lda rt_ia
        beq rt_mid_empty
        cmp rt_len2
        bcc rt_mid_start_ok
        beq rt_mid_start_ok
rt_mid_clamp:
        jmp rt_mid_empty
rt_mid_start_ok:
        lda rt_len2
        sec
        sbc rt_ia
        clc
        adc #1
        sta rt_len3
        lda rt_ia2+1
        bmi rt_mid_rest
        lda rt_ia2
        cmp rt_len3
        bcs rt_mid_rest
        sta rt_len3
rt_mid_rest:
        ldx rt_len3
        jsr rt_alloc
        lda rt_sa
        clc
        adc rt_ia
        sta rt_src
        lda rt_sa+1
        adc #0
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
        cpy rt_len3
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
        jsr rt_strlen_sa
        sty rt_ia
        lda #0
        sta rt_ia+1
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
rt_scroll_x  .res 1
rt_heap      .res 2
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
