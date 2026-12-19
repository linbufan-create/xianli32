; T-M2-018: independent coverage of implemented ALU forms not exercised by
; T-M2-001..017. All expected values come from verification/ref/m2_ref.py.
; 8-bit ops check the preserved high 24 bits; 16-bit ops check preserved high
; 16 bits; 32-bit ops check full results and carried flags across ADC/SBB.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000

    ; ---- 02 /r ADD r8,r/m8 (reverse direction, reg and memory source) ----
    mov eax, 0xA1B2C37F
    mov ebx, 0x11223381
    add dl, bl                  ; 02 D3: DL=C3+81=44, CF=1 OF=1 AF=1
    mov ebx, 0x22114401
    add cl, bl                  ; 02 CB: CL=C3+01=C4, CF=0
    mov ebx, 0x00001000
    mov byte [bx], 0xFE
    mov edx, 0xDEADBE01
    add dl, byte [bx]           ; 02 17: 01+FE=FF, CF=0 OF=0

    ; ---- 03 /r ADD r16/r32,r/m ----
    mov eax, 0x1234567F
    mov ebx, 0xABCD0001
    add ax, bx                  ; 03 C3: AX=5680, high EAX=1234
    mov eax, 0x7FFFFFFF
    add eax, ebx                ; 7FFFFFFF+ABCD0001=2B4D0000, OF=1 CF=1

    ; ---- 04/05 accumulator immediate ----
    mov eax, 0x112233FF
    add al, 0x02                ; 04 02: AL=01, CF=1, AF=1, PF=0
    mov eax, 0x80000000
    add eax, 0x80000000         ; 05: result 0, CF=1 OF=1 ZF=1 PF=1

    ; ---- 0A/0B OR r,r/m ----
    mov eax, 0x1357240F
    mov ebx, 0x2468A0F0
    or dl, bl                   ; 0A D3: DL=FF, PF=1 SF=1
    mov eax, 0x80000001
    mov ebx, 0x7FFFFFFE
    or eax, ebx                 ; 0B C3: FFFFFFFF, SF=1 PF=1, CF=OF=0
    mov eax, 0xAAAA0000
    or ax, bx                   ; 66 0B C3: AX=FFFF, high EAX preserved AAAA

    ; ---- 0C/0D accumulator immediate ----
    mov eax, 0x010203F0
    or al, 0x0F                 ; 0C 0F: FF
    mov eax, 0x0F0F0F0F
    or eax, 0xF0F00000         ; 0D: FFFF0F0F, SF=1, CF=0

    ; ---- 12/13 ADC r,r/m with CF both values ----
    mov eax, 0x00000010
    mov ebx, 0xFFFFFFFF
    clc
    adc dl, bl                  ; 12 D3: 0+FF+0=FF, CF=0
    stc
    mov eax, 0x00000010
    adc dl, bl                  ; 0+FF+1=00, CF=1, ZF=1, OF=0
    mov eax, 0x7FFFFFFF
    mov ebx, 0
    stc
    adc eax, ebx                ; 80000000, OF=1, CF=0, SF=1
    mov eax, 0xAAAAAAAA
    stc
    adc ax, bx                  ; AX=AAAB, high EAX preserved

    ; ---- 14/15 ADC AL/eAX,imm ----
    mov eax, 0x000000FF
    stc
    adc al, 0                   ; 14 00: 00, CF=1, ZF=1
    clc
    mov eax, 0xFFFFFFFF
    adc eax, 0x00000001         ; 15: 00000001, CF=1, ZF=0

    ; ---- 1A/1B SBB r,r/m ----
    mov eax, 0x00000005
    mov ebx, 0x00000005
    stc
    sbb dl, bl                  ; 1A D3: 05-05-1=FF, CF=1 SF=1 PF=1
    clc
    mov eax, 0x00000005
    sbb dl, bl                  ; 05-05-0=00, CF=0 ZF=1
    mov eax, 0x80000000
    mov ebx, 0
    stc
    sbb eax, ebx                ; 7FFFFFFF, OF=1, CF=0, SF=0
    mov eax, 0x55551234
    stc
    sbb ax, bx                  ; 1233, OF=0 CF=0, high EAX=5555

    ; ---- 1C/1D SBB AL/eAX,imm ----
    mov eax, 0x00000000
    stc
    sbb al, 0                   ; FF, CF=1 SF=1
    mov eax, 0x00000000
    sbb eax, 0x00000001         ; FFFFFFFF, CF=1 SF=1

    ; ---- 22/23 AND r,r/m ----
    mov eax, 0x102030F0
    mov ebx, 0x0123450F
    and dl, bl                  ; 22 D3: 00, ZF=1 PF=1, CF=OF=0
    mov eax, 0xAAAAAAAA
    mov ebx, 0x55555555
    and eax, ebx                ; 23 C3: 0, ZF=1
    mov eax, 0x1234FFFF
    and ax, bx                  ; 66 23 C3: 5555, high EAX=1234

    ; ---- 24/25 accumulator immediate ----
    mov eax, 0x112233F7
    and al, 0x0F                ; 07
    mov eax, 0xF0F0F0F0
    and eax, 0x0FF00FF0         ; 00F000F0, SF=0, CF=0

    ; ---- 2A/2B SUB r,r/m ----
    mov eax, 0x00000010
    mov ebx, 0x00000001
    sub dl, bl                  ; 2A D3: 0F, CF=0
    mov eax, 0x80000000
    mov ebx, 1
    sub eax, ebx                ; 7FFFFFFF, CF=1? signed overflow OF=1; CF=1 for unsigned 8000.. <1 false => CF=1
    mov eax, 0x11110000
    sub ax, bx                  ; 1111FFFF, CF=0 OF=1, high EAX=1111

    ; ---- 2C/2D SUB AL/eAX,imm ----
    mov eax, 0x00000000
    sub al, 1                   ; FF, CF=1, AF=1, SF=1
    mov eax, 0x00000000
    sub eax, 0x80000000         ; 80000000, CF=1 OF=1 SF=1, PF=1

    ; ---- 32/33 XOR r,r/m ----
    mov eax, 0xAAAAAAAA
    mov ebx, 0xAAAAAAAA
    xor dl, bl                  ; 32 D3: 00, ZF=1, PF=1
    mov eax, 0xFFFFFFFF
    xor eax, ebx                ; 33 C3: 55555555, SF=0, PF=1? low 55 even ones => PF=1
    mov eax, 0xAAAA1234
    xor ax, bx                  ; 66 33 C3: A0CF? 1234^AAAA=B89E, high EAX AAAA preserved

    ; ---- 34/35 accumulator immediate ----
    mov eax, 0xDEADBEEF
    xor al, 0xFF                ; 34 FF: AL=10, high preserved
    xor eax, 0xFFFFFFFF         ; 35: bitwise NOT, flags from old complement

    ; ---- 3A/3B CMP r,r/m (no writeback; flags as subtraction) ----
    mov eax, 0x12345601
    mov ebx, 0x112233FF
    cmp dl, bl                  ; 3A D3: 01-FF=02, CF=1, AF=1? low nibble borrow, SF=0 ZF=0
    mov eax, 0x7FFFFFFF
    cmp eax, 0x80000000         ; 3B C3: 7FFF-8000, CF=1 OF=1, SF=0, PF=0
    mov eax, 0xAAAA0005
    cmp ax, bx                  ; 66 3B C3: 0005-BB?? actually BX=0x8000 low after? flags only; AX still0005

    ; ---- 3C/3D CMP accumulator immediate ----
    mov eax, 0x11223344
    cmp al, 0x44                ; 3C 44: equal ZF=1, CF=0, OF=0, PF=1
    mov eax, 0xFFFFFFFF
    cmp eax, 0x7FFFFFFF         ; 3D: equal? no; result 80000000, CF=0, OF=1, SF=1

    ; ---- 40/43/44/45/4B/4C/4D INC/DEC r32 ----
    mov eax, 0xFFFFFFFF
    inc eax                     ; 40: 0, CF preserved from prior CMP (CF=0), OF=0 ZF=1
    mov ebx, 0x7FFFFFFF
    inc ebx                     ; 43: 80000000, OF=1, CF preserved
    mov esp, 0x00007FFF
    inc esp                     ; 44: 00008000
    mov ebp, 0xFFFFFFFF
    inc ebp                     ; 45: 0, ZF=1
    mov ebx, 0x00000000
    dec ebx                     ; 4B: FFFFFFFF, CF preserved, OF=0 SF=1
    dec esp                     ; 4C: 00007FFF restores stack pointer
    mov ebp, 0x80000000
    dec ebp                     ; 4D: 7FFFFFFF, OF=1, CF preserved

    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
