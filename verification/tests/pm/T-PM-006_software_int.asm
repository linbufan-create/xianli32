; T-PM-006: valid software interrupts under the published pm-core contract.
; INT imm8 (vector 0x80, interrupt gate), INT3 (vector 3, interrupt gate),
; INTO with OF=1 (vector 4, trap gate), INT imm8 (vector 0x81, trap gate),
; then INTO with OF=0 as a non-trapping instruction.
; Handlers are in a distinct code32 selector 0x18 with the same base as caller
; selector 0x08, so saved CS and gate target CS are observable separately.
bits 16
org 0
times 0x2000-($-$$) db 0
gdt_base:
    dq 0x0000000000000000       ; 0x00 null
    dq 0x00CF9A0F0000FFFF       ; 0x08 caller code32, base 0xF0000
    dq 0x00CF92000000FFFF       ; 0x10 flat data32/stack
    dq 0x00CF9A0F0000FFFF       ; 0x18 handler code32, base 0xF0000

%macro GATE 2
    dw %1
    dw 0x0018
    db 0
    db %2
    dw 0
%endmacro

times 0x2100-($-$$) db 0
idt_base:
    times 3*8 db 0
    GATE handler_int3, 0x8E    ; vector 3: interrupt gate
    GATE handler_into, 0x8F    ; vector 4: trap gate
    times (0x80-5)*8 db 0
    GATE handler_int80, 0x8E   ; vector 0x80: interrupt gate
    GATE handler_int81, 0x8F   ; vector 0x81: trap gate
    times (0x100-0x82)*8 db 0

times 0xF000-($-$$) db 0x90
real_entry:
    mov word [0x0800], 0x001F
    mov word [0x0802], 0x2000
    mov word [0x0804], 0x000F
    mov word [0x0808], 0x07FF
    mov word [0x080A], 0x2100
    mov word [0x080C], 0x000F
    lgdt [0x0800]
    lidt [0x0808]
    mov eax, cr0
    or eax, 1
    mov cr0, eax
    jmp dword 0x0008:pm_entry

bits 32
pm_entry:
    mov eax, 0x0010
    mov ds, ax
    mov ss, ax
    mov es, ax
    mov esp, 0x0800

    ; Seed NT=1, OF=1, IF=1, TF=1, bit1 via IRETD (mask 0x7FD5 preserves
    ; all of those).  Caller CS returns to selector 0x08.
    mov dword [0x1250], seed_return
    mov dword [0x1254], 0x00000008
    mov dword [0x1258], 0x00004B02
    mov esp, 0x1250
    iretd
seed_return:
    mov esp, 0x07F8

    ; 1) INT imm8: interrupt gate clears IF/TF/NT on entry.
    int 0x80
    mov dword [0x1200], 0x11110001

    ; 2) INT3 is a one-byte software trap; same interrupt gate discipline.
    int3
    mov dword [0x1204], 0x22220002

    ; 3) INTO is taken because OF=1.  Trap gate keeps IF, clears TF/NT.
    into
    mov dword [0x1208], 0x33330003

    ; 4) Second INT imm8 uses a trap gate and a different vector.
    int 0x81
    mov dword [0x120C], 0x44440004

    ; 5) ADD 0+1 produces OF=0 while preserving NT/IF/TF.  INTO must now
    ; fall through as a normal instruction with no frame and no jump.
    mov eax, 0
    add eax, 1
    into
    mov dword [0x1210], 0x55550005
    hlt

; All handlers run in selector 0x18.  Each records one marker then returns
; with IRETD, which restores caller CS=0x08, return EIP and pre-INT EFLAGS.
handler_int80:
    mov dword [0x1240], 0x80808080
    iretd

handler_int3:
    mov dword [0x1244], 0x33333333
    iretd

handler_into:
    mov dword [0x1248], 0x44444444
    iretd

handler_int81:
    mov dword [0x124C], 0x81818181
    iretd

bits 16
times 0xFFF0-($-$$) db 0
reset_stub:
    jmp near real_entry
times 0x10000-($-$$) db 0
