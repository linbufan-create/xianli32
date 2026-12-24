; Execute MOV AL,imm8 / JMP BX in the last four bytes of SDRAM twice.
bits 16
org 0x2000
    mov edi,0x007ffffc
    mov dword [edi],0xe3ff41b0
    mov bx,first
    jmp edi
first:
    cmp al,'A'
    jne fail
    mov byte [edi+1],'B'
    mov bx,second
    jmp edi
second:
    cmp al,'B'
    jne fail
    mov dx,0x3f8
    out dx,al
    mov al,13
    out dx,al
    mov al,10
    out dx,al
    hlt
fail:
    ud2
