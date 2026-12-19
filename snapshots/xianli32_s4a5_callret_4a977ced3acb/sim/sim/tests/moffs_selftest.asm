; moffs_selftest.asm -- directed A0/A1/A2/A3 MOV accumulator,moffs checks.
; Real mode, origin 0x1000. Data is prefilled by the testbench.
bits 16
org 0x1000
start:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax

    ; Exact A3 reproducer: MOV moffs32,EAX at DS:0x0E00.
    mov eax, 0x11223344
    db 0xA3
    dd 0x00000E00

    ; 67 prefix: 32-bit offset literal in real mode.
    mov eax, 0xA1B2C3D4
    db 0x67, 0xA3
    dd 0x00000E04

    ; Default operand size in real mode is 16 bits: store only AX.
    mov eax, 0x55667788
    db 0xA3
    dw 0x0E20

    ; 66 prefix widens A3 to store all of EAX.
    db 0x66, 0xA3
    dw 0x0E24

    ; A1 default loads AX and preserves the upper half of EAX.
    mov eax, 0xDEADBEEF
    db 0xA1
    dw 0x0E20
    db 0xA3
    dw 0x0E28

    ; 66 A1 loads EAX from the dword written above.
    mov eax, 0x01020304
    db 0x66, 0xA1
    dw 0x0E24
    db 0x66, 0xA3
    dw 0x0E2C

    ; A0/A2 are always byte moves; A2 writes AL only.
    mov eax, 0x12000000
    db 0xA0
    dw 0x0E24
    db 0xA2
    dw 0x0E30

    ; 66 does not widen A0: only AL changes.
    mov eax, 0xFFFFFF11
    db 0x66, 0xA0
    dw 0x0E24
    db 0xA3
    dw 0x0E3C

    ; ES override with 32-bit operand and 16-bit offset.
    mov ax, 0x0100
    mov es, ax
    mov eax, 0xCAFEBABE
    db 0x26, 0x66, 0xA3
    dw 0x0E30
    mov eax, 0x11111111
    db 0x66, 0x26, 0xA1
    dw 0x0E30
    db 0xA3
    dw 0x0E34

    ; ES override, 32-bit offset and 32-bit operand store/load.
    mov eax, 0x0BADF00D
    db 0x67, 0x26, 0xA3
    dd 0x00000E34
    mov eax, 0
    db 0x67, 0x66, 0x26, 0xA1
    dd 0x00000E34
    db 0xA3
    dw 0x0E36

    ; Byte store/load with 32-bit offset through ES: only AL is touched.
    mov eax, 0x0000005E
    db 0x67, 0x26, 0xA2
    dd 0x00000E38
    mov eax, 0xABCDEFFF
    db 0x67, 0x26, 0xA0
    dd 0x00000E38
    db 0xA3
    dw 0x0E3A

    ; Extended real-mode matrix: 67 address size and explicit DS override for
    ; every A0-A3 opcode, including 66+67 combinations. DS base is still zero.
    mov eax, 0xAAAA5555
    db 0x67, 0x3E, 0xA1
    dd 0x00000F40           ; default word load: AX=0x2211, EAX=0xAAAA2211
    db 0x67, 0x3E, 0xA3
    dd 0x00000F44           ; default word store: bytes 11 22, neighbours intact
    mov eax, 0xDEADBE99
    db 0x67, 0x3E, 0xA0
    dd 0x00000F41           ; byte load: AL=0x22, EAX=0xDEADBE22
    db 0x67, 0x3E, 0xA2
    dd 0x00000F48           ; byte store: AL=0x22, one byte only
    mov eax, 0xCAFE1234
    db 0x66, 0x67, 0x3E, 0xA3
    dd 0x00000F4C           ; 66+67: operand32, address32
    mov eax, 0xFFFFFFFF
    db 0x66, 0x67, 0x3E, 0xA1
    dd 0x00000F4C           ; read back EAX=0xCAFE1234
    mov eax, 0x12345678
    db 0x66, 0x67, 0x3E, 0xA2
    dd 0x00000F50           ; 66 ignored for A2: AL=0x78 only
    mov eax, 0x11111111
    db 0x66, 0x67, 0x3E, 0xA0
    dd 0x00000F50           ; 66 ignored for A0: AL=0x78, EAX=0x11111178
    db 0x66, 0x67, 0x3E, 0xA3
    dd 0x00000F54           ; store dword 0x11111178

    ; Enter flat 32-bit protected mode and repeat A0-A3 with d32=1.
    lgdt [gdtr_desc]
    mov eax, cr0
    or eax, 1
    mov cr0, eax
    jmp dword 0x08:pm_entry

