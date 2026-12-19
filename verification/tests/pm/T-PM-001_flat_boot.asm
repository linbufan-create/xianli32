; T-PM-001: independent protected-mode bring-up smoke.
; Real-mode stub builds GDTR/IDTR in low RAM, loads them from memory, sets
; CR0.PE by read-modify-write, then reloads CS with a far JMP to a 32-bit GDT
; code segment based at 0x000F0000.  The payload uses flat DS/SS and writes
; low RAM; HLT ends the trace.  Expected values come from pm_ref.py only.
bits 16
org 0
times 0x2000-($-$$) db 0
gdt_base:
    dq 0x0000000000000000       ; 0x00 null
    dq 0x00CF9A0F0000FFFF       ; 0x08 code32, base 0x000F0000, 4 GiB, DPL0
    dq 0x00CF92000000FFFF       ; 0x10 data32, base 0, 4 GiB, DPL0
    dq 0x0040920020000FFF       ; 0x18 data32, base 0x2000, 4 KiB
    dq 0x0040920060000FFF       ; 0x20 data32, base 0x6000, 4 KiB
    dq 0x0040920030000FFF       ; 0x28 data32, base 0x3000, 4 KiB (SS)
    dq 0x0040920070000FFF       ; 0x30 data32, base 0x7000, 4 KiB
    dq 0x0040920040000FFF       ; 0x38 data32, base 0x4000, 4 KiB
    dq 0x0040920050001FFF       ; 0x40 data32, base 0x5000, 8 KiB

times 0x2100-($-$$) db 0
idt_base:
    times 32*8 db 0             ; no gates used by the smoke test

times 0xF000-($-$$) db 0x90
real_entry:
    mov word [0x0800], 0x00FF   ; GDTR.limit: 32 entries
    mov word [0x0802], 0x2000   ; GDTR.base low16: image offset 0x2000 at 0xF0000+
    mov word [0x0804], 0x000F   ; GDTR.base high16 -> 0x000F2000
    mov word [0x0808], 0x07FF   ; IDTR.limit: 256 gates
    mov word [0x080A], 0x2100   ; IDTR.base low16
    mov word [0x080C], 0x000F   ; IDTR.base high16 -> 0x000F2100
    lgdt [0x0800]
    lidt [0x0808]
    mov eax, cr0
    or eax, 1
    mov cr0, eax
    jmp dword 0x0008:pm_entry

bits 32
pm_entry:
    mov eax, 0x0010             ; flat read/write data, DPL0
    mov ds, ax
    mov ss, ax
    mov es, ax
    mov esp, 0x0800
    mov dword [0x1200], 0x12345678
    mov ebx, [0x1200]           ; EBX = 0x12345678 via flat DS
    mov dword [0x1204], 0xCAFEBABE
    mov ecx, 0x0BADF00D
    hlt

bits 16
times 0xFFF0-($-$$) db 0
reset_stub:
    jmp near real_entry
times 0x10000-($-$$) db 0
