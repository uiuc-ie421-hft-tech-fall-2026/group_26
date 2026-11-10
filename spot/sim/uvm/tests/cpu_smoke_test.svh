class cpu_smoke_test extends uvm_test;
    `uvm_component_utils(cpu_smoke_test)
    cpu_env env;

    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        env = cpu_env::type_id::create("env", this);
    endfunction

    task run_phase(uvm_phase phase);
        cpu_smoke_sequence sequence_ = cpu_smoke_sequence::type_id::create("sequence_");
        phase.raise_objection(this);
        sequence_.start(env.agent.sequencer);
        phase.drop_objection(this);
    endtask
endclass
