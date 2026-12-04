/////////////////////////////////////////////////////////////
// Maybe merge what is in mp_verif/rtl/cpu/types.sv over here? //
/////////////////////////////////////////////////////////////

package rv32i_types;

typedef enum logic [1:0] {
    rs1_out = 2'b00,
    pc_out  = 2'b01,
    zero_out = 2'b10
} alu_m1_sel_t;

// more mux def here
typedef enum logic {
    rs2_out = 1'b0,
    imm_out = 1'b1
} alu_m2_sel_t;

typedef enum logic [2:0] {
        alu_op_add     = 3'b000,
        alu_op_sll     = 3'b001,
        alu_op_sra     = 3'b010,
        alu_op_sub     = 3'b011,
        alu_op_xor     = 3'b100,
        alu_op_srl     = 3'b101,
        alu_op_or      = 3'b110,
        alu_op_and     = 3'b111
} alu_ops;

typedef enum logic [6:0] {
    op_b_lui       = 7'b0110111, // load upper immediate (U type)
    op_b_auipc     = 7'b0010111, // add upper immediate PC (U type)
    op_b_jal       = 7'b1101111, // jump and link (J type)
    op_b_jalr      = 7'b1100111, // jump and link register (I type)
    op_b_br        = 7'b1100011, // branch (B type)
    op_b_load      = 7'b0000011, // load (I type)
    op_b_store     = 7'b0100011, // store (S type)
    op_b_imm       = 7'b0010011, // arith ops with register/immediate operands (I type)
    op_b_reg       = 7'b0110011, // arith ops with register operands (R type)
    op_b_pkt       = 7'b0001011, // packet window, custom-0
    op_b_fence     = 7'b0001111,
    op_b_system    = 7'b1110011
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
    pkt_f3_lb      = 3'b000,
    pkt_f3_lh      = 3'b001,
    pkt_f3_lw      = 3'b010,
    pkt_f3_valid   = 3'b011,
    pkt_f3_len     = 3'b100,
    pkt_f3_pop     = 3'b101
} pkt_f3_t;

typedef enum logic [2:0] {
    branch_f3_beq  = 3'b000,
    branch_f3_bne  = 3'b001,
    branch_f3_blt  = 3'b100,
    branch_f3_bge  = 3'b101,
    branch_f3_bltu = 3'b110,
    branch_f3_bgeu = 3'b111
} branch_f3_t;

// You'll need this type to randomly generate variants of certain
// instructions that have the funct7 field.
typedef enum logic [6:0] {
    base           = 7'b0000000,
    variant        = 7'b0100000
} funct7_t;

// Various ways RISC-V instruction words can be interpreted.
// See page 104, Chapter 19 RV32/64G Instruction Set Listings
// of the RISC-V v2.2 spec.
typedef union packed {
    logic [31:0] word;

    struct packed {
        logic [11:0] i_imm;
        logic [4:0]  rs1;
        logic [2:0]  funct3;
        logic [4:0]  rd;
        rv32i_opcode opcode;
    } i_type;

    struct packed {
        logic [6:0]  funct7;
        logic [4:0]  rs2;
        logic [4:0]  rs1;
        logic [2:0]  funct3;
        logic [4:0]  rd;
        rv32i_opcode opcode;
    } r_type;

    struct packed {
        logic [11:5] imm_s_top;
        logic [4:0]  rs2;
        logic [4:0]  rs1;
        logic [2:0]  funct3;
        logic [4:0]  imm_s_bot;
        rv32i_opcode opcode;
    } s_type;

    /* TODO: Write the struct for b-type instructions.
    struct packed {
        // Fill this out to get branches running!
    } b_type;
    */
    struct packed {
        // Fill this out to get branches running!
        logic imm_12;
        logic [10:5] imm_10_5;
        logic [4:0] rs2;
        logic [4:0] rs1;
        logic [2:0] funct3;
        logic [4:1] imm_4_1;
        logic imm_11;
        rv32i_opcode opcode;
    } b_type;

    struct packed {
        logic [31:12] imm;
        logic [4:0]   rd;
        rv32i_opcode  opcode;
    } j_type;

    struct packed {
        logic [31:12] imm;
        logic [4:0]   rd;
        rv32i_opcode  opcode;
    } u_type;

} instr_t;

