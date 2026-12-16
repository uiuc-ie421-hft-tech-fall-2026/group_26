module cpu_pipeline
import rv32i_types::*;
import nettsend_v1_pkg::*;
#(
    parameter logic [63:0] CYCLE_RESET_VALUE = 64'd0,
    parameter logic [63:0] INSTRET_RESET_VALUE = 64'd0,
    parameter bit PACKET_V1 = 0,
    parameter bit EXTERNAL_MMIO = 0,
    parameter bit ENABLE_SEND = 0
) (
    input   logic           clk,
    input   logic           rst,

    output  logic   [31:0]  imem_addr,
    output  logic   [3:0]   imem_rmask,
    input   logic   [31:0]  imem_rdata,
    input   logic           imem_resp,
    input   logic           imem_error,

    output  logic   [31:0]  dmem_addr,
    output  logic   [3:0]   dmem_rmask,
    output  logic   [3:0]   dmem_wmask,
    input   logic   [31:0]  dmem_rdata,
    output  logic   [31:0]  dmem_wdata,
    input   logic           dmem_resp,
    input   logic           dmem_error,

    input   logic           pkt_valid,
    input   logic   [15:0]  pkt_len,
    output  logic           pkt_pop,
    output  logic   [15:0]  pkt_addr,
    input   logic   [31:0]  pkt_rdata,

    input   message_context_t pkt_context,
    output  logic           pkt_release_valid,
    input   logic           pkt_release_ready,
    output  release_request_t pkt_release,
    output  logic           pkt_req_valid,
    input   logic           pkt_req_ready,
    output  pkt_request_t   pkt_req,
    input   logic           pkt_rsp_valid,
    output  logic           pkt_rsp_ready,
    input   pkt_response_t  pkt_rsp,
    output  pkt_fault_t     pkt_read_fault,
    output  logic [31:0]    pkt_status,
    input   ticket_staging_t ticket_staging,
    output  logic          send_valid,
    input   logic          send_ready,
    output  send_request_t send_req,
    input   logic          send_rsp_valid,
    output  logic          send_rsp_ready,
    input   send_response_t send_rsp,

    output  logic           halted,
    output  logic   [2:0]   fault_code,
    output  logic   [31:0]  fault_pc, fault_inst, fault_value,
    output  logic   [63:0]  cycle_count, instret_count,
    output  core_trace_t    trace,
    output  core_events_t   events
);

    logic   [63:0]  order;

    logic           commit;
    logic   [31:0]  pc;

    logic   [2:0]   funct3;
    logic   [6:0]   funct7;
    logic   [6:0]   opcode;
    logic   [31:0]  i_imm;
    logic   [31:0]  s_imm;
    logic   [31:0]  b_imm;
    logic   [31:0]  u_imm;
    logic   [31:0]  j_imm;
    logic   [4:0]   rs1_s;
    logic   [4:0]   rs2_s;
    logic   [4:0]   rd_s;

    logic           regf_we;
    logic   [31:0]  rs1_v;
    logic   [31:0]  rs2_v;
    logic   [31:0]  rd_v;

    regfile regfile(
        .*
    );

    if_id_stage_reg_t  if_id_reg;
    id_ex_stage_reg_t  id_ex_reg,  id_ex_reg_next;
    ex_mem_stage_reg_t ex_mem_reg, ex_mem_reg_next;
    mem_wb_stage_reg_t mem_wb_reg, mem_wb_reg_next;

    logic branch_taken;
    logic [31:0] branch_target;

    logic mem_busy;
    logic mem_fire;
    logic ex_fire;
    logic id_fire;
    logic load_use_hazard;
    logic redirect;
    logic ex_hold, serial_wait, fault_pending;
    logic ex_candidate, ex_fault_now, mem_fault_now, fault_event;
    logic [2:0] ex_fault;
    logic [31:0] ex_fault_value;
    logic uses_rs1_id, uses_rs2_id;
    logic skid_error;


    // ------------------------------------------------------------------
    // Fetch request / skid
    // ------------------------------------------------------------------
    logic        fetch_pending;
    logic [31:0] fetch_addr;
    logic        drop_resp;
    logic        skid_valid;
    logic [31:0] skid_inst;
    logic [31:0] skid_pc;
    logic [63:0] skid_order;

    logic        resp_take;      // a response that is not dropped

    // Both load paths use one controller and message backend. MEM has priority
    // over EX, so custom reads cannot overtake an older load/store or its fault.
    localparam logic [31:0] PACKET_VIEW_BASE = 32'haaab7000;
    logic memory_op, view_hit, view_read, metadata_hit;
    logic mem_response, mem_error;
    logic [31:0] mem_read_data, metadata_data;
    logic packet_ex, packet_wait, packet_start, packet_consume, packet_done;
    logic [31:0] packet_data, packet_offset;
    logic [31:0] forwarded_rs1, forwarded_rs2;
    logic packet_stale;
    pkt_width_t packet_width;
    pkt_fault_t packet_fault;
    logic release_ex, release_wait, release_pending, release_occupied;
    logic release_mismatch, release_accept, release_offer_empty;
    release_request_t held_release;
    logic send_ex, send_wait, send_complete, send_bad_response;

    assign release_ex = PACKET_V1 && id_ex_reg.valid &&
                        id_ex_reg.inst[6:0] == op_b_pkt && id_ex_reg.funct3 == pkt_f3_pop &&
                        id_ex_reg.fault == NETTSEND_CORE_OK;
    assign release_mismatch = release_pending &&
                              (pkt_context.context_generation != pkt_release.context_generation ||
                               pkt_context.valid != release_occupied);
    // Expose an empty POP in its first eligible cycle so a producer can
    // order concurrent publication after the no-op rather than stale its token.
    assign release_offer_empty = release_ex && !release_pending && !serial_wait &&
                                 !mem_fault_now && !pkt_context.valid;
    assign pkt_release = release_pending ? held_release :
                         '{context_generation: pkt_context.context_generation};
    assign pkt_release_valid = !rst && !halted && !fault_pending &&
                               (release_pending || release_offer_empty) && !release_mismatch;
    assign release_accept = pkt_release_valid && pkt_release_ready;
    assign release_wait = release_ex && !release_accept && !release_mismatch;

    // A serialized side effect owns EX until its completion.
    always_ff @(posedge clk) begin
        if (rst) begin
            release_pending <= 0;
            release_occupied <= 0;
            held_release <= '0;
        end else if (release_pending) begin
            if (release_accept || release_mismatch)
                release_pending <= 0;
        end else if (release_ex && !serial_wait && !halted && !fault_pending && !mem_fault_now) begin
            release_pending <= !release_accept;
            release_occupied <= pkt_context.valid;
            held_release.context_generation <= pkt_context.context_generation;
        end
    end

    assign send_ex = PACKET_V1 && ENABLE_SEND && id_ex_reg.valid &&
                     id_ex_reg.inst[6:0] == op_b_pkt && id_ex_reg.funct3 == NETTSEND_NET_SEND &&
                     id_ex_reg.fault == NETTSEND_CORE_OK;
    assign send_complete = send_rsp_valid && send_rsp_ready;
    assign send_wait = send_ex && !send_complete;
    assign send_bad_response = send_complete &&
        (send_rsp.context_generation != send_req.context_generation ||
         send_rsp.reason > NETTSEND_SEND_DUPLICATE || send_rsp.success != (send_rsp.reason == NETTSEND_SEND_OK));

    if (PACKET_V1 && ENABLE_SEND) begin : gen_send
        typedef enum logic [1:0] {IDLE, REQUEST, RESPONSE} send_state_t;
        send_state_t send_state;

        assign send_valid = !rst && send_state == REQUEST;
        assign send_rsp_ready = !rst && send_state == RESPONSE;

        always_ff @(posedge clk) begin
            if (rst) begin
                send_state <= IDLE;
                send_req <= '0;
            end else case (send_state)
                IDLE: if (send_ex && !serial_wait && !mem_fault_now && !halted && !fault_pending) begin
                    send_req <= '{context_generation: pkt_context.context_generation, staging: ticket_staging};
                    send_state <= REQUEST;
                end
                REQUEST: if (send_ready) send_state <= RESPONSE;
                RESPONSE: if (send_rsp_valid) send_state <= IDLE;
                default: send_state <= IDLE;
            endcase
        end

