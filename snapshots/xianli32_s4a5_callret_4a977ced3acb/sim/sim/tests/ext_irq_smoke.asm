; ext_irq_smoke.asm -- Xianli-32 external maskable IRQ + one-instruction shadow selftest.
; Boots flat real mode at 0x1000, builds flat ring-0 GDT + IDT (vectors 0x20..0x27 /
; 0x24), enters protected mode and drives external IRQ requests through white-box
; TB doorbell MMIO writes at physical 0xF0000 / 0xF0004 / 0xF0008:
;   0xF0000: cmd[9:8] mode (0 irq=1/valid=1, 1 irq=1/valid=0, 2 irq=0/valid=1,
;            3 irq=0/valid=0), cmd[10] auto-drop irq when int_ack pulses, vec=cmd[7:0].
;   0xF0004: arm: assert irq when TB next sees S_DESC; bit8 valid, vec=cmd[7:0].
;   0xF0008: arm: assert irq when TB next sees REP string S_EXEC (mid-instruction);
;            bit8 valid, vec=cmd[7:0].
; IDT: 0x20 interrupt gate, 0x21 trap gate, 0x22/0x23 interrupt gates, 0x24 interrupt
; gate (must never fire in the STI;CLI or valid=0 checks, fires once at the end),
; 0x25 interrupt gate (REP deferral), 0x26/0x27 interrupt gates (nested inside handler).
; Success: EAX=0x5A5A1234 then HLT; failure: EAX=0xBAD000nn then HLT.
; ASCII only.
[BITS 16]
[ORG 0x1000]

%define SEL_CODE   0x08
%define SEL_DATA   0x10
%define DB_CMD     0xF0000
%define DB_ARM_DESC 0xF0004
%define DB_ARM_REP 0xF0008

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
    ; Real-mode negative check: IF=1 + irq=1 + valid=1 must not be sampled
    ; while cr0.PE=0. Request is raised with IF=0, then STI sets IF and arms
    ; shadow; the shadowed boundary and all later nops still must not accept;
    ; no accept and no ack until the line is released below.
    mov dword [DB_CMD], 0x00000024   ; irq=1, valid=1, vec=0x24 (IF=0 -> pending)
    nop
    sti                              ; IF=1, shadow=1 while still in real mode
    nop                              ; shadowed boundary: PE=0 -> no accept
    nop
    nop
    nop                              ; IF=1, irq=1, valid=1, PE=0 -> no accept
    cmp dword [h_count], 0
    jne fail1
    cli
    mov dword [DB_CMD], 0x00000300   ; release line
    nop
    nop
    lgdt [gdtr_desc]
    lidt [idtr_desc]
    mov eax, cr0
    or eax, 1
    mov cr0, eax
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
    cld
    ; IF must be 0 on entry (CLI in real mode).
    pushfd
    pop eax
    test eax, 0x200
    jz .if0_ok
    fail 10
.if0_ok:

; ===========================================================================
; Scenario 1: IF=0 -> irq+valid pending, no accept, no ack;
; then POPFD raises IF (no shadow) -> accept at the very next boundary.
; Interrupt gate 0x20: frame (EIP next, CS, original EFLAGS, no error slot),
; IF/TF/NT cleared in the handler; handler holds the IRQ line asserted for
; many instructions (no re-entry, no second ack); IRETD restores EFLAGS/ESP.
; ===========================================================================
    push dword 0xCAFEBABE        ; [0x7FFFC] sentinel; ESP=0x7FFFC
    mov dword [DB_CMD], 0x00000020   ; irq=1, valid=1, vec=0x20 (IF=0 -> pending)
    mov dword [s1_marker], 0x11111111
    nop
    nop
    nop
    nop
    cmp dword [s1_marker], 0x11111111
    jne fail11
    cmp dword [h_count], 0
    jne fail12                   ; handler must not have run with IF=0
    cmp esp, 0x0007FFFC
    jne fail13
    ; Now raise IF together with TF/NT and every writable flag.
    push dword 0x00007FD7
    popfd                            ; old IF=0 -> new IF=1: arms one-instruction shadow
    nop                              ; shadowed instruction runs before accept
