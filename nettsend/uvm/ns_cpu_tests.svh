class ns_cpu_test extends uvm_test;
    `uvm_component_utils(ns_cpu_test)
    ns_cpu_env env;
    virtual ns_cpu_if vif;
    ns_memory_cfg icfg, dcfg;
    string program_path, reset_mode = "none";
    string packet_path;
    bit sequence_mode = 0;
    int unsigned seed = 1, timeout_cycles = 30000;
    logic [63:0] cycle_reset_value, instret_reset_value;

    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db#(virtual ns_cpu_if)::get(this, "", "vif", vif))
            `uvm_fatal("NOVIF", "test requires ns_cpu_if")
        if (!sequence_mode && !$value$plusargs("PROG=%s", program_path))
            `uvm_fatal("PROGRAM", "provide +PROG=<word-hex file>")
        void'($value$plusargs("SEED=%d", seed));
        void'($value$plusargs("TIMEOUT=%d", timeout_cycles));
        void'($value$plusargs("RESET_MODE=%s", reset_mode));
        void'($value$plusargs("PKT=%s", packet_path));
        if (reset_mode != "none" && reset_mode != "fetch" && reset_mode != "memory")
            `uvm_fatal("RESET_MODE", "expected none, fetch, or memory")
        icfg = ns_memory_cfg::type_id::create("icfg");
        dcfg = ns_memory_cfg::type_id::create("dcfg");
        icfg.max_latency = 6; dcfg.max_latency = 13;
        if (reset_mode == "fetch") icfg.min_latency = 5;
        if (reset_mode == "memory") dcfg.min_latency = 5;
        icfg.seed = seed; dcfg.seed = seed ^ 32'h12345678;
        if ($value$plusargs("IMEM_FAULT=%h", icfg.error_address)) icfg.inject_error = 1;
        if ($value$plusargs("DMEM_FAULT=%h", dcfg.error_address)) dcfg.inject_error = 1;
        uvm_config_db#(ns_memory_cfg)::set(this, "env.imem_agent", "cfg", icfg);
        uvm_config_db#(ns_memory_cfg)::set(this, "env.dmem_agent", "cfg", dcfg);
        uvm_config_db#(bit)::set(this, "env.iss_logger", "restart_on_reset", reset_mode != "none");
        if (!uvm_config_db#(logic [63:0])::get(this, "", "cycle_reset_value", cycle_reset_value) ||
            !uvm_config_db#(logic [63:0])::get(this, "", "instret_reset_value", instret_reset_value))
            `uvm_fatal("COUNTERS", "top must configure both counter reset values")
        uvm_config_db#(logic [63:0])::set(this, "env.iss_logger", "cycle_reset_value", cycle_reset_value);
        uvm_config_db#(logic [63:0])::set(this, "env.iss_logger", "instret_reset_value", instret_reset_value);
        env = ns_cpu_env::type_id::create("env", this);
    endfunction

    task load_program();
        int fd, rc;
        string line;
        logic [31:0] addr = 32'haaaaa000, word;
        fd = $fopen(program_path, "r");
        if (!fd) `uvm_fatal("PROGRAM", $sformatf("cannot open %s", program_path))
        while (!$feof(fd)) begin
            line = ""; rc = $fgets(line, fd);
            if (rc == 0) break;
            if (line.len() == 0) continue;
            if (line.getc(0) == 8'h40) begin
                if ($sscanf(line, "@%h", addr) != 1) `uvm_fatal("PROGRAM", "bad address marker")
            end else if ($sscanf(line, "%h", word) == 1) begin
                env.imem_agent.write_word(addr, word);
                env.dmem_agent.write_word(addr, word);
                addr += 4;
            end
        end
        $fclose(fd);
    endtask

    task load_packet_file();
        int fd, ch;
        byte unsigned bytes[$];
        ns_packet_item item;
        if (packet_path == "") return;
        fd = $fopen(packet_path, "rb");
        if (!fd) `uvm_fatal("PACKET", $sformatf("cannot open %s", packet_path))
        while (1) begin
            ch = $fgetc(fd);
            if (ch < 0) break;
            if (bytes.size() >= vif.MAX_PACKET_BYTES)
                `uvm_fatal("PACKET", "packet image exceeds fixture capacity")
            bytes.push_back(8'(ch));
        end
        $fclose(fd);
        item = ns_packet_item::type_id::create("packet_image");
        item.data = new[bytes.size()];
        foreach (item.data[i]) item.data[i] = bytes[i];
        env.packet_agent.driver.load_frame(item);
    endtask

    virtual task run_program_sequence();
        `uvm_fatal("SEQUENCE", "sequence test did not select a program sequence")
    endtask

    task run_phase(uvm_phase phase);
        bit finished = 0;
        phase.raise_objection(this);
        if (sequence_mode) run_program_sequence();
        else begin
            load_program();
            load_packet_file();
        end
        repeat (4) @(posedge vif.clk);
        @(negedge vif.clk); #1 vif.rst = 0;
        fork : run_or_timeout
            begin
                if (reset_mode != "none") begin
                    if (reset_mode == "fetch") wait (|vif.imem_rmask && !vif.imem_resp);
                    else wait ((|vif.dmem_rmask || |vif.dmem_wmask) && !vif.dmem_resp);
                    // Assert after an edge; the outstanding request is canceled at
                    // the next edge. Test programs use a read for memory reset.
                    @(posedge vif.clk); #1 vif.rst = 1;
                    repeat (3) @(posedge vif.clk);
                    @(negedge vif.clk); #1 vif.rst = 0;
                end
                forever begin
                    @(posedge vif.clk);
                    if (vif.halted || (vif.trace_valid && vif.trace_inst == 32'h0000006f)) begin
                        finished = 1;
                        break;
                    end
                end
            end
            begin
                repeat (timeout_cycles) @(posedge vif.clk);
            end
        join_any
        disable run_or_timeout;
        if (!finished) `uvm_fatal("TIMEOUT", "CPU did not halt or retire the terminator")
        @(negedge vif.clk); #1;
        phase.drop_objection(this);
    endtask
endclass

class ns_rv32_sequence_test extends ns_cpu_test;
    `uvm_component_utils(ns_rv32_sequence_test)
    function new(string name, uvm_component parent);
        super.new(name, parent); sequence_mode = 1;
    endfunction
    virtual task run_program_sequence();
        ns_rv32_sequence seq;
        seq = ns_rv32_sequence::type_id::create("seq");
        seq.seed = seed;
        seq.start(env.virtual_sequencer);
    endtask
endclass

class ns_packet_sequence_test extends ns_cpu_test;
    `uvm_component_utils(ns_packet_sequence_test)
    function new(string name, uvm_component parent);
        super.new(name, parent); sequence_mode = 1;
    endfunction
    virtual task run_program_sequence();
        ns_packet_isa_sequence seq;
        seq = ns_packet_isa_sequence::type_id::create("seq");
        seq.seed = seed;
        seq.start(env.virtual_sequencer);
    endtask
endclass

class ns_mixed_sequence_test extends ns_cpu_test;
    `uvm_component_utils(ns_mixed_sequence_test)
    function new(string name, uvm_component parent);
        super.new(name, parent); sequence_mode = 1;
    endfunction
    virtual task run_program_sequence();
        ns_mixed_isa_sequence seq;
        seq = ns_mixed_isa_sequence::type_id::create("seq");
        seq.seed = seed;
        seq.start(env.virtual_sequencer);
    endtask
endclass
