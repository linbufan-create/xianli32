; s2v2_cpu_main.asm -- S2-v2 CPU-level directed self-test (isolated copy).
; Boots in real mode, builds non-identity page tables, copies the first code
; page to physical 0x40000, enables CR0.PG on the last instruction of a fetch
; line, and continues at the same linear address through PT0[1]->0x40000.
; The original physical low copy has its pg_next byte patched to HLT, so a
; stale-pg bypass fetch (old RTL) halts there and never reaches stage2.
; Stage2 runs at VA 0x50000 -> PA 0x60000 and exercises normal ld read/write,
; INS destination probe (prb) on a non-identity page, and a WP=1 #PF on a
; non-identity read-only page. ASCII only. Flat binary loaded at 0x1000.
[BITS 16]
[ORG 0x1000]

%define KERNEL_TOP     0x00090000
%define GDT_BASE       0x0000C000
%define IDT_BASE       0x0000D000
%define PD_PA          0x00020000
%define PT0_PA         0x00021000
%define SEL_KCODE      0x08
%define SEL_KDATA      0x10
%define SEL_TSS_DUMMY  0x00

%define OBS_SIG        0x0000B000
%define CK             0x0000B100
%define CK_MAGIC       (CK + 0x00)
%define CK_PGNEXT      (CK + 0x04)
%define CK_STAGE2_TAG  (CK + 0x08)
%define CK_RD1         (CK + 0x0C)
%define CK_WR_RD       (CK + 0x10)
%define CK_INS_EAX     (CK + 0x14)
%define CK_INS_RD      (CK + 0x18)
%define CK_RD_AFTER_PRB (CK + 0x1C)
%define CK_FAULTEIP    (CK + 0x20)
%define CK_PFCNT       (CK + 0x24)
%define CK_PFERR       (CK + 0x28)
%define CK_PFCR2       (CK + 0x2C)
%define CK_PFEIP       (CK + 0x30)
%define CK_AFTER_FAULT (CK + 0x34)
%define CK_FAULT_EAX   (CK + 0x38)
%define CK_INS_EDI     (CK + 0x3C)
%define CK_FAULT_EDI   (CK + 0x40)

%define STAGE2_VA      0x00050000
%define STAGE2_PA      0x00060000
%define DATA_VA        0x00080000
%define DATA_PA        0x00070000
%define RO_VA          0x00081000
%define RO_PA          0x00071000
%define DECOY_PA       0x00080000
%define BOOT_COPY_PA   0x00040000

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
    jmp dword SEL_KCODE:pm_entry

[BITS 32]
pm_entry:
    mov ax, SEL_KDATA
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax
    mov esp, KERNEL_TOP
    cld

    ; Clear result/observation block 0xB000..0xBFFF.
    mov edi, 0x0000B000
    xor eax, eax
    mov ecx, 0x1000 / 4
    rep stosd

    ; Zero PD + PT0 physical pages 0x20000..0x22FFF.
    mov edi, PD_PA
    xor eax, eax
    mov ecx, 0x3000 / 4
    rep stosd

    ; Copy the complete first boot page (0x1000..0x1FFF) to 0x40000.
    mov esi, 0x00001000
    mov edi, BOOT_COPY_PA
    mov ecx, 0x1000 / 4
    rep movsd

    ; Copy position-independent stage2 blob to physical 0x60000.
    mov esi, stage2_src
    mov edi, STAGE2_PA
    mov ecx, stage2_end - stage2_src
    rep movsb

    ; PT0: identity map phys 0..0xFFFFF, supervisor RW present.
    mov edi, PT0_PA
    xor ecx, ecx
.pt0_loop:
    mov eax, ecx
    shl eax, 12
    or eax, 0x00000003
    mov [edi + ecx*4], eax
    inc ecx
    cmp ecx, 256
    jb .pt0_loop

    ; Non-identity overrides:
    ;   VA 0x00001000 -> PA 0x00040000 (first fetch after PG enable)
    ;   VA 0x00050000 -> PA 0x00060000 (stage2 fetch, normal fetch path)
    ;   VA 0x00080000 -> PA 0x00070000 (rw data page)
    ;   VA 0x00081000 -> PA 0x00071000 (supervisor read-only page)
    mov dword [PT0_PA + 1*4],    0x00040003
    mov dword [PT0_PA + 0x50*4], 0x00060003
    mov dword [PT0_PA + 0x80*4], 0x00070003
    mov dword [PT0_PA + 0x81*4], 0x00071001

    ; PD[0] -> PT0 supervisor RW present.
    mov dword [PD_PA + 0*4], 0x00021003

    ; Mapped data page physical 0x70000.
    mov dword [DATA_PA + 0x00], 0xA5A50001
    mov dword [DATA_PA + 0x04], 0x22222222
    mov dword [DATA_PA + 0x08], 0x33333333
    mov dword [DATA_PA + 0x0C], 0x44444444
    mov dword [DATA_PA + 0x10], 0x55555555
    mov dword [DATA_PA + 0x14], 0x66666666
    ; RO fault page physical 0x71000.
    mov dword [RO_PA + 0x00], 0x7100AAAA
    ; Decoy direct-VA physical page 0x80000.
    mov dword [DECOY_PA + 0x00], 0xDEAD0001
    mov dword [DECOY_PA + 0x04], 0xDEAD0002
    mov dword [DECOY_PA + 0x08], 0xDEAD0003
    mov dword [DECOY_PA + 0x0C], 0xDEAD0004
    mov dword [DECOY_PA + 0x200], 0xDEAD0200

    ; Build IDT: default gate -> exc_stop, #PF gate -> pf_isr.
    mov edi, IDT_BASE
    mov eax, exc_stop
    and eax, 0xFFFF
    mov ebx, SEL_KCODE
    shl ebx, 16
    or eax, ebx
    mov edx, 0x00008E00
    mov ecx, 256
