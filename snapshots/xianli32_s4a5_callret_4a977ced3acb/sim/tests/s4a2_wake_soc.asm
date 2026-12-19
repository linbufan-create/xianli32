; s4a2_wake_soc.asm -- S4a2-A directed test for the real bring-up SoC with
; WAKEABLE_HLT=1. Runs in protected mode, ring 0 only, on the real
; xianli32_core inside xianli32_soc. Programs the real 8259A master/slave and
; 8254 PIT channel 0 (mode 2, count 0x0300), enables IRQ0 only, then executes
; four separate HLT instructions. Each HLT must enter real sleep
; (sleeping_o=1, halted_o=0) and be woken by the next PIT->PIC IRQ0. The
; handler records ISR/IRR/EIP/CS/EFLAGS evidence, sends a non-specific EOI
; and IRETDs to the instruction following the HLT. After the fourth return
; the program masks interrupts and streams "S4A-WAKE PASS\n" on COM1.
; ASCI only.
[BITS 16]
[ORG 0x0000]

%define SEL_CODE 0x08
%define SEL_DATA 0x10
%define PIC_M_CMD 0x20
%define PIT_BASE  0x40
%define UART_BASE 0x3F8
; Count 0x0300 => one IRQ0 every 0x0300 * PIT_TICK_DIV(4) = 3072 clocks.
; The handler takes about 1350 clocks, so each period has one delivery, EOI,
; IRETD, main-line progress and then a real HLT sleep until the next tick.
%define PIT_COUNT 0x0300
%define MSG_LEN   14
%define SIG_OK    0x53414132

%macro fail 1
    mov dword [fail_code], %1
    mov eax, 0xBAD00000 + %1
    cli
    hlt
    jmp near $
%endmacro

start:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x7000
    lgdt [gdtr_desc]
    lidt [idtr_desc]
    mov eax, cr0
    or eax, 1
    mov cr0, eax
    jmp dword SEL_CODE:pm_entry

[BITS 32]
pm_entry:
    mov ax, SEL_DATA
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax
    mov esp, 0x00038000
    cld

    ; Observed state pinned at physical 0x0E00.
    mov dword [fail_code], 0
    mov dword [done_flag], 0
    mov dword [timer_count], 0
    mov dword [hlt_entries], 0
    mov dword [after_hlt_count], 0
    mov dword [uart_tx_count], 0
    mov dword [uart_done], 0
    mov dword [isr_eoi_count], 0
    mov dword [expect_hlt1], hlt1
    mov dword [expect_hlt2], hlt2
    mov dword [expect_hlt3], hlt3
    mov dword [expect_hlt4], hlt4
    mov dword [expect_after1], after_hlt1
    mov dword [expect_after2], after_hlt2
    mov dword [expect_after3], after_hlt3
    mov dword [expect_after4], after_hlt4

    ; ---- 16550 COM1 init: divisor 1, 8N1, FIFO on ----
    mov dx, UART_BASE + 1
    xor al, al
    out dx, al                  ; IER = 0
    mov dx, UART_BASE + 3
    mov al, 0x80
    out dx, al                  ; LCR: DLAB = 1
    mov dx, UART_BASE + 0
    mov al, 0x01
    out dx, al                  ; DLL = 1
    mov dx, UART_BASE + 1
    xor al, al
    out dx, al                  ; DLM = 0
    mov dx, UART_BASE + 3
    mov al, 0x03
    out dx, al                  ; LCR: 8N1, DLAB = 0
    mov dx, UART_BASE + 2
    mov al, 0x07
    out dx, al                  ; FCR: FIFO enable + clear RX/TX
    mov dx, UART_BASE + 4
    mov al, 0x03
    out dx, al                  ; MCR: DTR + RTS

    ; ---- PIT channel 0: mode 2, lobyte/hibyte, binary, count 0x0300 ----
    ; Program the PIT BEFORE the PIC is initialized. The PIT forces OUT high
    ; while its control/load bytes are written; those transient rising edges
    ; must not reach the 8259 edge detector. Master and slave ICW1 then clear
    ; IRR/ISR, so the only IRQ0 edge after setup is the first real period tick
    ; (0x0300 * PIT_TICK_DIV = 3072 clocks after the count is loaded).
    mov dx, PIT_BASE + 3
    mov al, 0x34
    out dx, al
    mov dx, PIT_BASE + 0
    mov al, PIT_COUNT & 0xFF
    out dx, al
    mov al, (PIT_COUNT >> 8) & 0xFF
    out dx, al

    ; ---- master 8259A: ICW1-4, vector base 0x20, slave on IR2, only IR0 ----
    ; ICW1 resets edge state and clears any stale IRR, so no spurious timer
    ; interrupt is pending when interrupts are enabled below.
    mov dx, PIC_M_CMD
    mov al, 0x11
    out dx, al
    mov dx, PIC_M_CMD + 1
    mov al, 0x20
    out dx, al                  ; ICW2
    mov al, 0x04
    out dx, al                  ; ICW3
    mov al, 0x01
    out dx, al                  ; ICW4
    mov al, 0xFE
    out dx, al                  ; OCW1: unmask IR0 only

    ; ---- slave 8259A: vectors 0x28..0x2F, every input masked ----
    mov dx, 0xA0
    mov al, 0x11
    out dx, al
    mov dx, 0xA1
    mov al, 0x28
    out dx, al
    mov al, 0x02
    out dx, al
    mov al, 0x01
    out dx, al
    mov al, 0xFF
    out dx, al

    mov dword [hlt_entries], 1
    sti
