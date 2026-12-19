; m2_selftest.asm -- self-checking M2 arithmetic/string/IO slice for Xianli-32.
; Flat 16-bit real-mode program loaded at physical 0x1000. Ends in HLT with
; EAX=0x5A5A1234 on success or EAX=0xBAD000nn on failure. ASCII only.
[BITS 16]
[ORG 0x1000]

%macro fail 1
    mov eax, 0xBAD00000 + %1
    jmp near halt
%endmacro

%macro expect32 2
    cmp eax, %1
    je %%ok
    fail %2
%%ok:
%endmacro

start:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x8000

; ---- MOVZX / MOVSX ----
    mov ebx, 0x12348080
    movsx eax, bl
    expect32 0xFFFFFF80, 1
    movzx edx, bx
    cmp edx, 0x8080
    je .zxok
    fail 2
.zxok:
    movzx eax, byte [byte_val]
    expect32 0x000000F2, 3
    movsx edx, byte [byte_val]
    cmp edx, 0xFFFFFFF2
    je .sxok
    fail 4
.sxok:
    movsx ecx, word [word_val]
    cmp ecx, 0xFFFF8001
    je .sxwok
    fail 5
.sxwok:
    mov eax, 0xDEADBEEF
    movzx ax, byte [byte_val]
    expect32 0xDEAD00F2, 6
    mov eax, 0xDEADBEEF
    movsx ax, byte [byte_val]
    expect32 0xDEADFFF2, 7

; ---- BSWAP ----
    mov eax, 0x12345678
    bswap eax
    expect32 0x78563412, 8
    bswap eax
    expect32 0x12345678, 9

; ---- SHL / SHR / SAR / rotates ----
    mov eax, 0x80000001
    shl eax, 1
    jc .cfshl
    fail 10
.cfshl:
    expect32 0x00000002, 11
    sar eax, 1
    expect32 0x00000001, 12
    shr eax, 1
    jc .cfshr
    fail 13
.cfshr:
    expect32 0x00000000, 14
    mov eax, 0x80000005
    rol eax, 1
    jc .cfrol
    fail 15
.cfrol:
    expect32 0x0000000B, 16
    ror eax, 1
    expect32 0x80000005, 17
    stc
    mov eax, 0x80000000
    rcl eax, 1
    expect32 0x00000001, 18
    stc
    rcr eax, 1
    expect32 0x80000000, 19
    mov cl, 33
    mov eax, 1
    shl eax, cl
    expect32 0x00000002, 20
    mov cl, 0
    mov eax, 0x12345678
    shl eax, cl
    expect32 0x12345678, 21
    mov eax, 0x12340001
    shl ax, 1
    expect32 0x12340002, 22
    mov eax, 0xFFFFFF80
    sar eax, 4
    expect32 0xFFFFFFF8, 23

; ---- SHLD / SHRD ----
    mov eax, 0x12345678
    mov ebx, 0x9ABCDEF0
    shld eax, ebx, 8
    jnc .shldcfok
    fail 24
.shldcfok:
    expect32 0x3456789A, 24
    shrd eax, ebx, 8
    jc .cfshrd
    fail 25
.cfshrd:
    expect32 0xF0345678, 26
    mov eax, 0x12345678
    mov ebx, 0x9ABCDEF0
    shld eax, ebx, 4
    expect32 0x23456789, 27
    shrd eax, ebx, 12
    expect32 0xEF023456, 28

; ---- IMUL two/three operand ----
    mov eax, 0xFFFFFFFD
    mov ebx, 7
    imul eax, ebx
    jo .badof
    expect32 0xFFFFFFEB, 29
.badof:
    mov eax, 0x40000000
    mov ebx, 4
    imul eax, ebx
    jo .ovfok
    fail 30
.ovfok:
    jc .ovfcf
    fail 31
.ovfcf:
    mov eax, 7
    imul ecx, eax, -3
    jo .badim3
    cmp ecx, 0xFFFFFFEB
    je .im3ok
    fail 32
.badim3:
.badim3b:
.im3ok:
    imul edx, eax, 0x1234
    cmp edx, 0x00007F6C
    je .im32ok
    fail 33
.im32ok:

; ---- MUL / DIV one operand ----
    mov eax, 0x00010000
    mov ebx, 0x00010000
    mul ebx
    jc .mulc
    fail 34
.mulc:
    cmp edx, 1
    je .mulhi
    fail 35
.mulhi:
    expect32 0x00000000, 36
    mov eax, 0xFFFFFFFE
    mov ebx, 3
    imul ebx
    jo .mulbad
    cmp edx, 0xFFFFFFFF
    jne .mulbad
    cmp eax, 0xFFFFFFFA
    jne .mulbad
    jmp .mulok
.mulbad:
    fail 37
.mulok:
    mov eax, 0
    mov edx, 0
    mov eax, 100
    mov ebx, 7
    div ebx
    expect32 14, 38
    cmp edx, 2
    je .divok
    fail 39
