ENTRY(start)

SECTIONS {
  . = 0x1000000;

  /* machine code */
  .text :{
    KEEP(*(.text.start));
    *(.text .text.*);
  }

  /* read_only data */
  .rodata : ALIGN(4) {
    *(.rodata .rodata.*);
  }
  .data : ALIGN(4) {
    *(.data .data.*);
  }

  .bss : ALIGN(4) {
    *(.bss .bss.*);


    . = ALIGN(16);
    . += 64 * 1024; /* 64KB */
    __stack_top = .;

    ASSERT(. < 0x1800000, "too large executable");
  }
}
