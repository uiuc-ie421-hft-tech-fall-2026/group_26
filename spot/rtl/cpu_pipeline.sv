module cpu_pipeline
import rv32i_types::*;
(
    input   logic           clk,
    input   logic           rst,

    output  logic   [31:0]  imem_addr,
    output  logic   [3:0]   imem_rmask,
    input   logic   [31:0]  imem_rdata,
    input   logic           imem_resp,

    output  logic   [31:0]  dmem_addr,
    output  logic   [3:0]   dmem_rmask,
    output  logic   [3:0]   dmem_wmask,
    input   logic   [31:0]  dmem_rdata,
    output  logic   [31:0]  dmem_wdata,
    input   logic           dmem_resp,

    input   logic           pkt_valid,
    input   logic   [15:0]  pkt_len,
    output  logic           pkt_pop,
    output  logic   [15:0]  pkt_addr,
    input   logic   [31:0]  pkt_rdata
);

    logic   [63:0]  order;

    logic           commit;
    logic   [31:0]  pc;
    logic   [31:0]  pc_next;

    logic   [2:0]   funct3;
    logic   [6:0]   funct7;
    logic   [6:0]   opcode;
    logic   [31:0]  i_imm;
    logic   [31:0]  s_imm;
    logic   [31:0]  b_imm;
    logic   [31:0]  u_imm;
    logic   [31:0]  j_imm;
    logic   [4:0]   rs1_s;
    logic   [4:0]   rs2_s;
    logic   [4:0]   rd_s;

    logic           regf_we;
    logic   [31:0]  rs1_v;
    logic   [31:0]  rs2_v;
    logic   [31:0]  rd_v;

    regfile regfile(
        .*
    );

    if_id_stage_reg_t if_id_reg, if_id_reg_next;
    id_ex_stage_reg_t id_ex_reg, id_ex_reg_next;
    ex_mem_stage_reg_t ex_mem_reg, ex_mem_reg_next;
    mem_wb_stage_reg_t mem_wb_reg, mem_wb_reg_next;

    logic branch_taken;
    logic [31:0] branch_target;

    logic dmem_stall;

    logic id_is_jal;
    logic [31:0] id_jal_target;
    logic imem_stall, global_stall;
    logic load_use_hazard;
    logic stale_fetch;

    assign imem_stall = !imem_resp;
    assign dmem_stall = (id_ex_reg.mem_read || id_ex_reg.mem_write) && !dmem_resp;
    assign global_stall = imem_stall || dmem_stall || load_use_hazard;
    assign commit = !dmem_stall && (mem_wb_reg.inst != 32'h00000000);

    always_ff @(posedge clk) begin
        if (rst) begin
            pc         <= 32'haaaaa000;
            order      <= '0;
            if_id_reg  <= '0;
            id_ex_reg  <= '0;
            ex_mem_reg <= '0;
            mem_wb_reg <= '0;
            stale_fetch <= 1'b0;
        end 
        else if (dmem_stall) begin
        end
        else if (imem_stall) begin
            ex_mem_reg <= ex_mem_reg_next;
            mem_wb_reg <= mem_wb_reg_next;
            id_ex_reg  <= id_ex_reg_next;
            if_id_reg <= '0;
            if (branch_taken) begin
                pc <= branch_target- 32'd4;
                if_id_reg <= '0;
                id_ex_reg <= '0;
                order <= id_ex_reg.order + 1'd1;
                stale_fetch <= 1'b1;
            end
        end
        else begin
            ex_mem_reg <= ex_mem_reg_next;
            mem_wb_reg <= mem_wb_reg_next;
            if (stale_fetch) begin
                stale_fetch <= 1'b0;
                pc <= pc+ 32'd4;
            end
            else if (branch_taken) begin
                pc <= branch_target;
                if_id_reg <= '0;
                id_ex_reg <= '0;
                order <= id_ex_reg.order + 1'd1;
            end
            else if (load_use_hazard) begin
                id_ex_reg <='0;
            end
            else begin
                pc         <= pc_next;
                if_id_reg  <= if_id_reg_next;
                id_ex_reg  <= id_ex_reg_next;
                order <= order + 1'd1;
            end
        end
    end

    always_comb begin
        imem_addr = pc;
        
        if (imem_resp && !global_stall) begin
            imem_addr = pc_next;
        end
        
        imem_rmask = 4'b1111;
        
        if_id_reg_next = if_id_reg;
        if (imem_resp && !global_stall) begin
            if_id_reg_next.inst = imem_rdata;
            if_id_reg_next.pc = pc; 
            if_id_reg_next.order = order;
        end
    end

    assign pc_next = branch_taken ? branch_target : (pc + 32'd4);

    //id stage
    assign funct3 = if_id_reg.inst[14:12];
    assign funct7 = if_id_reg.inst[31:25];
    assign opcode = if_id_reg.inst[6:0];
    assign i_imm  = {{21{if_id_reg.inst[31]}}, if_id_reg.inst[30:20]};
    assign u_imm  = {if_id_reg.inst[31:12], 12'h000};
    assign s_imm  = {{21{if_id_reg.inst[31]}}, if_id_reg.inst[30:25], if_id_reg.inst[11:7]};
    assign b_imm  = {{20{if_id_reg.inst[31]}}, if_id_reg.inst[7], if_id_reg.inst[30:25], if_id_reg.inst[11:8], 1'b0};
    assign j_imm  = {{12{if_id_reg.inst[31]}}, if_id_reg.inst[19:12], if_id_reg.inst[20], if_id_reg.inst[30:21], 1'b0};
    assign rs1_s  = if_id_reg.inst[19:15];
    assign rs2_s  = if_id_reg.inst[24:20];

    logic [31:0] imm_id;
    alu_ops aluop_id;
    alu_m1_sel_t alu_m1_sel_id;
    alu_m2_sel_t alu_m2_sel_id;
    logic regfile_we_id;
    logic [2:0] cmpop_id;
    logic use_cmp_id;
    logic mem_read_id, mem_write_id;

    always_comb begin
        imm_id = '0;
        aluop_id = alu_op_add;
        alu_m1_sel_id = rs1_out;
        alu_m2_sel_id = rs2_out;
        regfile_we_id = 1'b0;
        cmpop_id = 3'b000;
        use_cmp_id = 1'b0;
        mem_read_id = 1'b0;
        mem_write_id = 1'b0;

        unique case (opcode)
            op_b_lui: begin
                imm_id = u_imm;
                regfile_we_id = 1'b1;
                alu_m2_sel_id = imm_out;
                alu_m1_sel_id = zero_out;
            end

            op_b_auipc: begin
                imm_id = u_imm;
                regfile_we_id = 1'b1;
                alu_m1_sel_id = pc_out;
                alu_m2_sel_id = imm_out;
            end

            op_b_jal: begin
                imm_id = j_imm;
                regfile_we_id = 1'b1;
                alu_m1_sel_id = pc_out;
                alu_m2_sel_id = imm_out;
            end

            op_b_jalr: begin
                imm_id = i_imm;
                regfile_we_id = 1'b1;
                alu_m1_sel_id = pc_out;
                alu_m2_sel_id = imm_out;
            end

            op_b_br: begin
                imm_id = b_imm;
                regfile_we_id = 1'b0;
                cmpop_id = funct3;
                use_cmp_id = 1'b1;
                alu_m1_sel_id = rs1_out;
                alu_m2_sel_id = rs2_out;
            end

            op_b_imm: begin
                imm_id = i_imm;
                alu_m2_sel_id = imm_out;
                regfile_we_id = 1'b1;

                unique case (funct3)
                    arith_f3_slt: begin
                        cmpop_id = branch_f3_blt;
                        use_cmp_id = 1'b1;
                    end
                    arith_f3_sltu: begin
                        cmpop_id = branch_f3_bltu;
                        use_cmp_id = 1'b1;
                    end
                    arith_f3_sr: begin
                        if (funct7[5] == 1'b1) begin
                            aluop_id = alu_op_sra;
                        end else begin
                            aluop_id = alu_op_srl;
                        end
                    end
                    default: begin
                        aluop_id = alu_ops'(funct3);
                    end
                endcase
            end

            op_b_reg: begin
                alu_m2_sel_id = rs2_out;
                alu_m1_sel_id = rs1_out;
                regfile_we_id = 1'b1;

                unique case (funct3)
                    arith_f3_slt: begin
                        cmpop_id = branch_f3_blt;
                        use_cmp_id = 1'b1;
                    end
                    arith_f3_sltu: begin
                        cmpop_id = branch_f3_bltu;
                        use_cmp_id = 1'b1;
                    end
                    arith_f3_sr: begin
                        if (funct7[5] == 1'b1) begin
                            aluop_id = alu_op_sra;
                        end else begin
                            aluop_id = alu_op_srl;
                        end
                    end
                    arith_f3_add: begin
                        if (funct7[5] == 1'b1) begin
                            aluop_id = alu_op_sub;
                        end else begin
                            aluop_id = alu_op_add;
                        end
                    end
                    default: begin
                        aluop_id = alu_ops'(funct3);
                    end
                endcase
            end
            op_b_load: begin
                imm_id = i_imm;
                alu_m2_sel_id = imm_out;
                regfile_we_id = 1'b1;
                mem_read_id = 1'b1;
            end
            op_b_store: begin
                imm_id = s_imm;
                alu_m2_sel_id = imm_out;
                regfile_we_id = 1'b0;
                mem_write_id = 1'b1;
            end
            op_b_pkt: begin
                imm_id = i_imm;
                alu_m1_sel_id = rs1_out;
                alu_m2_sel_id = imm_out;
                regfile_we_id = (funct3 != pkt_f3_pop);
            end
            default: begin
                regfile_we_id = 1'b0;
            end
        endcase

        id_is_jal = (opcode == op_b_jal);
        id_jal_target = if_id_reg.pc + j_imm;

        id_ex_reg_next.inst = if_id_reg.inst;
        id_ex_reg_next.pc = if_id_reg.pc;
        id_ex_reg_next.order = if_id_reg.order;
        id_ex_reg_next.alu_m1_sel = alu_m1_sel_id;
        id_ex_reg_next.alu_m2_sel = alu_m2_sel_id;
        id_ex_reg_next.alu_op = aluop_id;
        id_ex_reg_next.rs1_data = rs1_v;
        id_ex_reg_next.rs2_data = rs2_v;
        id_ex_reg_next.rd = if_id_reg.inst[11:7];
        id_ex_reg_next.regfile_we = regfile_we_id;
        id_ex_reg_next.cmpop = cmpop_id;
        id_ex_reg_next.use_cmp = use_cmp_id;
        id_ex_reg_next.imm = imm_id;
        id_ex_reg_next.mem_read = mem_read_id;
        id_ex_reg_next.mem_write = mem_write_id;
        id_ex_reg_next.funct3 = funct3;
    end

    //forwarding for execute
    logic [31:0] forwarded_rs1, forwarded_rs2;

    //execute
    logic [31:0] alu_in1, alu_in2, alu_out, cmp_result;
    logic cmp_en;
    logic is_branch, is_jal, is_jalr;

    logic [31:0] dmem_addr_ex;
    logic [3:0] dmem_rmask_ex, dmem_wmask_ex;
    logic [31:0] dmem_wdata_ex;

    assign is_branch = (id_ex_reg.inst[6:0] == op_b_br);
    assign is_jal = (id_ex_reg.inst[6:0] == op_b_jal);
    assign is_jalr = (id_ex_reg.inst[6:0] == op_b_jalr);

    always_comb begin
        forwarded_rs1 = id_ex_reg.rs1_data;
        forwarded_rs2 = id_ex_reg.rs2_data;

        //forward from mem stage
        if (ex_mem_reg.regfile_we && (ex_mem_reg.rd != 5'd0) && (ex_mem_reg.rd == id_ex_reg.inst[19:15])) begin
            forwarded_rs1 = ex_mem_reg.alu_result;
        end
        if (ex_mem_reg.regfile_we && (ex_mem_reg.rd != 5'd0) && (ex_mem_reg.rd == id_ex_reg.inst[24:20])) begin
            forwarded_rs2 = ex_mem_reg.alu_result;
        end

        if (mem_wb_reg.regfile_we && (mem_wb_reg.rd != 5'd0) && (mem_wb_reg.rd == id_ex_reg.inst[19:15]) && !(ex_mem_reg.regfile_we && (ex_mem_reg.rd != 5'd0) && (ex_mem_reg.rd == id_ex_reg.inst[19:15]))) begin
            forwarded_rs1 = rd_v;
        end
        if (mem_wb_reg.regfile_we && (mem_wb_reg.rd != 5'd0) && (mem_wb_reg.rd == id_ex_reg.inst[24:20]) && !(ex_mem_reg.regfile_we && (ex_mem_reg.rd != 5'd0) && (ex_mem_reg.rd == id_ex_reg.inst[24:20]))) begin
            forwarded_rs2 = rd_v;
        end

        unique case (id_ex_reg.alu_m1_sel)
            rs1_out: alu_in1 = forwarded_rs1;
            pc_out: alu_in1 = id_ex_reg.pc;
            zero_out: alu_in1 = 32'd0;
            default: alu_in1 = 32'd0;
        endcase

        if (id_ex_reg.alu_m2_sel == rs2_out) begin
            alu_in2 = forwarded_rs2;
        end else begin
            alu_in2 = id_ex_reg.imm;
        end

        unique case (id_ex_reg.alu_op)
            alu_op_add: alu_out = alu_in1 + alu_in2;
            alu_op_sll: alu_out = alu_in1 << alu_in2[4:0];
            alu_op_sra: alu_out = unsigned'(signed'(alu_in1) >>> alu_in2[4:0]);
            alu_op_sub: alu_out = alu_in1 - alu_in2;
            alu_op_xor: alu_out = alu_in1 ^ alu_in2;
            alu_op_srl: alu_out = alu_in1 >> alu_in2[4:0];
            alu_op_or : alu_out = alu_in1 | alu_in2;
            alu_op_and: alu_out = alu_in1 & alu_in2;
            default   : alu_out = 'x;
        endcase

        unique case (id_ex_reg.cmpop)
            branch_f3_beq: cmp_en = (alu_in1 == alu_in2);
            branch_f3_bne: cmp_en = (alu_in1 != alu_in2);
            branch_f3_blt: cmp_en = (signed'(alu_in1) < signed'(alu_in2));
            branch_f3_bge: cmp_en = (signed'(alu_in1) >= signed'(alu_in2));
            branch_f3_bltu: cmp_en = (unsigned'(alu_in1) < unsigned'(alu_in2));
            branch_f3_bgeu: cmp_en = (unsigned'(alu_in1) >= unsigned'(alu_in2));
            default: cmp_en = 1'b0;
        endcase
        cmp_result = {31'd0, cmp_en};
        
        branch_taken = 1'b0;
        branch_target = 32'd0;

        if (is_branch && cmp_en) begin
            branch_taken = 1'b1;
            branch_target = id_ex_reg.pc + id_ex_reg.imm;
        end 
        else if (is_jal) begin
            branch_taken = 1'b1;
            branch_target = id_ex_reg.pc + id_ex_reg.imm;
        end 
        else if (is_jalr) begin
            branch_taken = 1'b1;
            branch_target = (forwarded_rs1 + id_ex_reg.imm) & ~32'd1;
        end
        
        if (is_jal || is_jalr) begin
            ex_mem_reg_next.alu_result = id_ex_reg.pc + 32'd4;
        end else begin
            ex_mem_reg_next.alu_result = id_ex_reg.use_cmp ? cmp_result : alu_out;
        end

        if (id_ex_reg.inst[6:0] == op_b_pkt) begin
            unique case (id_ex_reg.funct3)
                pkt_f3_lb: ex_mem_reg_next.alu_result = {24'd0, pkt_rdata[7:0]};
                pkt_f3_lh: ex_mem_reg_next.alu_result = {16'd0, pkt_rdata[7:0], pkt_rdata[15:8]};
                pkt_f3_lw: ex_mem_reg_next.alu_result = {pkt_rdata[7:0], pkt_rdata[15:8], pkt_rdata[23:16], pkt_rdata[31:24]};
                pkt_f3_valid: ex_mem_reg_next.alu_result = {31'd0, pkt_valid};
                pkt_f3_len: ex_mem_reg_next.alu_result = {16'd0, pkt_len};
                pkt_f3_pop: begin
                    ex_mem_reg_next.alu_result = 32'd0;
                    ex_mem_reg_next.regfile_we = 1'b0;
                    ex_mem_reg_next.rd = 5'd0;
                end
                default: ex_mem_reg_next.alu_result = 32'd0;
            endcase
        end

        ex_mem_reg_next.inst = id_ex_reg.inst;
        ex_mem_reg_next.pc = id_ex_reg.pc;
        ex_mem_reg_next.order = id_ex_reg.order;
        if (id_ex_reg.mem_write) begin
            ex_mem_reg_next.regfile_we = 1'b0;
            ex_mem_reg_next.rd = 5'd0;
        end else begin
            ex_mem_reg_next.regfile_we = id_ex_reg.regfile_we;
            ex_mem_reg_next.rd = id_ex_reg.rd;
        end
        if (is_branch) begin
            ex_mem_reg_next.regfile_we = 1'b0; //branch does not write regfile
            ex_mem_reg_next.rd = 5'd0;
        end
        ex_mem_reg_next.rs1_data = forwarded_rs1;
        ex_mem_reg_next.rs2_data = forwarded_rs2;
        ex_mem_reg_next.mem_read = id_ex_reg.mem_read;
        ex_mem_reg_next.mem_write = id_ex_reg.mem_write;
        ex_mem_reg_next.funct3 = id_ex_reg.funct3;
        ex_mem_reg_next.mem_addr = dmem_addr_ex;
        ex_mem_reg_next.mem_rmask = dmem_rmask_ex;
        ex_mem_reg_next.mem_wmask = dmem_wmask_ex;
        ex_mem_reg_next.mem_wdata = dmem_wdata_ex;
        ex_mem_reg_next.mem_rdata = dmem_rdata;

        if (branch_taken) begin
            ex_mem_reg_next.pc_wdata = branch_target;
        end 
        else if (is_jal) begin
            ex_mem_reg_next.pc_wdata = id_ex_reg.pc + id_ex_reg.imm;
        end
        else begin
            ex_mem_reg_next.pc_wdata = id_ex_reg.pc + 32'd4;
        end
    end

    logic [31:0] alu_output;
    always_comb begin
        dmem_addr_ex = (forwarded_rs1 + id_ex_reg.imm) & ~32'h3;
        dmem_rmask_ex = 4'b0000;
        dmem_wmask_ex = 4'b0000;
        dmem_wdata_ex = '0;
        alu_output = forwarded_rs1 + id_ex_reg.imm;
        if (id_ex_reg.mem_read) begin
            unique case (id_ex_reg.funct3)
                load_f3_lb, load_f3_lbu: dmem_rmask_ex = 4'b0001 << alu_output[1:0];
                load_f3_lh, load_f3_lhu: dmem_rmask_ex = 4'b0011 << alu_output[1:0];
                load_f3_lw             : dmem_rmask_ex = 4'b1111;
                default: dmem_rmask_ex = 4'b0000;
            endcase
        end

        if (id_ex_reg.mem_write) begin
            unique case (id_ex_reg.funct3)
                store_f3_sb: begin
                    dmem_wmask_ex = 4'b0001 << alu_output[1:0];
                    dmem_wdata_ex[8*alu_output[1:0] +: 8] = forwarded_rs2[7:0];
                end
                store_f3_sh: begin
                    dmem_wmask_ex = 4'b0011 << alu_output[1:0];
                    dmem_wdata_ex[16*alu_output[1] +: 16] = forwarded_rs2[15:0];
                end
                store_f3_sw: begin
                    dmem_wmask_ex = 4'b1111;
                    dmem_wdata_ex = forwarded_rs2;
                end
                default: begin
                    dmem_wmask_ex = 4'b0000;
                    dmem_wdata_ex = '0;
                end
            endcase
        end
    end

    assign dmem_addr  = dmem_addr_ex;
    assign dmem_rmask = dmem_rmask_ex;
    assign dmem_wmask = dmem_wmask_ex;
    assign dmem_wdata = dmem_wdata_ex;

    logic [31:0] pkt_addr_full;
    assign pkt_addr_full = forwarded_rs1 + id_ex_reg.imm;
    assign pkt_addr = pkt_addr_full[15:0];
    assign pkt_pop = (id_ex_reg.inst[6:0] == op_b_pkt) &&
                     (id_ex_reg.funct3 == pkt_f3_pop) &&
                     !dmem_stall && !imem_stall;

    //mem
    always_comb begin
        mem_wb_reg_next = ex_mem_reg;
        mem_wb_reg_next.mem_rdata = dmem_rdata;
    end
    
    //wb
    logic [31:0] real_load_data;

    always_comb begin
        rd_v = mem_wb_reg.alu_result;
        real_load_data = mem_wb_reg.mem_rdata;
        if (mem_wb_reg.mem_read) begin
            unique case (mem_wb_reg.funct3)
                load_f3_lb:  rd_v = {{24{real_load_data[8*mem_wb_reg.alu_result[1:0] + 7]}}, real_load_data[8*mem_wb_reg.alu_result[1:0] +: 8]};
                load_f3_lbu: rd_v = {24'd0, real_load_data[8*mem_wb_reg.alu_result[1:0] +: 8]};
                load_f3_lh:  rd_v = {{16{real_load_data[16*mem_wb_reg.alu_result[1] + 15]}}, real_load_data[16*mem_wb_reg.alu_result[1] +: 16]};
                load_f3_lhu: rd_v = {16'd0, real_load_data[16*mem_wb_reg.alu_result[1] +: 16]};
                load_f3_lw:  rd_v = real_load_data;
                default:     rd_v = 'x;
            endcase
        end
    end
    assign rd_s = mem_wb_reg.rd;
    assign regf_we = mem_wb_reg.regfile_we && (mem_wb_reg.rd != 5'd0);


    //hazard detection
    logic [31:0] load_addr;
    logic [31:0] store_addr_exmem;
    logic [31:0] store_addr_memwb;
    logic [31:0] store_addr_idex;
    always_comb begin
        load_use_hazard = 1'b0;
        if (id_ex_reg.mem_read && imem_resp && !dmem_stall) begin
            // check if instr in id uses load dest
            if ((id_ex_reg.rd == if_id_reg.inst[19:15]) || (id_ex_reg.rd == if_id_reg.inst[24:20])) begin
                if (id_ex_reg.rd != 5'd0) begin
                    load_use_hazard = 1'b1;
                end
            end
        end
        load_addr = (rs1_v + i_imm) & ~32'h3;
    end

    logic           monitor_valid;
    logic   [63:0]  monitor_order;
    logic   [31:0]  monitor_inst;
    logic   [4:0]   monitor_rs1_addr;
    logic   [4:0]   monitor_rs2_addr;
    logic   [31:0]  monitor_rs1_rdata;
    logic   [31:0]  monitor_rs2_rdata;
    logic           monitor_regf_we;
    logic   [4:0]   monitor_rd_addr;
    logic   [31:0]  monitor_rd_wdata;
    logic   [31:0]  monitor_pc_rdata;
    logic   [31:0]  monitor_pc_wdata;
    logic   [31:0]  monitor_mem_addr;
    logic   [3:0]   monitor_mem_rmask;
    logic   [3:0]   monitor_mem_wmask;
    logic   [31:0]  monitor_mem_rdata;
    logic   [31:0]  monitor_mem_wdata;

    assign monitor_valid     = commit; 
    assign monitor_order     = mem_wb_reg.order;
    assign monitor_inst      = mem_wb_reg.inst;
    assign monitor_rs1_addr  = mem_wb_reg.inst[19:15];
    assign monitor_rs2_addr  = mem_wb_reg.inst[24:20];
    assign monitor_rs1_rdata = mem_wb_reg.rs1_data;
    assign monitor_rs2_rdata = mem_wb_reg.rs2_data;
    assign monitor_regf_we   = mem_wb_reg.regfile_we && (mem_wb_reg.rd != 5'd0);
    assign monitor_rd_addr   = mem_wb_reg.rd;
    assign monitor_rd_wdata  = rd_v;
    assign monitor_pc_rdata  = mem_wb_reg.pc;
    assign monitor_pc_wdata  = mem_wb_reg.pc_wdata; 
    assign monitor_mem_addr  = mem_wb_reg.mem_addr;
    assign monitor_mem_rmask = mem_wb_reg.mem_rmask;
    assign monitor_mem_wmask = mem_wb_reg.mem_wmask;
    assign monitor_mem_rdata = real_load_data;
    assign monitor_mem_wdata = mem_wb_reg.mem_wdata;

endmodule : cpu_pipeline
