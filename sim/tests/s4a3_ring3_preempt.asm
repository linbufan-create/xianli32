; s4a3_ring3_preempt.asm -- S4a3 directed test: real SoC PIT ch0 -> 8259
; master IRQ0 (vector 0x20) asynchronously preempts CPL3 user code with IF=1.
; The user loop preserves EFLAGS and all GPR markers at every instruction
; boundary, so each hardware interrupt frame can be checked exactly. The ring0
; handler records and validates every frame, sends EOI, prints an external
; UART progress line, and IRETDs back to CPL3. After TARGET_TICKS deliveries
; the handler masks IRQ0 and sets a shared done flag; the user loop observes
; it, records its live state and returns to the kernel via INT 0x80, which
; prints the final success line and parks with signature 0x53344133.
;
; Build: nasm -f bin -o s4a3_ring3_preempt.bin s4a3_ring3_preempt.asm
; ASCII only.
[BITS 16]
[ORG 0x0000]

%define USER_ESP      0x00030000
%define KERNEL_TOP    0x0003F000
%define KERNEL_ENTRY  (KERNEL_TOP - 20)
%define TSS_BASE      0x0000A000
%define GDT_BASE      0x0000C000
%define IDT_BASE      0x0000D000
%define PIC_M_CMD     0x20
%define PIC_M_DATA    0x21
%define PIT_BASE      0x40
%define UART_BASE     0x3F8
; PIT ch0 mode 2 count 0x1800 => IRQ0 period 0x1800 * PIT_TICK_DIV(4) = 24576 clocks.
; The period exceeds the timer handler including its UART progress line, so a
; tick never overruns the handler and user code gets a real window each return.
%define PIT_COUNT     0x1800
%define TARGET_TICKS  5
%define MAX_TICKS     8
%define USER_EFL      0x00000A96
%define SIG_OK        0x53344133
%define BOOT_MARKER   0x1234ABCD
%define DONE_MARKER   0x5A5A1234

; ---------------------------------------------------------------------------
; Observed RAM variables (flat physical addresses, clear of code and tables)
; ---------------------------------------------------------------------------
%define V_TICK_COUNT          0x4000
%define V_FAIL_CODE           0x4004
%define V_DONE_FLAG           0x4008
%define V_EOI_COUNT           0x400C
%define V_COMPLETE            0x4010
%define V_FINAL_SIG           0x4014
%define V_INT80_COUNT         0x4018
%define V_INT80_USER_EAX      0x401C
%define V_USER_EFL            0x4020
%define V_USER_PROGRESS_FINAL 0x4024
%define V_USER_FINAL_EAX      0x4028
%define V_USER_FINAL_ECX      0x402C
%define V_USER_FINAL_EDX      0x4030
%define V_USER_FINAL_EBX      0x4034
%define V_USER_FINAL_EBP      0x4038
%define V_USER_FINAL_ESI      0x403C
%define V_USER_FINAL_EDI      0x4040
%define V_USER_FINAL_ESP      0x4044
%define V_USER_EFL_FINAL      0x4048
%define V_USER_POST_MARKER    0x404C
%define V_USER_ENTERED        0x4050
%define V_UART_DONE           0x4054
%define V_PROGRESS            0x4058
%define V_INT80_ENTRY_ESP     0x405C
%define V_INT80_FRAME_EIP     0x4060
%define V_INT80_FRAME_CS      0x4064
%define V_INT80_FRAME_EFL     0x4068
%define V_INT80_FRAME_UESP    0x406C
%define V_INT80_FRAME_USS     0x4070
%define V_INT80_SAVED_EAX     0x4074
%define V_INT80_SAVED_ECX     0x4078
%define V_INT80_SAVED_EDX     0x407C
%define V_INT80_SAVED_EBX     0x4080
%define V_INT80_SAVED_EBP     0x4084
%define V_INT80_SAVED_ESI     0x4088
%define V_INT80_SAVED_EDI     0x408C
%define V_INT80_SAVED_ESP     0x4090
%define V_FINAL_IRQ_MASK      0x4094
%define V_INT80_EXPECT_EIP    0x4098
%define V_LIVE_EFL_SAVE       0x409C

