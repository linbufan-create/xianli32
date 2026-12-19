; T-M1-009: 0x66/0x67 overrides, 32-bit ModRM/SIB/disp32, and 16-bit ModRM addressing.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
    ; 67: 32-bit addressing, 66: 32-bit operand size.
    mov eax, 0x00001000
    mov ebx, 0x11223344
    mov [eax], ebx             ; [EAX] -> 0x1000
    mov edx, [eax]             ; EDX=11223344
    mov ecx, 0x20
    mov dword [eax+ecx*4+0x20], 0xAABBCCDD  ; 0x1000+0x80+0x20=0x10A0
    mov ebp, [eax+ecx*4+0x20]  ; EBP=AABBCCDD
    mov esi, 8
    mov ecx, 0x13572468
    mov [eax+esi*8+0x40], ecx  ; 0x1000+0x40+0x40=0x1080
    mov edi, [eax+esi*8+0x40]  ; EDI=13572468
    ; 32-bit effective-address wrap: 0xFFFFFC00 + 0x1400 = 0x00001000.
    mov eax, 0xFFFFFC00
    mov dword [eax+0x1400], 0xCAFEBABE  ; ModRM mod=10 disp32
    mov ebx, [eax+0x1400]      ; EBX=CAFEBABE
    mov dl, 0x5A
    mov byte [eax+0x1408], dl  ; [0x1008]=5A
    mov cl, [eax+0x1408]       ; CL=5A (same wrapped disp32 address)
    ; 16-bit ModRM addressing (default address size, DS base) with 32-bit operand size.
    mov ebx, 0x00001000
    mov esi, 0x00000010
    mov edi, 0x00000004
    mov eax, 0x24681357
    mov [bx+si+0x04], eax      ; 0x1000+0x10+4=0x1014
    mov ecx, [bx+si+0x04]      ; ECX=24681357
    mov [bx+di+0x08], ecx      ; 0x1000+4+8=0x100C
    mov edx, [bx+di+0x08]      ; EDX=24681357
    ; [bp+disp8] defaults to SS; in M1 SS.base=0 so linear = zero-extended 16-bit offset.
    mov ebp, 0x00001020
    mov eax, 0x0F1E2D3C
    mov [bp+0x10], eax         ; linear 0x1030
    mov esi, [bp+0x10]         ; ESI=0F1E2D3C
    ; Absolute disp16 form [0x1040], non-accumulator avoids A1/A3 moffs.
    mov ecx, 0x31415926
    mov [0x1040], ecx
    mov ebx, [0x1040]          ; EBX=31415926
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
