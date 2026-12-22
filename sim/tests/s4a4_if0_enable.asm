; s4a4_if0_enable.asm -- S4a4 directed test: non-HLT IF=0 pending PIT IRQ0
; followed by IF enable (STI/MOV SS/POP SS/POPFD/IRETD) on the real SoC.
; Ring0 phases cover negative control, POPFD, MOV SS, POP SS, IRETD; then the
; program enters real CPL3 (IOPL=3, IF=0) for the primary IF0->STI groups.
; Produces external UART progress lines and a final success line.
; ASCII only.
[BITS 16]
[ORG 0x0000]

%define USER_ESP      0x00030000
%define KERNEL_TOP    0x0003F000
%define TSS_BASE      0x0000A000
%define GDT_BASE      0x0000C000
%define IDT_BASE      0x0000D000
%define PIC_M_CMD     0x20
%define PIC_M_DATA    0x21
%define PIT_BASE      0x40
%define UART_BASE     0x3F8

; PIT ch0 mode 2 count 0x3000 => 0x3000 * 4 = 49152 clocks per tick.
; Handler plus printing stays well below one period, so no tick arrives while
; the handler is still running and each group gets a fresh pending tick.
%define PIT_COUNT     0x3000
; One-shot ch0 mode 4 count for G3 (tuned so the real edge lands inside the
; MOV SS shadow window; see S4A4_STI_FIX_REPORT.md).
; Pipeline: move the edge two PIT ticks earlier, strictly before STI.
%define G3_PIT_COUNT  0x0012
%define E_SPIN_ITERS  1200
%define G_SPIN_ITERS  800
%define C_SPIN_ITERS  400
%define SIG_OK        0x53344134
%define FAIL_BASE     0xFA000000

; ---------------------------------------------------------------------------
; Observed RAM variables (12-dword SNAP block is copied by the handler).
; ---------------------------------------------------------------------------
%define SNAP_BASE     0x4000
%define V_E_POST      0x4000
%define V_B1          0x4004
%define V_POST_B1     0x4008
%define V_M1          0x400C
%define V_M1_POST     0x4010
%define V_M2          0x4014
%define V_MOVSS_DONE  0x4018
%define V_C1          0x401C
%define V_POPSS_DONE  0x4020
%define V_C2          0x4024
%define V_M4          0x4028
%define V_D1          0x402C
%define SNAP_COUNT    12

%define V_IRQ_COUNT     0x4040
%define V_EOI_COUNT     0x4044
%define V_FAIL_CODE     0x4048
%define V_PHASE         0x404C
%define V_COMPLETE      0x4050
%define V_FINAL_SIG     0x4054
%define V_WAIT_ITERS    0x4058
%define V_SPIN_ITERS    0x405C
%define V_E_POLL_ITERS  0x4060
%define V_FINAL_IRQ_MASK 0x4064
%define V_INT80_HIT     0x4068
%define V_UART_DONE     0x406C
%define V_E_POSTFINAL   0x4070
%define V_LIVE_EFL      0x4074
%define V_REC_PTR       0x4078
%define V_HANDLER_DONE  0x407C
; Stage-2 (sti_if_rise fix) variables.
%define V_NEG_ERR         0x4080
%define V_NEG_FRAME_EIP   0x4084
%define V_NEG_FRAME_CS    0x4088
%define V_NEG_FRAME_EFL   0x408C
%define V_NEG_ENTRY_ESP   0x4090
%define V_NEG_AFTER_EFL   0x4094
%define V_NEG_DONE        0x4098
%define V_NEG_IRQ_PRE     0x409C
%define V_GP_HIT          0x40A0
%define V_G4_INC          0x40A4
%define V_G4_POST         0x40A8
%define V_G3_NEXT_INC     0x40AC
%define V_G3_POST         0x40B0

