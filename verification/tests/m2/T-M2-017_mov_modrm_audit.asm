; T-M2-017: audit the MOV ModRM families next to the A0-A3 direct-offset forms.
; Covers 88/8A (8-bit), 89/8B (16/32-bit), C6/C7 /0 (imm8/16/32) in both
; directions, register/memory operands and 16/32-bit addressing.
; Key instruction bytes are emitted with db to pin the exact encoding.
; The fault seen in the B test was A3 only; this is a permanent guard that
; A0-A3 handling or decoder corrections do not regress the neighbouring forms.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
    ; Deterministic flags preserved by every MOV form in this test.
    xor eax, eax
    dec eax

    ; ---- 88 /r MOV r/m8,r8 ----
    mov eax, 0x112233AA
    mov ebx, 0x44556677
    db 0x88, 0xC3                ; mov bl,al -> EBX=445566AAh
    mov ebx, 0x44556677
    db 0x88, 0xC7                ; mov bh,al -> EBX=4455AA77h

    ; ---- 8A /r MOV r8,r/m8 ----
    mov eax, 0x1122335C
    mov ebx, 0x44556677
    db 0x8A, 0xD8                ; mov bl,al -> EBX=4455665Ch

    ; ---- 89 /r MOV r/m16,r16 and 66 89 MOV r/m32,r32 ----
    mov eax, 0x11223344
    mov ebx, 0xAABBCCDD
    db 0x89, 0xD8                ; mov ax,bx -> EAX=1122CCDDh
    mov ebx, 0x44556677
    db 0x89, 0xC3                ; mov bx,ax -> EBX=4455CCDDh (AX=CCDDh)
    mov eax, 0x11223344
    db 0x66, 0x89, 0xC3          ; mov ebx,eax -> EBX=11223344h

    ; ---- 8B /r MOV r16,r/m16 and 66 8B MOV r32,r/m32 ----
    mov eax, 0x11223344
    mov ebx, 0xAABBCCDD
    db 0x8B, 0xC3                ; mov ax,bx -> EAX=1122CCDDh
    mov eax, 0x89ABCDEF
    mov ebx, 0xAAAAAAAA
    db 0x66, 0x8B, 0xD8          ; mov ebx,eax -> EBX=89ABCDEFh

    ; ---- 16-bit [bx] memory: 89/8B/88/8A with AX/EAX/AL ----
    mov ebx, 0x00001080
    db 0x66, 0xC7, 0x07, 0xDD, 0xCC, 0xBB, 0xAA   ; dword [bx]=AABBCCDDh
    mov eax, 0x11223344
    db 0x89, 0x07                ; mov [bx],ax -> bytes 44 33 BB AA
    mov eax, 0x01020304
    db 0x8B, 0x07                ; mov ax,[bx] -> EAX=01023344h
    mov eax, 0x556677EE
    db 0x88, 0x07                ; mov [bx],al -> bytes EE 33 BB AA
    mov eax, 0xAABBCCDD
    db 0x8A, 0x07                ; mov al,[bx] -> AL=EEh, EAX=AABBCCEEh
    mov eax, 0x12345678
    db 0x66, 0x89, 0x07          ; mov dword [bx],eax -> bytes 78 56 34 12
    mov eax, 0xAAAAAAAA
    db 0x66, 0x8B, 0x07          ; mov eax,[bx] -> EAX=12345678h

    ; ---- C6/C7 /0 immediate to memory, mod=00 rm=111 [bx] ----
    db 0xC7, 0x07, 0x34, 0x12    ; word [bx]=1234h -> bytes 34 12 34 12
    db 0xC6, 0x07, 0x5A          ; byte [bx]=5Ah -> bytes 5A 12 34 12
    db 0x66, 0xC7, 0x07, 0xEF, 0xBE, 0xAD, 0xDE   ; dword [bx]=DEADBEEFh

    ; ---- disp8 [bx+4]: 89/8B/C6 with the same base register ----
    db 0x66, 0xC7, 0x47, 0x04, 0x11, 0x22, 0x33, 0x44   ; dword [bx+4]=44332211h
    db 0x89, 0x47, 0x04          ; mov [bx+4],ax (AX=5678h) -> bytes 78 56 33 44
    mov eax, 0xAAAAAAAA
    db 0x8B, 0x47, 0x04          ; mov ax,[bx+4] -> AX=5678h, EAX=AAAA5678h
    db 0xC6, 0x47, 0x04, 0x9A    ; mov byte [bx+4],9Ah -> bytes 9A 56 33 44

    ; ---- addr16 disp16: C7 06 writes immediate only; sentinel upper bytes stay ----
    db 0x66, 0xC7, 0x06, 0x8A, 0x10, 0xDD, 0xCC, 0xBB, 0xAA   ; [108Ah]=AABBCCDDh
    db 0xC7, 0x06, 0x8A, 0x10, 0x34, 0x12    ; word [108Ah]=1234h -> 34 12 BB AA

    ; ---- addr32 disp32 via 67: 89/8B/C7/C6 and byte 88/8A ----
    db 0x66, 0xC7, 0x06, 0x90, 0x10, 0xDD, 0xCC, 0xBB, 0xAA   ; dword [1090h]=AABBCCDDh
    mov eax, 0xCAFEBABE
    db 0x66, 0x67, 0x89, 0x05, 0x90, 0x10, 0x00, 0x00   ; mov [00001090h],eax
    db 0x67, 0x66, 0x8B, 0x1D, 0x90, 0x10, 0x00, 0x00   ; mov ebx,[00001090h]
    db 0x66, 0x67, 0xC7, 0x05, 0x94, 0x10, 0x00, 0x00, 0x78, 0x56, 0x34, 0x12   ; dword imm32
    db 0x67, 0x66, 0x8B, 0x0D, 0x94, 0x10, 0x00, 0x00   ; mov ecx,[00001094h]
    db 0x66, 0x67, 0xC7, 0x05, 0x98, 0x10, 0x00, 0x00, 0x11, 0x22, 0x33, 0x44   ; dword sentinel
    db 0x67, 0xC6, 0x05, 0x98, 0x10, 0x00, 0x00, 0x5A   ; byte [1098h]=5Ah
    db 0x67, 0x88, 0x05, 0x9C, 0x10, 0x00, 0x00          ; mov [109Ch],al (AL=BEh)
    mov ebx, 0x11223344
    db 0x67, 0x8A, 0x1D, 0x9C, 0x10, 0x00, 0x00          ; mov bl,[109Ch] -> EBX=112233BEh

    ; Final EFLAGS must still be 00000096h.
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
