longint timeout;
initial begin
    $value$plusargs("TIMEOUT_ECE411=%d", timeout);
end

mem_itf_banked mem_itf(.*);
dram_w_burst_frfcfs_controller mem(.itf(mem_itf));

mon_itf #(.CHANNELS(2)) mon_itf(.*);
monitor #(.CHANNELS(2)) monitor(.itf(mon_itf));

cpu dut(
    .clk            (clk),
    .rst            (rst),

    .dram_addr  (mem_itf.addr  ),
    .dram_read  (mem_itf.read  ),
    .dram_write (mem_itf.write ),
    .dram_wdata (mem_itf.wdata ),
    .dram_ready (mem_itf.ready ),
    .dram_raddr (mem_itf.raddr ),
    .dram_rdata (mem_itf.rdata ),
    .dram_rvalid(mem_itf.rvalid)
);

`include "rvfi_reference.svh"

always @(posedge clk) begin
    if (mon_itf.halt) begin
        $finish;
    end
    if (timeout == 0) begin
        $error("TB Error: Timed out");
        $fatal;
    end
    if (mem_itf.error != 0 || mon_itf.error != 0) begin
        $fatal;
    end
    timeout <= timeout - 1;
end