hlt1:
    hlt
after_hlt1:
    cmp dword [timer_count], 1
    je .ok1
    fail 1
.ok1:
    inc dword [after_hlt_count]
    cmp dword [after_hlt_count], 1
    je .ok1b
    fail 2
.ok1b:
    mov dword [hlt_entries], 2
hlt2:
    hlt
after_hlt2:
    cmp dword [timer_count], 2
    je .ok2
    fail 3
.ok2:
    inc dword [after_hlt_count]
    cmp dword [after_hlt_count], 2
    je .ok2b
    fail 4
.ok2b:
    mov dword [hlt_entries], 3
hlt3:
    hlt
after_hlt3:
    cmp dword [timer_count], 3
    je .ok3
    fail 5
.ok3:
    inc dword [after_hlt_count]
    cmp dword [after_hlt_count], 3
    je .ok3b
    fail 6
.ok3b:
    mov dword [hlt_entries], 4
hlt4:
    hlt
after_hlt4:
    cli
    cmp dword [timer_count], 4
    je .ok4
    fail 7
.ok4:
    inc dword [after_hlt_count]
    cmp dword [after_hlt_count], 4
    je .ok4b
    fail 8
.ok4b:

    ; ---- stream "S4A-WAKE PASS\n" on COM1 TXD, polling LSR.THRE ----
    mov esi, msg
    mov ecx, MSG_LEN
    mov dx, UART_BASE + 5
.send_next:
    in al, dx
    test al, 0x20
    jz .send_next
    mov dx, UART_BASE + 0
    mov al, [esi]
    out dx, al
    inc esi
    inc dword [uart_tx_count]
    mov dx, UART_BASE + 5
    dec ecx
    jnz .send_next
.wait_temt:
    in al, dx
    test al, 0x40
    jz .wait_temt
    mov dword [uart_done], 1
    mov dword [done_flag], 1
    mov eax, SIG_OK
success_halt:
    cli
    hlt
    jmp near success_halt