s1_after_popfd:
    pushfd                           ; capture flags first, before any cmp
    pop edx
    mov [s1_ret_efl], edx
    mov edx, esp
    mov [s1_ret_esp], edx
    nop                          ; IRETD returns here
    cmp dword [h_count], 1
    jne fail14
    cmp dword [h_last_vec], 0x20
    jne fail15
    mov eax, s1_after_popfd
    cmp eax, [h_eip]
    jne fail16
    cmp dword [h_cs], SEL_CODE
    jne fail17
    cmp dword [h_efl], 0x00007FD7
    jne fail18
    ; handler current EFLAGS: IF, TF, NT cleared; all other flags preserved.
    cmp dword [h_cur_efl], 0x00003CD7
    jne fail19
    cmp dword [h_esp], 0x0007FFF0
    jne fail20
    cmp dword [h_slot4], 0xCAFEBABE
    jne fail21
    ; IRETD restored EFLAGS (IF/TF/NT back on) and the original stack.
    cmp dword [s1_ret_efl], 0x00007FD7
    jne fail22
    cmp dword [s1_ret_esp], 0x0007FFFC
    jne fail23
    pop eax
    cmp eax, 0xCAFEBABE
    jne fail24
    cmp esp, 0x00080000
    jne fail25
    ; Clean flags: IF=0, DF=0, TF=0, NT=0.
    push dword 0x00000002
    popfd

; ===========================================================================
; Scenario 2: STI shadow positive. IRQ pending while IF=0; STI sets IF=1 and
; arms shadow; the next instruction (inc) must execute first; IRQ accepted
; only at the boundary after inc, with return EIP = after inc.
; ===========================================================================
    mov dword [shadow_counter], 0
    mov dword [DB_CMD], 0x00000022   ; irq=1, valid=1, vec=0x22
    nop                              ; IF=0, still pending
    sti                              ; IF=1 immediately, shadow=1 at commit
    inc dword [shadow_counter]       ; shadowed instruction, completes before IRQ
s2_after_inc:
    nop
    cmp dword [h_count], 2
    jne fail40
    cmp dword [shadow_counter], 1
    jne fail41
    mov eax, s2_after_inc
    cmp eax, [h_eip]
    jne fail42
    cmp dword [h_last_vec], 0x22
    jne fail43
    ; Interrupt gate: handler current IF=0, pushed EFLAGS IF=1.
    test dword [h_cur_efl], 0x200
    jz .s2_cur_ok
    fail 44
.s2_cur_ok:
    test dword [h_efl], 0x200
    jnz .s2_efl_ok
    fail 45
.s2_efl_ok:
    ; After IRETD IF is restored to 1.
    pushfd
    pop eax
    test eax, 0x200
    jnz .s2_if_ok
    fail 46
.s2_if_ok:

; ===========================================================================
; Scenario 3: STI;CLI. IRQ pending with valid=1 while IF=0. STI arms shadow,
; shadow suppresses the pending request exactly at the CLI fetch boundary;
; CLI clears IF before any subsequent boundary, so the request is never
; accepted while held. h_count must stay 2 (zero accepts for vec 0x24).
; ===========================================================================
    push dword 0x00000002
    popfd                            ; IF=0
    mov dword [DB_CMD], 0x00000024   ; irq=1, valid=1, vec=0x24
    nop
    sti
    cli                              ; shadowed fetch; clears IF
    nop
    nop
    nop
    nop
    ; The request is still held with IF=0: no accept must have happened.
    cmp dword [h_count], 2
    jne fail50
    pushfd
    pop eax
    test eax, 0x200
    jz .s3_if0
    fail 51
.s3_if0:
    ; Release the pending request now.
    mov dword [DB_CMD], 0x00000300
    nop
    nop
    cmp dword [h_count], 2
    jne fail52
    ; Clean base for the next scenario.
    push dword 0x00000002
    popfd

