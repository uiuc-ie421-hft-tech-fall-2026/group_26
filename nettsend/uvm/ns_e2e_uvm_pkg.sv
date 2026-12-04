package ns_e2e_uvm_pkg;
    timeunit 1ns;
    timeprecision 1ps;
    import uvm_pkg::*;
    import nettsend_v1_pkg::*;
    import rx_pkg::*;
    import tx_pkg::*;
    import rv32i_types::*;
    `include "uvm_macros.svh"
    `uvm_analysis_imp_decl(_e2e_item)
    `uvm_analysis_imp_decl(_e2e_observed)

    class ns_e2e_item extends uvm_sequence_item;
        bit end_session;
        int unsigned message_count;
        logic [63:0] first_sequence,sop_timestamp;
        logic [31:0] epoch;
        logic [15:0] locate[2];
        byte unsigned side[2];
        logic [31:0] shares[2],price[2];
        byte unsigned frame_bytes[];
        `uvm_object_utils(ns_e2e_item)
        function new(string name="ns_e2e_item"); super.new(name); endfunction
        function void make_data(int unsigned seed);
            int unsigned rng;
            end_session=0; message_count=2; first_sequence=100;
            rng=seed*32'd1664525+32'd1013904223;
            locate[0]=12; side[0]=8'h53; shares[0]=100+(rng%101); price[0]=99000+(rng%6001);
            rng=rng*32'd1664525+32'd1013904223;
            locate[1]=500; side[1]=8'h53; shares[1]=100+(rng%101); price[1]=85000+(rng%19001);
        endfunction
        function void make_end();
            end_session=1; message_count=0; first_sequence=102;
        endfunction
    endclass

    class ns_e2e_observation extends uvm_sequence_item;
        logic rst,configured,armed,session_closed,rx_busy,m_valid,m_ready,m_sop,m_eop,tx_busy,tx_launch;
        logic [31:0] epoch,feed_fault;
        logic [63:0] timestamp,expected_sequence,tx_launch_timestamp,send_successes,send_rejections,tx_packets;
        logic [15:0] occupancy,tx_occupancy,m_keep;
        logic [127:0] m_data;
        logic [2:0] fault_code;
        logic halted;
        logic [31:0] fault_pc,fault_inst,fault_value;
        logic [63:0] cycle_count,instret_count;
        ticket_command_t tx_launch_command;
        core_trace_t trace;
        core_events_t events;
        `uvm_object_utils(ns_e2e_observation)
        function new(string name="ns_e2e_observation"); super.new(name); endfunction
    endclass

    class ns_e2e_sequencer extends uvm_sequencer #(ns_e2e_item);
        `uvm_component_utils(ns_e2e_sequencer)
        function new(string name,uvm_component parent); super.new(name,parent); endfunction
    endclass

    class ns_e2e_driver extends uvm_driver #(ns_e2e_item);
        `uvm_component_utils(ns_e2e_driver)
        virtual ns_e2e_if vif;
        uvm_analysis_port #(ns_e2e_item) item_ap;
        int unsigned rng;
        byte unsigned build_bytes[];
        function new(string name,uvm_component parent); super.new(name,parent); item_ap=new("item_ap",this); endfunction
        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            if(!uvm_config_db#(virtual ns_e2e_if)::get(this,"","vif",vif)) `uvm_fatal("NOVIF","e2e driver needs ns_e2e_if")
        endfunction
        function int unsigned rand_word(); rng^=rng<<13; rng^=rng>>17; rng^=rng<<5; return rng; endfunction
        function void put16(int unsigned at,logic [15:0] v); build_bytes[at]=v[15:8];build_bytes[at+1]=v[7:0];endfunction
        function void put32(int unsigned at,logic [31:0] v); for(int i=0;i<4;i++) build_bytes[at+i]=v[31-8*i -: 8];endfunction
        function void put64(int unsigned at,logic [63:0] v); for(int i=0;i<8;i++) build_bytes[at+i]=v[63-8*i -: 8];endfunction
        function logic [15:0] fold_checksum(logic [31:0] sum);
            while(sum>>16) sum=(sum&32'hffff)+(sum>>16); return ~16'(sum);
        endfunction
        function void build_frame(ns_e2e_item item);
            int unsigned length,payload_length;
            logic [31:0] ip_sum;
            payload_length=20+38*item.message_count; length=42+payload_length;
            build_bytes=new[length]; foreach(build_bytes[i]) build_bytes[i]=0;
            build_bytes[0]=1;build_bytes[2]=8'h5e;build_bytes[3]=1;build_bytes[4]=2;build_bytes[5]=3;
            build_bytes[6]=2;build_bytes[11]=1;put16(12,16'h0800);
            build_bytes[14]=8'h45;put16(16,16'(length-14));put16(20,16'h4000);
            build_bytes[22]=64;build_bytes[23]=17;put32(26,32'hc000_020a);put32(30,32'hef01_0203);
            ip_sum=0;for(int i=14;i<34;i+=2)ip_sum+={build_bytes[i],build_bytes[i+1]};
            put16(24,fold_checksum(ip_sum));
            put16(34,16'd16000);put16(36,16'd17000);put16(38,16'(length-34));
            // UDP checksum zero is permitted by the RX feed contract.
            build_bytes[42]=8'h4e;build_bytes[43]=8'h45;build_bytes[44]=8'h54;build_bytes[45]=8'h54;
            build_bytes[46]=8'h53;build_bytes[47]=8'h45;build_bytes[48]=8'h4e;build_bytes[49]=8'h44;
            build_bytes[50]=8'h30;build_bytes[51]=8'h31;put64(52,item.first_sequence);
            put16(60,item.end_session ? 16'hffff : 16'(item.message_count));
            for(int m=0;m<item.message_count;m++) begin
                int a; a=64+38*m;put16(62+38*m,16'd36);build_bytes[a]=8'h41;
                put16(a+1,item.locate[m]);put16(a+3,16'd7);put64(a+11,64'd99+64'(m));
                build_bytes[a+19]=item.side[m];put32(a+20,item.shares[m]);
                build_bytes[a+24]=8'h50;build_bytes[a+25]=8'h41;build_bytes[a+26]=8'h59;build_bytes[a+27]=8'h4c;
                build_bytes[a+28]=8'h4f;build_bytes[a+29]=8'h41;build_bytes[a+30]=8'h44;build_bytes[a+31]=8'h20;
                put32(a+32,item.price[m]);
            end
            item.frame_bytes=build_bytes;
        endfunction
        task automatic send_frame(ns_e2e_item item);
            int unsigned size;
            if(item.end_session) begin
                int wait_cycles;wait_cycles=0;
                while((vif.rx_busy||vif.occupancy!=0)&&wait_cycles<10000)begin @(negedge vif.clk);wait_cycles++;end
                if(vif.rx_busy||vif.occupancy!=0) `uvm_fatal("E2E_RX_DRAIN","prior frame was not consumed before session end")
            end
            build_frame(item); item.epoch=vif.epoch; item.sop_timestamp=vif.timestamp;
            item_ap.write(item); size=item.frame_bytes.size();
            for(int unsigned off=0;off<size;off+=16) begin
                @(negedge vif.clk);vif.s_valid=1;vif.s_sop=(off==0);vif.s_eop=(off+16>=size);
                vif.s_mac_error=0;vif.s_status=32'h9000_0000 | 32'(off/16);vif.s_keep=0;vif.s_data=0;
                for(int lane=0;lane<16 && off+lane<size;lane++) begin
                    vif.s_keep[lane]=1;vif.s_data[8*lane +:8]=item.frame_bytes[off+lane];
                end
                #1;while(!vif.s_ready) begin @(negedge vif.clk);#1;end
                @(posedge vif.clk);
            end
            @(negedge vif.clk);vif.s_valid=0;vif.s_sop=0;vif.s_eop=0;vif.s_keep=0;
        endtask
        task automatic drive_ready();
            forever begin @(negedge vif.clk);vif.m_ready=(rand_word()%4)!=0;end
        endtask
        task run_phase(uvm_phase phase);
            ns_e2e_item item;
            void'($value$plusargs("SEED=%d",rng));if(rng==0)rng=1;
            vif.s_valid=0;vif.s_data=0;vif.s_keep=0;vif.s_sop=0;vif.s_eop=0;vif.s_mac_error=0;vif.s_status=0;
            fork
                drive_ready();
                forever begin seq_item_port.get_next_item(item);send_frame(item);seq_item_port.item_done();end
            join
        endtask
    endclass

    class ns_e2e_monitor extends uvm_monitor;
        `uvm_component_utils(ns_e2e_monitor)
        virtual ns_e2e_if vif;uvm_analysis_port #(ns_e2e_observation) ap;bit stalled;logic [159:0] held;
        function new(string name,uvm_component parent);super.new(name,parent);ap=new("ap",this);endfunction
        function void build_phase(uvm_phase phase);
            super.build_phase(phase);if(!uvm_config_db#(virtual ns_e2e_if)::get(this,"","vif",vif)) `uvm_fatal("NOVIF","e2e monitor needs ns_e2e_if");
        endfunction
        task run_phase(uvm_phase phase);
            ns_e2e_observation o;
            forever begin @(posedge vif.clk);o=ns_e2e_observation::type_id::create("o");
                o.rst=vif.rst;o.configured=vif.configured;o.armed=vif.armed;o.session_closed=vif.session_closed;o.rx_busy=vif.rx_busy;
                o.epoch=vif.epoch;o.feed_fault=vif.feed_fault;o.expected_sequence=vif.expected_sequence;o.occupancy=vif.occupancy;
                o.m_valid=vif.m_valid;o.m_ready=vif.m_ready;o.m_sop=vif.m_sop;o.m_eop=vif.m_eop;o.m_data=vif.m_data;o.m_keep=vif.m_keep;
                o.tx_busy=vif.tx_busy;o.tx_launch=vif.tx_launch;o.tx_launch_command=vif.tx_launch_command;
                o.tx_launch_timestamp=vif.tx_launch_timestamp;o.tx_occupancy=vif.tx_occupancy;
                o.send_successes=vif.send_successes;o.send_rejections=vif.send_rejections;o.tx_packets=vif.tx_packets;
                o.timestamp=vif.timestamp;o.trace=vif.trace;o.events=vif.events;o.halted=vif.halted;o.fault_code=vif.fault_code;
                o.fault_pc=vif.fault_pc;o.fault_inst=vif.fault_inst;o.fault_value=vif.fault_value;
                o.cycle_count=vif.cycle_count;o.instret_count=vif.instret_count;
                if(vif.rst)stalled=0;else if(vif.m_valid&&!vif.m_ready)begin
                    if(stalled&&{vif.m_data,vif.m_keep,vif.m_sop,vif.m_eop}!==held) `uvm_error("E2E_HOLD","TX beat changed under backpressure");
                    held={vif.m_data,vif.m_keep,vif.m_sop,vif.m_eop};stalled=1;
                end else if(vif.m_valid&&vif.m_ready)stalled=0;
                ap.write(o);
            end
        endtask
    endclass

    class ns_e2e_agent extends uvm_agent;
        `uvm_component_utils(ns_e2e_agent)
        ns_e2e_sequencer sequencer;ns_e2e_driver driver;ns_e2e_monitor monitor;
        function new(string name,uvm_component parent);super.new(name,parent);endfunction
        function void build_phase(uvm_phase phase);
            super.build_phase(phase);sequencer=ns_e2e_sequencer::type_id::create("sequencer",this);
            driver=ns_e2e_driver::type_id::create("driver",this);monitor=ns_e2e_monitor::type_id::create("monitor",this);
        endfunction
        function void connect_phase(uvm_phase phase);driver.seq_item_port.connect(sequencer.seq_item_export);endfunction
    endclass

    class ns_e2e_scoreboard extends uvm_component;
        `uvm_component_utils(ns_e2e_scoreboard)
        uvm_analysis_imp_e2e_item #(ns_e2e_item,ns_e2e_scoreboard) item_imp;
        uvm_analysis_imp_e2e_observed #(ns_e2e_observation,ns_e2e_scoreboard) observed_imp;
        ticket_command_t expected_commands[$],current;byte unsigned wire_bytes[$];byte unsigned expected_bytes[];
        logic [63:0] next_ticket_id;bit collecting,exit_seen;int unsigned launched,completed,pops,enqueues;
        ns_e2e_observation latest;
        function new(string name,uvm_component parent);super.new(name,parent);item_imp=new("item_imp",this);observed_imp=new("observed_imp",this);next_ticket_id=1;endfunction
        function void write_e2e_item(ns_e2e_item item);
            ticket_command_t cmd;
            if(item.end_session)return;
            for(int i=0;i<item.message_count;i++) if(item.side[i]==8'h53 && item.shares[i]>=100 && item.price[i]!=0 && item.price[i]<=105000) begin
                cmd='{epoch:item.epoch,trigger_sequence:item.first_sequence+64'(i),ticket_id:next_ticket_id,
                     symbol:item.locate[i]==12?64'h2020204148504c41:64'h2020202041544542,
                     ingress_timestamp:item.sop_timestamp,
                     staging:'{side:NETTSEND_SIDE_BUY,price:item.price[i],quantity:item.shares[i]<150?item.shares[i]:32'd150}};
                expected_commands.push_back(cmd);next_ticket_id++;
            end
        endfunction
        function void p16(int a,logic [15:0] x);expected_bytes[a]=x[15:8];expected_bytes[a+1]=x[7:0];endfunction
        function void p32(int a,logic [31:0] x);for(int i=0;i<4;i++)expected_bytes[a+i]=x[31-8*i -:8];endfunction
        function void p64(int a,logic [63:0] x);for(int i=0;i<8;i++)expected_bytes[a+i]=x[63-8*i -:8];endfunction
        function logic [15:0] checksum(logic [31:0] s);while(s>>16)s=(s&32'hffff)+(s>>16);return ~16'(s);endfunction
        function void check_wire();
            logic [31:0] s;logic [15:0] c;int off;
            expected_bytes=new[TX_FRAME_BYTES];foreach(expected_bytes[i])expected_bytes[i]=0;
            p64(0,64'h0200_0000_0002_0200);expected_bytes[8]=0;expected_bytes[9]=0;expected_bytes[10]=0;expected_bytes[11]=1;
            p16(12,16'h0800);expected_bytes[14]=8'h45;p16(16,16'(TX_IP_BYTES));p16(20,16'h4000);
            expected_bytes[22]=64;expected_bytes[23]=17;p32(26,32'hc000_0201);p32(30,32'hc000_0202);
            s=0;for(int i=14;i<34;i+=2)s+={expected_bytes[i],expected_bytes[i+1]};p16(24,checksum(s));
            p16(34,18000);p16(36,18001);p16(38,16'(TX_UDP_BYTES));off=42;
            p32(off,NETTSEND_TICKET_MAGIC);p16(off+4,NETTSEND_TICKET_VERSION);p16(off+6,{15'd0,current.staging.side});
            p32(off+8,current.epoch);p64(off+16,current.trigger_sequence);p64(off+24,current.ticket_id);
            for(int j=0;j<8;j++)expected_bytes[off+32+j]=current.symbol[8*j +:8];
            p32(off+40,current.staging.price);p32(off+44,current.staging.quantity);p64(off+48,current.ingress_timestamp);
            s=32'hc000+32'h0201+32'hc000+32'h0202+32'd17+32'(TX_UDP_BYTES)+32'd18000+32'd18001+32'(TX_UDP_BYTES);
            for(int i=0;i<NETTSEND_TICKET_BYTES;i+=2)s+={expected_bytes[off+i],expected_bytes[off+i+1]};
            c=checksum(s);if(c==0)c=16'hffff;p16(40,c);
            if(wire_bytes.size()!=TX_FRAME_BYTES)`uvm_error("E2E_LENGTH","serialized frame length differs")
            else for(int i=0;i<TX_FRAME_BYTES;i++)if(wire_bytes[i]!==expected_bytes[i])
                `uvm_error("E2E_WIRE",$sformatf("frame byte %0d got %02x expected %02x",i,wire_bytes[i],expected_bytes[i]));
        endfunction
        function void write_e2e_observed(ns_e2e_observation o);
            latest=o;if(o.rst)begin wire_bytes.delete();collecting=0;exit_seen=0;launched=0;completed=0;pops=0;enqueues=0;return;end
            if(o.trace.valid)begin if(o.trace.pkt_pop)pops++;if(o.trace.ticket_enqueue)enqueues++;if(o.trace.pc==o.trace.next_pc && o.trace.inst==32'h0000006f)exit_seen=1;end
            if(o.tx_launch)begin
                if(expected_commands.size()==0)`uvm_error("E2E_LAUNCH","CPU caused unexpected TX launch")
                else begin current=expected_commands.pop_front();if(o.tx_launch_command!==current)`uvm_error("E2E_COMMAND","TX command differs from parsed CPU decision");end
                launched++;wire_bytes.delete();collecting=1;
            end
            if(o.m_valid&&o.m_ready)begin
                if(!collecting)`uvm_error("E2E_STREAM","stream beat without expected command");
                if(o.m_sop!=(wire_bytes.size()==0))`uvm_error("E2E_SOP","TX SOP misplaced");
                for(int lane=0;lane<16;lane++)begin if(o.m_keep[lane])wire_bytes.push_back(o.m_data[8*lane +:8]);else if(o.m_data[8*lane +:8]!==0)`uvm_error("E2E_PADDING","inactive lane nonzero");end
                if(o.m_eop!=(wire_bytes.size()==TX_FRAME_BYTES))`uvm_error("E2E_EOP","TX EOP misplaced");
                if(o.m_eop)begin check_wire();collecting=0;completed++;end
            end
        endfunction
        function void report_phase(uvm_phase phase);
            if(expected_commands.size()!=0||collecting||launched!=2||completed!=2||pops<2||enqueues!=2||!exit_seen)
                `uvm_error("E2E_DRAIN",$sformatf("tickets expected pending=%0d launch=%0d complete=%0d pop=%0d enqueue=%0d exit=%b",
                    expected_commands.size(),launched,completed,pops,enqueues,exit_seen));
            if(latest==null||latest.feed_fault!=0||!latest.session_closed||latest.occupancy!=0||latest.tx_occupancy!=0||
               latest.send_successes!=2||latest.send_rejections!=0||latest.tx_packets!=2||latest.halted)
                `uvm_error("E2E_STATE","end-to-end feed, CPU, or TX state did not quiesce cleanly");
            `uvm_info("E2E_SCOREBOARD","checked two RX messages through CPU decisions and serialized TX frames",UVM_LOW)
        endfunction
    endclass

    class ns_e2e_coverage extends uvm_subscriber #(ns_e2e_item);
        `uvm_component_utils(ns_e2e_coverage)
        covergroup feed_cg with function sample(int unsigned end_flag,int unsigned count,int unsigned locate0,int unsigned locate1);
            option.per_instance=1;frame_kind:coverpoint end_flag{bins data={0};bins end_session={1};}
            count_cp:coverpoint count{bins zero={0};bins two={2};}loc0:coverpoint locate0{bins selected={12};}
            loc1:coverpoint locate1{bins selected={500};}
        endgroup
        function new(string name,uvm_component parent);super.new(name,parent);feed_cg=new();endfunction
        function void write(ns_e2e_item item);feed_cg.sample(item.end_session,item.message_count,item.locate[0],item.locate[1]);endfunction
    endclass

    class ns_e2e_env extends uvm_env;
        `uvm_component_utils(ns_e2e_env)
        ns_e2e_agent agent;ns_e2e_scoreboard scoreboard;ns_e2e_coverage coverage;
        function new(string name,uvm_component parent);super.new(name,parent);endfunction
        function void build_phase(uvm_phase phase);super.build_phase(phase);agent=ns_e2e_agent::type_id::create("agent",this);scoreboard=ns_e2e_scoreboard::type_id::create("scoreboard",this);coverage=ns_e2e_coverage::type_id::create("coverage",this);endfunction
        function void connect_phase(uvm_phase phase);agent.driver.item_ap.connect(scoreboard.item_imp);agent.driver.item_ap.connect(coverage.analysis_export);agent.monitor.ap.connect(scoreboard.observed_imp);endfunction
    endclass

    `include "ns_e2e_sequences.svh"
    `include "ns_e2e_tests.svh"
endpackage