; ---------------------------------------------------------------------------
; Timer interrupt handler, vector 0x20 (master PIC IRQ0 <- PIT channel 0).
; On entry the core has switched to the interrupt gate and pushed
; EFLAGS/CS/EIP on the same ring-0 stack; after pushad:
;   [esp+32]=saved EIP, [esp+36]=saved CS, [esp+40]=saved EFLAGS.
; ---------------------------------------------------------------------------
timer_isr:
    pushad
    mov ecx, [timer_count]          ; delivery ordinal 0..3

    ; Master PIC ISR before EOI (OCW3 0x0B).
    mov dx, PIC_M_CMD
    mov al, 0x0B
    out dx, al
    in al, dx
    movzx eax, al
    mov [isr_seen_isr + ecx*4], eax

    ; Master PIC IRR before EOI (OCW3 0x0A).
    mov dx, PIC_M_CMD
    mov al, 0x0A
    out dx, al
    in al, dx
    movzx eax, al
    mov [isr_seen_irr + ecx*4], eax

    ; Saved interrupt frame.
    mov eax, [esp + 32]
    mov [isr_seen_eip + ecx*4], eax
    mov eax, [esp + 36]
    mov [isr_seen_cs + ecx*4], eax
    mov eax, [esp + 40]
    mov [isr_seen_efl + ecx*4], eax

    ; Handler entry ESP and live ring-0 CS/SS.
    mov eax, esp
    add eax, 32
    mov [isr_entry_esp_tab + ecx*4], eax
    mov [isr_entry_esp], eax
    xor eax, eax
    mov ax, cs
    mov [isr_handler_cs], eax
    xor eax, eax
    mov ax, ss
    mov [isr_handler_ss], eax
    pushfd
    pop eax
    mov [isr_live_efl], eax

    ; Non-specific EOI to the master PIC.
    mov dx, PIC_M_CMD
    mov al, 0x20
    out dx, al
    inc dword [isr_eoi_count]

    ; Master ISR after EOI.
    mov al, 0x0B
    out dx, al
    in al, dx
    movzx eax, al
    mov [isr_post_isr], eax

    ; Master IRR after EOI.
    mov dx, PIC_M_CMD
    mov al, 0x0A
    out dx, al
    in al, dx
    movzx eax, al
    mov [isr_post_irr], eax

    inc dword [timer_count]
    popad
    iretd

; ---------------------------------------------------------------------------
; GDT / IDT
; ---------------------------------------------------------------------------
align 8
gdt:
    dq 0x0000000000000000       ; 0x00 null
    dq 0x00CF9A000000FFFF       ; 0x08 code32 flat ring0
    dq 0x00CF92000000FFFF       ; 0x10 data32 flat ring0
gdt_end:

gdtr_desc:
    dw gdt_end - gdt - 1
    dd gdt

%macro gate 2
    ; All handlers live below 64 KiB, so the offset high word is zero.
    dw (%2), 0x0008, (%1 << 8), 0x0000
%endmacro

align 8
idt:
    times 0x20 dq 0
    gate 0x8E, timer_isr        ; vector 0x20: timer IRQ0
    times (0x100 - 0x21) dq 0
idt_end:

idtr_desc:
    dw idt_end - idt - 1
    dd idt

; ---------------------------------------------------------------------------
; Observed RAM variables pinned at physical 0x0E00 (dword each):
;   0x0E00 timer_count     0x0E04 fail_code       0x0E08 done_flag
;   0x0E0C hlt_entries     0x0E10 after_hlt_count 0x0E14 uart_tx_count
;   0x0E18 uart_done       0x0E1C isr_eoi_count   0x0E20 isr_entry_esp
;   0x0E24 isr_handler_cs  0x0E28 isr_handler_ss  0x0E2C isr_live_efl
;   0x0E30 isr_post_isr    0x0E34 isr_post_irr
;   0x0E38..0x0E44 expect_hlt1..4
;   0x0E48..0x0E54 expect_after1..4
;   0x0E58 isr_seen_eip[4] 0x0E68 isr_seen_cs[4]  0x0E78 isr_seen_efl[4]
;   0x0E88 isr_seen_isr[4] 0x0E98 isr_seen_irr[4] 0x0EA8 isr_entry_esp_tab[4]
;   0x0EB8 msg[14]
; ---------------------------------------------------------------------------
align 4
times (0x0E00 - ($ - $$)) db 0x00
timer_count:      dd 0
fail_code:        dd 0
done_flag:        dd 0
hlt_entries:      dd 0
after_hlt_count:  dd 0
uart_tx_count:    dd 0
uart_done:        dd 0
isr_eoi_count:    dd 0
isr_entry_esp:    dd 0
isr_handler_cs:   dd 0
isr_handler_ss:   dd 0
isr_live_efl:     dd 0
isr_post_isr:     dd 0
isr_post_irr:     dd 0
expect_hlt1:      dd 0
expect_hlt2:      dd 0
expect_hlt3:      dd 0
expect_hlt4:      dd 0
expect_after1:    dd 0
expect_after2:    dd 0
expect_after3:    dd 0
expect_after4:    dd 0
isr_seen_eip:     times 4 dd 0
isr_seen_cs:      times 4 dd 0
isr_seen_efl:     times 4 dd 0
isr_seen_isr:     times 4 dd 0
isr_seen_irr:     times 4 dd 0
isr_entry_esp_tab: times 4 dd 0
msg:              db "S4A-WAKE PASS", 10
image_end:
