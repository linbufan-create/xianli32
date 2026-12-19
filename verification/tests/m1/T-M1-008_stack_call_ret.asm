; T-M1-008: JMP, CALL/RET near32, RET imm16, PUSH/POP reg/imm, PUSH/POP ESP.
; NASM 2.16.01 in bits 16 mis-encodes `o32 call` and `o32 push imm32`;
; those instructions are therefore emitted with explicit raw bytes.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
    ; PUSH ESP stores the pre-decrement value; POP restores it.
    o32 push esp               ; 66 54: [7FFC]=0x00008000, ESP=7FFC
    o32 pop eax                ; 66 58: EAX=0x00008000, ESP=8000
    ; POP ESP loads the popped value into ESP after incrementing.
    db 0x66, 0x68
    dd 0x00007F80              ; PUSH imm32: [7FFC]=0x00007F80
    o32 pop esp                ; 66 5C: final ESP=0x00007F80
    mov esp, 0x00008000
    ; Reserve 8 bytes so RET 8 restores ESP to 0x8000.
    sub esp, 8                 ; ESP=7FF8
    db 0x66, 0xE8
    dd func1 - ($ + 4)         ; CALL rel32, pushes after_call at 7FF4
after_call:
    mov ebx, 0x55555555
    hlt
func1:
    db 0x66, 0x68
    dd 0x12345678              ; PUSH imm32, ESP 7FF4->7FF0
    db 0x66, 0x6A, 0xFF        ; PUSH sign-extended imm8 -1, ESP 7FF0->7FEC
    db 0x66, 0xE8
    dd func2 - ($ + 4)         ; nested CALL rel32, pushes at 7FE8
after_func2:
    o32 pop ecx                ; ECX=0xFFFFFFFF, ESP=7FF0
    o32 pop edx                ; EDX=0x12345678, ESP=7FF4
    mov ebp, esp               ; EBP=0x00007FF4 (points at main return address)
    o32 ret 8                  ; pop EIP, then ESP += 8 -> 0x00008000
func2:
    db 0x66, 0x68
    dd 0xABCDEF01              ; PUSH imm32, ESP 7FE8->7FE4
    o32 pop esi                ; ESI=0xABCDEF01, ESP=7FE8
    mov edi, 0x89ABCDEF
    db 0x66, 0xC3              ; RET near32
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
