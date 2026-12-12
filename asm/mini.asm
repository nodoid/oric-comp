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
m_gx   = $25
m_gy   = $27

; ---------------------------------------------------------------------------
; mini_cls: clear the text screen and home the cursor.
; ---------------------------------------------------------------------------
mini_cls:
        lda #0
        sta m_row
        sta m_col
        ldy #$80
        sty m_ptr
        lda #$BB
        sta m_ptr+1
        ldx #4
        lda #32
cls_page:
        ldy #0
cls_loop:
        sta (m_ptr),y
        iny
        bne cls_loop
        inc m_ptr+1
        dex
        bne cls_page
        ldy #95
cls_tail:
        sta (m_ptr),y
        dey
        bpl cls_tail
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
        asl a
        asl a
        clc
        adc m_ptr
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

; ---------------------------------------------------------------------------
; Graphics.  The bitmap runs from $A000 to $BF3F, 40 bytes a row, six pixels a
; byte with bit 5 leftmost.  A pixel byte keeps bit 6 set, a byte with bits 5
; and 6 both clear being a serial attribute instead.  The arguments follow the
; text routines: x is in m_tmp and y in m_acc, both 16 bit signed integers.
; ---------------------------------------------------------------------------

; mini_hires: clear the part of the bitmap the compiled program does not need
; and select HIRES.  The program and this library live in the bottom of the
; bitmap ($B540 upwards), so the canvas is its top 136 rows.
mini_hires:
        lda #0
        sta m_ptr
        lda #$A0
        sta m_ptr+1
        ldx #21
        ldy #0
        tya
hires_page:
        sta (m_ptr),y
        iny
        bne hires_page
        inc m_ptr+1
        dex
        bne hires_page
        ldy #64
hires_tail:
        dey
        sta (m_ptr),y
        bne hires_tail
        lda #$1E
        sta $BFDF
        lda #0
        sta m_gx
        sta m_gx+1
        sta m_gy
        sta m_gy+1
        sta m_row
        sta m_col
        rts

; mini_curset: graphics cursor = (x in m_tmp, y in m_acc).
mini_curset:
        lda m_tmp
        sta m_gx
        lda m_tmp+1
        sta m_gx+1
        lda m_acc
        sta m_gy
        lda m_acc+1
        sta m_gy+1
        rts

; mini_curmov: graphics cursor += (dx in m_tmp, dy in m_acc).
mini_curmov:
        lda m_gx
        clc
        adc m_tmp
        sta m_gx
        lda m_gx+1
        adc m_tmp+1
        sta m_gx+1
        lda m_gy
        clc
        adc m_acc
        sta m_gy
        lda m_gy+1
        adc m_acc+1
        sta m_gy+1
        rts

; mini_plot_here: plot at the graphics cursor, then fall into mini_plot.
mini_plot_here:
        lda m_gx
        sta m_tmp
        lda m_gx+1
        sta m_tmp+1
        lda m_gy
        sta m_acc
        lda m_gy+1
        sta m_acc+1

; mini_plot: set the pixel at (x in m_tmp, y in m_acc) if it is on screen.
mini_plot:
        lda m_acc+1
        bne plot_done
        lda m_acc
        cmp #136
        bcs plot_done
        lda m_tmp+1
        bne plot_done
        lda m_tmp
        cmp #240
        bcs plot_done
        lda m_tmp
        sta m_ch
        lda #40
        sta m_tmp
        lda #0
        sta m_tmp+1
        jsr mini_mul
        lda m_acc
        clc
        adc #$00
        sta m_ptr
        lda m_acc+1
        adc #$A0
        sta m_ptr+1
        lda m_ch
        sta m_tmp
        lda #0
        sta m_tmp+1
        lda #6
        sta m_acc
        lda #0
        sta m_acc+1
        jsr mini_div
        lda m_ptr
        clc
        adc m_acc
        sta m_ptr
        lda m_ptr+1
        adc m_acc+1
        sta m_ptr+1
        ldx m_rem
        lda plot_mask,x
        ldy #0
        ora (m_ptr),y
        ora #$40
        sta (m_ptr),y
plot_done:
        rts

plot_mask:
        .byte $20,$10,$08,$04,$02,$01

; mini_text: back to the text screen, cleared.
mini_text:
        lda #$1A
        sta $BFDF
        jmp mini_cls
