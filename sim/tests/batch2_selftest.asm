; batch2_selftest.asm -- directed self-test for ISA gap batch 2.
; Covers CPUID, XADD, CMPXCHG 8/16/32, CMPXCHG8B, legal LOCK forms on
; memory-destination RMW instructions, FS/GS MOV/PUSH/POP, LSS/LFS/LGS,
; INS/OUTS with REP/REPNE, DF and a32 addressing, and XLAT re-check.
; Flat 16-bit real mode loaded at physical 0x1000. EAX=0x600D0002 on
; success, EAX=0xBAD000nn on failure, then HLT. I/O device ports:
; 0x200.. data written by OUTS, 0x260.. preloaded for INS, 0x270.. preloaded.
; ASCII only.
[BITS 16]
[ORG 0x1000]

%macro fail 1
    mov eax, 0xBAD00000 + %1
    jmp near halt
%endmacro

%macro expect_eq 3
    cmp %1, %2
    je %%ok
    fail %3
%%ok:
%endmacro

; Check arithmetic flags (CF PF AF ZF SF OF) after an operation.
%macro expect_flags 2
    pushfd
    pop ecx
    and ecx, 0x000008D5
    expect_eq ecx, %1, %2
%endmacro

%macro set_flags 1
    push dword %1
    popfd
%endmacro

; Capture the six arithmetic flags into [saved_flags] for later checking.
%macro save_flags 0
    pushfd
    pop ebp
    and ebp, 0x000008D5
    mov [saved_flags], ebp
%endmacro

start:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov fs, ax
    mov gs, ax
    mov esp, 0x00009000

; =====================================================================
; 1. CPUID
; =====================================================================
    ; Leaf 0: max basic leaf = 1, vendor "Xianli32RTL ".
    mov eax, 0
    mov ebx, 0x11111111
    mov ecx, 0x22222222
    mov edx, 0x33333333
    set_flags 0x00000895
    cpuid
    mov ebp, ecx
    expect_flags 0x00000895, 10
    expect_eq eax, 0x00000001, 11
    expect_eq ebx, 0x6E616958, 12
    expect_eq edx, 0x3233696C, 13
    expect_eq ebp, 0x204C5452, 14

    ; Leaf 1: family/model/stepping 0x611, features EDX=CMOV|CX8 only.
    mov eax, 1
    mov ebx, 0x33333333
    mov ecx, 0x44444444
    mov edx, 0
    cpu_id_leaf1:
    cpuid
    expect_eq eax, 0x00000611, 15
    expect_eq ebx, 0x00000000, 16
    expect_eq ecx, 0x00000000, 17
    expect_eq edx, 0x00008100, 18

    ; Unsupported basic leaf 2 and extended leaves: defined fallback.
    mov eax, 2
    mov ebx, 0xAAAAAAAA
    mov ecx, 0xBBBBBBBB
    mov edx, 0xCCCCCCCC
    cpuid
    expect_eq eax, 0x00000611, 19
    expect_eq ebx, 0x00000000, 20
    expect_eq ecx, 0x00000000, 21
    expect_eq edx, 0x00008100, 22

    mov eax, 0x80000000
    mov ecx, 0x12345678
    cpuid
    expect_eq eax, 0x00000611, 23
    expect_eq ebx, 0x00000000, 24
    expect_eq ecx, 0x00000000, 25
    expect_eq edx, 0x00008100, 26

    mov eax, 0xFFFFFFFF
    cpuid
    expect_eq eax, 0x00000611, 27
    expect_eq edx, 0x00008100, 28

    ; Operand-size and REP prefixes are ignored by CPUID.
    mov eax, 0
    db 0x66, 0x0F, 0xA2
    expect_eq eax, 0x00000001, 29
    expect_eq ebx, 0x6E616958, 30
    mov eax, 0
    db 0xF3, 0x0F, 0xA2
    expect_eq eax, 0x00000001, 31
    expect_eq ecx, 0x204C5452, 32
    mov eax, 0
    db 0xF2, 0x0F, 0xA2
    expect_eq eax, 0x00000001, 33

