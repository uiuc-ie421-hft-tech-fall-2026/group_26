package rv32im_types;
    import params::*;

    typedef enum logic [6:0] {
        op_b_lui       = 7'b0110111, // load upper immediate (U type)
        op_b_auipc     = 7'b0010111, // add upper immediate PC (U type)
        op_b_jal       = 7'b1101111, // jump and link (J type)
        op_b_jalr      = 7'b1100111, // jump and link register (I type)
        op_b_br        = 7'b1100011, // branch (B type)
        op_b_load      = 7'b0000011, // load (I type)
        op_b_store     = 7'b0100011, // store (S type)
        op_b_imm       = 7'b0010011, // arith ops with register/immediate operands (I type)
        op_b_reg       = 7'b0110011  // arith ops with register operands (R type)
    } rv32i_opcode;

    typedef enum logic [2:0] {
        arith_f3_add   = 3'b000, // check logic 30 for sub if op_reg op
        arith_f3_sll   = 3'b001,
        arith_f3_slt   = 3'b010,
        arith_f3_sltu  = 3'b011,
        arith_f3_xor   = 3'b100,
        arith_f3_sr    = 3'b101, // check logic 30 for logical/arithmetic
        arith_f3_or    = 3'b110,
        arith_f3_and   = 3'b111
    } arith_f3_t;

    typedef enum logic [2:0] {
        mul_f3_mul   = 3'b000, 
        mul_f3_mulh  = 3'b001,
        mul_f3_mulsu = 3'b010,
        mul_f3_mulu  = 3'b011,
        mul_f3_div   = 3'b100,
        mul_f3_divu  = 3'b101, 
        mul_f3_rem   = 3'b110,
        mul_f3_remu  = 3'b111
    } mul_f3_t;

    typedef enum logic [2:0] {
        load_f3_lb     = 3'b000,
        load_f3_lh     = 3'b001,
        load_f3_lw     = 3'b010,
        load_f3_lbu    = 3'b100,
        load_f3_lhu    = 3'b101
    } load_f3_t;

    typedef enum logic [2:0] {
        store_f3_sb    = 3'b000,
        store_f3_sh    = 3'b001,
        store_f3_sw    = 3'b010
    } store_f3_t;

    typedef enum logic [2:0] {
        branch_f3_beq  = 3'b000,
        branch_f3_bne  = 3'b001,
        branch_f3_blt  = 3'b100,
        branch_f3_bge  = 3'b101,
        branch_f3_bltu = 3'b110,
        branch_f3_bgeu = 3'b111
    } branch_f3_t;

    typedef enum logic [2:0] {
        alu_op_add     = 3'b000,
        alu_op_sub     = 3'b001,
        alu_op_xor_slt = 3'b010,
        alu_op_or_sltu = 3'b011,
        alu_op_and     = 3'b100,
        alu_op_sll     = 3'b101,
        alu_op_srl     = 3'b110,
        alu_op_sra     = 3'b111
    } alu_op_t;

    typedef enum logic [2:0] {
        muldiv_op_mul   = 3'b000, 
        muldiv_op_mulh  = 3'b001,
        muldiv_op_mulsu = 3'b010,
        muldiv_op_mulu  = 3'b011,
        muldiv_op_div   = 3'b100,
        muldiv_op_divu  = 3'b101, 
        muldiv_op_rem   = 3'b110,
        muldiv_op_remu  = 3'b111
    } muldiv_op_t;

    //THERE IS A METHOD TO MY MADNESS
    //THESE ARE OPTIMIZED BASED ON THE INST BITS TO MAKE SYNTH'S LIFE EASIER

    typedef enum logic [2:0] {
        br_op_beq     = 3'b000,
        br_op_bne     = 3'b001,
        br_op_jalr    = 3'b010,
        br_op_jal     = 3'b011,
        br_op_blt     = 3'b100,
        br_op_bge     = 3'b101,
        br_op_bltu    = 3'b110,
        br_op_bgeu    = 3'b111
    } br_op_t;

    typedef enum logic [2:0] {
        mem_op_lb      = 3'b000,
        mem_op_lh      = 3'b001,
        mem_op_lw      = 3'b010,
        mem_op_sb      = 3'b011,
        mem_op_lbu     = 3'b100,
        mem_op_lhu     = 3'b101,
        mem_op_sw      = 3'b110,
        mem_op_sh      = 3'b111
    } mem_op_t;

    typedef enum logic [6:0] {
        f7_base           = 7'b0000000,
        f7_variant        = 7'b0100000,
        f7_mul            = 7'b0000001
    } funct7_t;

    typedef enum logic {
        alu_in1_pc = '1,
        alu_in1_reg = '0
    } alu_in1_t;

    typedef enum logic {
        alu_in2_imm = '1,
        alu_in2_reg = '0
    } alu_in2_t;

    typedef enum logic {
        br_in1_pc = '1,
        br_in1_rs1 = '0
    } br_in1_t;

    typedef enum logic {
        alu_out_alu = '1,
        alu_out_cmp = '0
    } alu_out_t;

    typedef enum logic {
        muldiv_out_div = '1,
        muldiv_out_mul = '0
    } muldiv_out_t;

    typedef enum logic {
        mem_type_read = '1,
        mem_type_write = '0
    } mem_type_t;

    //RVFI Struct

    typedef struct packed {
        logic           commit; //Valid
        logic   [63:0]  order;
        logic   [31:0]  inst;
        logic   [4:0]   rs1_addr;
        logic   [4:0]   rs2_addr;
        logic   [31:0]  rs1_data;
        logic   [31:0]  rs2_data;
        logic           regf_we;
        logic   [4:0]   rd_addr;
        logic   [31:0]  rd_data;
        logic   [31:0]  pc;
        logic   [31:0]  pc_next;
        logic   [31:0]  dmem_addr;
        logic   [3:0]   dmem_rmask;
        logic   [3:0]   dmem_wmask;
        logic   [31:0]  dmem_rdata;
        logic   [31:0]  dmem_wdata;
    } monitor_struct_t;

    //Union for generalized functional unit struct
    typedef union packed {
        logic [2:0] fu_op;

        alu_op_t    alu_op;
        br_op_t     br_op;
        mem_op_t    mem_op;
        // mul_op_t    mul_op;
    } fu_op_t;

    typedef enum logic [1:0] {
        fu_type_alu     = 2'b00,
        fu_type_br      = 2'b01,
        fu_type_muldiv  = 2'b10,
        fu_type_mem     = 2'b11
    } fu_type_t;

    typedef union packed {
        logic fu_out_sel;
        alu_out_t alu_out;
    } fu_out_sel_t;

    typedef union packed {
        logic fu_in;

        alu_in1_t alu_in1;
        alu_in2_t alu_in2;
        br_in1_t br_in1;


    } fu_in_t;

    //Stage Registers

    typedef struct packed {
        logic [31:0] pc;
        logic [31:0] pc_next;
        logic [31:0] inst;
        logic [63:0] order;
        logic inst_valid;

        logic [31:0] pc_p_imm;
        logic is_br;
        logic is_jalr;
    } if1_if2_stage_reg_t;
    
    
    typedef struct packed{
        logic [$clog2(FRONTEND_WIDTH)-1:0] earliest_br;
        logic [$clog2(FRONTEND_WIDTH)-1:0] earliest_jalr; //Invalidate everything post jalr
        logic [$clog2(FRONTEND_WIDTH)-1:0] earliest_jal;  
        logic br_exists;
        logic jalr_exists;
        logic jal_exists;
    } if1_if2_pack_reg_t;

    typedef struct packed {
        logic [31:0] pc;
        logic [31:0] pc_next;
        logic [31:0] inst;
        logic [63:0] order;
        logic inst_valid;
        
        //Branch stuff
        logic prediction;
        logic [31:0] prediction_target;
        logic [BR_MASK_LEN-1:0] br_mask;
        logic [$clog2(BR_MASK_LEN):0] mask_addr;
        logic checkpoint;

        // Gshare Stuff
        logic [1:0]                pht_counter;
        logic [PHT_DEPTH_LOG2-1:0] pht_index;

    } if2_id_stage_reg_t;


    typedef struct packed {
        monitor_struct_t rvfi_stuff;
        fu_type_t fu_type;
        fu_op_t fu_op;
        fu_out_sel_t fu_out_sel;
        fu_in_t fu_in1;
        fu_in_t fu_in2;
        logic [31:0] imm;

        //Branch stuff
        logic prediction;
        logic [31:0] prediction_target;
        logic [BR_MASK_LEN-1:0] br_mask;
        logic [$clog2(BR_MASK_LEN):0] mask_addr;
        logic checkpoint;

        // Gshare Stuff
        logic [1:0]                pht_counter;
        logic [PHT_DEPTH_LOG2-1:0] pht_index;
        
    } id_rn_stage_reg_t;

    typedef struct packed {
        monitor_struct_t rvfi_stuff;
        fu_type_t fu_type;
        fu_op_t fu_op;
        fu_out_sel_t fu_out_sel;
        fu_in_t fu_in1;
        fu_in_t fu_in2;
        logic [31:0] imm;

        logic [PRF_DEPTH_LOG2-1:0] fl_rn_rd_p_addr;
        logic [PRF_DEPTH_LOG2-1:0] rat_rn_rs1_p_addr;
        logic [PRF_DEPTH_LOG2-1:0] rat_rn_rs2_p_addr;

        //Branch stuff
        logic prediction;
        logic [31:0] prediction_target;
        logic [BR_MASK_LEN-1:0] br_mask;
        logic [$clog2(BR_MASK_LEN):0] mask_addr;
        logic checkpoint;
        
        // Gshare Stuff
        logic [1:0]                pht_counter;
        logic [PHT_DEPTH_LOG2-1:0] pht_index;
        
    } rn_dp_stage_reg_t;

    typedef struct packed {
        monitor_struct_t rvfi_stuff;
        
        logic checkpoint;

    } dp_rob_stage_reg_t;

    typedef struct packed {
        monitor_struct_t rvfi_stuff;
        
        logic [PRF_DEPTH_LOG2-1:0] rd_p_addr;
        logic [ROB_DEPTH_LOG2:0] rob_addr;
    } cdb_rob_stage_reg_t;

    typedef struct packed {
        monitor_struct_t rvfi_stuff;
        
        fu_op_t fu_op;
        fu_out_sel_t fu_out_sel;
        fu_in_t fu_in1; 
        fu_in_t fu_in2; 
        logic [31:0] imm;
        
        logic [PRF_DEPTH_LOG2-1:0] rd_p_addr;
        logic [PRF_DEPTH_LOG2-1:0] rs1_p_addr;
        logic [PRF_DEPTH_LOG2-1:0] rs2_p_addr;

        logic rs1_v;
        logic rs2_v;

        logic [ROB_DEPTH_LOG2:0] rob_addr;

        //Branch stuff
        logic prediction;
        logic [31:0] prediction_target;
        logic [BR_MASK_LEN-1:0] br_mask;
        logic [$clog2(BR_MASK_LEN):0] mask_addr;

        // Gshare Stuff
        logic [1:0]                pht_counter;
        logic [PHT_DEPTH_LOG2-1:0] pht_index;
    } dp_res_stage_reg_t;

    typedef struct packed {
        monitor_struct_t rvfi_stuff;
        
        fu_op_t fu_op;
        fu_out_sel_t fu_out_sel;

        logic [31:0] a;
        logic [31:0] b;
        
        logic [PRF_DEPTH_LOG2-1:0] rd_p_addr;

        logic [ROB_DEPTH_LOG2:0] rob_addr;

        //Branch stuff
        logic prediction;
        logic [31:0] prediction_target;
        logic [BR_MASK_LEN-1:0] br_mask;
        logic [$clog2(BR_MASK_LEN):0] mask_addr;

        // Gshare Stuff
        logic [1:0]                pht_counter;
        logic [PHT_DEPTH_LOG2-1:0] pht_index;
    } rs_fu_stage_reg_t;

    localparam RS_LQ_SIZE = 1 << RS_LQ_DEPTH_LOG2;
    localparam RS_SQ_SIZE = 1 << RS_SQ_DEPTH_LOG2;
    typedef struct packed{
        monitor_struct_t rvfi_stuff;
        fu_op_t fu_op;
        logic [31:0] imm;
        
        logic [PRF_DEPTH_LOG2-1:0] rd_p_addr;
        logic [PRF_DEPTH_LOG2-1:0] rs1_p_addr;
        logic [PRF_DEPTH_LOG2-1:0] rs2_p_addr;

        logic rs1_v; 
        logic rs2_v; // Technically the Data Ready Bit for Store
 
        logic [ROB_DEPTH_LOG2:0] rob_addr;

        //Branch stuff
        logic [BR_MASK_LEN-1:0] br_mask;

    } rs_mem_reg_t;

endpackage : rv32im_types