; Boundary table: 5 dwords, user instruction addresses where a timer IRQ may
; legitimately be accepted (every instruction boundary of the user loop).
%define V_BOUND_TAB   0x4100
%define BOUND_COUNT   5

; Per-delivery frame records, stride 0x80, MAX_TICKS entries.
%define TICK_BASE     0x4200
%define TICK_STRIDE   0x80

; ---------------------------------------------------------------------------
; Real-mode entry at 0x1000 (SoC reset stub far-jumps to 0000:1000).
; ---------------------------------------------------------------------------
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
; Ring0 protected-mode kernel setup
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
    cld

    ; Zero the TSS, install ESP0/SS0, load TR=0x38.
    mov edi, TSS_BASE
    xor eax, eax
    mov ecx, 0x68 / 4
    rep stosd
    mov dword [TSS_BASE + 4], KERNEL_TOP
    mov dword [TSS_BASE + 8], 0x10
    mov ax, 0x38
    ltr ax

    ; Initialize observed bookkeeping.
    mov dword [V_TICK_COUNT], 0
    mov dword [V_FAIL_CODE], 0
    mov dword [V_DONE_FLAG], 0
    mov dword [V_EOI_COUNT], 0
    mov dword [V_COMPLETE], 0
    mov dword [V_FINAL_SIG], 0
    mov dword [V_INT80_COUNT], 0
    mov dword [V_INT80_USER_EAX], 0
    mov dword [V_USER_EFL], 0
    mov dword [V_USER_PROGRESS_FINAL], 0
    mov dword [V_USER_FINAL_EAX], 0
    mov dword [V_USER_FINAL_ECX], 0
    mov dword [V_USER_FINAL_EDX], 0
    mov dword [V_USER_FINAL_EBX], 0
    mov dword [V_USER_FINAL_EBP], 0
    mov dword [V_USER_FINAL_ESI], 0
    mov dword [V_USER_FINAL_EDI], 0
    mov dword [V_USER_FINAL_ESP], 0
    mov dword [V_USER_EFL_FINAL], 0
    mov dword [V_USER_POST_MARKER], 0
    mov dword [V_USER_ENTERED], 0
    mov dword [V_UART_DONE], 0
    mov dword [V_PROGRESS], 0
    mov dword [V_FINAL_IRQ_MASK], 0
    mov dword [V_INT80_EXPECT_EIP], user_after_int80

    ; ---- 16550 COM1: divisor 1, 8N1, FIFO on ----
    mov dx, UART_BASE + 1
    xor al, al
    out dx, al
    mov dx, UART_BASE + 3
    mov al, 0x80
    out dx, al
    mov dx, UART_BASE + 0
    mov al, 0x01
    out dx, al
    mov dx, UART_BASE + 1
    xor al, al
    out dx, al
    mov dx, UART_BASE + 3
    mov al, 0x03
    out dx, al
    mov dx, UART_BASE + 2
    mov al, 0x07
    out dx, al
    mov dx, UART_BASE + 4
    mov al, 0x03
    out dx, al

    ; ---- PIT channel 0 first: mode 2, lobyte/hibyte, binary, count 0x1800 ----
    mov dx, PIT_BASE + 3
    mov al, 0x34
    out dx, al
    mov dx, PIT_BASE + 0
    mov al, PIT_COUNT & 0xFF
    out dx, al
    mov al, (PIT_COUNT >> 8) & 0xFF
    out dx, al

    ; ---- master 8259A: ICW1-4, vector base 0x20, slave on IR2, only IR0 ----
    mov dx, PIC_M_CMD
    mov al, 0x11
    out dx, al
    mov dx, PIC_M_CMD + 1
    mov al, 0x20
    out dx, al
    mov al, 0x04
    out dx, al
    mov al, 0x01
    out dx, al
    mov al, 0xFE
    out dx, al

    ; ---- slave 8259A: vectors 0x28..0x2F, every input masked ----
    mov dx, 0xA0
    mov al, 0x11
    out dx, al
    mov dx, 0xA1
    mov al, 0x28
    out dx, al
    mov al, 0x02
    out dx, al
    mov al, 0x01
    out dx, al
    mov al, 0xFF
    out dx, al

    ; Enter ring3 CPL3 with IF=1, IOPL=0, bit1=1 (EFLAGS=0x00000202).
    push dword 0x23
    push dword USER_ESP
    push dword 0x00000202
    push dword 0x1B
    push dword user_start
    iretd

