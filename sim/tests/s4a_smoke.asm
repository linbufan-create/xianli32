; s4a_smoke.asm -- S4a wakeable HLT directed self-test (ring 0 only).
; Covers STI, MOV SS and POP SS shadow, ordinary pending boundary delivery,
; real sleep -> external IRQ wake -> IRETD resume, and IF=0 parked HLT.
; Requires WAKEABLE_HLT=1. Doorbell at 0xF0000 is served by the TB.
; ASCII only.
[BITS 16]
[ORG 0x1000]

%define SEL_CODE 0x08
%define SEL_DATA 0x10
%define DB_CMD   0xF0000
%define CMD_REQ      0x00000020
%define CMD_RELEASE  0x00000100
%define CMD_ARM_DESC 0x00000420
%macro fail 1
    mov dword [fail_marker], 0xBAD00000 + %1
    jmp halt_fail
%endmacro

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
    jmp dword SEL_CODE:pm_entry

[BITS 32]
pm_entry:
    mov ax, SEL_DATA
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax
    mov esp, 0x00080000
    cld
    pushfd
    pop eax
    test eax, 0x200
    jz .if_is_zero
    fail 1
.if_is_zero:
    mov dword [DB_CMD], CMD_RELEASE
    mov dword [h_count], 0

; ---- S1: IF=1, no pending -> HLT sleeps and is woken by TB IRQ ----
    sti
    nop
s1_hlt:
    hlt
s1_next:
    cli
    mov dword [s1_marker], 1
    cmp dword [h_count], 1
    je .s1_c1
    fail 10
.s1_c1:
    mov eax, s1_next
    cmp eax, [h_eip_last]
    je .s1_e1
    fail 11
.s1_e1:
    cmp dword [h_cs], SEL_CODE
    je .s1_e2
    fail 12
.s1_e2:
    test dword [h_efl], 0x200
    jnz .s1_ok
    fail 13
.s1_ok:

; ---- S2: pending already present before STI; STI shadow lets HLT retire ----
    mov dword [h_count], 0
    mov dword [s2_marker], 0
    mov dword [DB_CMD], CMD_REQ
    nop
    nop
    sti
s2_hlt:
    hlt
s2_next:
    mov dword [s2_marker], 1
    cli
    cmp dword [h_count], 1
    je .s2_c1
    fail 20
.s2_c1:
    mov eax, s2_next
    cmp eax, [h_eip_last]
    je .s2_e1
    fail 21
.s2_e1:
    cmp dword [s2_marker], 1
    je .s2_m
    fail 22
.s2_m:

; ---- S3: IF=1, pending raised during MOV SS S_DESC ----
    mov dword [h_count], 0
    mov dword [s3_marker], 0
    sti
    nop
    mov dword [DB_CMD], CMD_ARM_DESC
    mov ax, SEL_DATA
s3_movss:
    mov ss, ax
s3_hlt:
    hlt
s3_next:
    mov dword [s3_marker], 1
    cli
    cmp dword [h_count], 1
    je .s3_c1
    fail 30
.s3_c1:
    mov eax, s3_next
    cmp eax, [h_eip_last]
    je .s3_e1
    fail 31
.s3_e1:
    cmp dword [s3_marker], 1
    je .s3_m
    fail 32
.s3_m:

; ---- S4: IF=1, pending raised during POP SS S_DESC ----
    mov dword [h_count], 0
    mov dword [s4_marker], 0
    sti
    nop
    mov dword [DB_CMD], CMD_ARM_DESC
    push dword SEL_DATA
s4_popss:
    pop ss
s4_hlt:
    hlt
s4_next:
    mov dword [s4_marker], 1
    cli
    cmp dword [h_count], 1
    je .s4_c1
    fail 40
.s4_c1:
    mov eax, s4_next
    cmp eax, [h_eip_last]
    je .s4_e1
    fail 41
.s4_e1:
    cmp dword [s4_marker], 1
    je .s4_m
    fail 42
.s4_m:

; ---- S5: pending at ordinary boundary, then real sleep and second wake ----
    mov dword [h_count], 0
    mov dword [s5_marker], 0
    mov dword [h_eip_first], 0
    sti
    nop
    mov dword [DB_CMD], CMD_REQ
s5_hlt:
    hlt
s5_next:
    mov dword [s5_marker], 1
    cli
    cmp dword [h_count], 2
    je .s5_c2
    fail 50
.s5_c2:
    mov eax, s5_hlt
    cmp eax, [h_eip_first]
    je .s5_e0
    fail 51
.s5_e0:
    mov eax, s5_next
    cmp eax, [h_eip_last]
    je .s5_e1
    fail 52
.s5_e1:
    cmp dword [s5_marker], 1
    je .s5_m
    fail 53
.s5_m:

; ---- S6: IF=0 with pending -> parked terminal HLT, never wakes ----
    mov dword [h_count], 0
    mov dword [s6_marker], 0
    cli
    mov dword [DB_CMD], CMD_REQ
    nop
    nop
s6_hlt:
    hlt
    mov dword [s6_marker], 0xBAD
fail 60

; ---- IRQ handler: log EIP/CS/EFLAGS, count, return with IRETD ----
irq_handler:
    push eax
    pushfd
    pop eax
    mov [h_cur_efl], eax
    mov eax, [esp+4]
    mov [h_eip_last], eax
    cmp dword [h_count], 0
    jne .not_first
    mov [h_eip_first], eax
.not_first:
    mov eax, [esp+8]
    mov [h_cs], eax
    mov eax, [esp+12]
    mov [h_efl], eax
    inc dword [h_count]
    pop eax
    iretd

; ---- Failure parking loop (the TB reports a timeout with fail_marker set) ----
fail_entry:
    mov dword [fail_marker], 0xBAD00000
halt_fail:
    mov dword [DB_CMD], CMD_RELEASE
    hlt
    jmp halt_fail

align 8
gdt:
    dq 0x0000000000000000
    dq 0x00CF9A000000FFFF
    dq 0x00CF92000000FFFF
gdt_end:
gdtr_desc:
    dw gdt_end - gdt - 1
    dd gdt

align 8
idt:
    times 0x20 dq 0
    dw irq_handler, SEL_CODE, 0x8E00, 0x0000
    times (256 - 0x21) dq 0
idt_end:
idtr_desc:
    dw idt_end - idt - 1
    dd idt

align 4
h_count:     dd 0
h_eip_last:  dd 0
h_eip_first: dd 0
h_cs:        dd 0
h_efl:       dd 0
h_cur_efl:   dd 0
s1_marker:   dd 0
s2_marker:   dd 0
s3_marker:   dd 0
s4_marker:   dd 0
s5_marker:   dd 0
s6_marker:   dd 0
fail_marker: dd 0
