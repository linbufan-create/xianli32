; batch4a_ring3.asm -- Batch 4A ring3 / TSS / INT gate / privilege directed selftest.
; Boots in real mode at 0x1000, enters ring0, loads GDT/IDT/TSS, LTR, IRETD to
; ring3, exercises INT 0x80 (interrupt + trap gates), TSS stack switch frame,
; CLI/STI/POPFD/IRETD privilege rules, gate negatives, data/SS loads and
; privileged instructions. Success: OBS_SIG == 0x5A5A1234 via INT 0x80 service
; 0x300; failure: OBS_SIG == 0xBAD0xxxx. ASCII only.
[BITS 16]
[ORG 0x1000]

%define USER_ESP     0x00078000
%define KERNEL_TOP   0x00090000
%define TSS_BASE     0x0000A000
%define GDT_BASE     0x0000C000
%define IDT_BASE     0x0000D000
%define GDT_LIMIT (19*8 - 1)
%define IDT_LIMIT (0x8D*8 - 1)

; Observation region (flat, physical).
%define OBS_SIG        0xB000
%define OBS_MARKER     0xB004
%define OBS_USER_EFL0  0xB008
%define OBS_USER_CS0   0xB00C
%define OBS_USER_SS0   0xB010
%define OBS_USER_ESP0  0xB014
%define OBS_USER_DS0   0xB018
%define OBS_USER_ES0   0xB01C
%define OBS_USER_FS0   0xB020
%define OBS_USER_GS0   0xB024
%define OBS_USER_ALU   0xB028
%define OBS_CPL0_POPFD 0xB02C
%define OBS_POPFD_R3_3 0xB030
%define OBS_STI_R3_FL 0xB034
%define OBS_POPFD_R3_0 0xB038
%define OBS_AFTER_100  0xB03C
%define OBS_CLI_FL     0xB040
%define OBS_AFTER_101  0xB044
%define OBS_STI_FL     0xB048
%define OBS_AFTER_201  0xB04C
%define OBS_AFTER_200  0xB050
%define OBS_SL_IRET_0  0xB054
%define OBS_SL_IRET_3  0xB058
%define OBS_SMSW       0xB05C
%define OBS_CR0_AFTER  0xB060
%define OBS_CR2_AFTER  0xB064
%define OBS_CR3_AFTER  0xB068
%define OBS_DR0_AFTER  0xB06C
%define OBS_TSC_HI     0xB070
%define OBS_TSC_LO     0xB074
%define OBS_GDT_BUSY   0xB078
%define OBS_TR         0xB07C
%define OBS_GDTR_LIMIT 0xB080
%define OBS_GDTR_BASE  0xB084
%define OBS_IDTR_LIMIT 0xB088
%define OBS_IDTR_BASE  0xB08C
%define OBS_R3_SL0_CS  0xB090
%define OBS_R3_SL3_CS  0xB094
%define OBS_MSR_TSC_LO2 0xB098

%define OBS_INT_COUNT  0xB0C0
%define OBS_INT_LIVE_EF 0xB0C4
%define OBS_INT_TYPE   0xB0C8
%define OBS_INT_ENT_ESP 0xB0CC
%define OBS_INT_ENT_EDX 0xB0D0
%define OBS_INT_REC    0xB100

%define OBS_EXC_COUNT  0xB3F0
%define OBS_EXC_REC    0xB400

; Scratch variables live at 0xE000 (clear of the OBS region: exception
; records grow from 0xB400 upward past 0xB800 once count >= 32).
%define VAR_EXP_INT_EIP    0xE000
%define VAR_EXP_INT_EFL    0xE004
%define VAR_EXP_INT_TYPE   0xE008
%define VAR_EXP_INT_IF     0xE00C
%define VAR_RESUME_EIP     0xE010
%define VAR_EXP_EXC_VEC    0xE014
%define VAR_EXP_EXC_ERR    0xE018
%define VAR_EXP_EXC_EIP    0xE01C
%define VAR_EXP_USER_EFL   0xE020
%define VAR_USER_EFL_TMP   0xE024
%define VAR_U80_SAVE1      0xE028

%macro fail 1
    mov eax, 0xBAD00000 + %1
    mov edx, 0x3FF
    int 0x80
    jmp $
%endmacro

%macro fail0 1
    mov eax, 0xBAD0E000 + %1
    mov dword [OBS_SIG], eax
    cli
    hlt
    jmp $
%endmacro

%macro arm_priv 2
    mov dword [VAR_EXP_EXC_VEC], %1
    mov dword [VAR_EXP_EXC_ERR], %2
    ; Read EFLAGS on the scratch stack below the sentinel region.
    mov esp, 0x00077C00
    pushfd
    pop eax
    mov esp, USER_ESP
    mov [VAR_EXP_USER_EFL], eax
%endmacro

%macro check_exc 1
    mov ebx, [OBS_EXC_COUNT]
    test ebx, ebx
    jz %%bad
    dec ebx
    shl ebx, 5
    add ebx, OBS_EXC_REC
    mov eax, [VAR_EXP_EXC_VEC]
    cmp eax, [ebx+0]
    jne %%bad
    mov eax, [VAR_EXP_EXC_ERR]
    cmp eax, [ebx+4]
    jne %%bad
    mov eax, [VAR_EXP_EXC_EIP]
    cmp eax, [ebx+8]
    jne %%bad
    cmp dword [ebx+12], 0x1B
    jne %%bad
    mov eax, [VAR_EXP_USER_EFL]
    cmp eax, [ebx+16]
    jne %%bad
    cmp dword [ebx+24], 0x23
    jne %%bad
    jmp %%ok
%%bad:
    fail %1
%%ok:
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
    mov eax, cr0
    or eax, 1
    mov cr0, eax
    jmp dword 0x08:pm_entry

; ---------------------------------------------------------------------------
[BITS 32]
pm_entry:
    mov ax, 0x10
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax
    mov esp, KERNEL_TOP

    ; Zero the 0x68-byte TSS at fixed TSS_BASE (0xA000) and set ESP0/SS0.
    cld
    mov edi, TSS_BASE
    xor eax, eax
    mov ecx, 0x68 / 4
    rep stosd
    mov dword [TSS_BASE + 4], KERNEL_TOP
    mov dword [TSS_BASE + 8], 0x10

    ; User stack sentinels above the initial user ESP: 0x78000..0x7803F.
    ; The stack grows downward from USER_ESP, so this region must stay intact.
    mov edi, 0x00078000
    mov eax, 0x5A5A5A5A
    mov ecx, 16
    rep stosd
    ; Kernel stack low sentinel: 0x8FF80..0x8FFBF = 0xA5A5A5A5.
    mov edi, 0x0008FF80
    mov eax, 0xA5A5A5A5
    mov ecx, 16
    rep stosd

    ; CPL0 POPFD may change IOPL (0 -> 1) and IF.
    pushfd
    pop eax
    mov ebx, eax
    and eax, ~0x3000
    or eax, 0x1000
    push eax
    popfd
    pushfd
    pop eax
    mov [OBS_CPL0_POPFD], eax
    mov ecx, eax
    and ecx, 0x3000
    cmp ecx, 0x1000
    jne near setup_bad1
    ; Back to IF=0, IOPL=0, reserved bit1 set.
    cli
    push dword 0x00000002
    popfd
    pushfd
    pop eax
    test eax, 0x3A00
    jnz near setup_bad2

    ; Set CR0.TS so CLTS at CPL3 can be checked for no side effect.
    mov eax, cr0
    or eax, 0x8
    mov cr0, eax

    ; Load TR from GDT selector 0x38 (32-bit available TSS at 0xA000).
    mov ax, 0x38
    ltr ax
    mov eax, [GDT_BASE + 7*8 + 4]
    mov [OBS_GDT_BUSY], eax
    and eax, 0x0000FF00
    cmp eax, 0x00008B00
    jne near setup_bad3
    xor eax, eax
    str ax
    mov [OBS_TR], eax
    cmp eax, 0x38
    jne near setup_bad4

    ; Kernel data segments for the user (ring3 flat RW selector 0x33).
    mov ax, 0x33
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax

    ; Outer IRETD ring0 -> ring3: EIP, CS=0x1B, EFLAGS=0x3202 (IOPL3, IF=1),
    ; user ESP=0x78000, SS=0x23. Marker 0x50 for the IRETD IF shadow.
    mov dword [OBS_MARKER], 0x50
    push dword 0x23
    push dword USER_ESP
    push dword 0x00003202
    push dword 0x1B
    push dword user_start
    iretd

