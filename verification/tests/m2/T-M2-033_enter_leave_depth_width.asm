; T-M2-033: independent ENTER/LEAVE goldens across nesting depth, alloc,
; 16/32-bit operand size, high-half preservation, wraparound, frame chains,
; and imm8 nesting low-five-bit masking. Expected frames are listed inline.
bits 16
org 0
times 0xF000 db 0
start:
    stc                          ; CF=1 before every frame op; none may change it

    ; ---- A: 32-bit, nesting byte 0x20 masks to level 0, alloc 0x0010 ----
    mov esp, 0x00008000
    mov ebp, 0x0000AAAA
    db 0x66, 0xC8                ; ENTER32
    dw 0x0010
    db 0x20                      ; 0x20 & 0x1F = 0
    ; push old EBP at 7FFC; frame=7FFC; no nested pushes; ESP=7FEC.
    mov [0x1000], ebp
    mov [0x1004], esp
    o32 leave                    ; EBP=[7FFC]=0000AAAA; ESP=7FFC+4=8000
    mov [0x1008], ebp
    mov [0x100C], esp

    ; ---- B: 32-bit level 1, raw nesting 0xA1 masks to 1, alloc 0x0018 ----
    mov esp, 0x00007FE0
    mov ebp, 0x00001234
    db 0x66, 0xC8
    dw 0x0018
    db 0xA1                      ; 0xA1 & 0x1F = 1
    ; old EBP at 7FDC; frame=7FDC; Push(frame) at 7FD8; ESP=7FD8-18=7FC0.
    mov [0x1010], ebp            ; 00007FDC
    mov [0x1014], esp            ; 00007FC0
    o32 leave                    ; EBP=00001234; ESP=7FE0
    mov [0x1018], ebp
    mov [0x101C], esp

    ; ---- C: 32-bit level 2, alloc 8, display copy from [EBP-4] ----
    mov dword [0x7F9C], 0x13579BDF
    mov esp, 0x00007F90
    mov ebp, 0x00007FA0
    o32 enter 0x0008, 2
    ; old EBP at 7F8C; frame=7F8C; copy [7F9C]=13579BDF -> 7F88;
    ; Push(frame) -> 7F84; EBP=7F8C; ESP=7F84-8=7F7C.
    mov [0x1028], ebp            ; 00007F8C
    mov [0x102C], esp            ; 00007F7C
    o32 leave                    ; EBP=[7F8C]=00007FA0; ESP=7F90
    mov [0x1030], ebp
    mov [0x1034], esp

    ; ---- D: 32-bit level 3, alloc 0, two display copies [EBP-4],[EBP-8] ----
    mov dword [0x7F7C], 0x11112222
    mov dword [0x7F78], 0x33334444
    mov esp, 0x00007F60
    mov ebp, 0x00007F80
    o32 enter 0, 3
    ; old EBP at 7F5C; frame=7F5C; [EBP-4] copied to 7F58;
    ; [EBP-8] copied to 7F54; frame copied to 7F50; EBP=7F5C; ESP=7F50.
    mov [0x1040], ebp            ; 00007F5C
    mov [0x1044], esp            ; 00007F50
    o32 leave                    ; EBP=[7F5C]=00007F80; ESP=7F60
    mov [0x1048], ebp
    mov [0x104C], esp

    ; ---- E: 16-bit level 2, alloc 4, high halves preserved on both GPRs ----
    mov word [0x7F40], 0xBEEF    ; word at [BP-2] for BP=7F42
    mov esp, 0xABCD7F20
    mov ebp, 0x12347F42
    enter 0x0004, 2
    ; initial push low(BP)=7F42 at SP 7F1E, ESP=ABCD7F1E, frame=ABCD7F1E.
    ; copy word [1234:7F40]=BEEF at 7F1C; push frame low 7F1E at 7F1A;
    ; EBP high 1234 survives, low <- 7F1E; ESP low <- 7F1A-4 = 7F16.
    mov [0x1054], ebp            ; 12347F1E
    mov [0x1058], esp            ; ABCD7F16
    leave                        ; EBP=12347F42, ESP=ABCD7F20
    mov [0x105C], ebp
    mov [0x1060], esp

    ; ---- F: 16-bit level 1, alloc 0xFFFE, SP and alloc both wrap ----
    mov esp, 0x11110004
    mov ebp, 0x2222FFFE
    enter 0xFFFE, 1
    ; old BP at 0002; frame=11110002; push frame low 0002 at 0000;
    ; EBP=22220002; ESP=11110000-FFFE=11110002.
    mov [0x1064], ebp            ; 22220002
    mov [0x1068], esp            ; 11110002
    movzx eax, word [0x0002]     ; FFFE (old BP slot)
    mov [0x106C], eax
    movzx eax, word [0x0000]     ; 0002 (frame slot)
    mov [0x1070], eax
    leave                        ; restores EBP=2222FFFE, ESP=11110004
    mov [0x1074], ebp
    mov [0x1078], esp

    ; Final saved flags snapshot: only STC was used; all frame ops preserve CF.
    mov eax, 0x600D0001
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