typedef struct packed {
    logic               valid;
    logic               fetch_error;
    logic   [31:0]      inst;
    logic   [31:0]      pc;
    logic   [63:0]      order;
} if_id_stage_reg_t;


typedef struct packed {
    logic               valid;
    logic   [31:0]      inst;
    logic   [31:0]      pc;
    logic   [63:0]      order;

    alu_m1_sel_t        alu_m1_sel;
    alu_m2_sel_t        alu_m2_sel;
    alu_ops             alu_op;

    logic [31:0] rs1_data;
    logic [31:0] rs2_data;
    logic [31:0] imm;
    logic [4:0]  rd;
    logic [4:0]  rs1_s;
    logic [4:0]  rs2_s;

    logic        regfile_we;
    logic [2:0]  cmpop;
    logic        use_cmp;
    logic        mem_read;
    logic        mem_write;
    logic [2:0]  funct3;
    logic [2:0]  fault;
    logic        csr_read;
    logic        serializing;
} id_ex_stage_reg_t;

typedef struct packed {
    logic               valid;
    logic   [31:0]      inst;
    logic   [31:0]      pc;
    logic   [31:0]      pc_wdata;
    logic   [63:0]      order;

    logic [31:0] alu_result;
    logic [4:0]  rd;
    logic [31:0] rs1_data;
    logic [31:0] rs2_data;

    logic        regfile_we;
    logic        mem_read;
    logic        mem_write;
    logic [2:0]  funct3;
    logic [31:0] mem_addr;
    logic [3:0]  mem_rmask;
    logic [3:0]  mem_wmask;
    logic [31:0] mem_rdata;
    logic [31:0] mem_wdata;
    logic [31:0] mem_eff_addr; // unaligned effective address for load extract
    logic pkt_read;
    logic pkt_pop;
    logic ticket_enqueue;
    logic [31:0] pkt_offset;
} ex_mem_stage_reg_t;

typedef struct packed {
    logic               valid;
    logic   [31:0]      inst;
    logic   [31:0]      pc;
    logic   [31:0]      pc_wdata;
    logic   [63:0]      order;

    logic [31:0] alu_result;
    logic [4:0]  rd;
    logic [31:0] rs1_data;
    logic [31:0] rs2_data;

    logic        regfile_we;
    logic        mem_read;
    logic        mem_write;
    logic [2:0]  funct3;
    logic [31:0] mem_addr;
    logic [3:0]  mem_rmask;
    logic [3:0]  mem_wmask;
    logic [31:0] mem_rdata;
    logic [31:0] mem_wdata;
    logic [31:0] mem_eff_addr;
    logic pkt_read;
    logic pkt_pop;
    logic ticket_enqueue;
    logic [31:0] pkt_offset;
} mem_wb_stage_reg_t;

// Retirement records describe effects that actually occurred, not opcode guesses.
typedef struct packed {
    logic valid;
    logic [63:0] order;
    logic [31:0] pc, next_pc, inst;
    logic reg_write;
    logic [4:0] rd;
    logic [31:0] rd_data;
    logic mem_complete;
    logic [31:0] mem_addr, mem_write_data, mem_read_data;
    logic [3:0] mem_rmask, mem_wmask;
    logic pkt_read, pkt_pop, ticket_enqueue;
    logic [31:0] pkt_offset;
} core_trace_t;

// Completion-time events retain the owning instruction identity across stalls.
typedef struct packed {
    logic mem_complete;
    logic [63:0] mem_order;
    logic pkt_read, pkt_pop;
    logic pkt_read_fault;
    logic [63:0] pkt_order;
    logic csr_sample;
    logic [63:0] csr_order;
    logic [11:0] csr_address;
    logic ticket_enqueue;
} core_events_t;

endpackage
