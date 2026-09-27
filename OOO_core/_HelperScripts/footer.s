slti x0, x0, -256 # this is the magic instruction to end the simulation
nop               # preventing fetching illegal instructions
nop
nop
nop
nop

.section .data
.align 4
mem_section:
