ENTRY(start32)
SECTIONS {
  . = 0x200000;
  /* three parts, each on pages of its own: code, constants, data (protect_kernel in kernel.c) */
  __text_start = .;
  .text : { KEEP(*(.multiboot)) KEEP(*(.boot)) KEEP(*(.init)) *(.text .text.*) KEEP(*(.fini)) }
  . = ALIGN(4096);
  __text_end = .;
  .rodata : { *(.rodata .rodata.*) *(.eh_frame*) *(.gcc_except_table*) }
  .init_array : { PROVIDE_HIDDEN(__init_array_start = .); KEEP(*(SORT(.init_array.*))) KEEP(*(.init_array .ctors)) PROVIDE_HIDDEN(__init_array_end = .); }
  .fini_array : { PROVIDE_HIDDEN(__fini_array_start = .); KEEP(*(.fini_array*)) PROVIDE_HIDDEN(__fini_array_end = .); }
  . = ALIGN(4096);
  __rodata_end = .;
  __tdata_start = .;
  .tdata : { *(.tdata .tdata.*) }
  __tdata_end = __tdata_start + SIZEOF(.tdata);
  .tbss : { *(.tbss .tbss.*) *(.tcommon) }
  __tbss_end = ALIGN(__tdata_end, ALIGNOF(.tbss)) + SIZEOF(.tbss);
  .data : { *(.data.rel.ro*) *(.got*) *(.data .data.*) }
  .bss : { *(.bss .bss.*) *(COMMON) }
  _end = .;
  /DISCARD/ : { *(.note*) *(.comment) }
}
