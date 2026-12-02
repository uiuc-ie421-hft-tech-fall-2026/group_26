// Simple random-latency 32-bit memory model for pipeline unit tests.
// Holds at most one outstanding request. Latency drawn from [1, max_lat].
module mem_delay #(
    parameter int MAX_LAT = 8,
    parameter bit IS_IMEM = 1'b0
) (
    input  logic        clk,
    input  logic        rst,
    input  logic [31:0] addr,
    input  logic [3:0]  rmask,
    input  logic [3:0]  wmask,
    input  logic [31:0] wdata,
    output logic [31:0] rdata,
    output logic        resp,
    input  int          seed
);
    // Cover 0xaaaaa000..+1MB (I/D code/data) and low 64K (heap)
    logic [31:0] hi_mem [0:262143];
    logic [31:0] lo_mem [0:16383];

    logic        busy;
    logic [31:0] req_addr;
    logic [3:0]  req_rmask, req_wmask;
    logic [31:0] req_wdata;
    int          countdown;
    int          rng;

    function automatic logic [31:0] load_word(input logic [31:0] a);
        if (a >= 32'haaaaa000)
            return hi_mem[(a - 32'haaaaa000) >> 2];
        return lo_mem[a[15:2]];
    endfunction

    task automatic store_word(input logic [31:0] a, input logic [3:0] m, input logic [31:0] d);
        logic [31:0] cur;
        cur = load_word(a);
        for (int i = 0; i < 4; i++)
            if (m[i]) cur[8*i +: 8] = d[8*i +: 8];
        if (a >= 32'haaaaa000)
            hi_mem[(a - 32'haaaaa000) >> 2] = cur;
        else
            lo_mem[a[15:2]] = cur;
    endtask

    task automatic load_hex(input string path);
        int fd;
        string line;
        logic [31:0] base, word, addr;
        int rc;
        fd = $fopen(path, "r");
        if (fd == 0) $fatal(1, "cannot open %s", path);
        base = 32'haaaaa000;
        addr = base;
        while (!$feof(fd)) begin
            line = "";
            rc = $fgets(line, fd);
            if (rc == 0) break;
            if (line.len() < 2) continue;
            if (line.substr(0, 0) == "@") begin
                rc = $sscanf(line, "@%h", base);
                addr = base;
            end else begin
                rc = $sscanf(line, "%h", word);
                if (rc == 1) begin
                    store_word(addr, 4'hf, word);
                    addr += 4;
                end
            end
        end
        $fclose(fd);
    endtask

    always_ff @(posedge clk) begin
        if (rst) begin
            rng = (seed == 0) ? 1 : seed;
            busy <= 1'b0;
            resp <= 1'b0;
            rdata <= '0;
            countdown <= 0;
        end else begin
            resp <= 1'b0;
            if (busy) begin
                if (countdown <= 1) begin
                    if (|req_rmask)
                        rdata <= load_word(req_addr);
                    if (|req_wmask)
                        store_word(req_addr, req_wmask, req_wdata);
                    resp <= 1'b1;
                    busy <= 1'b0;
                end else begin
                    countdown <= countdown - 1;
                end
            end else if (((|rmask) || (|wmask)) && !resp) begin
                // Do not accept on the cycle following a resp pulse sampling;
                // CPU may still be holding the old request until it sees resp.
                busy <= 1'b1;
                req_addr  <= addr;
                req_rmask <= rmask;
                req_wmask <= wmask;
                req_wdata <= wdata;
                rng = (rng * 1103515245 + 12345) & 32'h7fffffff;
                countdown <= 1 + (rng % MAX_LAT);
            end
        end
    end
endmodule
