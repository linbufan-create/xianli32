; T-M1-004: ADD/ADC/SUB/SBB/CMP 8/32-bit results and six status flags.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
    ; 32-bit add carry-out / zero / parity / auxiliary carry.
    mov eax, 0xFFFFFFFF
    mov ebx, 0x00000001
    add eax, ebx               ; eax=0 flags=0x57
    adc eax, ebx               ; 0+1+CF(1)=2 flags=0x02
    mov ecx, 0x7FFFFFFF
    add ecx, ebx               ; ecx=0x80000000 OF/SF/PF/AF set
    sub ecx, ebx               ; ecx=0x7FFFFFFF OF/AF/PF set
    sbb ecx, ebx               ; ecx=0x7FFFFFFE, CF=0 was entered
    ; 32-bit ADC with CF=1 and SBB with CF=1.
    mov edx, 0xFFFFFFFF
    mov esi, 0xFFFFFFFF
    add edx, esi               ; edx=0xFFFFFFFE CF=1 AF=1 SF=1
    adc edx, esi               ; edx=0xFFFFFFFE CF=1 AF=1 SF=1
    sub edx, esi               ; edx=0xFFFFFFFF CF=1 PF/AF/SF set
    mov esi, 0
    sbb edx, esi               ; edx=0xFFFFFFFE CF=1 SF set
    ; CMP must not write its destination.
    cmp edx, eax
    cmp edx, 0xFFFFFFFE
    ; 8-bit arithmetic with carry/borrow entry.
    mov al, 0xFF
    mov bl, 0x01
    add al, bl                 ; al=0 CF/PF/AF/ZF
    adc al, bl                 ; al=2, CF=1 entered
    mov cl, 0x80
    sub cl, bl                 ; cl=0x7F OF/AF
    sbb cl, bl                 ; cl=0x7E, CF=1 entered
    mov dl, 0x7F
    add dl, bl                 ; dl=0x80 OF/SF/AF/PF
    sub dl, 0xFF               ; dl=0x81? 0x80-0xFF=0x81 CF=1 OF=1? independent model computes
    sbb dl, bl                 ; exercise borrow-in after CF=1
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
