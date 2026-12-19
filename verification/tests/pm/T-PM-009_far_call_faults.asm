; T-PM-009: recoverable far-CALL target faults under the published pm-core
; contract.  All ten CALLs must fault before committing: no target-side effects,
; saved EIP at the CALL, old CS=0x08, old ESP=0x800, and EFLAGS preserved.
; IDT[13] (#GP) and IDT[11] (#NP) are valid interrupt gates to selector 0x18.
; The handler records the hardware error code, adds EBP (faulting instruction
; length) to saved EIP and IRETDs.  It preserves ESI/EDI/EBP and the caller stack.
;
; GDT is deliberately 9 real entries (through byte 0x47) with GDTR.limit=0x4B:
; selector 0x48 starts an eighth byte partially inside the limit and must fail
; the full-descriptor bounds check just like 0x50, which is wholly outside.
bits 16
org 0
times 0x2000-($-$$) db 0
gdt_base:
    dq 0x0000000000000000       ; 0x00 null
    dq 0x00CF9A0F0000FFFF       ; 0x08 caller code32, base 0xF0000
    dq 0x00CF92000000FFFF       ; 0x10 flat data32/stack
    dq 0x00CF9A0F0000FFFF       ; 0x18 handler code32, base 0xF0000
    dq 0x00CF92000000FFFF       ; 0x20 present data32, not executable
    dq 0x00CFBA0F0000FFFF       ; 0x28 code32 DPL=1, not callable from ring0
    dq 0x00CF9E0F0000FFFF       ; 0x30 conforming code32, not accepted by far CALL
    dq 0x00CF1A0F0000FFFF       ; 0x38 code32 present=0
    dq 0x008F9A0F0000FFFF       ; 0x40 code16 DB=0 (valid descriptor, not used here)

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
    GATE handler_fault, 0x0018, 0x8E ; vector 11 (#NP), interrupt gate
    times (13-12)*8 db 0
    GATE handler_fault, 0x0018, 0x8E ; vector 13 (#GP), interrupt gate
    times 0x800-($-idt_base) db 0

times 0xF000-($-$$) db 0x90
real_entry:
    mov word [0x0800], 0x004B   ; byte limit: 0x47 real end + 4 bytes of entry 0x48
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
    mov esp, 0x00000800
    mov esi, 0x22222222         ; sentinel, handler must not touch ESI
    mov edi, 0x00001200         ; recorded error codes, advanced by handler
    sti                         ; IF=1; interrupt gates clear IF inside handler only
    mov ebp, 7                  ; length of 9A ptr16:32

    ; 0) null selector 0x0000 -> #GP(0), not #GP(selector) with nonzero code
    db 0x9A
    dd 0x00401000
    dw 0x0000
    mov dword [0x1240], 0xCA110000
    ; 1) TI=1 in selector 0x000C -> #GP(0x000C)
    db 0x9A
    dd 0x00401000
    dw 0x000C
    mov dword [0x1244], 0xCA110001
    ; 2) descriptor crosses GDTR.limit -> #GP(0x0048)
    db 0x9A
    dd 0x00401000
    dw 0x0048
    mov dword [0x1248], 0xCA110002
    ; 3) selector wholly beyond GDTR.limit -> #GP(0x0050)
    db 0x9A
    dd 0x00401000
    dw 0x0050
    mov dword [0x124C], 0xCA110003
    ; 4) RPL=3 on otherwise valid code selector 0x000B -> #GP(0x000B)
    db 0x9A
    dd 0x00401000
    dw 0x000B
    mov dword [0x1250], 0xCA110004
    ; 5) present=0 code selector 0x0038 -> #NP(0x0038)
    db 0x9A
    dd 0x00401000
    dw 0x0038
    mov dword [0x1254], 0xCA110005
    ; 6) present data selector 0x0020 -> #GP(0x0020)
    db 0x9A
    dd 0x00401000
    dw 0x0020
    mov dword [0x1258], 0xCA110006
    ; 7) code DPL=1 selector 0x0028 -> #GP(0x0028)
    db 0x9A
    dd 0x00401000
    dw 0x0028
    mov dword [0x125C], 0xCA110007
    ; 8) conforming code selector 0x0030 -> #GP(0x0030)
    db 0x9A
    dd 0x00401000
    dw 0x0030
    mov dword [0x1260], 0xCA110008

    mov ebp, 6                  ; 66 9A ptr16:16 = prefix+opcode+offset16+selector16
    ; 9) 16-bit far CALL to present=0 selector 0x0038 -> #NP(0x0038)
    db 0x66, 0x9A
    dw 0x1000
    dw 0x0038
    mov dword [0x2010], 0xCA110009

    hlt

handler_fault:
    pop eax                     ; hardware error code
    pop ebx                     ; saved EIP of the faulting far CALL
    add ebx, ebp                ; skip the complete instruction using caller-set length
    mov [edi], eax              ; record exact error code
    add edi, 4
    push ebx                    ; rebuild EIP,CS,EFLAGS for IRETD
    iretd

bits 16
times 0xFFF0-($-$$) db 0
reset_stub:
    jmp near real_entry
times 0x10000-($-$$) db 0
