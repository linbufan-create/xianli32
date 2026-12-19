; T-PM-005: directed PUSHFD/PUSHFW/POPFD/POPFW and CLI/STI contract.
; Values are checked against pm_ref.py, whose PUSHF/POPF subset follows the
; published pm-core directed contract.  In particular POPFW here is expected
; to clear EFLAGS[31:16]: that is a documented simplification, not full SDM.
bits 16
org 0
times 0x2000-($-$$) db 0
gdt_base:
    dq 0x0000000000000000       ; 0x00 null
    dq 0x00CF9A0F0000FFFF       ; 0x08 code32, base 0xF0000
    dq 0x00CF92000000FFFF       ; 0x10 flat data32/stack

times 0x2100-($-$$) db 0
idt_base:
    times 32*8 db 0

times 0xF000-($-$$) db 0x90
real_entry:
    mov word [0x0800], 0x0017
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

    ; A1: POPFD consumes all four bytes and clears upper/low reserved bits.
    mov eax, 0xFFFFFFFF
    push eax
    popfd                       ; EFLAGS = (0xFFFFFFFF & 0x0FD5) | 2 = 0x0FD7
    pushfd
    pop ebx
    mov dword [0x1200], ebx     ; evidence 0x00000FD7

    ; A2/A3: CLI and STI touch only IF, with no privilege or shadow delay.
    cli                         ; 0x0FD7 -> 0x0DD7
    pushfd
    pop ebx
    mov dword [0x1204], ebx
    sti                         ; 0x0DD7 -> 0x0FD7
    pushfd
    pop ebx
    mov dword [0x1208], ebx

    ; A4: input clears OF (bit11) while setting the other permitted bits.
    mov eax, 0xFFFFF7FF
    push eax
    popfd                       ; 0x0FD7 -> 0x07D7
    pushfd
    pop ebx
    mov dword [0x120C], ebx

    ; A5/A6: zero input leaves only forced bit1; STI adds IF only.
    mov eax, 0
    push eax
    popfd                       ; EFLAGS = 0x00000002
    sti                         ; 0x00000202
    pushfd
    pop ebx
    mov dword [0x1210], ebx
    cli                         ; 0x00000002
    pushfd
    pop ebx
    mov dword [0x1214], ebx

    ; IRETD is used only to seed non-zero upper EFLAGS bits that PUSHFD does
    ; not expose: IOPL=3 and NT=1, plus forced bit1.  Return to flat code32.
    mov dword [0x1240], after_iret
    mov dword [0x1244], 0x00000008
    mov dword [0x1248], 0x00007202
    mov esp, 0x1240
    iretd                       ; EFLAGS = 0x00007202, ESP = 0x124C
after_iret:
    ; B1: PUSHFD pushes four bytes with upper 16 cleared in the pushed image,
    ; while leaving live EFLAGS (including upper bits) unchanged.
    mov esp, 0x07FC
    pushfd                      ; ESP = 0x07F8, [0x07F8] = 0x00000202
    pop ebx                     ; EAX = 0x202, ESP = 0x07FC, EFLAGS still 0x7202
    mov dword [0x1218], ebx

    ; B2: PUSHFW decrements ESP by two and stores only the low 16 bits.
    mov esp, 0x07F4
    pushfw                      ; ESP = 0x07F2, [0x07F2..3] = 0x0202

    ; B3: POPFW reads only two bytes and adds two to ESP.  It then clears the
    ; pre-existing upper bits 0x7200 (pm-core deviation) and masks the word.
    mov dword [0x07E8], 0x1234FFFF
    mov esp, 0x07E8
    popfw                       ; ESP = 0x07EA, EFLAGS = 0x00000FD7
    hlt

bits 16
times 0xFFF0-($-$$) db 0
reset_stub:
    jmp near real_entry
times 0x10000-($-$$) db 0