bits 32
pm_entry:
    mov ax, 0x10
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov esp, 0x0003F000

    ; Exact defect sequence at EIP inside flat 32-bit code: A3 00 0E 00 00.
    mov dword [0x0E40], 0x55667788
    mov eax, 0x11223344
    db 0xA3
    dd 0x00000E00

    ; Neighbouring stores: C7 /0 imm32 and 89 /r r32.
    mov dword [0x0E44], 0xCAFEBABE
    mov eax, 0x89ABCDEF
    mov ebx, eax
    db 0x89
    db 0x1D
    dd 0x00000E48

    ; 32-bit A1 load; 66 narrows A3 to a 16-bit store.
    mov ebx, 0
    db 0xA1
    dd 0x00000E40
    db 0xA3
    dd 0x00000E58
    mov dword [0x0E4C], 0xA5A5A5A5
    db 0x66, 0xA3
    dd 0x00000E4C

    ; 67 A3 in 32-bit mode stores EAX using a zero-extended 16-bit offset.
    mov eax, 0x0BADC0DE
    db 0x67, 0xA3
    dw 0x0E50

    ; 32-bit A2 writes only AL.
    mov dword [0x0E54], 0xDDCCA55A
    mov al, 0x3C
    db 0xA2
    dd 0x00000E54

    ; Extended protected-mode matrix. Reload ES with selector 0x18: base
    ; 0x1000, byte limit 0xFFFF. DS stays flat (selector 0x10, base zero).
    mov ax, 0x18
    mov es, ax
    mov eax, 0x10203040
    db 0xA3
    dd 0x00000F60           ; default DS -> linear 0x0F60
    mov eax, 0xA0B0C0D0
    db 0x26, 0xA3
    dd 0x00000F60           ; ES override -> linear 0x1F60
    mov eax, 0x55667788
    db 0x3E, 0xA3
    dd 0x00000F64           ; explicit DS override -> linear 0x0F64

    ; 67 narrows address size to 16 bits in d32=1 code; operand stays 32.
    mov eax, 0xCAFED00D
    db 0x67, 0x26, 0xA3
    dw 0x0F68               ; ES:0x0F68 -> linear 0x1F68, dword
    mov eax, 0x11223344
    db 0x67, 0x26, 0xA1
    dw 0x0F68               ; load EAX=0xCAFED00D
    db 0x3E, 0xA3
    dd 0x00000F74           ; store EAX through DS flat
    mov eax, 0x1234567E
    db 0x67, 0x26, 0xA2
    dw 0x0F6C               ; ES byte store: AL=0x7E at linear 0x1F6C
    mov eax, 0x11223344
    db 0x67, 0x26, 0xA0
    dw 0x0F6C               ; ES byte load: AL=0x7E, EAX=0x1122337E
    db 0xA3
    dd 0x00000F70           ; observable dword via DS flat

    ; 66 narrows A1/A3 to 16 bits; 67 still selects 16-bit offset.
    mov eax, 0xDEADBEEF
    db 0x67, 0x3E, 0xA1
    dw 0x0F78               ; 67 only: load dword 0x44332211
    db 0x67, 0x3E, 0xA3
    dw 0x0F7C               ; store dword
    mov eax, 0xDEADBEEF
    db 0x66, 0x3E, 0xA1
    dd 0x00000F78           ; 66 only: AX=0x2211, high half preserved
    db 0x66, 0x67, 0x3E, 0xA3
    dw 0x0F80               ; 66+67: store word 0x2211
    mov eax, 0xDEADBEEF
    db 0x66, 0x67, 0x3E, 0xA1
    dw 0x0F78               ; 66+67: AX=0x2211, high half preserved
    db 0x66, 0x67, 0x3E, 0xA3
    dw 0x0F84               ; store word 0x2211

    ; 66 is ignored for byte forms A0/A2 even in 32-bit code.
    mov eax, 0xABCDEF00
    db 0x66, 0x3E, 0xA0
    dd 0x00000F78           ; AL=0x11, other bytes preserved -> EAX=0xABCDEF11
    db 0xA3
    dd 0x00000F88           ; store EAX
    mov eax, 0x12345678
    db 0x66, 0x3E, 0xA2
    dd 0x00000F8C           ; byte store AL=0x78 only

    mov eax, 0x4D4F4653
    hlt

align 8
gdt:
    dq 0x0000000000000000
    dq 0x00CF9A000000FFFF
    dq 0x00CF92000000FFFF
    dq 0x004F92001000FFFF
gdt_end:
gdtr_desc:
    dw gdt_end - gdt - 1
    dd gdt