setup_bad1:
    fail0 1
setup_bad2:
    fail0 2
setup_bad3:
    fail0 3
setup_bad4:
    fail0 4

; ---------------------------------------------------------------------------
; ring3 user code
; ---------------------------------------------------------------------------
user_start:
    ; ---- item 1: entry state ----
    pushfd
    pop eax
    mov [OBS_USER_EFL0], eax
    mov eax, esp
    mov [OBS_USER_ESP0], eax
    xor eax, eax
    mov ax, cs
    mov [OBS_USER_CS0], eax
    mov ax, ss
    mov [OBS_USER_SS0], eax
    mov ax, ds
    mov [OBS_USER_DS0], eax
    mov ax, es
    mov [OBS_USER_ES0], eax
    mov ax, fs
    mov [OBS_USER_FS0], eax
    mov ax, gs
    mov [OBS_USER_GS0], eax
    ; user ALU and memory store/load
    mov eax, 0x12345678
    add eax, 0x11111111
    mov [0x00077C80], eax
    mov ebx, [0x00077C80]
    cmp ebx, 0x23456789
    jne .fail_user_alu
    mov [OBS_USER_ALU], ebx
    jmp .item2
.fail_user_alu:
    fail 10

.item2:
    ; ---- item 2: INT 0x80 through interrupt gate 0xEE (clears IF) ----
    ; User IF is 1 (EFLAGS 0x3202). Capture pushed-expected EFLAGS.
    pushfd
    pop eax
    mov [VAR_USER_EFL_TMP], eax
    ; INT pushes pre-service EFLAGS (including IF and IOPL) unchanged.
    mov [VAR_EXP_INT_EFL], eax
    mov ecx, eax
    shr ecx, 9
    and ecx, 1
    mov [VAR_EXP_INT_IF], ecx
    mov dword [VAR_EXP_INT_TYPE], 0x0E
    mov dword [VAR_EXP_INT_EIP], .i80_ret1
    mov eax, 0x11110001
    xor edx, edx
.i80_f1:
    int 0x80
.i80_ret1:
    cmp eax, 0x11110101
    jne .fail_i80_1
    pushfd
    pop eax
    test eax, 0x200
    jz .fail_i80_1
    jmp .i80_call2
.fail_i80_1:
    fail 20

.i80_call2:
    ; Gate was switched by the handler to trap gate 0xEF. Set IF=1 via POPFD.
    push dword 0x00003202
    popfd
    nop
    nop
    nop
    pushfd
    pop eax
    ; INT pushes pre-service EFLAGS (including IF and IOPL) unchanged.
    mov [VAR_EXP_INT_EFL], eax
    mov ecx, eax
    shr ecx, 9
    and ecx, 1
    mov [VAR_EXP_INT_IF], ecx
    mov dword [VAR_EXP_INT_TYPE], 0x0F
    mov dword [VAR_EXP_INT_EIP], .i80_ret2
    mov eax, 0x22220002
    xor edx, edx
    int 0x80
.i80_ret2:
    cmp eax, 0x22220102
    jne .fail_i80_2
    pushfd
    pop eax
    test eax, 0x200
    jz .fail_i80_2
    jmp .i80_call3
.fail_i80_2:
    fail 21

.i80_call3:
    pushfd
    pop eax
    ; INT pushes pre-service EFLAGS (including IF and IOPL) unchanged.
    mov [VAR_EXP_INT_EFL], eax
    mov ecx, eax
    shr ecx, 9
    and ecx, 1
    mov [VAR_EXP_INT_IF], ecx
    mov dword [VAR_EXP_INT_TYPE], 0x0F
    mov dword [VAR_EXP_INT_EIP], .i80_ret3
    mov eax, 0x33330003
    xor edx, edx
    int 0x80
.i80_ret3:
    cmp eax, 0x33330103
    jne .fail_i80_3
    pushfd
    pop eax
    test eax, 0x200
    jz .fail_i80_3
    jmp .i80_call4
.fail_i80_3:
    fail 22

.i80_call4:
    ; Trap gate with IF=0 must preserve IF=0 (CLI allowed at IOPL3).
    cli
    nop
    nop
    pushfd
    pop eax
    ; INT pushes pre-service EFLAGS (including IF and IOPL) unchanged.
    mov [VAR_EXP_INT_EFL], eax
    mov ecx, eax
    shr ecx, 9
    and ecx, 1
    mov [VAR_EXP_INT_IF], ecx
    mov dword [VAR_EXP_INT_TYPE], 0x0F
    mov dword [VAR_EXP_INT_EIP], .i80_ret4
    mov eax, 0x44440004
    xor edx, edx
    int 0x80
.i80_ret4:
    cmp eax, 0x44440104
    jne .fail_i80_4
    pushfd
    pop eax
    test eax, 0x200
    jnz .fail_i80_4
    sti
    nop
    nop
    nop
    jmp .item3
.fail_i80_4:
    fail 23

    ; ---- item 4a: POPFD at CPL3, IOPL=3: IF writable, IOPL not writable ----
.item3:
    ; Still at CPL3/IOPL=3 (call4 restored IF=0). POPFD tries IOPL=1 and
    ; IF=0: IOPL must stay 3, IF is writable, low flags load.
    push dword 0x00001047
    popfd
    pushfd
    pop eax
    mov [OBS_POPFD_R3_3], eax
    cmp eax, 0x00003047
    jne .fail_pop3_a
    ; Now IOPL=3, IF=0. STI must set IF and arm one-instruction shadow.
    mov dword [OBS_MARKER], 0x51
    sti
    nop
    nop
    nop
    pushfd
    pop eax
    mov [OBS_STI_R3_FL], eax
    pushfd
    pop eax
    mov [OBS_STI_R3_FL], eax
    cmp eax, 0x00003246
    jne .fail_pop3_a
    jmp .r3_iopl0
.fail_pop3_a:
    fail 30
.fail_pop3_b:
    fail 31
.fail_iopl0_entry:
    fail 31

.r3_iopl0:
    ; Clear IOPL via ring0 INT 0x80 service 0x100; IF stays 1.
    pushfd
    pop eax
    ; INT pushes pre-service EFLAGS (including IF and IOPL) unchanged.
    mov [VAR_EXP_INT_EFL], eax
    mov ecx, eax
    shr ecx, 9
    and ecx, 1
    mov [VAR_EXP_INT_IF], ecx
    mov dword [VAR_EXP_INT_TYPE], 0x0F
    mov dword [VAR_EXP_INT_EIP], .after_100b
    mov edx, 0x100
    mov eax, 0x0000BEEF
    int 0x80
.after_100b:
    pushfd
    pop eax
    mov [OBS_AFTER_100], eax
    mov ebx, eax
    and ebx, 0x3200
    cmp ebx, 0x0200
    jne .fail_iopl0_entry

    ; ---- item 3: CLI at CPL3, IOPL=0 -> #GP(0), IF unchanged ----
    arm_priv 13, 0
    mov dword [VAR_RESUME_EIP], .cli_out
    mov dword [VAR_EXP_EXC_EIP], .cli_in
