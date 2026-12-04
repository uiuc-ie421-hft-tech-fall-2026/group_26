class ns_ownership_random_test extends uvm_test;
    `uvm_component_utils(ns_ownership_random_test)
    ns_owner_env env;
    virtual ns_ownership_if vif;
    int unsigned seed = 1;

    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db#(virtual ns_ownership_if)::get(this, "", "vif", vif))
            `uvm_fatal("NOVIF", "ownership test requires ns_ownership_if")
        void'($value$plusargs("SEED=%d", seed));
        env = ns_owner_env::type_id::create("env", this);
    endfunction

    task run_phase(uvm_phase phase);
        ns_owner_random_sequence seq;
        phase.raise_objection(this);
        repeat (4) @(posedge vif.clk);
        @(negedge vif.clk);
        vif.rst = 0;
        seq = ns_owner_random_sequence::type_id::create("seq");
        seq.seed = seed;
        seq.start(env.agent.sequencer);
        repeat (3) @(posedge vif.clk);
        phase.drop_objection(this);
    endtask
endclass