; =====================================================================
; 2. XADD
; =====================================================================
    ; 8-bit register, signed overflow 0x7F + 1 = 0x80.
    mov al, 0x7F
    mov bl, 0x01
    xadd al, bl
    save_flags
    expect_eq dword [saved_flags], 0x00000890, 40
    expect_eq al, 0x80, 41
    expect_eq bl, 0x7F, 42

    ; 8-bit high-byte registers: AH=0x10, CH=0x20.
    mov ax, 0x1000
    mov cx, 0x2000
    xadd ah, ch
    expect_eq ax, 0x3000, 43
    expect_eq cx, 0x1000, 44

    ; 16-bit wrap: 0xFFFF + 1 = 0, CF=AF=ZF=PF=1.
    mov ax, 0xFFFF
    mov bx, 0x0001
    xadd ax, bx
    save_flags
    expect_eq dword [saved_flags], 0x00000055, 45
    expect_eq ax, 0x0000, 46
    expect_eq bx, 0xFFFF, 47

    ; 32-bit register: dest=sum, src=old dest, clean flags.
    mov eax, 0x12345678
    mov edx, 0x11111111
    xadd eax, edx
    save_flags
    expect_eq dword [saved_flags], 0x00000000, 48
    expect_eq eax, 0x23456789, 49
    expect_eq edx, 0x12345678, 50

    ; Same register: result is the sum (dest write wins).
    mov eax, 5
    xadd eax, eax
    expect_eq eax, 10, 51

    ; Memory dest 32-bit.
    mov dword [xadd_m32], 0x00000010
    mov eax, 0x00000100
    xadd dword [xadd_m32], eax
    save_flags
    expect_eq eax, 0x00000010, 52
    expect_eq dword [xadd_m32], 0x00000110, 53
    ; Flags were the ADD flags: 0x10 + 0x100 = 0x110. Low byte 0x10 has one
    ; set bit (PF=0), no carry, no nibble carry, result nonzero -> flags 0.
    expect_eq dword [saved_flags], 0x00000000, 54

    ; Memory dest 16-bit with LOCK.
    mov word [xadd_m16], 0xFFF0
    mov bx, 0x0020
    lock xadd word [xadd_m16], bx
    save_flags
    expect_eq bx, 0xFFF0, 55
    expect_eq word [xadd_m16], 0x0010, 56
    ; 0xFFF0 + 0x20 = 0x10 with carry out: CF=1 only (AF=0, PF odd -> 0).
    expect_eq dword [saved_flags], 0x00000001, 57

    ; Memory dest 8-bit with LOCK.
    mov byte [xadd_m8], 0xFE
    mov cl, 0x05
    lock xadd byte [xadd_m8], cl
    save_flags
    ; 0xFE + 5 = 0x03: CF=1, AF=1, PF=1 (0x03 has two bits).
    expect_eq dword [saved_flags], 0x00000015, 58
    expect_eq cl, 0xFE, 59
    expect_eq byte [xadd_m8], 0x03, 60

    ; 32-bit addressing (67) and SIB (scale 4) for memory dest.
    ; EA = (xadd_sib - 8) + 2*4 = xadd_sib.
    mov dword [xadd_sib], 0x00001000
    mov eax, xadd_sib - 8
    mov esi, 2
    mov ecx, 0x00000023
    lock xadd dword [eax + esi*4], ecx
    expect_eq ecx, 0x00001000, 61
    expect_eq dword [xadd_sib], 0x00001023, 62