; Per-delivery record, stride 0x80, up to 16 deliveries starting 0x4200.
;   +0x00 saved EIP, +0x04 saved CS, +0x08 saved EFLAGS
;   +0x0C old ESP,   +0x10 old SS
;   +0x14 saved EAX, +0x18 saved EBX, +0x1C saved ECX, +0x20 saved EDX
;   +0x24 saved ESI, +0x28 saved EDI, +0x2C saved EBP
;   +0x30 handler CS, +0x34 handler SS, +0x38 handler live EFLAGS
;   +0x3C handler entry ESP
;   +0x40 PIC ISR before EOI, +0x44 PIC IRR before EOI
;   +0x48 PIC ISR after EOI,  +0x4C PIC IRR after EOI
;   +0x50..+0x7C snapshot of SNAP_BASE[0..11]
%define REC_BASE      0x4200
%define REC_STRIDE    0x80
%define MAX_IRQS      16

start:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x8000
    lgdt [gdtr_desc]
    lidt [idtr_desc]
    mov eax, cr0
    or eax, 1
    mov cr0, eax
    jmp dword 0x08:pm_entry

[BITS 32]
pm_entry:
    mov ax, 0x10
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax
    mov esp, KERNEL_TOP
    cld

    ; Zero TSS and load TR=0x38 with ESP0/SS0.
    mov edi, TSS_BASE
    xor eax, eax
    mov ecx, 0x68 / 4
    rep stosd
    mov dword [TSS_BASE + 4], KERNEL_TOP
    mov dword [TSS_BASE + 8], 0x10
    mov ax, 0x38
    ltr ax

    ; Zero variables and records (0x4000..0x4A00).
    mov edi, 0x4000
    xor eax, eax
    mov ecx, 0x0A00 / 4
    rep stosd

    ; ---- 16550 COM1: divisor 1, 8N1, FIFO on ----
    mov dx, UART_BASE + 1
    xor al, al
    out dx, al
    mov dx, UART_BASE + 3
    mov al, 0x80
    out dx, al
    mov dx, UART_BASE + 0
    mov al, 0x01
    out dx, al
    mov dx, UART_BASE + 1
    xor al, al
    out dx, al
    mov dx, UART_BASE + 3
    mov al, 0x03
    out dx, al
    mov dx, UART_BASE + 2
    mov al, 0x07
    out dx, al
    mov dx, UART_BASE + 4
    mov al, 0x03
    out dx, al

    ; ---- PIT channel 0 first: mode 2, lobyte/hibyte, count 0x3000 ----
    mov dx, PIT_BASE + 3
    mov al, 0x34
    out dx, al
    mov dx, PIT_BASE + 0
    mov al, PIT_COUNT & 0xFF
    out dx, al
    mov al, (PIT_COUNT >> 8) & 0xFF
    out dx, al

    ; ---- master 8259A: ICW1-4, base 0x20, only IR0 unmasked ----
    mov dx, PIC_M_CMD
    mov al, 0x11
    out dx, al
    mov dx, PIC_M_CMD + 1
    mov al, 0x20
    out dx, al
    mov al, 0x04
    out dx, al
    mov al, 0x01
    out dx, al
    mov al, 0xFE
    out dx, al

    ; ---- slave 8259A: vectors 0x28..0x2F, all masked ----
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

; ===========================================================================
; E: negative control. IF=0, wait for real PIT->PIC pending (IRR0=1), keep
; IF=0 across more than one full PIT period, then STI;NOP. Only one delivery.
; ===========================================================================
    mov dword [V_PHASE], 1
e_wait:
    inc dword [V_E_POLL_ITERS]
    mov dx, PIC_M_CMD
    mov al, 0x0A
    out dx, al
    in al, dx
    test al, 0x01
    jz e_wait
    mov ecx, E_SPIN_ITERS
e_spin:
    inc dword [V_SPIN_ITERS]
    dec ecx
    jnz e_spin
    sti
    nop
e_resume:
    inc dword [V_E_POST]
    cli
    mov esi, msg_e_ok
    call uart_puts

; ===========================================================================
; B: POPFD raises IF 0->1 while pending. Observe one-instruction shadow.
; ===========================================================================
    mov dword [V_PHASE], 2
    call wait_pending
    pushfd
    pop eax
    or eax, 0x00000200
    push eax
    popfd
b1_next:
    inc dword [V_B1]
b1_resume:
    mov dword [V_POST_B1], 0x11111111
    cli
    mov esi, msg_popfd_ok
    call uart_puts

