class ns_rx_random_sequence extends uvm_sequence #(ns_rx_frame_item);
    `uvm_object_utils(ns_rx_random_sequence)
    int unsigned seed = 1;
    int unsigned frame_count = 9;
    function new(string name = "ns_rx_random_sequence"); super.new(name); endfunction

    task body();
        ns_rx_frame_item item;
        logic [63:0] next_sequence;
        next_sequence = 100;
        for (int unsigned n = 0; n < frame_count; n++) begin
            int signed forced_kind;
            forced_kind = -1;
            case (n)
                0, 1: forced_kind = int'(RX_VALID);
                2: forced_kind = int'(RX_UNSUPPORTED);
                3: forced_kind = int'(RX_FOREIGN);
                default: ;
            endcase
            item = ns_rx_frame_item::type_id::create($sformatf("rx_frame_%0d", n));
            start_item(item);
            item.choose(seed ^ (32'h9e37_79b9 * (n + 1)), next_sequence, forced_kind);
            if (item.kind == RX_VALID) next_sequence += 64'(item.message_count);
            finish_item(item);
        end

        // End with an IP-checksum fault after the valid and non-fault outcomes.
        item = ns_rx_frame_item::type_id::create("bad_ip_checksum");
        start_item(item);
        item.choose(seed ^ 32'hbad0_cafe, next_sequence, int'(RX_BAD_CHECKSUM));
        finish_item(item);
    endtask
endclass