; =====================================================================
; 3. CMPXCHG r/m, r (8/16/32, register and memory)
; =====================================================================
    ; 32-bit register equal.
    mov eax, 0x11111111
    mov ebx, 0x11111111
    mov ecx, 0x33333333
    cmpxchg ebx, ecx
    save_flags
    expect_eq dword [saved_flags], 0x00000044, 70
    expect_eq eax, 0x11111111, 71
    expect_eq ebx, 0x33333333, 72
    expect_eq ecx, 0x33333333, 73

    ; 32-bit register unequal: 5 - 0x12345678 = 0xEDCBA98D.
    ; CF=1, PF=1, AF=1, SF=1, ZF=0, OF=0.
    mov eax, 0x00000005
    mov ebx, 0x12345678
    mov ecx, 0xAAAA5555
    cmpxchg ebx, ecx
    save_flags
    expect_eq dword [saved_flags], 0x00000095, 74
    expect_eq eax, 0x12345678, 75
    expect_eq ebx, 0x12345678, 76
    expect_eq ecx, 0xAAAA5555, 77

    ; 8-bit register equal (AL=BL=0x5A, CL=0x33).
    mov eax, 0x0000005A
    mov ebx, 0x0000005A
    mov ecx, 0x00000033
    cmpxchg bl, cl
    save_flags
    expect_eq dword [saved_flags], 0x00000044, 78
    expect_eq bl, 0x33, 79
    expect_eq al, 0x5A, 80
    expect_eq cl, 0x33, 81

    ; 8-bit high-byte registers unequal: AL=0x10, BH=0x20, CH=0x77.
    ; 0x10 - 0x20 = 0xF0: CF=1, PF=1, AF=1, SF=1.
    mov eax, 0x00000010
    mov ebx, 0x00002000
    mov ecx, 0x00007700
    cmpxchg bh, ch
    save_flags
    ; 0x10 - 0x20 = 0xF0: CF=1, SF=1, PF=1 (0xF0 has four bits), AF=0 (no
    ; borrow from bit 4; the borrow comes from bit 5), OF=0.
    ; saved_flags masks with 0x8D5, so the fixed bit1 is not included: 0x85.
    expect_eq dword [saved_flags], 0x00000085, 82
    expect_eq ebx, 0x00002000, 83
    expect_eq eax, 0x00000020, 84
    expect_eq ecx, 0x00007700, 85

    ; 8-bit high-byte registers equal: BH=CH=0x77 -> BH=CH, CH stays.
    mov eax, 0x00000077
    mov ebx, 0x00007700
    mov ecx, 0x00001200
    cmpxchg bh, ch
    save_flags
    expect_eq dword [saved_flags], 0x00000044, 86
    expect_eq ebx, 0x00001200, 87
    expect_eq eax, 0x00000077, 88

    ; 16-bit unequal: 0x8000 - 1 = 0x7FFF: OF=1, AF=1, PF=1.
    mov eax, 0x00008000
    mov ebx, 0xFFFF0000
    mov ecx, 0x00000001
    mov edx, 0x00007777
    cmpxchg cx, dx
    save_flags
    expect_eq dword [saved_flags], 0x00000814, 89
    expect_eq cx, 0x0001, 90
    expect_eq ax, 0x0001, 91
    expect_eq dx, 0x7777, 92

    ; Memory 32-bit unequal: destination and source untouched, accumulator
    ; loaded only after the read. 1 - 0xDEADBEEF = 0x21524112:
    ; CF=1, PF=1(0x12), AF=1, others 0.
    mov dword [cmpx_m32], 0xDEADBEEF
    mov eax, 0x00000001
    mov ecx, 0x0000CAFE
    cmpxchg dword [cmpx_m32], ecx
    save_flags
    expect_eq dword [saved_flags], 0x00000015, 93
    expect_eq eax, 0xDEADBEEF, 94
    expect_eq ecx, 0x0000CAFE, 95
    expect_eq dword [cmpx_m32], 0xDEADBEEF, 96

    ; Memory 32-bit equal with LOCK: mem = ECX, EAX unchanged, ZF=1.
    mov dword [cmpx_m32b], 0x11223344
    mov eax, 0x11223344
    mov ecx, 0xAABBCCDD
    lock cmpxchg dword [cmpx_m32b], ecx
    save_flags
    expect_eq dword [saved_flags], 0x00000044, 97
    expect_eq eax, 0x11223344, 98
    expect_eq ecx, 0xAABBCCDD, 99
    expect_eq dword [cmpx_m32b], 0xAABBCCDD, 100

    ; Memory 16-bit equal with LOCK.
    mov word [cmpx_m16], 0x1234
    mov ax, 0x1234
    mov cx, 0xBEEF
    lock cmpxchg word [cmpx_m16], cx
    save_flags
    expect_eq dword [saved_flags], 0x00000044, 101
    expect_eq ax, 0x1234, 102
    expect_eq cx, 0xBEEF, 103
    expect_eq word [cmpx_m16], 0xBEEF, 104

    ; Memory 16-bit unequal with LOCK: sentinel untouched, AX=dest.
    mov word [cmpx_m16b], 0x8001
    mov ax, 0x0002
    mov cx, 0x5555
    lock cmpxchg word [cmpx_m16b], cx
    expect_eq ax, 0x8001, 105
    expect_eq cx, 0x5555, 106
    expect_eq word [cmpx_m16b], 0x8001, 107

    ; Memory 8-bit unequal with LOCK: sentinel untouched, AL=dest.
    mov byte [cmpx_m8], 0x77
    mov al, 0x01
    mov cl, 0x99
    lock cmpxchg byte [cmpx_m8], cl
    expect_eq al, 0x77, 108
    expect_eq cl, 0x99, 109
    expect_eq byte [cmpx_m8], 0x77, 110

    ; Memory 8-bit equal with LOCK.
    mov byte [cmpx_m8b], 0x42
    mov al, 0x42
    mov cl, 0x24
    lock cmpxchg byte [cmpx_m8b], cl
    expect_eq al, 0x42, 111
    expect_eq byte [cmpx_m8b], 0x24, 112