`ifndef SYNTHESIS
        assert property (@(posedge clk) disable iff (rst) send_valid && !send_ready |=> send_valid && $stable(send_req))
            else $fatal(1, "SEND request changed under backpressure");
        assert property (@(posedge clk) disable iff (rst) (send_valid || send_rsp_ready) |-> send_ex && !serial_wait)
            else $fatal(1, "SEND escaped its serialized execute instruction");
`endif
    end else begin : gen_no_send
        assign send_valid = 0;
        assign send_rsp_ready = 0;
        assign send_req = '0;
    end

    assign memory_op = ex_mem_reg.valid && (ex_mem_reg.mem_read || ex_mem_reg.mem_write);
    assign view_hit = PACKET_V1 && memory_op &&
                      (ex_mem_reg.mem_addr - PACKET_VIEW_BASE) < NETTSEND_FRAME_SLOT_BYTES;
    assign view_read = view_hit && ex_mem_reg.mem_read;
    assign metadata_hit = PACKET_V1 && !EXTERNAL_MMIO && memory_op &&
                          ex_mem_reg.mem_addr inside {NETTSEND_MMIO_BASE + NETTSEND_REG_ISA_VERSION,
                          NETTSEND_MMIO_BASE + NETTSEND_REG_STATUS, NETTSEND_MMIO_BASE + NETTSEND_REG_MESSAGE_LENGTH,
                          NETTSEND_MMIO_BASE + NETTSEND_REG_SEQUENCE_LO,
                          NETTSEND_MMIO_BASE + NETTSEND_REG_SEQUENCE_HI,
                          NETTSEND_MMIO_BASE + NETTSEND_REG_INGRESS_TIMESTAMP_LO,
                          NETTSEND_MMIO_BASE + NETTSEND_REG_INGRESS_TIMESTAMP_HI};

    assign packet_ex = PACKET_V1 && id_ex_reg.valid &&
                       id_ex_reg.inst[6:0] == op_b_pkt && id_ex_reg.funct3 <= pkt_f3_lw &&
                       id_ex_reg.fault == NETTSEND_CORE_OK;
    assign packet_wait = packet_ex && (view_read || !packet_done);
    assign packet_start = !rst && !fault_pending && !halted &&
                          (view_read || (packet_ex && !mem_busy && !mem_fault_now));
    assign packet_consume = !rst && (view_read || packet_ex) && packet_done;
    assign packet_stale = packet_fault == NETTSEND_READ_STALE;

    always_comb begin
        if (view_read) begin
            case (ex_mem_reg.funct3)
                load_f3_lb, load_f3_lbu: packet_width = NETTSEND_WIDTH_BYTE;
                load_f3_lh, load_f3_lhu: packet_width = NETTSEND_WIDTH_HALF;
                default: packet_width = NETTSEND_WIDTH_WORD;
            endcase
        end else begin
            case (id_ex_reg.funct3)
                pkt_f3_lb: packet_width = NETTSEND_WIDTH_BYTE;
                pkt_f3_lh: packet_width = NETTSEND_WIDTH_HALF;
                default: packet_width = NETTSEND_WIDTH_WORD;
            endcase
        end
    end

    if (PACKET_V1) begin : gen_packet_v1
        pkt_exec controller (
            .clk(clk), .rst(rst), .start(packet_start), .consume(packet_consume),
            .release_complete(release_accept && pkt_context.valid),
            .base_offset(view_read ? ex_mem_reg.mem_eff_addr - PACKET_VIEW_BASE : forwarded_rs1),
            .displacement(view_read ? 32'd0 : id_ex_reg.imm), .width(packet_width),
            .pkt_context(pkt_context),
            .req_valid(pkt_req_valid), .req_ready(pkt_req_ready), .req(pkt_req),
            .rsp_valid(pkt_rsp_valid), .rsp_ready(pkt_rsp_ready), .rsp(pkt_rsp),
            .done(packet_done), .data(packet_data), .offset(packet_offset),
            .fault(packet_fault), .sticky_fault(pkt_read_fault)
        );
        assign pkt_status = (pkt_context.valid ? NETTSEND_STATUS_MESSAGE_VALID : 32'd0) |
                            (pkt_read_fault != NETTSEND_READ_OK ? NETTSEND_STATUS_READ_FAULT : 32'd0);
    end else begin : gen_legacy_packet
        assign pkt_req_valid = 0;
        assign pkt_req = '0;
        assign pkt_rsp_ready = 0;
        assign packet_done = 0;
        assign packet_data = 0;
        assign packet_offset = 0;
        assign packet_fault = NETTSEND_READ_OK;
        assign pkt_read_fault = NETTSEND_READ_OK;
        assign pkt_status = 0;
    end

    always_comb begin
        case (ex_mem_reg.mem_addr - NETTSEND_MMIO_BASE)
            NETTSEND_REG_ISA_VERSION: metadata_data = NETTSEND_ISA_VERSION;
            NETTSEND_REG_STATUS: metadata_data = pkt_status;
            NETTSEND_REG_MESSAGE_LENGTH:
                metadata_data = pkt_context.valid ? {16'd0, pkt_context.descriptor.message_length} : 32'd0;
            NETTSEND_REG_SEQUENCE_LO:
                metadata_data = pkt_context.valid ? pkt_context.descriptor.feed_sequence[31:0] : 32'd0;
            NETTSEND_REG_SEQUENCE_HI:
                metadata_data = pkt_context.valid ? pkt_context.descriptor.feed_sequence[63:32] : 32'd0;
            NETTSEND_REG_INGRESS_TIMESTAMP_LO:
                metadata_data = pkt_context.valid ? pkt_context.descriptor.ingress_timestamp[31:0] : 32'd0;
            NETTSEND_REG_INGRESS_TIMESTAMP_HI:
                metadata_data = pkt_context.valid ? pkt_context.descriptor.ingress_timestamp[63:32] : 32'd0;
            default: metadata_data = 0;
        endcase
    end

    always_comb begin
        if (view_read) begin
            // Restore the CPU's little-endian byte lanes from the shared
            // response. Inactive lanes are zero and never access the backend.
            case (packet_width)
                NETTSEND_WIDTH_BYTE:
                    mem_read_data = {24'd0, packet_data[7:0]} << (8 * ex_mem_reg.mem_eff_addr[1:0]);
                NETTSEND_WIDTH_HALF:
                    mem_read_data = {16'd0, packet_data[7:0], packet_data[15:8]} << (16 * ex_mem_reg.mem_eff_addr[1]);
                default:
                    mem_read_data = {packet_data[7:0], packet_data[15:8], packet_data[23:16], packet_data[31:24]};
            endcase
        end else begin
            mem_read_data = metadata_hit ? metadata_data : dmem_rdata;
        end
    end
    assign mem_response = view_read ? packet_done : (view_hit || metadata_hit || dmem_resp);
    assign mem_error = view_read ? packet_stale :
                       (view_hit || (metadata_hit ? ex_mem_reg.mem_rmask != 4'hf : dmem_error));

    assign mem_busy = ex_mem_reg.valid && (ex_mem_reg.mem_read || ex_mem_reg.mem_write) && !mem_response;
    assign mem_fault_now = !rst && ex_mem_reg.valid &&
        (ex_mem_reg.mem_read || ex_mem_reg.mem_write) && mem_response && mem_error;
    assign mem_fire = !rst && ex_mem_reg.valid && !mem_busy && !mem_fault_now;
    // Counter reads/FENCE see all older architectural completions. MEM/WB still drain.
    assign serial_wait = id_ex_reg.valid && id_ex_reg.serializing &&
                         (ex_mem_reg.valid || mem_wb_reg.valid);
    assign ex_hold = mem_busy || serial_wait || packet_wait || release_wait || send_wait;
    assign ex_candidate = !rst && !fault_pending && !halted && id_ex_reg.valid && !ex_hold;
    assign ex_fault_now = ex_candidate && (ex_fault != NETTSEND_CORE_OK) && !mem_fault_now;
    assign fault_event = mem_fault_now || ex_fault_now;
    assign ex_fire = ex_candidate && !fault_event;
    assign redirect = ex_fire && branch_taken;

    // Load-use: ID uses rd of a load currently in EX that will fire into MEM
    always_comb begin
        load_use_hazard = 1'b0;
        if (id_ex_reg.valid && id_ex_reg.mem_read && if_id_reg.valid && !mem_busy) begin
            if (id_ex_reg.rd != 5'd0) begin
                if ((uses_rs1_id && id_ex_reg.rd == if_id_reg.inst[19:15]) ||
                    (uses_rs2_id && id_ex_reg.rd == if_id_reg.inst[24:20]))
                    load_use_hazard = 1'b1;
            end
        end
    end

    // ID fires into EX when EX can accept and no load-use bubble needed
    assign id_fire = !rst && !fault_pending && !fault_event && !halted &&
                     if_id_reg.valid && !ex_hold && !load_use_hazard && !redirect;

    assign resp_take = imem_resp && fetch_pending && !drop_resp &&
                       !fault_pending && !fault_event && !halted;

    always_ff @(posedge clk) begin
        if (rst) begin
            pc            <= 32'haaaaa000;
            order         <= '0;
            fetch_pending <= 1'b0;
            fetch_addr    <= 32'haaaaa000;
            drop_resp     <= 1'b0;
            skid_valid    <= 1'b0;
            skid_inst     <= '0;
            skid_pc       <= '0;
            skid_order    <= '0;
            skid_error    <= 1'b0;
            if_id_reg     <= '0;
            id_ex_reg     <= '0;
            ex_mem_reg    <= '0;
            mem_wb_reg    <= '0;
        end else begin
            // ----------------------------------------------------------
            // MEM / WB
            // ----------------------------------------------------------
            if (mem_fire) begin
                mem_wb_reg <= mem_wb_reg_next;
            end else begin
                mem_wb_reg <= '0; // bubble: no double-retire
            end

            // ----------------------------------------------------------
            // EX / MEM
            // ----------------------------------------------------------
            if (!mem_busy) begin
                if (ex_fire) begin
                    ex_mem_reg <= ex_mem_reg_next;
                end else begin
                    ex_mem_reg <= '0;
                end
            end
            // else hold ex_mem_reg (ownership of outstanding mem op)

            // Refresh EX operands while held (producer may pass WB)
            if (id_ex_reg.valid && ex_hold) begin
                id_ex_reg.rs1_data <= forwarded_rs1_held;
                id_ex_reg.rs2_data <= forwarded_rs2_held;
            end

            // ----------------------------------------------------------
            // ID / EX
            // ----------------------------------------------------------
            if (redirect) begin
                id_ex_reg <= '0;
            end else if (!ex_hold) begin
                if (load_use_hazard) begin
                    id_ex_reg <= '0; // bubble
                end else if (id_fire) begin
                    id_ex_reg <= id_ex_reg_next;
                end else if (ex_fire) begin
                    id_ex_reg <= '0;
                end
            end

            // ----------------------------------------------------------
            // IF / ID + fetch / skid / redirect
            // ----------------------------------------------------------
            if (redirect) begin
                if_id_reg  <= '0;
                skid_valid <= 1'b0;
                pc         <= branch_target;
                order      <= id_ex_reg.order + 64'd1;
                if (fetch_pending && !imem_resp) begin
                    drop_resp <= 1'b1;
                end else begin
                    drop_resp     <= 1'b0;
                    fetch_pending <= 1'b0;
                end
            end else begin
                // Default: vacate IF/ID when ID fires (may be overwritten below)
                if (id_fire)
                    if_id_reg.valid <= 1'b0;

                // Prefer skid drain, else take memory response
                if (skid_valid && (id_fire || !if_id_reg.valid)) begin
                    if_id_reg.valid <= 1'b1;
                    if_id_reg.inst  <= skid_inst;
                    if_id_reg.fetch_error <= skid_error;
                    if_id_reg.pc    <= skid_pc;
                    if_id_reg.order <= skid_order;
                    skid_valid      <= 1'b0;
                end else if (resp_take) begin
                    if (id_fire || !if_id_reg.valid) begin
                        if_id_reg.valid <= 1'b1;
                        if_id_reg.inst  <= imem_error ? 32'd0 : imem_rdata;
                        if_id_reg.fetch_error <= imem_error;
                        if_id_reg.pc    <= fetch_addr;
                        if_id_reg.order <= order;
                    end else if (!skid_valid) begin
                        skid_valid <= 1'b1;
                        skid_inst  <= imem_error ? 32'd0 : imem_rdata;
                        skid_error <= imem_error;
                        skid_pc    <= fetch_addr;
                        skid_order <= order;
                    end
                    order         <= order + 64'd1;
                    pc            <= fetch_addr + 32'd4;
                    fetch_pending <= 1'b0;
                end else if (imem_resp && fetch_pending && drop_resp) begin
                    drop_resp     <= 1'b0;
                    fetch_pending <= 1'b0;
                end

                // Launch a new fetch only when idle (no pending, no skid)
                // Use post-response PC: if we accepted a resp this cycle, wait.
                if (!fault_pending && !fault_event && !halted &&
                    !fetch_pending && !skid_valid && !resp_take && !drop_resp &&
                    (!if_id_reg.valid || id_fire)) begin
                    fetch_pending <= 1'b1;
                    fetch_addr    <= pc;
                end
            end
            // A fault kills its instruction and all younger work. Older MEM/WB
            // completions continue draining, so the halt is architecturally precise.
            if (fault_pending || fault_event || halted) begin
                if_id_reg <= '0;
                id_ex_reg <= '0;
                skid_valid <= 1'b0;
                ex_mem_reg <= '0;
                if (fetch_pending && !imem_resp)
                    drop_resp <= 1'b1;
                else begin
                    fetch_pending <= 1'b0;
                    drop_resp <= 1'b0;
                end
            end
        end
    end

    // Hold imem request while pending. In the response cycle, drop rmask so the
    // memory does not latch the same address as a second request (contract: a
    // request still visible in the resp cycle is a *new* request).
    always_comb begin
        imem_addr  = fetch_pending ? fetch_addr : pc;
        if (!rst && fetch_pending && !imem_resp)
            imem_rmask = 4'hf;
        else
            imem_rmask = 4'h0;
    end

    // ------------------------------------------------------------------
    // Decode
    // ------------------------------------------------------------------
    assign funct3 = if_id_reg.inst[14:12];
    assign funct7 = if_id_reg.inst[31:25];
    assign opcode = if_id_reg.inst[6:0];
    assign i_imm  = {{21{if_id_reg.inst[31]}}, if_id_reg.inst[30:20]};
    assign u_imm  = {if_id_reg.inst[31:12], 12'h000};
    assign s_imm  = {{21{if_id_reg.inst[31]}}, if_id_reg.inst[30:25], if_id_reg.inst[11:7]};
    assign b_imm  = {{20{if_id_reg.inst[31]}}, if_id_reg.inst[7], if_id_reg.inst[30:25], if_id_reg.inst[11:8], 1'b0};
    assign j_imm  = {{12{if_id_reg.inst[31]}}, if_id_reg.inst[19:12], if_id_reg.inst[20], if_id_reg.inst[30:21], 1'b0};
    assign rs1_s  = if_id_reg.inst[19:15];
    assign rs2_s  = if_id_reg.inst[24:20];

    logic [31:0] imm_id;
    alu_ops aluop_id;
    alu_m1_sel_t alu_m1_sel_id;
    alu_m2_sel_t alu_m2_sel_id;
    logic regfile_we_id;
    logic [2:0] cmpop_id;
    logic use_cmp_id;
    logic mem_read_id, mem_write_id;
    logic [2:0] fault_id;
    logic csr_read_id, serializing_id;


    always_comb begin
        imm_id = '0;
        aluop_id = alu_op_add;
        alu_m1_sel_id = rs1_out;
        alu_m2_sel_id = rs2_out;
        regfile_we_id = 1'b0;
        cmpop_id = 3'b000;
        use_cmp_id = 1'b0;
        mem_read_id = 1'b0;
        mem_write_id = 1'b0;

        unique case (opcode)
            op_b_lui: begin
                imm_id = u_imm;
                regfile_we_id = 1'b1;
                alu_m2_sel_id = imm_out;
                alu_m1_sel_id = zero_out;
            end
            op_b_auipc: begin
                imm_id = u_imm;
                regfile_we_id = 1'b1;
                alu_m1_sel_id = pc_out;
                alu_m2_sel_id = imm_out;
            end
            op_b_jal: begin
                imm_id = j_imm;
                regfile_we_id = 1'b1;
                alu_m1_sel_id = pc_out;
                alu_m2_sel_id = imm_out;
            end
            op_b_jalr: begin
                imm_id = i_imm;
                regfile_we_id = 1'b1;
                alu_m1_sel_id = pc_out;
                alu_m2_sel_id = imm_out;
            end
            op_b_br: begin
                imm_id = b_imm;
                cmpop_id = funct3;
                use_cmp_id = 1'b1;
            end
            op_b_imm: begin
                imm_id = i_imm;
                alu_m2_sel_id = imm_out;
                regfile_we_id = 1'b1;
                unique case (funct3)
                    arith_f3_slt: begin
                        cmpop_id = branch_f3_blt;
                        use_cmp_id = 1'b1;
                    end
                    arith_f3_sltu: begin
                        cmpop_id = branch_f3_bltu;
                        use_cmp_id = 1'b1;
                    end
                    arith_f3_sr: begin
                        aluop_id = funct7[5] ? alu_op_sra : alu_op_srl;
                    end
                    default: aluop_id = alu_ops'(funct3);
                endcase
            end
            op_b_reg: begin
                regfile_we_id = 1'b1;
                unique case (funct3)
                    arith_f3_slt: begin
                        cmpop_id = branch_f3_blt;
                        use_cmp_id = 1'b1;
                    end
                    arith_f3_sltu: begin
                        cmpop_id = branch_f3_bltu;
                        use_cmp_id = 1'b1;
                    end
                    arith_f3_sr: begin
                        aluop_id = funct7[5] ? alu_op_sra : alu_op_srl;
                    end
                    arith_f3_add: begin
                        aluop_id = funct7[5] ? alu_op_sub : alu_op_add;
                    end
                    default: aluop_id = alu_ops'(funct3);
                endcase
            end
            op_b_load: begin
                imm_id = i_imm;
                alu_m2_sel_id = imm_out;
                regfile_we_id = 1'b1;
                mem_read_id = 1'b1;
            end
            op_b_store: begin
                imm_id = s_imm;
                alu_m2_sel_id = imm_out;
                mem_write_id = 1'b1;
            end
            op_b_pkt: begin
                imm_id = i_imm;
                alu_m2_sel_id = imm_out;
                regfile_we_id = (funct3 != pkt_f3_pop);
            end
            default: ;
        endcase

        // Validate the complete encoding before any instruction may have effects.
        fault_id = NETTSEND_CORE_OK;
        csr_read_id = 1'b0;
        serializing_id = 1'b0;
        uses_rs1_id = 1'b0;
        uses_rs2_id = 1'b0;
        unique case (opcode)
            op_b_lui, op_b_auipc, op_b_jal: ;
            op_b_jalr: begin
                uses_rs1_id = 1'b1;
                if (funct3 != 0) fault_id = NETTSEND_CORE_ILLEGAL_INSTRUCTION;
            end
            op_b_br: begin
                uses_rs1_id = 1'b1; uses_rs2_id = 1'b1;
                if (!(funct3 inside {3'd0,3'd1,3'd4,3'd5,3'd6,3'd7}))
                    fault_id = NETTSEND_CORE_ILLEGAL_INSTRUCTION;
            end
            op_b_imm: begin
                uses_rs1_id = 1'b1;
                if ((funct3 == 1 && funct7 != 0) ||
                    (funct3 == 5 && !(funct7 inside {7'h00,7'h20})))
                    fault_id = NETTSEND_CORE_ILLEGAL_INSTRUCTION;
            end
            op_b_reg: begin
                uses_rs1_id = 1'b1; uses_rs2_id = 1'b1;
                if (!(funct7 == 0 || (funct7 == 7'h20 && funct3 inside {3'd0,3'd5})))
                    fault_id = NETTSEND_CORE_ILLEGAL_INSTRUCTION;
            end
            op_b_load: begin
                uses_rs1_id = 1'b1;
                if (!(funct3 inside {3'd0,3'd1,3'd2,3'd4,3'd5}))
                    fault_id = NETTSEND_CORE_ILLEGAL_INSTRUCTION;
            end
            op_b_store: begin
                uses_rs1_id = 1'b1; uses_rs2_id = 1'b1;
                if (!(funct3 inside {3'd0,3'd1,3'd2})) fault_id = NETTSEND_CORE_ILLEGAL_INSTRUCTION;
            end
            op_b_pkt: begin
                uses_rs1_id = (funct3 <= 2);
                serializing_id = PACKET_V1 && funct3 inside {NETTSEND_PKT_POP, NETTSEND_NET_SEND};
                if (funct3 > (PACKET_V1 && ENABLE_SEND ? NETTSEND_NET_SEND : NETTSEND_PKT_POP) ||
                    (funct3 >= 3 && (rs1_s != 0 || i_imm != 0)) ||
                    (funct3 == 5 && if_id_reg.inst[11:7] != 0))
                    fault_id = NETTSEND_CORE_ILLEGAL_INSTRUCTION;
            end
            op_b_fence: begin
                // Ordinary FENCE is a conservative pipeline drain. FENCE.I is not implemented.
                serializing_id = 1'b1;
                if (funct3 != 0 || if_id_reg.inst[31:28] != 0 || rs1_s != 0 || if_id_reg.inst[11:7] != 0)
                    fault_id = NETTSEND_CORE_ILLEGAL_INSTRUCTION;
            end
            op_b_system: begin
                if (funct3 == 0) fault_id = NETTSEND_CORE_ILLEGAL_INSTRUCTION;
                else if (!(funct3 inside {3'd2,3'd3,3'd6,3'd7}) || rs1_s != 0 ||
                         !(if_id_reg.inst[31:20] inside {12'hc00,12'hc80,12'hc02,12'hc82}))
                    fault_id = NETTSEND_CORE_UNSUPPORTED_CSR;
                else begin
                    csr_read_id = 1'b1;
                    serializing_id = 1'b1;
                    regfile_we_id = 1'b1;
                end
            end
            default: fault_id = NETTSEND_CORE_ILLEGAL_INSTRUCTION;
        endcase
        if (if_id_reg.fetch_error) fault_id = NETTSEND_CORE_BUS_FAULT;

        id_ex_reg_next = '0;
        id_ex_reg_next.valid = if_id_reg.valid;
        id_ex_reg_next.inst = if_id_reg.inst;
        id_ex_reg_next.pc = if_id_reg.pc;
        id_ex_reg_next.order = if_id_reg.order;
        id_ex_reg_next.alu_m1_sel = alu_m1_sel_id;
        id_ex_reg_next.alu_m2_sel = alu_m2_sel_id;
        id_ex_reg_next.alu_op = aluop_id;
        id_ex_reg_next.rs1_data = rs1_v;
        id_ex_reg_next.rs2_data = rs2_v;
        id_ex_reg_next.rd = if_id_reg.inst[11:7];
        id_ex_reg_next.rs1_s = rs1_s;
        id_ex_reg_next.rs2_s = rs2_s;
        id_ex_reg_next.regfile_we = regfile_we_id;
        id_ex_reg_next.cmpop = cmpop_id;
        id_ex_reg_next.use_cmp = use_cmp_id;
        id_ex_reg_next.imm = imm_id;
        id_ex_reg_next.mem_read = mem_read_id;
        id_ex_reg_next.mem_write = mem_write_id;
        id_ex_reg_next.funct3 = funct3;
        id_ex_reg_next.fault = fault_id;
        id_ex_reg_next.csr_read = csr_read_id;
        id_ex_reg_next.serializing = serializing_id;
    end

    // ------------------------------------------------------------------
    // Execute + forwarding
    // ------------------------------------------------------------------
    logic [31:0] forwarded_rs1_held, forwarded_rs2_held;
    logic [31:0] alu_in1, alu_in2, alu_out, cmp_result;
    logic cmp_en;
    logic is_branch, is_jal, is_jalr;
    logic [31:0] dmem_addr_ex;
    logic [3:0]  dmem_rmask_ex, dmem_wmask_ex;
    logic [31:0] dmem_wdata_ex;
    logic [31:0] eff_addr;

    assign is_branch = (id_ex_reg.inst[6:0] == op_b_br);
    assign is_jal    = (id_ex_reg.inst[6:0] == op_b_jal);
    assign is_jalr   = (id_ex_reg.inst[6:0] == op_b_jalr);

    always_comb begin
        // Forwarding sources: prefer MEM (completed alu/load), then WB
        forwarded_rs1 = id_ex_reg.rs1_data;
        forwarded_rs2 = id_ex_reg.rs2_data;

        // From EX/MEM: only non-load results (load data not ready)
        if (ex_mem_reg.valid && ex_mem_reg.regfile_we && !ex_mem_reg.mem_read &&
            (ex_mem_reg.rd != 5'd0) && (ex_mem_reg.rd == id_ex_reg.rs1_s))
            forwarded_rs1 = ex_mem_reg.alu_result;
        if (ex_mem_reg.valid && ex_mem_reg.regfile_we && !ex_mem_reg.mem_read &&
            (ex_mem_reg.rd != 5'd0) && (ex_mem_reg.rd == id_ex_reg.rs2_s))
            forwarded_rs2 = ex_mem_reg.alu_result;

        // From WB
        if (mem_wb_reg.valid && mem_wb_reg.regfile_we && (mem_wb_reg.rd != 5'd0) &&
            (mem_wb_reg.rd == id_ex_reg.rs1_s) &&
            !(ex_mem_reg.valid && ex_mem_reg.regfile_we && !ex_mem_reg.mem_read &&
              (ex_mem_reg.rd != 5'd0) && (ex_mem_reg.rd == id_ex_reg.rs1_s)))
            forwarded_rs1 = rd_v;
        if (mem_wb_reg.valid && mem_wb_reg.regfile_we && (mem_wb_reg.rd != 5'd0) &&
            (mem_wb_reg.rd == id_ex_reg.rs2_s) &&
            !(ex_mem_reg.valid && ex_mem_reg.regfile_we && !ex_mem_reg.mem_read &&
              (ex_mem_reg.rd != 5'd0) && (ex_mem_reg.rd == id_ex_reg.rs2_s)))
            forwarded_rs2 = rd_v;

        // Held-refresh uses same paths (WB may be the only live producer)
        forwarded_rs1_held = forwarded_rs1;
        forwarded_rs2_held = forwarded_rs2;

        unique case (id_ex_reg.alu_m1_sel)
            rs1_out:  alu_in1 = forwarded_rs1;
            pc_out:   alu_in1 = id_ex_reg.pc;
            zero_out: alu_in1 = 32'd0;
            default:  alu_in1 = 32'd0;
        endcase

        alu_in2 = (id_ex_reg.alu_m2_sel == rs2_out) ? forwarded_rs2 : id_ex_reg.imm;

        unique case (id_ex_reg.alu_op)
            alu_op_add: alu_out = alu_in1 + alu_in2;
            alu_op_sll: alu_out = alu_in1 << alu_in2[4:0];
            alu_op_sra: alu_out = unsigned'(signed'(alu_in1) >>> alu_in2[4:0]);
            alu_op_sub: alu_out = alu_in1 - alu_in2;
            alu_op_xor: alu_out = alu_in1 ^ alu_in2;
            alu_op_srl: alu_out = alu_in1 >> alu_in2[4:0];
            alu_op_or : alu_out = alu_in1 | alu_in2;
            alu_op_and: alu_out = alu_in1 & alu_in2;
            default   : alu_out = '0;
        endcase

        unique case (id_ex_reg.cmpop)
            branch_f3_beq:  cmp_en = (alu_in1 == alu_in2);
            branch_f3_bne:  cmp_en = (alu_in1 != alu_in2);
            branch_f3_blt:  cmp_en = (signed'(alu_in1) < signed'(alu_in2));
            branch_f3_bge:  cmp_en = (signed'(alu_in1) >= signed'(alu_in2));
            branch_f3_bltu: cmp_en = (unsigned'(alu_in1) < unsigned'(alu_in2));
            branch_f3_bgeu: cmp_en = (unsigned'(alu_in1) >= unsigned'(alu_in2));
            default:        cmp_en = 1'b0;
        endcase
        cmp_result = {31'd0, cmp_en};

        branch_taken  = 1'b0;
        branch_target = 32'd0;
        if (id_ex_reg.valid) begin
            if (is_branch && cmp_en) begin
                branch_taken  = 1'b1;
                branch_target = id_ex_reg.pc + id_ex_reg.imm;
            end else if (is_jal) begin
                branch_taken  = 1'b1;
                branch_target = id_ex_reg.pc + id_ex_reg.imm;
            end else if (is_jalr) begin
                branch_taken  = 1'b1;
                branch_target = (forwarded_rs1 + id_ex_reg.imm) & ~32'd1;
            end
        end

        eff_addr = forwarded_rs1 + id_ex_reg.imm;
        dmem_addr_ex  = eff_addr & ~32'h3;
        dmem_rmask_ex = 4'b0000;
        dmem_wmask_ex = 4'b0000;
        dmem_wdata_ex = '0;
        if (id_ex_reg.mem_read) begin
            unique case (id_ex_reg.funct3)
                load_f3_lb, load_f3_lbu: dmem_rmask_ex = 4'b0001 << eff_addr[1:0];
                load_f3_lh, load_f3_lhu: dmem_rmask_ex = 4'b0011 << eff_addr[1:0];
                load_f3_lw:              dmem_rmask_ex = 4'b1111;
                default: ;
            endcase
        end
        if (id_ex_reg.mem_write) begin
            unique case (id_ex_reg.funct3)
                store_f3_sb: begin
                    dmem_wmask_ex = 4'b0001 << eff_addr[1:0];
                    dmem_wdata_ex[8*eff_addr[1:0] +: 8] = forwarded_rs2[7:0];
                end
                store_f3_sh: begin
                    dmem_wmask_ex = 4'b0011 << eff_addr[1:0];
                    dmem_wdata_ex[16*eff_addr[1] +: 16] = forwarded_rs2[15:0];
                end
                store_f3_sw: begin
                    dmem_wmask_ex = 4'b1111;
                    dmem_wdata_ex = forwarded_rs2;
                end
                default: ;
            endcase
        end

    end

    // Keep result/trace construction out of operand and fault calculation.
    // This prevents event gating from creating a combinational feedback path.
    always_comb begin
        ex_mem_reg_next = '0;
        ex_mem_reg_next.valid = id_ex_reg.valid;
        ex_mem_reg_next.inst  = id_ex_reg.inst;
        ex_mem_reg_next.pc    = id_ex_reg.pc;
        ex_mem_reg_next.order = id_ex_reg.order;
        ex_mem_reg_next.rs1_data = forwarded_rs1;
        ex_mem_reg_next.rs2_data = forwarded_rs2;
        ex_mem_reg_next.mem_read  = id_ex_reg.mem_read;
        ex_mem_reg_next.mem_write = id_ex_reg.mem_write;
        ex_mem_reg_next.funct3    = id_ex_reg.funct3;
        if (id_ex_reg.mem_read || id_ex_reg.mem_write) begin
            ex_mem_reg_next.mem_addr     = dmem_addr_ex;
            ex_mem_reg_next.mem_rmask    = dmem_rmask_ex;
            ex_mem_reg_next.mem_wmask    = dmem_wmask_ex;
            ex_mem_reg_next.mem_wdata    = dmem_wdata_ex;
            ex_mem_reg_next.mem_eff_addr = eff_addr;
        end else begin
            ex_mem_reg_next.mem_addr     = '0;
            ex_mem_reg_next.mem_rmask    = '0;
            ex_mem_reg_next.mem_wmask    = '0;
            ex_mem_reg_next.mem_wdata    = '0;
            ex_mem_reg_next.mem_eff_addr = '0;
        end
        ex_mem_reg_next.mem_rdata = '0;
        ex_mem_reg_next.pkt_read = events.pkt_read;
        ex_mem_reg_next.pkt_pop = events.pkt_pop;
        ex_mem_reg_next.ticket_enqueue = events.ticket_enqueue;
        ex_mem_reg_next.pkt_offset = PACKET_V1 ? packet_offset : pkt_addr_full;


        if (is_jal || is_jalr)
            ex_mem_reg_next.alu_result = id_ex_reg.pc + 32'd4;
        else
            ex_mem_reg_next.alu_result = id_ex_reg.use_cmp ? cmp_result : alu_out;

        if (id_ex_reg.csr_read) begin
            unique case (id_ex_reg.inst[31:20])
                12'hc00: ex_mem_reg_next.alu_result = cycle_count[31:0];
                12'hc80: ex_mem_reg_next.alu_result = cycle_count[63:32];
                12'hc02: ex_mem_reg_next.alu_result = instret_count[31:0];
                12'hc82: ex_mem_reg_next.alu_result = instret_count[63:32];
                default: ex_mem_reg_next.alu_result = 32'd0;
            endcase
        end
        if (id_ex_reg.inst[6:0] == op_b_pkt) begin
            unique case (id_ex_reg.funct3)
                pkt_f3_lb:    ex_mem_reg_next.alu_result = PACKET_V1 ? packet_data : {24'd0, pkt_rdata[7:0]};
                pkt_f3_lh:    ex_mem_reg_next.alu_result = PACKET_V1 ? packet_data : {16'd0, pkt_rdata[7:0], pkt_rdata[15:8]};
                pkt_f3_lw:    ex_mem_reg_next.alu_result = PACKET_V1 ? packet_data : {pkt_rdata[7:0], pkt_rdata[15:8], pkt_rdata[23:16], pkt_rdata[31:24]};
                pkt_f3_valid: ex_mem_reg_next.alu_result = {31'd0, PACKET_V1 ? pkt_context.valid : pkt_valid};
                pkt_f3_len:   ex_mem_reg_next.alu_result = PACKET_V1 ?
                    (pkt_context.valid ? {16'd0, pkt_context.descriptor.message_length} : 32'd0) : {16'd0, pkt_len};
                pkt_f3_pop: begin
                    ex_mem_reg_next.alu_result = 32'd0;
                    ex_mem_reg_next.regfile_we = 1'b0;
                    ex_mem_reg_next.rd = 5'd0;
                end
                NETTSEND_NET_SEND: ex_mem_reg_next.alu_result = {31'd0, send_rsp.success};
                default: ex_mem_reg_next.alu_result = 32'd0;
            endcase
        end

        if (id_ex_reg.mem_write || is_branch ||
            (id_ex_reg.inst[6:0] == op_b_pkt && id_ex_reg.funct3 == pkt_f3_pop)) begin
            ex_mem_reg_next.regfile_we = 1'b0;
            ex_mem_reg_next.rd = 5'd0;
        end else begin
            ex_mem_reg_next.regfile_we = id_ex_reg.regfile_we;
            ex_mem_reg_next.rd = id_ex_reg.rd;
        end

        if (branch_taken)
            ex_mem_reg_next.pc_wdata = branch_target;
        else
            ex_mem_reg_next.pc_wdata = id_ex_reg.pc + 32'd4;
    end

    // Packet sideband from EX (address always; pop only on fire)
    logic [31:0] pkt_addr_full;
    assign pkt_addr_full = forwarded_rs1 + id_ex_reg.imm;
    assign pkt_addr = pkt_addr_full[15:0];
    assign pkt_pop  = !PACKET_V1 && ex_fire && id_ex_reg.valid &&
                      (id_ex_reg.inst[6:0] == op_b_pkt) &&
                      (id_ex_reg.funct3 == pkt_f3_pop);

    // ------------------------------------------------------------------
    // MEM: own the dmem transaction
    // ------------------------------------------------------------------
    assign dmem_addr  = ex_mem_reg.mem_addr;
    assign dmem_rmask = (!rst && !halted && !view_hit && !metadata_hit && ex_mem_reg.valid && ex_mem_reg.mem_read)  ? ex_mem_reg.mem_rmask : 4'h0;
    assign dmem_wmask = (!rst && !halted && !view_hit && !metadata_hit && ex_mem_reg.valid && ex_mem_reg.mem_write) ? ex_mem_reg.mem_wmask : 4'h0;
    assign dmem_wdata = ex_mem_reg.mem_wdata;

    always_comb begin
        mem_wb_reg_next = '0;
        mem_wb_reg_next.valid      = ex_mem_reg.valid;
        mem_wb_reg_next.inst       = ex_mem_reg.inst;
        mem_wb_reg_next.pc         = ex_mem_reg.pc;
        mem_wb_reg_next.pc_wdata   = ex_mem_reg.pc_wdata;
        mem_wb_reg_next.order      = ex_mem_reg.order;
        mem_wb_reg_next.alu_result = ex_mem_reg.alu_result;
        mem_wb_reg_next.rd         = ex_mem_reg.rd;
        mem_wb_reg_next.rs1_data   = ex_mem_reg.rs1_data;
        mem_wb_reg_next.rs2_data   = ex_mem_reg.rs2_data;
        mem_wb_reg_next.regfile_we = ex_mem_reg.regfile_we;
        mem_wb_reg_next.mem_read   = ex_mem_reg.mem_read;
        mem_wb_reg_next.mem_write  = ex_mem_reg.mem_write;
        mem_wb_reg_next.funct3     = ex_mem_reg.funct3;
        mem_wb_reg_next.mem_addr   = ex_mem_reg.mem_addr;
        mem_wb_reg_next.mem_rmask  = ex_mem_reg.mem_rmask;
        mem_wb_reg_next.mem_wmask  = ex_mem_reg.mem_wmask;
        mem_wb_reg_next.mem_wdata  = ex_mem_reg.mem_wdata;
        mem_wb_reg_next.mem_eff_addr = ex_mem_reg.mem_eff_addr;
        mem_wb_reg_next.mem_rdata  = mem_read_data;
        mem_wb_reg_next.pkt_read = ex_mem_reg.pkt_read;
        mem_wb_reg_next.pkt_pop = ex_mem_reg.pkt_pop;
        mem_wb_reg_next.ticket_enqueue = ex_mem_reg.ticket_enqueue;
        mem_wb_reg_next.pkt_offset = ex_mem_reg.pkt_offset;
    end

    // ------------------------------------------------------------------
    // Writeback
    // ------------------------------------------------------------------
    logic [31:0] real_load_data;
    always_comb begin
        rd_v = mem_wb_reg.alu_result;
        real_load_data = mem_wb_reg.mem_rdata;
        if (mem_wb_reg.valid && mem_wb_reg.mem_read) begin
            unique case (mem_wb_reg.funct3)
                load_f3_lb:  rd_v = {{24{real_load_data[8*mem_wb_reg.mem_eff_addr[1:0] + 7]}},
                                     real_load_data[8*mem_wb_reg.mem_eff_addr[1:0] +: 8]};
                load_f3_lbu: rd_v = {24'd0, real_load_data[8*mem_wb_reg.mem_eff_addr[1:0] +: 8]};
                load_f3_lh:  rd_v = {{16{real_load_data[16*mem_wb_reg.mem_eff_addr[1] + 15]}},
                                     real_load_data[16*mem_wb_reg.mem_eff_addr[1] +: 16]};
                load_f3_lhu: rd_v = {16'd0, real_load_data[16*mem_wb_reg.mem_eff_addr[1] +: 16]};
                load_f3_lw:  rd_v = real_load_data;
                default:     rd_v = '0;
            endcase
        end
    end
    assign rd_s    = mem_wb_reg.rd;
    assign regf_we = commit && mem_wb_reg.regfile_we && (mem_wb_reg.rd != 5'd0);
    assign commit  = !rst && !halted && mem_wb_reg.valid;

    // ------------------------------------------------------------------
    // Faults: a faulting instruction never reaches MEM or retires. Data bus
    // errors take precedence over a younger EX fault; the responder must not
    // perform a store when reporting an error. Error is sampled only with resp.
    // ------------------------------------------------------------------
    always_comb begin
        ex_fault = id_ex_reg.fault;
        ex_fault_value = id_ex_reg.inst;
        if (id_ex_reg.fault == NETTSEND_CORE_BUS_FAULT)
            ex_fault_value = id_ex_reg.pc;
        else if (id_ex_reg.fault == NETTSEND_CORE_UNSUPPORTED_CSR)
            ex_fault_value = {20'd0, id_ex_reg.inst[31:20]};
        if (id_ex_reg.fault == NETTSEND_CORE_OK) begin
            if (release_ex && release_mismatch) begin
                ex_fault = NETTSEND_CORE_INTERNAL;
                ex_fault_value = pkt_release.context_generation[31:0];
            end else if (send_ex && send_bad_response) begin
                ex_fault = NETTSEND_CORE_INTERNAL;
                ex_fault_value = send_rsp.context_generation[31:0];
            end else if (packet_ex && !view_read && packet_done && packet_stale) begin
                ex_fault = NETTSEND_CORE_INTERNAL;
                ex_fault_value = packet_offset;
            end else if ((id_ex_reg.mem_read || id_ex_reg.mem_write) &&
                (((id_ex_reg.funct3 == 1 || id_ex_reg.funct3 == 5) && eff_addr[0]) ||
                 (id_ex_reg.funct3 == 2 && eff_addr[1:0] != 0))) begin
                ex_fault = NETTSEND_CORE_MISALIGNED;
                ex_fault_value = eff_addr;
            end else if (branch_taken && branch_target[1:0] != 0) begin
                ex_fault = NETTSEND_CORE_MISALIGNED;
                ex_fault_value = branch_target;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            cycle_count <= CYCLE_RESET_VALUE;
            instret_count <= INSTRET_RESET_VALUE;
            fault_pending <= 1'b0;
            halted <= 1'b0;
            fault_code <= NETTSEND_CORE_OK;
            fault_pc <= '0; fault_inst <= '0; fault_value <= '0;
        end else begin
            cycle_count <= cycle_count + 64'd1;
            if (commit) instret_count <= instret_count + 64'd1;
            if (fault_event) begin
                fault_pending <= 1'b1;
                fault_code <= mem_fault_now ? (view_read ? NETTSEND_CORE_INTERNAL : NETTSEND_CORE_BUS_FAULT) : ex_fault;
                fault_pc <= mem_fault_now ? ex_mem_reg.pc : id_ex_reg.pc;
                fault_inst <= mem_fault_now ? ex_mem_reg.inst : id_ex_reg.inst;
                fault_value <= mem_fault_now ? ex_mem_reg.mem_eff_addr : ex_fault_value;
            end
            if (fault_pending && !ex_mem_reg.valid && !mem_wb_reg.valid)
                halted <= 1'b1;
        end
    end

    always_comb begin
        events = '0;
        events.mem_complete = mem_fire && (ex_mem_reg.mem_read || ex_mem_reg.mem_write);
        events.mem_order = ex_mem_reg.order;
        events.pkt_read = ex_fire && id_ex_reg.inst[6:0] == op_b_pkt && id_ex_reg.funct3 <= 2;
        events.pkt_read_fault = packet_consume && packet_fault != NETTSEND_READ_OK;
        events.pkt_pop = PACKET_V1 ? release_accept : pkt_pop;
        events.ticket_enqueue = ex_fire && send_ex && send_complete && send_rsp.success;
        events.pkt_order = id_ex_reg.order;
        events.csr_sample = ex_fire && id_ex_reg.csr_read;
        events.csr_order = id_ex_reg.order;
        events.csr_address = id_ex_reg.inst[31:20];
        trace = '0;
        trace.valid = commit;
        trace.order = mem_wb_reg.order;
        trace.pc = mem_wb_reg.pc;
        trace.next_pc = mem_wb_reg.pc_wdata;
        trace.inst = mem_wb_reg.inst;
        trace.reg_write = regf_we;
        trace.rd = rd_s;
        trace.rd_data = regf_we ? rd_v : 32'd0;
        trace.mem_complete = commit && (mem_wb_reg.mem_read || mem_wb_reg.mem_write);
        trace.mem_addr = mem_wb_reg.mem_addr;
        trace.mem_rmask = mem_wb_reg.mem_rmask;
        trace.mem_wmask = mem_wb_reg.mem_wmask;
        trace.mem_write_data = mem_wb_reg.mem_wdata;
        trace.mem_read_data = mem_wb_reg.mem_read ? real_load_data : 32'd0;
        trace.pkt_read = commit && mem_wb_reg.pkt_read;
        trace.pkt_pop = commit && mem_wb_reg.pkt_pop;
        trace.ticket_enqueue = commit && mem_wb_reg.ticket_enqueue;
        trace.pkt_offset = mem_wb_reg.pkt_offset;
    end

    // Simulation/formal assertions have no architectural state or vendor cells.
`ifndef SYNTHESIS
    logic [63:0] expected_retire_order;
    always_ff @(posedge clk) begin
        if (rst) expected_retire_order <= 0;
        else if (commit) begin
            assert (mem_wb_reg.order == expected_retire_order)
                else $fatal(1, "duplicate/out-of-order retirement");
            expected_retire_order <= expected_retire_order + 64'd1;
        end
    end
    assert property (@(posedge clk) disable iff (rst)
        mem_busy && !fault_event |=> rst || $stable(ex_mem_reg))
        else $fatal(1, "outstanding memory request identity changed");
    assert property (@(posedge clk) disable iff (rst)
        ex_hold && !fault_event && !fault_pending |=>
            rst || $stable({id_ex_reg.valid,id_ex_reg.inst,id_ex_reg.pc,id_ex_reg.order,id_ex_reg.imm}))
        else $fatal(1, "held instruction identity changed");
    assert property (@(posedge clk) disable iff (rst)
        pkt_release_valid && !pkt_release_ready |=> release_mismatch ||
            (pkt_release_valid && $stable(pkt_release)))
        else $fatal(1, "release request changed under backpressure");
    assert property (@(posedge clk) release_accept |->
        release_ex && ex_fire && !ex_mem_reg.valid && !mem_wb_reg.valid && !pkt_req_valid && !pkt_rsp_ready)
        else $fatal(1, "release accepted before older work drained");
    assert property (@(posedge clk) disable iff (rst)
        release_accept |=> !pkt_release_valid)
        else $fatal(1, "release request was replayed after acceptance");
    assert property (@(posedge clk) rst |-> !commit && !pkt_pop && !pkt_release_valid && dmem_rmask == 0 && dmem_wmask == 0)
        else $fatal(1, "architectural effect during reset");
    assert property (@(posedge clk) fault_pending |-> !ex_fire && !pkt_pop)
        else $fatal(1, "younger effect after fault");
    assert property (@(posedge clk) disable iff (rst)
        redirect |=> !id_ex_reg.valid)
        else $fatal(1, "redirect did not squash younger decode");
    assert property (@(posedge clk) disable iff (rst)
        fetch_pending && !imem_resp |=> $stable(fetch_addr))
        else $fatal(1, "outstanding fetch address changed");
`endif

    // ------------------------------------------------------------------
    // Monitor / commit trace hooks
    // ------------------------------------------------------------------
    logic           monitor_valid;
    logic   [63:0]  monitor_order;
    logic   [31:0]  monitor_inst;
    logic   [4:0]   monitor_rs1_addr;
    logic   [4:0]   monitor_rs2_addr;
    logic   [31:0]  monitor_rs1_rdata;
    logic   [31:0]  monitor_rs2_rdata;
    logic           monitor_regf_we;
    logic   [4:0]   monitor_rd_addr;
    logic   [31:0]  monitor_rd_wdata;
    logic   [31:0]  monitor_pc_rdata;
    logic   [31:0]  monitor_pc_wdata;
    logic   [31:0]  monitor_mem_addr;
    logic   [3:0]   monitor_mem_rmask;
    logic   [3:0]   monitor_mem_wmask;
    logic   [31:0]  monitor_mem_rdata;
    logic   [31:0]  monitor_mem_wdata;

    assign monitor_valid     = commit;
    assign monitor_order     = mem_wb_reg.order;
    assign monitor_inst      = mem_wb_reg.inst;
    assign monitor_rs1_addr  = mem_wb_reg.inst[19:15];
    assign monitor_rs2_addr  = mem_wb_reg.inst[24:20];
    assign monitor_rs1_rdata = mem_wb_reg.rs1_data;
    assign monitor_rs2_rdata = mem_wb_reg.rs2_data;
    assign monitor_regf_we   = regf_we;
    assign monitor_rd_addr   = mem_wb_reg.rd;
    assign monitor_rd_wdata  = regf_we ? rd_v : 32'd0;
    assign monitor_pc_rdata  = mem_wb_reg.pc;
    assign monitor_pc_wdata  = mem_wb_reg.pc_wdata;
    assign monitor_mem_addr  = mem_wb_reg.mem_addr;
    assign monitor_mem_rmask = mem_wb_reg.mem_rmask;
    assign monitor_mem_wmask = mem_wb_reg.mem_wmask;
    assign monitor_mem_rdata = mem_wb_reg.mem_read ? real_load_data : 32'd0;
    assign monitor_mem_wdata = mem_wb_reg.mem_wdata;

endmodule : cpu_pipeline
