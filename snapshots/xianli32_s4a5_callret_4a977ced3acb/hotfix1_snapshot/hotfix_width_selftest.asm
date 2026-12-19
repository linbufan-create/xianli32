; hotfix_width_selftest.asm -- directed tests for verified batch1 audit defects.
; D1 MOV r/m16,Sreg zero-extension when effective operand size is 32.
; D2 SMSW r32 high half zero per this core's chosen contract.
; O1 MOV SS present-but-invalid type must raise #GP(selector), not #SS.
; O2 LMSW low bits, PE sticky, bits 4..31 preserved.
; ASCII only. Physical load/entry at 0x1000; all code/data below 0x4000.
[BITS 16]
[ORG 0x1000]

%define SEL_CODE    0x08
%define SEL_DATA    0x10
%define SEL_RO      0x18
%define SEL_NP      0x20
%define SEL_EXPDN   0x28
%define SEL_DPL3    0x30

%macro fail 1
    mov eax, 0xBAD00000 + %1
    jmp halt
%endmacro

start:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x8000
    lgdt [gdtr_desc]
    lidt [idtr_desc]

    ; ---- D1 real mode (d32=0), register destinations ----
    mov ax, 0xF123
    mov fs, ax
    mov eax, 0xFFFF0000
    mov eax, fs                  ; 66 8C E0: MOV EAX,FS (effective 32)
    cmp eax, 0x0000F123
    jne .d1_r32_fail
    mov eax, 0xFFFF0000
    mov ax, fs                   ; 8C E0: MOV AX,FS (effective 16)
    cmp eax, 0xFFFFF123
    jne .d1_r16_fail
    mov ax, 0xBEEF
    mov gs, ax
    mov eax, 0x12340000
    mov eax, gs                  ; another source, nonzero old high half
    cmp eax, 0x0000BEEF
    jne .d1_gs_fail
    jmp .d1_real_done
.d1_r32_fail:
    fail 1
.d1_r16_fail:
    fail 2
.d1_gs_fail:
    fail 3
.d1_real_done:

    ; D1 memory destination still writes exactly two bytes (sentinel check).
    mov dword [buf], 0xBBF123AA  ; bytes AA 23 F1 BB
    mov [buf+1], fs
    cmp dword [buf], 0xBBF123AA
    jne .d1_mem_fail
    mov dword [buf], 0xBBF123AA
    o32 mov [buf+1], fs
    cmp dword [buf], 0xBBF123AA
    jne .d1_mem_fail
    jmp .d1_mem_done
.d1_mem_fail:
    fail 4
.d1_mem_done:

    ; ---- D2 real mode, reachable CR0=0x6000003C via MOV CR0 ----
    mov eax, 0x6000003C
    mov cr0, eax
    mov eax, 0xFFFF0000
    smsw eax                     ; 66 0F 01 E0: SMSW EAX (effective 32)
    cmp eax, 0x0000003C
    jne .d2_r32_fail
    mov eax, 0xFFFF0000
    smsw ax                      ; 0F 01 E0: SMSW AX (effective 16)
    cmp eax, 0xFFFF003C
    jne .d2_r16_fail
    ; SMSW memory form writes 2 bytes regardless of 66.
    mov dword [buf], 0xBB0000AA
    o32 smsw [buf+1]
    cmp dword [buf], 0xBB003CAA
    jne .d2_mem_fail
    jmp .d2_real_done
.d2_r32_fail:
    fail 5
.d2_r16_fail:
    fail 6
.d2_mem_fail:
    fail 7
.d2_real_done:

    ; Restore exact reset CR0 value 0x60000010 (PE=0) via MOV CR0.
    mov eax, 0x60000010
    mov cr0, eax

    ; ---- O2: LMSW from real mode; reset CR0=0x60000010 ----
    ; Source 0x000D -> bits 3:1=110, PE=1, bits 31:4 preserved.
    mov eax, 0xAAAAAAAA
    mov ax, 0x000D
    lmsw ax
    mov eax, cr0
    cmp eax, 0x6000001D
    jne .o2_enter_fail
    jmp .enter_pm_code
.o2_enter_fail:
    fail 8

.enter_pm_code:
    jmp dword SEL_CODE:pm_entry

; ---------------------------------------------------------------------------
[BITS 32]
pm_entry:
    mov ax, SEL_DATA
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax
    mov esp, 0x00080000

    ; CR0 from LMSW entry must retain upper bits and correct low bits.
    mov eax, cr0
    cmp eax, 0x6000001D
    je .pm_cr0_ok
    fail 18
