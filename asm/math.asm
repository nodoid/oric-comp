; ---------------------------------------------------------------------------
; oc maths library - SIN, COS, TAN, ATN, EXP and LOG
;
; Only linked into a program that uses one of those functions.  All values are
; the runtime's signed 16.16 fixed point in rt_ra/rt_rb, and the routines use
; the runtime's existing helpers (rt_fp_add, rt_fp_sub, rt_fp_mul, rt_fp_div,
; rt_fp_cmp, rt_neg_ra, rt_int_to_fp).
;
; Constants are 16.16: PI, 2*PI, PI/2, PI/4, LN2 and the ATN series cutoff
; 0.41421356 (tan(PI/8)), above which ATN reduces with t = (a-1)/(a+1).
; ---------------------------------------------------------------------------

; -- copies between the accumulator, rt_rb and the scratch slots ------------
rt_ra_to_mx:
        lda rt_ra+0
        sta rt_mx+0
        lda rt_ra+1
        sta rt_mx+1
        lda rt_ra+2
        sta rt_mx+2
        lda rt_ra+3
        sta rt_mx+3
        rts

rt_mx_to_ra:
        lda rt_mx+0
        sta rt_ra+0
        lda rt_mx+1
        sta rt_ra+1
        lda rt_mx+2
        sta rt_ra+2
        lda rt_mx+3
        sta rt_ra+3
        rts

rt_mx_to_rb:
        lda rt_mx+0
        sta rt_rb+0
        lda rt_mx+1
        sta rt_rb+1
        lda rt_mx+2
        sta rt_rb+2
        lda rt_mx+3
        sta rt_rb+3
        rts

rt_ra_to_rb:
        lda rt_ra+0
        sta rt_rb+0
        lda rt_ra+1
        sta rt_rb+1
        lda rt_ra+2
        sta rt_rb+2
        lda rt_ra+3
        sta rt_rb+3
        rts

rt_ra_to_mx2:
        lda rt_ra+0
        sta rt_mx2+0
        lda rt_ra+1
        sta rt_mx2+1
        lda rt_ra+2
        sta rt_mx2+2
        lda rt_ra+3
        sta rt_mx2+3
        rts

rt_mx2_to_ra:
        lda rt_mx2+0
        sta rt_ra+0
        lda rt_mx2+1
        sta rt_ra+1
        lda rt_mx2+2
        sta rt_ra+2
        lda rt_mx2+3
        sta rt_ra+3
        rts

rt_mx2_to_rb:
        lda rt_mx2+0
        sta rt_rb+0
        lda rt_mx2+1
        sta rt_rb+1
        lda rt_mx2+2
        sta rt_rb+2
        lda rt_mx2+3
        sta rt_rb+3
        rts

rt_ra_to_msum:
        lda rt_ra+0
        sta rt_msum+0
        lda rt_ra+1
        sta rt_msum+1
        lda rt_ra+2
        sta rt_msum+2
        lda rt_ra+3
        sta rt_msum+3
        rts

rt_msum_to_ra:
        lda rt_msum+0
        sta rt_ra+0
        lda rt_msum+1
        sta rt_ra+1
        lda rt_msum+2
        sta rt_ra+2
        lda rt_msum+3
        sta rt_ra+3
        rts

rt_ra_to_mterm:
        lda rt_ra+0
        sta rt_mterm+0
        lda rt_ra+1
        sta rt_mterm+1
        lda rt_ra+2
        sta rt_mterm+2
        lda rt_ra+3
        sta rt_mterm+3
        rts

rt_mterm_to_ra:
        lda rt_mterm+0
        sta rt_ra+0
        lda rt_mterm+1
        sta rt_ra+1
        lda rt_mterm+2
        sta rt_ra+2
        lda rt_mterm+3
        sta rt_ra+3
        rts

rt_mterm_to_rb:
        lda rt_mterm+0
        sta rt_rb+0
        lda rt_mterm+1
        sta rt_rb+1
        lda rt_mterm+2
        sta rt_rb+2
        lda rt_mterm+3
        sta rt_rb+3
        rts

rt_ra_to_md:
        lda rt_ra+0
        sta rt_md+0
        lda rt_ra+1
        sta rt_md+1
        lda rt_ra+2
        sta rt_md+2
        lda rt_ra+3
        sta rt_md+3
        rts