; =====================================================================
; 4. CMPXCHG8B m64
; =====================================================================
    ; Equal: EDX:EAX = 0x00000002_00000001, ECX:EBX=BBBBBBBB_AAAAAAAA.
    mov dword [cmpx8_m], 0x00000001
    mov dword [cmpx8_m + 4], 0x00000002
    mov eax, 0x00000001
    mov edx, 0x00000002
    mov ebx, 0xAAAAAAAA
    mov ecx, 0xBBBBBBBB
    set_flags 0x00000895
    lock cmpxchg8b [cmpx8_m]
    save_flags
    expect_eq dword [saved_flags], 0x000008D5, 120
    expect_eq eax, 0x00000001, 121
    expect_eq edx, 0x00000002, 122
    expect_eq ebx, 0xAAAAAAAA, 123
    expect_eq ecx, 0xBBBBBBBB, 124
    expect_eq dword [cmpx8_m], 0xAAAAAAAA, 125
    expect_eq dword [cmpx8_m + 4], 0xBBBBBBBB, 126

    ; Unequal: memory unchanged, EDX:EAX loaded, ZF cleared, others kept.
    mov dword [cmpx8_n], 0x55667788
    mov dword [cmpx8_n + 4], 0x11223344
    mov eax, 0x00000001
    mov edx, 0x00000002
    mov ebx, 0x33333333
    mov ecx, 0x44444444
    set_flags 0x00000895
    lock cmpxchg8b [cmpx8_n]
    save_flags
    expect_eq dword [saved_flags], 0x00000895, 127
    expect_eq eax, 0x55667788, 128
    expect_eq edx, 0x11223344, 129
    expect_eq ebx, 0x33333333, 130
    expect_eq ecx, 0x44444444, 131
    expect_eq dword [cmpx8_n], 0x55667788, 132
    expect_eq dword [cmpx8_n + 4], 0x11223344, 133

    ; 32-bit addressing (67) and non-zero base.
    mov eax, cmpx8_b
    mov ebx, 0x01020304
    mov ecx, 0x05060708
    mov edx, 0x05060708
    mov ebp, 0x01020304
    push eax
    ; Compare EDX:EAX = 0x05060708:01020304 with m64.
    xchg eax, ebp           ; EAX=0x01020304, EBP=ptr
    lock cmpxchg8b [ebp]
    save_flags
    pop ebp
    ; Equal: ZF=1 while all other flags keep their previous values (PF=1
    ; here), and saved_flags masks with 0x8D5 -> 0x44.
    expect_eq dword [saved_flags], 0x00000044, 134
    expect_eq eax, 0x01020304, 135
    expect_eq edx, 0x05060708, 136
    expect_eq dword [cmpx8_b], 0x01020304, 137
    expect_eq dword [cmpx8_b + 4], 0x05060708, 138

; =====================================================================
; 5. LOCK legal memory-destination ALU / XCHG / register-source BTS forms
; =====================================================================
    mov dword [alu_m], 0x00000010
    mov eax, 0x00000005
    lock add dword [alu_m], eax
    expect_eq dword [alu_m], 0x00000015, 150

    mov byte [alu_b], 0x7F
    mov dl, 0x01
    lock add byte [alu_b], dl
    save_flags
    expect_eq dword [saved_flags], 0x00000890, 151
    expect_eq byte [alu_b], 0x80, 152

    mov word [alu_w], 0x00FF
    lock inc word [alu_w]
    expect_eq word [alu_w], 0x0100, 153

    mov byte [alu_b2], 0x05
    mov dl, 0x03
    lock sub byte [alu_b2], dl
    expect_eq byte [alu_b2], 0x02, 154

    mov dword [alu_m], 0x00000015
    mov ecx, 0x12345678
    lock xchg dword [alu_m], ecx
    expect_eq dword [alu_m], 0x12345678, 155
    expect_eq ecx, 0x00000015, 156

    ; LOCK BTS r/m32,r32 (register bit offset) is lockable; the imm8 form
    ; is #UD and is covered by the negative test.
    mov dword [bt_m], 0
    mov eax, 0x00000005
    lock bts dword [bt_m], eax
    jc .bts_bad
    expect_eq dword [bt_m], 0x00000020, 157
    jmp short .bts_done
