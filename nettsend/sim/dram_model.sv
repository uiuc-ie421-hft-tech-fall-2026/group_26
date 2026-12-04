// In-order 64-bit burst DRAM model for cache_adapter_nb.
module dram_model #(
    parameter int MAX_GAP = 3
) (
    input  logic        clk,
    input  logic        rst,
    input  logic [31:0] dram_addr,
    input  logic        dram_read,
    input  logic        dram_write,
    input  logic [63:0] dram_wdata,
    output logic        dram_ready,
    output logic [31:0] dram_raddr,
    output logic [63:0] dram_rdata,
    output logic        dram_rvalid,
    input  int          seed
);
    // Line-addressed storage: hi covers 0xaaaaa000..+2MB, lo covers bottom 1MB
    logic [255:0] hi_lines [0:65535];
    logic [255:0] lo_lines [0:32767];

    typedef enum logic [1:0] { IDLE, WRITING, READING } st_t;
    st_t st;

    logic [31:0]  line_addr;
    logic [255:0] line_buf;
    logic [255:0] line_buf_n;
    logic [1:0]   beat;
    int           gap;
    int           rng;
    logic         use_hi;

    function automatic logic [255:0] load_line(input logic [31:0] a);
        if (a >= 32'haaaaa000)
            return hi_lines[(a - 32'haaaaa000) >> 5];
        return lo_lines[a[19:5]];
    endfunction

    task automatic store_line(input logic [31:0] a, input logic [255:0] d);
        if (a >= 32'haaaaa000)
            hi_lines[(a - 32'haaaaa000) >> 5] = d;
        else
            lo_lines[a[19:5]] = d;
    endtask

    task automatic load_hex(input string path);
        int fd, rc;
        string line;
        logic [31:0] base, word, addr;
        logic [255:0] cur;
        fd = $fopen(path, "r");
        if (!fd) $fatal(1, "dram_model: cannot open %s", path);
        base = 32'haaaaa000;
        addr = base;
        while (!$feof(fd)) begin
            line = "";
            rc = $fgets(line, fd);
            if (rc == 0) break;
            if (line.len() < 2) continue;
            if (line.substr(0, 0) == "@") begin
                void'($sscanf(line, "@%h", base));
                addr = base;
            end else begin
                rc = $sscanf(line, "%h", word);
                if (rc == 1) begin
                    cur = load_line(addr);
                    cur[32*addr[4:2] +: 32] = word;
                    store_line(addr, cur);
                    addr += 4;
                end
            end
        end
        $fclose(fd);
    endtask

    initial begin
        for (int i = 0; i < 65536; i++) hi_lines[i] = '0;
        for (int i = 0; i < 32768; i++) lo_lines[i] = '0;
    end

    always_comb begin
        line_buf_n = line_buf;
        if (st == IDLE && dram_write && dram_ready)
            line_buf_n[63:0] = dram_wdata;
        else if (st == WRITING && dram_write && dram_ready)
            line_buf_n[64*beat +: 64] = dram_wdata;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rng = (seed == 0) ? 1 : seed;
            st <= IDLE;
            dram_ready  <= 1'b1;
            dram_rvalid <= 1'b0;
            dram_rdata  <= '0;
            dram_raddr  <= '0;
            beat <= '0;
            gap  <= 0;
            line_buf <= '0;
            line_addr <= '0;
            use_hi <= 1'b0;
        end else begin
            dram_rvalid <= 1'b0;
            line_buf <= line_buf_n;

            unique case (st)
                IDLE: begin
                    dram_ready <= 1'b1;
                    if (dram_write && dram_ready) begin
                        line_addr <= {dram_addr[31:5], 5'd0};
                        use_hi <= (dram_addr >= 32'haaaaa000);
                        beat <= 2'd1;
                        st <= WRITING;
                    end else if (dram_read && dram_ready) begin
                        line_addr <= {dram_addr[31:5], 5'd0};
                        use_hi <= (dram_addr >= 32'haaaaa000);
                        line_buf <= load_line(dram_addr);
                        beat <= 2'd0;
                        rng = (rng * 1103515245 + 12345) & 32'h7fffffff;
                        gap <= rng % (MAX_GAP + 1);
                        dram_ready <= 1'b0;
                        st <= READING;
                    end
                end

                WRITING: begin
                    dram_ready <= 1'b1;
                    if (dram_write && dram_ready) begin
                        if (beat == 2'd3) begin
                            if (use_hi)
                                hi_lines[(line_addr - 32'haaaaa000) >> 5] <= line_buf_n;
                            else
                                lo_lines[line_addr[19:5]] <= line_buf_n;
                            st <= IDLE;
                            beat <= '0;
                        end else begin
                            beat <= beat + 2'd1;
                        end
                    end
                end

                READING: begin
                    dram_ready <= 1'b0;
                    if (gap > 0) begin
                        gap <= gap - 1;
                    end else begin
                        dram_rvalid <= 1'b1;
                        dram_raddr  <= line_addr;
                        dram_rdata  <= line_buf[64*beat +: 64];
                        if (beat == 2'd3) begin
                            st <= IDLE;
                            beat <= '0;
                            dram_ready <= 1'b1;
                        end else begin
                            beat <= beat + 2'd1;
                            rng = (rng * 1103515245 + 12345) & 32'h7fffffff;
                            gap <= rng % (MAX_GAP + 1);
                        end
                    end
                end

                default: st <= IDLE;
            endcase
        end
    end
endmodule
