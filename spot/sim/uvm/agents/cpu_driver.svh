class cpu_driver extends uvm_driver #(cpu_packet);
    `uvm_component_utils(cpu_driver)
    virtual cpu_if vif;

    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db#(virtual cpu_if)::get(this, "", "vif", vif))
            `uvm_fatal("NOVIF", "cpu_if was not configured")
    endfunction

    task run_phase(uvm_phase phase);
        cpu_packet packet;
        bit released;
        vif.pkt_valid = 0;
        vif.pkt_len = 0;
        wait (vif.rst === 1'b0);
        forever begin
            seq_item_port.get_next_item(packet);
            if (packet.bytes.size() == 0 || packet.bytes.size() > 256)
                `uvm_fatal("SIZE", "Smoke packet must contain 1..256 bytes")

            @(negedge vif.clk);
            foreach (packet.bytes[i])
                vif.packet_bytes[i] = packet.bytes[i];
            vif.pkt_len = 16'(packet.bytes.size());
            vif.pkt_valid = 1;
            released = 0;
            for (int cycle = 0; cycle < 500; cycle++) begin
                @(vif.monitor_cb);
                if (!vif.monitor_cb.rst && vif.monitor_cb.pkt_pop === 1'b1) begin
                    released = 1;
                    break;
                end
            end
            if (!released)
                `uvm_fatal("TIMEOUT", "CPU did not release the packet in 500 cycles")
            @(negedge vif.clk);
            vif.pkt_valid = 0;
            vif.pkt_len = 0;
            seq_item_port.item_done();
        end
    endtask
endclass
