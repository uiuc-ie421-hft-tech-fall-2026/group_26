package ns_tx_uvm_pkg;
    timeunit 1ns;
    timeprecision 1ps;
    import uvm_pkg::*;
    import nettsend_v1_pkg::*;
    import rx_pkg::*;
    import tx_pkg::*;
    `include "uvm_macros.svh"
    `uvm_analysis_imp_decl(_tx_item)
    `uvm_analysis_imp_decl(_tx_observed)

    typedef enum logic [1:0] {TX_ACCEPT, TX_DISARMED, TX_LIMIT, TX_DUPLICATE} ns_tx_kind_t;

    class ns_tx_item extends uvm_sequence_item;
        rand ns_tx_kind_t kind;
        rand logic [63:0] sequence_number;
        rand logic [15:0] locate;
        rand logic [63:0] symbol;
        rand logic [63:0] ingress_timestamp;
        rand ticket_staging_t staging;
        logic [63:0] context_generation;
        send_reason_t observed_reason;
        bit observed_success;

        constraint legal_values {
            locate inside {12, 500};
            staging.price inside {[1:105000]};
            staging.quantity inside {[1:150]};
        }
        `uvm_object_utils(ns_tx_item)
        function new(string name="ns_tx_item"); super.new(name); endfunction

        function void choose(int unsigned seed, int unsigned index, ns_tx_kind_t requested_kind);
            int unsigned rng;
            kind = requested_kind;
            rng = seed ^ (32'h9e37_79b9 * (index + 1));
            rng = rng * 32'd1664525 + 32'd1013904223;
            context_generation = 64'hfeed_0000_0000_0000 | 64'(index + 1);
            sequence_number = 64'd100 + 64'(index);
            locate = (rng[0]) ? 16'd12 : 16'd500;
            symbol = locate == 12 ? 64'h2020204148504c41 : 64'h2020202041544542;
            ingress_timestamp = 64'h1122_3344_5566_0000 | 64'(rng);
            staging.side = ticket_side_t'(rng[1]);
            if (locate == 12) begin
                staging.price = 1 + (rng % 105000);
                staging.quantity = 1 + ((rng >> 8) % 150);
            end else begin
                staging.price = 1 + ((rng >> 4) % 90000);
                staging.quantity = 1 + ((rng >> 12) % 40);
            end
            case (requested_kind)
                TX_LIMIT: begin locate = 12; symbol = 64'h2020204148504c41; staging.price = 105001; end
                TX_DUPLICATE: begin sequence_number = 107; locate = 12; symbol = 64'h2020204148504c41; end
                default: ;
            endcase
        endfunction
    endclass

    class ns_tx_observation extends uvm_sequence_item;
        logic rst, tx_permitted, tx_valid, tx_ready, m_valid, m_ready, m_sop, m_eop;
        logic tx_busy, tx_launch, tx_complete;
        logic [31:0] epoch;
        logic [127:0] m_data;
        logic [15:0] m_keep, tx_occupancy;
        logic [63:0] timestamp, tx_launch_timestamp, send_successes, send_rejections;
        ticket_command_t tx_command, tx_launch_command;
        `uvm_object_utils(ns_tx_observation)
        function new(string name="ns_tx_observation"); super.new(name); endfunction
    endclass

    class ns_tx_sequencer extends uvm_sequencer #(ns_tx_item);
        `uvm_component_utils(ns_tx_sequencer)
        function new(string name, uvm_component parent); super.new(name,parent); endfunction
    endclass

    class ns_tx_driver extends uvm_driver #(ns_tx_item);
        `uvm_component_utils(ns_tx_driver)
        virtual ns_tx_if vif;
        uvm_analysis_port #(ns_tx_item) item_ap;
        int unsigned rng;
        function new(string name, uvm_component parent);
            super.new(name,parent); item_ap = new("item_ap",this);
        endfunction
        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            if (!uvm_config_db#(virtual ns_tx_if)::get(this,"","vif",vif))
                `uvm_fatal("NOVIF","TX driver requires ns_tx_if")
        endfunction
        function int unsigned rand_word();
            rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5; return rng;
        endfunction
        task automatic drive_ready();
            forever begin
                @(negedge vif.clk);
                vif.m_ready = (rand_word() % 5) != 0;
            end
        endtask
        task automatic drive_item(ns_tx_item item);
            send_reason_t expected_reason;
            vif.tx_permitted = item.kind != TX_DISARMED;
            vif.pkt_context.valid = 1;
            vif.pkt_context.context_generation = item.context_generation;
            vif.pkt_context.descriptor.epoch = vif.epoch;
            vif.pkt_context.descriptor.feed_sequence = item.sequence_number;
            vif.pkt_context.descriptor.stock_locate = item.locate;
            vif.pkt_context.descriptor.symbol = item.symbol;
            vif.pkt_context.descriptor.ingress_timestamp = item.ingress_timestamp;
            vif.pkt_read_fault = NETTSEND_READ_OK;
            vif.send_req.context_generation = item.context_generation;
            vif.send_req.staging = item.staging;
            case (item.kind)
                TX_DISARMED: expected_reason = NETTSEND_SEND_DISARMED;
                TX_LIMIT: expected_reason = NETTSEND_SEND_LIMITS;
                TX_DUPLICATE: expected_reason = NETTSEND_SEND_DUPLICATE;
                default: expected_reason = NETTSEND_SEND_OK;
            endcase
            @(negedge vif.clk);
            while (!vif.send_ready) @(negedge vif.clk);
            vif.send_valid = 1;
            @(negedge vif.clk);
            vif.send_valid = 0;
            if (!vif.send_rsp_valid) `uvm_fatal("TX_RESPONSE","SEND response missing")
            item.observed_reason = vif.send_rsp.reason;
            item.observed_success = vif.send_rsp.success;
            if (vif.send_rsp.context_generation != item.context_generation ||
                item.observed_reason != expected_reason || item.observed_success != (expected_reason == NETTSEND_SEND_OK))
                `uvm_error("TX_ADMISSION",$sformatf("kind=%0d expected reason=%0d observed=%0d success=%b",
                    item.kind,expected_reason,item.observed_reason,item.observed_success))
            item_ap.write(item);
            vif.tx_permitted = 1;
        endtask
        task run_phase(uvm_phase phase);
            ns_tx_item item;
            void'($value$plusargs("SEED=%d",rng));
            if (rng == 0) rng = 1;
            vif.send_valid = 0; vif.send_rsp_ready = 1; vif.m_ready = 0;
            vif.pkt_context = '0; vif.pkt_read_fault = NETTSEND_READ_OK;
            fork
                drive_ready();
                forever begin
                    seq_item_port.get_next_item(item);
                    drive_item(item);
                    seq_item_port.item_done();
                end
            join
        endtask
    endclass

    class ns_tx_monitor extends uvm_monitor;
        `uvm_component_utils(ns_tx_monitor)
        virtual ns_tx_if vif;
        uvm_analysis_port #(ns_tx_observation) ap;
        bit stalled;
        logic [159:0] held_beat;
        function new(string name, uvm_component parent); super.new(name,parent); ap=new("ap",this); endfunction
        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            if (!uvm_config_db#(virtual ns_tx_if)::get(this,"","vif",vif))
                `uvm_fatal("NOVIF","TX monitor requires ns_tx_if")
        endfunction
        task run_phase(uvm_phase phase);
            ns_tx_observation obs;
            forever begin
                @(posedge vif.clk);
                obs=ns_tx_observation::type_id::create("obs");
                obs.rst=vif.rst; obs.tx_permitted=vif.tx_permitted; obs.epoch=vif.epoch;
                obs.tx_valid=vif.tx_valid; obs.tx_ready=vif.tx_ready; obs.tx_command=vif.tx_command;
                obs.m_valid=vif.m_valid; obs.m_ready=vif.m_ready; obs.m_data=vif.m_data; obs.m_keep=vif.m_keep;
                obs.m_sop=vif.m_sop; obs.m_eop=vif.m_eop; obs.tx_busy=vif.tx_busy;
                obs.tx_launch=vif.tx_launch; obs.tx_complete=vif.tx_complete;
                obs.timestamp=vif.timestamp; obs.tx_launch_timestamp=vif.tx_launch_timestamp;
                obs.tx_launch_command=vif.tx_launch_command; obs.tx_occupancy=vif.tx_occupancy;
                obs.send_successes=vif.send_successes; obs.send_rejections=vif.send_rejections;
                if (vif.rst) stalled=0;
                else if (vif.m_valid && !vif.m_ready) begin
                    if (stalled && {vif.m_data,vif.m_keep,vif.m_sop,vif.m_eop} !== held_beat)
                        `uvm_error("TX_STREAM_HOLD","serializer changed output under backpressure")
                    held_beat={vif.m_data,vif.m_keep,vif.m_sop,vif.m_eop}; stalled=1;
                end else if (vif.m_valid && vif.m_ready) stalled=0;
                ap.write(obs);
            end
        endtask
    endclass

    class ns_tx_agent extends uvm_agent;
        `uvm_component_utils(ns_tx_agent)
        ns_tx_sequencer sequencer; ns_tx_driver driver; ns_tx_monitor monitor;
        function new(string name, uvm_component parent); super.new(name,parent); endfunction
        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            sequencer=ns_tx_sequencer::type_id::create("sequencer",this);
            driver=ns_tx_driver::type_id::create("driver",this);
            monitor=ns_tx_monitor::type_id::create("monitor",this);
        endfunction
        function void connect_phase(uvm_phase phase); driver.seq_item_port.connect(sequencer.seq_item_export); endfunction
    endclass

    class ns_tx_scoreboard extends uvm_component;
        `uvm_component_utils(ns_tx_scoreboard)
        uvm_analysis_imp_tx_item #(ns_tx_item,ns_tx_scoreboard) item_imp;
        uvm_analysis_imp_tx_observed #(ns_tx_observation,ns_tx_scoreboard) observed_imp;
        ticket_command_t expected_commands[$], current_command;
        byte unsigned actual_frame[$];
        byte unsigned expected_frame[];
        logic [63:0] launch_timestamp;
        logic [63:0] next_ticket_id;
        bit collecting;
        int unsigned accepted_count,rejected_count,launch_count,complete_count;
        ns_tx_observation latest;
        function new(string name,uvm_component parent);
            super.new(name,parent); item_imp=new("item_imp",this); observed_imp=new("observed_imp",this);
            next_ticket_id=1;
        endfunction
        function void write_tx_item(ns_tx_item item);
            ticket_command_t cmd;
            if (item.observed_success) begin
                cmd='{epoch:32'd5,
                     trigger_sequence:item.sequence_number,ticket_id:next_ticket_id,symbol:item.symbol,
                     ingress_timestamp:item.ingress_timestamp,staging:item.staging};
                expected_commands.push_back(cmd); next_ticket_id++; accepted_count++;
            end else rejected_count++;
        endfunction
        function void put16(int unsigned at, logic [15:0] value);
            expected_frame[at]=value[15:8]; expected_frame[at+1]=value[7:0];
        endfunction
        function void put32(int unsigned at, logic [31:0] value);
            for (int k=0;k<4;k++) expected_frame[at+k]=value[31-8*k -: 8];
        endfunction
        function void put64(int unsigned at, logic [63:0] value);
            for (int k=0;k<8;k++) expected_frame[at+k]=value[63-8*k -: 8];
        endfunction
        function logic [15:0] fold_checksum(logic [31:0] sum);
            while (sum >> 16) sum=(sum & 32'hffff)+(sum >> 16);
            return ~16'(sum);
        endfunction
        function void compare_frame();
            logic [31:0] ip_sum,udp_sum;
            logic [15:0] ip_check,udp_check;
            int unsigned off;
            expected_frame=new[TX_FRAME_BYTES]; foreach(expected_frame[i]) expected_frame[i]=0;
            // Ethernet and IPv4 headers.
            put64(0,64'h0200_0000_0002_0200);
            expected_frame[8]=8'h00; expected_frame[9]=8'h00; expected_frame[10]=8'h00; expected_frame[11]=8'h01;
            put16(12,16'h0800); expected_frame[14]=8'h45;
            put16(16,16'(TX_IP_BYTES)); put16(18,0); put16(20,16'h4000);
            expected_frame[22]=8'd64; expected_frame[23]=8'd17; put32(26,32'hc000_0201); put32(30,32'hc000_0202);
            ip_sum=0; for(int i=14;i<34;i+=2) ip_sum += {expected_frame[i],expected_frame[i+1]};
            ip_check=fold_checksum(ip_sum); put16(24,ip_check);
            // UDP header.
            put16(34,16'd18000); put16(36,16'd18001); put16(38,16'(TX_UDP_BYTES));
            off=42;
            put32(off,NETTSEND_TICKET_MAGIC); put16(off+4,NETTSEND_TICKET_VERSION);
            put16(off+6,{15'd0,current_command.staging.side}); put32(off+8,current_command.epoch);
            put32(off+12,0); put64(off+16,current_command.trigger_sequence);
            put64(off+24,current_command.ticket_id);
            for(int j=0;j<8;j++) expected_frame[off+32+j]=current_command.symbol[8*j +: 8];
            put32(off+40,current_command.staging.price); put32(off+44,current_command.staging.quantity);
            put64(off+48,current_command.ingress_timestamp);
            udp_sum=32'hc000+32'h0201+32'hc000+32'h0202+32'd17+32'(TX_UDP_BYTES)+
                    32'd18000+32'd18001+32'(TX_UDP_BYTES);
            for(int i=0;i<NETTSEND_TICKET_BYTES;i+=2) udp_sum += {expected_frame[off+i],expected_frame[off+i+1]};
            udp_check=fold_checksum(udp_sum); if(udp_check==0) udp_check=16'hffff;
            put16(40,udp_check);
            if(actual_frame.size()!=TX_FRAME_BYTES)
                `uvm_error("TX_FRAME_LENGTH",$sformatf("got %0d bytes expected %0d",actual_frame.size(),TX_FRAME_BYTES))
            else for(int i=0;i<TX_FRAME_BYTES;i++) if(actual_frame[i]!==expected_frame[i])
                `uvm_error("TX_FRAME_DATA",$sformatf("byte %0d got %02x expected %02x",i,actual_frame[i],expected_frame[i]))
        endfunction
        function void write_tx_observed(ns_tx_observation obs);
            latest=obs;
            if(obs.rst) begin actual_frame.delete(); collecting=0; return; end
            if(obs.tx_launch) begin
                if(expected_commands.size()==0) `uvm_error("TX_LAUNCH","serializer launched without accepted SEND")
                else begin
                    current_command=expected_commands.pop_front();
                    if(obs.tx_launch_command!==current_command)
                        `uvm_error("TX_COMMAND","launched command differs from accepted SEND")
                    if(obs.tx_command!==obs.tx_launch_command || !obs.tx_valid || !obs.tx_permitted ||
                       obs.tx_launch_timestamp!=obs.timestamp)
                        `uvm_error("TX_LAUNCH_META","launch metadata or queue handshake mismatch")
                end
                launch_timestamp=obs.tx_launch_timestamp;
                actual_frame.delete(); collecting=1; launch_count++;
            end
            if(obs.m_valid && obs.m_ready) begin
                if(!collecting) `uvm_error("TX_STREAM","stream beat without a launch")
                if(obs.m_sop != (actual_frame.size()==0)) `uvm_error("TX_SOP","SOP misplaced")
                for(int lane=0;lane<16;lane++) begin
                    if(obs.m_keep[lane]) actual_frame.push_back(obs.m_data[8*lane +: 8]);
                    else if(obs.m_data[8*lane +: 8]!==0) `uvm_error("TX_PADDING","inactive lane was nonzero")
                end
                if(obs.m_eop != (actual_frame.size()==TX_FRAME_BYTES)) `uvm_error("TX_EOP","EOP misplaced")
                if(obs.tx_complete) begin
                    compare_frame(); collecting=0; complete_count++;
                end
            end
        endfunction
        function void report_phase(uvm_phase phase);
            if(expected_commands.size()!=0 || collecting || complete_count!=accepted_count)
                `uvm_error("TX_DRAIN",$sformatf("accepted=%0d launched=%0d completed=%0d pending=%0d",
                    accepted_count,launch_count,complete_count,expected_commands.size()))
            if(latest==null || latest.tx_occupancy!=0 || latest.tx_busy ||
               latest.send_successes!=accepted_count || latest.send_rejections!=rejected_count)
                `uvm_error("TX_COUNTERS","queue counters, occupancy, or serializer busy state differ")
            `uvm_info("TX_SCOREBOARD",$sformatf("checked %0d SENDs, %0d serialized frames",accepted_count+rejected_count,complete_count),UVM_LOW)
        endfunction
    endclass

    class ns_tx_coverage extends uvm_subscriber #(ns_tx_item);
        `uvm_component_utils(ns_tx_coverage)
        covergroup send_cg with function sample(int unsigned kind,int unsigned reason,int unsigned locate,int unsigned side);
            option.per_instance=1;
            request_kind: coverpoint kind {bins accepted={0};bins disarmed={1};bins limit={2};bins duplicate={3};}
            outcome: coverpoint reason {bins ok={0};bins rejected={[1:5]};}
            symbol: coverpoint locate {bins loc12={12};bins loc500={500};}
            side: coverpoint side {bins buy={0};bins sell={1};}
            kind_outcome: cross request_kind,outcome;
        endgroup
        function new(string name,uvm_component parent); super.new(name,parent); send_cg=new(); endfunction
        function void write(ns_tx_item item); send_cg.sample(int'(item.kind),int'(item.observed_reason),item.locate,int'(item.staging.side)); endfunction
    endclass

    class ns_tx_env extends uvm_env;
        `uvm_component_utils(ns_tx_env)
        ns_tx_agent agent; ns_tx_scoreboard scoreboard; ns_tx_coverage coverage;
        function new(string name,uvm_component parent); super.new(name,parent); endfunction
        function void build_phase(uvm_phase phase);
            super.build_phase(phase); agent=ns_tx_agent::type_id::create("agent",this);
            scoreboard=ns_tx_scoreboard::type_id::create("scoreboard",this);
            coverage=ns_tx_coverage::type_id::create("coverage",this);
        endfunction
        function void connect_phase(uvm_phase phase);
            agent.driver.item_ap.connect(scoreboard.item_imp); agent.driver.item_ap.connect(coverage.analysis_export);
            agent.monitor.ap.connect(scoreboard.observed_imp);
        endfunction
    endclass

    `include "ns_tx_sequences.svh"
    `include "ns_tx_tests.svh"
endpackage
