; S4a5 CALL/RET boundary directed guest. Real xianli32_soc, protected mode.
; Near CALL/RET: true CPL3/IOPL3 via TSS. Far CALL/RETF: CPL0 same-ring.
; One mode-4 PIT one-shot per positive observation; counts are tuned from RAM
; cells at TUNE_BASE, preloaded by the top-level TB through the boot port.

[BITS 16]
[ORG 0]
%define UART_BASE 0x3F8
%define PIT_BASE  0x40
%define PIC_M    0x20
%define GDT_BASE 0xC000
%define IDT_BASE 0xD000
%define TSS_BASE 0xA000
%define KERNEL_TOP 0x3F000
%define R0_STACK 0x38000
%define USER_ESP 0x30000
%define USER_SAFE 0x2F000
%define OLD_TOP 0x11223344

; records / variables / tuning cells, all above program image and below stacks
%define REC_BASE 0x20000
%define REC_STRIDE 0x80
%define V 0x21000
%define V_PHASE (V+0x00)
%define V_IRQ_COUNT (V+0x04)
%define V_EOI_COUNT (V+0x08)
%define V_CUR_MARK_PTR (V+0x0C)
%define V_REC_PTR (V+0x10)
%define V_H_EFL (V+0x14)
%define V_SCRATCH (V+0x18)
%define V_IF1_NOPIT_ITERS (V+0x1C)
%define V_IF1_NOPIT_IRQ (V+0x20)
%define TUNE_BASE 0x22000
%define V_FF_MEM_TARGET (V+0x180)
%define V_GOT_GP (V+0x184)
%define V_DONE (V+0x188)

%macro PROG_PIT_FIXED 1
    mov dx, PIT_BASE + 3
    mov al, 0x30
    out dx, al
    mov dx, PIT_BASE + 0
    mov al, (%1) & 0xFF
    out dx, al
    mov al, ((%1) >> 8) & 0xFF
    out dx, al
%endmacro

%macro PROG_PIT_TUNE 1
    mov dx, PIT_BASE + 3
    mov al, 0x30
    out dx, al
    mov dx, PIT_BASE + 0
    mov ax, [TUNE_BASE + 4 * (%1)]
    out dx, al
    mov al, ah
    out dx, al
%endmacro

%macro WAIT_IRQ 1
%%wait:
    mov eax, [V_IRQ_COUNT]
    cmp eax, %1
    jb %%wait
%endmacro

%macro PIC_IRR_ISR 0
    mov dx, PIC_M
    mov al, 0x0A
    out dx, al
    in al, dx
    movzx ebx, al
    mov dx, PIC_M
    mov al, 0x0B
    out dx, al
    in al, dx
    movzx eax, al
%endmacro

; ring0 far markers
%define M_IF1_POST 0x21100
%define M_9A_CALLEE 0x21104
%define M_9A_RET 0x21108
%define M_9A_OBS_ESP 0x2110C
%define M_9A_SLOT0 0x21110
%define M_9A_SLOT1 0x21114
%define M_9A_SLOT2 0x21118
%define M_9A_OBS_CS 0x2111C
%define M_9A_AFTER_ESP 0x21120
%define M_CB_INNER 0x21124
%define M_CB_INNER_ESP 0x21128
%define M_CB_OUTER 0x2112C
%define M_CB_OUTER_ESP 0x21130
%define M_CA10_INNER 0x21134
%define M_CA10_INNER_ESP 0x21138
%define M_CA10_OUTER 0x2113C
%define M_CA10_OUTER_ESP 0x21140
%define M_CA100_INNER 0x21144
%define M_CA100_INNER_ESP 0x21148
%define M_CA100_OUTER 0x2114C
%define M_CA100_OUTER_ESP 0x21150
%define M_NEG0_CALLEE 0x21154
%define M_NEG0_CALLEE_ESP 0x21158
%define M_NEG0_SLOT0 0x2115C
%define M_NEG0_SLOT1 0x21160
%define M_NEG0_POST 0x21164
%define M_NEG0_OBS_ESP 0x21168
%define M_NEG0_IRQ_BEFORE (V+0x40)
%define M_NEG0_EOI_BEFORE (V+0x44)
%define M_NEG0_IRR_STILL (V+0x48)
%define M_NEG0_ISR (V+0x4C)
%define M_NEG0_POST_IRQ (V+0x50)
%define M_NEG0_POST_EOI (V+0x54)

