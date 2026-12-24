; Destructive SDRAM test. Do not use the stack until readback is complete.
; The two patterns are complementary permutations of a 32-bit sequence.
; Increment is odd, so every tested word has a unique value within a pass.
%ifdef SDRAM_SHORT
    %define STEP_BYTES 0x40000
    %define END_PATTERN 0xda46d2ff
    %define DELAY_COUNT 80
%else
    %define STEP_BYTES 4
    %define END_PATTERN 0x4a779bdf
    %define DELAY_COUNT 0x40000
%endif

%macro send_byte 1
    mov dx, 0x3fd
%%wait:
    in al, dx
    test al, 0x20
    jz %%wait
    mov dx, 0x3f8
    mov al, %1
    out dx, al
%endmacro

%macro send_text 1
    %strlen %%size %1
    %assign %%k 1
    %rep %%size
        %substr %%ch %1 %%k
        send_byte %%ch
        %assign %%k %%k+1
    %endrep
    send_byte 13
    send_byte 10
%endmacro

%macro sweep 1
    xor edi, edi
    mov ebx, 0x13579bdf
%%write:
    mov eax, ebx
%if %1
    not eax
%endif
    mov [edi], eax
    add ebx, 0x9e3779b9
    add edi, STEP_BYTES
    cmp edi, 0x800000
    jb %%write
    cmp ebx, END_PATTERN
    jne count_bad
%if %1
    send_text 'W1'
%else
    send_text 'W0'
%endif
    ; No memory commands from the CPU while the refresh timer runs.
    mov ecx, DELAY_COUNT
%%pause:
    dec ecx
    jnz %%pause
    xor edi, edi
    mov ebx, 0x13579bdf
%%read:
    mov eax, [edi]
%if %1
    not ebx
%endif
    cmp eax, ebx
    jne memory_bad
%if %1
    not ebx
%endif
    add ebx, 0x9e3779b9
    add edi, STEP_BYTES
    cmp edi, 0x800000
    jb %%read
    cmp ebx, END_PATTERN
    jne count_bad
%if %1
    send_text 'R1'
%else
    send_text 'R0'
%endif
%endmacro

%macro dump_hex 1
    mov ecx, 8
%%next:
    rol %1, 4
    mov eax, %1
    and al, 15
    cmp al, 10
    jb %%digit
    add al, 7
%%digit:
    add al, '0'
    mov ah, al
    send_byte ah
    dec ecx
    jnz %%next
    send_byte 32
%endmacro

%ifdef SDRAM_SHORT
    send_text 'SHORT'
%else
    send_text 'SDRAM 8M'
%endif
    sweep 0
    sweep 1

    ; Check all byte enables, including a dword spanning banks 0 and 1.
    mov edi, 0x1ffffc
    mov dword [edi], 0x11223344
    mov dword [edi+4], 0x55667788
    mov dword [edi+3], 0xaabbccdd
    mov eax, [edi]
    mov ebx, 0xdd223344
    cmp eax, ebx
    jne memory_bad
    add edi, 4
    mov eax, [edi]
    mov ebx, 0x55aabbcc
    cmp eax, ebx
    jne memory_bad
    mov edi, 0x7ffffc
    mov dword [edi], 0x12345678
    mov byte [edi+3], 0x9a
    mov eax, [edi]
    mov ebx, 0x9a345678
    cmp eax, ebx
    jne memory_bad
    send_text 'DQM OK'
    jmp memory_ok
count_bad:
    send_text 'COUNT FAIL'
    hlt
memory_bad:
    mov esi, eax
    send_text 'FAIL'
    dump_hex edi
    dump_hex ebx
    dump_hex esi
    send_byte 13
    send_byte 10
    hlt
memory_ok:
