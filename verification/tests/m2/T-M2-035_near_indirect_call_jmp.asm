; T-M2-035: FF /2 near indirect CALL and FF /4 near indirect JMP, reg/mem16/32.
; Checks return-address width, high-half behavior, callee target, and source
; read-before-stack-write when the memory target aliases the pushed slot.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00007F80
    mov edi, 0x0000A1B2

    ; A: CALL AX ignores EAX[31:16], pushes 16-bit return, target ret pops 16.
    mov eax, 0xDEAD0000 + call_reg16_target
    call ax
    mov [0x1000], ebx
    mov [0x1004], esi
    mov [0x1008], eax

    ; B: CALL EAX pushes/returns full 32 bits.
    mov eax, call_reg32_target
    call eax
    mov [0x100C], ebx
    mov [0x1010], esi

    ; C: CALL word [0x1090], 16-bit memory target.
    mov ax, call_mem16_target
    mov [0x1090], ax
    call word [0x1090]
    mov [0x1014], ebx
    mov [0x1018], esi

    ; D: CALL dword [0x1094], 32-bit memory target.
    mov eax, call_mem32_target
    mov [0x1094], eax
    call dword [0x1094]
    mov [0x101C], ebx
    mov [0x1020], esi

    ; E: 16-bit alias: target word at 7F6E == destination of push(return16).
    ; The target read must be latched before the push overwrites its memory.
    mov ax, call_alias16_target
    mov [0x7F6E], ax
    mov esp, 0x00007F70
    mov ebx, 0x00007F70          ; BX is the effective address base
    call word [bx-2]
    mov [0x1024], ebx
    mov [0x1028], esi            ; [esp] inside target is return word
    mov [0x102C], esp            ; restored to 00007F70

    ; F: 32-bit alias: target dword at 7F7C == destination of push(return32).
    mov eax, call_alias32_target
    mov [0x7F7C], eax
    mov esp, 0x00007F80
    mov eax, 0x00007F80          ; [eax-4] = 7F7C = ESP-4
    call dword [eax-4]
    mov [0x1030], ebx
    mov [0x1034], esi            ; [esp] inside target is overwritten slot
    mov [0x1038], esp            ; restored to 00007F80

    ; G: JMP AX ignores EAX high half, leaves ESP unchanged.
    mov eax, 0xBEEF0000 + jmp_reg16_target
    mov ebx, 0x00000BAD
    jmp ax
    mov ebx, 0x0000BAD0
jmp_reg16_target:
    mov ebx, 0x00007771
    mov [0x1040], ebx
    mov [0x1044], eax            ; high BEEF retained

    ; H: JMP EAX full 32-bit target.
    mov eax, jmp_reg32_target
    mov ebx, 0x00000BAD
    jmp eax
    mov ebx, 0x0000BAD1
jmp_reg32_target:
    mov ebx, 0x00007772
    mov [0x1048], ebx
    mov [0x104C], esp            ; 00007F80

    ; I: JMP word [0x1098].
    mov ax, jmp_mem16_target
    mov [0x1098], ax
    mov ebx, 0x00000BAD
    jmp word [0x1098]
    mov ebx, 0x0000BAD2
jmp_mem16_target:
    mov ebx, 0x00007773
    mov [0x1050], ebx
    mov [0x1054], esp

    ; J: JMP dword [0x109C].
    mov eax, jmp_mem32_target
    mov [0x109C], eax
    mov ebx, 0x00000BAD
    jmp dword [0x109C]
    mov ebx, 0x0000BAD3
jmp_mem32_target:
    mov ebx, 0x00007774
    mov [0x1058], ebx
    mov [0x105C], esp

    mov eax, 0x600D0001
    hlt

; ---- near CALL helper targets -------------------------------------------
call_reg16_target:
    mov ebx, 0x11111111
    movzx esi, word [esp]
    ret

call_reg32_target:
    mov ebx, 0x22222222
    mov esi, dword [esp]
    o32 ret

call_mem16_target:
    mov ebx, 0x33333333
    movzx esi, word [esp]
    ret

call_mem32_target:
    mov ebx, 0x44444444
    mov esi, dword [esp]
    o32 ret

call_alias16_target:
    mov ebx, 0x55555555
    movzx esi, word [esp]        ; the pushed return address overwrote pointer
    ret

call_alias32_target:
    mov ebx, 0x66666666
    mov esi, dword [esp]         ; the pushed return address overwrote pointer
    o32 ret

times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