; ring3 near markers
%define M_E8_CALLEE 0x21200
%define M_E8_RET 0x21204
%define M_E8_OBS_ESP 0x21208
%define M_E8_SLOT0 0x2120C
%define M_E8_SLOT1 0x21210
%define M_E8_AFTER_ESP 0x21214
%define M_FFR_CALLEE 0x21218
%define M_FFR_RET 0x2121C
%define M_FFR_OBS_ESP 0x21220
%define M_FFR_SLOT0 0x21224
%define M_FFR_SLOT1 0x21228
%define M_FFR_AFTER_ESP 0x2122C
%define M_FFM_CALLEE 0x21230
%define M_FFM_RET 0x21234
%define M_FFM_OBS_ESP 0x21238
%define M_FFM_SLOT0 0x2123C
%define M_FFM_SLOT1 0x21240
%define M_FFM_AFTER_ESP 0x21244
%define M_C3_RET 0x21248
%define M_C3_OBS_ESP 0x2124C
%define M_C3_SLOT0 0x21250
%define M_C3_SLOT1 0x21254
%define M_C210_RET 0x21258
%define M_C210_OBS_ESP 0x2125C
%define M_C210_SKIP0 0x21260
%define M_C210_SKIP1 0x21264
%define M_C210_SKIP3 0x21268
%define M_C210_FRAME 0x2126C
%define M_C2100_RET 0x21270
%define M_C2100_OBS_ESP 0x21274
%define M_C2100_SKIP0 0x21278
%define M_C2100_MID 0x2127C
%define M_C2100_LAST 0x21280
%define M_C2100_FRAME 0x21284
%define M_PRE_E8_CALLEE 0x21288
%define M_PRE_E8_RET 0x2128C
%define M_PRE_E8_OBS_ESP 0x21290
%define M_PRE_E8_SLOT0 0x21294
%define M_PRE_E8_SLOT1 0x21298
%define M_PRE_E8_AFTER_ESP 0x2129C
%define M_PRE_C3_RET 0x212A0
%define M_PRE_C3_OBS_ESP 0x212A4
%define M_PRE_C3_SLOT0 0x212A8
%define M_PRE_C3_POPPED 0x212AC
%define M_NEG3_CALLEE 0x212B0
%define M_NEG3_CALLEE_ESP 0x212B4
%define M_NEG3_CALLEE_SLOT0 0x212B8
%define M_NEG3_CALLEE_SLOT1 0x212BC
%define M_NEG3_CALL_RET 0x212C0
%define M_NEG3_C2_RET 0x212C4
%define M_NEG3_C2_OBS_ESP 0x212C8
%define M_NEG3_C2_SKIP 0x212CC
%define M_NEG3_IRQ_BEFORE (V+0x60)
%define M_NEG3_EOI_BEFORE (V+0x64)
%define M_NEG3_IRR_STILL (V+0x68)
%define M_NEG3_ISR (V+0x6C)
%define M_NEG3_POST_IRQ (V+0x70)
%define M_NEG3_POST_EOI (V+0x74)
%define M_NEG3_RESUME (V+0x78)

start:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x8000
    ; LGDT below names linear base GDT_BASE=0xC000; populate that physical
    ; area from the in-image template before loading the table register.
    mov si, gdt_base
    mov di, GDT_BASE
    mov cx, (gdt_end - gdt_base) / 2
    cld
    rep movsw
    lgdt [gdtr_desc]
    lidt [idtr_desc]
    mov eax, cr0
    or eax, 1
    mov cr0, eax
    jmp dword 0x08:pm_entry

align 16
gdt_base:
    dq 0
    dq 0x00CF9A000000FFFF
    dq 0x00CF92000000FFFF
    dq 0x00CFFA000000FFFF
    dq 0x00CFF2000000FFFF
    dq 0
    dq 0
    dq 0x00008900A0000067
    dq 0x00CF9A000000FFFF
gdt_end:
gdtr_desc:
    dw gdt_end - gdt_base - 1
    dd GDT_BASE
    dw 0