.bts_bad:
    fail 158
.bts_done:

    mov dword [alu_m], 0x12345670
    lock or dword [alu_m], 0x0000000F
    expect_eq dword [alu_m], 0x1234567F, 159

    mov dword [alu_m], 0x00000003
    lock neg dword [alu_m]
    expect_eq dword [alu_m], 0xFFFFFFFD, 160
    mov dword [alu_m], 0xFFFFFFF0
    lock not dword [alu_m]
    expect_eq dword [alu_m], 0x0000000F, 161
    mov dword [alu_m], 0x000000FF
    lock xor dword [alu_m], 0x0000000F
    expect_eq dword [alu_m], 0x000000F0, 162
    mov word [alu_w], 0x0005
    lock dec word [alu_w]
    expect_eq word [alu_w], 0x0004, 163

; =====================================================================
; 6. FS/GS: MOV, PUSH/POP 16/32
; =====================================================================
    mov ax, 0x1234
    mov fs, ax
    mov bx, fs
    expect_eq bx, 0x1234, 170
    mov gs, ax
    mov cx, gs
    expect_eq cx, 0x1234, 171

    mov eax, 0x5678
    mov fs, ax
    mov edi, fs
    expect_eq edi, 0x00005678, 172
    mov edx, 0x9ABC
    mov gs, dx
    mov esi, gs
    expect_eq esi, 0x00009ABC, 173

    ; MOV r/m16,Sreg and MOV r/m32,Sreg to memory.
    mov word [seg_slot], 0
    mov word [seg_slot], fs
    expect_eq word [seg_slot], 0x5678, 174
    o32 mov [seg_slot32], fs
    expect_eq dword [seg_slot32], 0x00005678, 175
    o32 mov [seg_slot32], gs
    expect_eq dword [seg_slot32], 0x00009ABC, 176

    ; MOV Sreg,r/m16 from memory.
    mov word [seg_src], 0x4321
    mov fs, word [seg_src]
    mov bx, fs
    expect_eq bx, 0x4321, 177
    mov gs, word [seg_src]
    mov cx, gs
    expect_eq cx, 0x4321, 178

    ; push fs (16-bit) / pop bx.
    mov ax, 0x1234
    mov fs, ax
    mov sp, 0x8FFE
    push fs
    mov si, sp
    expect_eq si, 0x8FFC, 179
    expect_eq word [0x8FFC], 0x1234, 180
    pop bx
    expect_eq bx, 0x1234, 181
    expect_eq sp, 0x8FFE, 182

    ; o32 push fs pushes 4 bytes, selector zero-extended.
    mov sp, 0x8FFC
    o32 push fs
    mov si, sp
    expect_eq si, 0x8FF8, 183
    expect_eq dword [0x8FF8], 0x00001234, 184
    o32 pop gs
    expect_eq sp, 0x8FFC, 185
    mov ax, gs
    expect_eq ax, 0x1234, 186

    ; push gs / pop gs round trip, 16-bit and 32-bit.
    mov ax, 0x2468
    mov gs, ax
    mov sp, 0x8FFE
    push gs
    mov word [seg_slot], 0
    pop word [seg_slot]
    expect_eq word [seg_slot], 0x2468, 187
    expect_eq sp, 0x8FFE, 188

    mov ax, 0x1357
    mov gs, ax
    mov sp, 0x8FFC
    o32 push gs
    expect_eq dword [0x8FF8], 0x00001357, 189
    o32 pop fs
    mov ax, fs
    expect_eq ax, 0x1357, 190
    expect_eq sp, 0x8FFC, 191

    ; Real-mode FS base check: FS=0x1234 -> physical 0x12340.
    mov eax, 0x00012340
    mov byte [eax], 0x5A
    mov ax, 0x1234
    mov fs, ax
    mov al, [fs:0x0000]
    expect_eq al, 0x5A, 192
    xor ax, ax
    mov fs, ax
    mov gs, ax
    mov esp, 0x00009000

