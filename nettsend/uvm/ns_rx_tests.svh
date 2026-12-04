class ns_rx_random_test extends uvm_test;
    `uvm_component_utils(ns_rx_random_test)
    ns_rx_env env;
    virtual ns_rx_if vif;
    int unsigned seed = 1;

    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db#(virtual ns_rx_if)::get(this, "", "vif", vif))
            `uvm_fatal("NOVIF", "RX test requires ns_rx_if")
        void'($value$plusargs("SEED=%d", seed));
        env = ns_rx_env::type_id::create("env", this);
    endfunction

    task automatic configure_feed();
        vif.cfg = '{source_ip:32'hc000_020a, destination_ip:32'hef01_0203,
                    source_port:16'd16000, destination_port:16'd17000,
                    session:80'h4e45545453454e443031, first_sequence:64'd100};
        vif.cfg_symbols[0] = '{enabled:1, locate:16'd12, symbol:64'h2020204148504c41, default:'0};
        vif.cfg_symbols[1] = '{enabled:1, locate:16'd500, symbol:64'h2020202041544542, default:'0};
        vif.cfg_symbols[2] = '{enabled:0, locate:16'd999, symbol:64'h44454c4241534944, default:'0};
        vif.cfg_symbols[3] = '0;
        @(negedge vif.clk);
        vif.cfg_valid = 1;
        #1;
        if (!vif.cfg_ready) `uvm_fatal("RX_CONFIG", "feed configuration was not accepted")
        @(posedge vif.clk);
        @(negedge vif.clk);
        vif.cfg_valid = 0;
        vif.arm = 1;
        @(posedge vif.clk);
        @(negedge vif.clk);
        vif.arm = 0;
    endtask

    task run_phase(uvm_phase phase);
        ns_rx_random_sequence seq;
        phase.raise_objection(this);
        repeat (4) @(posedge vif.clk);
        @(negedge vif.clk);
        vif.rst = 0;
        configure_feed();
        seq = ns_rx_random_sequence::type_id::create("seq");
        seq.seed = seed;
        seq.start(env.agent.sequencer);
        repeat (4) @(posedge vif.clk);
        phase.drop_objection(this);
    endtask
endclass
