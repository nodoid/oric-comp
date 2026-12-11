; ---------------------------------------------------------------------------
; mini - the helper library for programs compiled by the on-Oric compiler
;
; The on-Oric compiler (oric/oc1.bas) copies these bytes to $9A00 and emits
; calls into them, so the code it produces needs no runtime of its own.
; Values are signed 16 bit integers in m_acc; the left operand of a binary
; operation is in m_tmp.  Text output goes to the Oric text screen at $BB80.
;
; Zero page (the ROM is not used, so its workspace is free):
;   m_acc  $10  accumulator / right operand
;   m_tmp  $12  left operand, or the string pointer for mini_print_str
;   m_ptr  $14  screen address scratch
;   m_row  $16  cursor row
;   m_col  $17  cursor column
;   m_ch   $18  character being printed
;   m_cnt  $19  loop counter
;   m_rem  $1B  division remainder
;   m_res  $1D  multiplication result
;   m_buf  $1F  digit buffer (6 bytes)
; ---------------------------------------------------------------------------

m_acc  = $10
m_tmp  = $12
m_ptr  = $14
m_row  = $16
m_col  = $17
m_ch   = $18
m_cnt  = $19
m_rem  = $1B
m_res  = $1D
m_buf  = $1F
m_scr  = $0E

; ---------------------------------------------------------------------------
; mini_cls: clear the text screen and home the cursor.
; ---------------------------------------------------------------------------
mini_cls:
        lda #0
        sta m_row
        sta m_col
        lda #$80
        sta m_ptr
        lda #$BB
        sta m_ptr+1
        lda #<1120
        sta m_cnt
        lda #>1120
        sta m_cnt+1
cls_loop:
        ldy #0
        lda #32
        sta (m_ptr),y
        inc m_ptr
        bne cls_noc
        inc m_ptr+1
cls_noc:
        lda m_cnt
        sec
        sbc #1
        sta m_cnt
        lda m_cnt+1
        sbc #0
        sta m_cnt+1
        lda m_cnt
        ora m_cnt+1
        bne cls_loop
        rts

; ---------------------------------------------------------------------------
; mini_newline: move the cursor to the start of the next row.
; ---------------------------------------------------------------------------
mini_newline:
        lda #0
        sta m_col
        inc m_row
        lda m_row
        cmp #28
        bcc nl_done
        lda #0
        sta m_row
nl_done:
        rts

; ---------------------------------------------------------------------------
; mini_putc: print the character in A and advance the cursor.
; ---------------------------------------------------------------------------
mini_putc:
        sta m_ch
        lda m_row
        sta m_ptr
        lda #0
        sta m_ptr+1
        asl m_ptr
        rol m_ptr+1
        asl m_ptr
        rol m_ptr+1
        asl m_ptr
        rol m_ptr+1
        lda m_ptr
        sta m_scr
        lda m_ptr+1
        sta m_scr+1
        asl m_ptr
        rol m_ptr+1
        asl m_ptr
        rol m_ptr+1
        lda m_ptr
        clc
        adc m_scr
        sta m_ptr
        lda m_ptr+1
        adc m_scr+1
        sta m_ptr+1
        lda m_ptr
        clc
        adc m_col
        sta m_ptr
        lda m_ptr+1
        adc #0
        sta m_ptr+1
        lda m_ptr
        clc
        adc #$80
        sta m_ptr
        lda m_ptr+1
        adc #$BB
        sta m_ptr+1
        ldy #0
        lda m_ch
        sta (m_ptr),y
        inc m_col
        lda m_col
        cmp #40
        bcc putc_done
        jsr mini_newline
putc_done:
        rts

; ---------------------------------------------------------------------------
; mini_print_str: print the NUL terminated string pointed to by m_tmp.
; ---------------------------------------------------------------------------
mini_print_str:
        ldy #0
ps_loop:
        lda (m_tmp),y
        beq ps_done
        jsr mini_putc
        inc m_tmp
        bne ps_loop
        inc m_tmp+1
        jmp ps_loop
ps_done:
        rts

; ---------------------------------------------------------------------------
; mini_print_num: print m_acc as a signed decimal number.
; ---------------------------------------------------------------------------
mini_print_num:
        lda m_acc+1
        bpl pn_pos
        lda #45
        jsr mini_putc
        lda #0
        sec
        sbc m_acc
        sta m_acc
        lda #0
        sbc m_acc+1
        sta m_acc+1
pn_pos:
        ldx #0
pn_loop:
        lda m_acc
        sta m_tmp
        lda m_acc+1
        sta m_tmp+1
        lda #10
        sta m_acc
        lda #0
        sta m_acc+1
        stx m_cnt
        jsr divcore
        ldx m_cnt
        lda m_rem
        sta m_buf,x
        inx
        lda m_tmp
        sta m_acc
        lda m_tmp+1
        sta m_acc+1
        ora m_tmp
        bne pn_loop
pn_out:
        dex
        lda m_buf,x
        clc
        adc #48
        jsr mini_putc
        cpx #0
        bne pn_out
        rts

; ---------------------------------------------------------------------------
; divcore: m_tmp / m_acc -> quotient in m_tmp, remainder in m_rem.
; ---------------------------------------------------------------------------
divcore:
        lda #0
        sta m_rem
        sta m_rem+1
        ldx #16
dc_loop:
        asl m_tmp
        rol m_tmp+1
        rol m_rem
        rol m_rem+1
        lda m_rem
        sec
        sbc m_acc
        tay
        lda m_rem+1
        sbc m_acc+1
        bcc dc_next
        sta m_rem+1
        sty m_rem
        inc m_tmp
dc_next:
        dex
        bne dc_loop
        rts

; ---------------------------------------------------------------------------
; mini_div: m_acc = m_tmp / m_acc.
; ---------------------------------------------------------------------------
mini_div:
        jsr divcore
        lda m_tmp
        sta m_acc
        lda m_tmp+1
        sta m_acc+1
        rts

; ---------------------------------------------------------------------------
; mini_mod: m_acc = m_tmp MOD m_acc.
; ---------------------------------------------------------------------------
mini_mod:
        jsr divcore
        lda m_rem
        sta m_acc
        lda m_rem+1
        sta m_acc+1
        rts

; ---------------------------------------------------------------------------
; mini_mul: m_acc = m_tmp * m_acc (low 16 bits).
; ---------------------------------------------------------------------------
mini_mul:
        lda #0
        sta m_res
        sta m_res+1
        ldx #16
mul_loop:
        lsr m_acc+1
        ror m_acc
        bcc mul_skip
        lda m_res
        clc
        adc m_tmp
        sta m_res
        lda m_res+1
        adc m_tmp+1
        sta m_res+1
mul_skip:
        asl m_tmp
        rol m_tmp+1
        dex
        bne mul_loop
        lda m_res
        sta m_acc
        lda m_res+1
        sta m_acc+1
        rts