idtr_desc:
    dw 0x7FF
    dd IDT_BASE
    dw 0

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

    mov edi, TSS_BASE
    xor eax, eax
    mov ecx, 0x68 / 4
    rep stosd
    mov dword [TSS_BASE + 4], KERNEL_TOP
    mov dword [TSS_BASE + 8], 0x10
    mov ax, 0x38
    ltr ax

    mov edi, GDT_BASE
    mov esi, gdt_base
    mov ecx, (gdt_end - gdt_base) / 4
    rep movsd

    mov edi, IDT_BASE
    mov ecx, 0x800 / 4
    xor eax, eax
    rep stosd
    ; 32-bit interrupt gates: [off15:0 | sel<<16], [zero | attr<<8 | off31:16].
    mov eax, gp_handler
    mov word [IDT_BASE + 0x0D * 8 + 0], ax
    mov word [IDT_BASE + 0x0D * 8 + 2], 0x0008
    mov word [IDT_BASE + 0x0D * 8 + 4], 0x8E00
    shr eax, 16
    mov word [IDT_BASE + 0x0D * 8 + 6], ax
    mov eax, timer_isr
    mov word [IDT_BASE + 0x20 * 8 + 0], ax
    mov word [IDT_BASE + 0x20 * 8 + 2], 0x0008
    mov word [IDT_BASE + 0x20 * 8 + 4], 0x8E00
    shr eax, 16
    mov word [IDT_BASE + 0x20 * 8 + 6], ax
    mov eax, int80_handler
    mov word [IDT_BASE + 0x80 * 8 + 0], ax
    mov word [IDT_BASE + 0x80 * 8 + 2], 0x0008
    mov word [IDT_BASE + 0x80 * 8 + 4], 0xEE00
    shr eax, 16
    mov word [IDT_BASE + 0x80 * 8 + 6], ax

    mov edi, V
    xor eax, eax
    mov ecx, 0x400 / 4
    rep stosd
    mov dword [V_CUR_MARK_PTR], V_IF1_NOPIT_IRQ

    ; 16550 COM1: divisor 1, 8N1, FIFO on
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

    ; master 8259A base 0x20, only IR0 unmasked; PIT not started yet
    mov dx, PIC_M
    mov al, 0x11
    out dx, al
    mov dx, PIC_M + 1
    mov al, 0x20
    out dx, al
    mov al, 0x04
    out dx, al
    mov al, 0x01
    out dx, al
    mov al, 0xFE
    out dx, al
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

    ; ---- negative control: IF=1, no PIT started, PIC masked sources ----
    sti
    nop
    mov ecx, 300
.if1_spin:
    inc dword [V_IF1_NOPIT_ITERS]
    dec ecx
    jnz .if1_spin
    mov eax, [V_IRQ_COUNT]
    mov [M_IF1_POST], eax
    cli
    mov esi, msg_if1_nopit_ok
    call uart_puts

; ===========================================================================
; CPL0 same-ring far CALL 9A internal hit (expected IRQ record 0)
; ===========================================================================
    cli
    mov dword [V_PHASE], 10
    mov dword [V_CUR_MARK_PTR], M_9A_CALLEE
    mov esp, R0_STACK
    mov dword [R0_STACK], OLD_TOP
    PROG_PIT_TUNE 6
    sti
    nop
    nop
    nop
r0_call9a_instr:
    call 0x40:r0_9a_callee
r0_9a_after_call:
    inc dword [M_9A_RET]
    mov [M_9A_AFTER_ESP], esp
    WAIT_IRQ 1
    mov esi, msg_r0_9a_ok
    call uart_puts

; ===========================================================================
; CPL0 far RETF CB internal hit inside nested far frames (record 1)
; ===========================================================================
    cli
    mov dword [V_PHASE], 11
    mov dword [V_CUR_MARK_PTR], M_CB_INNER
    mov esp, R0_STACK
    mov dword [R0_STACK], OLD_TOP
    PROG_PIT_TUNE 7
    sti
    nop
    nop
    nop
    call 0x40:r0_cb_driver
r0_cb_outer_after:
    inc dword [M_CB_OUTER]
    mov [M_CB_OUTER_ESP], esp
    WAIT_IRQ 2
    mov esi, msg_r0_cb_ok
    call uart_puts

; ===========================================================================
; CPL0 far RETF imm16=0x0010 internal hit, real nested args (record 2)
; ===========================================================================
    cli
    mov dword [V_PHASE], 12
    mov dword [V_CUR_MARK_PTR], M_CA10_INNER
    mov esp, R0_STACK
    mov dword [R0_STACK], OLD_TOP
    PROG_PIT_TUNE 8
    sti
    nop
    nop
    nop
    call 0x40:r0_ca10_driver
r0_ca10_outer_after:
    inc dword [M_CA10_OUTER]
    mov [M_CA10_OUTER_ESP], esp
    WAIT_IRQ 3
    mov esi, msg_r0_ca10_ok
    call uart_puts

; ===========================================================================
; CPL0 far RETF imm16=0x0100 internal hit, zero-extension check (record 3)
; ===========================================================================
    cli
    mov dword [V_PHASE], 13
    mov dword [V_CUR_MARK_PTR], M_CA100_INNER
    mov esp, R0_STACK
    mov dword [R0_STACK], OLD_TOP
    PROG_PIT_TUNE 9
    sti
    nop
    nop
    nop
    call 0x40:r0_ca100_driver
r0_ca100_outer_after:
    inc dword [M_CA100_OUTER]
    mov [M_CA100_OUTER_ESP], esp
    WAIT_IRQ 4
    mov esi, msg_r0_ca100_ok
    call uart_puts

