; T-PM-002: GDT data-segment caches and stack base.
; Loads DS/ES/FS/GS/SS with non-zero bases and checks writes/reads through
; each hidden cache.  SS has base 0x3000, so PUSH/POP must touch physical
; 0x37F8/0x37FC, not linear 0x07F8/0x07FC.  No exception is taken.
bits 16
org 0
times 0x2000-($-$$) db 0
gdt_base:
    dq 0x0000000000000000
    dq 0x00CF9A0F0000FFFF
    dq 0x00CF92000000FFFF
    dq 0x0040920020000FFF
    dq 0x0040920060000FFF
    dq 0x0040920030000FFF
    dq 0x0040920070000FFF
    dq 0x0040920040000FFF
    dq 0x0040920050001FFF

times 0x2100-($-$$) db 0
idt_base:
    times 32*8 db 0

times 0xF000-($-$$) db 0x90
real_entry:
    mov word [0x0800], 0x00FF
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
    mov esp, 0x0800
    mov eax, 0x0040             ; DS -> base 0x5000, limit 0x1FFF
    mov ds, ax
    mov dword [0x0100], 0xA1A2A3A4  ; physical 0x5100
    mov ebx, [0x0100]
    mov eax, 0x0018             ; DS -> base 0x2000, limit 0xFFF
    mov ds, ax
    mov dword [0x0010], 0x11112222  ; physical 0x2010
    mov ecx, [0x0010]
    mov eax, 0x0020             ; ES -> base 0x6000
    mov es, ax
    mov dword [es:0x0020], 0x33334444  ; physical 0x6020
    mov eax, 0x0030             ; FS -> base 0x7000
    mov fs, ax
    mov dword [fs:0x0030], 0x55556666  ; physical 0x7030
    mov eax, 0x0038             ; GS -> base 0x4000
    mov gs, ax
    mov dword [gs:0x0040], 0x77778888  ; physical 0x4040
    mov eax, 0x0028             ; SS -> base 0x3000, limit 0xFFF
    mov ss, ax
    mov eax, 0x13572468
    push eax                    ; logical SS:0x07FC -> physical 0x37FC
    mov edx, 0x24681357
    push edx                    ; logical SS:0x07F8 -> physical 0x37F8
    pop ebx                     ; EBX = 0x24681357
    pop ecx                     ; ECX = 0x13572468
    mov edx, [es:0x0020]        ; 0x33334444 through ES cache
    mov esi, [fs:0x0030]        ; 0x55556666 through FS cache
    mov edi, [gs:0x0040]        ; 0x77778888 through GS cache
    mov ebp, [ds:0x0010]        ; 0x11112222 through DS cache
    hlt

bits 16
times 0xFFF0-($-$$) db 0
reset_stub:
    jmp near real_entry
times 0x10000-($-$$) db 0
