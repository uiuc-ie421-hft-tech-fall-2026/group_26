class ns_cpu_coverage extends uvm_subscriber #(ns_retire_item);
    `uvm_component_utils(ns_cpu_coverage)
    virtual ns_cpu_if vif;
    int unsigned i_wait, d_wait;
    bit was_halted, was_reset, prior_i_pending, prior_d_pending;
    logic [63:0] last_cycle, last_instret;

    covergroup retire_cg with function sample(bit [6:0] opcode, bit [2:0] funct3,
                                               bit redirected, bit [4:0] rd);
        option.per_instance = 1;
        op: coverpoint opcode {
            bins lui = {7'h37}; bins auipc = {7'h17}; bins jal = {7'h6f};
            bins jalr = {7'h67}; bins branch = {7'h63}; bins load = {7'h03};
            bins store = {7'h23}; bins immediate = {7'h13}; bins regop = {7'h33};
            bins packet = {7'h0b}; bins fence = {7'h0f}; bins csr = {7'h73};
        }
        branch_kind: coverpoint funct3 iff (opcode == 7'h63) {
            bins beq = {0}; bins bne = {1}; bins blt = {4};
            bins bge = {5}; bins bltu = {6}; bins bgeu = {7};
        }
        branch_direction: coverpoint redirected iff (opcode == 7'h63) {
            bins not_taken = {0}; bins taken = {1};
        }
        branch_cross: cross branch_kind, branch_direction;
        load_kind: coverpoint funct3 iff (opcode == 7'h03) {
            bins lb = {0}; bins lh = {1}; bins lw = {2}; bins lbu = {4}; bins lhu = {5};
        }
        store_kind: coverpoint funct3 iff (opcode == 7'h23) {
            bins sb = {0}; bins sh = {1}; bins sw = {2};
        }
        destination: coverpoint rd { bins zero = {0}; bins nonzero = {[1:31]}; }
        packet_kind: coverpoint funct3 iff (opcode == 7'h0b) {
            bins byte_read = {0}; bins half_read = {1}; bins word_read = {2};
            bins valid = {3}; bins length = {4}; bins pop = {5};
        }
    endgroup

    covergroup packet_offset_cg with function sample(bit [2:0] kind, bit [15:0] offset);
        option.per_instance = 1;
        width: coverpoint kind { bins byte_read = {0}; bins half_read = {1}; bins word_read = {2}; }
        location: coverpoint offset {
            bins first = {0}; bins unaligned = {[1:3]}; bins body = {[4:1517]};
            bins end_of_ethernet = {[1518:2047]}; bins beyond = {[2048:$]};
        }
        width_location: cross width, location;
    endgroup

    covergroup wait_cg with function sample(bit is_data, int unsigned wait_cycles);
        option.per_instance = 1;
        channel: coverpoint is_data { bins instruction = {0}; bins data = {1}; }
        delay: coverpoint wait_cycles { bins short_wait = {[0:2]}; bins medium_wait = {[3:8]}; bins long_wait = {[9:$]}; }
        channel_delay: cross channel, delay;
    endgroup

    covergroup fault_cg with function sample(bit [2:0] code);
        option.per_instance = 1;
        fault: coverpoint code { bins illegal = {1}; bins csr = {2}; bins alignment = {3}; bins bus = {4}; }
    endgroup

    covergroup reset_cg with function sample(bit i_pending, bit d_pending);
        option.per_instance = 1;
        fetch: coverpoint i_pending { bins idle = {0}; bins outstanding = {1}; }
        memory_access: coverpoint d_pending { bins idle = {0}; bins outstanding = {1}; }
        concurrent_requests: cross fetch, memory_access;
    endgroup

    covergroup rollover_cg with function sample(bit instret);
        option.per_instance = 1;
        counter: coverpoint instret { bins cycle = {0}; bins retired_instructions = {1}; }
    endgroup

    function new(string name, uvm_component parent);
        super.new(name, parent);
        retire_cg = new(); packet_offset_cg = new(); wait_cg = new(); fault_cg = new();
        reset_cg = new(); rollover_cg = new();
    endfunction
    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db#(virtual ns_cpu_if)::get(this, "", "vif", vif))
            `uvm_fatal("NOVIF", "ns_cpu_if was not configured")
    endfunction
    function void write(ns_retire_item tr);
        retire_cg.sample(tr.inst[6:0], tr.inst[14:12], tr.next_pc != tr.pc + 32'd4,
                         tr.reg_write ? tr.rd : 0);
        if (tr.inst[6:0] == 7'h0b && tr.inst[14:12] <= 2)
            packet_offset_cg.sample(tr.inst[14:12], tr.pkt_offset[15:0]);
    endfunction
    task run_phase(uvm_phase phase);
        forever begin
            @(posedge vif.clk);
            if (vif.rst) begin
                if (!was_reset) reset_cg.sample(prior_i_pending, prior_d_pending);
                i_wait = 0; d_wait = 0; was_halted = 0;
            end else begin
                if (vif.imem_resp) begin wait_cg.sample(0, i_wait); i_wait = 0; end
                else if (|vif.imem_rmask) i_wait++;
                if (vif.dmem_resp) begin wait_cg.sample(1, d_wait); d_wait = 0; end
                else if (|vif.dmem_rmask || |vif.dmem_wmask) d_wait++;
                if (vif.halted && !was_halted) fault_cg.sample(vif.fault_code);
                was_halted = vif.halted;
                if (!was_reset && last_cycle[31:0] == 32'hffffffff && vif.cycle_count[31:0] == 0)
                    rollover_cg.sample(0);
                if (!was_reset && last_instret[31:0] == 32'hffffffff && vif.instret_count[31:0] == 0)
                    rollover_cg.sample(1);
            end
            was_reset = vif.rst;
            prior_i_pending = (|vif.imem_rmask) && !vif.imem_resp;
            prior_d_pending = (|vif.dmem_rmask || |vif.dmem_wmask) && !vif.dmem_resp;
            last_cycle = vif.cycle_count; last_instret = vif.instret_count;
        end
    endtask
endclass