; ===========================================================================
; Negative: CPL0 IF=0, real PIT pending (IRR0=1), far CALL + RETF retire.
; No ACK/EOI; pending still set; then STI;NOP cleanup delivers exactly once.
; ===========================================================================
    cli
    mov dword [V_PHASE], 14
    mov dword [V_CUR_MARK_PTR], M_NEG0_POST
    mov esp, R0_STACK
    mov dword [R0_STACK], OLD_TOP
    PROG_PIT_FIXED 0x40
    call wait_pending
    mov eax, [V_IRQ_COUNT]
    mov [M_NEG0_IRQ_BEFORE], eax
    mov eax, [V_EOI_COUNT]
    mov [M_NEG0_EOI_BEFORE], eax
r0_neg_call_instr:
    call 0x40:r0_neg_callee
r0_neg_after_call:
    mov [M_NEG0_OBS_ESP], esp
    inc dword [M_NEG0_POST]
    PIC_IRR_ISR
    mov [M_NEG0_IRR_STILL], ebx
    mov [M_NEG0_ISR], eax
    mov eax, [V_IRQ_COUNT]
    mov [M_NEG0_POST_IRQ], eax
    mov eax, [V_EOI_COUNT]
    mov [M_NEG0_POST_EOI], eax
    sti
    nop
r0_neg_resume:
    WAIT_IRQ 5
    mov esi, msg_neg0_ok
    call uart_puts

; ===========================================================================
; Enter true CPL3 (SS=0x23 ESP=0x30000, CS=0x1B, EFLAGS=IF|IOPL3|2)
; Outer IRETD opens IF legacy shadow; user_start first NOP consumes it.
; ===========================================================================
    push dword 0x23
    push dword USER_ESP
    push dword 0x3202
    push dword 0x1B
    push dword user_start
    iretd

[BITS 32]
user_start:
    nop
    ; ---- R3 E8 internal (record 5) ----
    mov dword [V_PHASE], 20
    mov dword [V_CUR_MARK_PTR], M_E8_CALLEE
    mov esp, USER_ESP
    mov dword [USER_ESP], OLD_TOP
    PROG_PIT_TUNE 0
    nop
    nop
    nop
r3_e8_call_instr:
    call r3_e8_callee
r3_e8_after_call:
    inc dword [M_E8_RET]
    mov [M_E8_AFTER_ESP], esp
    WAIT_IRQ 6
    mov esi, msg_r3_e8_ok
    call uart_puts

    ; ---- R3 FF /2 register internal (record 6) ----
    mov dword [V_PHASE], 21
    mov dword [V_CUR_MARK_PTR], M_FFR_CALLEE
    mov esp, USER_ESP
    mov dword [USER_ESP], OLD_TOP
    PROG_PIT_TUNE 1
    mov eax, r3_ffreg_callee
    nop
    nop
    nop
r3_ffreg_call_instr:
    call eax
r3_ffreg_after_call:
    inc dword [M_FFR_RET]
    mov [M_FFR_AFTER_ESP], esp
    WAIT_IRQ 7
    mov esi, msg_r3_ffr_ok
    call uart_puts

    ; ---- R3 FF /2 memory internal (record 7) ----
    mov dword [V_PHASE], 22
    mov dword [V_CUR_MARK_PTR], M_FFM_CALLEE
    mov esp, USER_ESP
    mov dword [USER_ESP], OLD_TOP
    mov dword [V_FF_MEM_TARGET], r3_ffmem_callee
    PROG_PIT_TUNE 2
    nop
    nop
    nop
r3_ffmem_call_instr:
    call dword [V_FF_MEM_TARGET]
r3_ffmem_after_call:
    inc dword [M_FFM_RET]
    mov [M_FFM_AFTER_ESP], esp
    WAIT_IRQ 8
    mov esi, msg_r3_ffm_ok
    call uart_puts

    ; ---- R3 RET C3 internal (record 8) ----
    mov dword [V_PHASE], 23
    mov dword [V_CUR_MARK_PTR], M_C3_RET
    mov esp, USER_ESP
    mov dword [USER_ESP], r3_c3_target
    mov dword [USER_ESP + 4], 0xA5A5C3C3
    PROG_PIT_TUNE 3
    nop
    nop
    nop
r3_c3_ret_instr:
    ret
r3_c3_target:
    inc dword [M_C3_RET]
    mov [M_C3_OBS_ESP], esp
    mov eax, [USER_ESP]
    mov [M_C3_SLOT0], eax
    mov eax, [USER_ESP + 4]
    mov [M_C3_SLOT1], eax
    mov esp, USER_SAFE
    WAIT_IRQ 9
    mov esi, msg_r3_c3_ok
    call uart_puts

    ; ---- R3 RET imm16=0x0010 internal (record 9) ----
    mov dword [V_PHASE], 24
    mov dword [V_CUR_MARK_PTR], M_C210_RET
    mov esp, USER_ESP
    mov dword [USER_ESP], r3_c210_target
    mov dword [USER_ESP + 4], 0x10101010
    mov dword [USER_ESP + 8], 0x20202020
    mov dword [USER_ESP + 12], 0x30303030
    mov dword [USER_ESP + 16], 0x40404040
    PROG_PIT_TUNE 4
    nop
    nop
    nop
