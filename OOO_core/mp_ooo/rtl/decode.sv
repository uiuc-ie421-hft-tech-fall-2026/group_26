module decode 
import rv32im_types::*;
import params::*;
(
    input if2_id_stage_reg_t if2_id_stage_reg,
    input logic [BR_MASK_LEN-1:0] mask_clear,
    output id_rn_stage_reg_t id_rn_stage_reg_n
);

    logic   [31:0]  inst;
    
    logic   [2:0]   funct3;
    logic   [6:0]   funct7;
    logic   [6:0]   opcode;
    logic   [31:0]  i_imm;
    logic   [31:0]  s_imm;
    logic   [31:0]  b_imm;
    logic   [31:0]  u_imm;
    logic   [31:0]  j_imm;
    logic   [4:0]   rs1_addr, rs1_addr_op;
    logic   [4:0]   rs2_addr, rs2_addr_op;
    logic   [4:0]   rd_addr, rd_addr_op;

    logic           regf_we;
    logic           valid_op;

    fu_type_t fu_type;
    fu_op_t fu_op;
    fu_out_sel_t fu_out_sel;
    fu_in_t fu_in1;
    fu_in_t fu_in2;

    logic [31:0] _imm;     

    assign funct3 = inst[14:12];
    assign funct7 = inst[31:25];
    assign opcode = inst[6:0];
    assign i_imm  = {{20{inst[31]}}, inst[31:20]};
    assign s_imm  = {{21{inst[31]}}, inst[30:25], inst[11:7]};
    assign b_imm  = {{20{inst[31]}}, inst[7], inst[30:25], inst[11:8], 1'b0};
    assign u_imm  = {inst[31:12], 12'h000};
    assign j_imm  = {{12{inst[31]}}, inst[19:12], inst[20], inst[30:21], 1'b0};
    assign rs1_addr_op  = inst[19:15];  //Extra variable to handle lui
    assign rs2_addr_op  = inst[24:20];
    assign rd_addr_op   = inst[11:7];

    always_comb begin
        valid_op = '0;
        _imm = '0;
        fu_type = fu_type_t'('0);;
        fu_op = '0;
        fu_out_sel = '0;
        fu_in1 = '0;
        fu_in2 = '0;
        regf_we = '0;
        rs1_addr = '0;
        rs2_addr = '0;
        rd_addr = '0;
        case (opcode)
            op_b_reg    : begin 
                valid_op = '1;
                fu_in1 = alu_in1_reg;
                fu_in2 = alu_in2_reg;
                regf_we = '1;
                rs1_addr = rs1_addr_op;
                rs2_addr = rs2_addr_op;
                rd_addr = rd_addr_op;
                if (funct7[0]) begin
                    fu_type = fu_type_muldiv;
                    case (funct3)
                        mul_f3_mul    : fu_op = muldiv_op_mul;
                        mul_f3_mulh   : fu_op = muldiv_op_mulh;
                        mul_f3_mulsu  : fu_op = muldiv_op_mulsu;
                        mul_f3_mulu   : fu_op = muldiv_op_mulu;
                        mul_f3_div    : fu_op = muldiv_op_div;
                        mul_f3_divu   : fu_op = muldiv_op_divu;
                        mul_f3_rem    : fu_op = muldiv_op_rem;
                        mul_f3_remu   : fu_op = muldiv_op_remu;
                    endcase
                    fu_out_sel = funct3[2] ? muldiv_out_div : muldiv_out_mul;
                end else begin
                    fu_type = fu_type_alu;
                    case (funct3)
                        arith_f3_add: begin
                            case (funct7[5])
                                f7_base[5]    : fu_op = alu_op_add;
                                f7_variant[5] : fu_op = alu_op_sub;
                            endcase
                        end
                        arith_f3_xor: fu_op = alu_op_xor_slt;
                        arith_f3_or : fu_op = alu_op_or_sltu;
                        arith_f3_and: fu_op = alu_op_and;
                        arith_f3_sll: fu_op = alu_op_sll;
                        arith_f3_sr : begin
                            case (funct7[5])
                                f7_base[5]     : fu_op = alu_op_srl;
                                f7_variant[5]  : fu_op = alu_op_sra;
                            endcase
                        end
                        arith_f3_slt : fu_op = alu_op_xor_slt;
                        arith_f3_sltu: fu_op = alu_op_or_sltu;
                    endcase
                    fu_out_sel = ((funct3 == arith_f3_slt) | (funct3 == arith_f3_sltu)) ? alu_out_cmp : alu_out_alu;
                end
            end       
            op_b_imm    : begin
                valid_op = '1;
                fu_type = fu_type_alu;
                _imm = i_imm;
                fu_in1 = alu_in1_reg;
                fu_in2 = alu_in2_imm;
                regf_we = '1;
                rs1_addr = rs1_addr_op;
                rd_addr = rd_addr_op;
                case (funct3)
                    arith_f3_add: fu_op = alu_op_add;
                    arith_f3_xor: fu_op = alu_op_xor_slt;
                    arith_f3_or : fu_op = alu_op_or_sltu;
                    arith_f3_and: fu_op = alu_op_and;
                    arith_f3_sll: fu_op = alu_op_sll;
                    arith_f3_sr : begin
                        case (funct7[5])
                            f7_base[5]     : fu_op = alu_op_srl;
                            f7_variant[5]  : fu_op = alu_op_sra;
                        endcase
                    end
                    arith_f3_slt : fu_op = alu_op_xor_slt;
                    arith_f3_sltu: fu_op = alu_op_or_sltu;
                endcase
                fu_out_sel = ((funct3 == arith_f3_slt) | (funct3 == arith_f3_sltu)) ? alu_out_cmp : alu_out_alu;
            end
            op_b_load   : begin 
                valid_op = '1;
                fu_type = fu_type_mem;
                case (funct3)
                    load_f3_lb  : fu_op = mem_op_lb; 
                    load_f3_lbu : fu_op = mem_op_lbu; 
                    load_f3_lh  : fu_op = mem_op_lh; 
                    load_f3_lhu : fu_op = mem_op_lhu; 
                    load_f3_lw  : fu_op = mem_op_lw; 
                endcase
                _imm = i_imm; 
                fu_in1 = alu_in1_reg;
                fu_in2 = alu_in2_imm;
                regf_we = '1;
                rs1_addr = rs1_addr_op;
                rd_addr = rd_addr_op;
            end
            op_b_store  : begin 
                valid_op = '1;
                fu_type = fu_type_mem;
                case (funct3)
                    store_f3_sb : fu_op = mem_op_sb;
                    store_f3_sh : fu_op = mem_op_sh;
                    store_f3_sw : fu_op = mem_op_sw;
                endcase
                _imm = s_imm; 
                fu_in1 = alu_in1_reg;
                fu_in2 = alu_in2_imm;
                rs1_addr = rs1_addr_op;
                rs2_addr = rs2_addr_op;
            end
            op_b_br     : begin 
                valid_op = '1;
                fu_type = fu_type_br;
                case (funct3)
                    branch_f3_beq  : fu_op = br_op_beq;
                    branch_f3_bne  : fu_op = br_op_bne;
                    branch_f3_blt  : fu_op = br_op_blt;
                    branch_f3_bge  : fu_op = br_op_bge;
                    branch_f3_bltu : fu_op = br_op_bltu;
                    branch_f3_bgeu : fu_op = br_op_bgeu;
                endcase
                _imm = b_imm; 
                fu_in1 = alu_in1_pc;
                fu_in2 = alu_in2_reg;
                rs1_addr = rs1_addr_op;
                rs2_addr = rs2_addr_op;
            end
            op_b_jal    : begin 
                valid_op = '1;
                fu_type = fu_type_br;
                fu_op = br_op_jal;
                _imm = j_imm; 
                fu_in1 = alu_in1_pc;
                fu_in2 = alu_in2_imm;
                rd_addr = rd_addr_op;
                regf_we = '1;
                fu_out_sel = alu_out_alu;
            end
            op_b_jalr   : begin 
                valid_op = '1;
                fu_type = fu_type_br;
                fu_op = br_op_jalr;
                _imm = i_imm; 
                fu_in1 = alu_in1_reg;
                fu_in2 = alu_in2_imm;
                rs1_addr = rs1_addr_op;
                rd_addr = rd_addr_op;   
                regf_we = '1;
                fu_out_sel = alu_out_alu;
            end
            op_b_lui    : begin
                valid_op = '1;
                fu_type = fu_type_alu;
                fu_op = alu_op_add;
                _imm = u_imm;
                fu_in1 = alu_in1_reg;       //Reg + imm, but rs1 is 0
                fu_in2 = alu_in2_imm;
                rd_addr = rd_addr_op;
                regf_we = '1;
                fu_out_sel = alu_out_alu;
            end
            op_b_auipc  : begin 
                valid_op = '1;
                fu_type = fu_type_alu;
                fu_op = alu_op_add;
                _imm = u_imm; 
                fu_in1 = alu_in1_pc;
                fu_in2 = alu_in2_imm;
                rd_addr = rd_addr_op;
                regf_we = '1;
                fu_out_sel = alu_out_alu;
            end
        endcase 
    end

//Stage Registers
always_comb begin
    id_rn_stage_reg_n.rvfi_stuff = 'x;
    id_rn_stage_reg_n.rvfi_stuff.commit     = if2_id_stage_reg.inst_valid & valid_op;
    id_rn_stage_reg_n.rvfi_stuff.order      = if2_id_stage_reg.order;
    id_rn_stage_reg_n.rvfi_stuff.inst       = if2_id_stage_reg.inst;
    id_rn_stage_reg_n.rvfi_stuff.rs1_addr   = rs1_addr;
    id_rn_stage_reg_n.rvfi_stuff.rs2_addr   = rs2_addr;
    id_rn_stage_reg_n.rvfi_stuff.rs1_data   = 'x;
    id_rn_stage_reg_n.rvfi_stuff.rs2_data   = 'x;
    id_rn_stage_reg_n.rvfi_stuff.regf_we    = if2_id_stage_reg.inst_valid & regf_we;
    id_rn_stage_reg_n.rvfi_stuff.rd_addr    = rd_addr;
    id_rn_stage_reg_n.rvfi_stuff.rd_data    = 'x;
    id_rn_stage_reg_n.rvfi_stuff.pc         = if2_id_stage_reg.pc;
    id_rn_stage_reg_n.rvfi_stuff.pc_next    = if2_id_stage_reg.pc_next;  
    id_rn_stage_reg_n.rvfi_stuff.dmem_addr   = 'x;
    id_rn_stage_reg_n.rvfi_stuff.dmem_rmask  = 'x;
    id_rn_stage_reg_n.rvfi_stuff.dmem_wmask  = 'x;
    id_rn_stage_reg_n.rvfi_stuff.dmem_rdata  = 'x;
    id_rn_stage_reg_n.rvfi_stuff.dmem_wdata  = 'x;

    id_rn_stage_reg_n.fu_type = fu_type;
    id_rn_stage_reg_n.fu_op = fu_op;
    id_rn_stage_reg_n.fu_out_sel = fu_out_sel;
    id_rn_stage_reg_n.fu_in1 = fu_in1;
    id_rn_stage_reg_n.fu_in2 = fu_in2;
    id_rn_stage_reg_n.imm = _imm;

    id_rn_stage_reg_n.prediction          = if2_id_stage_reg.prediction;
    id_rn_stage_reg_n.prediction_target   = if2_id_stage_reg.prediction_target;
    id_rn_stage_reg_n.br_mask             = if2_id_stage_reg.br_mask & mask_clear;
    id_rn_stage_reg_n.mask_addr           = if2_id_stage_reg.mask_addr;
    id_rn_stage_reg_n.checkpoint          = if2_id_stage_reg.checkpoint;

    id_rn_stage_reg_n.pht_counter     = if2_id_stage_reg.pht_counter;
    id_rn_stage_reg_n.pht_index       = if2_id_stage_reg.pht_index;
end

//Aliases
logic [63:0] order;
always_comb begin
    inst = if2_id_stage_reg.inst;
    order = if2_id_stage_reg.order;
end

endmodule
