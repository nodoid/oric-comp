; ---------------------------------------------------------------------------
; Colours, filling, machine code calls and the extra BASIC queries
; ---------------------------------------------------------------------------

; rt_set_ink / rt_set_paper: colour 0..7 in rt_ia.
rt_set_ink:
        lda rt_ia
        and #7
        sta rt_ink
        lda #1
        sta rt_ink_set
        rts

rt_set_paper:
        lda rt_ia
        and #7
        sta rt_paper
        lda #1
        sta rt_ink_set
        rts

; rt_fillattr: A = the attribute byte to use for a bitmap row.
rt_fillattr:
        lda rt_paper
        beq rt_fillattr_ink
        ora #$10
        rts
rt_fillattr_ink:
        lda rt_ink
        rts

; rt_fill: fill the HIRES bitmap with the current ink and the pattern set by
; PATTERN (all pixels when it was never used), or clear the text screen when
; the program is in text mode.
rt_fill:
        lda rt_mode
        bne rt_fill_hires
        jmp rt_cls
rt_fill_hires:
        lda #$00
        sta rt_ptr
        lda #$A0
        sta rt_ptr+1
        lda #200
        sta rt_loop
rt_fill_row:
        jsr rt_fillattr
        ldy #0
        sta (rt_ptr),y
        iny
        lda rt_pat
rt_fill_bytes:
        sta (rt_ptr),y
        iny
        cpy #40
        bne rt_fill_bytes
        lda rt_ptr
        clc
        adc #40
        sta rt_ptr
        bcc rt_fill_nocarry
        inc rt_ptr+1
rt_fill_nocarry:
        dec rt_loop
        bne rt_fill_row
        rts

; rt_wait: spin until ((mem[rt_ia] xor rt_waitx) and rt_ia2) is non-zero.
rt_wait:
        lda rt_ia
        sta rt_pixptr
        lda rt_ia+1
        sta rt_pixptr+1
rt_wait_loop:
        ldy #0
        lda (rt_pixptr),y
        eor rt_waitx
        and rt_ia2
        beq rt_wait_loop
        rts

; rt_call: call the machine code routine whose address is in rt_ia, saving
; A, X, Y and the flags around the call.
rt_call:
        lda rt_ia
        sta rt_pixptr
        lda rt_ia+1
        sta rt_pixptr+1
        php
        pha
        txa
        pha
        tya
        pha
        jsr rt_call_indirect
        pla
        tay
        pla
        tax
        pla
        plp
        rts
rt_call_indirect:
        jmp (rt_pixptr)

; rt_fre: ra = free memory between the string heap and the text screen.
rt_fre:
        lda rt_mode
        bne rt_fre_hires
        lda rt_heap_hi
        bne rt_fre_go
rt_fre_hires:
        lda #$A0
rt_fre_go:
        sta rt_ia+1
        lda #0
        sta rt_ia
        sec
        lda rt_ia
        sbc rt_heap
        sta rt_ia
        lda rt_ia+1
        sbc rt_heap+1
        sta rt_ia+1
        bcs rt_fre_clamp
        lda #0
        sta rt_ia
        sta rt_ia+1
        jmp rt_int_to_fp
rt_fre_clamp:
        lda rt_ia+1
        cmp #$80
        bcc rt_fre_out
        lda #$FF
        sta rt_ia
        lda #$7F
        sta rt_ia+1
rt_fre_out:
        jmp rt_int_to_fp

; rt_pos: ra = the current text column.
rt_pos:
        lda rt_cursor_x
        sta rt_ia
        lda #0
        sta rt_ia+1
        jmp rt_int_to_fp

; rt_point: ra = 1 when the pixel at (rt_ia, rt_ia2) is set, else 0.
rt_point:
        lda #0
        sta rt_ra+0
        sta rt_ra+1
        sta rt_ra+2
        sta rt_ra+3
        lda rt_ia2+1
        bne rt_point_done
        lda rt_ia2
        cmp #200
        bcs rt_point_done
        lda rt_ia+1
        bne rt_point_done
        lda rt_ia
        cmp #240
        bcs rt_point_done
        lda rt_ia
        ldx #0
rt_point_div6:
        cmp #6
        bcc rt_point_div6_done
        sbc #6
        inx
        jmp rt_point_div6
rt_point_div6_done:
        sta rt_irem
        stx rt_icol
        lda rt_ia2
        sta rt_ia
        lda rt_ia2+1
        sta rt_ia+1
        lda #40
        sta rt_ia2
        lda #0
        sta rt_ia2+1
        jsr rt_mul16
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
        ldy #0
        lda (rt_ptr),y
        ldy rt_irem
        and rt_pixel_masks,y
        beq rt_point_done
        lda #1
        sta rt_ia
        lda #0
        sta rt_ia+1
        jmp rt_int_to_fp
rt_point_done:
        rts

; rt_str_scrn: rt_sa = the character at (rt_ia, rt_ia2) as a one byte string.
rt_str_scrn:
        ldx #2
        jsr rt_alloc
        lda rt_ia2+1
        bne rt_scrn_blank
        lda rt_ia2
        cmp #28
        bcs rt_scrn_blank
        lda rt_ia+1
        bne rt_scrn_blank
        lda rt_ia
        cmp #40
        bcs rt_scrn_blank
        lda rt_ia
        sta rt_icol
        lda rt_ia2
        sta rt_ia
        lda rt_ia2+1
        sta rt_ia+1
        lda #40
        sta rt_ia2
        lda #0
        sta rt_ia2+1
        jsr rt_mul16
        lda rt_ia
        clc
        adc rt_icol
        sta rt_ptr
        lda rt_ia+1
        adc #0
        sta rt_ptr+1
        lda rt_ptr
        clc
        adc #$80
        sta rt_ptr
        lda rt_ptr+1
        adc #$BB
        sta rt_ptr+1
        ldy #0
        lda (rt_ptr),y
        and #$7F
        jmp rt_scrn_store
rt_scrn_blank:
        lda #32
rt_scrn_store:
        ldy #0
        sta (rt_dst),y
        iny
        lda #0
        sta (rt_dst),y
        lda rt_dst
        sta rt_sa
        lda rt_dst+1
        sta rt_sa+1
        rts

; Workspace for the routines above.
rt_waitx     .res 1