.fill_idt:
    mov [edi], eax
    mov [edi + 4], edx
    add edi, 8
    loop .fill_idt
    mov eax, pf_isr
    and eax, 0xFFFF
    or eax, ebx
    mov [IDT_BASE + 14*8], eax
    mov dword [IDT_BASE + 14*8 + 4], 0x00008E00

    ; Publish checkpoints.
    mov dword [CK_MAGIC], 0x53325632
    mov dword [CK_PGNEXT], pg_next
    mov dword [CK_STAGE2_TAG], 0x00000000
    mov dword [CK_FAULTEIP], STAGE2_VA + (fault_ins - stage2_src)

    ; Patch ONLY the low original physical copy at pg_next to HLT.
    ; The alias at 0x40000 keeps the real code.
    mov byte [pg_next], 0xF4

    ; Load CR3, set CR0.PG, then fall into pg_next on a fresh fetch line.
    mov eax, PD_PA
    mov cr3, eax
    mov eax, cr0
    or eax, 0x80000000
    align 16
    times 13 db 0x90
    mov cr0, eax
pg_next:
    jmp dword SEL_KCODE:STAGE2_VA

; Default unexpected-exception stop. Lives in boot page, also copied to alias.
exc_stop:
    mov dword [OBS_SIG], 0xBAD0DEAD
    cli
    hlt
    jmp $

; #PF handler at ring0. Frame at entry: [esp]=err,[esp+4]=eip,[esp+8]=cs,
; [esp+12]=eflags. Records err/cr2/eip, skips the 1-byte INSD, returns.
pf_isr:
    pushad
    inc dword [CK_PFCNT]
    mov eax, [esp + 32]
    mov [CK_PFERR], eax
    mov eax, cr2
    mov [CK_PFCR2], eax
    mov eax, [esp + 36]
    mov [CK_PFEIP], eax
    add dword [esp + 36], 1
    popad
    add esp, 4
    iretd

; ======================= stage2 (copied to PA 0x60000) =======================
times (0x4000 - 0x1000 - ($ - $$)) db 0
[BITS 32]
stage2_src:
    cld
    mov dword [CK_STAGE2_TAG], 0x53544550

    ; Normal ld read through non-identity page 0x80000 -> PA 0x70000.
    mov eax, [DATA_VA + 0x00]
    mov [CK_RD1], eax

    ; Normal ld write + readback through the mapped PA.
    mov dword [DATA_VA + 0x04], 0x11223344
    mov eax, [DATA_VA + 0x04]
    mov [CK_WR_RD], eax

    ; INS destination probe (prb) + port read + translated writeback.
    mov ax, SEL_KDATA
    mov es, ax
    mov edi, DATA_VA + 0x08
    mov dx, 0x03F8
    mov eax, 0x55667788
    insd
    mov [CK_INS_EAX], eax
    mov [CK_INS_EDI], edi
    mov eax, [DATA_VA + 0x08]
    mov [CK_INS_RD], eax

    ; Normal ld read immediately after the prb request.
    mov eax, [DATA_VA + 0x0C]
    mov [CK_RD_AFTER_PRB], eax

    ; Enable CR0.WP, then probe-write to a non-identity RO page: #PF expected.
    mov eax, cr0
    or eax, 0x00010000
    mov cr0, eax
    mov edi, RO_VA
    mov dx, 0x03F8
    mov eax, 0x99887766
fault_ins:
    insd
after_fault:
    mov [CK_FAULT_EAX], eax
    mov [CK_FAULT_EDI], edi
    mov dword [CK_AFTER_FAULT], 0x46554C54

    mov dword [OBS_SIG], 0x5A5A1234
finish:
    cli
    hlt
    jmp finish
stage2_end:

times (GDT_BASE - 0x1000 - ($ - $$)) db 0
s2v2_gdt:
    dq 0x0000000000000000
    dq 0x00CF9A000000FFFF
    dq 0x00CF92000000FFFF
s2v2_gdt_end:
gdtr_desc:
    dw s2v2_gdt_end - s2v2_gdt - 1
    dd GDT_BASE

times (IDT_BASE - 0x1000 - ($ - $$)) db 0
s2v2_idt:
    times 256*8 db 0
s2v2_idt_end:
idtr_desc:
    dw s2v2_idt_end - s2v2_idt - 1
    dd IDT_BASE
