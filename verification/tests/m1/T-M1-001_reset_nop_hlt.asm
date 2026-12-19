; T-M1-001: reset vector fetch, NOP, HLT commit semantics.
; ROM image layout: 64KB at reset linear base 0xFFFF0000.
bits 16
org 0
times 0xF000 db 0
start:
    nop
    nop
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
