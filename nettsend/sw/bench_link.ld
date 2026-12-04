OUTPUT_ARCH("riscv")
ENTRY(_start)

MEMORY
{
    ram (rwx) : ORIGIN = 0xaaaaa000, LENGTH = 56K
    mailbox (rw) : ORIGIN = 0xaaaae000, LENGTH = 8K
}

SECTIONS
{
    .text : {
        *(.text.start)
        *(.text*)
    } > ram

    .rodata : {
        *(.rodata*)
    } > ram

    .data : {
        *(.data*)
    } > ram

    .bss : {
        _sbss = .;
        *(.bss*)
        *(COMMON)
        _ebss = .;
    } > ram

    . = ALIGN(16);
    _stack_top = ORIGIN(ram) + LENGTH(ram);

    .mailbox : {
        _mailbox_start = .;
        *(.mailbox*)
        _mailbox_end = .;
    } > mailbox
}
