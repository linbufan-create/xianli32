; XL33 supplies flat addressing and ESP=0x800000. Keep the i386 call site aligned.
bits 32
section .start progbits alloc exec nowrite
global _start
extern __bss_start, __bss_end, main
_start:
    mov edi,__bss_start
    xor eax,eax
.clear:
    cmp edi,__bss_end
    jae .run
    mov [edi],eax
    add edi,4
    jmp .clear
.run:
    call main
    test eax,eax
    jnz .error
    hlt
.error:
    ud2
