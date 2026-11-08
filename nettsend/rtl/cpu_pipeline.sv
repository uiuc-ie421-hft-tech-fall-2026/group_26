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
    logic   [63:0]  cycle_ctr;
    logic   [63:0]  instret_ctr;

    logic           commit;
    logic   [31:0]  pc;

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

    if_id_stage_reg_t  if_id_reg,  if_id_reg_next;
    id_ex_stage_reg_t  id_ex_reg,  id_ex_reg_next;
    ex_mem_stage_reg_t ex_mem_reg, ex_mem_reg_next;
    mem_wb_stage_reg_t mem_wb_reg, mem_wb_reg_next;

    logic branch_taken;
    logic [31:0] branch_target;

    logic mem_busy;
    logic mem_fire;
    logic ex_fire;
    logic id_fire;
    logic load_use_hazard;
    logic redirect;

    // ------------------------------------------------------------------
    // Fetch request / skid
    // ------------------------------------------------------------------
    logic        fetch_pending;
    logic [31:0] fetch_addr;
    logic        drop_resp;
    logic        skid_valid;
    logic [31:0] skid_inst;
    logic [31:0] skid_pc;
    logic [63:0] skid_order;

    logic        fetch_accept;   // IF/ID can take a new instruction
    logic        imem_issue;     // presenting a fetch this cycle
    logic        resp_take;      // a response that is not dropped

    assign mem_busy = ex_mem_reg.valid && (ex_mem_reg.mem_read || ex_mem_reg.mem_write) && !dmem_resp;
    assign mem_fire = ex_mem_reg.valid && !mem_busy;
    // EX fires when it has a valid instr and MEM can accept a new one
    assign ex_fire  = id_ex_reg.valid && !mem_busy;
    assign redirect = ex_fire && branch_taken;

    // Load-use: ID uses rd of a load currently in EX that will fire into MEM
    always_comb begin
        load_use_hazard = 1'b0;
        if (id_ex_reg.valid && id_ex_reg.mem_read && if_id_reg.valid && !mem_busy) begin
            if (id_ex_reg.rd != 5'd0) begin
                if ((id_ex_reg.rd == if_id_reg.inst[19:15]) ||
                    (id_ex_reg.rd == if_id_reg.inst[24:20]))
                    load_use_hazard = 1'b1;
            end
        end
    end

    // ID fires into EX when EX can accept and no load-use bubble needed
    assign id_fire = if_id_reg.valid && !mem_busy && !load_use_hazard && !redirect;

    // IF/ID can accept when empty, or when ID is firing (vacating), and not redirecting
    assign fetch_accept = (!if_id_reg.valid || id_fire) && !redirect;

    assign resp_take = imem_resp && fetch_pending && !drop_resp;

    always_ff @(posedge clk) begin
        if (rst) begin
            pc            <= 32'haaaaa000;
            order         <= '0;
            cycle_ctr     <= '0;
            instret_ctr   <= '0;
            fetch_pending <= 1'b0;
            fetch_addr    <= 32'haaaaa000;
            drop_resp     <= 1'b0;
            skid_valid    <= 1'b0;
            skid_inst     <= '0;
            skid_pc       <= '0;
            skid_order    <= '0;
            if_id_reg     <= '0;
            id_ex_reg     <= '0;
            ex_mem_reg    <= '0;
            mem_wb_reg    <= '0;
        end else begin
            cycle_ctr <= cycle_ctr + 64'd1;
            if (mem_wb_reg.valid)
                instret_ctr <= instret_ctr + 64'd1;

            // ----------------------------------------------------------
            // MEM / WB
            // ----------------------------------------------------------
            if (mem_fire) begin
                mem_wb_reg <= mem_wb_reg_next;
            end else begin
                mem_wb_reg <= '0; // bubble: no double-retire
            end

            // ----------------------------------------------------------
            // EX / MEM
            // ----------------------------------------------------------
            if (!mem_busy) begin
                if (ex_fire) begin
                    ex_mem_reg <= ex_mem_reg_next;
                end else begin
                    ex_mem_reg <= '0;
                end
            end
            // else hold ex_mem_reg (ownership of outstanding mem op)

            // Refresh EX operands while held (producer may pass WB)
            if (id_ex_reg.valid && mem_busy) begin
                id_ex_reg.rs1_data <= forwarded_rs1_held;
                id_ex_reg.rs2_data <= forwarded_rs2_held;
            end

            // ----------------------------------------------------------
            // ID / EX
            // ----------------------------------------------------------
            if (redirect) begin
                id_ex_reg <= '0;
            end else if (!mem_busy) begin
                if (load_use_hazard) begin
                    id_ex_reg <= '0; // bubble
                end else if (id_fire) begin
                    id_ex_reg <= id_ex_reg_next;
                end else if (ex_fire) begin
                    id_ex_reg <= '0;
                end
            end

            // ----------------------------------------------------------
            // IF / ID + fetch / skid / redirect
            // ----------------------------------------------------------
            if (redirect) begin
                if_id_reg  <= '0;
                skid_valid <= 1'b0;
                pc         <= branch_target;
                order      <= id_ex_reg.order + 64'd1;
                if (fetch_pending && !imem_resp) begin
                    drop_resp <= 1'b1;
                end else begin
                    drop_resp     <= 1'b0;
                    fetch_pending <= 1'b0;
                end
            end else begin
                // Default: vacate IF/ID when ID fires (may be overwritten below)
                if (id_fire)
                    if_id_reg.valid <= 1'b0;

                // Prefer skid drain, else take memory response
                if (skid_valid && (id_fire || !if_id_reg.valid)) begin
                    if_id_reg.valid <= 1'b1;
                    if_id_reg.inst  <= skid_inst;
                    if_id_reg.pc    <= skid_pc;
                    if_id_reg.order <= skid_order;
                    skid_valid      <= 1'b0;
                end else if (resp_take) begin
                    if (id_fire || !if_id_reg.valid) begin
                        if_id_reg.valid <= 1'b1;
                        if_id_reg.inst  <= imem_rdata;
                        if_id_reg.pc    <= fetch_addr;
                        if_id_reg.order <= order;
                    end else if (!skid_valid) begin
                        skid_valid <= 1'b1;
                        skid_inst  <= imem_rdata;
                        skid_pc    <= fetch_addr;
                        skid_order <= order;
                    end
                    order         <= order + 64'd1;
                    pc            <= fetch_addr + 32'd4;
                    fetch_pending <= 1'b0;
                end else if (imem_resp && fetch_pending && drop_resp) begin
                    drop_resp     <= 1'b0;
                    fetch_pending <= 1'b0;
                end

                // Launch a new fetch only when idle (no pending, no skid)
                // Use post-response PC: if we accepted a resp this cycle, wait.
                if (!fetch_pending && !skid_valid && !resp_take && !drop_resp &&
                    (!if_id_reg.valid || id_fire)) begin
                    fetch_pending <= 1'b1;
                    fetch_addr    <= pc;
                end
            end
        end
    end

    // Hold imem request while pending. In the response cycle, drop rmask so the
    // memory does not latch the same address as a second request (contract: a
    // request still visible in the resp cycle is a *new* request).
    always_comb begin
        imem_issue = 1'b0;
        imem_addr  = fetch_pending ? fetch_addr : pc;
        if (fetch_pending && !(imem_resp && !drop_resp))
            imem_rmask = 4'hf;
        else
            imem_rmask = 4'h0;
    end

    // ------------------------------------------------------------------
    // Decode
    // ------------------------------------------------------------------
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
                cmpop_id = funct3;
                use_cmp_id = 1'b1;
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
                        aluop_id = funct7[5] ? alu_op_sra : alu_op_srl;
                    end
                    default: aluop_id = alu_ops'(funct3);
                endcase
            end
            op_b_reg: begin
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
                        aluop_id = funct7[5] ? alu_op_sra : alu_op_srl;
                    end
                    arith_f3_add: begin
                        aluop_id = funct7[5] ? alu_op_sub : alu_op_add;
                    end
                    default: aluop_id = alu_ops'(funct3);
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
                mem_write_id = 1'b1;
            end
            op_b_pkt: begin
                imm_id = i_imm;
                alu_m2_sel_id = imm_out;
                regfile_we_id = (funct3 != pkt_f3_pop);
            end
            op_b_system: begin
                // csrrs rd, csr, x0 only; other SYSTEM encodings are nops
                if (funct3 == 3'b010 && rs1_s == 5'd0)
                    regfile_we_id = 1'b1;
            end
            default: ;
        endcase

        id_ex_reg_next = '0;
        id_ex_reg_next.valid = if_id_reg.valid;
        id_ex_reg_next.inst = if_id_reg.inst;
        id_ex_reg_next.pc = if_id_reg.pc;
        id_ex_reg_next.order = if_id_reg.order;
        id_ex_reg_next.alu_m1_sel = alu_m1_sel_id;
        id_ex_reg_next.alu_m2_sel = alu_m2_sel_id;
        id_ex_reg_next.alu_op = aluop_id;
        id_ex_reg_next.rs1_data = rs1_v;
        id_ex_reg_next.rs2_data = rs2_v;
        id_ex_reg_next.rd = if_id_reg.inst[11:7];
        id_ex_reg_next.rs1_s = rs1_s;
        id_ex_reg_next.rs2_s = rs2_s;
        id_ex_reg_next.regfile_we = regfile_we_id;
        id_ex_reg_next.cmpop = cmpop_id;
        id_ex_reg_next.use_cmp = use_cmp_id;
        id_ex_reg_next.imm = imm_id;
        id_ex_reg_next.mem_read = mem_read_id;
        id_ex_reg_next.mem_write = mem_write_id;
        id_ex_reg_next.funct3 = funct3;
    end

    // ------------------------------------------------------------------
    // Execute + forwarding
    // ------------------------------------------------------------------
    logic [31:0] forwarded_rs1, forwarded_rs2;
    logic [31:0] forwarded_rs1_held, forwarded_rs2_held;
    logic [31:0] alu_in1, alu_in2, alu_out, cmp_result;
    logic cmp_en;
    logic is_branch, is_jal, is_jalr;
    logic [31:0] dmem_addr_ex;
    logic [3:0]  dmem_rmask_ex, dmem_wmask_ex;
    logic [31:0] dmem_wdata_ex;
    logic [31:0] eff_addr;

    assign is_branch = (id_ex_reg.inst[6:0] == op_b_br);
    assign is_jal    = (id_ex_reg.inst[6:0] == op_b_jal);
    assign is_jalr   = (id_ex_reg.inst[6:0] == op_b_jalr);

    always_comb begin
        // Forwarding sources: prefer MEM (completed alu/load), then WB
        forwarded_rs1 = id_ex_reg.rs1_data;
        forwarded_rs2 = id_ex_reg.rs2_data;

        // From EX/MEM: only non-load results (load data not ready)
        if (ex_mem_reg.valid && ex_mem_reg.regfile_we && !ex_mem_reg.mem_read &&
            (ex_mem_reg.rd != 5'd0) && (ex_mem_reg.rd == id_ex_reg.rs1_s))
            forwarded_rs1 = ex_mem_reg.alu_result;
        if (ex_mem_reg.valid && ex_mem_reg.regfile_we && !ex_mem_reg.mem_read &&
            (ex_mem_reg.rd != 5'd0) && (ex_mem_reg.rd == id_ex_reg.rs2_s))
            forwarded_rs2 = ex_mem_reg.alu_result;

        // From WB
        if (mem_wb_reg.valid && mem_wb_reg.regfile_we && (mem_wb_reg.rd != 5'd0) &&
            (mem_wb_reg.rd == id_ex_reg.rs1_s) &&
            !(ex_mem_reg.valid && ex_mem_reg.regfile_we && !ex_mem_reg.mem_read &&
              (ex_mem_reg.rd != 5'd0) && (ex_mem_reg.rd == id_ex_reg.rs1_s)))
            forwarded_rs1 = rd_v;
        if (mem_wb_reg.valid && mem_wb_reg.regfile_we && (mem_wb_reg.rd != 5'd0) &&
            (mem_wb_reg.rd == id_ex_reg.rs2_s) &&
            !(ex_mem_reg.valid && ex_mem_reg.regfile_we && !ex_mem_reg.mem_read &&
              (ex_mem_reg.rd != 5'd0) && (ex_mem_reg.rd == id_ex_reg.rs2_s)))
            forwarded_rs2 = rd_v;

        // Held-refresh uses same paths (WB may be the only live producer)
        forwarded_rs1_held = forwarded_rs1;
        forwarded_rs2_held = forwarded_rs2;

        unique case (id_ex_reg.alu_m1_sel)
            rs1_out:  alu_in1 = forwarded_rs1;
            pc_out:   alu_in1 = id_ex_reg.pc;
            zero_out: alu_in1 = 32'd0;
            default:  alu_in1 = 32'd0;
        endcase

        alu_in2 = (id_ex_reg.alu_m2_sel == rs2_out) ? forwarded_rs2 : id_ex_reg.imm;

        unique case (id_ex_reg.alu_op)
            alu_op_add: alu_out = alu_in1 + alu_in2;
            alu_op_sll: alu_out = alu_in1 << alu_in2[4:0];
            alu_op_sra: alu_out = unsigned'(signed'(alu_in1) >>> alu_in2[4:0]);
            alu_op_sub: alu_out = alu_in1 - alu_in2;
            alu_op_xor: alu_out = alu_in1 ^ alu_in2;
            alu_op_srl: alu_out = alu_in1 >> alu_in2[4:0];
            alu_op_or : alu_out = alu_in1 | alu_in2;
            alu_op_and: alu_out = alu_in1 & alu_in2;
            default   : alu_out = '0;
        endcase

        unique case (id_ex_reg.cmpop)
            branch_f3_beq:  cmp_en = (alu_in1 == alu_in2);
            branch_f3_bne:  cmp_en = (alu_in1 != alu_in2);
            branch_f3_blt:  cmp_en = (signed'(alu_in1) < signed'(alu_in2));
            branch_f3_bge:  cmp_en = (signed'(alu_in1) >= signed'(alu_in2));
            branch_f3_bltu: cmp_en = (unsigned'(alu_in1) < unsigned'(alu_in2));
            branch_f3_bgeu: cmp_en = (unsigned'(alu_in1) >= unsigned'(alu_in2));
            default:        cmp_en = 1'b0;
        endcase
        cmp_result = {31'd0, cmp_en};

        branch_taken  = 1'b0;
        branch_target = 32'd0;
        if (id_ex_reg.valid) begin
            if (is_branch && cmp_en) begin
                branch_taken  = 1'b1;
                branch_target = id_ex_reg.pc + id_ex_reg.imm;
            end else if (is_jal) begin
                branch_taken  = 1'b1;
                branch_target = id_ex_reg.pc + id_ex_reg.imm;
            end else if (is_jalr) begin
                branch_taken  = 1'b1;
                branch_target = (forwarded_rs1 + id_ex_reg.imm) & ~32'd1;
            end
        end

        eff_addr = forwarded_rs1 + id_ex_reg.imm;
        dmem_addr_ex  = eff_addr & ~32'h3;
        dmem_rmask_ex = 4'b0000;
        dmem_wmask_ex = 4'b0000;
        dmem_wdata_ex = '0;
        if (id_ex_reg.mem_read) begin
            unique case (id_ex_reg.funct3)
                load_f3_lb, load_f3_lbu: dmem_rmask_ex = 4'b0001 << eff_addr[1:0];
                load_f3_lh, load_f3_lhu: dmem_rmask_ex = 4'b0011 << eff_addr[1:0];
                load_f3_lw:              dmem_rmask_ex = 4'b1111;
                default: ;
            endcase
        end
        if (id_ex_reg.mem_write) begin
            unique case (id_ex_reg.funct3)
                store_f3_sb: begin
                    dmem_wmask_ex = 4'b0001 << eff_addr[1:0];
                    dmem_wdata_ex[8*eff_addr[1:0] +: 8] = forwarded_rs2[7:0];
                end
                store_f3_sh: begin
                    dmem_wmask_ex = 4'b0011 << eff_addr[1:0];
                    dmem_wdata_ex[16*eff_addr[1] +: 16] = forwarded_rs2[15:0];
                end
                store_f3_sw: begin
                    dmem_wmask_ex = 4'b1111;
                    dmem_wdata_ex = forwarded_rs2;
                end
                default: ;
            endcase
        end

        ex_mem_reg_next = '0;
        ex_mem_reg_next.valid = id_ex_reg.valid;
        ex_mem_reg_next.inst  = id_ex_reg.inst;
        ex_mem_reg_next.pc    = id_ex_reg.pc;
        ex_mem_reg_next.order = id_ex_reg.order;
        ex_mem_reg_next.rs1_data = forwarded_rs1;
        ex_mem_reg_next.rs2_data = forwarded_rs2;
        ex_mem_reg_next.mem_read  = id_ex_reg.mem_read;
        ex_mem_reg_next.mem_write = id_ex_reg.mem_write;
        ex_mem_reg_next.funct3    = id_ex_reg.funct3;
        if (id_ex_reg.mem_read || id_ex_reg.mem_write) begin
            ex_mem_reg_next.mem_addr     = dmem_addr_ex;
            ex_mem_reg_next.mem_rmask    = dmem_rmask_ex;
            ex_mem_reg_next.mem_wmask    = dmem_wmask_ex;
            ex_mem_reg_next.mem_wdata    = dmem_wdata_ex;
            ex_mem_reg_next.mem_eff_addr = eff_addr;
        end else begin
            ex_mem_reg_next.mem_addr     = '0;
            ex_mem_reg_next.mem_rmask    = '0;
            ex_mem_reg_next.mem_wmask    = '0;
            ex_mem_reg_next.mem_wdata    = '0;
            ex_mem_reg_next.mem_eff_addr = '0;
        end
        ex_mem_reg_next.mem_rdata = '0;

        if (is_jal || is_jalr)
            ex_mem_reg_next.alu_result = id_ex_reg.pc + 32'd4;
        else
            ex_mem_reg_next.alu_result = id_ex_reg.use_cmp ? cmp_result : alu_out;

        if (id_ex_reg.inst[6:0] == op_b_pkt) begin
            unique case (id_ex_reg.funct3)
                pkt_f3_lb:    ex_mem_reg_next.alu_result = {24'd0, pkt_rdata[7:0]};
                pkt_f3_lh:    ex_mem_reg_next.alu_result = {16'd0, pkt_rdata[7:0], pkt_rdata[15:8]};
                pkt_f3_lw:    ex_mem_reg_next.alu_result = {pkt_rdata[7:0], pkt_rdata[15:8], pkt_rdata[23:16], pkt_rdata[31:24]};
                pkt_f3_valid: ex_mem_reg_next.alu_result = {31'd0, pkt_valid};
                pkt_f3_len:   ex_mem_reg_next.alu_result = {16'd0, pkt_len};
                pkt_f3_pop: begin
                    ex_mem_reg_next.alu_result = 32'd0;
                    ex_mem_reg_next.regfile_we = 1'b0;
                    ex_mem_reg_next.rd = 5'd0;
                end
                default: ex_mem_reg_next.alu_result = 32'd0;
            endcase
        end

        // Read-only cycle / instret CSRs (csrrs rd, csr, x0)
        if (id_ex_reg.inst[6:0] == op_b_system) begin
            if (id_ex_reg.funct3 == 3'b010 && id_ex_reg.rs1_s == 5'd0) begin
                unique case (id_ex_reg.inst[31:20])
                    12'hC00: ex_mem_reg_next.alu_result = cycle_ctr[31:0];
                    12'hC80: ex_mem_reg_next.alu_result = cycle_ctr[63:32];
                    12'hC02: ex_mem_reg_next.alu_result = instret_ctr[31:0];
                    12'hC82: ex_mem_reg_next.alu_result = instret_ctr[63:32];
                    default: begin
                        ex_mem_reg_next.alu_result = 32'd0;
                        ex_mem_reg_next.regfile_we = 1'b0;
                        ex_mem_reg_next.rd = 5'd0;
                    end
                endcase
            end else begin
                ex_mem_reg_next.alu_result = 32'd0;
                ex_mem_reg_next.regfile_we = 1'b0;
                ex_mem_reg_next.rd = 5'd0;
            end
        end

        if (id_ex_reg.mem_write || is_branch ||
            (id_ex_reg.inst[6:0] == op_b_pkt && id_ex_reg.funct3 == pkt_f3_pop)) begin
            ex_mem_reg_next.regfile_we = 1'b0;
            ex_mem_reg_next.rd = 5'd0;
        end else if (id_ex_reg.inst[6:0] != op_b_system ||
                     (id_ex_reg.funct3 == 3'b010 && id_ex_reg.rs1_s == 5'd0 &&
                      (id_ex_reg.inst[31:20] == 12'hC00 || id_ex_reg.inst[31:20] == 12'hC80 ||
                       id_ex_reg.inst[31:20] == 12'hC02 || id_ex_reg.inst[31:20] == 12'hC82))) begin
            ex_mem_reg_next.regfile_we = id_ex_reg.regfile_we;
            ex_mem_reg_next.rd = id_ex_reg.rd;
        end

        if (branch_taken)
            ex_mem_reg_next.pc_wdata = branch_target;
        else
            ex_mem_reg_next.pc_wdata = id_ex_reg.pc + 32'd4;
    end

    // Packet sideband from EX (address always; pop only on fire)
    logic [31:0] pkt_addr_full;
    assign pkt_addr_full = forwarded_rs1 + id_ex_reg.imm;
    assign pkt_addr = pkt_addr_full[15:0];
    assign pkt_pop  = ex_fire && id_ex_reg.valid &&
                      (id_ex_reg.inst[6:0] == op_b_pkt) &&
                      (id_ex_reg.funct3 == pkt_f3_pop);

    // ------------------------------------------------------------------
    // MEM: own the dmem transaction
    // ------------------------------------------------------------------
    assign dmem_addr  = ex_mem_reg.mem_addr;
    assign dmem_rmask = (ex_mem_reg.valid && ex_mem_reg.mem_read)  ? ex_mem_reg.mem_rmask : 4'h0;
    assign dmem_wmask = (ex_mem_reg.valid && ex_mem_reg.mem_write) ? ex_mem_reg.mem_wmask : 4'h0;
    assign dmem_wdata = ex_mem_reg.mem_wdata;

    always_comb begin
        mem_wb_reg_next = '0;
        mem_wb_reg_next.valid      = ex_mem_reg.valid;
        mem_wb_reg_next.inst       = ex_mem_reg.inst;
        mem_wb_reg_next.pc         = ex_mem_reg.pc;
        mem_wb_reg_next.pc_wdata   = ex_mem_reg.pc_wdata;
        mem_wb_reg_next.order      = ex_mem_reg.order;
        mem_wb_reg_next.alu_result = ex_mem_reg.alu_result;
        mem_wb_reg_next.rd         = ex_mem_reg.rd;
        mem_wb_reg_next.rs1_data   = ex_mem_reg.rs1_data;
        mem_wb_reg_next.rs2_data   = ex_mem_reg.rs2_data;
        mem_wb_reg_next.regfile_we = ex_mem_reg.regfile_we;
        mem_wb_reg_next.mem_read   = ex_mem_reg.mem_read;
        mem_wb_reg_next.mem_write  = ex_mem_reg.mem_write;
        mem_wb_reg_next.funct3     = ex_mem_reg.funct3;
        mem_wb_reg_next.mem_addr   = ex_mem_reg.mem_addr;
        mem_wb_reg_next.mem_rmask  = ex_mem_reg.mem_rmask;
        mem_wb_reg_next.mem_wmask  = ex_mem_reg.mem_wmask;
        mem_wb_reg_next.mem_wdata  = ex_mem_reg.mem_wdata;
        mem_wb_reg_next.mem_eff_addr = ex_mem_reg.mem_eff_addr;
        mem_wb_reg_next.mem_rdata  = dmem_rdata;
    end

    // ------------------------------------------------------------------
    // Writeback
    // ------------------------------------------------------------------
    logic [31:0] real_load_data;
    always_comb begin
        rd_v = mem_wb_reg.alu_result;
        real_load_data = mem_wb_reg.mem_rdata;
        if (mem_wb_reg.valid && mem_wb_reg.mem_read) begin
            unique case (mem_wb_reg.funct3)
                load_f3_lb:  rd_v = {{24{real_load_data[8*mem_wb_reg.mem_eff_addr[1:0] + 7]}},
                                     real_load_data[8*mem_wb_reg.mem_eff_addr[1:0] +: 8]};
                load_f3_lbu: rd_v = {24'd0, real_load_data[8*mem_wb_reg.mem_eff_addr[1:0] +: 8]};
                load_f3_lh:  rd_v = {{16{real_load_data[16*mem_wb_reg.mem_eff_addr[1] + 15]}},
                                     real_load_data[16*mem_wb_reg.mem_eff_addr[1] +: 16]};
                load_f3_lhu: rd_v = {16'd0, real_load_data[16*mem_wb_reg.mem_eff_addr[1] +: 16]};
                load_f3_lw:  rd_v = real_load_data;
                default:     rd_v = '0;
            endcase
        end
    end
    assign rd_s    = mem_wb_reg.rd;
    assign regf_we = mem_wb_reg.valid && mem_wb_reg.regfile_we && (mem_wb_reg.rd != 5'd0);
    assign commit  = mem_wb_reg.valid;

    // ------------------------------------------------------------------
    // Monitor / commit trace hooks
    // ------------------------------------------------------------------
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
    assign monitor_regf_we   = regf_we;
    assign monitor_rd_addr   = mem_wb_reg.rd;
    assign monitor_rd_wdata  = rd_v;
    assign monitor_pc_rdata  = mem_wb_reg.pc;
    assign monitor_pc_wdata  = mem_wb_reg.pc_wdata;
    assign monitor_mem_addr  = mem_wb_reg.mem_addr;
    assign monitor_mem_rmask = mem_wb_reg.mem_rmask;
    assign monitor_mem_wmask = mem_wb_reg.mem_wmask;
    assign monitor_mem_rdata = mem_wb_reg.mem_read ? real_load_data : 32'd0;
    assign monitor_mem_wdata = mem_wb_reg.mem_wdata;

endmodule : cpu_pipeline