rt_md_to_ra:
        lda rt_md+0
        sta rt_ra+0
        lda rt_md+1
        sta rt_ra+1
        lda rt_md+2
        sta rt_ra+2
        lda rt_md+3
        sta rt_ra+3
        rts

; -- constants into rt_rb ---------------------------------------------------
rt_rb_one:
        lda #$00
        sta rt_rb+0
        sta rt_rb+1
        lda #$01
        sta rt_rb+2
        lda #$00
        sta rt_rb+3
        rts

rt_rb_two:
        lda #$00
        sta rt_rb+0
        sta rt_rb+1
        lda #$02
        sta rt_rb+2
        lda #$00
        sta rt_rb+3
        rts

rt_rb_pi:
        lda #$3F
        sta rt_rb+0
        lda #$24
        sta rt_rb+1
        lda #$03
        sta rt_rb+2
        lda #$00
        sta rt_rb+3
        rts

rt_rb_two_pi:
        lda #$7F
        sta rt_rb+0
        lda #$48
        sta rt_rb+1
        lda #$06
        sta rt_rb+2
        lda #$00
        sta rt_rb+3
        rts

rt_rb_half_pi:
        lda #$20
        sta rt_rb+0
        lda #$92
        sta rt_rb+1
        lda #$01
        sta rt_rb+2
        lda #$00
        sta rt_rb+3
        rts

rt_rb_quarter_pi:
        lda #$10
        sta rt_rb+0
        lda #$C9
        sta rt_rb+1
        lda #$00
        sta rt_rb+2
        lda #$00
        sta rt_rb+3
        rts

rt_rb_ln2:
        lda #$72
        sta rt_rb+0
        lda #$B1
        sta rt_rb+1
        lda #$00
        sta rt_rb+2
        lda #$00
        sta rt_rb+3
        rts

rt_rb_atan_cut:
        lda #$0A
        sta rt_rb+0
        lda #$6A
        sta rt_rb+1
        lda #$00
        sta rt_rb+2
        lda #$00
        sta rt_rb+3
        rts

; -- SIN -------------------------------------------------------------------
; Range reduction to [-PI, PI] then the Taylor series
; sin x = x - x^3/3! + x^5/5! - ... computed term by term.
rt_fp_sin:
        jsr rt_ra_to_mx
        jsr rt_mx_to_ra
        jsr rt_rb_two_pi
        jsr rt_fp_mod
        jsr rt_ra_to_mx
        jsr rt_mx_to_ra
        jsr rt_rb_pi
        jsr rt_fp_cmp
        cmp #2
        bne rt_sin_folded
        jsr rt_mx_to_ra
        jsr rt_rb_two_pi
        jsr rt_fp_sub
        jsr rt_ra_to_mx
rt_sin_folded:
        jsr rt_mx_to_ra
        jsr rt_mx_to_rb
        jsr rt_fp_mul
        jsr rt_ra_to_mx2
        jsr rt_mx_to_ra
        jsr rt_ra_to_msum
        jsr rt_ra_to_mterm
        lda #1
        sta rt_mk
        lda #0
        sta rt_mk+1
        lda #10
        sta rt_mcount
rt_sin_loop:
        jsr rt_mterm_to_ra
        jsr rt_mx2_to_rb
        jsr rt_fp_mul
        jsr rt_ra_to_mterm
        lda rt_mk
        asl a
        sta rt_mt
        clc
        adc #1
        sta rt_mt+1
        lda rt_mt
        sta rt_ia
        lda #0
        sta rt_ia+1
        lda rt_mt+1
        sta rt_ia2
        lda #0
        sta rt_ia2+1
        jsr rt_mul16
        lda rt_ia
        sta rt_mt
        lda rt_ia+1
        sta rt_mt+1
        lda rt_mt
        sta rt_ia
        lda rt_mt+1
        sta rt_ia+1
        jsr rt_int_to_fp
        jsr rt_ra_to_rb
        jsr rt_mterm_to_ra
        jsr rt_fp_div
        jsr rt_neg_ra
        jsr rt_ra_to_mterm
        jsr rt_msum_to_ra
        jsr rt_mterm_to_rb
        jsr rt_fp_add
        jsr rt_ra_to_msum
        inc rt_mk
        dec rt_mcount
        bne rt_sin_loop
        jmp rt_msum_to_ra

; -- COS -------------------------------------------------------------------
rt_fp_cos:
        jsr rt_ra_to_mx
        jsr rt_mx_to_ra
        jsr rt_rb_half_pi
        jsr rt_fp_add
        jmp rt_fp_sin

