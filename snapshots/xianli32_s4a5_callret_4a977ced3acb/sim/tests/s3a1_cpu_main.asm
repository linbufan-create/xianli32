; s3a1_cpu_main.asm -- CPU-level S3a-1 base-TLB directed test (isolated draft).
; Loaded at physical 0x1000; NASM flat binary, org 0x1000.
; Real mode -> protected mode (flat) -> build tables -> enable paging.
; Result page at physical 0x3F000:
;   +0x000 signature 0x53334131 ('S3A1')
;   +0x004 check bits 0..31
;   +0x008 check bits 32..63
;   +0x00C fault count (#PF handled)
;   +0x010 fault log next index
;   +0x020 fault log: entry i = [err, cr2] at +0x020 + i*8
;   +0x100 progress marker
;   +0x104 final verdict 0x600D (all 45 bits) / 0x0BAD

BITS 16
ORG 0x1000

%macro CHECK 3
    cmp eax, %2
    jne %%nobit
  %if %3 < 32
    or dword [0x3F004], (1 << %3)
  %else
    or dword [0x3F008], (1 << (%3 - 32))
  %endif
%%nobit:
%endmacro

start16:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0xF000
    o32 lgdt [gdtr_init]
    mov eax, cr0
    or eax, 1
    mov cr0, eax
    jmp dword 0x08:pm32_entry

align 8
gdt_init:
    dq 0x0000000000000000
    dq 0x00CF9A000000FFFF
    dq 0x00CF92000000FFFF
gdtr_init:
    dw 23
    dd gdt_init

BITS 32
pm32_entry:
    mov ax, 0x10
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax
    mov esp, 0x0000F000

    ; ---------------- zero page-table area and result page ----------------
    cld
    mov edi, 0x00020000
    xor eax, eax
    mov ecx, 0x3000/4
    rep stosd
    mov edi, 0x0003F000
    mov ecx, 0x1000/4
    rep stosd

    ; ---------------- build IDT at 0x5000 ----------------
    mov edi, 0x00005000
    mov ecx, 130*2
    rep stosd
    mov eax, pf_handler
    mov [0x5000 + 14*8], ax
    mov word [0x5000 + 14*8 + 2], 0x0008
    mov word [0x5000 + 14*8 + 4], 0x8E00
    shr eax, 16
    mov [0x5000 + 14*8 + 6], ax
    mov eax, ret81_handler
    mov [0x5000 + 0x81*8], ax
    mov word [0x5000 + 0x81*8 + 2], 0x0008
    mov word [0x5000 + 0x81*8 + 4], 0xEE00
    shr eax, 16
    mov [0x5000 + 0x81*8 + 6], ax

    ; ---------------- build TSS at 0x6800 ----------------
    mov edi, 0x00006800
    xor eax, eax
    mov ecx, 104/4
    rep stosd
    mov dword [0x6804], 0x0000E000      ; esp0
    mov dword [0x6808], 0x00000010      ; ss0
    mov word  [0x6800 + 0x66], 0x0068   ; iomap base past limit

    ; ---------------- load full GDT / IDT, reload segments, LTR ----------------
    lgdt [gdtr_full]
    lidt [idtr_full]
    jmp 0x08:pm32_after_gdt
pm32_after_gdt:
    mov ax, 0x10
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax
    mov esp, 0x0000F000
    mov ax, 0x28
    ltr ax

    ; ---------------- page tables ----------------
    ; Single page table at 0x22000 (pointed to by PDE[0]): entries 0..63 identity map
    ; VA 0x00000..0x3FFFF (supervisor RW); entries 64..76 (PTE1[0..12], at 0x22100+4*i)
    ; hold the non-identity mappings for VA 0x40000..0x4C000.
    mov edi, 0x00022000
    xor eax, eax
    mov ecx, 64
.pt0_loop:
    mov edx, eax
    shl edx, 12
    or edx, 3
    mov [edi], edx
    add edi, 4
    inc eax
    loop .pt0_loop

    ; PTE1[0..12] = entries 64..76 of the 0x22000 table (address 0x22100 + 4*i).
    mov dword [0x22100], 0x00030003     ; PTE1[0]  0x40000 -> PA 0x30000 sup RW
    mov dword [0x22104], 0x00031001     ; PTE1[1]  0x41000 -> PA 0x31000 sup RO
    mov dword [0x22108], 0x00032003     ; PTE1[2]  0x42000 -> PA 0x32000 sup RW
    mov dword [0x2210C], 0x00013003     ; PTE1[3]  0x43000 -> PA 0x13000 sup RW
    mov dword [0x22110], 0x00034007     ; PTE1[4]  0x44000 -> PA 0x34000 user RW
    mov dword [0x22114], 0x00035003     ; PTE1[5]  0x45000 -> PA 0x35000 sup RW
    mov dword [0x22118], 0x00000000     ; PTE1[6]  0x46000 non-present
    mov dword [0x2211C], 0x00037001     ; PTE1[7]  0x47000 -> PA 0x37000 sup RO
    mov dword [0x22120], 0x00038003     ; PTE1[8]  0x48000 -> PA 0x38000 sup RW
    mov dword [0x22124], 0x00039003     ; PTE1[9]  0x49000 -> PA 0x39000 sup RW
    mov dword [0x22128], 0x0003A003     ; PTE1[10] 0x4A000 -> PA 0x3A000 sup RW
    mov dword [0x2212C], 0x0003B003     ; PTE1[11] 0x4B000 -> PA 0x3B000 sup RW
    mov dword [0x22130], 0x0003C007     ; PTE1[12] 0x4C000 -> PA 0x3C000 user RW

    ; Page directory at 0x20000.
    mov dword [0x20000], 0x00022007     ; PDE[0] -> PT at 0x22000, US=1 RW (page-level US still checked)
    ; PDE[1] left 0 (unused: all test VAs are below 4 MiB).

    ; ---------------- data page patterns (physical, identity aliases) ----------------
    mov dword [0x30000], 0x11111111     ; idx0 old page
    mov dword [0x30020], 0x11110000
    mov dword [0x30024], 0x30009999
    mov dword [0x35000], 0x3500DDDD     ; remap target for VA 0x40000
    mov dword [0x35024], 0x3500BBBB
    mov dword [0x35028], 0x35008888
    mov dword [0x31000], 0x3100BBBB     ; idx1 RO page
    mov dword [0x31020], 0x31001111
    mov dword [0x31024], 0x3100DDDD
    mov dword [0x32000], 0x3200AAAA     ; idx2 sup page, ring3 negative
    mov dword [0x33000], 0x3300FFFF     ; idx3 later mapping (CR3 flush test)
    mov dword [0x13000], 0x1300AAAA     ; idx3 initial mapping
    mov dword [0x34000], 0x3400CCCC     ; idx4 user page
    mov dword [0x36000], 0x3600FFFF     ; idx6 page patched by #PF handler
    mov dword [0x37000], 0x37001111     ; idx7 sup RO page
    mov dword [0x38000], 0x3800AAAA     ; idx8 old
    mov dword [0x39000], 0x3900CCCC     ; idx9 old
    mov dword [0x3A000], 0x3A00EEEE     ; remap target for VA 0x44000
    mov dword [0x11000], 0x1100BBBB     ; idx8 new
    mov dword [0x12000], 0x1200DDDD     ; idx9 new

    ; ---------------- fetch stubs and ring3 stub ----------------
    mov byte  [0x3B000], 0xB8           ; old: mov eax,0xCAFE0001; ret
    mov dword [0x3B001], 0xCAFE0001
    mov byte  [0x3B005], 0xC3
    mov byte  [0x3D000], 0xB8           ; new: mov eax,0xCAFE0002; ret
    mov dword [0x3D001], 0xCAFE0002
    mov byte  [0x3D005], 0xC3
    mov esi, r3_stub
    mov edi, 0x0003C000
    mov ecx, r3_stub_end - r3_stub
    rep movsb

    ; ---------------- enable paging ----------------
    mov eax, 0x00020000
    mov cr3, eax
    mov eax, cr0
    or eax, 0x80000000
    mov cr0, eax
    jmp short .pg_go
.pg_go:

; ============================================================================
; T1: non-identity read / write, entry becomes resident
; ============================================================================
    mov dword [0x3F100], 0x01
    mov eax, [0x40000]
    CHECK eax, 0x11111111, 0
    mov dword [0x40020], 0xAAAA0001
    mov eax, [0x40020]
    CHECK eax, 0xAAAA0001, 1
    mov dword [0x3F100], 0x02

; ============================================================================
; T2: stale hit after PTE update, INVLPG selects one VPN, other entries kept
; ============================================================================
    mov eax, [0x44000]                  ; walk VA 0x44000 -> PA 0x34000
    CHECK eax, 0x3400CCCC, 2
    mov dword [0x22100], 0x00035003     ; PTE1[0] -> PA 0x35000, no INVLPG
    mov eax, [0x40000]                  ; stale TLB hit -> old PA 0x30000
    CHECK eax, 0x11111111, 3
    mov dword [0x40024], 0xBBBB0002     ; stale hit write -> PA 0x30024
    mov eax, [0x30024]
    CHECK eax, 0xBBBB0002, 4
    mov eax, [0x35024]
    CHECK eax, 0x3500BBBB, 5
    invlpg [0x40000]                    ; selective: only VPN 0x40
    mov eax, [0x40000]                  ; walks -> new PA 0x35000
    CHECK eax, 0x3500DDDD, 6
    mov dword [0x40028], 0xBBBB0003
    mov eax, [0x35028]
    CHECK eax, 0xBBBB0003, 7
    mov dword [0x22110], 0x0003A007     ; PTE1[4] -> PA 0x3A000, no INVLPG
    mov eax, [0x44000]                  ; entry survived INVLPG 0x40000 -> stale
    CHECK eax, 0x3400CCCC, 8
    invlpg [0x44000]
    mov eax, [0x44000]
    CHECK eax, 0x3A00EEEE, 9
    mov dword [0x3F100], 0x03

; ============================================================================
; T3: permission re-check on TLB hit (ring0 caches, ring3 must fault)
; ============================================================================
    mov eax, [0x42000]                  ; ring0 read sup RW page, caches entry
    CHECK eax, 0x3200AAAA, 10
    mov dword [0x3F100], 0x04
    mov ax, 0x23
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    push dword 0x00000023               ; SS
    push dword 0x00044F00               ; ESP
    push dword 0x00000002               ; EFLAGS (IF=0)
    push dword 0x0000001B               ; CS
    push dword 0x0004C000               ; EIP
    iret
k_after_r3:
    mov dword [0x3F100], 0x05
    mov eax, [0x32000]
    CHECK eax, 0x3200AAAA, 11
    mov eax, [0x3F00C]                  ; fault count
    CHECK eax, 3, 12
    mov eax, [0x3F020]                  ; F0 err
    CHECK eax, 5, 13
    mov eax, [0x3F024]                  ; F0 cr2
    CHECK eax, 0x42000, 14
    mov eax, [0x3F028]                  ; F1 err
    CHECK eax, 7, 15
    mov eax, [0x3F02C]                  ; F1 cr2
    CHECK eax, 0x42000, 16
    mov eax, [0x3F030]                  ; F2 err (ring3 read of sup RO page via walker)
    CHECK eax, 5, 17
    mov eax, [0x3F034]                  ; F2 cr2
    CHECK eax, 0x47000, 18
    mov eax, [0x47000]                  ; ring0 access walks (ring3 attempt did not install)
    CHECK eax, 0x37001111, 19
    mov dword [0x3F100], 0x06

; ============================================================================
; T4: CR0.WP change on TLB hit (WP=0 write succeeds, WP=1 faults on cached RO)
; ============================================================================
    mov eax, [0x41000]
    CHECK eax, 0x3100BBBB, 20
    mov dword [0x41020], 0xCCCC0001     ; WP=0: ring0 write to RO page allowed
    mov eax, [0x31020]
    CHECK eax, 0xCCCC0001, 21
    mov eax, cr0
    or eax, 0x00010000
    mov cr0, eax                        ; WP=1 (no flush; entries kept)
    mov eax, 0xDEADBEEF
    mov [0x41024], eax                  ; A3 moffs: cached RO entry -> #PF now (log F3)
    mov eax, [0x31024]
    CHECK eax, 0x3100DDDD, 22
    mov eax, [0x41024]
    CHECK eax, 0x3100DDDD, 23
    mov eax, [0x3F00C]
    CHECK eax, 4, 24
    mov eax, [0x3F038]                  ; F3 err (fault order: 3 ring3 faults, then WP, then non-present)
    CHECK eax, 3, 25
    mov eax, [0x3F03C]                  ; F3 cr2
    CHECK eax, 0x41024, 26
    mov eax, cr0
    and eax, 0xFFFEFFFF
    mov cr0, eax                        ; WP=0
    mov dword [0x3F100], 0x07

; ============================================================================
; T5: non-present fault, handler patches PTE, retried load walks and installs
; ============================================================================
    mov eax, [0x46000]                  ; #PF (log F4), handler patches PTE1[6]
    CHECK eax, 0x3600FFFF, 27
    mov eax, [0x3F00C]
    CHECK eax, 5, 28
    mov eax, [0x3F040]                  ; F4 err
    CHECK eax, 0, 29
    mov eax, [0x3F044]                  ; F4 cr2
    CHECK eax, 0x46000, 30
    mov dword [0x3F100], 0x08

; ============================================================================
; T6: legal CR3 write with the same value flushes every entry
; ============================================================================
    mov eax, [0x48000]
    CHECK eax, 0x3800AAAA, 31
    mov dword [0x22120], 0x00011003     ; PTE1[8] -> PA 0x11000
    mov eax, [0x48000]
    CHECK eax, 0x3800AAAA, 32
    mov eax, [0x43000]                  ; walk -> PA 0x13000
    CHECK eax, 0x1300AAAA, 33
    mov dword [0x2210C], 0x00033003     ; PTE1[3] -> PA 0x33000
    mov eax, [0x43000]
    CHECK eax, 0x1300AAAA, 34
    mov eax, cr3
    mov cr3, eax                        ; same-value CR3 write -> full flush
    mov eax, [0x48000]
    CHECK eax, 0x1100BBBB, 35
    mov eax, [0x43000]
    CHECK eax, 0x3300FFFF, 36
    mov dword [0x3F100], 0x09

; ============================================================================
; T7: CR0.PG 1->0->1 flushes every entry
; ============================================================================
    mov eax, [0x49000]
    CHECK eax, 0x3900CCCC, 37
    mov dword [0x22124], 0x00012003     ; PTE1[9] -> PA 0x12000
    mov eax, [0x49000]
    CHECK eax, 0x3900CCCC, 38
    mov eax, cr0
    and eax, 0x7FFFFFFF
    mov cr0, eax                        ; PG=0
    mov eax, [0x49000]                  ; physical 0x49000 (zero page)
    CHECK eax, 0, 39
    mov eax, cr0
    or eax, 0x80000000
    mov cr0, eax                        ; PG=1
    mov eax, [0x49000]
    CHECK eax, 0x1200DDDD, 40
    mov dword [0x3F100], 0x0A

; ============================================================================
; T8: instruction fetch through TLB: stale code until INVLPG, then new stub
; ============================================================================
    call 0x0004B000
    CHECK eax, 0xCAFE0001, 41
    mov dword [0x2212C], 0x0003D003     ; PTE1[11] -> PA 0x3D000
    call 0x0004B000
    CHECK eax, 0xCAFE0001, 42
    invlpg [0x4B000]
    call 0x0004B000
    CHECK eax, 0xCAFE0002, 43
    mov eax, [0x3F00C]
    CHECK eax, 5, 44
    mov dword [0x3F100], 0x0B

; ============================================================================
; final verdict
; ============================================================================
    mov dword [0x3F100], 0xEE
    mov eax, [0x3F004]
    cmp eax, 0xFFFFFFFF
    jne .bad
    mov eax, [0x3F008]
    and eax, 0x1FFF
    cmp eax, 0x1FFF
    jne .bad
    mov dword [0x3F104], 0x0000600D
    jmp .sig
.bad:
    mov dword [0x3F104], 0x00000BAD
.sig:
    mov dword [0x3F000], 0x53334131
    cli
    hlt
    jmp $

; ============================================================================
; #PF handler. Entry (ring0 after privilege switch): [esp]=error code,
; [esp+4]=EIP, [esp+8]=CS, [esp+12]=EFLAGS... All faulting test instructions
; are 5-byte A1/A3/C7 moffs forms, except the non-present retry case.
; ============================================================================
pf_handler:
    push eax
    push ebx
    push ecx
    push edx
    push esi
    mov ax, 0x10
    mov ds, ax
    mov es, ax
    mov eax, [esp + 20]                 ; error code
    mov edx, cr2
    mov ebx, [0x3F010]                  ; log index
    mov [0x3F020 + ebx*8], eax
    mov [0x3F020 + ebx*8 + 4], edx
    inc ebx
    mov [0x3F010], ebx
    inc dword [0x3F00C]
    cmp edx, 0x00046000
    jne .pf_adv
    test eax, eax
    jnz .pf_adv
    mov dword [0x22118], 0x00036003     ; fix PTE1[6]: present sup RW -> PA 0x36000
    jmp .pf_out                         ; retry the same instruction
.pf_adv:
    add dword [esp + 24], 5             ; skip the 5-byte faulting instruction
.pf_out:
    add esp, 4                          ; discard error code
    pop esi
    pop edx
    pop ecx
    pop ebx
    mov ax, 0x23
    mov ds, ax
    mov es, ax
    pop eax
    iret

; ============================================================================
; int 0x81 from ring3: return to ring0 trampoline
; ============================================================================
ret81_handler:
    mov dword [esp], r3_return_tramp
    mov dword [esp + 4], 0x00000008
    mov dword [esp + 8], 0x00000002
    iret
r3_return_tramp:
    mov ax, 0x10
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax
    mov esp, 0x0000F000
    jmp k_after_r3

align 8
gdt_full:
    dq 0x0000000000000000
    dq 0x00CF9A000000FFFF               ; 0x08 kernel code
    dq 0x00CF92000000FFFF               ; 0x10 kernel data
    dq 0x00CFFA000000FFFF               ; 0x18 user code (0x1B)
    dq 0x00CFF2000000FFFF               ; 0x20 user data (0x23)
    dq 0x0000890068000067               ; 0x28 32-bit available TSS at 0x6800, limit 0x67
gdtr_full:
    dw 6*8 - 1
    dd gdt_full
idtr_full:
    dw 130*8 - 1
    dd 0x00005000

; Ring3 stub copied to PA 0x3C000 (VA 0x4C000, user page):
;   mov eax, 0x12345678
;   mov eax, [0x42000]     -> #PF P|U (cached supervisor entry, hit path)
;   mov [0x42000], eax     -> #PF P|W|U (cached supervisor entry, hit path)
;   mov eax, [0x47000]     -> #PF P|U (walker permission failure, not installed)
;   int 0x81
r3_stub:
    db 0xB8, 0x78, 0x56, 0x34, 0x12
    db 0xA1, 0x00, 0x20, 0x04, 0x00
    db 0xA3, 0x00, 0x20, 0x04, 0x00
    db 0xA1, 0x00, 0x70, 0x04, 0x00
    db 0xCD, 0x81
r3_stub_end:
