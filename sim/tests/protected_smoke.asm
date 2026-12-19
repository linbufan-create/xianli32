; protected_smoke.asm -- Xianli-32 protected-mode vertical slice self-test.
; Boots flat real-mode at 0x1000, loads GDT/IDT, sets CR0.PE, far-jumps to a
; 32-bit ring-0 code segment, loads data/stack segment caches, checks integer,
; bit, branch, stack and string operations in protected mode, exercises segment
; limit/base checks, descriptor error paths (#GP/#NP/#SS), #UD, software
; INT n/INT3/INTO with IRETD, a 16-bit protected code segment (DB=0), and a
; return to real mode. Success: EAX=0x5A5A1234 then HLT; failure: EAX=0xBAD000nn.
; ASCII only. All code/data stay below physical 0x4000.
[BITS 16]
[ORG 0x1000]

%define SEL_CODE   0x08
%define SEL_DATA   0x10
%define SEL_CODE3  0x18
%define SEL_RO     0x20
%define SEL_NP     0x28
%define SEL_DATA3  0x30
%define SEL_BASE   0x38
%define SEL_CODE16 0x40
%define SEL_OOB    0x48

%macro fail 1
    mov eax, 0xBAD00000 + %1
    jmp halt
%endmacro

%macro check_fault 1
    cmp dword [obs_count], 1
    jne %%bad
    mov ecx, [exp_vec]
    cmp ecx, [obs_vec]
    jne %%bad
    mov ecx, [exp_ecode]
    cmp ecx, [obs_ecode]
    jne %%bad
    mov ecx, [exp_eip]
    cmp ecx, [obs_eip]
    jne %%bad
    cmp dword [obs_cs], SEL_CODE
    je %%ok
%%bad:
    fail %1
%%ok:
%endmacro

%macro arm_fault 2
    mov dword [resume_eip], %2
    mov dword [obs_vec], 0xFFFFFFFF
    mov dword [obs_ecode], 0xEEEEEEEE
    mov dword [obs_eip], 0
    mov dword [obs_cs], 0
    mov dword [obs_count], 0
    mov dword [exp_eip], %1
%1:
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
    ; Reset CR0 bit0 must be clear (PE=0).
    mov eax, cr0
    and eax, 1
    jz .rm_pe0
    fail 1
.rm_pe0:
    mov eax, cr0
    or eax, 1
    mov cr0, eax
    jmp dword 0x08:pm_entry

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

    ; Selector readback and CR0/SMSW observation.
    xor eax, eax
    mov ax, cs
    cmp eax, SEL_CODE
    je .cs_ok
    fail 10
.cs_ok:
    mov ax, ds
    cmp eax, SEL_DATA
    je .ds_ok
    fail 11
.ds_ok:
    mov ax, ss
    cmp eax, SEL_DATA
    je .ss_ok
    fail 12
.ss_ok:
    mov ax, fs
    cmp eax, SEL_DATA
    je .fs_ok
    fail 13
.fs_ok:
    mov ax, gs
    cmp eax, SEL_DATA
    je .gs_ok
    fail 14
.gs_ok:
    mov ax, es
    cmp eax, SEL_DATA
    je .es_ok
    fail 15
.es_ok:
    mov eax, cr0
    cmp eax, 0x60000011
    je .cr0_ok
    fail 16
.cr0_ok:
    smsw ax
    test ax, 1
    jnz .smsw_ok
    fail 17
.smsw_ok:

    ; ---- Integer / bit / branch in 32-bit protected mode ----
    mov eax, 0x12345678
    mov ebx, 0x11111111
    add eax, ebx
    cmp eax, 0x23456789
    je .arith_ok
    fail 20
.arith_ok:
    mov eax, 0x80000001
    shl eax, 1
    jc .cf_ok
    fail 21
.cf_ok:
    cmp eax, 2
    je .shl_ok
    fail 22
.shl_ok:
    xor ecx, ecx
    mov eax, 5
    cmp eax, 5
    jne .br_bad
    jmp short .br_done
.br_bad:
    mov ecx, 0x77
.br_done:
    cmp ecx, 0
    je .br_ok
    fail 23
.br_ok:

    ; ---- Stack in protected mode ----
    mov ebp, esp
    push 0x11223344
    pop eax
    cmp eax, 0x11223344
    je .stk1
    fail 24
.stk1:
    mov edx, 0x55667788
    push edx
    pop ecx
    cmp ecx, 0x55667788
    je .stk2
    fail 25
.stk2:
    sub esp, 16
    mov dword [esp], 0xA1B2C3D4
    mov dword [esp+12], 0x01020304
    mov eax, [esp]
    cmp eax, 0xA1B2C3D4
    jne .stk_bad
    mov eax, [esp+12]
    cmp eax, 0x01020304
    je .stk3
.stk_bad:
    fail 26
.stk3:
    add esp, 16
    cmp esp, ebp
    je .stk_ok
    fail 27
.stk_ok:

    ; ---- String move in protected mode ----
    cld
    mov esi, src_bytes
    mov edi, dst_bytes
    mov ecx, 8
    rep movsb
    cmp dword [dst_bytes], 0x44332211
    jne .str_bad
    cmp dword [dst_bytes+4], 0x88776655
    je .str_ok
.str_bad:
    fail 28
.str_ok:

    ; ---- Non-flat data segment: base 0x4000, limit 0x0FFF ----
    mov ax, SEL_BASE
    mov ds, ax
    mov dword [0x0010], 0xAABBCCDD
    mov ecx, [0x0FFC]
    mov [0x0FFC], ecx
    mov ecx, [0x0010]
    cmp ecx, 0xAABBCCDD
    je .base1
    fail 30
.base1:
    mov ax, SEL_DATA
    mov ds, ax
    mov ecx, [0x4010]
    cmp ecx, 0xAABBCCDD
    je .base2
    fail 31
.base2:

    ; Out-of-limit read through DS base 0x4000: [0x0FFD] dword -> #GP(0).
    ; Fault bookkeeping and result checks use flat SEL_DATA; DS is switched
    ; to SEL_BASE only around the access under test and restored on resume.
    mov dword [exp_vec], 13
    mov dword [exp_ecode], 0
    mov eax, 0x13579BDF
    arm_fault .f1, .r1
    mov dword [exp_eip], .fault1
    push eax
    mov ax, SEL_BASE
    mov ds, ax
    pop eax
.fault1:
    mov edx, [0x0FFD]
.r1:
    push eax
    mov ax, SEL_DATA
    mov ds, ax
    pop eax
    check_fault 32
    cmp eax, 0x13579BDF
    je .limrd_ok
    fail 33
.limrd_ok:
    ; Out-of-limit write: [0x1000] dword -> #GP(0).
    mov dword [exp_vec], 13
    mov dword [exp_ecode], 0
    arm_fault .f2, .r2
    mov dword [exp_eip], .fault2
    push eax
    mov ax, SEL_BASE
    mov ds, ax
    pop eax
.fault2:
    mov dword [0x1000], 0x12345678
.r2:
    push eax
    mov ax, SEL_DATA
    mov ds, ax
    pop eax
    check_fault 34
    ; Valid write at last dword must still work after faults.
    push eax
    mov ax, SEL_BASE
    mov ds, ax
    pop eax
    mov dword [0x0FFC], 0xCAFEBABE
    mov ecx, [0x0FFC]
    cmp ecx, 0xCAFEBABE
    je .limwr_ok
    fail 35
.limwr_ok:
    mov ax, SEL_DATA
    mov ds, ax
    mov edx, [0x4FFC]
    cmp edx, 0xCAFEBABE
    je .base3
    fail 36
.base3:

    ; ---- MOV DS with present=0 selector 0x28 -> #NP(0x28) ----
    mov dword [exp_vec], 11
    mov dword [exp_ecode], SEL_NP
    mov ax, SEL_NP
    arm_fault .f3, .r3
    mov ds, ax
.r3:
    check_fault 40
    mov ax, ds
    cmp ax, SEL_DATA
    je .np_ds_ok
    fail 41
.np_ds_ok:

    ; ---- MOV DS with code selector 0x08 -> #GP(0x08) ----
    mov dword [exp_vec], 13
    mov dword [exp_ecode], SEL_CODE
    mov ax, SEL_CODE
    arm_fault .f4, .r4
    mov ds, ax
.r4:
    check_fault 42
    mov ax, ds
    cmp ax, SEL_DATA
    je .ds_type_ok
    fail 43
.ds_type_ok:

    ; ---- Far JMP with data selector 0x10 -> #GP(0x10) ----
    mov dword [exp_vec], 13
    mov dword [exp_ecode], SEL_DATA
    arm_fault .f5, .r5
    jmp 0x10:bad_target
.r5:
    check_fault 44
    mov ax, cs
    cmp ax, SEL_CODE
    je .cs_type_ok
    fail 45
.cs_type_ok:

    ; ---- Far JMP with DPL=3 code selector 0x18 -> #GP(0x18) ----
    mov dword [exp_vec], 13
    mov dword [exp_ecode], SEL_CODE3
    arm_fault .f6, .r6
    jmp 0x18:bad_target
.r6:
    check_fault 46
    mov ax, cs
    cmp ax, SEL_CODE
    je .cs_dpl_ok
    fail 47
.cs_dpl_ok:

    ; ---- MOV SS with read-only data selector 0x20 -> #GP(0x20) ----
    ; Batch2 O1 fix: a present but non-writable data segment for SS is #GP
    ; (the old #SS expectation encoded the defect). #SS stays for non-present.
    mov dword [exp_vec], 13
    mov dword [exp_ecode], SEL_RO
    mov ax, SEL_RO
    arm_fault .f7, .r7
    mov ss, ax
.r7:
    check_fault 48
    mov ax, ss
    cmp ax, SEL_DATA
    je .ss_ro_ok
    fail 49
.ss_ro_ok:

    ; ---- MOV SS with DPL=3 data selector 0x30 -> #GP(0x30) ----
    mov dword [exp_vec], 13
    mov dword [exp_ecode], SEL_DATA3
    mov ax, SEL_DATA3
    arm_fault .f8, .r8
    mov ss, ax
.r8:
    check_fault 50
    mov ax, ss
    cmp ax, SEL_DATA
    je .ss_dpl_ok
    fail 51
.ss_dpl_ok:

    ; ---- GDT index beyond limit: selector 0x50 -> #GP(0x50) ----
    mov dword [exp_vec], 13
    mov dword [exp_ecode], SEL_OOB
    mov ax, SEL_OOB
    arm_fault .f9, .r9
    mov ds, ax
.r9:
    check_fault 52

    ; ---- TI=1 selector 0x0C -> #GP(0x0C) ----
    mov dword [exp_vec], 13
    mov dword [exp_ecode], 0x000C
    mov ax, 0x000C
    arm_fault .f10, .r10
    mov ds, ax
.r10:
    check_fault 53

    ; ---- RPL=3 selector 0x13 against DPL=0 data -> #GP(0x10) ----
    ; Batch2 D3 fix: selector error codes keep TI and clear RPL.
    mov dword [exp_vec], 13
    mov dword [exp_ecode], 0x0010
    mov ax, 0x0013
    arm_fault .f11, .r11
    mov ds, ax
.r11:
    check_fault 54

    ; ---- RPL=3 selector 0x33 against DPL=3 data: allowed ----
    mov ax, 0x0033
    mov ds, ax
    mov ax, ds
    cmp ax, 0x0033
    je .rpl_ok
    fail 55
.rpl_ok:
    mov ax, SEL_DATA
    mov ds, ax

    ; ---- Null selector for CS: far JMP 0x00:target -> #GP(0) ----
    mov dword [exp_vec], 13
    mov dword [exp_ecode], 0
    arm_fault .f12, .r12
    jmp 0x00:bad_target
.r12:
    check_fault 56

    ; ---- Null selector for SS: MOV SS,AX -> #GP(0) ----
    mov dword [exp_vec], 13
    mov dword [exp_ecode], 0
    xor ax, ax
    arm_fault .f13, .r13
    mov ss, ax
.r13:
    check_fault 57
    mov ax, ss
    cmp ax, SEL_DATA
    je .nullss_ok
    fail 58
.nullss_ok:

    ; ---- Null selector for DS allowed; use of null DS -> #GP(0) ----
    ; Arm the fault while DS is still flat, then load the null selector.
    mov dword [exp_vec], 13
    mov dword [exp_ecode], 0
    arm_fault .f14, .r14
    mov dword [exp_eip], .fault14
    xor ax, ax
    mov ds, ax
    mov ax, ds
    test ax, ax
    jz .nullds_load_ok
    fail 59
.nullds_load_ok:
.fault14:
    mov ecx, [0]
.r14:
    mov ax, SEL_DATA
    mov ds, ax
    check_fault 60
    mov ax, SEL_DATA
    mov ds, ax

    ; ---- Read-only data selector 0x20: read OK, write -> #GP(0) ----
    mov ax, SEL_RO
    mov ds, ax
    mov ecx, [src_bytes]
    mov ax, SEL_DATA
    mov ds, ax
    cmp ecx, 0x44332211
    je .ro_rd_ok
    fail 61
.ro_rd_ok:
    mov dword [exp_vec], 13
    mov dword [exp_ecode], 0
    mov ecx, 0x2468ACE0
    arm_fault .f15, .r15
    mov dword [exp_eip], .fault15
    mov ax, SEL_RO
    mov ds, ax
.fault15:
    mov [dst_bytes], ecx
.r15:
    mov ax, SEL_DATA
    mov ds, ax
    check_fault 62
    mov ax, SEL_DATA
    mov ds, ax
    cmp dword [dst_bytes], 0x44332211
    je .ro_wr_ok
    fail 63
.ro_wr_ok:

    ; ---- MOV CR0 with reserved bit28 set -> #GP(0), PE stays set ----
    ; (Batch 4B S1: PG bit31 is a legal CR0 bit; keep this negative test on a
    ;  truly reserved bit instead of relying on the pre-S1 PG=#GP rule.)
    mov dword [exp_vec], 13
    mov dword [exp_ecode], 0
    mov eax, cr0
    or eax, 0x10000000
    arm_fault .f16, .r16
    mov cr0, eax
.r16:
    check_fault 64
    mov eax, cr0
    cmp eax, 0x60000011
    je .pg_ok
    fail 65
.pg_ok:

    ; ---- #UD (UD2) has no error code and resumes after handler ----
    mov dword [exp_vec], 6
    mov dword [exp_ecode], 0xEEEEEEEE
    arm_fault .f17, .r17
    ud2
.r17:
    check_fault 66

    ; ================= Software interrupts in protected mode =================
    mov ebp, esp

    ; ---- INT 0x80 via trap gate 0x8F: IF preserved ----
    mov dword [obs_vec], 0
    mov dword [obs_count], 0
    sti
    int 0x80
.int80_ret:
    cmp eax, 0x1234ABCD
    je .i80_1
    fail 70
.i80_1:
    cmp dword [obs_vec], 0x80
    je .i80_2
    fail 71
.i80_2:
    cmp dword [obs_count], 1
    je .i80_3
    fail 72
.i80_3:
    mov ecx, [obs_eip]
    cmp ecx, .int80_ret
    je .i80_4
    fail 73
.i80_4:
    mov ecx, [obs_eflags]
    test ecx, 0x200
    jnz .i80_5
    fail 74
.i80_5:
    pushfd
    pop ecx
    test ecx, 0x200
    jnz .i80_6
    fail 75
.i80_6:
    cmp esp, ebp
    je .i80_7
    fail 76
.i80_7:
    cli

    ; ---- INT3 (interrupt gate 0x8E) ----
    mov ebx, 0
    mov dword [obs_vec], 0
    mov dword [obs_count], 0
    int3
.int3_ret:
    cmp ebx, 0x3333AAAA
    je .i3_1
    fail 77
.i3_1:
    cmp dword [obs_vec], 3
    je .i3_2
    fail 78
.i3_2:
    mov ecx, [obs_eip]
    cmp ecx, .int3_ret
    je .i3_3
    fail 79
.i3_3:
    cmp esp, ebp
    je .i3_4
    fail 80
.i3_4:

    ; ---- INTO with OF=0 must not trap; with OF=1 traps to vector 4 ----
    xor eax, eax
    mov dword [obs_count], 0
    into
    cmp dword [obs_count], 0
    je .into_1
    fail 81
.into_1:
    mov ebx, 0
    mov al, 0x7F
    add al, 1
    into
.into_ret:
    cmp ebx, 0x4444BBBB
    je .into_2
    fail 82
.into_2:
    cmp dword [obs_vec], 4
    jne .into_bad
    mov ecx, [obs_eip]
    cmp ecx, .into_ret
    je .into_3
.into_bad:
    fail 83
.into_3:
    cmp esp, ebp
    je .into_4
    fail 84
.into_4:

    ; ---- Far JMP to 16-bit protected code segment (GDT 9, DB=0) ----
    jmp 0x40:pm16_entry

; ---------------------------------------------------------------------------
[BITS 16]
pm16_entry:
    mov ax, 0x1234
    add ax, 0x1111
    cmp ax, 0x2345
    je .p16_ok
    fail 85
.p16_ok:
    mov ax, cs
    cmp ax, SEL_CODE16
    je .p16_cs_ok
    fail 86
.p16_cs_ok:
    jmp dword 0x08:pm32_back

; ---------------------------------------------------------------------------
[BITS 32]
pm32_back:
    mov ax, SEL_DATA
    mov ds, ax
    mov ax, cs
    cmp ax, SEL_CODE
    je .back_ok
    fail 87
.back_ok:
    ; ---- Clear PE and return to real mode via a real-mode far jump ----
    mov eax, cr0
    and eax, 0xFFFFFFFE
    mov cr0, eax
[BITS 16]
    jmp 0x0000:rm_return

rm_return:
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x8000
    mov eax, cr0
    and eax, 1
    jz .rm_pe_ok
    fail 88
.rm_pe_ok:
    mov ax, cs
    test ax, ax
    jz .rm_cs_ok
    fail 89
.rm_cs_ok:
    mov ax, ds
    test ax, ax
    jz .rm_ds_ok
    fail 90
.rm_ds_ok:
    ; Real-mode segmentation works again: two aliases of physical 0x30020.
    mov ax, 0x3000
    mov ds, ax
    mov word [0x0020], 0xCAFE
    mov ax, 0x3001
    mov ds, ax
    cmp word [0x0010], 0xCAFE
    je .rm_mem_ok
    fail 91
.rm_mem_ok:
    xor ax, ax
    mov ds, ax
    mov eax, 0x5A5A1234
halt:
    hlt
    jmp near halt

bad_target:
    fail 99

; ---------------------------------------------------------------------------
; Exception handlers (ring 0, flat handler data accesses; old DS restored).
; GP/NP/SS entry stack: [esp]=error code, [esp+4]=EIP, [esp+8]=CS, [esp+12]=EFLAGS
; UD entry stack:       [esp]=EIP, [esp+4]=CS, [esp+8]=EFLAGS
[BITS 32]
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

exc_np:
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
    mov dword [obs_vec], 11
    inc dword [obs_count]
    mov ecx, [resume_eip]
    mov [esp+16], ecx
    mov ds, bx
    pop ecx
    pop ebx
    pop eax
    add esp, 4
    iretd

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

exc_ud:
    push eax
    push ebx
    push ecx
    mov ax, ds
    mov bx, ax
    mov ax, SEL_DATA
    mov ds, ax
    mov ecx, [esp+12]
    mov [obs_eip], ecx
    mov ecx, [esp+16]
    mov [obs_cs], ecx
    mov ecx, [esp+20]
    mov [obs_eflags], ecx
    mov dword [obs_ecode], 0xEEEEEEEE
    mov dword [obs_vec], 6
    inc dword [obs_count]
    mov ecx, [resume_eip]
    mov [esp+12], ecx
    mov ds, bx
    pop ecx
    pop ebx
    pop eax
    iretd

int80_handler:
    mov ecx, [esp]
    mov [obs_eip], ecx
    mov ecx, [esp+4]
    mov [obs_cs], ecx
    mov ecx, [esp+8]
    mov [obs_eflags], ecx
    mov dword [obs_vec], 0x80
    inc dword [obs_count]
    mov eax, 0x1234ABCD
    iretd

int3_handler:
    mov ecx, [esp]
    mov [obs_eip], ecx
    mov dword [obs_vec], 3
    inc dword [obs_count]
    mov ebx, 0x3333AAAA
    iretd

into_handler:
    mov ecx, [esp]
    mov [obs_eip], ecx
    mov dword [obs_vec], 4
    inc dword [obs_count]
    mov ebx, 0x4444BBBB
    iretd

; ---------------------------------------------------------------------------
%macro gate 2
    dw (%2), 0x0008, ((%1 & 0xFF) << 8), 0x0000
%endmacro

align 8
gdt:
    dq 0x0000000000000000      ; 0: null
    dq 0x00CF9A000000FFFF      ; 1 0x08: code32 flat ring0 P S type A
    dq 0x00CF92000000FFFF      ; 2 0x10: data32 flat ring0 RW
    dq 0x00CFFA000000FFFF      ; 3 0x18: code32 flat ring0 DPL3
    dq 0x00CF90000000FFFF      ; 4 0x20: data32 flat ring0 read-only
    dq 0x00CF12000000FFFF      ; 5 0x28: data32 flat ring0 present=0
    dq 0x00CFF2000000FFFF      ; 6 0x30: data32 flat ring0 DPL3 RW
    dq 0x0040920040000FFF      ; 7 0x38: data32 base 0x4000 limit 0x0FFF
    dq 0x008F9A000000FFFF      ; 8 0x40: code16 flat ring0 DB=0
gdt_end:

; Selector map: 0x08 code32, 0x10 data32, 0x18 code32 DPL3, 0x20 data RO,
; 0x28 data present=0, 0x30 data DPL3, 0x38 data base 0x4000 limit 0xFFF,
; 0x40 code16 DB=0. GDT limit is 71 (0x47), so selector 0x48 is out of bounds.

gdtr_desc:
    dw gdt_end - gdt - 1
    dd gdt

align 8
idt:
    times 3 dq 0
    gate 0x8E, int3_handler
    gate 0x8E, into_handler
    times 1 dq 0
    gate 0x8E, exc_ud
    times 4 dq 0
    gate 0x8E, exc_np
    gate 0x8E, exc_ss
    gate 0x8E, exc_gp
    times (0x80 - 14) dq 0
    gate 0x8F, int80_handler
idt_end:

idtr_desc:
    dw idt_end - idt - 1
    dd idt

src_bytes:
    db 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88
dst_bytes:
    times 8 db 0

resume_eip:  dd 0
exp_eip:     dd 0
exp_vec:     dd 0
exp_ecode:   dd 0
obs_eip:     dd 0
obs_cs:      dd 0
obs_eflags:  dd 0
obs_ecode:   dd 0
obs_vec:     dd 0
obs_count:   dd 0