; ===========================================================================
; Scenario 4: MOV SS shadow positive. IF=1 with IRQ line low. TB asserts
; vec 0x23 (valid=1) while MOV SS is inside S_DESC (mid-instruction). MOV SS
; commits -> shadow=1; next instruction (inc) executes first; IRQ accepted
; at the boundary after inc with return EIP = after inc.
; ===========================================================================
    push dword 0x00000202
    popfd                            ; IF=1, clean other flags
    mov dword [movss_counter], 0
    mov dword [DB_ARM_DESC], 0x00000123   ; arm: irq=1, valid=1, vec=0x23 at next S_DESC
    mov eax, SEL_DATA
    mov ss, ax                       ; S_DESC: TB raises IRQ here; arms shadow at commit
    inc dword [movss_counter]        ; shadowed instruction runs before accept
s4_after_inc:
    nop
    cmp dword [h_count], 3
    jne fail60
    cmp dword [movss_counter], 1
    jne fail61
    mov eax, s4_after_inc
    cmp eax, [h_eip]
    jne fail62
    cmp dword [h_last_vec], 0x23
    jne fail63
    cmp dword [h_esp], 0x0007FFF4
    jne fail64
    cmp esp, 0x00080000
    jne fail65

; ===========================================================================
; Scenario 5: POP SS shadow positive. IF=1, IRQ line low. Push selector 0x10;
; arm TB to assert vec 0x23 (valid=1) at the next S_DESC (inside POP SS).
; POP SS commits -> shadow=1; the next inc executes first; IRQ accepted at
; the boundary after inc; POP SS also advanced ESP (0x7FFFC -> 0x80000).
; ===========================================================================
    mov dword [popss_counter], 0
    push dword SEL_DATA              ; ESP: 0x80000 -> 0x7FFFC
    mov dword [DB_ARM_DESC], 0x00000123
    pop ss                           ; S_MEM_RD -> S_DESC (TB asserts IRQ), ESP=0x80000
    inc dword [popss_counter]        ; shadowed instruction runs before accept
s5_after_inc:
    nop
    cmp dword [h_count], 4
    jne fail70
    cmp dword [popss_counter], 1
    jne fail71
    mov eax, s5_after_inc
    cmp eax, [h_eip]
    jne fail72
    cmp dword [h_last_vec], 0x23
    jne fail73
    cmp dword [h_esp], 0x0007FFF4
    jne fail74
    cmp esp, 0x00080000
    jne fail75

; ===========================================================================
; Scenario 6: REP deferral. IF=1, IRQ line low. TB arms on the first
; OP_STRING S_EXEC cycle of `rep stosd` and raises vec 0x25 (valid=1)
; mid-instruction. Non-final REP iterations never visit S_FETCH, so the
; request must stay pending until after the final iteration commits; return
; EIP must be the instruction after the REP. ECX=0 and all 200 dwords stored.
; ===========================================================================
    mov dword [DB_ARM_REP], 0x00000125    ; arm: irq=1, valid=1, vec=0x25 at REP S_EXEC
    mov edi, 0x00090000
    mov ecx, 200
    mov eax, 0xA5A5F00D
    cld
    rep stosd
rep_after:
    nop
    cmp dword [h_count], 5
    jne fail120
    cmp ecx, 0
    jne fail121
    cmp edi, 0x00090320
    jne fail122
    mov eax, rep_after
    cmp eax, [h_eip]
    jne fail123
    cmp dword [h_last_vec], 0x25
    jne fail124
    cmp dword [h_esp], 0x0007FFF4
    jne fail125
    ; Handler entered via interrupt gate: saved EFLAGS had IF=1, cur had IF=0.
    test dword [h_efl], 0x200
    jnz .s6_efl_ok
    fail 126
.s6_efl_ok:
    test dword [h_cur_efl], 0x200
    jz .s6_cur_ok
    fail 127
.s6_cur_ok:

; ===========================================================================
; Scenario 7: Trap gate 0x21. IF=0 with pending irq (valid=1, auto-drop on
; ack, modeling a PIC that drops the line when acknowledged). POPFD raises
; IF/TF/NT -> accepted at next boundary. Trap gate pushes original EFLAGS
; 0x7FD7, keeps IF=1 in the handler and clears TF/NT (current 0x3ED7).
; TB drops the line on the ack so the IF=1 handler does not re-enter.
; ===========================================================================
    push dword 0xCAFEBABE
    push dword 0x00000002
    popfd                            ; IF=0; ESP=0x7FFFC
    mov dword [DB_CMD], 0x00000421   ; irq=1, valid=1, vec=0x21, auto-drop on ack
    nop
    push dword 0x00007FD7            ; ESP=0x7FF8
    popfd                            ; IF=TF=NT=...=1; ESP=0x7FFFC; IF 0->1 arms shadow
    nop                              ; shadowed instruction runs before accept