; -- TAN -------------------------------------------------------------------
rt_fp_tan:
        jsr rt_ra_to_mx
        jsr rt_fp_sin
        jsr rt_ra_to_mterm
        jsr rt_mx_to_ra
        jsr rt_fp_cos
        jsr rt_ra_to_rb
        jsr rt_mterm_to_ra
        jmp rt_fp_div

; -- EXP -------------------------------------------------------------------
; e^x by the Taylor series sum of x^n/n!, with 1/e^|x| for negative x.
rt_fp_exp:
        lda rt_ra+3
        bpl rt_exp_pos
        jsr rt_neg_ra
        jsr rt_exp_core
        jsr rt_ra_to_mx
        lda #$00
        sta rt_ra+0
        sta rt_ra+1
        lda #$01
        sta rt_ra+2
        lda #$00
        sta rt_ra+3
        jsr rt_mx_to_rb
        jmp rt_fp_div
rt_exp_pos:
rt_exp_core:
        jsr rt_ra_to_mx
        lda #$00
        sta rt_ra+0
        sta rt_ra+1
        lda #$01
        sta rt_ra+2
        lda #$00
        sta rt_ra+3
        jsr rt_ra_to_msum
        jsr rt_ra_to_mterm
        lda #1
        sta rt_mk
        lda #0
        sta rt_mk+1
        lda #40
        sta rt_mcount
rt_exp_loop:
        jsr rt_mterm_to_ra
        jsr rt_mx_to_rb
        jsr rt_fp_mul
        jsr rt_ra_to_mterm
        lda rt_mk
        sta rt_ia
        lda rt_mk+1
        sta rt_ia+1
        jsr rt_int_to_fp
        jsr rt_ra_to_rb
        jsr rt_mterm_to_ra
        jsr rt_fp_div
        jsr rt_ra_to_mterm
        lda rt_mterm+2
        ora rt_mterm+3
        beq rt_exp_done
        jsr rt_msum_to_ra
        jsr rt_mterm_to_rb
        jsr rt_fp_add
        jsr rt_ra_to_msum
        inc rt_mk
        dec rt_mcount
        bne rt_exp_loop
rt_exp_done:
        jmp rt_msum_to_ra

; -- LOG -------------------------------------------------------------------
; ln x = e*ln2 + ln m, where m = x / 2^e lies in [1,2) and
; ln m = 2*(t + t^3/3 + t^5/5 + ...) with t = (m-1)/(m+1).
rt_fp_log:
        lda rt_ra+3
        bmi rt_log_bad
        lda rt_ra+0
        ora rt_ra+1
        ora rt_ra+2
        ora rt_ra+3
        beq rt_log_bad
        jsr rt_ra_to_mx
        lda #0
        sta rt_mk
        sta rt_mk+1
rt_log_big:
        jsr rt_ra_to_mx
        jsr rt_rb_two
        jsr rt_fp_cmp
        cmp #0
        beq rt_log_small
        jsr rt_mx_to_ra
        jsr rt_rb_two
        jsr rt_fp_div
        inc rt_mk
        bne rt_log_big
        inc rt_mk+1
        jmp rt_log_big
rt_log_small:
        jsr rt_ra_to_mx
        jsr rt_rb_one
        jsr rt_fp_cmp
        cmp #0
        bne rt_log_have
        jsr rt_mx_to_ra
        jsr rt_rb_two
        jsr rt_fp_mul
        lda rt_mk
        bne rt_log_dec
        dec rt_mk+1
rt_log_dec:
        dec rt_mk
        jmp rt_log_small
rt_log_have:
        jsr rt_ra_to_mx
        jsr rt_rb_one
        jsr rt_fp_sub
        jsr rt_ra_to_md
        jsr rt_mx_to_ra
        jsr rt_rb_one
        jsr rt_fp_add
        jsr rt_ra_to_rb
        jsr rt_md_to_ra
        jsr rt_fp_div
        jsr rt_ra_to_mx
        jsr rt_mx_to_ra
        jsr rt_mx_to_rb
        jsr rt_fp_mul
        jsr rt_ra_to_mx2
        jsr rt_mx_to_ra
        jsr rt_ra_to_msum
        jsr rt_ra_to_mterm
        lda #1
        sta rt_mk_series
        lda #14
        sta rt_mcount