.pm_cr0_ok:

    ; ---- D1 protected mode (d32=1), register destinations ----
    mov eax, 0xFFFF0000
    mov eax, fs                  ; 8C E0 no 66: effective 32 -> zero extend
    cmp eax, 0x00000010
    jne .d1_pm32_fail
    mov eax, 0xFFFF0000
    mov ax, fs                   ; 66 8C E0: effective 16 -> keep high half
    cmp eax, 0xFFFF0010
    jne .d1_pm16_fail
    mov eax, 0xFFFF0000
    mov eax, cs                  ; 8C C8: CS selector 0x08, zero extend
    cmp eax, 0x00000008
    jne .d1_pmcs_fail
    jmp .d1_pm_done
.d1_pm32_fail:
    fail 9
.d1_pm16_fail:
    fail 10
.d1_pmcs_fail:
    fail 11
.d1_pm_done:

    ; ---- D2 protected mode: CR0 low16 = 0x001D ----
    mov eax, 0xFFFF0000
    smsw eax                     ; no 66 in d32=1: effective 32
    cmp eax, 0x0000001D
    jne .d2_pm32_fail
    mov eax, 0xFFFF0000
    smsw ax                      ; 66 in d32=1: effective 16, keep high half
    cmp eax, 0xFFFF001D
    jne .d2_pm16_fail
    jmp .d2_pm_done
.d2_pm32_fail:
    fail 12
.d2_pm16_fail:
    fail 13
.d2_pm_done:

    ; ---- O2 protected mode variants: reserved bits preserved, PE sticky ----
    mov ax, 0x0002               ; src[3:1]=001 -> MP=1, EM=0, TS=0
    lmsw ax
    mov eax, cr0
    cmp eax, 0x60000013
    jne .o2_mp_fail
    mov ax, 0x0004               ; src[3:1]=010 -> EM=1, MP=0, TS=0
    lmsw ax
    mov eax, cr0
    cmp eax, 0x60000015
    jne .o2_em_fail
    mov ax, 0x000F               ; src[3:1]=111 -> MP=EM=TS=1
    lmsw ax
    mov eax, cr0
    cmp eax, 0x6000001F
    jne .o2_all_fail
    mov ax, 0x0000               ; src0=0 cannot clear PE; zero other low bits
    lmsw ax
    mov eax, cr0
    cmp eax, 0x60000011
    jne .o2_sticky_fail
    jmp .o2_pm_done
.o2_mp_fail:
    fail 14
.o2_em_fail:
    fail 15
.o2_all_fail:
    fail 16
.o2_sticky_fail:
    fail 17
.o2_pm_done:

    ; ---- O1 MOV SS fault classification ----
    ; (a) Present, ring0 read-only data descriptor 0x18 -> #GP(0x18).
    mov dword [obs_count], 0
    mov dword [obs_vec], 0xFFFFFFFF
    mov dword [obs_ecode], 0xEEEEEEEE
    mov dword [obs_eip], 0
    mov dword [obs_cs], 0
    mov dword [resume_eip], .resume_gp_ro
    mov ax, SEL_RO
.fault_ss_ro:
    mov ss, ax
.resume_gp_ro:
    cmp dword [obs_count], 1
    jne .o1_ro_fail
    cmp dword [obs_vec], 13
    jne .o1_ro_fail
    cmp dword [obs_ecode], SEL_RO
    jne .o1_ro_fail
    cmp dword [obs_eip], .fault_ss_ro
    jne .o1_ro_fail
    cmp dword [obs_cs], SEL_CODE
    jne .o1_ro_fail
    mov ax, ss
    cmp ax, SEL_DATA
    jne .o1_ro_fail
    jmp .o1_ro_done
.o1_ro_fail:
    fail 19
.o1_ro_done:

    ; (b) Not-present writable ring0 data descriptor 0x20 -> #SS(0x20).
    mov dword [obs_count], 0
    mov dword [obs_vec], 0xFFFFFFFF
    mov dword [obs_ecode], 0xEEEEEEEE
    mov dword [obs_eip], 0
    mov dword [obs_cs], 0
    mov dword [resume_eip], .resume_ss_np
    mov ax, SEL_NP
.fault_ss_np:
    mov ss, ax
