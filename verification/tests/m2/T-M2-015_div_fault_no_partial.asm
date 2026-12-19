; T-M2-015: faulting DIV dword [mem] with a zero divisor (#DE) must not
; partially write EAX/EDX or alter any GPR, memory, or EFLAGS. All registers
; carry distinct sentinels; CF=1 is set before the fault. Architecture trace
; must stop at the exception event (the NOP/HLT after it never commit).
; #DE still uses the current terminal stub in RTL; saved_eip must be the start
; of DIV and final saved-state comparison stays strict. The divisor lives at
; [1040h], inside the verified RAM window, so memory preservation is observed.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
    mov dword [0x1040], 0x00000000   ; memory divisor = 0
    mov eax, 0xDEADBEEF
    mov edx, 0xCAFEBABE              ; note EDX >= 0 would also overflow if divisor nonzero
    mov ebx, 0x11223344
    mov ecx, 0x55667788
    mov esi, 0x99AABBCC
    mov edi, 0x12345678
    stc                              ; EFLAGS = 0x003 (CF=1) before fault
    div dword [0x1040]               ; divide by zero -> #DE, vector 0
    nop                              ; must not commit
    hlt                              ; must not commit
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