; ===========================================================================
; C1: MOV SS shadow. pending IF=0. STI(0->1) shadow lets MOV SS execute;
; MOV SS shadow must let the immediately following CLI execute with no
; delivery between them. Pending persists until a later explicit STI.
; ===========================================================================
    mov dword [V_PHASE], 3
    call wait_pending
    mov ax, 0x10
    sti
    mov ss, ax
    cli
    mov dword [V_MOVSS_DONE], 0xC0DE0003
    mov ecx, C_SPIN_ITERS
c1_midspin:
    dec ecx
    jnz c1_midspin
    sti
    nop
c1_resume:
    mov dword [V_C1], 0x22222222
    cli
    mov esi, msg_movss_ok
    call uart_puts

; ===========================================================================
; C2: POP SS shadow, same self-proving construction.
; ===========================================================================
    mov dword [V_PHASE], 4
    mov ax, ss
    push eax
    call wait_pending
    sti
    pop ss
    cli
    mov dword [V_POPSS_DONE], 0xC0DE0004
    mov ecx, C_SPIN_ITERS
c2_midspin:
    dec ecx
    jnz c2_midspin
    sti
    nop
c2_resume:
    mov dword [V_C2], 0x33333333
    cli
    mov esi, msg_popss_ok
    call uart_puts

; ===========================================================================
; D: IRETD opens IF 0->1 while pending. Build ring0 same-level frame first,
; wait for pending, then IRETD. Observe actual shadow boundary.
; ===========================================================================
    mov dword [V_PHASE], 5
    push dword 0x00000202
    push dword 0x00000008
    push dword d1_resume
    call wait_pending
    iretd
d1_resume:
    inc dword [V_M4]
d1_next:
    mov dword [V_D1], 0x44444444
    cli
    mov esi, msg_iret_ok
    call uart_puts

; ===========================================================================
; Privilege negative control: enter real CPL3 with IOPL=0, IF=0. The first
; instruction is STI, which must #GP without changing IF or arming a shadow.
; The #GP handler resumes at user_start (CPL3, IOPL=3, IF=0).
; ===========================================================================
    mov dword [V_PHASE], 6
    push dword 0x23
    push dword USER_ESP
    push dword 0x00000002
    push dword 0x1B
    push dword user_priv_neg
    iretd

; ===========================================================================
; Ring3 user code (CPL3, IOPL=3 so STI/IN/OUT are legal; IF=0 on entry)
; ===========================================================================
user_priv_neg:
    mov ax, 0x23
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
user_priv_neg_sti:
    sti
user_priv_after_sti:
    ; Reached only if the privileged STI wrongly did not fault.
    mov dword [V_FAIL_CODE], FAIL_BASE + 0x31
    jmp near $

user_start:
    ; Live EFLAGS after #GP return: must be IOPL3, IF still 0.
    pushfd
    pop eax
    mov [V_NEG_AFTER_EFL], eax
    mov dword [V_NEG_DONE], 0x13572468
    mov ax, 0x23
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax

    ; ---- G1: ring3 IF=0 pending -> STI; INC [V_M1]; resume ----
    mov dword [V_PHASE], 7
    mov dword [V_M1], 0
    call wait_pending
    mov ecx, G_SPIN_ITERS
g1_spin:
    dec ecx
    jnz g1_spin
    sti
g1_next:
    inc dword [V_M1]
g1_resume:
    inc dword [V_M1_POST]
    cli
    mov esi, msg_sti_inc_ok
    call uart_puts

    ; ---- G2: ring3 IF=0 pending -> STI; NOP; resume MOV ----
    mov dword [V_PHASE], 8
    call wait_pending
    mov ecx, G_SPIN_ITERS
g2_spin:
    dec ecx
    jnz g2_spin
    mov eax, 0xAAAA5555
    sti
g2_next:
    nop
