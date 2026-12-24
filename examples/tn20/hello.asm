; Read the message directly from the downloaded code image.
bits 16
org 0x2000
    mov si,message
next:
    mov al,[si]
    test al,al
    jz done
    push ax
    mov dx,0x3fd
wait_tx:
    in al,dx
    test al,0x20
    jz wait_tx
    pop ax
    mov dx,0x3f8
    out dx,al
    inc si
    jmp next
done:
    hlt
message db 'Hello from Xianli-32 SDRAM!',13,10,0
