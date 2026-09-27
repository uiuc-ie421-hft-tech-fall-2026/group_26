package params;

    //CPU GLOBAL PARAMETERS
    localparam FRONTEND_WIDTH = 2;
    localparam BACKEND_WIDTH = 2;
    localparam COMMIT_WIDTH = 2;

    //MEMORY GLOBAL PARAMETERS
    localparam DRAM_DATA_WIDTH = 64;
    localparam CACHE_LINE_SIZE = 256;
    localparam ICACHE_SET_NUM_LOG2 = 6;    
    localparam ICACHE_PFETCH_NUM = 3;
    localparam ICACHE_PFETCH_PRIO = 1;
    localparam DCACHE_NUM_MSHR = 3;

    //COMPONENT PARAMETERS
    localparam IQ_DEPTH_LOG2 = 3;
    localparam BR_MASK_LEN = 8;
    localparam RAS_DEPTH_LOG2 = 2;
    localparam RAS_OVERFLOW_LOG2 = 1;   
    localparam FL_DEPTH_LOG2  = 5;
    localparam ROB_DEPTH_LOG2 = 5;
    localparam RS_ALU_DEPTH_LOG2 = 4;
    localparam RS_MULDIV_DEPTH_LOG2 = 2;
    localparam RS_LQ_DEPTH_LOG2 = 3;
    localparam RS_SQ_DEPTH_LOG2 = 2;
    localparam RS_BR_DEPTH_LOG2 = 3;
    localparam FU_ALU_NUM = 2;
    localparam FU_MULDIV_NUM = 1;       //We don't support multiple muldiv units technically, cause it doesnt make sense to
    localparam FU_MEM_NUM = 2;
    localparam FU_BRANCH_NUM = 1;
    localparam MUL_STAGES_NUM = 10;
    localparam DIV_STAGES_NUM = 14;

    //localparams derived from previous localparams
    localparam FETCH_WIDTH = 32*FRONTEND_WIDTH;
    localparam TOTAL_FU_NUM = FU_ALU_NUM + FU_MULDIV_NUM + BACKEND_WIDTH + FU_BRANCH_NUM;
    localparam CDB_NUM = FU_ALU_NUM + FU_MULDIV_NUM + FU_MEM_NUM + FU_BRANCH_NUM;
    localparam FL_SIZE = 1 << FL_DEPTH_LOG2;
    localparam PRF_SIZE = FL_SIZE + 32;
    localparam PRF_DEPTH_LOG2 = $clog2(32 + FL_SIZE);

    localparam TOTAL_RS1_NUM = FU_ALU_NUM + FU_MULDIV_NUM + BACKEND_WIDTH + FU_BRANCH_NUM;
    localparam TOTAL_RS2_NUM = FU_ALU_NUM + FU_MULDIV_NUM + BACKEND_WIDTH + FU_BRANCH_NUM;

    //GSHARE PARAM
    localparam PHT_DEPTH_LOG2 = 10; 
    localparam ROB_GSHARE_FIFO_DATA_WIDTH = PHT_DEPTH_LOG2 + 2;  // 2 bs for the prediction state and 1 b for the 
    localparam ROB_GSHARE_FIFO_DEPTH_LOG2 = 3;



endpackage : params