s7_after_popfd:
    pushfd                           ; capture flags first, before any cmp
    pop edx
    mov [s7_ret_efl], edx
    mov edx, esp
    mov [s7_ret_esp], edx
    nop
    cmp dword [h_count], 6
    jne fail80
    cmp dword [h_last_vec], 0x21
    jne fail81
    mov eax, s7_after_popfd
    cmp eax, [h_eip]
    jne fail82
    cmp dword [h_cs], SEL_CODE
    jne fail83
    cmp dword [h_efl], 0x00007FD7
    jne fail84
    ; Trap gate: IF kept, TF/NT cleared.
    cmp dword [h_cur_efl], 0x00003ED7
    jne fail85
    cmp dword [h_esp], 0x0007FFF0
    jne fail86
    cmp dword [h_slot4], 0xCAFEBABE
    jne fail87
    cmp dword [s7_ret_efl], 0x00007FD7
    jne fail88
    cmp dword [s7_ret_esp], 0x0007FFFC
    jne fail89
    pop eax
    cmp eax, 0xCAFEBABE
    jne fail90
    cmp esp, 0x00080000
    jne fail91
    push dword 0x00000002
    popfd                            ; clean: IF=0, DF=0, TF=0, NT=0

; ===========================================================================
; Scenario 8: Nested second IRQ inside the first handler. vec 0x26 is
; accepted after POPFD raises IF; its handler (IF=0 from interrupt gate)
; releases the first line, raises vec 0x27 on the same line, executes STI
; (arms shadow) + shadowed inc, then the pending second IRQ is accepted at
; the boundary after inc. Handler 0x27 records into h2_* and IRETDs back
; into the first handler; the first handler then IRETDs to main.
; ===========================================================================
    mov dword [nested_counter], 0
    mov dword [h2_count], 0
    mov dword [nested_result], 0
    mov dword [DB_CMD], 0x00000026   ; irq=1, valid=1, vec=0x26, IF=0 -> pending
    nop
    push dword 0x00000202            ; ESP=0x7FFFC
    popfd                            ; IF=1; ESP=0x80000; IF 0->1 arms shadow
    nop                              ; shadowed instruction runs before accept
s8_after_popfd:
    nop
    cmp dword [nested_result], 0x600D600D
    jne fail100
    cmp dword [h_count], 7
    jne fail101
    cmp dword [h2_count], 1
    jne fail102
    mov eax, s8_after_popfd
    cmp eax, [h_eip]
    jne fail103
    cmp dword [h_last_vec], 0x26
    jne fail104
    cmp dword [h_esp], 0x0007FFF4
    jne fail105
    cmp dword [h_efl], 0x00000202
    jne fail106
    cmp dword [h_cur_efl], 0x00000002
    jne fail107
    pushfd
    pop eax
    test eax, 0x200
    jnz .s8_if_ok
    fail 108
.s8_if_ok:
    cmp esp, 0x00080000
    jne fail109
    push dword 0x00000002
    popfd                            ; IF=0

; ===========================================================================
; Scenario 9: Invalid / non-request combinations. IF=1.
; (a) irq=0, valid=1, vec=0x24 -> no accept.
; (b) irq=1, valid=0, vec=0x24 -> no accept (h_count stays 7).
; (c) valid=1 with pending irq -> accepted at the next boundary; h_count=8.
; ===========================================================================
    push dword 0x00000202
    popfd                            ; IF=1
    mov dword [DB_CMD], 0x00000224   ; irq=0, valid=1, vec=0x24
    nop
    nop
    mov dword [DB_CMD], 0x00000124   ; irq=1, valid=0, vec=0x24
    nop
    nop
    nop
    cmp dword [h_count], 7
    jne fail110
    mov dword [DB_CMD], 0x00000024   ; irq=1, valid=1, vec=0x24
