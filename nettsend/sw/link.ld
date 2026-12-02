OUTPUT_ARCH("riscv")
ENTRY(_start)

MEMORY
{
    itcm (rx) : ORIGIN = 0xaaaaa000, LENGTH = 16K
    dtcm (rw) : ORIGIN = 0xaaab0000, LENGTH = 32K
}

PHDRS
{
    text PT_LOAD FLAGS(5);
    data PT_LOAD FLAGS(6);
}

_packet_image = ORIGIN(dtcm) + 0x7000;
_packet_limit = _packet_image + 0x100;
_stack_top = ORIGIN(dtcm) + LENGTH(dtcm);
_stack_bottom = _stack_top - 0x800;

SECTIONS
{
    .text : {
        KEEP(*(.text.start))
        *(.text .text.*)
    } > itcm :text

    .rodata : {
        *(.rodata .rodata.* .srodata .srodata.*)
    } > dtcm :data

    .data : {
        *(.data .data.* .sdata .sdata.*)
    } > dtcm :data

    .bss (NOLOAD) : ALIGN(4) {
        _sbss = .;
        *(.bss .bss.* .sbss .sbss.*)
        *(COMMON)
        . = ALIGN(4);
        _ebss = .;
    } > dtcm :data

    ASSERT(_ebss <= _packet_image, "DTCM sections overlap runtime packet storage")
    ASSERT(_packet_limit <= _stack_bottom, "runtime packet storage overlaps stack")
}
