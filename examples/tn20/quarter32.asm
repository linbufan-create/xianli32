; 256 KiB image. Verify the last word and the high return address.
bits 32
org 0x2000
    cmp dword [0x41ffc],0xdeadbeef
    je near high
    ud2
    times 0x3ffc0-($-$$) db 0x96
high:
    call get_ip
get_ip:
    pop eax
    cmp eax,get_ip
    jne fail
    mov dx,0x3f8
    mov al,'Q'
    out dx,al
    mov al,13
    out dx,al
    mov al,10
    out dx,al
    hlt
fail:
    ud2
    times 0x3fffc-($-$$) db 0x69
    dd 0xdeadbeef
