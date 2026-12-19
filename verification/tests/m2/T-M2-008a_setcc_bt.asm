; T-M2-008a: SETcc (all 16 conditions, memory and register destinations,
; partial-register preservation) and BT/BTS/BTR/BTC (reg/imm, reg/CL,
; 16/32-bit register, memory word/dword, bit offsets beyond operand width).
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
    ; ---- SETcc into memory: four condition-class scenarios ----
    ; A: 0x80 - 0x7F = 0x01: CF=0 OF=1 SF=0 ZF=0 PF=0 AF=1
    mov al, 0x80
    cmp al, 0x7F
    seto byte [0x1040]
    setno byte [0x1041]
    setb byte [0x1042]
    setae byte [0x1043]
    sete byte [0x1044]
    setne byte [0x1045]
    setbe byte [0x1046]
    seta byte [0x1047]
    sets byte [0x1048]
    setns byte [0x1049]
    setp byte [0x104A]
    setnp byte [0x104B]
    setl byte [0x104C]
    setge byte [0x104D]
    setle byte [0x104E]
    setg byte [0x104F]
    ; B: 0x7F - 0x80 = 0xFF: CF=1 OF=0 SF=1 ZF=0 PF=1
    mov al, 0x7F
    cmp al, 0x80
    seto byte [0x1050]
    setno byte [0x1051]
    setb byte [0x1052]
    setae byte [0x1053]
    sete byte [0x1054]
    setne byte [0x1055]
    setbe byte [0x1056]
    seta byte [0x1057]
    sets byte [0x1058]
    setns byte [0x1059]
    setp byte [0x105A]
    setnp byte [0x105B]
    setl byte [0x105C]
    setge byte [0x105D]
    setle byte [0x105E]
    setg byte [0x105F]
    ; C: 0x01 - 0xFF = 0x02: CF=1 OF=0 SF=0 ZF=0 PF=1
    mov al, 0x01
    cmp al, 0xFF
    seto byte [0x1060]
    setno byte [0x1061]
    setb byte [0x1062]
    setae byte [0x1063]
    sete byte [0x1064]
    setne byte [0x1065]
    setbe byte [0x1066]
    seta byte [0x1067]
    sets byte [0x1068]
    setns byte [0x1069]
    setp byte [0x106A]
    setnp byte [0x106B]
    setl byte [0x106C]
    setge byte [0x106D]
    setle byte [0x106E]
    setg byte [0x106F]
    ; D: equal -> ZF=1, PF=1, CF=0, OF=0, SF=0
    mov al, 0x55
    cmp al, 0x55
    seto byte [0x1070]
    setno byte [0x1071]
    setb byte [0x1072]
    setae byte [0x1073]
    sete byte [0x1074]
    setne byte [0x1075]
    setbe byte [0x1076]
    seta byte [0x1077]
    sets byte [0x1078]
    setns byte [0x1079]
    setp byte [0x107A]
    setnp byte [0x107B]
    setl byte [0x107C]
    setge byte [0x107D]
    setle byte [0x107E]
    setg byte [0x107F]
    ; E: TEST 0xAAAAAAAA & 3 = 2 -> ZF=0 SF=0 PF=1 CF=0 OF=0
    test eax, 0xAAAAAAAB       ; eax low currently 0x55; & AB = 0x01 -> PF=0
    setp byte [0x1080]
    setnp byte [0x1081]
    setz byte [0x1082]
    setnz byte [0x1083]
    ; ---- SETcc into registers preserves unrelated bytes ----
    mov edx, 0xCAFEBABE
    mov al, 0x80
    cmp al, 0x7F
    setl dl                    ; DL=1 -> CAF EBA01
    setg dh                    ; DH=0 -> upper EDX bits 8..15 clear: CAFE? wait DL/DH in DX -> EDX=CAFE? compute by model
    mov ebx, 0x11223344
    seto bl                    ; BL=1, other bytes preserved
    setno bh                   ; BH=0
    ; ---- BT/BTS/BTR/BTC register forms ----
    mov eax, 0x00000005
    bt eax, 0                  ; CF=1
    bt eax, 1                  ; CF=0
    mov ecx, 33
    bt eax, ecx                ; offset masked to 1 -> CF=0
    mov ecx, 0
    bt eax, ecx                ; bit0=1 -> CF=1
    bts eax, 1                 ; EAX=7, CF=0
    mov ecx, 0
    btc eax, ecx               ; EAX=6, CF=1
    mov ecx, 32
    bts eax, ecx               ; masked to bit0: EAX=7, CF=0
    mov ecx, 34
    btr eax, ecx               ; masked to bit2: EAX=3, CF=1
    btc eax, ecx               ; masked to bit2: EAX=7, CF=0
    bt eax, 31                 ; CF=0
    bts eax, 31                ; EAX=80000007, CF=0
    bt eax, 31                 ; CF=1
    btr eax, 31                ; EAX=00000007, CF=1
    mov ecx, 31
    btc eax, ecx               ; EAX=80000007, CF=0
    ; ---- memory dword bit string ----
    mov dword [0x1010], 0x80000000
    bt dword [0x1010], 31      ; CF=1
    btr dword [0x1010], 31     ; [1010]=0, CF=1
    bts dword [0x1010], 0      ; [1010]=1, CF=0
    btc dword [0x1010], 0      ; [1010]=0, CF=1
    mov dword [0x1010], 0
    mov dword [0x1014], 0
    mov ecx, 35
    bts dword [0x1010], ecx    ; bit35 -> [1014] bit3: [1014]=8, CF=0
    mov ecx, 3
    bt dword [0x1010], ecx     ; [1010] bit3=0, CF=0
    mov ecx, 35
    btr dword [0x1010], ecx    ; [1014]=0, CF=1
    mov ecx, 38
    bts dword [0x1010], ecx    ; bit38 -> [1014] bit6: [1014]=0x40, CF=0
    btc dword [0x1010], ecx    ; [1014]=0, CF=1
    ; ---- 16-bit register forms ----
    mov eax, 0xAAAA0001
    bts ax, 15                 ; AX=8001, upper EAX preserved, CF=0
    btr ax, 0                  ; AX=8000, CF=1
    ; ---- memory word bit string (stride 16 bits) ----
    mov word [0x1020], 0
    mov word [0x1022], 0
    mov word [0x1024], 0
    mov cx, 33
    bts word [0x1020], cx      ; word index 2 @1024, bit1 -> [1024]=2, CF=0
    bt word [0x1020], 17       ; word index 1 @1022, bit1 -> CF=0
    mov cx, 33
    btc word [0x1020], cx      ; [1024]=0, CF=1
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