; =====================================================================
; 7. LSS / LFS / LGS
; =====================================================================
    ; LFS r32, m16:32 (16-bit addressing).
    mov ax, 0x1234
    mov fs, ax
    mov eax, 0x00012340
    mov byte [eax], 0x6B
    lfs eax, [farrec32]
    expect_eq eax, 0x0000BEEF, 200
    mov bx, fs
    expect_eq bx, 0x1234, 201
    mov al, [fs:0]
    expect_eq al, 0x6B, 202

    ; LGS r16, m16:16.
    lgs bx, [farrec16]
    expect_eq bx, 0x0000BEEF, 203
    mov ax, gs
    expect_eq ax, 0x2345, 204
    mov eax, 0x00023450
    mov byte [eax], 0x7E
    mov al, [gs:0]
    expect_eq al, 0x7E, 205

    ; LFS r32 via 32-bit base addressing (67).
    mov eax, farrec32
    lfs edi, [eax]
    expect_eq edi, 0x0000BEEF, 206
    mov ax, fs
    expect_eq ax, 0x1234, 207

    ; LGS r32 with 16-bit operand operand? use LGS edi, m16:32.
    lgs edi, [farrec32]
    expect_eq edi, 0x0000BEEF, 208
    mov ax, gs
    expect_eq ax, 0x1234, 209

    ; LSS r16, m16:16: changes SP and SS together.
    lss sp, [farrec16]
    expect_eq sp, 0xBEEF, 210
    mov ax, ss
    expect_eq ax, 0x2345, 211

    ; LSS r32, m16:32 with selector 0x0000 -> SS=0 (real-mode load), EBX=0x8000.
    ; (LSS with destination ESP/SP is #UD in 32-bit operand size and is
    ; covered by the negative test instead.)
    lss ebx, [farrec_sp32]
    expect_eq ebx, 0x00008000, 212
    mov ax, ss
    expect_eq ax, 0x0000, 213
    mov esp, 0x00009000

    ; LSS r32 via 32-bit base addressing (67).
    mov eax, farrec_sp32
    lss edx, [eax]
    expect_eq edx, 0x00008000, 214
    mov ax, ss
    expect_eq ax, 0x0000, 215
    mov esp, 0x00009000

    ; Restore FS/GS to flat real-mode zero bases.
    xor ax, ax
    mov fs, ax
    mov gs, ax

; =====================================================================
; 8. XLAT re-check (uses EBX table, AL index)
; =====================================================================
    mov ebx, xlat_tab
    mov al, 3
    xlat
    expect_eq al, 0x5E, 220

