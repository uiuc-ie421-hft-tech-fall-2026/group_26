class ns_tx_random_test extends uvm_test;
    `uvm_component_utils(ns_tx_random_test)
    ns_tx_env env;
    virtual ns_tx_if vif;
    int unsigned seed=1;
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if(!uvm_config_db#(virtual ns_tx_if)::get(this,"","vif",vif))
            `uvm_fatal("NOVIF","TX test requires ns_tx_if")
        void'($value$plusargs("SEED=%d",seed));
        env=ns_tx_env::type_id::create("env",this);
    endfunction
    task run_phase(uvm_phase phase);
        ns_tx_stream_sequence seq;
        phase.raise_objection(this);
        repeat(4) @(posedge vif.clk);
        @(negedge vif.clk); vif.rst=0;
        vif.epoch=5;
        vif.active_symbols[0]='{enabled:1,locate:16'd12,symbol:64'h2020204148504c41,
                                  max_ticket_price:32'd105000,max_ticket_quantity:32'd150};
        vif.active_symbols[1]='{enabled:1,locate:16'd500,symbol:64'h2020202041544542,
                                  max_ticket_price:32'd90000,max_ticket_quantity:32'd40};
        seq=ns_tx_stream_sequence::type_id::create("seq"); seq.seed=seed;
        seq.start(env.agent.sequencer);
        for(int i=0;i<2000 && (vif.tx_occupancy!=0 || vif.tx_busy);i++) @(posedge vif.clk);
        if(vif.tx_occupancy!=0 || vif.tx_busy) `uvm_fatal("TX_TIMEOUT","TX queue/serializer failed to drain")
        repeat(3) @(posedge vif.clk);
        phase.drop_objection(this);
    endtask
endclass