r3_c210_ret_instr:
    ret 0x10
r3_c210_target:
    inc dword [M_C210_RET]
    mov [M_C210_OBS_ESP], esp
    mov eax, [USER_ESP]
    mov [M_C210_FRAME], eax
    mov eax, [USER_ESP + 4]
    mov [M_C210_SKIP0], eax
    mov eax, [USER_ESP + 8]
    mov [M_C210_SKIP1], eax
    mov eax, [USER_ESP + 16]
    mov [M_C210_SKIP3], eax
    mov esp, USER_SAFE
    WAIT_IRQ 10
    mov esi, msg_r3_c210_ok
    call uart_puts

    ; ---- R3 RET imm16=0x0100 internal (record 10) ----
    mov dword [V_PHASE], 25
    mov dword [V_CUR_MARK_PTR], M_C2100_RET
    mov esp, USER_ESP
    mov dword [USER_ESP], r3_c2100_target
    mov dword [USER_ESP + 4], 0x11111111
    mov dword [USER_ESP + 0x84], 0x84848484
    mov dword [USER_ESP + 0x100], 0xCAFEBABE
    PROG_PIT_TUNE 5
    nop
    nop
    nop
r3_c2100_ret_instr:
    ret 0x100
r3_c2100_target:
    inc dword [M_C2100_RET]
    mov [M_C2100_OBS_ESP], esp
    mov eax, [USER_ESP]
    mov [M_C2100_FRAME], eax
    mov eax, [USER_ESP + 4]
    mov [M_C2100_SKIP0], eax
    mov eax, [USER_ESP + 0x84]
    mov [M_C2100_MID], eax
    mov eax, [USER_ESP + 0x100]
    mov [M_C2100_LAST], eax
    mov esp, USER_SAFE
    WAIT_IRQ 11
    mov esi, msg_r3_c2100_ok
    call uart_puts

    ; ---- pre-instruction boundary control: CALL E8 (record 11) ----
    mov dword [V_PHASE], 26
    mov dword [V_CUR_MARK_PTR], M_PRE_E8_CALLEE
    mov esp, USER_ESP
    mov dword [USER_ESP], OLD_TOP
    mov dword [V_SCRATCH], 0x76543210
    PROG_PIT_TUNE 10
    nop
    nop
    nop
    mov edx, [V_SCRATCH]
pre_e8_call_instr:
    call pre_e8_callee
pre_e8_after_call:
    inc dword [M_PRE_E8_RET]
    mov [M_PRE_E8_AFTER_ESP], esp
    WAIT_IRQ 12
    mov esi, msg_pre_e8_ok
    call uart_puts

    ; ---- pre-instruction boundary control: RET C3 (record 12) ----
    mov dword [V_PHASE], 27
    mov dword [V_CUR_MARK_PTR], M_PRE_C3_RET
    mov esp, USER_ESP
    mov dword [USER_ESP], pre_c3_target
    mov dword [USER_ESP + 4], 0xA5A5C3C4
    mov dword [V_SCRATCH], 0x89ABCDEF
    PROG_PIT_TUNE 11
    nop
    nop
    nop
    mov edx, [V_SCRATCH]
pre_c3_ret_instr:
    ret
pre_c3_target:
    inc dword [M_PRE_C3_RET]
    mov [M_PRE_C3_OBS_ESP], esp
    mov eax, [USER_ESP]
    mov [M_PRE_C3_POPPED], eax
    mov eax, [USER_ESP + 4]
    mov [M_PRE_C3_SLOT0], eax
    mov esp, USER_SAFE
    WAIT_IRQ 13
    mov esi, msg_pre_c3_ok
    call uart_puts

    ; =======================================================================
    ; Ring3 negative: IF=0, real tick pending, near CALL E8 + RET C2 complete.
    ; Record 13 must be the later STI cleanup, after IRR0 stayed pending.
    ; =======================================================================
    cli
    mov dword [V_PHASE], 30
    mov dword [V_CUR_MARK_PTR], M_NEG3_CALL_RET
    mov esp, USER_ESP
    mov dword [USER_ESP], OLD_TOP
    ; Keep the IRQ pending through 50 retirements with the faster poll loop.
    PROG_PIT_FIXED 0x36
    call wait_pending
    mov eax, [V_IRQ_COUNT]
    mov [M_NEG3_IRQ_BEFORE], eax
    mov eax, [V_EOI_COUNT]
    mov [M_NEG3_EOI_BEFORE], eax