.cli_in:
    cli
.cli_out:
    pushfd
    pop ebx
    mov [OBS_CLI_FL], ebx
    test ebx, 0x200
    jz .fail_cli
    cmp ebx, [VAR_EXP_USER_EFL]
    jne .fail_cli
    check_exc 32
    jmp .sti_iopl0
.fail_cli:
    fail 32

.sti_iopl0:
    ; Service 0x101: clear IOPL and IF in the saved frame (old CPL0 may).
    pushfd
    pop eax
    ; INT pushes pre-service EFLAGS (including IF and IOPL) unchanged.
    mov [VAR_EXP_INT_EFL], eax
    mov ecx, eax
    shr ecx, 9
    and ecx, 1
    mov [VAR_EXP_INT_IF], ecx
    mov dword [VAR_EXP_INT_TYPE], 0x0F
    mov dword [VAR_EXP_INT_EIP], .after_101
    mov edx, 0x101
    mov eax, 0x0000D00D
    int 0x80
.after_101:
    pushfd
    pop eax
    mov [OBS_AFTER_101], eax
    mov ebx, eax
    and ebx, 0x3200
    jnz .fail_sti_pre
    ; STI at CPL3, IOPL=0, IF=0 -> #GP(0), IF stays 0.
    arm_priv 13, 0
    mov dword [VAR_RESUME_EIP], .sti_out
    mov dword [VAR_EXP_EXC_EIP], .sti_in
.sti_in:
    sti
.sti_out:
    pushfd
    pop ebx
    mov [OBS_STI_FL], ebx
    test ebx, 0x200
    jnz .fail_sti
    cmp ebx, [VAR_EXP_USER_EFL]
    jne .fail_sti
    check_exc 34
    jmp .to_iopl3
.fail_sti_pre:
    fail 33
.fail_sti:
    fail 34

.to_iopl3:
    ; Service 0x201: set IOPL=3 and IF=1 in the frame (old CPL0). IRETD arms
    ; the IF 0->1 shadow with marker 0x52.
    pushfd
    pop eax
    ; INT pushes pre-service EFLAGS (including IF and IOPL) unchanged.
    mov [VAR_EXP_INT_EFL], eax
    mov ecx, eax
    shr ecx, 9
    and ecx, 1
    mov [VAR_EXP_INT_IF], ecx
    mov dword [VAR_EXP_INT_TYPE], 0x0F
    mov dword [VAR_EXP_INT_EIP], .after_201
    mov edx, 0x201
    mov eax, 0x00002010
    int 0x80
.after_201:
    nop
    nop
    nop
    nop
    pushfd
    pop eax
    mov [OBS_AFTER_201], eax
    mov ebx, eax
    and ebx, 0x3200
    cmp ebx, 0x3200
    jne .fail_201

    ; ---- item 4b: POPFD at CPL3, IOPL=0: CF/ZF/PF writable, IF/IOPL not ----
    push dword 0x00003080
    popfd
    pushfd
    pop eax
    mov [OBS_POPFD_R3_0], eax
    cmp eax, 0x00003082
    jne .fail_pop0
    jmp .sl0_pre
.fail_201:
    fail 35
.fail_pop0:
    fail 36

.sl0_pre:
    ; Service 0x101 from IOPL=0 IF=1: frame becomes IOPL0 IF0 (0x0082).
    pushfd
    pop eax
    ; INT pushes pre-service EFLAGS (including IF and IOPL) unchanged.
    mov [VAR_EXP_INT_EFL], eax
    mov ecx, eax
    shr ecx, 9
    and ecx, 1
    mov [VAR_EXP_INT_IF], ecx
    mov dword [VAR_EXP_INT_TYPE], 0x0F
    mov dword [VAR_EXP_INT_EIP], .after_101b
    mov edx, 0x101
    mov eax, 0x00001010
    int 0x80
.after_101b:
    pushfd
    pop eax
    and eax, 0x3200
    jnz .fail_sl0
    ; Same-level IRETD at CPL3, old IOPL0, old IF0. Popped flags 0x3247:
    ; IF cannot be set (stays 0), IOPL cannot be written (stays 0), low 0x47.
    mov esp, 0x00077C00
    push dword 0x00003247
    push dword 0x1B
    push dword .sl0_target
    iretd
.sl0_target:
    pushfd
    pop eax
    mov [OBS_SL_IRET_0], eax
    cmp eax, 0x00000047
    jne .fail_sl0
    xor eax, eax
    mov ax, cs
    mov [OBS_R3_SL0_CS], eax
    cmp eax, 0x1B
    jne .fail_sl0
    mov eax, esp
    cmp eax, 0x00077C00
    jne .fail_sl0
    mov esp, USER_ESP
    jmp .sl3_pre
.fail_sl0:
    mov esp, USER_ESP
    fail 40

.sl3_pre:
    ; Service 0x200 from IOPL0 IF0: frame becomes IOPL3 IF0 (0x3047).
    pushfd
    pop eax
    ; INT pushes pre-service EFLAGS (including IF and IOPL) unchanged.
    mov [VAR_EXP_INT_EFL], eax
    mov ecx, eax
    shr ecx, 9
    and ecx, 1
    mov [VAR_EXP_INT_IF], ecx
    mov dword [VAR_EXP_INT_TYPE], 0x0F
    mov dword [VAR_EXP_INT_EIP], .after_200
    mov edx, 0x200
    mov eax, 0x00002000
    int 0x80
.after_200:
    pushfd
    pop eax
    mov [OBS_AFTER_200], eax
    and eax, 0x3200
    cmp eax, 0x3000
    jne .fail_sl3
    ; Same-level IRETD at CPL3, old IOPL3, old IF0. Popped flags 0x0247:
    ; IF 0->1 allowed, IOPL stays old 3 (not popped 0), low 0x47.
    mov esp, 0x00077C00
    push dword 0x00000247
    push dword 0x1B
    push dword .sl3_target
    mov dword [OBS_MARKER], 0x53
    iretd
.sl3_target:
    nop
    nop
    nop
    pushfd
    pop eax
    mov [OBS_SL_IRET_3], eax
    cmp eax, 0x00003247
    jne .fail_sl3
    xor eax, eax
    mov ax, cs
    mov [OBS_R3_SL3_CS], eax
    cmp eax, 0x1B
    jne .fail_sl3
    mov eax, esp
    cmp eax, 0x00077C00
    jne .fail_sl3
    mov esp, USER_ESP
    jmp .sl_neg
.fail_sl3:
    mov esp, USER_ESP
    fail 41

    ; ---- item 9: CPL3 same-level IRETD bad CS error codes, no commit ----
.sl_neg:
    ; case a: CS=0 -> #GP(0)
    arm_priv 13, 0
    mov dword [VAR_RESUME_EIP], .slna_out
    mov dword [VAR_EXP_EXC_EIP], .slna_in
    mov esp, 0x00077C00
    push dword 0x00003247
    push dword 0x00000000
    push dword .slna_bad
.slna_in:
    iretd
.slna_out:
    mov eax, esp
    cmp eax, 0x00077BF4
    jne .fail_slna
    mov esp, USER_ESP
    check_exc 42
    jmp .slnb
.slna_bad:
    mov esp, USER_ESP
.fail_slna:
    mov esp, USER_ESP
    fail 42

.slnb:
    ; case b: CS=0x40 (present=0 ring3 code) -> #NP(0x40)
    arm_priv 11, 0x40
    mov dword [VAR_RESUME_EIP], .slnb_out
    mov dword [VAR_EXP_EXC_EIP], .slnb_in
    mov esp, 0x00077C00
    push dword 0x00003247
    push dword 0x00000040
    push dword .slnb_bad