s9_after_doorbell:
    nop
    cmp dword [h_count], 8
    jne fail111
    cmp dword [h_last_vec], 0x24
    jne fail112
    mov eax, s9_after_doorbell
    cmp eax, [h_eip]
    jne fail113
    test dword [h_efl], 0x200
    jnz .s9_efl_ok
    fail 114
.s9_efl_ok:
    cmp dword [h2_count], 1
    jne fail115

; ===========================================================================
; Scenario 10: POPFD with old IF=1 must NOT arm a new shadow (negative check).
; IF=0, request vec 0x24 pending; STI sets IF=1 and arms shadow; POPFD is the
; shadowed instruction and has old IF=1 -> new IF=1. The boundary right after
; POPFD must accept immediately with return EIP = s10_after_popfd (if POPFD
; wrongly re-armed shadow, one more instruction would run first).
; ===========================================================================
    push dword 0x00000002
    popfd                            ; IF=0 (old IF=1 -> new 0, no shadow)
    push dword 0x00000202            ; ESP: 0x80000 -> 0x7FFFC (before STI)
    mov dword [DB_CMD], 0x00000300   ; make sure line is low
    mov dword [DB_CMD], 0x00000024   ; irq=1, valid=1, vec=0x24 (IF=0 -> pending)
    nop
    sti                              ; IF=1, shadow=1
    popfd                            ; the one shadowed instruction; old IF=1, new IF=1 -> no new shadow; ESP=0x80000
s10_after_popfd:
    nop
    cmp dword [h_count], 9
    jne fail130
    cmp dword [h_last_vec], 0x24
    jne fail131
    mov eax, s10_after_popfd
    cmp eax, [h_eip]
    jne fail132
    cmp dword [h_esp], 0x0007FFF4
    jne fail133
    cmp dword [h_efl], 0x00000202
    jne fail134
    cmp dword [h_cur_efl], 0x00000002
    jne fail135
    cmp esp, 0x00080000
    jne fail136

; ===========================================================================
; Scenario 11: external IRQ accepted for vector 0x28 whose IDT entry is
; not present -> gate delivery fails -> #DF (vector 8, error code 0,
; has_error=1, saved EIP = interrupted boundary next EIP). IDT[8] points at
; the valid h_df handler, which records the frame and IRETDs back to the
; interrupted instruction stream. No IRQ handler runs; h_count unchanged.
; ===========================================================================
    push dword 0x00000002
    popfd                            ; IF=0 (old IF=1 -> new 0, no shadow)
    push dword 0x00000202            ; value for the later POPFD (ESP 0x7FFFC)
    mov dword [DB_CMD], 0x00000300   ; ensure line low
    mov dword [df_count], 0
    mov dword [DB_CMD], 0x00000028   ; irq=1, valid=1, vec=0x28, pending (IF=0)
    nop
    sti                              ; IF=1, shadow=1 (accepted only after the next instr)
    popfd                            ; shadowed; old IF=1 new IF=1 -> no new shadow; ESP 0x80000
s11_bad_gate:
    nop                              ; boundary: pending vec 0x28 accepted -> bad gate -> #DF
    cmp dword [df_count], 1
    jne fail140
    cmp dword [h_count], 9
    jne fail141
    cmp dword [df_err], 0
    jne fail142
    mov eax, s11_bad_gate
    cmp eax, [df_eip]
    jne fail143
    cmp dword [df_cs], SEL_CODE
    jne fail144
    cmp dword [df_esp], 0x0007FFF0
    jne fail145
    cmp dword [df_efl], 0x00000202
    jne fail146
    cmp dword [df_cur_efl], 0x00000002
    jne fail147
    cmp esp, 0x00080000
    jne fail148
    pushfd
    pop eax
    test eax, 0x200
    jnz .s11_if_ok
    fail 149
.s11_if_ok:

    mov eax, 0x5A5A1234
halt:
    hlt
    jmp halt

