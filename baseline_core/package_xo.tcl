if {$argc != 1} {
    error "Usage: vivado -mode batch -source package_xo.tcl -tclargs <fpga-part>"
}

set root [file dirname [file normalize [info script]]]
set build [file join $root build]
set part [lindex $argv 0]
set kernel baseline_core_kernel
set ip_dir [file join $build packaged_ip]
set rtl [file join $root rtl]
set images [list [file join $build baseline_itcm.mem] [file join $build baseline_dtcm.mem]]

create_project -force baseline_core [file join $build vivado_project] -part $part
add_files -norecurse [list \
    [file join $rtl pkg types.sv] \
    [file join $rtl regfile.sv] \
    [file join $rtl cpu_pipeline.sv] \
    [file join $root .. nettsend rtl memory tcm_bank.sv] \
    [file join $rtl ${kernel}.sv]]
read_mem {*}$images
set_property top $kernel [current_fileset]
update_compile_order -fileset sources_1

ipx::package_project -root_dir $ip_dir -vendor nettsend.local -library rtl \
    -taxonomy /KernelIP -import_files -set_current true
set core [ipx::current_core]
set_property sdx_kernel true $core
set_property sdx_kernel_type rtl $core
set_property ipi_drc {ignore_freq_hz true} $core
set_property vitis_drc {ctrl_protocol user_managed} $core

set axi [ipx::get_bus_interfaces S_AXI_CONTROL -of_objects $core]
if {[llength $axi] != 1} {
    error "IP packager must find the S_AXI_CONTROL interface"
}
ipx::associate_bus_interfaces -busif S_AXI_CONTROL -clock ap_clk $core

set map [ipx::get_memory_maps S_AXI_CONTROL -of_objects $core]
if {[llength $map] == 0} {
    set map [ipx::add_memory_map S_AXI_CONTROL $core]
}
set_property slave_memory_map_ref S_AXI_CONTROL $axi

set block [ipx::get_address_blocks -of_objects $map]
if {[llength $block] == 0} {
    set block [ipx::add_address_block registers $map]
}
set_property range 65536 $block
set_property width 32 $block

foreach {name offset access} {
    COMMAND        0x00 write-only
    STATUS         0x04 read-only
    BEST_BID       0x08 read-only
    HANDLER_CYCLES 0x0c read-only
    RETIRED        0x10 read-only
    EXIT_STATUS    0x14 read-only
    ELAPSED        0x18 read-only
} {
    ipx::add_register $name $block
    set reg [ipx::get_registers $name -of_objects $block]
    set_property address_offset $offset $reg
    set_property size 32 $reg
    set_property access $access $reg
}

ipx::check_integrity $core
ipx::save_core $core
package_xo -force -xo_path [file join $build ${kernel}.xo] -kernel_name $kernel \
    -ctrl_protocol user_managed -ip_directory $ip_dir