; ---------------------------------------------------------------------------
; ring3 user code (CPL3, IF=1, IOPL=0; no privileged instruction here)
; ---------------------------------------------------------------------------
user_start:
    mov ax, 0x23
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax

    ; Establish deterministic user EFLAGS: SF,OF,AF,PF,IF,bit1 set; CF,ZF,DF,TF clear.
    push dword USER_EFL
    popfd
    pushfd
    pop eax
    mov [V_USER_EFL], eax

    ; Distinct GPR markers; MOV/LEA/JECXZ/JMP below never alter EFLAGS.
    mov ebx, 0x22222222
    mov ecx, 0
    mov edx, 0x44444444
    mov esi, 0x55555555
    mov edi, 0x66666666
    mov ebp, 0x77777777
    mov eax, 0
    mov dword [V_PROGRESS], 0
    mov dword [V_USER_ENTERED], BOOT_MARKER

user_loop_top:
    mov ecx, [V_DONE_FLAG]
user_jecxz:
    jecxz user_body
    jmp user_done
user_body:
    lea eax, [eax + 1]
user_store:
    mov [V_PROGRESS], eax
user_back:
    jmp user_loop_top

; Reached only after handler masks IRQ0 and sets V_DONE_FLAG=1.
user_done:
    mov dword [V_USER_POST_MARKER], DONE_MARKER
    mov [V_USER_PROGRESS_FINAL], eax
    mov [V_USER_FINAL_EAX], eax
    mov [V_USER_FINAL_ECX], ecx
    mov [V_USER_FINAL_EDX], edx
    mov [V_USER_FINAL_EBX], ebx
    mov [V_USER_FINAL_EBP], ebp
    mov [V_USER_FINAL_ESI], esi
    mov [V_USER_FINAL_EDI], edi
    mov [V_USER_FINAL_ESP], esp
    pushfd
    pop edx
    mov [V_USER_EFL_FINAL], edx
    mov eax, 0x80
    int 0x80
user_after_int80:
    jmp near user_after_int80

; ---------------------------------------------------------------------------
; Timer ISR, vector 0x20 (master 8259 IRQ0 <- PIT channel 0).
; Hardware frame on ring0 stack: [esp+0]=EIP,+4=CS,+8=EFLAGS,+12=oldESP,+16=oldSS.
; After pushad (and EBP=ESP): [ebp+0]=EDI,+4=ESI,+8=EBP,+12=pushadESP,+16=EBX,
; +20=EDX,+24=ECX,+28=EAX,+32=EIP,+36=CS,+40=EFLAGS,+44=oldESP,+48=oldSS.
; ---------------------------------------------------------------------------
timer_isr:
    pushad
    mov ebp, esp
    pushfd
    pop eax
    mov [V_LIVE_EFL_SAVE], eax

    mov ecx, [V_TICK_COUNT]
    cmp ecx, MAX_TICKS
    jb .idx_ok
    mov dword [V_FAIL_CODE], 0xA301
    jmp .park