; ===========================================================================
; Handlers
; ===========================================================================
; Common default handler for interrupt gate vectors 0x22, 0x23, 0x24, 0x25 and
; trap gate 0x21. Records the raw frame into h_*, then deasserts the IRQ line
; through the conditionally-asserted TB doorbell and IRETDs.
h_default:
    push eax
    push ecx
    push edx
    pushfd
    pop edx
    mov [h_cur_efl], edx
    mov edx, esp
    add edx, 12
    mov [h_esp], edx
    mov edx, [esp+12]
    mov [h_eip], edx
    mov edx, [esp+16]
    mov [h_cs], edx
    mov edx, [esp+20]
    mov [h_efl], edx
    mov edx, [esp+24]
    mov [h_slot4], edx
    inc dword [h_count]
    mov dword [DB_CMD], 0x00000300   ; irq=0, valid=0
    nop
    nop
    pop edx
    pop ecx
    pop eax
    iretd

h21:
    mov dword [h_last_vec], 0x21
    jmp h_default
h22:
    mov dword [h_last_vec], 0x22
    jmp h_default
h23:
    mov dword [h_last_vec], 0x23
    jmp h_default
h24:
    mov dword [h_last_vec], 0x24
    jmp h_default
h25:
    mov dword [h_last_vec], 0x25
    jmp h_default

; Vector 8 (#DF): reached when external IRQ delivery fails (bad/null IDT gate
; for the requested vector). Frame carries error code 0, saved EIP = the
; interrupted boundary next EIP, CS, EFLAGS. Records and IRETDs back.
h_df:
    push eax
    push ecx
    push edx
    pushfd
    pop edx
    mov [df_cur_efl], edx
    mov edx, esp
    add edx, 12
    mov [df_esp], edx
    mov edx, [esp+12]
    mov [df_err], edx
    mov edx, [esp+16]
    mov [df_eip], edx
    mov edx, [esp+20]
    mov [df_cs], edx
    mov edx, [esp+24]
    mov [df_efl], edx
    inc dword [df_count]
    mov dword [DB_CMD], 0x00000300   ; release the line before returning
    nop
    nop
    pop edx
    pop ecx
    pop eax
    add esp, 4                       ; discard the #DF error-code slot
    iretd

; Vector 0x20: interrupt gate, full frame record, then hold the still-asserted
; IRQ line for a long instruction loop with IF=0 (no re-entry, no second ack),
; then deassert and IRETD.
h20:
    push eax
    push ecx
    push edx
    pushfd
    pop edx
    mov [h_cur_efl], edx
    mov edx, esp
    add edx, 12
    mov [h_esp], edx
    mov edx, [esp+12]
    mov [h_eip], edx
    mov edx, [esp+16]
    mov [h_cs], edx
    mov edx, [esp+20]
    mov [h_efl], edx
    mov edx, [esp+24]
    mov [h_slot4], edx
    mov dword [h_last_vec], 0x20
    inc dword [h_count]
    ; IRQ line stays asserted here; IF=0. Burn ~24 loop iterations.
    mov ecx, 24
.delay20:
    dec ecx
    jnz .delay20
    mov dword [DB_CMD], 0x00000300   ; release line only now
    nop
    nop
    nop
    pop edx
    pop ecx
    pop eax
    iretd

; Vector 0x26: outer handler of the nested test. Records h_* first, releases
; the first line, raises vec 0x27 while IF=0, STI + shadowed inc, then the
; nested IRQ 0x27 fires and returns here. Checks nested observations.
h26:
    push eax
    push ecx
    push edx
    pushfd
    pop edx
    mov [h_cur_efl], edx
    mov edx, esp
    add edx, 12
    mov [h_esp], edx
    mov edx, [esp+12]
    mov [h_eip], edx
    mov edx, [esp+16]
    mov [h_cs], edx
    mov edx, [esp+20]
    mov [h_efl], edx
    mov edx, [esp+24]
    mov [h_slot4], edx
    mov dword [h_last_vec], 0x26
    inc dword [h_count]
    mov dword [DB_CMD], 0x00000300   ; irq=0, valid=0 (release first line)
    mov dword [DB_CMD], 0x00000027   ; irq=1, valid=1, vec=0x27 (IF=0 -> pending)
    sti                              ; IF=1, shadow=1
    inc dword [nested_counter]       ; shadowed instruction
