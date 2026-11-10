class cpu_packet extends uvm_sequence_item;
    `uvm_object_utils(cpu_packet)

    byte unsigned bytes[];

    function new(string name = "cpu_packet");
        super.new(name);
    endfunction
endclass