.idx_ok:
    mov eax, ecx
    shl eax, 7
    lea edi, [eax + TICK_BASE]

    ; Live handler CS/SS and entry interrupt-gate EFLAGS.
    xor eax, eax
    mov ax, cs
    mov [edi + 0x38], eax
    xor eax, eax
    mov ax, ss
    mov [edi + 0x3C], eax
    mov eax, [V_LIVE_EFL_SAVE]
    mov [edi + 0x40], eax

    ; Handler entry ESP (before pushad) = EBP + 32.
    mov eax, ebp
    add eax, 32
    mov [edi + 0x34], eax

    ; Record the 13-dword stack snapshot [ebp+0..0x30] read-only.
    mov eax, [ebp + 0x00]
    mov [edi + 0x2C], eax
    mov eax, [ebp + 0x04]
    mov [edi + 0x28], eax
    mov eax, [ebp + 0x08]
    mov [edi + 0x24], eax
    mov eax, [ebp + 0x0C]
    mov [edi + 0x30], eax
    mov eax, [ebp + 0x10]
    mov [edi + 0x20], eax
    mov eax, [ebp + 0x14]
    mov [edi + 0x1C], eax
    mov eax, [ebp + 0x18]
    mov [edi + 0x18], eax
    mov eax, [ebp + 0x1C]
    mov [edi + 0x14], eax
    mov eax, [ebp + 0x20]
    mov [edi + 0x00], eax
    mov eax, [ebp + 0x24]
    mov [edi + 0x04], eax
    mov eax, [ebp + 0x28]
    mov [edi + 0x08], eax
    mov eax, [ebp + 0x2C]
    mov [edi + 0x0C], eax
    mov eax, [ebp + 0x30]
    mov [edi + 0x10], eax

    ; Snapshot of the user-published progress marker.
    mov eax, [V_PROGRESS]
    mov [edi + 0x60], eax

    ; Read-only checksum of the saved stack snapshot before doing anything else.
    xor eax, eax
    mov esi, ebp
    mov edx, 13
.chk_pre_loop:
    rol eax, 5
    xor eax, [esi]
    add esi, 4
    dec edx
    jnz .chk_pre_loop
    mov [edi + 0x54], eax

    ; Master PIC ISR before EOI (OCW3 0x0B).
    mov dx, PIC_M_CMD
    mov al, 0x0B
    out dx, al
    in al, dx
    movzx eax, al
    mov [edi + 0x44], eax
    ; Master PIC IRR before EOI (OCW3 0x0A).
    mov dx, PIC_M_CMD
    mov al, 0x0A
    out dx, al
    in al, dx
    movzx eax, al
    mov [edi + 0x48], eax

    ; ---- validate the live handler context ----
    cmp dword [edi + 0x38], 0x08
    jne .fail_a302
    cmp dword [edi + 0x3C], 0x10
    jne .fail_a303
    mov eax, [edi + 0x40]
    test eax, 0x200
    jnz .fail_a304
    test eax, 0x3000
    jnz .fail_a304
    test eax, 0x0002
    jz .fail_a304

    ; ---- saved EIP must be one of the 5 registered user loop boundaries ----
    xor esi, esi
.eip_search:
    cmp esi, BOUND_COUNT
    jae .fail_a305
    mov eax, [V_BOUND_TAB + esi*4]
    cmp eax, [edi + 0x00]
    je .eip_found
    inc esi
    jmp .eip_search
.eip_found:
    mov [edi + 0x5C], esi

    ; ---- saved frame selectors / EFLAGS / user ESP ----
    cmp dword [edi + 0x04], 0x1B
    jne .fail_a306
    cmp dword [edi + 0x10], 0x23
    jne .fail_a307
    cmp dword [edi + 0x08], USER_EFL
    jne .fail_a308
    cmp dword [edi + 0x0C], USER_ESP
    jne .fail_a309

    ; ---- ring switch: entry ESP and pushad-saved kernel ESP ----
    cmp dword [edi + 0x34], KERNEL_ENTRY
    jne .fail_a30A
    cmp dword [edi + 0x30], KERNEL_ENTRY
    jne .fail_a30B

    ; ---- saved general registers ----
    cmp dword [edi + 0x1C], 0x44444444
    jne .fail_a30C
    cmp dword [edi + 0x20], 0x22222222
    jne .fail_a30D
    cmp dword [edi + 0x24], 0x77777777
    jne .fail_a30E
    cmp dword [edi + 0x28], 0x55555555
    jne .fail_a30F
    cmp dword [edi + 0x2C], 0x66666666
    jne .fail_a310
    cmp dword [edi + 0x18], 0
    jne .fail_a311

    ; EAX must strictly advance since previous delivery and stay consistent
    ; with the user-published progress word (EAX - [V_PROGRESS] in {0,1}).
    mov eax, [edi + 0x14]
    xor esi, esi
    test ecx, ecx
    jz .no_prev
    mov esi, [edi - TICK_STRIDE + 0x14]