nested_after_inc:
    cmp dword [nested_counter], 1
    jne .bad26
    cmp dword [h2_count], 1
    jne .bad26
    cmp dword [h2_eip], nested_after_inc
    jne .bad26
    cmp dword [h2_cs], SEL_CODE
    jne .bad26
    ; Second entry was via interrupt gate: saved EFLAGS had IF=1; handler cur IF=0.
    test dword [h2_efl], 0x200
    jz .bad26
    test dword [h2_cur_efl], 0x200
    jnz .bad26
    ; Second handler entry ESP = first handler entry ESP - 24.
    mov edx, [h_esp]
    sub edx, 24
    cmp edx, [h2_esp]
    jne .bad26
    mov dword [nested_result], 0x600D600D
    jmp .done26
.bad26:
    mov dword [nested_result], 0x0BAD0026
.done26:
    pop edx
    pop ecx
    pop eax
    iretd

; Vector 0x27: nested interrupt gate handler, records into h2_*.
h27:
    push eax
    push ecx
    push edx
    pushfd
    pop edx
    mov [h2_cur_efl], edx
    mov edx, esp
    add edx, 12
    mov [h2_esp], edx
    mov edx, [esp+12]
    mov [h2_eip], edx
    mov edx, [esp+16]
    mov [h2_cs], edx
    mov edx, [esp+20]
    mov [h2_efl], edx
    mov edx, [esp+24]
    mov [h2_slot4], edx
    inc dword [h2_count]
    mov dword [DB_CMD], 0x00000300   ; release second line
    nop
    nop
    pop edx
    pop ecx
    pop eax
    iretd

; ===========================================================================
; GDT / IDT / data
; ===========================================================================
%macro  gate 2
    dw (%2), SEL_CODE, ((%1 & 0xFF) << 8), 0x0000
%endmacro

align 8
gdt:
    dq 0x0000000000000000      ; 0: null
    dq 0x00CF9A000000FFFF      ; 1 0x08: code32 flat ring0
    dq 0x00CF92000000FFFF      ; 2 0x10: data32 flat ring0 RW
gdt_end:

gdtr_desc:
    dw gdt_end - gdt - 1
    dd gdt

align 8
idt:
    times 8 dq 0
    gate 0x8E, h_df                  ; vector 8 (#DF) valid for bad-gate upgrade
    times (0x20 - 9) dq 0
    gate 0x8E, h20
    gate 0x8F, h21
    gate 0x8E, h22
    gate 0x8E, h23
    gate 0x8E, h24
    gate 0x8E, h25
    gate 0x8E, h26
    gate 0x8E, h27
    times (256 - 0x28) dq 0
idt_end:

idtr_desc:
    dw idt_end - idt - 1
    dd idt

align 4
h_count:        dd 0
h_last_vec:     dd 0
h_esp:          dd 0
h_eip:          dd 0
h_cs:           dd 0
h_efl:          dd 0
h_slot4:        dd 0
h_cur_efl:      dd 0
h2_count:       dd 0
h2_esp:         dd 0
h2_eip:         dd 0
h2_cs:          dd 0
h2_efl:         dd 0
h2_slot4:       dd 0
h2_cur_efl:     dd 0
shadow_counter: dd 0
movss_counter:  dd 0
popss_counter:  dd 0
nested_counter: dd 0
nested_result:  dd 0
s1_marker:      dd 0
s1_ret_efl:     dd 0
s1_ret_esp:     dd 0
s7_ret_efl:     dd 0
s7_ret_esp:     dd 0
df_count:       dd 0
df_err:         dd 0
df_eip:         dd 0
df_cs:          dd 0
df_esp:         dd 0
df_efl:         dd 0
df_cur_efl:     dd 0

; ---------------------------------------------------------------------------
; Failure trampolines: jne failNN lands here, EAX=0xBAD00000+NN then HLT.
; ---------------------------------------------------------------------------
%assign failcode 0
%rep 256
fail%+failcode:
    mov eax, 0xBAD00000 + failcode
    jmp halt
%assign failcode failcode+1
%endrep
