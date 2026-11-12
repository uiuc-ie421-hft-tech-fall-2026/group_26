OUTPUT_ARCH("riscv")
ENTRY(_start)

/*
 * TCM map (chunk 2 software proposal for Ethan):
 *   I-TCM 16 KiB  0xAAAAA000 .. 0xAAAADFFF  (.text)
 *   D-TCM 32 KiB  0xAAAAE000 .. 0xAAAB5FFF
 *     .rodata/.data/.bss from D-TCM base
 *     .rx_frames 4 KiB at 0xAAAB2000
 *     .mailbox   1 KiB at 0xAAAB3000
 *     stack top           0xAAAB6000
 */
MEMORY
{
    itcm (rx)      : ORIGIN = 0xaaaaa000, LENGTH = 16K
    dtcm (rw)      : ORIGIN = 0xaaaae000, LENGTH = 16K
    rx_frames (rw) : ORIGIN = 0xaaab2000, LENGTH = 4K
    mailbox (rw)   : ORIGIN = 0xaaab3000, LENGTH = 1K
    stack_res (rw) : ORIGIN = 0xaaab3400, LENGTH = 0x2C00
}

SECTIONS
{
    .text : {
        *(.text.start)
        *(.text*)
    } > itcm

    .rodata : {
        *(.rodata*)
    } > dtcm

    .data : {
        *(.data*)
    } > dtcm

    .bss : {
        _sbss = .;
        *(.bss*)
        *(COMMON)
        _ebss = .;
    } > dtcm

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

    _stack_top = ORIGIN(stack_res) + LENGTH(stack_res);
}