.divok:
    mov eax, 0xFFFFFF9C
    mov edx, 0xFFFFFFFF
    mov ebx, 7
    idiv ebx
    cmp eax, 0xFFFFFFF2
    jne .idivbad
    cmp edx, 0xFFFFFFFE
    jne .idivbad
    jmp .idivok
.idivbad:
    fail 40
.idivok:
    mov ax, 0x00FE
    mov bl, 3
    mul bl
    cmp ax, 0x02FA
    je .mul8ok
    fail 41
.mul8ok:
    mov ax, 100
    mov bl, 7
    div bl
    cmp ax, 0x020E
    je .div8ok
    fail 42
.div8ok:

; ---- String ops, 32-bit address/count form ----
    cld
    mov edi, dest1
    mov ecx, 4
    mov al, 0x5A
    a32 rep stosb
    cmp ecx, 0
    jne .stosbad
    cmp edi, dest1 + 4
    jne .stosbad
    cmp dword [dest1], 0x5A5A5A5A
    je .stosok
.stosbad:
    fail 43
.stosok:
    mov esi, dest1
    mov edi, dest2
    mov ecx, 4
    a32 rep movsb
    cmp dword [dest2], 0x5A5A5A5A
    je .movsok
    fail 44
.movsok:
    mov esi, dest1
    mov edi, dest3
    mov ecx, 2
    a32 rep movsw
    cmp dword [dest3], 0x5A5A5A5A
    je .movswok
    fail 45
.movswok:
    mov al, 0x5A
    mov edi, dest1
    mov ecx, 4
    a32 repne scasb
    jne .scasbad
    cmp ecx, 3
    jne .scasbad
    cmp edi, dest1 + 1
    jne .scasbad
    jmp .scasok
.scasbad:
    fail 46
.scasok:
    mov al, 0x99
    mov edi, dest1
    mov ecx, 4
    a32 repne scasb
    je .scasbad2
    cmp ecx, 0
    jne .scasbad2
    cmp edi, dest1 + 4
    jne .scasbad2
    jmp .scasok2
.scasbad2:
    fail 47
.scasok2:
    mov esi, dest1
    mov edi, dest2
    mov ecx, 4
    a32 repe cmpsb
    jne .cmpsbad
    cmp ecx, 0
    jne .cmpsbad
    cmp esi, dest1 + 4
    jne .cmpsbad
    jmp .cmpsok
.cmpsbad:
    fail 48
.cmpsok:
    mov byte [dest2 + 2], 0x5B
    mov esi, dest1
    mov edi, dest2
    mov ecx, 4
    a32 repe cmpsb
    je .cmpsbad2
    cmp ecx, 1
    jne .cmpsbad2
    jmp .cmpsok2
.cmpsbad2:
    fail 49
.cmpsok2:
    mov esi, dest1
    mov eax, 0x11111111
    a32 lodsb
    expect32 0x1111115A, 50
    cmp esi, dest1 + 1
    je .lodsok
    fail 51
.lodsok:
    mov esi, dest1
    mov eax, 0x11111111
    a32 lodsw
    expect32 0x11115A5A, 52

; ---- 16-bit address-size string uses CX and DI; high regs untouched ----
    mov ecx, 0x00070003
    mov edi, 0xDEAD0000 + dest4
    mov ax, 0x1234
    rep stosw
    cmp ecx, 0x00070000
    jne .stos16bad
    cmp edi, 0xDEAD0000 + dest4 + 6
    jne .stos16bad
    cmp ax, 0x1234
    jne .stos16bad
    cmp word [dest4 + 4], 0x1234
    je .stos16ok
.stos16bad:
    fail 53
.stos16ok:
; ---- DF=1 backward copy ----
    std
    mov esi, dest1 + 3
    mov edi, dest5 + 3
    mov ecx, 4
    a32 rep movsb
    cld
    cmp dword [dest5], 0x5A5A5A5A
    je .backok
    fail 54
.backok:
    cmp esi, dest1 - 1
    jne .backbad
    cmp edi, dest5 - 1
    je .backok2
.backbad:
    fail 55
.backok2:

; ---- Port I/O (testbench models port 0x81 read as 0xC3, captures OUT) ----
    mov al, 0x5A
    out 0x80, al
    mov eax, 0x12345600
    in al, 0x81
    expect32 0x123456C3, 56
    mov ax, 0xABCD
    mov dx, 0x0081
    out dx, ax
    mov eax, 0x11110000
    in ax, dx
    expect32 0x111100C3, 57

    mov eax, 0x5A5A1234
halt:
    hlt
    jmp near halt

byte_val: db 0xF2
align 2
word_val: dw 0x8001
align 4
dest1: times 8 db 0
dest2: times 8 db 0
dest3: times 8 db 0
dest4: times 8 db 0
dest5: times 8 db 0
