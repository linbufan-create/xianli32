; T-M2-016: MOV accumulator <-> moffs8/16/32, opcodes A0/A1/A2/A3.
; Regression for the A3 #UD found by the independent SoC B test.
; Expected bytes/registers below are described from the Intel SDM encoding;
; hand-derived vectors live in verification/ref/test_m2_ref.py.
;   A0/A2: AL only; 66 is ignored for operand width.
;   A1/A3: AX by default; 66 selects EAX.
;   Literal offset is 16-bit by default; 67 selects 32-bit zero-extended.
;   MOV never changes EFLAGS. All key moffs bytes are emitted with db so
;   NASM cannot silently pick a different instruction form.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
    ; Deterministic flags: EAX=FFFFFFFF, EFLAGS=00000096 after DEC.
    xor eax, eax
    dec eax

    ; ---- byte moffs, 66 ignored for width (A2/A0) ----
    mov dword [0x1000], 0x11223344
    mov eax, 0xA1B2C3D4
    db 0x66, 0xA2, 0x00, 0x10    ; mov [1000h],al -> 112233D4h, AL=D4
    db 0x66, 0xA0, 0x01, 0x10    ; mov al,[1001h] -> AL=33h, EAX=A1B2C333h
    mov al, 0xAB                 ; EAX=A1B2C3ABh; MOV preserves flags
    db 0xA2, 0x02, 0x10          ; mov [1002h],al -> memory 1122ABD4h
    db 0xA0, 0x03, 0x10          ; mov al,[1003h] -> AL=11h, EAX=A1B2C311h

    ; ---- default operand size 16: A3/A1 touch only AX/low word ----
    mov dword [0x1010], 0x55667788
    mov eax, 0xA1B2C3D4
    db 0xA3, 0x10, 0x10          ; mov [1010h],ax -> bytes D4 C3 66 55
    db 0xA1, 0x10, 0x10          ; mov ax,[1010h] -> EAX=A1B2C3D4h
    mov eax, 0x01020304
    db 0xA3, 0x10, 0x10          ; stores new AX=0304h -> bytes 04 03 66 55
    mov eax, 0x55667788
    db 0xA1, 0x10, 0x10          ; loads AX=0304h -> EAX=55660304h
    mov dword [0x1010], 0x55667788
    mov eax, 0x11223344
    db 0xA1, 0x10, 0x10          ; load AX=7788h -> EAX=11227788h

    ; ---- operand size 32 with 66: full accumulator/memory dword ----
    mov dword [0x1014], 0x01020304   ; distinct sentinel 04030201h
    mov eax, 0xAABBCCDD
    db 0x66, 0xA3, 0x14, 0x10    ; mov [1014h],eax -> bytes DD CC BB AA
    mov eax, 0x55667788
    db 0x66, 0xA1, 0x14, 0x10    ; mov eax,[1014h] -> EAX=AABBCCDDh
    mov dword [0x1018], 0x11223344   ; sentinel for the next store
    mov eax, 0xCAFEBABE
    db 0x66, 0xA3, 0x18, 0x10    ; mov [1018h],eax -> bytes BE BA FE CA
    mov eax, 0x01020304
    db 0x66, 0xA1, 0x18, 0x10    ; load back EAX=CAFEBABEh

    ; ---- address size 32 with 67: 4-byte moffs, default operand 16 ----
    mov dword [0x1020], 0x8899AABB
    mov eax, 0x11223344
    db 0x67, 0xA3, 0x20, 0x10, 0x00, 0x00   ; mov [00001020h],ax -> bytes 44 33 99 88
    mov eax, 0x01020304
    db 0x67, 0xA1, 0x20, 0x10, 0x00, 0x00   ; mov ax,[00001020h] -> 01023344h
    mov eax, 0x01020304
    db 0x67, 0xA1, 0x22, 0x10, 0x00, 0x00   ; high word load -> 01028899h

    ; ---- 67 + 66: 32-bit offset and 32-bit operand ----
    mov dword [0x1024], 0xDEADBEEF
    mov eax, 0xCAFEBABE
    db 0x66, 0x67, 0xA3, 0x24, 0x10, 0x00, 0x00   ; mov [00001024h],eax
    mov eax, 0x01020304
    db 0x67, 0x66, 0xA1, 0x24, 0x10, 0x00, 0x00   ; mov eax,[00001024h]

    ; ---- byte moffs with 32-bit zero-extended offset ----
    mov dword [0x1028], 0x01020304
    mov al, 0x7E
    db 0x67, 0xA2, 0x28, 0x10, 0x00, 0x00   ; byte store 7Eh to 1028h
    mov eax, 0xAABBCCDD
    db 0x67, 0xA0, 0x29, 0x10, 0x00, 0x00   ; byte load from 1029h = 03h
    ; Final EFLAGS must still be 00000096h.
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