.resume_ss_np:
    cmp dword [obs_count], 1
    jne .o1_np_fail
    cmp dword [obs_vec], 12
    jne .o1_np_fail
    cmp dword [obs_ecode], SEL_NP
    jne .o1_np_fail
    cmp dword [obs_eip], .fault_ss_np
    jne .o1_np_fail
    cmp dword [obs_cs], SEL_CODE
    jne .o1_np_fail
    mov ax, ss
    cmp ax, SEL_DATA
    jne .o1_np_fail
    jmp .o1_np_done
.o1_np_fail:
    fail 20
.o1_np_done:

    ; (c) Present writable DPL3 data descriptor 0x30 at CPL0 -> #GP(0x30).
    mov dword [obs_count], 0
    mov dword [obs_vec], 0xFFFFFFFF
    mov dword [obs_ecode], 0xEEEEEEEE
    mov dword [obs_eip], 0
    mov dword [obs_cs], 0
    mov dword [resume_eip], .resume_gp_dpl
    mov ax, SEL_DPL3
.fault_ss_dpl:
    mov ss, ax
.resume_gp_dpl:
    cmp dword [obs_count], 1
    jne .o1_dpl_fail
    cmp dword [obs_vec], 13
    jne .o1_dpl_fail
    cmp dword [obs_ecode], SEL_DPL3
    jne .o1_dpl_fail
    cmp dword [obs_eip], .fault_ss_dpl
    jne .o1_dpl_fail
    cmp dword [obs_cs], SEL_CODE
    jne .o1_dpl_fail
    mov ax, ss
    cmp ax, SEL_DATA
    jne .o1_dpl_fail
    jmp .o1_dpl_done
.o1_dpl_fail:
    fail 21
.o1_dpl_done:

    ; (d) Present writable expand-down data descriptor 0x28 -> accepted load.
    ; Only selector load is tested here; expand-down stack bounds are not
    ; implemented by this baseline. Avoid stack use until SS is restored.
    mov dword [obs_count], 0
    mov dword [obs_vec], 0xFFFFFFFF
    mov dword [resume_eip], .resume_expdn_fault
    mov ax, SEL_EXPDN
    mov ss, ax
    mov bx, ss
    mov ax, SEL_DATA
    mov ss, ax
    cmp bx, SEL_EXPDN
    jne .o1_expdn_fail
    cmp dword [obs_count], 0
    jne .o1_expdn_fail
    jmp .o1_expdn_done
.resume_expdn_fault:
    mov ax, SEL_DATA
    mov ss, ax
.o1_expdn_fail:
    fail 22
.o1_expdn_done:

    ; ---- D3 selector error codes clear RPL bits (EXT=IDT=0) ----
    ; (a) MOV DS,AX with selector 0x13 (index 0x10, RPL3 above DPL0) ->
    ;     #GP(0x10), never #GP(0x13).
    mov dword [obs_count], 0
    mov dword [obs_vec], 0xFFFFFFFF
    mov dword [obs_ecode], 0xEEEEEEEE
    mov dword [resume_eip], .resume_d3_ds
    mov ax, 0x0013
.fault_d3_ds:
    mov ds, ax
.resume_d3_ds:
    cmp dword [obs_count], 1
    jne .d3_ds_fail
    cmp dword [obs_vec], 13
    jne .d3_ds_fail
    cmp dword [obs_ecode], SEL_DATA
    jne .d3_ds_fail
    cmp dword [obs_eip], .fault_d3_ds
    jne .d3_ds_fail
    mov ax, ds
    cmp ax, SEL_DATA
    jne .d3_ds_fail
    jmp .d3_ds_done
.d3_ds_fail:
    fail 23
.d3_ds_done:

    ; (b) MOV SS,AX with selector 0x23 (index 0x20, RPL3 at CPL0). SS requires
    ;     RPL=CPL, so the selector check raises #GP(0x20), not #GP(0x23).
    ;     The RPL0 not-present #SS(0x20) case is covered by O1(b) above.
    mov dword [obs_count], 0
    mov dword [obs_vec], 0xFFFFFFFF
    mov dword [obs_ecode], 0xEEEEEEEE
    mov dword [resume_eip], .resume_d3_ss
    mov ax, 0x0023
.fault_d3_ss:
    mov ss, ax
.resume_d3_ss:
    cmp dword [obs_count], 1
    jne .d3_ss_fail
    cmp dword [obs_vec], 13
    jne .d3_ss_fail
    cmp dword [obs_ecode], SEL_NP
    jne .d3_ss_fail
    cmp dword [obs_eip], .fault_d3_ss
    jne .d3_ss_fail
    mov ax, ss
    cmp ax, SEL_DATA
    jne .d3_ss_fail
    jmp .d3_ss_done