; =====================================================================
; 9. INS / OUTS (6C-6F) with REP, sizes, DF, zero count, a32
; =====================================================================
    ; (a) rep outsb: 8 bytes to port 0x200.
    mov dx, 0x0200
    mov si, outs_src
    mov cx, 8
    cld
    rep outsb
    expect_eq si, outs_src + 8, 230
    expect_eq cx, 0, 231

    ; (b) rep insb: 8 bytes from streaming port 0x280, which returns
    ; 0x90..0x97 on consecutive byte reads. INS/OUTS use the fixed port DX;
    ; the port number is never incremented by the instruction.
    mov dx, 0x0280
    mov di, ins_dst
    mov cx, 8
    rep insb
    expect_eq di, ins_dst + 8, 232
    expect_eq cx, 0, 233
    expect_eq dword [ins_dst], 0x93929190, 234
    expect_eq dword [ins_dst + 4], 0x97969594, 235

    ; (c) 16-bit outsb/insw without REP.
    mov dx, 0x0210
    mov si, outs_src + 2
    outsw
    expect_eq si, outs_src + 4, 236
    mov dx, 0x0262
    mov di, ins_dst16
    insw
    expect_eq di, ins_dst16 + 2, 237
    expect_eq word [ins_dst16], 0x9392, 238

    ; (d) 32-bit outsd/insd without REP.
    mov dx, 0x0220
    mov si, outs_src + 4
    outsd
    expect_eq si, outs_src + 8, 239
    mov dx, 0x0264
    mov di, ins_dst32
    insd
    expect_eq di, ins_dst32 + 4, 240
    expect_eq dword [ins_dst32], 0x97969594, 241

    ; (e) REP with CX=0 performs no iterations and no I/O.
    mov dx, 0x0270
    mov di, zero_dst
    xor cx, cx
    rep insb
    expect_eq di, zero_dst, 242
    expect_eq cx, 0, 243
    expect_eq byte [zero_dst], 0x55, 244
    ; Plain IN still reads the device: io[0x270]=0xA1.
    in al, dx
    expect_eq al, 0xA1, 245
    ; And CX=0 REPNE INS also performs nothing.
    mov di, zero_dst
    repne insb
    expect_eq di, zero_dst, 246
    expect_eq byte [zero_dst], 0x55, 247

    ; (f) DF=1: rep outsb copies backwards, SI decrements by 4.
    std
    mov dx, 0x0230
    mov si, outs_src + 3
    mov cx, 4
    rep outsb
    cld
    expect_eq si, outs_src - 1, 248
    expect_eq cx, 0, 249

    ; (f2) DF=1: rep insb writes backwards (stream restarts at 0x90).
    std
    mov dx, 0x0280
    mov di, rev_dst + 3
    mov cx, 4
    rep insb
    cld
    expect_eq di, rev_dst - 1, 250
    ; Memory bytes low->high: 93 92 91 90.
    expect_eq dword [rev_dst], 0x90919293, 251

    ; (g) REPNE OUTS behaves like REP OUTS.
    mov dx, 0x0240
    mov si, outs_src
    mov cx, 2
    repne outsb
    expect_eq si, outs_src + 2, 252
    expect_eq cx, 0, 253

    ; (h) 32-bit address size (67) and ECX/ESI/EDI with 32-bit data.
    mov dx, 0x0242
    mov esi, outs_src + 4
    mov ecx, 2
    a32 rep outsb
    expect_eq esi, outs_src + 6, 254
    expect_eq ecx, 0, 255
    mov dx, 0x0260
    mov edi, a32_dst
    mov ecx, 3
    a32 rep insb
    expect_eq edi, a32_dst + 3, 256
    expect_eq ecx, 0, 257
    ; Static byte port 0x260 returns 0x90 on every read.
    expect_eq dword [a32_dst], 0x00909090, 258

    ; (i) 32-bit addressing with 32-bit data: a32 o32 rep outsd writes
    ; 8 bytes from outs_src+? using ESI and ECX.
    mov dx, 0x0250
    mov esi, outs_src
    mov ecx, 2
    a32 o32 rep outsd
    expect_eq esi, outs_src + 8, 259
    expect_eq ecx, 0, 260

    ; Restore DX and finish.
    mov dx, 0x0200
    mov eax, 0x600D0002
halt:
    cli
    hlt

; ---- data ----
align 4
xadd_m32:   dd 0
saved_flags: dd 0
xadd_m16:   dw 0
xadd_m8:    db 0
            db 0
xadd_sib:   dd 0
            times 12 db 0
cmpx_m32:   dd 0
cmpx_m32b:  dd 0
cmpx_m16:   dw 0
cmpx_m16b:  dw 0
cmpx_m8:    db 0
cmpx_m8b:   db 0
            align 4
cmpx8_m:    dq 0
cmpx8_n:    dq 0
cmpx8_b:    dq 0x0506070801020304
alu_m:      dd 0
alu_b:      db 0
alu_b2:     db 0
alu_w:      dw 0
bt_m:       dd 0
shld_m:     dd 0
seg_slot:   dw 0
seg_slot32: dd 0
seg_src:    dw 0
farrec32:   dd 0x0000BEEF
            dw 0x1234
farrec16:   dw 0xBEEF
            dw 0x2345
farrec_sp32: dd 0x00008000
            dw 0x0000
outs_src:   db 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88
xlat_tab:   db 0x10, 0x20, 0x30, 0x5E, 0x50, 0x60, 0x70, 0x80
ins_dst:    times 8 db 0
ins_dst16:  times 4 db 0
ins_dst32:  times 4 db 0
rev_dst:    times 4 db 0
a32_dst:    times 4 db 0
zero_dst:   db 0x55
            times 3 db 0
