if {$argc < 6} {
    error "Usage: package_xo.tcl <fpga-part> <build-dir> <mem-dir> <source-mac> <peer-mac> <rtl-files...>"
}

lassign $argv part build mem source_mac peer_mac
set kernel nettsend_cmac_kernel
set ip_dir [file join $build packaged_ip]
set images [list [file join $mem nettsend_itcm.mem] [file join $mem nettsend_dtcm.mem]]
foreach image $images {
    if {![file isfile $image] || [file size $image] == 0} {
        error "Missing firmware image $image. Run make cmac-images or upload the custom RAM images."
    }
}

foreach var {source_mac peer_mac} {
    set mac [string tolower [string map {: ""} [set $var]]]
    if {![regexp {^[0-9a-f][02468ace][0-9a-f]{10}$} $mac] || $mac eq "000000000000"} {
        error "Set CMAC_SOURCE_MAC and CMAC_PEER_MAC to the lab's unicast Ethernet addresses"
    }
    set $var $mac
}
if {$source_mac eq $peer_mac} {
    error "CMAC_SOURCE_MAC and CMAC_PEER_MAC must be different"
}
set config [file join $build nettsend_cmac_config.sv]
set file [open $config w]
puts $file "package nettsend_cmac_config;"
puts $file "    localparam logic \[47:0\] CMAC_SOURCE_MAC = 48'h$source_mac;"
puts $file "    localparam logic \[47:0\] CMAC_PEER_MAC = 48'h$peer_mac;"
puts $file "endpackage"
close $file

create_project -force $kernel [file join $build vivado_project] -part $part
add_files -norecurse [concat [list $config] [lrange $argv 5 end]]
read_mem {*}$images
set_property top $kernel [current_fileset]
update_compile_order -fileset sources_1

ipx::package_project -root_dir $ip_dir -vendor nettsend.local -library rtl \
    -taxonomy /KernelIP -import_files -set_current true
set core [ipx::current_core]
set_property display_name {NettSend CMAC packet processing} $core
set_property description {Processes raw Ethernet frames from AMD VNx and serializes NettSend tickets} $core
set_property sdx_kernel true $core
set_property sdx_kernel_type rtl $core
set_property ipi_drc {ignore_freq_hz true} $core
set_property vitis_drc {ctrl_protocol user_managed} $core

foreach bus {S_AXI_CONTROL S_AXIS_RX M_AXIS_TX} {
    if {[llength [ipx::get_bus_interfaces $bus -of_objects $core]] != 1} {
        error "IP packager did not recognize $bus"
    }
    ipx::associate_bus_interfaces -busif $bus -clock ap_clk $core
}
set axi [ipx::get_bus_interfaces S_AXI_CONTROL -of_objects $core]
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
    FIRST_SEQ_LO      0x08 read-write
    FIRST_SEQ_HI      0x0c read-write
    RX_FRAMES         0x10 read-only
    TX_FRAMES         0x14 read-only
    FEED_FAULT        0x18 read-only
    CPU_FAULT         0x1c read-only
    CPU_FAULT_PC      0x20 read-only
    EXIT_STATUS       0x24 read-only
    FIRST_INGRESS_LO  0x28 read-only
    FIRST_INGRESS_HI  0x2c read-only
    FIRST_LAUNCH_LO   0x30 read-only
    FIRST_LAUNCH_HI   0x34 read-only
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