.no_prev:
    cmp eax, esi
    jbe .fail_a312
    mov edx, eax
    sub edx, esi
    mov [edi + 0x64], edx
    mov edx, eax
    sub edx, [edi + 0x60]
    cmp edx, 1
    ja .fail_a313

    ; ---- PIC state before EOI: IRQ0 in service, no tick pending ----
    cmp dword [edi + 0x44], 0x01
    jne .fail_a314
    cmp dword [edi + 0x48], 0x00
    jne .fail_a315

    ; ---- non-specific EOI to master PIC ----
    mov dx, PIC_M_CMD
    mov al, 0x20
    out dx, al
    inc dword [V_EOI_COUNT]

    ; Master ISR / IRR after EOI.
    mov dx, PIC_M_CMD
    mov al, 0x0B
    out dx, al
    in al, dx
    movzx eax, al
    mov [edi + 0x4C], eax
    mov dx, PIC_M_CMD
    mov al, 0x0A
    out dx, al
    in al, dx
    movzx eax, al
    mov [edi + 0x50], eax

    ; Re-read the saved snapshot checksum: handler never wrote the frame.
    xor eax, eax
    mov esi, ebp
    mov edx, 13
.chk_post_loop:
    rol eax, 5
    xor eax, [esi]
    add esi, 4
    dec edx
    jnz .chk_post_loop
    mov [edi + 0x58], eax
    cmp eax, [edi + 0x54]
    jne .fail_a318

    cmp dword [edi + 0x4C], 0
    jne .fail_a316
    cmp dword [edi + 0x50], 0
    jne .fail_a317

    ; ---- bookkeeping; final tick masks IRQ0 and releases the user ----
    inc dword [V_TICK_COUNT]
    mov eax, [V_TICK_COUNT]
    cmp eax, TARGET_TICKS
    jb .print_line
    mov dx, PIC_M_CMD + 1
    mov al, 0xFF
    out dx, al
    mov dword [V_FINAL_IRQ_MASK], 0xFF
    mov dword [V_DONE_FLAG], 1

.print_line:
    ; External UART progress: "T<n> EIP=<8hex> EAX=<8hex>\n" (n = 1-based tick).
    mov al, 'T'
    call uart_putc
    mov eax, ecx
    add al, '1'
    call uart_putc
    mov esi, str_eip
    call uart_puts
    mov eax, [edi + 0x00]
    call uart_puthex32
    mov esi, str_eax
    call uart_puts
    mov eax, [edi + 0x14]
    call uart_puthex32
    mov esi, str_nl
    call uart_puts

    popad
    iretd

; Failure exits: record a distinct code, then park with interrupts disabled.
.fail_a302:
    mov dword [V_FAIL_CODE], 0xA302
    jmp .park
.fail_a303:
    mov dword [V_FAIL_CODE], 0xA303
    jmp .park
.fail_a304:
    mov dword [V_FAIL_CODE], 0xA304
    jmp .park
.fail_a305:
    mov dword [V_FAIL_CODE], 0xA305
    jmp .park
.fail_a306:
    mov dword [V_FAIL_CODE], 0xA306
    jmp .park
.fail_a307:
    mov dword [V_FAIL_CODE], 0xA307
    jmp .park
.fail_a308:
    mov dword [V_FAIL_CODE], 0xA308
    jmp .park
.fail_a309:
    mov dword [V_FAIL_CODE], 0xA309
    jmp .park
.fail_a30A:
    mov dword [V_FAIL_CODE], 0xA30A
    jmp .park