r3_neg_e8_call_instr:
    call r3_neg_callee
r3_neg_after_call:
    inc dword [M_NEG3_CALL_RET]
    ; manual near RET imm16=0x10 while the same tick stays pending
    mov esp, USER_ESP
    mov dword [USER_ESP], r3_neg_c2_target
    mov dword [USER_ESP + 4], 0x13572468
    mov dword [USER_ESP + 0x10], 0x24681357
r3_neg_c2_ret_instr:
    ret 0x10
r3_neg_c2_target:
    inc dword [M_NEG3_C2_RET]
    mov [M_NEG3_C2_OBS_ESP], esp
    mov eax, [USER_ESP + 4]
    mov [M_NEG3_C2_SKIP], eax
    mov esp, USER_SAFE
    PIC_IRR_ISR
    mov [M_NEG3_IRR_STILL], ebx
    mov [M_NEG3_ISR], eax
    mov eax, [V_IRQ_COUNT]
    mov [M_NEG3_POST_IRQ], eax
    mov eax, [V_EOI_COUNT]
    mov [M_NEG3_POST_EOI], eax
    sti
    nop
r3_neg_resume:
    mov dword [M_NEG3_RESUME], 1
    WAIT_IRQ 14
    mov esi, msg_neg3_ok
    call uart_puts

    ; finish through software INT 0x80; pending must be empty here
    mov eax, 0x80
    int 0x80
.after_int80:
    jmp .after_int80

; ===========================================================================
; CPL3 callees / return targets. First executed instruction of each target is
; INC [marker]; handler snapshots that marker at entry (must still be 0).
; ===========================================================================
r3_e8_callee:
    inc dword [M_E8_CALLEE]
    mov [M_E8_OBS_ESP], esp
    mov eax, [esp]
    mov [M_E8_SLOT0], eax
    mov eax, [esp + 4]
    mov [M_E8_SLOT1], eax
    ret
r3_ffreg_callee:
    inc dword [M_FFR_CALLEE]
    mov [M_FFR_OBS_ESP], esp
    mov eax, [esp]
    mov [M_FFR_SLOT0], eax
    mov eax, [esp + 4]
    mov [M_FFR_SLOT1], eax
    ret
r3_ffmem_callee:
    inc dword [M_FFM_CALLEE]
    mov [M_FFM_OBS_ESP], esp
    mov eax, [esp]
    mov [M_FFM_SLOT0], eax
    mov eax, [esp + 4]
    mov [M_FFM_SLOT1], eax
    ret
pre_e8_callee:
    inc dword [M_PRE_E8_CALLEE]
    mov [M_PRE_E8_OBS_ESP], esp
    mov eax, [esp]
    mov [M_PRE_E8_SLOT0], eax
    mov eax, [esp + 4]
    mov [M_PRE_E8_SLOT1], eax
    ret
r3_neg_callee:
    inc dword [M_NEG3_CALLEE]
    mov [M_NEG3_CALLEE_ESP], esp
    mov eax, [esp]
    mov [M_NEG3_CALLEE_SLOT0], eax
    mov eax, [esp + 4]
    mov [M_NEG3_CALLEE_SLOT1], eax
    ret

; ===========================================================================
; CPL0 far helpers and callees
; ===========================================================================
r0_9a_callee:
    inc dword [M_9A_CALLEE]
    mov [M_9A_OBS_ESP], esp
    mov eax, [esp]
    mov [M_9A_SLOT0], eax
    mov eax, [esp + 4]
    mov [M_9A_SLOT1], eax
    mov eax, [esp + 8]
    mov [M_9A_SLOT2], eax
    xor eax, eax
    mov ax, cs
    mov [M_9A_OBS_CS], eax
    retf

r0_cb_driver:
    call 0x40:r0_cb_callee
r0_cb_inner_return:
    inc dword [M_CB_INNER]
    mov [M_CB_INNER_ESP], esp
    retf
r0_cb_callee:
r0_cb_retf_instr:
    retf

r0_ca10_driver:
    sub esp, 0x10
    mov dword [esp + 0x00], 0xA10A10A0
    mov dword [esp + 0x04], 0xA10A10A4
    mov dword [esp + 0x08], 0xA10A10A8
    mov dword [esp + 0x0C], 0xA10A10AC
    call 0x40:r0_ca10_callee
r0_ca10_inner_return:
    inc dword [M_CA10_INNER]
    mov [M_CA10_INNER_ESP], esp
    retf
r0_ca10_callee:
r0_ca10_retf_instr:
    retf 0x10

