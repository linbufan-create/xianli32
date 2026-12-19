; T-PM-003: protected-mode #DE through an interrupt gate and IRET retry.
; DIV dword [0x1210] starts with divisor 0.  The vector-0 interrupt gate
; pushes EFLAGS, CS, EIP (no error code), clears IF/TF/NT and enters
; handler_de.  The handler patches the divisor to 7 in memory, stamps a
; marker, then IRETD re-executes the same DIV.  Correct retry gives
; EAX=100/7=14 (0xE), EDX=100%7=2.  Original EBX/ECX sentinels survive,
; and the handler must be entered exactly once.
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
    GATE handler_de, 0x8E       ; vector 0: present 32-bit interrupt gate, DPL0
    times 31*8 db 0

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
    mov ebx, 0x13579BDF         ; sentinel: must not change on fault or retry
    mov ecx, 0x2468ACE0         ; sentinel: handler never touches ECX
    mov eax, 100
    mov edx, 0
    mov dword [0x1210], 0       ; divisor
    sti                         ; IF=1 before the fault; gate must clear it
    div dword [0x1210]          ; faults here with divisor 0
    mov esi, eax                ; non-accumulator store avoids A3 moffs form
    mov edi, edx                ; (core decoder targets MOV r/m,r 89 /r)
    mov dword [0x1220], esi     ; quotient after successful retry
    mov dword [0x1224], edi     ; remainder after successful retry
    hlt

handler_de:
    mov dword [0x1200], 0xDEADBEEF
    mov dword [0x1210], 7
    iretd

bits 16
times 0xFFF0-($-$$) db 0
reset_stub:
    jmp near real_entry
times 0x10000-($-$$) db 0
