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
    mov al,44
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
    jne idle
    call getbyte
    mov cl,al
    call getbyte
    mov ch,al
    test cx,cx
    jz bad_length
    cmp cx,0xe000
    ja bad_length
    mov si,cx
    call getbyte
    mov di,ax
    call getbyte
    mov ah,al
    mov bx,di
    mov al,bl
    mov bp,ax
    line 'XL32 SEND'
    mov di,0x2000
receive:
    call getbyte
    mov [di],al
    inc di
    dec cx
    jnz receive

    ; CRC-16/MODBUS on a separate SDRAM read pass.
    mov di,0x2000
    mov cx,si
    mov bx,0xffff
verify:
    mov al,[di]
    xor bl,al
    mov ah,8
bitloop:
    shr bx,1
    jnc skip
    xor bx,0xa001
skip:
    dec ah
    jnz bitloop
    inc di
    dec cx
    jnz verify
    cmp bx,bp
    jne bad_crc
    line 'XL32 RUN'
    call drain
    xor eax,eax
    out 0x80,al
    xor ebx,ebx
    xor ecx,ecx
    xor edx,edx
    xor esi,esi
    xor edi,edi
    xor ebp,ebp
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