.slnb_in:
    iretd
.slnb_out:
    mov eax, esp
    cmp eax, 0x00077BF4
    jne .fail_slnb
    mov esp, USER_ESP
    check_exc 43
    jmp .slnc
.slnb_bad:
    mov esp, USER_ESP
.fail_slnb:
    mov esp, USER_ESP
    fail 43

.slnc:
    ; case c: CS=0x08 (RPL0/DPL0) same-level at CPL3 -> #GP(0x08)
    arm_priv 13, 0x08
    mov dword [VAR_RESUME_EIP], .slnc_out
    mov dword [VAR_EXP_EXC_EIP], .slnc_in
    mov esp, 0x00077C00
    push dword 0x00003247
    push dword 0x00000008
    push dword .slnc_bad
.slnc_in:
    iretd
.slnc_out:
    mov eax, esp
    cmp eax, 0x00077BF4
    jne .fail_slnc
    mov esp, USER_ESP
    check_exc 44
    jmp .slnd
.slnc_bad:
    mov esp, USER_ESP
.fail_slnc:
    mov esp, USER_ESP
    fail 44

.slnd:
    ; case d: CS=0x0B (RPL3, DPL0 code) -> DPL!=CPL -> #GP(0x08)
    arm_priv 13, 0x08
    mov dword [VAR_RESUME_EIP], .slnd_out
    mov dword [VAR_EXP_EXC_EIP], .slnd_in
    mov esp, 0x00077C00
    push dword 0x00003247
    push dword 0x0000000B
    push dword .slnd_bad
.slnd_in:
    iretd
.slnd_out:
    mov eax, esp
    cmp eax, 0x00077BF4
    jne .fail_slnd
    mov esp, USER_ESP
    check_exc 45
    jmp .slne
.slnd_bad:
    mov esp, USER_ESP
.fail_slnd:
    mov esp, USER_ESP
    fail 45

.slne:
    ; case e: CS=0x83 (DPL3 code32 limit 0xFF), EIP=0x100 -> #GP(0x80)
    arm_priv 13, 0x80
    mov dword [VAR_RESUME_EIP], .slne_out
    mov dword [VAR_EXP_EXC_EIP], .slne_in
    mov esp, 0x00077C00
    push dword 0x00003247
    push dword 0x00000083
    push dword 0x00000100
.slne_in:
    iretd
.slne_out:
    mov eax, esp
    cmp eax, 0x00077BF4
    jne .fail_slne
    mov esp, USER_ESP
    check_exc 46
    jmp .slnf
.fail_slne:
    mov esp, USER_ESP
    fail 46

.slnf:
    ; case f: CS=0x8B (DPL3 code16 DB=0) -> #GP(0x88)
    arm_priv 13, 0x88
    mov dword [VAR_RESUME_EIP], .slnf_out
    mov dword [VAR_EXP_EXC_EIP], .slnf_in
    mov esp, 0x00077C00
    push dword 0x00003247
    push dword 0x0000008B
    push dword .slnf_bad
.slnf_in:
    iretd
.slnf_out:
    mov eax, esp
    cmp eax, 0x00077BF4
    jne .fail_slnf
    mov esp, USER_ESP
    check_exc 47
    jmp .slng
.slnf_bad:
    mov esp, USER_ESP
.fail_slnf:
    mov esp, USER_ESP
    fail 47

.slng:
    ; case g: CS=0x23 (data selector) -> #GP(0x20)
    arm_priv 13, 0x20
    mov dword [VAR_RESUME_EIP], .slng_out
    mov dword [VAR_EXP_EXC_EIP], .slng_in
    mov esp, 0x00077C00
    push dword 0x00003247
    push dword 0x00000023
    push dword .slng_bad
.slng_in:
    iretd
.slng_out:
    mov eax, esp
    cmp eax, 0x00077BF4
    jne .fail_slng
    mov esp, USER_ESP
    check_exc 48
    jmp .gate_neg
.slng_bad:
    mov esp, USER_ESP
.fail_slng:
    mov esp, USER_ESP
    fail 48

; ---------------------------------------------------------------------------
; item 5: software INT gate negatives (from ring3, IOPL3 IF1, ESP=USER_ESP)
; ---------------------------------------------------------------------------
%macro neg_int 4
    ; %1=int vector, %2=expected exception vector, %3=error code, %4=fail code
    arm_priv %2, %3
    mov dword [VAR_RESUME_EIP], %%after
    mov dword [VAR_EXP_EXC_EIP], %%fault
%%fault:
    int %1
%%after:
    pushfd
    pop eax
    cmp eax, [VAR_EXP_USER_EFL]
    jne %%bad
    mov eax, esp
    cmp eax, USER_ESP
    jne %%bad
    xor eax, eax
    mov ax, cs
    cmp eax, 0x1B
    jne %%bad
    mov ax, ss
    cmp eax, 0x23
    jne %%bad
    check_exc %4
    jmp %%ok
%%bad:
    fail %4
%%ok:
%endmacro

.gate_neg:
    ; INT 0x81 DPL0 gate from ring3 -> #GP(gatecode 0x40A)
    neg_int 0x81, 13, 0x40A, 50
    ; INT 0x82 absent gate -> #NP(gatecode 0x412)
    neg_int 0x82, 11, 0x412, 51
    ; INT 0x8B 16-bit interrupt gate type 6 -> #GP(gatecode 0x45A)
    neg_int 0x8B, 13, 0x45A, 52
    ; INT 0x8C present=0 gate -> #NP(gatecode 0x462)
    neg_int 0x8C, 11, 0x462, 53
    ; INT 0xFF vector beyond IDT limit -> #GP(gatecode 0x7FA)
    neg_int 0xFF, 13, 0x7FA, 54
    ; target selector 0x0B: RPL3 != newCPL0 -> #GP(target&~3 = 0x08)
    neg_int 0x84, 13, 0x08, 55
    ; target selector 0x18: RPL0 != DPL3 -> #GP(target&~3 = 0x18)
    neg_int 0x85, 13, 0x18, 56
    ; target selector 0x48: present=0 -> #NP(0x48)
    neg_int 0x86, 11, 0x48, 57
    ; target selector 0x50: data segment -> #GP(0x50)
    neg_int 0x87, 13, 0x50, 58
    ; target selector 0x40: ring3 code present=0 -> #NP(0x40)
    neg_int 0x88, 11, 0x40, 59
    ; target selector 0x100: beyond GDT limit -> #GP(0x100)
    neg_int 0x89, 13, 0x100, 60
    ; target selector 0x00: null -> #GP(0)
    neg_int 0x8A, 13, 0, 61
    jmp .sync_gate_absent

.sync_gate_absent:
    ; Synchronous #DE (div by zero) with IDT[0] absent: ext=0 gate error code
    ; is (0<<3)|2|0 = 0x02 delivered as #NP to IDT[11]. The original #DE event
    ; vec=0 err=0 is followed by the derived #NP(11, 0x02) delivered to handler.
    pushfd
    pop eax
    mov [VAR_EXP_USER_EFL], eax
    mov dword [VAR_EXP_EXC_VEC], 11
    mov dword [VAR_EXP_EXC_ERR], 0x02
    mov dword [VAR_RESUME_EIP], .div_out
    mov dword [VAR_EXP_EXC_EIP], .div_in
    xor edx, edx
    xor ecx, ecx
.div_in:
    div ecx
.div_out:
    check_exc 62
    jmp .priv_neg

; ---------------------------------------------------------------------------
; item 6: privileged instructions from ring3 -> #GP(0), no side effects
; ---------------------------------------------------------------------------
%macro priv_begin 1
    arm_priv 13, 0
    mov dword [VAR_RESUME_EIP], %%out
