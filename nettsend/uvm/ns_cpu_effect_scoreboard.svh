// Correlate external bus/packet effects with retirement and independently
// compute every implemented legacy packet instruction's result.
class ns_cpu_effect_scoreboard extends uvm_component;
    `uvm_component_utils(ns_cpu_effect_scoreboard)
    virtual ns_cpu_if vif;
    uvm_analysis_imp_mem #(ns_memory_event, ns_cpu_effect_scoreboard) mem_ap;
    uvm_analysis_imp_pkt #(ns_packet_event, ns_cpu_effect_scoreboard) pkt_ap;
    uvm_analysis_imp_ret #(ns_retire_item, ns_cpu_effect_scoreboard) retire_ap;
    ns_memory_event mem_completed[$];
    ns_packet_event pkt_completed[$];
    int unsigned reference_frame;

    function new(string name, uvm_component parent);
        super.new(name, parent);
        mem_ap = new("mem_ap", this);
        pkt_ap = new("pkt_ap", this);
        retire_ap = new("retire_ap", this);
    endfunction
    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db#(virtual ns_cpu_if)::get(this, "", "vif", vif))
            `uvm_fatal("NOVIF", "effect scoreboard requires ns_cpu_if")
    endfunction
    task run_phase(uvm_phase phase);
        forever begin
            @(posedge vif.clk);
            if (vif.rst) begin
                mem_completed.delete();
                pkt_completed.delete();
                reference_frame = 0;
            end
        end
    endtask
    function void write_mem(ns_memory_event item);
        if (!item.error) mem_completed.push_back(item);
    endfunction
    function void write_pkt(ns_packet_event item);
        pkt_completed.push_back(item);
    endfunction
    function void write_ret(ns_retire_item tr);
        ns_memory_event mem;
        ns_packet_event pkt;
        logic [31:0] expected;
        int unsigned offset;
        bit is_packet, is_read, is_pop;
        if (tr.mem_complete) begin
            if (mem_completed.size() == 0) begin
                `uvm_error("MEM_MISSING", $sformatf("retired memory op %0d without bus completion", tr.order))
            end else begin
                mem = mem_completed.pop_front();
                if (tr.mem_addr !== mem.addr || tr.mem_rmask !== mem.rmask ||
                    tr.mem_wmask !== mem.wmask ||
                    (|mem.wmask && tr.mem_write_data !== mem.wdata) ||
                    (|mem.rmask && tr.mem_read_data !== mem.rdata))
                    `uvm_error("MEM_MISMATCH", $sformatf("bus and retirement disagree at order %0d", tr.order))
            end
        end
        is_packet = tr.inst[6:0] == 7'h0b;
        if (!is_packet) begin
            if (tr.pkt_read || tr.pkt_pop)
                `uvm_error("PKT_TRACE", $sformatf("non-packet instruction %0d has packet effect", tr.order))
            return;
        end
        is_read = tr.inst[14:12] <= 3'd2;
        is_pop = tr.inst[14:12] == 3'd5;
        if (tr.pkt_read != is_read || tr.pkt_pop != is_pop)
            `uvm_error("PKT_TRACE", $sformatf("packet flags disagree at order %0d", tr.order))
        if (is_read || is_pop) begin
            if (pkt_completed.size() == 0) begin
                `uvm_error("PKT_MISSING", $sformatf("packet op %0d without execution event", tr.order))
            end else begin
                pkt = pkt_completed.pop_front();
                if (pkt.order != tr.order || pkt.read_event != is_read || pkt.pop_event != is_pop ||
                    tr.pkt_offset[15:0] != pkt.addr)
                    `uvm_error("PKT_MISMATCH", $sformatf("packet event and retirement disagree at order %0d", tr.order))
            end
        end
        offset = int'(tr.pkt_offset[15:0]);
        expected = 0;
        case (tr.inst[14:12])
            3'd0: expected = {24'd0, vif.packet_byte(reference_frame, offset)};
            3'd1: expected = {16'd0, vif.packet_byte(reference_frame, offset),
                              vif.packet_byte(reference_frame, offset + 1)};
            3'd2: expected = {vif.packet_byte(reference_frame, offset),
                              vif.packet_byte(reference_frame, offset + 1),
                              vif.packet_byte(reference_frame, offset + 2),
                              vif.packet_byte(reference_frame, offset + 3)};
            3'd3: expected = (reference_frame < vif.packet_count) ? 32'd1 : 32'd0;
            3'd4: expected = (reference_frame < vif.packet_count) ?
                              vif.packet_lengths[reference_frame] : 32'd0;
            default: ;
        endcase
        if (!is_pop && tr.inst[11:7] != 0 &&
            (!tr.reg_write || tr.rd_data !== expected))
            `uvm_error("PKT_RESULT", $sformatf("packet result at order %0d: got %08x expected %08x",
                                             tr.order, tr.rd_data, expected))
        if (is_pop && tr.reg_write)
            `uvm_error("PKT_POP", $sformatf("POP wrote a register at order %0d", tr.order))
        if (is_pop && reference_frame < vif.packet_count) reference_frame++;
    endfunction
    function void check_phase(uvm_phase phase);
        super.check_phase(phase);
        if (mem_completed.size() != 0)
            `uvm_error("MEM_ORPHAN", $sformatf("%0d completed memory operations never retired", mem_completed.size()))
        if (pkt_completed.size() != 0)
            `uvm_error("PKT_ORPHAN", $sformatf("%0d packet events never retired", pkt_completed.size()))
    endfunction
endclass
