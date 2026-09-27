package cache_types;
 
    typedef struct packed {
        logic [22:0] tag;
        logic [3:0] index;
        logic [4:0] offset;
    } ufp_addr_t;

    typedef enum logic [3:0] {
        ufp_mask_b0 = 4'b0001,
        ufp_mask_b1 = 4'b0010,
        ufp_mask_b2 = 4'b0100,
        ufp_mask_b3 = 4'b1000,

        ufp_mask_h0 = 4'b0011,
        ufp_mask_h2 = 4'b1100,

        ufp_mask_w0 = 4'b1111
    } ufp_mask_t;

    typedef struct packed {
        logic [22:0] tag;
        logic [255:0] data; // 8 words per line
        logic valid;
        logic dirty;
    } golden_line_t;


    typedef enum logic [1:0] {
        mem_ctrl_state_idle,
        mem_ctrl_state_read,
        mem_ctrl_state_write,
        mem_ctrl_state_wait
    } mem_ctrl_state_t;
endpackage

