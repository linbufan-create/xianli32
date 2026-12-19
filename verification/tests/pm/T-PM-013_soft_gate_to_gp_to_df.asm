; T-PM-013: software INT 0x80 whose interrupt gate has P=0.
; Contract: the bad gate raises #GP(vector 13,error=0x80*16+2=0x802,
; has_error=1,saved EIP=INT start), not #DF directly. IDT[13] is also
; unusable, so delivery of that hardware #GP escalates once to #DF(vector 8,
; error=0,has_error=1,saved EIP still the original INT start). IDT[8] is a
; valid interrupt gate: the #DF frame is pushed on the original stack and the
; handler runs. The INT itself never commits. EFLAGS is 0x206 before INT, so
; IF was set and the handler-entry interrupt gate must clear it to 0x006.
bits 16
org 0
times 0x2000-($-$$) db 0
gdt_base:
    dq 0x0000000000000000       ; 0x00 null
    dq 0x00CF9A0F0000FFFF       ; 0x08 caller code32, base 0xF0000
    dq 0x00CF92000000FFFF       ; 0x10 flat data32/stack
    dq 0x00CF9A0F0000FFFF       ; 0x18 handler code32, base 0xF0000

%macro GATE 3
    dw %1
    dw %2
    db 0
    db %3
    dw 0
%endmacro

times 0x2100-($-$$) db 0
idt_base:
    times 8*8 db 0
    GATE handler_df, 0x0018, 0x8E          ; vector 8: valid #DF interrupt gate
    times 5*8 db 0
    GATE handler_wrong, 0x0018, 0x0E       ; vector 13: present=0, failed #GP delivery
    times (0x20-14)*8 db 0                 ; includes vector 16 (#MF), unused
    GATE handler_wrong, 0x0018, 0x0E       ; vector 0x80: present=0 software gate
    times (0x800/8-0x81) db 0

times 0xF000-($-$$) db 0x90
real_entry:
    mov word [0x0800], 0x003F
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
    mov esp, 0x0800
    mov eax, 0x11111111
    mov edx, 0x22222222
    mov ecx, 0
    mov ebx, 0x33333333
    mov esi, 0x44444444
    mov edi, 0x1200
    mov ebp, 0x55555555
    sti
int_fault:
    int 0x80                    ; bad software gate -> #GP(0x802) -> failed #GP -> #DF(0)
resume_if_wrong:
    mov dword [0x1240], 0xBAD00001
    mov dword [0x1244], 0xBAD00002
    hlt

; Entered via IDT[8], CS=0x18, ESP=0x7F0, EFLAGS=0x006.
handler_df:
    mov [0x1250], esp           ; entry ESP before touching the frame
    pushfd
    pop esi                     ; handler EFLAGS after interrupt gate cleared IF/TF/NT
    pop eax                     ; #DF error code must be 0 (not 0x802)
    pop ebx                     ; saved EIP = original INT 0x80 start
    pop ecx                     ; saved CS = 0x00000008
    pop edx                     ; pre-exception EFLAGS, IF=1
    mov edi, 0x1240
    mov [edi], eax
    mov [edi+4], ebx
    mov [edi+8], ecx
    mov [edi+12], edx
    mov [edi+20], esi
    mov edi, 0x1200
    hlt

handler_wrong:
    mov dword [0x1240], 0xBAD01308
    mov dword [0x1244], 0xBAD01309
    hlt

bits 16
times 0xFFF0-($-$$) db 0
reset_stub:
    jmp near real_entry
times 0x10000-($-$$) db 0
