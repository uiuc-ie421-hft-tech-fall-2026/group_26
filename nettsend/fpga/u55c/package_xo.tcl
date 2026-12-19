if {$argc < 3} {
    error "Usage: package_xo.tcl <fpga-part> <build-directory> <rtl-files...>"
}

lassign $argv part build
set kernel nettsend_u55c_kernel
set ip_dir [file join $build packaged_ip]
set images [list [file join $build nettsend_itcm.mem] [file join $build nettsend_dtcm.mem]]
foreach image $images {
    if {![file isfile $image] || [file size $image] == 0} {
        error "Missing memory image $image. Run make u55c-images or upload the images first."
    }
}

create_project -force $kernel [file join $build vivado_project] -part $part
add_files -norecurse [lrange $argv 2 end]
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
    COMMAND           0x00 write-only
    STATUS            0x04 read-only
    RX_LENGTH         0x08 read-write
    TX_LENGTH         0x0c read-only
    FEED_FAULT        0x10 read-only
    EXIT_STATUS       0x14 read-only
    FIRST_SEQUENCE_LO 0x18 read-write
    FIRST_SEQUENCE_HI 0x1c read-write
    INGRESS_LO        0x20 read-only
    INGRESS_HI        0x24 read-only
    LAUNCH_LO         0x28 read-only
    LAUNCH_HI         0x2c read-only
    CPU_FAULT         0x30 read-only
    CPU_FAULT_PC      0x34 read-only
    CPU_FAULT_VALUE   0x38 read-only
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