%endmacro

.priv_neg:
    ; Drop IOPL to 0 via ring0 service 0x100 before testing ring3 I/O and
    ; privileged instructions at CPL3 > IOPL0 (IN/OUT at IOPL3 is allowed
    ; by CPL<=IOPL; 4A has no I/O permission bitmap).
    mov esp, 0x00077C00
    pushfd
    pop eax
    mov esp, USER_ESP
    mov [VAR_EXP_INT_EFL], eax
    mov ecx, eax
    shr ecx, 9
    and ecx, 1
    mov [VAR_EXP_INT_IF], ecx
    mov dword [VAR_EXP_INT_TYPE], 0x0F
    mov dword [VAR_EXP_INT_EIP], .after_iopl_drop
    mov edx, 0x100
    mov eax, 0x0000BEEF
    int 0x80
.after_iopl_drop:
    mov esp, 0x00077C00
    pushfd
    pop eax
    mov esp, USER_ESP
    mov ebx, eax
    and ebx, 0x3200
    cmp ebx, 0x0200
    jne .fail_iopl_drop
    jmp .priv_go
.fail_iopl_drop:
    fail 49
.priv_go:
    ; IN al, imm8
    arm_priv 13, 0
    mov dword [VAR_RESUME_EIP], .in_out
    mov dword [VAR_EXP_EXC_EIP], .in_in
.in_in:
    in al, 0x80
.in_out:
    check_exc 80

    ; OUT imm8, al
    arm_priv 13, 0
    mov dword [VAR_RESUME_EIP], .out_out
    mov dword [VAR_EXP_EXC_EIP], .out_in
.out_in:
    out 0x80, al
.out_out:
    check_exc 81

    ; HLT
    arm_priv 13, 0
    mov dword [VAR_RESUME_EIP], .hlt_out
    mov dword [VAR_EXP_EXC_EIP], .hlt_in
.hlt_in:
    hlt
.hlt_out:
    check_exc 82

    ; LGDT [fake]
    arm_priv 13, 0
    mov dword [VAR_RESUME_EIP], .lgdt_out
    mov dword [VAR_EXP_EXC_EIP], .lgdt_in
.lgdt_in:
    lgdt [fake_gdtr]
.lgdt_out:
    check_exc 83

    ; LIDT [fake]
    arm_priv 13, 0
    mov dword [VAR_RESUME_EIP], .lidt_out
    mov dword [VAR_EXP_EXC_EIP], .lidt_in
.lidt_in:
    lidt [fake_idtr]
