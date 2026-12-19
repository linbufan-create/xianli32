; batch4b_s1_enter.asm -- S1 directed regression for D1:
; ENTER with high nesting level (L=31 and L=16) on a non-4-byte-aligned ESP.
; Under paging-off identity mode and paging-on identity mode. Each push is a
; dword at ESP%4 != 0, so u_mem issues four byte writes (32*4 = 128 buffer
; entries for L=31, the architectural maximum). No exception is allowed;
; EBP/ESP, the LEAVE restore, the full pushed frame (copied to OBS) and the
; final RAM are all checked against the architectural ENTER layout.
;
; Output record per run (base OUT, stride 0xA0):
;   +0x00 EBP after ENTER          +0x04 ESP after ENTER
;   +0x08 EBP after LEAVE          +0x0C ESP after LEAVE
;   +0x10..+0x8C L+1 pushed dwords, bottom (lowest address) to top
;   +0x90 CR0 observed before ENTER
[BITS 16]
[ORG 0x1000]
%include "batch4b_s1_common.inc"

%define OBS_ENTER   0x000A0000
%define OUT_PG0_L31 0x000A0000
%define OUT_PG0_L16 0x000A00A0
%define OUT_PG1_L31 0x000A0140
%define OUT_PG1_L16 0x000A01E0
%define CHAIN31_EBP 0x00070080
%define CHAIN16_EBP 0x00071040

; Emit the snapshot copy in program order so the assembler state is simple.
%macro ENTER_RUN 5
    mov esp, %3
    mov ebp, %4
    mov eax, cr0
    mov [%5 + 0x90], eax
    enter %2, %1
    mov [%5 + 0x00], ebp
    mov [%5 + 0x04], esp
    mov esi, %3 - 4*(%1 + 1)
    mov edi, %5 + 0x10
    mov ecx, %1 + 1
%%snap:
    mov eax, [esi]
    mov [edi], eax
    add esi, 4
    add edi, 4
    dec ecx
    jnz %%snap
    leave
    mov [%5 + 0x08], ebp
    mov [%5 + 0x0C], esp
%endmacro

S1_BOOT

    ; Clear the generic OBS area (first write to OBS_MARKER records 0) and
    ; the enter-specific output area.
    mov edi, 0x0000B000
    xor eax, eax
    mov ecx, 0x100
    rep stosd
    mov edi, OBS_ENTER
    xor eax, eax
    mov ecx, 0x100
    rep stosd
    MARK 0x00

    ; Identity page tables: PD_A[0] -> PT0, PT0 maps linear 0..1MiB to
    ; the same physical frames, supervisor RW present.
    ZERO_PAGE PD_A
    ZERO_PAGE PT0
    mov dword [PD_A], 0x00021003
    mov edi, PT0
    mov eax, 0x00000003
    mov ecx, 256
basic_pt0_fill:
    mov [edi], eax
    add eax, 0x1000
    add edi, 4
    dec ecx
    jnz basic_pt0_fill

    ; Prefill old frame chains: [Eold - 4*i] = base + i for i = 1..31.
    mov edi, CHAIN31_EBP
    mov eax, 0xC0000001
    mov ecx, 31
chain31_fill:
    sub edi, 4
    mov [edi], eax
    inc eax
    dec ecx
    jnz chain31_fill
    mov edi, CHAIN16_EBP
    mov eax, 0xD0000001
    mov ecx, 16
chain16_fill:
    sub edi, 4
    mov [edi], eax
    inc eax
    dec ecx
    jnz chain16_fill

    ; ---------------- paging off (CR0 = 0x60000011) ----------------
    ; L=31, AllocSize=0x20, ESP%4=1, 32 dword pushes = 128 byte writes.
    ENTER_RUN 31, 0x20, 0x0005F001, CHAIN31_EBP, OUT_PG0_L31
    ; L=16, AllocSize=0x10, ESP%4=3, 17 dword pushes = 68 byte writes.
    ENTER_RUN 16, 0x10, 0x0006E003, CHAIN16_EBP, OUT_PG0_L16
    MARK 0x01

    ; ---------------- paging on (CR0 = 0xE0000011) ----------------
    mov eax, PD_A
    mov cr3, eax
    mov eax, cr0
    or eax, PG_BIT
    mov cr0, eax
    MARK 0x10

    ; L=31, AllocSize=0x20, ESP%4=2, 128 byte writes through the walker.
    ENTER_RUN 31, 0x20, 0x0006F002, CHAIN31_EBP, OUT_PG1_L31
    ; L=16, AllocSize=0x10, ESP%4=1, 68 byte writes through the walker.
    ENTER_RUN 16, 0x10, 0x0005E001, CHAIN16_EBP, OUT_PG1_L16
    MARK 0x02

    mov dword [OBS_SIG], 0x5A5A1234
    MARK 0xEE
    cli
    hlt
    jmp $

S1_EXC_HANDLERS
S1_DATA_SECTION
