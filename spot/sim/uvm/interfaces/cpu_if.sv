interface cpu_if(input logic clk);
    timeunit 1ns;
    timeprecision 1ps;

    logic rst;
    logic [31:0] imem_addr, imem_rdata;
    logic [3:0] imem_rmask;
    logic imem_resp;
    logic [31:0] dmem_addr, dmem_rdata, dmem_wdata;
    logic [3:0] dmem_rmask, dmem_wmask;
    logic dmem_resp;
    logic pkt_valid, pkt_pop;
    logic [15:0] pkt_len, pkt_addr;
    logic [31:0] pkt_rdata;

    // Synthetic accepted-message storage for the current legacy packet port
    byte unsigned packet_bytes[256];

    function automatic logic [7:0] byte_at(input int unsigned offset);
        if (pkt_valid && offset < pkt_len && offset < 256)
            return packet_bytes[offset];
        return 8'h00;
    endfunction

    // The CPU performs the network-byte-order conversion itself
    always_comb
        pkt_rdata = {byte_at(int'(pkt_addr) + 3),
                     byte_at(int'(pkt_addr) + 2),
                     byte_at(int'(pkt_addr) + 1), byte_at(int'(pkt_addr))};

    clocking monitor_cb @(posedge clk);
        default input #1step;
        input rst, pkt_pop, dmem_addr, dmem_wdata, dmem_wmask, dmem_resp;
    endclocking
endinterface
