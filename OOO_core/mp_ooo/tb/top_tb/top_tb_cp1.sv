// // DRAM interface
// dram_if dram(.clk(clk), .rst(rst));

// // DUT
// cpu dut(
//     .clk            (clk),
//     .rst            (rst),
//     .dram_addr      (dram.addr),
//     .dram_read      (dram.read),
//     .dram_write     (dram.write),
//     .dram_wdata     (dram.wdata),
//     .dram_ready     (dram.ready),
//     .dram_raddr     (dram.raddr),
//     .dram_rdata     (dram.rdata),
//     .dram_rvalid    (dram.rvalid)
// );

// // Memory model
// memory_model memory_model(
//     .clk(clk),
//     .dram_clk(dram_clk),
//     .rst(rst),
//     .dram_if(dram.dram)
// );

// // CP1 fetch monitoring
// int timeout = 100;
// int cycle_count = 0;
// logic seen_fetch = 1'b0;

// always @(posedge clk) begin
//     if (!rst) begin
//         cycle_count <= cycle_count + 1;

//         // Log fetch requests
//         if (dram.read) begin
//             seen_fetch <= 1'b1;
//             // $display("[%0t] FETCH cycle %0d: addr = 0x%08x", $time, cycle_count, dram.addr);
//         end

//         // Log memory responses
//         if (dram.rvalid) begin
//             // $display("[%0t] RESP  cycle %0d: raddr = 0x%08x, rdata = 0x%08x",
//                         // $time, cycle_count, dram.raddr, dram.rdata);
//         end

//         // DRAM error check
//         if (dram.error != 0) begin
//             $display("DRAM error detected at cycle %0d", cycle_count);
//             $fatal;
//         end

//         // Timeout
//         if (cycle_count >= timeout) begin
//             if (seen_fetch) begin
//                 $display("CP1 PASS: Fetch activity observed over %0d cycles.", timeout);
//             end else begin
//                 $display("CP1 FAIL: No fetch activity detected.");
//             end
//             $finish;
//         end
//     end
// end