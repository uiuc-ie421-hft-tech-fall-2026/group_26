OUTPUT_ARCH("riscv")
ENTRY(_start)

/* Cache / unified DRAM map. Reset PC 0xaaaaa000. */
MEMORY
{
    ram (rwx)      : ORIGIN = 0xaaaaa000, LENGTH = 52K
    rx_frames (rw) : ORIGIN = 0xaaaad000, LENGTH = 4K
    mailbox (rw)   : ORIGIN = 0xaaaae000, LENGTH = 4K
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

    .rx_frames (NOLOAD) : {
        _rx_frames_start = .;
        . = . + 4K;
        _rx_frames_end = .;
    } > rx_frames

    .mailbox (NOLOAD) : {
        _mailbox_start = .;
        *(.mailbox*)
        _mailbox_end = .;
    } > mailbox
}
