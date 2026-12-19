.section .text
.globl __wrap_main
.type __wrap_main, @function
__wrap_main:
    addi sp, sp, -16
    sw ra, 12(sp)
    call __real_main
    # The FPGA wrapper observes this store at retirement.
    la t0, _u55c_exit_mailbox
    sw a0, 0(t0)
    lw ra, 12(sp)
    addi sp, sp, 16
    ret
.size __wrap_main, .-__wrap_main
