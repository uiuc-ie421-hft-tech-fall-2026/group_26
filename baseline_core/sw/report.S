.section .text
.globl __wrap_main
.type __wrap_main, @function
__wrap_main:
    addi sp, sp, -16
    sw ra, 12(sp)

    # Reset the workload's startup sentinel for each host-triggered run.
    la t0, workload_status
    li t1, -1
    sw t1, 0(t0)
    call __real_main

    # The final status write completes the kernel.
    li t0, 0x40001000
    la t1, best_bid_price
    lw t1, 0(t1)
    sw t1, 0(t0)
    la t1, total_cycles
    lw t1, 0(t1)
    sw t1, 4(t0)
    rdinstret t1
    sw t1, 8(t0)
    sw a0, 12(t0)

    lw ra, 12(sp)
    addi sp, sp, 16
    ret
.size __wrap_main, .-__wrap_main
