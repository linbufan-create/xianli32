; T-PM-012: hardware #DE whose interrupt gate has P=0 cannot be delivered.
; Expected x86 escalation raises #DF with error code 0 (has_error=1), saved
; EIP at the faulting DIV. IDT[8] is also unusable, so the second delivery
; fails and the machine stops. Trace keeps both raises (#DE then #DF).
; No handler runs, no GPR/ESP/CS changes, and no interrupt frame is stacked.
; IDT[13] is deliberately valid to catch a wrong software-INT conversion.
bits 16
org 0
times 0x2000-($-$$) db 0
gdt_base:
    dq 0x0000000000000000       ; 0x00 null
    dq 0x00CF9A0F0000FFFF       ; 0x08 caller code32, base 0xF0000
    dq 0x00CF92000000FFFF       ; 0x10 flat data32/stack
    dq 0x00CF9A0F0000FFFF       ; 0x18 handler code32, base 0xF0000

%macro GATE 3
    dw %1
    dw %2
    db 0
    db %3
    dw 0
%endmacro

times 0x2100-($-$$) db 0
idt_base:
    GATE handler_wrong, 0x0018, 0x0E    ; vector 0: present=0 interrupt gate
    times 7*8 db 0
    GATE handler_wrong, 0x0018, 0x0E    ; vector 8: present=0, second failure
    times 4*8 db 0
    GATE handler_wrong, 0x0018, 0x8E    ; vector 13: valid, must not be used
    times (0x800/8-14) db 0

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
    mov eax, 0x11111111
    mov edx, 0x22222222
    mov ecx, 0
    mov ebx, 0x33333333
    mov esi, 0x44444444
    mov edi, 0x1200
    mov ebp, 0x55555555
    sti
div_fault:
    div ecx                     ; #DE: EDX:EAX / 0; gate 0 present=0
resume_if_wrong:
    mov dword [0x1240], 0xBAD00001
    mov dword [0x1244], 0xBAD00002
    hlt

handler_wrong:
    mov dword [0x1240], 0xBAD01308
    mov dword [0x1244], 0xBAD01309
    hlt

bits 16
times 0xFFF0-($-$$) db 0
reset_stub:
    jmp near real_entry
times 0x10000-($-$$) db 0
