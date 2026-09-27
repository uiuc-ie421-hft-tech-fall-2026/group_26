// Pipelined 33x33 signed multiplier — Baugh-Wooley PPs + CSA reduction tree + CPA.
// Drop-in for the previous mul_pipe (same ports, same STAGES semantics).
module mul_pipe #(
    parameter A_WIDTH = 33,
    parameter B_WIDTH = 33,
    parameter STAGES  = 2
) (
    input  logic                              clk,
    input  logic signed [A_WIDTH-1:0]         a,
    input  logic signed [B_WIDTH-1:0]         b,
    output logic signed [A_WIDTH+B_WIDTH-1:0] out
);
    localparam P_WIDTH = A_WIDTH + B_WIDTH;

    logic [P_WIDTH-1:0] product;

    dadda_mult_33x33 u_mult (
        .a(a),
        .b(b),
        .p(product)
    );

    logic signed [P_WIDTH-1:0] pipe [STAGES-1];
    always_ff @(posedge clk) begin
        pipe[0] <= product;
        for (integer unsigned i = 1; i < $unsigned(STAGES-1); i++) begin
            pipe[i] <= pipe[i-1];
        end
    end

    assign out = pipe[STAGES-2];
endmodule


// 33x33 signed combinational multiplier.
//   - Baugh-Wooley: signed multiply with no separate sign-fixup; correction is two
//     constant '1' bits (at positions N and 2N-1) folded into the PP matrix.
//   - 8-level CSA reduction tree. Heights walk through the Dadda series
//     34 -> 23 -> 16 -> 11 -> 8 -> 6 -> 4 -> 3 -> 2.
//   - Final 66-bit CPA (synth picks the adder topology — set arithmetic_optimization
//     in DC if you want it forced to KSA/CLA).
module dadda_mult_33x33 (
    input  logic signed [32:0] a,
    input  logic signed [32:0] b,
    output logic        [65:0] p
);
    localparam W = 66;

    // 3:2 CSA primitives (operate on full 66-bit row vectors).
    function automatic logic [W-1:0] csa_s(input logic [W-1:0] x, y, z);
        return x ^ y ^ z;
    endfunction
    function automatic logic [W-1:0] csa_c(input logic [W-1:0] x, y, z);
        return ((x & y) | (y & z) | (x & z)) << 1;
    endfunction

    // ===== Baugh-Wooley partial product generation =====
    // 33 PP rows + 1 row carrying the two BW correction constants = 34 rows.
    logic [W-1:0] r0 [34];

    always_comb begin
        for (integer unsigned i = 0; i < 34; i++) r0[i] = '0;

        for (integer unsigned i = 0; i < 33; i++) begin
            for (integer unsigned j = 0; j < 33; j++) begin
                // Exactly one of i,j is the sign-bit position -> NAND.
                // Both regular OR both sign -> AND.
                if ((i == 32) ^ (j == 32))
                    r0[i][i+j] = ~(a[j] & b[i]);
                else
                    r0[i][i+j] =  (a[j] & b[i]);
            end
        end
        // Baugh-Wooley correction: +2^N + +2^(2N-1)  ->  bits 33 and 65.
        r0[33][33] = 1'b1;
        r0[33][65] = 1'b1;
    end

    // ===== CSA reduction (Wallace-grouped, lands on Dadda heights) =====
    logic [W-1:0] r1 [23];
    logic [W-1:0] r2 [16];
    logic [W-1:0] r3 [11];
    logic [W-1:0] r4 [8];
    logic [W-1:0] r5 [6];
    logic [W-1:0] r6 [4];
    logic [W-1:0] r7 [3];
    logic [W-1:0] r8 [2];

    always_comb begin
        // L1: 34 -> 23  (11 CSAs + 1 passthrough)
        for (integer unsigned g = 0; g < 11; g++) begin
            r1[2*g]   = csa_s(r0[3*g], r0[3*g+1], r0[3*g+2]);
            r1[2*g+1] = csa_c(r0[3*g], r0[3*g+1], r0[3*g+2]);
        end
        r1[22] = r0[33];

        // L2: 23 -> 16  (7 CSAs + 2 passthrough)
        for (integer unsigned g = 0; g < 7; g++) begin
            r2[2*g]   = csa_s(r1[3*g], r1[3*g+1], r1[3*g+2]);
            r2[2*g+1] = csa_c(r1[3*g], r1[3*g+1], r1[3*g+2]);
        end
        r2[14] = r1[21];
        r2[15] = r1[22];

        // L3: 16 -> 11  (5 CSAs + 1 passthrough)
        for (integer unsigned g = 0; g < 5; g++) begin
            r3[2*g]   = csa_s(r2[3*g], r2[3*g+1], r2[3*g+2]);
            r3[2*g+1] = csa_c(r2[3*g], r2[3*g+1], r2[3*g+2]);
        end
        r3[10] = r2[15];

        // L4: 11 -> 8  (3 CSAs + 2 passthrough)
        for (integer unsigned g = 0; g < 3; g++) begin
            r4[2*g]   = csa_s(r3[3*g], r3[3*g+1], r3[3*g+2]);
            r4[2*g+1] = csa_c(r3[3*g], r3[3*g+1], r3[3*g+2]);
        end
        r4[6] = r3[9];
        r4[7] = r3[10];

        // L5: 8 -> 6  (2 CSAs + 2 passthrough)
        for (integer unsigned g = 0; g < 2; g++) begin
            r5[2*g]   = csa_s(r4[3*g], r4[3*g+1], r4[3*g+2]);
            r5[2*g+1] = csa_c(r4[3*g], r4[3*g+1], r4[3*g+2]);
        end
        r5[4] = r4[6];
        r5[5] = r4[7];

        // L6: 6 -> 4  (2 CSAs)
        for (integer unsigned g = 0; g < 2; g++) begin
            r6[2*g]   = csa_s(r5[3*g], r5[3*g+1], r5[3*g+2]);
            r6[2*g+1] = csa_c(r5[3*g], r5[3*g+1], r5[3*g+2]);
        end

        // L7: 4 -> 3  (1 CSA + 1 passthrough)
        r7[0] = csa_s(r6[0], r6[1], r6[2]);
        r7[1] = csa_c(r6[0], r6[1], r6[2]);
        r7[2] = r6[3];

        // L8: 3 -> 2  (1 CSA)
        r8[0] = csa_s(r7[0], r7[1], r7[2]);
        r8[1] = csa_c(r7[0], r7[1], r7[2]);
    end

    // Final CPA.
    assign p = r8[0] + r8[1];

endmodule