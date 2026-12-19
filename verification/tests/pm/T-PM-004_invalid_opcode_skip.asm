; T-PM-004: protected-mode #UD through a trap gate and return-address repair.
; FE /7 is undefined in every mode.  The vector-6 trap gate (0x8F) pushes
; EFLAGS, CS, EIP (no error code) and transfers to handler_ud.  A trap gate
; preserves IF (unlike the #DE test's 0x8E interrupt gate); handler entry and
; its first instructions therefore run with IF still set.  It pops the
; saved EIP into EAX, adds 2, pushes it back, records a marker, and IRETDs to
; the instruction after the two-byte invalid encoding.  Only one #UD may be
; observed.  EBX and ESI prove execution resumed at the right linear EIP.
bits 16
org 0
times 0x2000-($-$$) db 0
gdt_base:
    dq 0x0000000000000000
    dq 0x00CF9A0F0000FFFF
    dq 0x00CF92000000FFFF
    dq 0x0040920020000FFF
    dq 0x0040920060000FFF
    dq 0x0040920030000FFF
    dq 0x0040920070000FFF
    dq 0x0040920040000FFF
    dq 0x0040920050001FFF

%macro GATE 2
    dw %1
    dw 0x0008
    db 0
    db %2
    dw 0
%endmacro

times 0x2100-($-$$) db 0
idt_base:
    times 6*8 db 0              ; vectors 0..5 unused
    GATE handler_ud, 0x8F       ; vector 6: present 32-bit trap gate, DPL0
    times 25*8 db 0

times 0xF000-($-$$) db 0x90
real_entry:
    mov word [0x0800], 0x00FF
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
    mov esp, 0x0800
    mov edx, 0xA5A5A5A5         ; sentinel untouched by handler
    mov ebx, 0x11111111         ; overwritten only if #UD returns correctly
    mov esi, 0x22222222
    sti                         ; IF=1 before the trap; trap gate preserves it
    db 0xFE, 0xF8               ; FE /7: #UD, length 2
    mov ebx, 0x06060606         ; resume target: fault_eip + 2
    mov dword [0x1244], 0x0BADCAFE
    mov esi, 0x1234ABCD
    hlt

handler_ud:
    pop eax                     ; EAX := saved faulting EIP
    add eax, 2                  ; skip the two-byte invalid encoding
    push eax                    ; replace saved EIP in the interrupt frame
    mov dword [0x1240], 0x55445544
    iretd

bits 16
times 0xFFF0-($-$$) db 0
reset_stub:
    jmp near real_entry
times 0x10000-($-$$) db 0