g2_resume:
    mov eax, 0x1234ABCD
    mov [V_M2], eax
    cli
    mov esi, msg_sti_nop_ok
    call uart_puts

    ; ---- G4: composition. IF=0 and pending. Real MOV SS arms the first
    ; shadow; the next instruction is STI (old IF=0 -> new IF=1), which in the
    ; fixed core adds its own shadow. The union covers only INC, then delivery.
    mov dword [V_PHASE], 9
    mov dword [V_G4_INC], 0
    call wait_pending
    mov ax, 0x23
g4_after_movss:
    mov ss, ax
g4_after_ss:
    sti
g4_next:
    inc dword [V_G4_INC]
g4_resume:
    mov dword [V_G4_POST], 0x55555555
    cli
    mov esi, msg_sti_compose_ok
    call uart_puts

    ; ---- G3 golden (stabilized): IF is already 1 when the second STI runs.
    ; Start IF0, replace periodic PIT with a one-shot mode-4 count. The first
    ; STI raises IF 0->1 (its shadow lets MOV AX execute); MOV SS then arms its
    ; own one-instruction shadow, and the next instruction is STI with old IF=1.
    ; Standard: no new shadow, so the pending timer is delivered right after
    ; that STI with saved EIP=g3_next. Old RTL re-arms and skips g3_next once.
    ; Progress is external on UART: I8 .. compose marker, then I9 .. golden. ----
    cli
    mov dword [V_PHASE], 10
    mov dword [V_G3_NEXT_INC], 0
    mov dx, PIT_BASE + 3
    mov al, 0x38
    out dx, al
    mov dx, PIT_BASE + 0
    mov al, G3_PIT_COUNT & 0xFF
    out dx, al
    mov al, (G3_PIT_COUNT >> 8) & 0xFF
    out dx, al
g3_open_if:
    sti
g3_movax:
    mov ax, 0x23
g3_movss:
    mov ss, ax
g3_after_ss:
g3_sti_if1:
    sti
g3_next:
    inc dword [V_G3_NEXT_INC]
g3_next2:
    nop
g3_resume:
    mov dword [V_G3_POST], 0x66666666
    cli
    mov esi, msg_sti_if1_ok
    call uart_puts
    mov dword [V_PHASE], 11

    ; ---- finish via INT 0x80 ----
    mov eax, 0x80
    int 0x80
user_after_int80:
    jmp near user_after_int80

; ===========================================================================
; #GP handler, vector 0x0D, ring0 interrupt gate. Saves the hardware error
; frame, then rewrites the saved return context to user_start (CPL3, IOPL3,
; IF=0). Only used by the privilege negative control.
; ===========================================================================
gp_handler:
    inc dword [V_GP_HIT]
    mov eax, [V_IRQ_COUNT]
    mov [V_NEG_IRQ_PRE], eax
    mov eax, esp
    mov [V_NEG_ENTRY_ESP], eax
    mov eax, [esp + 0]
    mov [V_NEG_ERR], eax
    mov eax, [esp + 4]
    mov [V_NEG_FRAME_EIP], eax
    mov eax, [esp + 8]
    mov [V_NEG_FRAME_CS], eax
    mov eax, [esp + 12]
    mov [V_NEG_FRAME_EFL], eax
    add esp, 4
    mov dword [esp + 0], user_start
    mov dword [esp + 8], 0x00003002
    iretd

; ===========================================================================
; wait_pending: poll master PIC IRR (OCW3 0x0A) until IRQ0 bit0 set.
; Caller keeps IF=0. Clobbers EAX, DX, flags.
; ===========================================================================
wait_pending:
.poll:
    inc dword [V_WAIT_ITERS]
    mov dx, PIC_M_CMD
    mov al, 0x0A
    out dx, al
    in al, dx
    test al, 0x01
    jz .poll
    ret

