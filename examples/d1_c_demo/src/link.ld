/* Flat ring0 image: code starts at physical 0; boot stub first. */
OUTPUT_FORMAT("elf32-i386")
OUTPUT_ARCH(i386)
ENTRY(_start)

SECTIONS
{
    . = 0x00000000;
    .text : {
        *(.text.boot)
        *(.text .text.*)
    }
    .rodata : ALIGN(16) {
        *(.rodata .rodata.*)
    }
    .data : ALIGN(16) {
        *(.data .data.*)
    }
    __bss_start = .;
    .bss : ALIGN(16) {
        *(.bss .bss.*)
        *(COMMON)
    }
    __bss_end = .;
    _end = .;
    _stack_top = 0x0003F000;   /* baseline bring-up RAM: 0x00000..0x3FFFF */
    /DISCARD/ : {
        *(.comment)
        *(.note .note.*)
        *(.eh_frame .eh_frame_hdr)
    }
}
