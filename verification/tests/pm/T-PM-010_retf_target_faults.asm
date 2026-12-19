; T-PM-010: recoverable far-RETURN target faults under the ring-0 contract.
; A valid return frame is placed at SS:0x07F8 (ESP=0x07F8). RETF first pops
; EIP then CS but commits nothing until the target passes all checks. Invalid
; targets must leave CS, EIP and ESP untouched and raise #GP/#NP at the RETF
; instruction start; the handler records the error code, repairs saved EIP
; with EBP (instruction length), and IRETDs to the sequential marker.
; Covers o32 RETF (CB), o16 RETF (66 CB), o32 RETF imm16 (CA iw) and
; o16 RETF imm16 (66 CA iw). Even faulting RETF imm16 forms must not discard
; their immediate. GDT has 9 entries through 0x47 with GDTR.limit=0x4B.
bits 16
org 0
times 0x2000-($-$$) db 0
gdt_base:
    dq 0x0000000000000000       ; 0x00 null
    dq 0x00CF9A0F0000FFFF       ; 0x08 caller code32, base 0xF0000
    dq 0x00CF92000000FFFF       ; 0x10 flat data32/stack
    dq 0x00CF9A0F0000FFFF       ; 0x18 handler code32, base 0xF0000
    dq 0x00CF92000000FFFF       ; 0x20 present data32
    dq 0x00CFBA0F0000FFFF       ; 0x28 code32 DPL=1
    dq 0x00CF9E0F0000FFFF       ; 0x30 conforming code32
    dq 0x00CF1A0F0000FFFF       ; 0x38 code32 present=0
    dq 0x008F9A0F0000FFFF       ; 0x40 valid code but DB=0 (16-bit)

%macro GATE 3
    dw %1
    dw %2
    db 0
    db %3
    dw 0
%endmacro

times 0x2100-($-$$) db 0
idt_base:
    times 11*8 db 0
    GATE handler_fault, 0x0018, 0x8E ; vector 11 (#NP)
    times (13-12)*8 db 0
    GATE handler_fault, 0x0018, 0x8E ; vector 13 (#GP)
    times 0x800-($-idt_base) db 0

times 0xF000-($-$$) db 0x90
real_entry:
    mov word [0x0800], 0x004B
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
; Write a 32-bit return frame at SS:0x07F8: EIP dword, then CS dword.
%macro FRAME32 2
    mov dword [0x07F8], %1
    mov dword [0x07FC], %2
%endmacro
; Write a 16-bit return frame at SS:0x07F8: EIP word, then CS word.
%macro FRAME16 2
    mov dword [0x07F8], ((%2) << 16) | ((%1) & 0xFFFF)
%endmacro

pm_entry:
    mov eax, 0x0010
    mov ds, ax
    mov ss, ax
    mov es, ax
    mov esp, 0x000007F8
    mov esi, 0x22222222         ; sentinel preserved across all exceptions
    mov edi, 0x00001200         ; hardware error code log (15 dwords)
    sti

    ; 0) o32 RETF, null selector -> #GP(0); frame EIP must not be loaded
    FRAME32 0xCAFE0000, 0x00000000
    mov ebp, 1
    db 0xCB
    mov dword [0x1240], 0xCA110000

    ; 1) o32 RETF, TI=1 selector 0x000C -> #GP(0x000C)
    FRAME32 0xCAFE0001, 0x0000000C
    mov ebp, 1
    db 0xCB
    mov dword [0x1244], 0xCA110001

    ; 2) o32 RETF, descriptor 0x48 crosses GDTR.limit=0x4B -> #GP(0x0048)
    FRAME32 0xCAFE0002, 0x00000048
    mov ebp, 1
    db 0xCB
    mov dword [0x1248], 0xCA110002

    ; 3) o32 RETF, present=0 code selector 0x0038 -> #NP(0x0038)
    FRAME32 0xCAFE0003, 0x00000038
    mov ebp, 1
    db 0xCB
    mov dword [0x124C], 0xCA110003

    ; 4) o32 RETF, present data selector 0x0020 -> #GP(0x0020)
    FRAME32 0xCAFE0004, 0x00000020
    mov ebp, 1
    db 0xCB
    mov dword [0x1250], 0xCA110004

    ; 5) o32 RETF, code DPL=1 selector 0x0028 -> #GP(0x0028)
    FRAME32 0xCAFE0005, 0x00000028
    mov ebp, 1
    db 0xCB
    mov dword [0x1254], 0xCA110005

    ; 6) o32 RETF, conforming code selector 0x0030 -> #GP(0x0030)
    FRAME32 0xCAFE0006, 0x00000030
    mov ebp, 1
    db 0xCB
    mov dword [0x1258], 0xCA110006

    ; 7) o32 RETF, code DPL0 present but DB=0 selector 0x0040 -> #GP(0x0040)
    FRAME32 0xCAFE0007, 0x00000040
    mov ebp, 1
    db 0xCB
    mov dword [0x125C], 0xCA110007

    ; 8) o32 RETF, valid code descriptor but selector RPL=1 (0x0009) -> #GP(9)
    FRAME32 0xCAFE0008, 0x00000009
    mov ebp, 1
    db 0xCB
    mov dword [0x1260], 0xCA110008

    ; 9) o32 RETF, selector wholly outside GDTR.limit (0x0050) -> #GP(0x0050)
    FRAME32 0xCAFE0009, 0x00000050
    mov ebp, 1
    db 0xCB
    mov dword [0x1264], 0xCA110009

    ; 10) o16 RETF (66 CB) reads EIP/CS from 0x07F8/0x07FA; null -> #GP(0)
    FRAME16 0xCA10, 0x0000
    mov ebp, 2
    db 0x66, 0xCB
    mov dword [0x1268], 0xCA110010

    ; 11) o16 RETF, present=0 frame selector 0x0038 -> #NP(0x0038)
    FRAME16 0xCA11, 0x0038
    mov ebp, 2
    db 0x66, 0xCB
    mov dword [0x126C], 0xCA110011

    ; 12) o16 RETF, DB=0 descriptor 0x0040 -> #GP(0x0040)
    FRAME16 0xCA12, 0x0040
    mov ebp, 2
    db 0x66, 0xCB
    mov dword [0x1270], 0xCA110012

    ; 13) o32 RETF imm16 (CA 10 00), data target 0x0020 -> #GP(0x0020)
    FRAME32 0xCAFE0013, 0x00000020
    mov ebp, 3
    db 0xCA, 0x10, 0x00
    mov dword [0x1274], 0xCA110013

    ; 14) o16 RETF imm16 (66 CA 10 00), present=0 target -> #NP(0x0038)
    FRAME16 0xCA14, 0x0038
    mov ebp, 4
    db 0x66, 0xCA, 0x10, 0x00
    mov dword [0x1278], 0xCA110014

    hlt

handler_fault:
    pop eax                     ; hardware error code
    pop ebx                     ; saved EIP at RETF (including any prefix)
    add ebx, ebp                ; skip the complete faulting RETF form
    mov [edi], eax              ; append exact error code to log
    add edi, 4
    push ebx                    ; rebuild EIP,CS,EFLAGS for IRETD
    iretd

bits 16
times 0xFFF0-($-$$) db 0
reset_stub:
    jmp near real_entry
times 0x10000-($-$$) db 0
