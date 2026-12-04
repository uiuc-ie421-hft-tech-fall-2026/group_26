class ns_e2e_test extends uvm_test;
    `uvm_component_utils(ns_e2e_test)
    ns_e2e_env env;virtual ns_e2e_if vif;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if(!uvm_config_db#(virtual ns_e2e_if)::get(this,"","vif",vif))`uvm_fatal("NOVIF","e2e test requires ns_e2e_if")
        env=ns_e2e_env::type_id::create("env",this);
    endfunction
    task run_phase(uvm_phase phase);
        ns_e2e_smoke_sequence seq;int unsigned cycles,seed;bit exit_seen;
        phase.raise_objection(this);
        repeat(4)@(posedge vif.clk);
        @(negedge vif.clk);vif.rst=0;
        vif.config_data='{source_ip:32'hc000_020a,destination_ip:32'hef01_0203,source_port:16'd16000,
                         destination_port:16'd17000,session:80'h4e45545453454e443031,first_sequence:64'd100};
        vif.config_symbols[0]='{enabled:1,locate:16'd12,symbol:64'h2020204148504c41,
                                max_ticket_price:32'd105000,max_ticket_quantity:32'd150};
        vif.config_symbols[1]='{enabled:1,locate:16'd500,symbol:64'h2020202041544542,
                                max_ticket_price:32'd104910,max_ticket_quantity:32'd150};
        vif.config_symbols[2]='0;vif.config_valid=1;
        #1;if(!vif.config_ready)`uvm_fatal("E2E_CONFIG","system rejected staged feed config")
        @(posedge vif.clk);@(negedge vif.clk);vif.config_valid=0;
        cycles=0;while(!vif.armed&&cycles<10000&&!vif.halted)begin @(posedge vif.clk);cycles++;end
        if(!vif.armed)`uvm_fatal("E2E_ARM","firmware failed to apply configuration and arm RX")
        seed=1;void'($value$plusargs("SEED=%d",seed));
        seq=ns_e2e_smoke_sequence::type_id::create("seq");seq.seed=seed;seq.start(env.agent.sequencer);
        exit_seen=0;cycles=0;
        while(!exit_seen&&cycles<200000)begin
            @(posedge vif.clk);
            if(vif.trace.valid&&vif.trace.pc==vif.exit_pc&&vif.trace.inst==32'h0000006f)exit_seen=1;
            cycles++;
        end
        if(!exit_seen)`uvm_fatal("E2E_TIMEOUT","firmware did not finish after session end")
        cycles=0;
        while((vif.rx_busy||vif.occupancy!=0||vif.tx_busy||vif.tx_occupancy!=0)&&cycles<10000)begin @(posedge vif.clk);cycles++;end
        if(vif.rx_busy||vif.occupancy!=0||vif.tx_busy||vif.tx_occupancy!=0)`uvm_fatal("E2E_DRAIN","system did not drain")
        repeat(3)@(posedge vif.clk);
        phase.drop_objection(this);
    endtask
endclass
