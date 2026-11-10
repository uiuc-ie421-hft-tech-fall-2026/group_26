class cpu_smoke_sequence extends uvm_sequence #(cpu_packet);
    `uvm_object_utils(cpu_smoke_sequence)

    function new(string name = "cpu_smoke_sequence");
        super.new(name);
    endfunction

    task body();
        cpu_packet packet = cpu_packet::type_id::create("packet");
        start_item(packet);
        // Minimal synthetic 36-byte ITCH A message; price is at message offset 32.
        packet.bytes = new[36];
        foreach (packet.bytes[i]) packet.bytes[i] = 0;
        packet.bytes[0] = 8'h41;
        packet.bytes[19] = 8'h53; // Sell side.
        packet.bytes[23] = 8'd100; // Shares, big-endian.
        packet.bytes[32] = 8'h00;
        packet.bytes[33] = 8'h00;
        packet.bytes[34] = 8'h27;
        packet.bytes[35] = 8'h10; // Price = 10000.
        finish_item(packet);
    endtask
endclass