.d3_ss_fail:
    fail 24
.d3_ss_done:

    ; (c) MOV FS,AX with selector 0x1B (read-only data index 0x18, RPL3) ->
    ;     #GP(0x18). FS keeps its old selector.
    mov dword [obs_count], 0
    mov dword [obs_vec], 0xFFFFFFFF
    mov dword [obs_ecode], 0xEEEEEEEE
    mov dword [resume_eip], .resume_d3_fs
    mov ax, SEL_DATA
    mov fs, ax
    mov ax, 0x001B
.fault_d3_fs:
    mov fs, ax
.resume_d3_fs:
    cmp dword [obs_count], 1
    jne .d3_fs_fail
    cmp dword [obs_vec], 13
    jne .d3_fs_fail
    cmp dword [obs_ecode], SEL_RO
    jne .d3_fs_fail
    cmp dword [obs_eip], .fault_d3_fs
    jne .d3_fs_fail
    mov ax, fs
    cmp ax, SEL_DATA
    jne .d3_fs_fail
    jmp .d3_fs_done
.d3_fs_fail:
    fail 25
.d3_fs_done:

    mov eax, 0x5A5A1234
halt:
    hlt
    jmp near halt

; ---------------------------------------------------------------------------
; Ring0 flat handlers; old DS restored. GP/SS entry stack:
; [esp]=error code, [esp+4]=EIP, [esp+8]=CS, [esp+12]=EFLAGS.
[BITS 32]
exc_ss:
    push eax
    push ebx
    push ecx
    mov ax, ds
    mov bx, ax
    mov ax, SEL_DATA
    mov ds, ax
    mov ecx, [esp+12]
    mov [obs_ecode], ecx
    mov ecx, [esp+16]
    mov [obs_eip], ecx
    mov ecx, [esp+20]
    mov [obs_cs], ecx
    mov ecx, [esp+24]
    mov [obs_eflags], ecx
    mov dword [obs_vec], 12
    inc dword [obs_count]
    mov ecx, [resume_eip]
    mov [esp+16], ecx
    mov ds, bx
    pop ecx
    pop ebx
    pop eax
    add esp, 4
    iretd

exc_gp:
    push eax
    push ebx
    push ecx
    mov ax, ds
    mov bx, ax
    mov ax, SEL_DATA
    mov ds, ax
    mov ecx, [esp+12]
    mov [obs_ecode], ecx
    mov ecx, [esp+16]
    mov [obs_eip], ecx
    mov ecx, [esp+20]
    mov [obs_cs], ecx
    mov ecx, [esp+24]
    mov [obs_eflags], ecx
    mov dword [obs_vec], 13
    inc dword [obs_count]
    mov ecx, [resume_eip]
    mov [esp+16], ecx
    mov ds, bx
    pop ecx
    pop ebx
    pop eax
    add esp, 4
    iretd

; ---------------------------------------------------------------------------
%macro gate 2
    dw (%2), SEL_CODE, ((%1 & 0xFF) << 8), 0x0000
%endmacro

align 8
gdt:
    dq 0x0000000000000000      ; 0x00 null
    dq 0x00CF9A000000FFFF      ; 0x08 code32 flat ring0
    dq 0x00CF92000000FFFF      ; 0x10 data32 flat ring0 RW
    dq 0x00CF90000000FFFF      ; 0x18 data32 flat ring0 present read-only
    dq 0x00CF12000000FFFF      ; 0x20 data32 flat ring0 not present, RW type
    dq 0x00CF96000000FFFF      ; 0x28 data32 flat ring0 RW expand-down present
    dq 0x00CFF2000000FFFF      ; 0x30 data32 flat DPL3 RW present
gdt_end:

gdtr_desc:
    dw gdt_end - gdt - 1
    dd gdt

align 8
idt:
    times 12 dq 0
    gate 0x8E, exc_ss
    gate 0x8E, exc_gp
idt_end:

idtr_desc:
    dw idt_end - idt - 1
    dd idt

align 8
buf:
    times 8 db 0
resume_eip: dd 0
obs_eip:    dd 0
obs_cs:     dd 0
obs_eflags: dd 0
obs_ecode:  dd 0
obs_vec:    dd 0
obs_count:  dd 0
