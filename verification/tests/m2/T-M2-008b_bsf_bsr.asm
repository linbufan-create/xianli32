; T-M2-008b: BSF/BSR 16/32-bit register and memory sources with nonzero
; input (ZF=0, destination defined); upper-half preservation on 16-bit dest.
; Zero-source cases (ZF=1, destination undefined) are covered separately
; as flag-only tests once the RTL masking contract is confirmed.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
    ; 32-bit
    mov ebx, 0x00100000
    bsf eax, ebx               ; EAX=20, ZF=0
    bsr ecx, ebx               ; ECX=20, ZF=0
    mov ebx, 0x80000001
    bsf eax, ebx               ; 0
    bsr edx, ebx               ; 31
    mov ebx, 0x00018000
    bsf eax, ebx               ; 15
    bsr ecx, ebx               ; 16
    mov ebx, 0xFFFFFFFF
    bsf esi, ebx               ; 0
    bsr edi, ebx               ; 31
    ; 16-bit destinations: only low 16 bits change, upper halves preserved
    mov eax, 0xDEAD0000
    mov ecx, 0xCAFE0000
    mov ebx, 0xBEEF0000
    mov ebx, 0x00010000
    or bx, 0x8001
    bsf ax, bx                 ; BX=0x8001 -> AX=0, EAX=DEAD0000
    mov ebx, 0x00010000
    or bx, 0x8001
    bsr cx, bx                 ; CX=15, ECX=CAFE000F
    mov ebx, 0x00000010
    bsf dx, bx                 ; DX=4
    mov esi, 0x12340000
    mov esi, 0x12340001
    bsr di, si                 ; DI=0, EDI upper 0x1234 preserved -> 12340000
    ; memory sources
    mov dword [0x1000], 0x00002000
    mov word [0x1004], 0x0002
    bsf eax, dword [0x1000]    ; 13
    bsr ecx, dword [0x1000]    ; 13
    bsf dx, word [0x1004]      ; 1
    bsr si, word [0x1004]      ; 1
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