.fail_a30B:
    mov dword [V_FAIL_CODE], 0xA30B
    jmp .park
.fail_a30C:
    mov dword [V_FAIL_CODE], 0xA30C
    jmp .park
.fail_a30D:
    mov dword [V_FAIL_CODE], 0xA30D
    jmp .park
.fail_a30E:
    mov dword [V_FAIL_CODE], 0xA30E
    jmp .park
.fail_a30F:
    mov dword [V_FAIL_CODE], 0xA30F
    jmp .park
.fail_a310:
    mov dword [V_FAIL_CODE], 0xA310
    jmp .park
.fail_a311:
    mov dword [V_FAIL_CODE], 0xA311
    jmp .park
.fail_a312:
    mov dword [V_FAIL_CODE], 0xA312
    jmp .park
.fail_a313:
    mov dword [V_FAIL_CODE], 0xA313
    jmp .park
.fail_a314:
    mov dword [V_FAIL_CODE], 0xA314
    jmp .park
.fail_a315:
    mov dword [V_FAIL_CODE], 0xA315
    jmp .park
.fail_a316:
    mov dword [V_FAIL_CODE], 0xA316
    jmp .park
.fail_a317:
    mov dword [V_FAIL_CODE], 0xA317
    jmp .park
.fail_a318:
    mov dword [V_FAIL_CODE], 0xA318
.park:
    cli
    hlt
    jmp near .park

; ---------------------------------------------------------------------------
; COM1 helpers. uart_putc: AL=char (preserves AX/DX via stack, flags clobbered).
; uart_puts: ESI=NUL-terminated string. uart_puthex32: EAX=value (8 uppercase hex).
; ---------------------------------------------------------------------------
uart_putc:
    push dx
    push ax
    mov dx, UART_BASE + 5
.putc_wait:
    in al, dx
    test al, 0x20
    jz .putc_wait
    pop ax
    mov dx, UART_BASE + 0
    out dx, al
    pop dx
    ret

uart_puts:
    push eax
    push esi
.puts_loop:
    mov al, [esi]
    test al, al
    jz .puts_done
    call uart_putc
    inc esi
    jmp .puts_loop
.puts_done:
    pop esi
    pop eax
    ret

uart_puthex32:
    push ecx
    push eax
    mov ecx, 8
.hex_loop:
    rol eax, 4
    push eax
    and al, 0x0F
    add al, '0'
    cmp al, '9'
    jbe .hex_digit
    add al, 7
.hex_digit:
    call uart_putc
    pop eax
    dec ecx
    jnz .hex_loop
    pop eax
    pop ecx
    ret

str_eip:  db " EIP=", 0
str_eax:  db " EAX=", 0
str_nl:   db 10, 0
msg_pass: db "S4A3 RING3 PREEMPT PASS", 10, 0

