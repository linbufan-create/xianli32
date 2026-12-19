; T-M1-013: unaligned 4-byte and 1-byte accesses across 4B/16B rows and a 4KB page.
; M1 has no 16-bit operand MOV, so the 2-byte sub-case is deferred to M2 ISA tests.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
    mov eax, 0x11223344
    mov ebx, eax               ; keep EAX out of absolute-store accumulator (A3) encoding
    mov [0x1001], ebx          ; unaligned 4B store: 44@1001 33@1002 22@1003 11@1004
    mov ebx, [0x1001]          ; EBX=11223344
    mov eax, 0xDEADBEEF
    mov ecx, eax
    mov [0x1003], ecx          ; overlapping unaligned store: EF@1003 BE@1004 AD@1005 DE@1006
    mov ecx, [0x1003]          ; ECX=DEADBEEF
    mov edx, 0x01020304
    mov [0x0FFE], edx          ; crosses 4KB page 0x0FFE..0x1001: 04 03 | 02 01
    mov esi, [0x0FFE]          ; ESI=01020304 (fetch spans two pages)
    mov [0x7E0E], edx          ; crosses 16-byte row 0x7E0E..0x7E11
    mov edi, [0x7E0E]          ; EDI=01020304
    mov byte [0x1002], 0x77    ; overlapping unaligned byte store
    mov ebp, [0x1001]          ; bytes 01 77 EF BE -> EBP=BEEF7701
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
