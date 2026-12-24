; ROM-resident XL32 monitor. The stack grows below the receive buffer.
bits 16
org 0
%macro line 1
    %strlen n %1
    %assign i 1
    %rep n
        %substr ch1 %1 i
        mov al,ch1
        call putc
        %assign i i+1
    %endrep
    mov al,13
    call putc
    mov al,10
    call putc
%endmacro

start:
    mov esp,0x2000
    call drain
    mov dx,0x3fb
    mov al,0x80
    out dx,al
    mov dx,0x3f8
    ; 27 MHz / (16 * 3) = 562500 baud.
    mov al,3
    out dx,al
    inc dx
    xor al,al
    out dx,al
    mov dx,0x3fb
    mov al,3
    out dx,al
    mov dx,0x3fa
    mov al,7
    out dx,al
    in al,0x81
    cmp al,1
    je finished
    cmp al,2
    jne ready
    line 'XL32 FAULT'
    jmp ready
finished:
    line 'XL32 DONE'
ready:
    mov al,1
    out 0x80,al
    line 'XL32 READY'
idle:
    mov dx,0x3fd
    in al,dx
    test al,0x1e
    jnz bad_uart
    test al,1
    jz idle
    mov dx,0x3f8
    in al,dx
    cmp al,'?'
    je ready
    cmp al,'X'
    jne idle
    call getbyte
    cmp al,'L'
    jne idle
    call getbyte
    cmp al,'3'
    jne idle
    call getbyte
    cmp al,'2'
    je legacy
    cmp al,'3'
    jne idle
    push ax
    call getbyte
    mov cl,al
    call getbyte
    mov ch,al
    mov si,cx
    call getbyte
    mov cl,al
    call getbyte
    mov ch,al
    shl ecx,16
    mov cx,si
    test ecx,ecx
    jz bad_length
    ; Leave 64 KiB at the top of SDRAM for the 32-bit stack.
    cmp ecx,0x7ee000
    ja bad_length
    jmp length_ok
legacy:
    push ax
    xor ecx,ecx
    call getbyte
    mov cl,al
    call getbyte
    mov ch,al
    test cx,cx
    jz bad_length
    cmp cx,0xe000
    ja bad_length
length_ok:
    mov esi,ecx
    call getbyte
    mov di,ax
    call getbyte
    mov ah,al
    mov bx,di
    mov al,bl
    mov bp,ax
    line 'XL32 SEND'
    mov edi,0x2000
receive:
    call getbyte
    mov [edi],al
    inc edi
    dec ecx
    jnz receive

    ; Build the reflected MODBUS table at 0x400..0x5ff, below the ROM stack.
    ; Regenerate each upload because the previous guest owns all SDRAM.
    mov ecx,esi
    xor si,si
table_entry:
    mov bx,si
    shr bx,1
    mov ah,8
table_bit:
    shr bx,1
    jnc table_next
    xor bx,0xa001
table_next:
    dec ah
    jnz table_bit
    mov [si+0x400],bx
    add si,2
    cmp si,512
    jne table_entry
    ; Verify the stored bytes in a separate SDRAM read pass.
    mov edi,0x2000
    mov bx,0xffff
verify:
    mov al,[edi]
    xor al,bl
    movzx si,al
    add si,si
    mov bl,bh
    xor bh,bh
    xor bx,[si+0x400]
    inc edi
    dec ecx
    jnz verify
    cmp bx,bp
    jne bad_crc
    line 'XL32 RUN'
    call drain
    xor eax,eax
    out 0x80,al
    xor ebx,ebx
    xor ecx,ecx
    pop dx
    xor esi,esi
    xor edi,edi
    xor ebp,ebp
    cmp dl,'3'
    mov edx,0
    jne enter16
    mov esp,0x800000
    jmp 8:0x2000
enter16:
    jmp 0:0x2000

getbyte:
    mov ebx,0x20000
    mov dx,0x3fd
.poll:
    in al,dx
    test al,0x1e
    jnz bad_uart
    test al,1
    jnz .read
    dec ebx
    jnz .poll
    line 'XL32 TIMEOUT'
    jmp recover
.read:
    mov dx,0x3f8
    in al,dx
    ret
bad_uart:
    line 'XL32 UART'
    jmp recover
bad_length:
    line 'XL32 LENGTH'
    jmp recover
bad_crc:
    line 'XL32 CRC'
recover:
    mov esp,0x2000
    mov dx,0x3fa
    mov al,3
    out dx,al
    jmp ready
drain:
    mov dx,0x3fd
.wait:
    in al,dx
    test al,0x40
    jz .wait
    ret
putc:
    push ax
    mov dx,0x3fd
.wait:
    in al,dx
    test al,0x20
    jz .wait
    pop ax
    mov dx,0x3f8
    out dx,al
    ret

times 0xfff0-($-$$) db 0x90
    cli
    jmp near start
times 0x10000-($-$$) db 0x90