r0_ca100_driver:
    sub esp, 0x100
    mov dword [esp + 0x000], 0xB1000000
    mov dword [esp + 0x080], 0xB1000080
    mov dword [esp + 0x0FC], 0xB10000FC
    call 0x40:r0_ca100_callee
r0_ca100_inner_return:
    inc dword [M_CA100_INNER]
    mov [M_CA100_INNER_ESP], esp
    retf
r0_ca100_callee:
r0_ca100_retf_instr:
    retf 0x100

r0_neg_callee:
    inc dword [M_NEG0_CALLEE]
    mov [M_NEG0_CALLEE_ESP], esp
    mov eax, [esp]
    mov [M_NEG0_SLOT0], eax
    mov eax, [esp + 4]
    mov [M_NEG0_SLOT1], eax
    retf

; ===========================================================================
; Helper: poll real master PIC IRR0 until pending. IF is 0 at all callers.
; ===========================================================================
wait_pending:
    mov dx, PIC_M
.wp:
    mov al, 0x0A
    out dx, al
    in al, dx
    test al, 0x01
    jz .wp
    ret

; ===========================================================================
; #GP vector 0x0D: should not occur in this guest; print marker then final.
; ===========================================================================
gp_handler:
    mov esi, msg_gp_unexpected
    call uart_puts
    mov dx, PIC_M + 1
    mov al, 0xFF
    out dx, al
    mov dword [V_GOT_GP], 1
    jmp final_halt

; ===========================================================================
; Timer IRQ0 vector 0x20. Hardware switched stack only when saved CS RPL=3.
; DS/ES are never modified in this handler (original same-ring values kept).
; ===========================================================================
timer_isr:
    pushad
    mov ebp, esp
    pushfd
    pop eax
    mov [V_H_EFL], eax

    mov eax, [V_IRQ_COUNT]
    inc dword [V_IRQ_COUNT]
    shl eax, 7
    add eax, REC_BASE
    mov edi, eax
    mov [V_REC_PTR], eax
    mov eax, [V_H_EFL]
    mov [edi + 0x14], eax
    lea eax, [ebp + 0x20]
    mov [edi + 0x18], eax
    mov [edi + 0x1C], ebp

    mov eax, [ebp + 0x20]
    mov [edi + 0x00], eax
    mov eax, [ebp + 0x24]
    mov [edi + 0x04], eax
    mov eax, [ebp + 0x28]
    mov [edi + 0x08], eax
    mov eax, [ebp + 0x24]
    and eax, 3
    jz .same_ring
    mov dword [edi + 0x20], 1
    mov eax, [ebp + 0x2C]
    mov [edi + 0x0C], eax
    mov eax, [ebp + 0x30]
    mov [edi + 0x10], eax
    jmp .frame_done
.same_ring:
    mov dword [edi + 0x20], 0
    lea eax, [ebp + 0x2C]
    mov [edi + 0x0C], eax
    xor eax, eax
    mov ax, ss
    mov [edi + 0x10], eax
.frame_done:
    mov ebx, [edi + 0x0C]
    mov eax, [ebx]
    mov [edi + 0x4C], eax
    mov eax, [ebx + 4]
    mov [edi + 0x50], eax
    mov eax, [ebx + 8]
    mov [edi + 0x54], eax
    mov eax, [ebx + 12]
    mov [edi + 0x58], eax

    xor eax, eax
    mov ax, ds
    mov [edi + 0x34], eax
    mov ax, es
    mov [edi + 0x38], eax
    mov eax, [V_CUR_MARK_PTR]
    mov [edi + 0x3C], eax
    mov ebx, eax
    mov eax, [ebx]
    mov [edi + 0x40], eax
    mov eax, [V_EOI_COUNT]
    mov [edi + 0x44], eax
    mov eax, [V_PHASE]
    mov [edi + 0x48], eax

    ; PIC master IRR/ISR before EOI
    mov dx, PIC_M
    mov al, 0x0A
    out dx, al
    in al, dx
    movzx eax, al
    mov [edi + 0x28], eax
    mov dx, PIC_M
    mov al, 0x0B
    out dx, al
    in al, dx
    movzx eax, al
    mov [edi + 0x24], eax
    ; nonspecific EOI to master only (IRQ0 was the source)
    mov dx, PIC_M
    mov al, 0x20
    out dx, al
    inc dword [V_EOI_COUNT]
    mov dx, PIC_M
    mov al, 0x0A
    out dx, al
    in al, dx
    movzx eax, al
    mov [edi + 0x30], eax
    mov dx, PIC_M
    mov al, 0x0B
    out dx, al
    in al, dx
    movzx eax, al
    mov [edi + 0x2C], eax

    ; External UART observation line: I<idx> EIP=........ CS=.... EFL=........
    mov edi, [V_REC_PTR]
    mov al, 'I'
    call uart_putc
    mov eax, [edi + 0x44]
    ; idx = current record index = IRQ_COUNT-1 = old EOI_COUNT stored at +0x58
    cmp eax, 10
    jb .one_digit
    mov al, '1'
    call uart_putc
    mov eax, [edi + 0x44]
    sub eax, 10
