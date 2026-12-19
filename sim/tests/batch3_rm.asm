; batch3 real-mode directed tests for xianli32
; Runs with CS = 0x3000 (physical base 0x30000), DS = SS = 0.
; Each slot is 0x100 bytes apart starting at IP 0x0000.
; Slot 0 (IP 0x0000): positive real-mode behavior of the new instructions.
; Other slots: single faulting instruction expected to triple fault (#UD/#GP)
; with saved EIP / error-code flags checked by tb_xianli32_batch3.sv.

[BITS 16]
[ORG 0x30000]

rm_pos:
    cli
    xor ax, ax
    mov ds, ax
    mov ss, ax
    mov sp, 0x8000

    ; RDTSC: real counter, EDX must be 0 this early, EAX nonzero and increasing.
    rdtsc
    cmp edx, 0
    jne .fail
    test eax, eax
    jz .fail
    mov esi, eax
    nop
    nop
    nop
    rdtsc
    cmp edx, 0
    jne .fail
    cmp eax, esi
    jbe .fail

    ; SLDT AX after reset: LDTR selector is 0. Upper half must stay 0x5555.
    mov eax, 0x55550000
    sldt ax
    cmp eax, 0x55550000
    jne .fail

    ; STR AX after reset: TR is invalid (0). Upper half must stay 0x5555.
    mov eax, 0x55550000
    str ax
    cmp eax, 0x55550000
    jne .fail

    ; MOV CR2 read in real mode returns reset 0.
    mov eax, cr2
    cmp eax, 0
    jne .fail

    ; MOV DR6 read returns fixed reset value 0xFFFF0FF0, DR7 reset 0x400.
    mov eax, dr6
    cmp eax, 0xFFFF0FF0
    jne .fail
    mov eax, dr7
    cmp eax, 0x00000400
    jne .fail

    ; SGDT/SIDT in real mode: 6-byte store of reset GDTR/IDTR.
    mov dword [0xC0B8], 0xCCCCCCCC
    mov dword [0xC0BC], 0xCCCCCCCC
    mov dword [0xC0C0], 0xCCCCCCCC
    mov dword [0xC0C4], 0xCCCCCCCC
    sgdt [0xC0B8]
    sidt [0xC0C0]

    ; CLTS clears CR0.TS (bit 3) and nothing else.
    mov eax, cr0
    or eax, 8
    mov cr0, eax
    mov ebx, cr0
    cmp ebx, 0x60000018
    jne .fail
    clts
    mov eax, cr0
    cmp eax, 0x60000010
    jne .fail

    mov eax, 0xB001
    jmp .done
.fail:
    mov eax, 0xBAD1B001
.done:
    hlt
    jmp .done
rm_pos_end:
    times 0x100 - (rm_pos_end - rm_pos) db 0x90

; IP 0x0100: LAR is invalid (not recognized) in real mode -> #UD(0)
rm_ud_lar:
    db 0x66, 0x0F, 0x02, 0xC2      ; lar eax, edx
    hlt
rm_ud_lar_end:
    times 0x100 - (rm_ud_lar_end - rm_ud_lar) db 0x90

; IP 0x0200: VERR AX -> #UD(0)
rm_ud_verr:
    db 0x0F, 0x00, 0xE0            ; verr ax
    hlt
rm_ud_verr_end:
    times 0x100 - (rm_ud_verr_end - rm_ud_verr) db 0x90

; IP 0x0300: LLDT AX -> #UD(0)
rm_ud_lldt:
    db 0x0F, 0x00, 0xD0            ; lldt ax
    hlt
rm_ud_lldt_end:
    times 0x100 - (rm_ud_lldt_end - rm_ud_lldt) db 0x90

; IP 0x0400: INVLPG [EAX] -> #UD(0)
rm_ud_invlpg:
    db 0x0F, 0x01, 0x38            ; invlpg [eax]
    hlt
rm_ud_invlpg_end:
    times 0x100 - (rm_ud_invlpg_end - rm_ud_invlpg) db 0x90

; IP 0x0500: LSL EAX, EDX -> #UD(0)
rm_ud_lsl:
    db 0x66, 0x0F, 0x03, 0xC2      ; lsl eax, edx
    hlt
rm_ud_lsl_end:
    times 0x100 - (rm_ud_lsl_end - rm_ud_lsl) db 0x90

; IP 0x0600: RDMSR in real mode with index 0x10 -> #GP(0) at IP 0x0606
rm_gp_rdmsr:
    db 0x66, 0xB9, 0x10, 0x00, 0x00, 0x00   ; mov ecx, 0x10
    db 0x66, 0x0F, 0x32                     ; rdmsr
    hlt
rm_gp_rdmsr_end:
    times 0x100 - (rm_gp_rdmsr_end - rm_gp_rdmsr) db 0x90

; IP 0x0700: WRMSR in real mode with index 0x10 -> #GP(0) at IP 0x0706
rm_gp_wrmsr:
    db 0x66, 0xB9, 0x10, 0x00, 0x00, 0x00   ; mov ecx, 0x10
    db 0x66, 0x0F, 0x30                     ; wrmsr
    hlt
rm_gp_wrmsr_end:
    times 0x100 - (rm_gp_wrmsr_end - rm_gp_wrmsr) db 0x90

; IP 0x0800: MOV EAX, CR1 (reserved control register) -> #UD(0)
rm_ud_movcr1:
    db 0x0F, 0x20, 0xC8            ; mov eax, cr1
    hlt
rm_ud_movcr1_end:
    times 0x100 - (rm_ud_movcr1_end - rm_ud_movcr1) db 0x90