; ---------------------------------------------------------------------------
; INT 0x80 completion service (DPL3 interrupt gate). Entered from ring3 via
; TSS stack switch: entry ESP = KERNEL_TOP - 20; after pushad [ebp+28]=user EAX.
; Prints the final signature line, waits for UART TEMT, marks complete and parks.
; ---------------------------------------------------------------------------
int80_handler:
    pushad
    mov ebp, esp
    mov eax, ebp
    add eax, 32
    mov [V_INT80_ENTRY_ESP], eax
    mov eax, [ebp + 0x00]
    mov [V_INT80_SAVED_EDI], eax
    mov eax, [ebp + 0x04]
    mov [V_INT80_SAVED_ESI], eax
    mov eax, [ebp + 0x08]
    mov [V_INT80_SAVED_EBP], eax
    mov eax, [ebp + 0x0C]
    mov [V_INT80_SAVED_ESP], eax
    mov eax, [ebp + 0x10]
    mov [V_INT80_SAVED_EBX], eax
    mov eax, [ebp + 0x14]
    mov [V_INT80_SAVED_EDX], eax
    mov eax, [ebp + 0x18]
    mov [V_INT80_SAVED_ECX], eax
    mov eax, [ebp + 0x1C]
    mov [V_INT80_SAVED_EAX], eax
    mov eax, [ebp + 0x20]
    mov [V_INT80_FRAME_EIP], eax
    mov eax, [ebp + 0x24]
    mov [V_INT80_FRAME_CS], eax
    mov eax, [ebp + 0x28]
    mov [V_INT80_FRAME_EFL], eax
    mov eax, [ebp + 0x2C]
    mov [V_INT80_FRAME_UESP], eax
    mov eax, [ebp + 0x30]
    mov [V_INT80_FRAME_USS], eax
    mov eax, [V_INT80_SAVED_EAX]
    mov [V_INT80_USER_EAX], eax
    inc dword [V_INT80_COUNT]

    cmp dword [V_TICK_COUNT], TARGET_TICKS
    jne .bad_ticks
    cmp dword [V_INT80_SAVED_EAX], 0x80
    jne .bad_eax
    cmp dword [V_DONE_FLAG], 1
    jne .bad_eax
    ; After the final return the user may finish the current iteration
    ; (at most one increment) before observing done_flag and entering INT80.
    mov eax, [V_PROGRESS]
    cmp eax, [TICK_BASE + (TARGET_TICKS - 1) * TICK_STRIDE + 0x14]
    jb .bad_progress
    sub eax, [TICK_BASE + (TARGET_TICKS - 1) * TICK_STRIDE + 0x14]
    cmp eax, 1
    ja .bad_progress

    mov esi, msg_pass
    call uart_puts
    mov dx, UART_BASE + 5
.wait_temt:
    in al, dx
    test al, 0x40
    jz .wait_temt
    mov dword [V_UART_DONE], 1
    mov dword [V_COMPLETE], 1
    mov eax, SIG_OK
    mov [V_FINAL_SIG], eax
.park_ok:
    cli
    hlt
    jmp near .park_ok

.bad_ticks:
    mov dword [V_FAIL_CODE], 0xA380
    jmp .park_bad
.bad_eax:
    mov dword [V_FAIL_CODE], 0xA381
    jmp .park_bad
.bad_progress:
    mov dword [V_FAIL_CODE], 0xA382
.park_bad:
    mov eax, 0xBAD00000
    cli
    hlt
    jmp near .park_bad

; ---------------------------------------------------------------------------
; Static tables
; ---------------------------------------------------------------------------
times (V_BOUND_TAB - ($ - $$)) db 0
boundary_table:
    dd user_loop_top
    dd user_jecxz
    dd user_body
    dd user_store
    dd user_back

times (TSS_BASE - ($ - $$)) db 0
tss_area:
    times 0x68 db 0

times (GDT_BASE - ($ - $$)) db 0
gdt:
    dq 0x0000000000000000      ; 0x00 null
    dq 0x00CF9A000000FFFF      ; 0x08 code32 r0 flat
    dq 0x00CF92000000FFFF      ; 0x10 data32 r0 flat RW
    dq 0x00CFFA000000FFFF      ; 0x18 code32 r3 flat (CS 0x1B)
    dq 0x00CFF2000000FFFF      ; 0x20 data32 r3 flat RW (SS 0x23)
    dq 0x0000000000000000
    dq 0x0000000000000000
    dq 0x00008900A0000067      ; 0x38 TSS32 available base 0xA000 limit 0x67
gdt_end:
gdtr_desc:
    dw gdt_end - gdt - 1
    dd GDT_BASE
    dd 0

%macro gate32 3
    dw %2
    dw %3
    db 0x00
    db %1
    dw 0x0000
%endmacro

times (IDT_BASE - ($ - $$)) db 0
idt_base:
    times 0x20 dq 0
    gate32 0x8E, timer_isr, 0x0008       ; vector 0x20: PIT IRQ0, ring0 interrupt gate
    times (0x80 - 0x21) dq 0
    gate32 0xEE, int80_handler, 0x0008   ; vector 0x80: DPL3 interrupt gate
idt_end:
idtr_desc:
    dw idt_end - idt_base - 1
    dd IDT_BASE
    dd 0