rt_log_loop:
        jsr rt_mterm_to_ra
        jsr rt_mx2_to_rb
        jsr rt_fp_mul
        jsr rt_ra_to_mterm
        lda rt_mk_series
        asl a
        clc
        adc #1
        sta rt_mt
        lda #0
        sta rt_mt+1
        lda rt_mt
        sta rt_ia
        lda rt_mt+1
        sta rt_ia+1
        jsr rt_int_to_fp
        jsr rt_ra_to_rb
        jsr rt_mterm_to_ra
        jsr rt_fp_div
        jsr rt_ra_to_rb
        jsr rt_msum_to_ra
        jsr rt_fp_add
        jsr rt_ra_to_msum
        inc rt_mk_series
        dec rt_mcount
        bne rt_log_loop
        jsr rt_msum_to_ra
        jsr rt_rb_two
        jsr rt_fp_mul
        jsr rt_ra_to_msum
        lda rt_mk
        sta rt_ia
        lda rt_mk+1
        bpl rt_log_pos_e
        sec
        lda #0
        sbc rt_mk
        sta rt_ia
        lda #0
        sbc rt_mk+1
        sta rt_ia+1
rt_log_pos_e:
        jsr rt_int_to_fp
        jsr rt_rb_ln2
        jsr rt_fp_mul
        jsr rt_ra_to_rb
        jsr rt_msum_to_ra
        jmp rt_fp_add
rt_log_bad:
        jmp rt_err_fc

; -- ATN -------------------------------------------------------------------
; atan a for |a| <= tan(PI/8) by its series; larger values reduce with
; t = (a-1)/(a+1) and add PI/4.
rt_fp_atn:
        lda #0
        sta rt_msign
        lda rt_ra+3
        bpl rt_atn_abs
        lda #1
        sta rt_msign
        jsr rt_neg_ra
rt_atn_abs:
        lda #0
        sta rt_mflag
        jsr rt_ra_to_mx
        jsr rt_ra_to_mx
        jsr rt_rb_atan_cut
        jsr rt_fp_cmp
        cmp #2
        bne rt_atn_series
        lda #1
        sta rt_mflag
        jsr rt_mx_to_ra
        jsr rt_rb_one
        jsr rt_fp_sub
        jsr rt_ra_to_md
        jsr rt_mx_to_ra
        jsr rt_rb_one
        jsr rt_fp_add
        jsr rt_ra_to_rb
        jsr rt_md_to_ra
        jsr rt_fp_div
        jsr rt_ra_to_mx
rt_atn_series:
        jsr rt_mx_to_ra
        jsr rt_mx_to_rb
        jsr rt_fp_mul
        jsr rt_ra_to_mx2
        jsr rt_mx_to_ra
        jsr rt_ra_to_msum
        jsr rt_ra_to_mterm
        lda #1
        sta rt_mk
        lda #0
        sta rt_mk+1
        lda #14
        sta rt_mcount
rt_atn_loop:
        jsr rt_mterm_to_ra
        jsr rt_mx2_to_rb
        jsr rt_fp_mul
        jsr rt_neg_ra
        jsr rt_ra_to_mterm
        lda rt_mk
        asl a
        clc
        adc #1
        sta rt_mt
        lda #0
        sta rt_mt+1
        lda rt_mt
        sta rt_ia
        lda rt_mt+1
        sta rt_ia+1
        jsr rt_int_to_fp
        jsr rt_ra_to_rb
        jsr rt_mterm_to_ra
        jsr rt_fp_div
        jsr rt_ra_to_rb
        jsr rt_msum_to_ra
        jsr rt_fp_add
        jsr rt_ra_to_msum
        inc rt_mk
        dec rt_mcount
        bne rt_atn_loop
        lda rt_mflag
        beq rt_atn_sign
        jsr rt_msum_to_ra
        jsr rt_rb_quarter_pi
        jsr rt_fp_add
        jsr rt_ra_to_msum
rt_atn_sign:
        jsr rt_msum_to_ra
        lda rt_msign
        beq rt_atn_done
        jsr rt_neg_ra
rt_atn_done:
        rts

; -- workspace -------------------------------------------------------------
rt_mx         .res 4
rt_mx2        .res 4
rt_mterm      .res 4
rt_msum       .res 4
rt_md         .res 4
rt_mt         .res 2
rt_mk         .res 2
rt_mk_series  .res 1
rt_mcount     .res 1
rt_msign      .res 1
rt_mflag      .res 1
