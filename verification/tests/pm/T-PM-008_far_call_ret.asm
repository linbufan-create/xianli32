; T-PM-008: ring-0 protected-mode far CALL/RETF, independent of design tests.
; Expected values come from the published pm-core far-jump contract and are
; cross-checked by hand: selector frame layout, 16/32-bit operand widths,
; target DB=0 for CALL, plain RETF/RETF imm16/RETF16 imm16, stack cleanup.
; The core implements only this ring-0 subset; no call gates or TSS switch.
bits 16
org 0
times 0x2000-($-$$) db 0
gdt_base:
    dq 0x0000000000000000       ; 0x00 null
    dq 0x00CF9A0F0000FFFF       ; 0x08 caller code32, base 0xF0000
    dq 0x00CF92000000FFFF       ; 0x10 flat data32/stack
    dq 0x00CF9A0F0000FFFF       ; 0x18 callee code32, base 0xF0000
    dq 0x008F9A0F0000FFFF       ; 0x20 callee code16 DB=0, base 0xF0000
gdt_end:
times 0x2100-($-$$) db 0
idt_base:
    times 256*8 db 0            ; no exceptions are expected in this positive test
times 0xF000-($-$$) db 0x90
real_entry:
    mov word [0x0800], 0x0027   ; GDT byte limit: five entries
    mov word [0x0802], 0x2000
    mov word [0x0804], 0x000F
    mov word [0x0808], 0x07FF
    mov word [0x080A], 0x2100
    mov word [0x080C], 0x000F
    lgdt [0x0800]
    lidt [0x0808]
    mov eax, cr0
    or eax, 1
    mov cr0, eax
    jmp dword 0x0008:pm_entry

bits 32
pm_entry:
    mov eax, 0x0010
    mov ds, ax
    mov ss, ax
    mov es, ax

    ; A) 9A ptr16:32 to code32 selector 0x18, then plain 32-bit RETF.
    mov eax, 0x11111111
    mov ebx, 0x22222222
    mov esp, 0x00001000
    db 0x9A
    dd callee32_plain
    dw 0x0018
after_call32:
    mov edx, eax                ; use EDX staging: do not select A3 moffs encoding
    mov dword [0x120C], edx     ; marker from callee
    mov dword [0x1210], ebx     ; callee reused EBX for old CS => 8
    mov dword [0x1214], esp     ; RETF restored frame plus no immediate

    ; B) 66 9A ptr16:16 to code16 selector 0x20, then native CB in DB=0 code.
    mov eax, 0x11223344
    mov esp, 0x00002000
    db 0x66, 0x9A
    dw callee16_plain
    dw 0x0020
after_call16_plain:
    mov edx, eax
    mov dword [0x1218], edx     ; MOV AX,imm preserves EAX[31:16]
    mov dword [0x121C], esp     ; 4-byte frame removed in 16-bit stack steps

    ; C) 32-bit far CALL with two caller arguments, callee uses RETF imm16.
    mov eax, 0x33333333
    mov dword [0x07F8], 0x11111111
    mov dword [0x07FC], 0x22222222
    mov esp, 0x000007F8         ; stack now points at argument 1
    db 0x9A
    dd callee32_retf_imm
    dw 0x0018
after_call32_imm:
    mov edx, eax
    mov dword [0x1220], edx
    mov dword [0x1224], esp     ; arguments released, not the far frame

    ; D) 66 9A to code32 DB=1 target: pushes 16-bit CS/IP slots and zero-extends.
    mov ebx, 0x99999999
    mov esp, 0x00003000
    db 0x66, 0x9A
    dw callee32_retf66
    dw 0x0018
after_call_retf66:
    mov dword [0x1240], esp
    mov edx, eax
    mov dword [0x1244], edx
    mov dword [0x1248], ebx

    ; E) 66 9A to code32 DB=1 target which returns with 66 CA imm16.
    mov ebx, 0x13572468
    mov esp, 0x00004000
    db 0x66, 0x9A
    dw callee32_retf66imm
    dw 0x0018
after_call_retf66imm:
    mov dword [0x1254], esp
    mov edx, eax
    mov dword [0x1258], edx
    mov dword [0x125C], ebx

    hlt

bits 32
callee32_plain:
    mov edx, [esp]              ; saved return EIP; EDX is scratch only
    mov dword [0x1200], edx
    mov ebx, [esp+4]            ; saved old CS in a full 32-bit slot
    mov dword [0x1204], ebx
    mov edx, esp
    mov dword [0x1208], edx
    mov eax, 0xAAAA0032
    retf                        ; CB, current DB=1 => 4+4 byte frame

callee32_retf_imm:
    mov eax, 0xCAFE0008
    retf 8                      ; CA 08 00: discard two argument dwords

callee32_retf66:
    mov eax, 0x666600C8
    mov dword [0x124C], esp     ; entry ESP = 0x3000 - 4
    db 0x66, 0xCB               ; pop 16-bit IP then 16-bit CS, zero-extend EIP

callee32_retf66imm:
    mov eax, 0xCAFE00CA
    mov dword [0x1260], esp     ; entry ESP = 0x4000 - 4
    db 0x66, 0xCA, 0x04, 0x00   ; pop 16+16, then add zero-extended imm16=4

bits 16
callee16_plain:
    mov ax, 0x5A5A              ; 16-bit write merges, upper EAX word remains
    retf                        ; in DB=0 code native operand width is 16

bits 16
times 0xFFF0-($-$$) db 0
reset_stub:
    jmp near real_entry
times 0x10000-($-$$) db 0
