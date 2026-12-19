; batch4b_s1_common.inc -- shared constants/macros for S1 directed tests.
; ASCII only. Flat binary loaded at 0x1000 by the TB.
%ifndef BATCH4B_S1_COMMON_INC
%define BATCH4B_S1_COMMON_INC

%define KERNEL_TOP     0x00090000
%define ISR_STACK_TOP  0x00098000

%define GDT_BASE       0x0000C000
%define IDT_BASE       0x0000D000

%define OBS_SIG        0x0000B000
%define OBS_MARKER     0x0000B004
%define OBS_CNT        0x0000B008
%define OBS_LOG        0x0000B100

%define ISR_VEC        0x0000E000
%define ISR_OLDESP     0x0000E004
%define ISR_FIXFLAG    0x0000E008
%define ISR_FIXPTE     0x0000E00C
%define ISR_RESUME     0x0000E010

%define PD_A           0x00020000
%define PT0            0x00021000
%define PT1            0x00022000
%define PD_B           0x00024000
%define PT_B           0x00025000

%define PG_BIT         0x80000000
%define WP_BIT         0x00010000
%define CR0_BASE_PG    0xE0000011
%define CR0_BASE_WP    0xE0010011

%macro S1_BOOT 0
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
%endmacro

; Markers: write a 32-bit progress marker word (TB snoops writes to OBS_MARKER).
%macro MARK 1
    mov dword [OBS_MARKER], %1
%endmacro

; Pre-paging helper: zero a 4KiB page at physical/linear address %1.
%macro ZERO_PAGE 1
    mov edi, %1
    xor eax, eax
    mov ecx, 1024
    rep stosd
%endmacro

; Exception handlers. Inserted once in the code area. Handlers switch to a
; dedicated stack without touching the faulting stack, log (vec, err, cr2,
; saved_eip) to OBS_LOG, optionally patch one PTE and retry the faulting
; instruction (ISR_FIXFLAG), else resume at ISR_RESUME. All GPRs/flags are
; preserved through IRETD. #PF/#GP/#MC all push an error code.
%macro S1_EXC_HANDLERS 0
isr_pf:
    mov dword [ISR_VEC], 14
    jmp isr_common
isr_gp:
    mov dword [ISR_VEC], 13
    jmp isr_common
isr_mc:
    mov dword [ISR_VEC], 18
    jmp isr_common
isr_common:
    mov [ISR_OLDESP], esp
    mov esp, ISR_STACK_TOP
    pushad
    mov ebp, [ISR_OLDESP]
    mov eax, [ISR_VEC]
    mov ebx, [OBS_CNT]
    cmp ebx, 64
    jae %%isr_over
    mov ecx, ebx
    shl ecx, 4
    add ecx, OBS_LOG
    mov [ecx], eax
    mov edx, [ebp]
    mov [ecx+4], edx
    mov esi, cr2
    mov [ecx+8], esi
    mov edi, [ebp+4]
    mov [ecx+12], edi
    inc ebx
    mov [OBS_CNT], ebx
    cmp eax, 14
    jne %%isr_resume
    cmp dword [ISR_FIXFLAG], 0
    je %%isr_resume
    mov dword [ISR_FIXFLAG], 0
    mov edx, [ISR_FIXPTE]
    mov dword [edx], 0x00038003
    jmp %%isr_done
%%isr_resume:
    mov edx, [ISR_RESUME]
    mov [ebp+4], edx
%%isr_done:
    popad
    mov esp, [ISR_OLDESP]
    add esp, 4
    iretd
%%isr_over:
    mov dword [OBS_SIG], 0xBAD0E001
    cli
    hlt
    jmp $
%endmacro

%macro GATE32 3
    dw %2
    dw 0x0008
    db 0x00
    db %1
    dw 0x0000
%endmacro

; Static data: GDT at 0xC000, IDT at 0xD000. Requires labels isr_pf/isr_gp/isr_mc.
%macro S1_DATA_SECTION 0
times (GDT_BASE - 0x1000 - ($ - $$)) db 0
s1_gdt:
    dq 0x0000000000000000
    dq 0x00CF9A000000FFFF
    dq 0x00CF92000000FFFF
s1_gdt_end:
gdtr_desc:
    dw s1_gdt_end - s1_gdt - 1
    dd GDT_BASE
times (IDT_BASE - 0x1000 - ($ - $$)) db 0
s1_idt:
    times 13 dq 0
    GATE32 0x8E, isr_gp, 0x0008
    GATE32 0x8E, isr_pf, 0x0008
    times 3 dq 0
    GATE32 0x8E, isr_mc, 0x0008
    times (256 - 19) dq 0
s1_idt_end:
idtr_desc:
    dw s1_idt_end - s1_idt - 1
    dd IDT_BASE
%endmacro

%endif
