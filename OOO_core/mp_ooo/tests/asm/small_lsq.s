.section .text
.globl _start
_start:
li x1,  1       #Initialize values
li x2,  2
li x3,  3
li x4,  4
li x5,  5
li x6,  6
li x7,  7
li x8,  8
li x9,  9
li x10, 10
li x11, 11
li x12, 12
li x13, 13
li x14, 14
li x15, 15
li x16, 16
li x17, 17
li x18, 18
li x19, 19
li x20, 20
li x21, 21
li x22, 22
li x23, 23
li x24, 24
li x25, 25
li x26, 26
li x27, 27
li x28, 28
li x29, 29

# x30 unused by generator — leave free or use as scratch
# x31 = base address for all store instructions
la x31, mem1
sh x18, 2(x31)
lb x18, mem1
lw x5, mem1
sub x29, x9, x5
sub x6, x26, x17
slt x16, x15, x5
lb x25, mem2
lbu x14, mem5
sh x10, 2(x31)
sw x25, 0(x31)
auipc x27, 392044
sw x0, 0(x31)
lhu x26, mem3
add x24, x6, x3
auipc x16, 191546
sb x23, 9(x31)
slt x16, x25, x28
slt x29, x0, x16
or x24, x20, x8
ori x5, x29, -791
lw x2, mem1
sb x4, 9(x31)
sh x21, 2(x31)
slt x0, x2, x24
xor x8, x3, x1
sub x0, x14, x19
sh x16, 0(x31)
srli x8, x16, 21
addi x19, x29, -1327
and x11, x12, x23
lui x22, 879113
lh x4, mem5
sw x20, 4(x31)
sltu x6, x22, x1
sb x28, 9(x31)
auipc x17, 93510
sh x3, 4(x31)
sw x24, 0(x31)
srli x6, x29, 19
sh x20, 4(x31)
lhu x8, mem3
sw x11, 4(x31)
lui x10, 744660
addi x25, x8, -1011
lb x17, mem10
sb x22, 4(x31)
xori x28, x13, 934
slti x8, x26, 1497
slt x2, x21, x6
sb x6, 2(x31)
slti x0, x0, -256 # this is the magic instruction to end the simulation
nop               # preventing fetching illegal instructions
nop
nop
nop
nop

.section .data
.align 4
mem_section:
mem1: .byte 0x01
mem2: .byte 0x02
mem3: .byte 0x03
mem4: .byte 0x04
mem5: .byte 0x05
mem6: .byte 0x06
mem7: .byte 0x07
mem8: .byte 0x08
mem9: .byte 0x09
mem10: .byte 0x0a
