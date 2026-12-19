/*
 * Minimal platform adapter for D1: the baseline harness enters the image at
 * physical 0 in 16-bit real mode (DS=ES=SS=CS=0, IF=0). Set up a flat GDT,
 * enter ring0 32-bit protected mode, switch to a C stack, call c_main, HLT.
 * No algorithm lives here.
 */
    .intel_syntax noprefix
    .section .text.boot, "ax", @progbits
    .code16
    .global _start
_start:
    cli
    xor     ax, ax
    mov     ds, ax
    mov     es, ax
    mov     ss, ax
    mov     sp, 0x7000
    lgdt    [gdt_desc]
    mov     eax, cr0
    or      eax, 1
    mov     cr0, eax
    /* 32-bit far jump: EA <off32> <sel16> with operand-size prefix */
    .byte   0x66, 0xEA
    .long   _start32
    .word   0x0008

    .code32
_start32:
    mov     ax, 0x10
    mov     ds, ax
    mov     es, ax
    mov     fs, ax
    mov     gs, ax
    mov     ss, ax
    mov     esp, offset _stack_top
    xor     ebp, ebp
    cld
    /* Zero .bss so the image does not depend on pre-existing RAM contents. */
    mov     edi, offset __bss_start
    mov     ecx, offset __bss_end
    sub     ecx, edi
    xor     eax, eax
    rep     stosb
    call    c_main
hang:
    hlt
    jmp     hang

    .balign 8
gdt:
    .quad   0x0000000000000000   /* null */
    .quad   0x00CF9A000000FFFF   /* 0x08: ring0 code, flat 4 GiB */
    .quad   0x00CF92000000FFFF   /* 0x10: ring0 data, flat 4 GiB */
gdt_desc:
    .word   3 * 8 - 1
    .long   gdt