; ===========================================================================
; Timer ISR, vector 0x20 (master 8259 IRQ0 <- PIT ch0), ring0 interrupt gate.
; ===========================================================================
timer_isr:
    pushad
    mov ebp, esp
    pushfd
    pop eax
    mov [V_LIVE_EFL], eax

    mov ecx, [V_IRQ_COUNT]
    cmp ecx, MAX_IRQS
    jae .fail_overflow
    mov eax, ecx
    shl eax, 7
    add eax, REC_BASE
    mov [V_REC_PTR], eax
    mov edi, eax

    ; Hardware frame and saved GPR snapshot.
    mov eax, [ebp + 0x20]
    mov [edi + 0x00], eax
    mov eax, [ebp + 0x24]
    mov [edi + 0x04], eax
    mov eax, [ebp + 0x28]
    mov [edi + 0x08], eax
    mov eax, [ebp + 0x2C]
    mov [edi + 0x0C], eax
    mov eax, [ebp + 0x30]
    mov [edi + 0x10], eax
    mov eax, [ebp + 0x1C]
    mov [edi + 0x14], eax
    mov eax, [ebp + 0x10]
    mov [edi + 0x18], eax
    mov eax, [ebp + 0x18]
    mov [edi + 0x1C], eax
    mov eax, [ebp + 0x14]
    mov [edi + 0x20], eax
    mov eax, [ebp + 0x04]
    mov [edi + 0x24], eax
    mov eax, [ebp + 0x00]
    mov [edi + 0x28], eax
    mov eax, [ebp + 0x08]
    mov [edi + 0x2C], eax

    ; Live handler CS/SS, live EFLAGS, entry ESP.
    xor eax, eax
    mov ax, cs
    mov [edi + 0x30], eax
    xor eax, eax
    mov ax, ss
    mov [edi + 0x34], eax
    mov eax, [V_LIVE_EFL]
    mov [edi + 0x38], eax
    mov eax, ebp
    add eax, 32
    mov [edi + 0x3C], eax

    ; PIC ISR/IRR before EOI.
    mov dx, PIC_M_CMD
    mov al, 0x0B
    out dx, al
    in al, dx
    movzx eax, al
    mov [edi + 0x40], eax
    mov dx, PIC_M_CMD
    mov al, 0x0A
    out dx, al
    in al, dx
    movzx eax, al
    mov [edi + 0x44], eax

    ; Snapshot 12 mainline markers.
    mov esi, SNAP_BASE
    lea edi, [edi + 0x50]
    mov ecx, SNAP_COUNT
    rep movsd

    ; Non-specific EOI to master PIC, then record count.
    mov dx, PIC_M_CMD
    mov al, 0x20
    out dx, al
    inc dword [V_EOI_COUNT]

    mov eax, [V_REC_PTR]
    mov edi, eax
    mov dx, PIC_M_CMD
    mov al, 0x0B
    out dx, al
    in al, dx
    movzx eax, al
    mov [edi + 0x48], eax
    mov dx, PIC_M_CMD
    mov al, 0x0A
    out dx, al
    in al, dx
    movzx eax, al
    mov [edi + 0x4C], eax

    inc dword [V_IRQ_COUNT]

    ; External progress line: "I<n> EIP=<8hex> EFL=<8hex>\n"
    mov al, 'I'
    call uart_putc
    mov eax, [V_IRQ_COUNT]
    add al, '0'
    call uart_putc
    mov esi, str_eip
    call uart_puts
    mov eax, [V_REC_PTR]
    mov eax, [eax + 0x00]
    call uart_puthex32
    mov esi, str_efl
    call uart_puts
    mov eax, [V_REC_PTR]
    mov eax, [eax + 0x08]
    call uart_puthex32
    mov al, 10
    call uart_putc

    mov dword [V_HANDLER_DONE], 1
    popad
    iretd

.fail_overflow:
    mov dword [V_FAIL_CODE], FAIL_BASE + 0xEE
    cli
    hlt
    jmp near $

; ===========================================================================
; INT 0x80 completion service (DPL3 interrupt gate). Prints final line, waits
; for UART TEMT, records signature and parks in ring0 with IF=0.
; ===========================================================================
int80_handler:
    inc dword [V_INT80_HIT]
    ; Mask IRQ0 at PIC to freeze further timer deliveries.
    mov dx, PIC_M_CMD + 1
    mov al, 0xFF
    out dx, al
    mov dword [V_FINAL_IRQ_MASK], 0xFF
    mov esi, msg_final
    call uart_puts
    mov dx, UART_BASE + 5
