; Upload with -Mode32. Define LARGE for a full serial transfer across 64 KiB.
bits 32
org 0x2000
    cmp esp,0x800000
    jne fail
    mov ebp,0x13572468
    push word 0x1234
    cmp esp,0x7ffffe
    jne fail
    pop ax
    cmp ax,0x1234
    jne fail
    push dword 0x12345678
    call compute
    cmp eax,0x1234567b
    jne fail
    cmp ebp,0x13572468
    jne fail
    cmp esp,0x800000
    jne fail
    mov edx,0x3f8
    mov al,'3'
    out dx,al
    mov al,'2'
    out dx,al
    mov al,13
    out dx,al
    mov al,10
    out dx,al
    hlt
fail:
    ud2

%ifdef LARGE
    times 0xdffe-($-$$) db 0xa5
    ; MOV starts at 0xfffe and its immediate straddles the boundary.
crossing:
    mov eax,0x87654321
    cmp eax,0x87654321
    jne near fail
    ret
    times 0x11000-($-$$) db 0x5a
%endif
compute:
    push ebp
    mov ebp,esp
    sub esp,16
%ifdef LARGE
    call crossing
%endif
    push dword [ebp+8]
    pop eax
    mov ecx,2
again:
    inc eax
    loop again
    mov edx,increment
    call edx
    mov dword [esp],check_value
    call [esp]
    leave
    ret 4
increment:
    inc eax
    ret
check_value:
    cmp eax,0x1234567b
    jne near fail
    jmp near checked
    ud2
checked:
    ret