.one_digit:
    add al, '0'
    call uart_putc
    mov esi, msg_eip
    call uart_puts
    mov eax, [edi + 0x00]
    call uart_puthex32
    mov esi, msg_cs
    call uart_puts
    mov eax, [edi + 0x04]
    call uart_puthex16
    mov esi, msg_efl
    call uart_puts
    mov eax, [edi + 0x08]
    call uart_puthex32
    mov al, 10
    call uart_putc
    popad
    iretd

; ===========================================================================
; Software INT 0x80: final external line, mask PIC, wait UART TEMT, halt.
; ===========================================================================
int80_handler:
    mov esi, msg_final
    call uart_puts
    mov dword [V_PHASE], 40
    mov eax, [V_IRQ_COUNT]
    call uart_puthex32
    mov al, ' '
    call uart_putc
    mov eax, [V_EOI_COUNT]
    call uart_puthex32
    mov al, 10
    call uart_putc
    mov dx, PIC_M + 1
    mov al, 0xFF
    out dx, al
    mov dx, 0x3FD
.temt:
    in al, dx
    test al, 0x40
    jz .temt
final_halt:
    mov dword [V_DONE], 1
    cli
    hlt
.hang:
    jmp .hang

; ---- polled 16550 helpers. AL char in; ESI string; EAX hex; clobbers eax/edx ----
uart_putc:
    push edx
    push eax
    mov dx, 0x3FD
.up_wait:
    in al, dx
    test al, 0x20
    jz .up_wait
    pop eax
    mov dx, UART_BASE
    out dx, al
    pop edx
    ret
uart_puts:
    push eax
.ups_next:
    mov al, [esi]
    test al, al
    jz .ups_done
    call uart_putc
    inc esi
    jmp .ups_next
.ups_done:
    pop eax
    ret
uart_puthex32:
    push ecx
    mov ecx, 8
.uh32:
    rol eax, 4
    push eax
    and al, 0x0F
    cmp al, 10
    jb .uh32_digit
    add al, 'A' - 10
    jmp .uh32_out
.uh32_digit:
    add al, '0'
.uh32_out:
    call uart_putc
    pop eax
    dec ecx
    jnz .uh32
    pop ecx
    ret
uart_puthex16:
    push ecx
    mov ecx, 8
.uh16:
    rol eax, 4
    push eax
    and al, 0x0F
    cmp al, 10
    jb .uh16_digit
    add al, 'A' - 10
    jmp .uh16_out
.uh16_digit:
    add al, '0'
.uh16_out:
    call uart_putc
    pop eax
    dec ecx
    jnz .uh16
    pop ecx
    ret

msg_if1_nopit_ok: db 'S4A5_IF1_NOPIT_OK', 10, 0
msg_r0_9a_ok: db 'S4A5_R0_9A_OK', 10, 0
msg_r0_cb_ok: db 'S4A5_R0_CB_OK', 10, 0
msg_r0_ca10_ok: db 'S4A5_R0_CA10_OK', 10, 0
msg_r0_ca100_ok: db 'S4A5_R0_CA100_OK', 10, 0
msg_neg0_ok: db 'S4A5_NEG0_OK', 10, 0
msg_r3_e8_ok: db 'S4A5_R3_E8_OK', 10, 0
msg_r3_ffr_ok: db 'S4A5_R3_FFREG_OK', 10, 0
msg_r3_ffm_ok: db 'S4A5_R3_FFMEM_OK', 10, 0
msg_r3_c3_ok: db 'S4A5_R3_C3_OK', 10, 0
msg_r3_c210_ok: db 'S4A5_R3_C210_OK', 10, 0
msg_r3_c2100_ok: db 'S4A5_R3_C2100_OK', 10, 0
msg_pre_e8_ok: db 'S4A5_PRE_E8_OK', 10, 0
msg_pre_c3_ok: db 'S4A5_PRE_C3_OK', 10, 0
msg_neg3_ok: db 'S4A5_NEG3_OK', 10, 0
msg_final: db 'S4A5_FINAL_IRQ_EOI ', 0
msg_eip: db ' EIP=', 0
msg_cs: db ' CS=', 0
msg_efl: db ' EFL=', 0
msg_gp_unexpected: db 'S4A5_UNEXPECTED_GP', 10, 0
