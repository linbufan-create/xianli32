; T-PM-007: recoverable gate-quality failures for software INT imm8.
; Every bad software gate must raise #GP(vector*16+2), saved EIP at the INT,
; with no partial interrupt frame.  IDT[13] is a valid interrupt gate into
; selector 0x18.  Its handler consumes the error code, records it, advances
; the saved EIP over the two-byte INT, and IRETDs.  Nine cases exercise:
; invalid gate type, nonzero gate RPL, TI selector, non-present code target,
; read/write-data target, DPL3 code target, 16-bit code target, gate P=0,
; and null code selector.
bits 16
org 0
times 0x2000-($-$$) db 0
gdt_base:
    dq 0x0000000000000000       ; 0x00 null
    dq 0x00CF9A0F0000FFFF       ; 0x08 caller code32, base 0xF0000
    dq 0x00CF92000000FFFF       ; 0x10 flat data32
    dq 0x00CF9A0F0000FFFF       ; 0x18 handler code32, base 0xF0000
    dq 0x00CF1A0F0000FFFF       ; 0x20 code32 but present=0
    dq 0x00CF92000000FFFF       ; 0x28 present data, not code
    dq 0x00CFFA0F0000FFFF       ; 0x30 code32 DPL=3
    dq 0x000F9A0F0000FFFF       ; 0x38 readable code, DB=0 (16-bit)

%macro GATE 3
    dw %1
    dw %2
    db 0
    db %3
    dw 0
%endmacro

times 0x2100-($-$$) db 0
idt_base:
    times 13*8 db 0
    GATE handler_gp, 0x0018, 0x8E    ; vector 13 (#GP): valid int gate
    times (0x20-14)*8 db 0
    GATE handler_gp, 0x0018, 0x8D    ; 0x20: neither 32-bit int nor trap
    GATE handler_gp, 0x001B, 0x8E    ; 0x21: gate selector RPL=3
    GATE handler_gp, 0x001C, 0x8E    ; 0x22: gate selector TI=1
    GATE handler_gp, 0x0020, 0x8E    ; 0x23: target code descriptor absent
    GATE handler_gp, 0x0028, 0x8E    ; 0x24: target is data descriptor
    GATE handler_gp, 0x0030, 0x8E    ; 0x25: target code DPL=3
    GATE handler_gp, 0x0038, 0x8E    ; 0x26: target code DB=0
    times (0x40-0x27)*8 db 0
    GATE handler_gp, 0x0018, 0x0E    ; 0x40: gate present bit clear
    GATE handler_gp, 0x0000, 0x8E    ; 0x41: gate selector null
    times 0x800-($-idt_base) db 0

times 0xF000-($-$$) db 0x90
real_entry:
    mov word [0x0800], 0x003F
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
    mov esi, 0x22222222         ; sentinel, handler must not touch ESI
    mov edi, 0x1200             ; error-code write pointer, handler advances
    sti                         ; IF=1 before exception; int gate clears on entry

    int 0x20
    mov dword [0x1240], 0x20200001
    int 0x21
    mov dword [0x1244], 0x21200002
    int 0x22
    mov dword [0x1248], 0x22200003
    int 0x23
    mov dword [0x124C], 0x23200004
    int 0x24
    mov dword [0x1250], 0x24200005
    int 0x25
    mov dword [0x1254], 0x25200006
    int 0x26
    mov dword [0x1258], 0x26200007
    int 0x40
    mov dword [0x125C], 0x40200008
    int 0x41
    mov dword [0x1260], 0x41200009
    hlt

handler_gp:
    pop eax                     ; hardware error code (vector*16+2)
    pop ebx                     ; saved EIP of the offending INT
    add ebx, 2                  ; resume after CD ib
    mov [edi], eax              ; record error code
    add edi, 4
    push ebx                    ; rebuild EIP,CS,EFLAGS for IRETD
    iretd

bits 16
times 0xFFF0-($-$$) db 0
reset_stub:
    jmp near real_entry
times 0x10000-($-$$) db 0
