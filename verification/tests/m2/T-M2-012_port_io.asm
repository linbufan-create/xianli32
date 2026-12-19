; T-M2-012: accumulator IN/OUT in all eight base opcodes.
; Expected values follow the verification I/O slave contract in
; verification/rtl/tb_m2_golden.sv, with hand vectors in
; verification/ref/test_m2_ref.py::test_port_io_machine_and_trace:
;   fixed reads: 0081h=A1B2C3D4 0181h=5E6F7788 00FFh=FFEEDDCC 1234h=89ABCDEF
;   scratch latches: 0090h starts 11223344h, 0190h starts AABBCCDDh
;   OUT replaces only the addressed low lanes of a latch; IN returns the
;   selected low lanes zero-extended to 32 bits on the right;
;   unmapped reads return EEEEEEEEh; imm8 port is zero-extended; DX uses low16.
; This toy slave is not a real UART/PIC and inserts one wait state so the
; core's valid/ready/done handshake is exercised.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
    ; Deterministic flags to observe preservation: XOR clears CF/OF/AF;
    ; DEC 0 gives EAX=FFFFFFFF, AF=SF=PF=1, ZF=0, OF=0, CF stays 0.
    ; Including the always-one bit1, EFLAGS must stay 0x96 across all I/O.
    xor eax, eax
    dec eax

    ; ---- DX forms: port = DX[15:0]; base opcode selects AL/AX/EAX ----
    mov edx, 0xDEAD0181
    in al, dx              ; EAX=FFFFFF88h (byte 88h from port0181h)
    in ax, dx              ; EAX=FFFF7788h (word 7788h)
    in eax, dx             ; EAX=5E6F7788h (dword)
    mov edx, 0xCAFE0181    ; high DX changes; low16 still 0181h
    mov eax, 0x11223344
    in al, dx              ; EAX=11223388h (only AL replaced)
    mov eax, 0x11223344
    in ax, dx              ; EAX=11227788h (only AX replaced)

    ; ---- imm8 forms: port zero-extended; 66 ignored on byte forms ----
    mov eax, 0x87654321
    in al, 0x81            ; EAX=876543D4h (0081h low byte D4h)
    mov eax, 0x87654321
    in ax, 0x81            ; EAX=8765C3D4h (low word C3D4h)
    mov eax, 0x87654321
    in eax, 0x81           ; EAX=A1B2C3D4h (AND 66,EAX selected)
    mov eax, 0x11223344
    in al, 0x81            ; EAX=112233D4h
    in al, 0xFF            ; EAX=112233CCh (port00FFh, not FFFFh)
    in eax, 0xFF           ; EAX=FFEEDDCCh (port00FFh dword)
    mov edx, 0xDEAD1234
    in ax, dx              ; EAX=FFEECDEFh (port1234h low word CDEFh)
    in al, 0xFE            ; EAX=FFEECDEEh (unmapped port00FEh returns EE)

    ; ---- scratch0 @0090h: dword write/read, then byte lane update ----
    mov eax, 0xCAFEBABE
    out 0x90, eax          ; scratch0=CAFEBABEh
    in eax, 0x90           ; EAX=CAFEBABEh
    mov al, 0xAA           ; EAX=CAFEBAAAh (MOV preserves flags)
    out 0x90, al           ; scratch0=CAFEBAAAh (low byte AA, upper three kept)
    mov eax, 0x11111111
    in eax, 0x90           ; EAX=CAFEBAAAh (proves upper 24 latch bits survived)

    ; ---- scratch1 @0190h: word and byte lanes preserve untouched bytes ----
    mov edx, 0xAAAA0190
    mov eax, 0x1234BEEF
    out dx, ax             ; scratch1=AABBBEEFh (low word BEEF, high half kept)
    in eax, dx             ; EAX=AABBBEEFh
    mov al, 0x7F           ; EAX=AABBBE7Fh
    out dx, al             ; scratch1=AABBBE7Fh (low byte 7F)
    mov eax, 0x0BADF00D
    out dx, eax            ; scratch1=0BADF00Dh (all four bytes)
    in eax, dx             ; EAX=0BADF00Dh
    ; Final snapshot checks EFLAGS=0x96 and EAX=0BADF00Dh.
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