.lidt_out:
    check_exc 84

    ; LLDT ax (ax=0 would be #NP(0) if privilege were not checked first)
    arm_priv 13, 0
    mov dword [VAR_RESUME_EIP], .lldt_out
    mov dword [VAR_EXP_EXC_EIP], .lldt_in
    xor eax, eax
.lldt_in:
    lldt ax
.lldt_out:
    check_exc 85

    ; LTR ax (ax=0 -> must be #GP(0), not #NP(0))
    arm_priv 13, 0
    mov dword [VAR_RESUME_EIP], .ltr_out
    mov dword [VAR_EXP_EXC_EIP], .ltr_in
    xor eax, eax
.ltr_in:
    ltr ax
.ltr_out:
    check_exc 86

    ; CLTS (CR0.TS stays 1; checked by ring0 done handler)
    arm_priv 13, 0
    mov dword [VAR_RESUME_EIP], .clts_out
    mov dword [VAR_EXP_EXC_EIP], .clts_in
.clts_in:
    clts
.clts_out:
    check_exc 87

    ; INVLPG [0x1000]
    arm_priv 13, 0
    mov dword [VAR_RESUME_EIP], .invlpg_out
    mov dword [VAR_EXP_EXC_EIP], .invlpg_in
.invlpg_in:
    invlpg [0x00001000]
.invlpg_out:
    check_exc 88

    ; MOV eax, CR0 (read) -> #GP(0), EAX unchanged
    arm_priv 13, 0
    mov dword [VAR_RESUME_EIP], .rdcr0_out
    mov dword [VAR_EXP_EXC_EIP], .rdcr0_in
    mov eax, 0xAAAA1111
.rdcr0_in:
    mov eax, cr0
.rdcr0_out:
    cmp eax, 0xAAAA1111
    jne .fail_priv_rdcr0
    check_exc 89
    jmp .wr_cr0
.fail_priv_rdcr0:
    fail 89

.wr_cr0:
    ; MOV CR0, eax (write 0) -> #GP(0); CR0 unchanged (checked in ring0)
    arm_priv 13, 0
    mov dword [VAR_RESUME_EIP], .wrcr0_out
    mov dword [VAR_EXP_EXC_EIP], .wrcr0_in
    xor eax, eax
.wrcr0_in:
    mov cr0, eax
.wrcr0_out:
    test eax, eax
    jnz .fail_priv_wrcr0
    check_exc 90
    jmp .wr_cr3
.fail_priv_wrcr0:
    fail 90

.wr_cr3:
    ; MOV CR3, eax -> #GP(0), CR3 unchanged
    arm_priv 13, 0
    mov dword [VAR_RESUME_EIP], .wrcr3_out
    mov dword [VAR_EXP_EXC_EIP], .wrcr3_in
    mov eax, 0x12345000
.wrcr3_in:
    mov cr3, eax
.wrcr3_out:
    cmp eax, 0x12345000
    jne .fail_priv_wrcr3
    check_exc 91
    jmp .wr_cr2
.fail_priv_wrcr3:
    fail 91

.wr_cr2:
    ; MOV CR2, eax -> #GP(0), CR2 unchanged
    arm_priv 13, 0
    mov dword [VAR_RESUME_EIP], .wrcr2_out
    mov dword [VAR_EXP_EXC_EIP], .wrcr2_in
    mov eax, 0x5555A000
.wrcr2_in:
    mov cr2, eax
.wrcr2_out:
    cmp eax, 0x5555A000
    jne .fail_priv_wrcr2
    check_exc 92
    jmp .rd_dr0
.fail_priv_wrcr2:
    fail 92

.rd_dr0:
    ; MOV eax, DR0 (read) -> #GP(0), EAX unchanged
    arm_priv 13, 0
    mov dword [VAR_RESUME_EIP], .rddr0_out
    mov dword [VAR_EXP_EXC_EIP], .rddr0_in
    mov eax, 0xAAAA2222
.rddr0_in:
    mov eax, dr0
.rddr0_out:
    cmp eax, 0xAAAA2222
    jne .fail_priv_rddr0
    check_exc 93
    jmp .wr_dr0
.fail_priv_rddr0:
    fail 93

.wr_dr0:
    ; MOV DR0, eax -> #GP(0), DR0 unchanged
    arm_priv 13, 0
    mov dword [VAR_RESUME_EIP], .wrdr0_out
    mov dword [VAR_EXP_EXC_EIP], .wrdr0_in
    mov eax, 0x11112222
.wrdr0_in:
    mov dr0, eax
.wrdr0_out:
    cmp eax, 0x11112222
    jne .fail_priv_wrdr0
    check_exc 94
    jmp .rdmsr_t
.fail_priv_wrdr0:
    fail 94

.rdmsr_t:
    ; RDMSR ECX=0x10 -> #GP(0), EDX:EAX unchanged
    arm_priv 13, 0
    mov dword [VAR_RESUME_EIP], .rdmsr_out
    mov dword [VAR_EXP_EXC_EIP], .rdmsr_in
    mov ecx, 0x10
    mov eax, 0xAAAA5555
    mov edx, 0x11112222
.rdmsr_in:
    rdmsr
.rdmsr_out:
    cmp eax, 0xAAAA5555
    jne .fail_priv_rdmsr
    cmp edx, 0x11112222
    jne .fail_priv_rdmsr
    cmp ecx, 0x10
    jne .fail_priv_rdmsr
    check_exc 95
    jmp .wrmsr_t
.fail_priv_rdmsr:
    fail 95

.wrmsr_t:
    ; WRMSR ECX=0x10 with 0xDEADBEEF:0xCAFEBABE -> #GP(0), TSC not loaded
    arm_priv 13, 0
    mov dword [VAR_RESUME_EIP], .wrmsr_out
    mov dword [VAR_EXP_EXC_EIP], .wrmsr_in
    mov ecx, 0x10
    mov eax, 0xCAFEBABE
    mov edx, 0xDEADBEEF
.wrmsr_in:
    wrmsr
.wrmsr_out:
    cmp eax, 0xCAFEBABE
    jne .fail_priv_wrmsr
    cmp edx, 0xDEADBEEF
    jne .fail_priv_wrmsr
    cmp ecx, 0x10
    jne .fail_priv_wrmsr
    check_exc 96
    jmp .lmsw_t
.fail_priv_wrmsr:
    fail 96

.lmsw_t:
    ; LMSW ax (ax=0 would clear PE if allowed) -> #GP(0)
    arm_priv 13, 0
    mov dword [VAR_RESUME_EIP], .lmsw_out
    mov dword [VAR_EXP_EXC_EIP], .lmsw_in
    xor eax, eax
.lmsw_in:
    lmsw ax
.lmsw_out:
    test eax, eax
    jnz .fail_priv_lmsw
    check_exc 97
    jmp .smsw_t
.fail_priv_lmsw:
    fail 97

.smsw_t:
    ; SMSW is non-privileged: readable at CPL3, PE/TS visible.
    xor eax, eax
    smsw ax
    mov [OBS_SMSW], eax
    mov ebx, eax
    and ebx, 0x0009
    cmp ebx, 0x0009
    jne .fail_smsw
    jmp .data_loads
.fail_smsw:
    fail 98

; ---------------------------------------------------------------------------
; item 6: data / SS loads at CPL3 (DS currently 0x33, SS=0x23, ESP=USER_ESP)
; ---------------------------------------------------------------------------
.data_loads:
    ; Restore IOPL3 via ring0 service 0x200 before the data-load tests and
    ; the final user-sentinel/flag consistency checks.
    mov esp, 0x00077C00
    pushfd
    pop eax
    mov esp, USER_ESP
    mov [VAR_EXP_INT_EFL], eax
    mov ecx, eax
    shr ecx, 9
    and ecx, 1
    mov [VAR_EXP_INT_IF], ecx
    mov dword [VAR_EXP_INT_TYPE], 0x0F
    mov dword [VAR_EXP_INT_EIP], .after_iopl_up
    mov edx, 0x200
    mov eax, 0x1111C0DE
    int 0x80
.after_iopl_up:
    mov esp, 0x00077C00
    pushfd
    pop eax
    mov esp, USER_ESP
    mov ebx, eax
    and ebx, 0x3200
    cmp ebx, 0x3200
    jne .fail_iopl_up
    jmp .data_go
.fail_iopl_up:
    fail 50
.data_go:
    ; DS <- 0x10 ring0 data -> #GP(0x10), DS stays 0x33
    arm_priv 13, 0x10
    mov dword [VAR_RESUME_EIP], .ds10_out
    mov dword [VAR_EXP_EXC_EIP], .ds10_in
    mov ax, 0x10
.ds10_in:
    mov ds, ax
.ds10_out:
    mov ax, ds
    cmp ax, 0x33
    jne .fail_ds10
    check_exc 100
    jmp .ds58
.fail_ds10:
    fail 100
.ds58:
    ; DS <- 0x58 ring0 RO data -> #GP(0x58)
    arm_priv 13, 0x58
    mov dword [VAR_RESUME_EIP], .ds58_out
    mov dword [VAR_EXP_EXC_EIP], .ds58_in
    mov ax, 0x58
.ds58_in:
    mov ds, ax
.ds58_out:
    mov ax, ds
    cmp ax, 0x33
    jne .fail_ds58
    check_exc 101
    jmp .ds60
.fail_ds58:
    fail 101
.ds60:
    ; DS <- 0x60 ring3 data present=0 -> #NP(0x60)
    arm_priv 11, 0x60
    mov dword [VAR_RESUME_EIP], .ds60_out
    mov dword [VAR_EXP_EXC_EIP], .ds60_in
    mov ax, 0x60
.ds60_in:
    mov ds, ax
.ds60_out:
    mov ax, ds
    cmp ax, 0x33
    jne .fail_ds60
    check_exc 102
    jmp .ds18
.fail_ds60:
    fail 102
.ds18:
    ; DS <- 0x1B code segment -> #GP(0x18)
    arm_priv 13, 0x18
    mov dword [VAR_RESUME_EIP], .ds18_out
    mov dword [VAR_EXP_EXC_EIP], .ds18_in
    mov ax, 0x1B
.ds18_in:
    mov ds, ax
.ds18_out:
    mov ax, ds
    cmp ax, 0x33
    jne .fail_ds18
    check_exc 103
    jmp .ds_ok23
.fail_ds18:
    fail 103
.ds_ok23:
    ; DS <- 0x23 legal user data
    mov ax, 0x23
    mov ds, ax
    mov ax, ds
    cmp ax, 0x23
    jne .fail_ds_ok23
    jmp .ds_ok33
.fail_ds_ok23:
    fail 104
.ds_ok33:
    mov ax, 0x33
    mov ds, ax
    mov ax, ds
    cmp ax, 0x33
    jne .fail_ds_ok33
    jmp .ds_ok6b
.fail_ds_ok33:
    fail 105
.ds_ok6b:
    ; DS <- 0x6B legal user read-only data
    mov ax, 0x6B
    mov ds, ax
    mov ax, ds
    cmp ax, 0x6B
    jne .fail_ds_ok6b
    mov ax, 0x33
    mov ds, ax
    jmp .ss_bad
.fail_ds_ok6b:
    fail 106

.ss_bad:
    ; SS <- 0x10 -> #SS(0x10); SS stays 0x23, ESP unchanged
    arm_priv 12, 0x10
    mov dword [VAR_RESUME_EIP], .ss10_out
    mov dword [VAR_EXP_EXC_EIP], .ss10_in
    mov ax, 0x10
.ss10_in:
    mov ss, ax
.ss10_out:
    mov ax, ss
    cmp ax, 0x23
    jne .fail_ss10
    mov eax, esp
    cmp eax, USER_ESP
    jne .fail_ss10
    check_exc 110
    jmp .ss60
.fail_ss10:
    fail 110
.ss60:
    ; SS <- 0x60 ring3 data present=0 -> #SS(0x60)
    arm_priv 12, 0x60
    mov dword [VAR_RESUME_EIP], .ss60_out
    mov dword [VAR_EXP_EXC_EIP], .ss60_in
    mov ax, 0x60
.ss60_in:
    mov ss, ax
.ss60_out:
    mov ax, ss
    cmp ax, 0x23
    jne .fail_ss60
    check_exc 111
    jmp .ss6b
.fail_ss60:
    fail 111
.ss6b:
    ; SS <- 0x6B ring3 RO data (not writable) -> #SS(0x68)
    arm_priv 12, 0x68
    mov dword [VAR_RESUME_EIP], .ss6b_out
    mov dword [VAR_EXP_EXC_EIP], .ss6b_in
    mov ax, 0x6B
.ss6b_in:
    mov ss, ax
.ss6b_out:
    mov ax, ss
    cmp ax, 0x23
    jne .fail_ss6b
    check_exc 112
    jmp .ss18
.fail_ss6b:
    fail 112
.ss18:
    ; SS <- 0x1B code segment -> #SS(0x18)
    arm_priv 12, 0x18
    mov dword [VAR_RESUME_EIP], .ss18_out
    mov dword [VAR_EXP_EXC_EIP], .ss18_in
    mov ax, 0x1B
.ss18_in:
    mov ss, ax
.ss18_out:
    mov ax, ss
    cmp ax, 0x23
    jne .fail_ss18
    check_exc 113
    jmp .ss00
.fail_ss18:
    fail 113
.ss00:
    ; SS <- 0x00 null -> #SS(0)
    arm_priv 12, 0
    mov dword [VAR_RESUME_EIP], .ss00_out
    mov dword [VAR_EXP_EXC_EIP], .ss00_in
    xor eax, eax
.ss00_in:
    mov ss, ax
.ss00_out:
    mov ax, ss
    cmp ax, 0x23
    jne .fail_ss00
    check_exc 114
    jmp .user_sentinel
.fail_ss00:
    fail 114

.user_sentinel:
    ; User stack sentinel region 0x78000..0x7803F (above initial ESP) must
    ; be untouched by any push or IRETD frame.
    mov esi, 0x00078000
    mov ecx, 16
    mov eax, 0x5A5A5A5A
.us_chk:
    cmp [esi], eax
    jne .fail_us_mem
    add esi, 4
    dec ecx
    jnz .us_chk
    ; Verify CS/SS/DS/ESP and IOPL3/IF1 still intact.
    pushfd
    pop eax
    and eax, 0x3200
    cmp eax, 0x3200
    jne .fail_us_efl
    mov eax, esp
    cmp eax, USER_ESP
    jne .fail_us_esp
    xor eax, eax
    mov ax, cs
    cmp eax, 0x1B
    jne .fail_us_cs
    mov ax, ss
    cmp eax, 0x23
    jne .fail_us_ss
    mov ax, ds
    cmp eax, 0x33
    jne .fail_us_ds
    jmp .finish
.fail_us_mem:
    fail 121
.fail_us_efl:
    fail 122
.fail_us_esp:
    fail 123
.fail_us_cs:
    fail 124
.fail_us_ss:
    fail 125
.fail_us_ds:
    fail 126
.fail_us:
    fail 120

.finish:
    ; Final INT 0x80 through trap gate EF, service 0x300: ring0 final checks
    ; (CR0/TS, CR2, CR3, DR0, GDTR/IDTR, TSC) then OBS_SIG=0x5A5A1234 + HLT.
    pushfd
    pop eax
    ; INT pushes pre-service EFLAGS (including IF and IOPL) unchanged.
    mov [VAR_EXP_INT_EFL], eax
    mov ecx, eax
    shr ecx, 9
    and ecx, 1
    mov [VAR_EXP_INT_IF], ecx
    mov dword [VAR_EXP_INT_TYPE], 0x0F
    mov dword [VAR_EXP_INT_EIP], .finish_ret
    mov edx, 0x300
    mov eax, 0x00000000
    int 0x80
.finish_ret:
    jmp $

; ---------------------------------------------------------------------------
; ring0 INT 0x80 handler
; ---------------------------------------------------------------------------
int80_handler:
    mov [OBS_INT_ENT_ESP], esp
    mov [OBS_INT_ENT_EDX], edx
    pushad
    mov esi, [OBS_INT_COUNT]
    mov edi, esi
    shl edi, 5
    add edi, OBS_INT_REC
    ; After pushad, the hardware frame starts at esp+32 and is laid out
    ; (ascending, Intel order) EIP, CS, EFLAGS, oldESP, oldSS.
    mov ecx, [esp+32+0]
    mov [edi+0], ecx
    mov ecx, [esp+32+4]
    mov [edi+4], ecx
    mov ecx, [esp+32+8]
    mov [edi+8], ecx
    mov ecx, [esp+32+12]
    mov [edi+12], ecx
    mov ecx, [esp+32+16]
    mov [edi+16], ecx
    mov ecx, [OBS_INT_ENT_ESP]
    mov [edi+20], ecx
    xor eax, eax
    mov ax, cs
    mov [edi+24], eax
    xor eax, eax
    mov ax, ss
    mov [edi+28], eax
    inc dword [OBS_INT_COUNT]
    ; User .fail macro reports the pre-service EAX directly, even when the
    ; expectation block was not armed by the failing check.
    cmp dword [OBS_INT_ENT_EDX], 0x3FF
    je .fail
    pushfd
    pop eax
    mov [OBS_INT_LIVE_EF], eax

    cmp dword [OBS_INT_ENT_ESP], KERNEL_TOP - 20
    jne .bad
    cmp dword [edi+24], 0x08
    jne .bad
    cmp dword [edi+28], 0x10
    jne .bad
    cmp dword [edi+4], 0x1B
    jne .bad
    cmp dword [edi+16], 0x23
    jne .bad
    cmp dword [edi+12], USER_ESP
    jne .bad
    mov eax, [VAR_EXP_INT_EIP]
    cmp eax, [edi+0]
    jne .bad
    mov eax, [VAR_EXP_INT_EFL]
    xor eax, [edi+8]
    and eax, 0x00003202
    jne .bad
    movzx eax, byte [IDT_BASE + 0x80*8 + 5]
    and eax, 0x0F
    mov [OBS_INT_TYPE], eax
    cmp eax, [VAR_EXP_INT_TYPE]
    jne .bad
    ; saved frame IF must equal expected pre-service IF
    mov eax, [edi+8]
    shr eax, 9
    and eax, 1
    cmp eax, [VAR_EXP_INT_IF]
    jne .bad
    ; live handler IF: interrupt gate -> 0; trap gate -> same as frame
    mov eax, [OBS_INT_LIVE_EF]
    shr eax, 9
    and eax, 1
    cmp dword [OBS_INT_TYPE], 0x0E
    jne .trap_live
    test eax, eax
    jnz .bad
    jmp .live_ok
.trap_live:
    cmp eax, [VAR_EXP_INT_IF]
    jne .bad
.live_ok:
    mov eax, [OBS_INT_ENT_EDX]
    cmp eax, 0x300
    je .done
    cmp eax, 0x3FF
    je .fail
    cmp eax, 0x100
    je .svc_iopl0
    cmp eax, 0x101
    je .svc_iopl0_if0
    cmp eax, 0x200
    je .svc_iopl3
    cmp eax, 0x201
    je .svc_iopl3_if1
    test eax, eax
    jnz .bad
    ; normal call: first interrupt-gate call switches the gate to trap type.
    cmp dword [OBS_INT_TYPE], 0x0E
    jne .ret_add
    mov byte [IDT_BASE + 0x80*8 + 5], 0xEF
.ret_add:
    popad
    add eax, 0x100
    iretd
.svc_iopl0:
    and dword [esp+32+8], ~0x3000
    jmp .svc_ret
.svc_iopl0_if0:
    and dword [esp+32+8], ~(0x3000 | 0x200)
    jmp .svc_ret
.svc_iopl3:
    or dword [esp+32+8], 0x3000
    jmp .svc_ret
.svc_iopl3_if1:
    or dword [esp+32+8], 0x3000 | 0x200
.svc_ret:
    mov dword [OBS_MARKER], 0x52
    popad
    iretd

.fail:
    mov eax, [esp+28]
    mov [OBS_SIG], eax
    cli
    hlt
    jmp .fail

.done:
    ; Ring0 final state checks.
    mov eax, cr0
    mov [OBS_CR0_AFTER], eax
    and eax, 0x00000009
    cmp eax, 0x00000009
    jne .done_bad
    mov eax, cr2
    mov [OBS_CR2_AFTER], eax
    test eax, eax
    jnz .done_bad
    mov eax, cr3
    mov [OBS_CR3_AFTER], eax
    test eax, eax
    jnz .done_bad
    mov eax, dr0
    mov [OBS_DR0_AFTER], eax
    test eax, eax
    jnz .done_bad
    sgdt [OBS_GDTR_LIMIT]
    sidt [OBS_IDTR_LIMIT]
    movzx eax, word [OBS_GDTR_LIMIT]
    cmp eax, GDT_LIMIT
    jne .done_bad
    mov eax, [OBS_GDTR_LIMIT+2]
    cmp eax, GDT_BASE
    jne .done_bad
    movzx eax, word [OBS_IDTR_LIMIT]
    cmp eax, IDT_LIMIT
    jne .done_bad
    mov eax, [OBS_IDTR_LIMIT+2]
    cmp eax, IDT_BASE
    jne .done_bad
    mov ecx, 0x10
    rdmsr
    mov [OBS_TSC_LO], eax
    mov [OBS_TSC_HI], edx
    cmp edx, 0xDEADBEEF
    je .done_bad
    cmp edx, 0x00001000
    jae .done_bad
    mov dword [OBS_SIG], 0x5A5A1234
    cli
    hlt
    jmp $
.done_bad:
    mov dword [OBS_SIG], 0xBAD0F000
    cli
    hlt
    jmp $
.bad:
    mov dword [OBS_SIG], 0xBAD0A000
    cli
    hlt
    jmp $

; ---------------------------------------------------------------------------
; ring0 exception handlers for exceptions raised while executing in ring3.
; Stub pushes vector, common pushes regs, records frame and resumes user.
; Entry stack at CPL3 origin: EIP, CS, EFLAGS, oldESP, oldSS, err.
; After push vec + pushad: frame at esp+36, err at esp+36+20.
; ---------------------------------------------------------------------------
exc_df:
    push dword 8
    jmp exc_common
exc_ts:
    push dword 10
    jmp exc_common
exc_np:
    push dword 11
    jmp exc_common
exc_ss:
    push dword 12
    jmp exc_common
exc_gp:
    push dword 13
    jmp exc_common

exc_common:
    pushad
    mov esi, [esp+32]
    mov edi, [OBS_EXC_COUNT]
    shl edi, 5
    add edi, OBS_EXC_REC
    mov [edi+0], esi
    ; After pushad: [esp+32]=vector, +36=error code, +40=EIP, +44=CS,
    ; +48=EFLAGS, +52=old ESP, +56=old SS.
    mov ecx, [esp+36]
    mov [edi+4], ecx
    mov ecx, [esp+40]
    mov [edi+8], ecx
    mov ecx, [esp+44]
    mov [edi+12], ecx
    mov ecx, [esp+48]
    mov [edi+16], ecx
    mov ecx, [esp+52]
    mov [edi+20], ecx
    mov ecx, [esp+56]
    mov [edi+24], ecx
    inc dword [OBS_EXC_COUNT]
    mov ecx, [VAR_RESUME_EIP]
    mov [esp+40], ecx
    mov dword [OBS_MARKER], 0x60
    popad
    add esp, 8
    iretd

; ---------------------------------------------------------------------------
; Static data
; ---------------------------------------------------------------------------
fake_gdtr:
    dw 0x00FF
    dd 0x0000BEEF
fake_idtr:
    dw 0x00FF
    dd 0x0000CAFE
    dd 0x11223344

%define GDT_LIMIT (19*8 - 1)
%define IDT_LIMIT (0x8D*8 - 1)

; Pad to TSS at 0xA000.
times (TSS_BASE - 0x1000 - ($ - $$)) db 0
tss_area:
    times 0x68 db 0
times (GDT_BASE - 0x1000 - ($ - $$)) db 0
gdt:
    dq 0x0000000000000000      ; 0 0x00 null
    dq 0x00CF9A000000FFFF      ; 1 0x08 code32 r0 flat
    dq 0x00CF92000000FFFF      ; 2 0x10 data32 r0 flat RW
    dq 0x00CFFA000000FFFF      ; 3 0x18 code32 r3 flat
    dq 0x00CFF2000000FFFF      ; 4 0x20 data32 r3 flat RW (SS 0x23)
    dq 0x00CF12000000FFFF      ; 5 0x28 data32 r0 present=0
    dq 0x00CFF2000000FFFF      ; 6 0x30 data32 r3 flat RW (0x33)
    dq 0x00008900A0000067      ; 7 0x38 TSS32 available base 0xA000 limit 0x67
    dq 0x00CF7A000000FFFF      ; 8 0x40 code32 r3 present=0
    dq 0x00CF1A000000FFFF      ; 9 0x48 code32 r0 present=0
    dq 0x00CF92000000FFFF      ; 10 0x50 data32 r0 flat RW
    dq 0x00CF90000000FFFF      ; 11 0x58 data32 r0 flat RO
    dq 0x00CF72000000FFFF      ; 12 0x60 data32 r3 present=0 RW
    dq 0x00CFF0000000FFFF      ; 13 0x68 data32 r3 flat RO
    dq 0x00CF9A000000FFFF      ; 14 0x70 code32 r0 flat
    dq 0x0000000000000000      ; 15 0x78 null
    dq 0x0040FA00000000FF      ; 16 0x80 code32 r3 limit 0xFF DB=1
    dq 0x0000FA000000FFFF      ; 17 0x88 code16 r3 DB=0
    dq 0x0040920000000FFF      ; 18 0x90 data32 r0 limit 0xFFF DB=1
gdt_end:
gdtr_desc:
    dw gdt_end - gdt - 1
    dd GDT_BASE

%macro gate32 3
    dw %2
    dw %3
    db 0x00
    db %1
    dw 0x0000
%endmacro

times (IDT_BASE - 0x1000 - ($ - $$)) db 0
idt_base:
    times 8 dq 0               ; 0..7 absent
    gate32 0x8E, exc_df, 0x0008        ; 8 #DF
    dq 0                       ; 9
    gate32 0x8E, exc_ts, 0x0008        ; 10 #TS
    gate32 0x8E, exc_np, 0x0008        ; 11 #NP
    gate32 0x8E, exc_ss, 0x0008        ; 12 #SS
    gate32 0x8E, exc_gp, 0x0008        ; 13 #GP
    times (0x80 - 14) dq 0     ; 14..0x7F absent
    gate32 0xEE, int80_handler, 0x0008 ; 0x80 DPL3 interrupt gate
    gate32 0x8E, exc_gp, 0x0008        ; 0x81 DPL0 gate to valid ring0 handler (negative)
    dq 0                       ; 0x82 absent
    gate32 0xEF, int80_handler, 0x0008 ; 0x83 DPL3 trap gate (reserved)
    gate32 0xEE, int80_handler, 0x000B ; 0x84 bad target selector 0x0B
    gate32 0xEE, int80_handler, 0x0018 ; 0x85 bad target selector 0x18
    gate32 0xEF, int80_handler, 0x0048 ; 0x86 bad target selector 0x48
    gate32 0xEE, int80_handler, 0x0050 ; 0x87 bad target selector 0x50
    gate32 0xEF, int80_handler, 0x0040 ; 0x88 bad target selector 0x40
    gate32 0xEE, int80_handler, 0x0100 ; 0x89 bad target selector 0x100
    gate32 0xEF, int80_handler, 0x0000 ; 0x8A bad target selector 0x00
    gate32 0xE6, int80_handler, 0x0008 ; 0x8B 16-bit gate type 6 DPL3
    gate32 0x6E, int80_handler, 0x0008 ; 0x8C present=0 gate
idt_end:
idtr_desc:
    dw idt_end - idt_base - 1
    dd IDT_BASE
