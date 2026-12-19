; T-M2-001: SHL/SHR/SAR, 8/16/32-bit, imm8/CL, count 0 and masked counts,
; signed/unsigned edges, register and memory destinations.
; OF is compared only for effective count 1, AF only where the mask defines it.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
    ; ---- 32-bit ----
    mov eax, 0x80000001
    shl eax, 1                 ; 2, CF=1 OF=1
    shl eax, 1                 ; 4, CF=0 OF=0
    mov eax, 0x80000000
    shr eax, 1                 ; 0x40000000, CF=0 OF=1
    mov cl, 32
    mov ebx, 0x12345678
    add ebx, ebx               ; establish interesting flags before count-0 shift
    shl ebx, cl                ; count masked to 0: EBX and flags unchanged
    mov eax, 0x80000001
    shl eax, 31                ; 0x80000000, CF=0, PF/SF defined, OF undefined
    mov eax, 0xFFFFFFFF
    mov cl, 33
    shr eax, cl                ; count 1: 0x7FFFFFFF, CF=1, OF=1
    mov eax, 0x80000000
    mov cl, 1
    sar eax, cl                ; 0xC0000000, CF=0, SF=1, PF=1
    mov eax, 0x80000001
    sar eax, 1                 ; 0xC0000000, CF=1, SF=1, PF=1
    mov eax, 0xFFFFFFFF
    sar eax, 31                ; 0xFFFFFFFF, CF=1, PF/SF
    mov eax, 0x7FFFFFFF
    sar eax, 31                ; 0, CF=1, ZF/PF
    ; ---- 16-bit: upper halves of EAX/EBX/EDX/ESI/EDI must survive ----
    mov eax, 0xDEAD8001
    mov ebx, 0xBEEF8000
    mov edx, 0xCAFE8000
    mov esi, 0x1234FFFF
    mov edi, 0x56788000
    shl ax, 1                  ; AX=0002, CF=OF=1, upper EAX preserved
    shr bx, 1                  ; BX=4000, CF=0 OF=1
    sar dx, 1                  ; DX=C000, CF=0 OF=0
    sar si, 15                 ; SI=FFFF, CF=1
    mov cl, 16
    shr di, cl                 ; count 16 on 16-bit op (masked count is 16): 0, CF=1, ZF/PF
    ; ---- 8-bit ----
    mov eax, 0xAAAAAA81
    mov ebx, 0xBBBBBB80
    mov edx, 0xCCCCCC80
    shl al, 1                  ; AL=02, CF=1 OF=1
    shr bl, 1                  ; BL=40, CF=0 OF=1
    sar dl, 1                  ; DL=C0, CF=0 OF=0
    mov cl, 7
    mov al, 0x7F
    sar al, cl                 ; 0, CF=1, ZF/PF
    mov al, 0x81
    shl al, cl                 ; 81<<7 -> 80, CF=0? CF=original bit(8-7)=bit1 of 0x81=0; SF=1
    ; ---- memory destinations ----
    mov dword [0x1000], 0x80000001
    shl dword [0x1000], 1      ; -> 00000002, CF=OF=1
    mov word [0x1004], 0x8001
    shr word [0x1004], 1       ; -> 4000, CF=OF=1
    mov byte [0x1006], 0x80
    mov cl, 1
    sar byte [0x1006], cl      ; -> C0, CF=0, OF=0, SF=PF=1
    mov word [0x1008], 0x0001
    shl word [0x1008], 15      ; -> 8000, CF=0, SF=1, PF=0
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
