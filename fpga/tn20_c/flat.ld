OUTPUT_FORMAT(elf32-i386)
ENTRY(_start)
MEMORY {
  ram (rwx) : ORIGIN = 0x2000, LENGTH = 0x7ee000
}
SECTIONS {
  .text : { KEEP(*(.start)) *(.text .text.*) } > ram
  .rodata : { *(.rodata .rodata.*) } > ram
  .data : { *(.data .data.*) } > ram
  .bss (NOLOAD) : ALIGN(4) {
    __bss_start = .;
    *(.bss .bss.*) *(COMMON)
    . = ALIGN(4);
    __bss_end = .;
  } > ram
  /DISCARD/ : { *(.comment .note* .eh_frame* .llvm_addrsig) }
}
ASSERT(_start == 0x2000, "Wrong XL33 entry")
ASSERT(__bss_end <= 0x7f0000, "Image overlaps the stack")