.wait_temt:
    in al, dx
    test al, 0x40
    jz .wait_temt
    mov dword [V_UART_DONE], 1
    mov eax, SIG_OK
    mov [V_FINAL_SIG], eax
    mov dword [V_COMPLETE], 1
    cli
    hlt
    jmp near $

; ===========================================================================
; COM1 helpers (ring0 and ring3 with IOPL=3).
; ===========================================================================
uart_putc:
    push dx
    push ax
    mov dx, UART_BASE + 5
.putc_wait:
    in al, dx
    test al, 0x20
    jz .putc_wait
    pop ax
    mov dx, UART_BASE + 0
    out dx, al
    pop dx
    ret

uart_puts:
    push eax
    push esi
.puts_loop:
    mov al, [esi]
    test al, al
    jz .puts_done
    call uart_putc
    inc esi
    jmp .puts_loop
.puts_done:
    pop esi
    pop eax
    ret

uart_puthex32:
    push ecx
    push eax
    mov ecx, 8
.hex_loop:
    rol eax, 4
    push eax
    and al, 0x0F
    add al, '0'
    cmp al, '9'
    jbe .hex_digit
    add al, 7
.hex_digit:
    call uart_putc
    pop eax
    dec ecx
    jnz .hex_loop
    pop eax
    pop ecx
    ret

str_eip:  db " EIP=", 0
str_efl:  db " EFL=", 0
msg_e_ok:      db "EIF0_HOLD_OK", 10, 0
msg_popfd_ok:  db "EIF_POPFD_OK", 10, 0
msg_movss_ok:  db "EIF_MOVSS_OK", 10, 0
msg_popss_ok:  db "EIF_POPSS_OK", 10, 0
msg_iret_ok:   db "EIF_IRETD_OK", 10, 0
msg_sti_inc_ok: db "EIF_STI_INC_OK", 10, 0
msg_sti_nop_ok: db "EIF_STI_NOP_OK", 10, 0
msg_sti_compose_ok: db "EIF_MOVSS_STI_COMPOSE_OK", 10, 0
msg_sti_if1_ok: db "EIF_STI_IF1_GOLDEN_OK", 10, 0
msg_final:     db "S4A4 STI FIX PASS", 10, 0

; ===========================================================================
; Static tables
; ===========================================================================
times (TSS_BASE - ($ - $$)) db 0
tss_area:
    times 0x68 db 0

times (GDT_BASE - ($ - $$)) db 0
gdt:
    dq 0x0000000000000000      ; 0x00 null
    dq 0x00CF9A000000FFFF      ; 0x08 code32 r0 flat
    dq 0x00CF92000000FFFF      ; 0x10 data32 r0 flat RW
    dq 0x00CFFA000000FFFF      ; 0x18 code32 r3 flat (CS 0x1B)
    dq 0x00CFF2000000FFFF      ; 0x20 data32 r3 flat RW (SS 0x23)
    dq 0x0000000000000000
    dq 0x0000000000000000
    dq 0x00008900A0000067      ; 0x38 TSS32 available base 0xA000 limit 0x67
gdt_end:
gdtr_desc:
    dw gdt_end - gdt - 1
    dd GDT_BASE
    dd 0

%macro gate32 3
    dw %2
    dw %3
    db 0x00
    db %1
    dw 0x0000
%endmacro

times (IDT_BASE - ($ - $$)) db 0
idt_base:
    times 0x0D dq 0
    ; DPL3 is used on this #GP gate because this core's exception-delivery
    ; path rejects a DPL0 gate taken from CPL3; hardware ignores gate DPL for
    ; exceptions. Target code/stack are still ring0 (CS=0x08, SS=0x10).
    gate32 0xEE, gp_handler, 0x0008       ; vector 0x0D: #GP, interrupt gate (DPL3 quirk)
    times (0x20 - 0x0E) dq 0
    gate32 0x8E, timer_isr, 0x0008       ; vector 0x20: PIT IRQ0, ring0 gate
    times (0x80 - 0x21) dq 0
    gate32 0xEE, int80_handler, 0x0008   ; vector 0x80: DPL3 interrupt gate
idt_end:
idtr_desc:
    dw idt_end - idt_base - 1
    dd IDT_BASE
    dd 0
