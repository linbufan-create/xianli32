; Xianli-32 Tang Nano 20K guest. Execute from CS base FFFF0000.
; Ordinary 16-bit x86 with operand/address overrides. No data ROM alias.
; A byte x on COM1 requests the 32-bit result x * 0x10203 + 0x12345678.
bits 16
org 0
start:
    cli
    mov esp, 0x2000
    mov dx, 0x3fb
    mov al, 0x80
    out dx, al
    mov dx, 0x3f8
    mov al, 44              ; 27 MHz / (16 * 44) = 38352 baud
    out dx, al
    inc dx
    xor al, al
    out dx, al
    mov dx, 0x3fb
    mov al, 3
    out dx, al
    dec dx
    mov al, 7
    out dx, al
    mov dx, 0x3ff
    mov al, 0xa5
    out dx, al
    in al, dx
    cmp al, 0xa5
    jne fail

%ifdef SDRAM
    %include "sdram.inc"
%endif

    ; Partial writes, unaligned dword access, 32-bit SIB and a memory RMW.
    mov eax, 0x13570000
    mov ah, 0x24
    mov al, 0x68
    mov ebx, 0x0101
    mov esi, 3
    mov [ebx + esi * 4 + 8], eax
    add dword [0x0115], 0x10
    mov edi, [0x0115]
    cmp edi, 0x13572478
    jne fail
    push edi
    pop ecx
    cmp ecx, edi
    jne fail
    cmp esp, 0x2000
    jne fail

    ; Check both halves of a 32x32 product and the complete 64-bit dividend.
    mov eax, 0x80000005
    mov ebx, 3
    mul ebx
    jnc fail
    cmp edx, 1
    jne fail
    cmp eax, 0x8000000f
    jne fail
    div ebx
    cmp eax, 0x80000005
    jne fail
    test edx, edx
    jnz fail
    mov eax, -100
    cdq
    mov ecx, 7
    idiv ecx
    cmp eax, -14
    jne fail
    cmp edx, -2
    jne fail
    imul edi, eax, -3
    cmp edi, 42
    jne fail
    mov eax, 0x40000001
    shl eax, 2
    jnc fail
    cmp eax, 4
    jne fail

    mov al, 1
    out 0x80, al            ; Software progress LED.
    call banner
    mov ebx, 0x55415254
    call print_hex
poll:
    mov dx, 0x3fd
    in al, dx
    test al, 1
    jz poll
    mov dx, 0x3f8
    in al, dx
    movzx ebx, al
%ifdef SDRAM
    mov esi, ebx
%endif
    imul ebx, ebx, 0x10203
    add ebx, 0x12345678
%ifdef SDRAM
    ; Round-trip the result through the final 1 KiB, indexed by the input.
    mov edi, 0x7ffc00
    mov [edi + esi * 4], ebx
    xor ebx, ebx
    mov ebx, [edi + esi * 4]
%endif
    call banner
    call print_hex
    jmp poll

fail:
    mov al, 2
    out 0x80, al
    mov al, '!'
    call putc
    mov eax, 0xbad00001
    hlt

%macro emit 1
    mov al, %1
    call putc
%endmacro
banner:
%define label_text 'XIANLI32-TN20 PASS '
%strlen n label_text
%assign i 1
%rep n
%substr ch label_text i
    emit ch
%assign i i+1
%endrep
    ret

print_hex:
    mov cx, 8
digit:
    rol ebx, 4
    mov al, bl
    and al, 15
    cmp al, 10
    jb decimal
    add al, 'A' - '0' - 10
decimal:
    add al, '0'
    call putc
    loop digit
    emit 13
    emit 10
    ret

putc:
    push ax
    mov dx, 0x3fd
.wait:
    in al, dx
    test al, 0x20
    jz .wait
    pop ax
    mov dx, 0x3f8
    out dx, al
    ret

times 0xfff0-($-$$) db 0x90
    cli
    jmp near start
times 0x10000-($-$$) db 0x90
