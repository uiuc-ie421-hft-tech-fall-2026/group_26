// Program sequences preload the two memory responders while reset is asserted.
// They also export the exact images consumed by the independent ISS checker.
class ns_cpu_program_knobs extends uvm_object;
    rand bit [7:0] small_value, large_value;
    constraint useful_values {
        small_value inside {[1:31]};
        large_value inside {[128:255]};
    }
    `uvm_object_utils(ns_cpu_program_knobs)
    function new(string name = "ns_cpu_program_knobs"); super.new(name); endfunction
    // A bounded seeded generator keeps the Verilator run self-contained; the
    // SV constraints document the same legal ranges for other simulators.
    function void choose(int unsigned seed);
        small_value = 8'(1 + ((seed * 32'd1664525 + 32'd1013904223) % 31));
        large_value = 8'(128 + (((seed ^ 32'h9e3779b9) * 32'd22695477) % 128));
    endfunction
endclass

class ns_packet_frames_sequence extends uvm_sequence #(ns_packet_item);
    `uvm_object_utils(ns_packet_frames_sequence)
    int unsigned frame_seed = 1;
    function new(string name = "ns_packet_frames_sequence"); super.new(name); endfunction
    task body();
        ns_packet_item frame;
        int unsigned rng;
        rng = frame_seed;
        for (int i = 0; i < 2; i++) begin
            frame = ns_packet_item::type_id::create($sformatf("frame_%0d", i));
            start_item(frame);
            frame.data = new[(i == 0) ? 32 : 48];
            foreach (frame.data[j]) begin
                rng = rng * 32'd1664525 + 32'd1013904223;
                frame.data[j] = rng[23:16];
            end
            finish_item(frame);
        end
    endtask
endclass

class ns_cpu_program_sequence extends uvm_sequence #(uvm_sequence_item);
    `uvm_object_utils(ns_cpu_program_sequence)
    `uvm_declare_p_sequencer(ns_cpu_virtual_sequencer)
    int unsigned seed = 1;
    protected int image_fd;
    protected logic [31:0] next_pc;

    function new(string name = "ns_cpu_program_sequence"); super.new(name); endfunction

    function automatic logic [31:0] i_type(int signed imm, int unsigned rs1,
                                            int unsigned funct3, int unsigned rd,
                                            int unsigned opcode);
        return ((imm & 32'hfff) << 20) | (rs1 << 15) | (funct3 << 12) |
               (rd << 7) | opcode;
    endfunction
    function automatic logic [31:0] r_type(int unsigned funct7, int unsigned rs2,
                                            int unsigned rs1, int unsigned funct3,
                                            int unsigned rd);
        return (funct7 << 25) | (rs2 << 20) | (rs1 << 15) |
               (funct3 << 12) | (rd << 7) | 7'h33;
    endfunction
    function automatic logic [31:0] s_type(int signed imm, int unsigned rs2,
                                            int unsigned rs1, int unsigned funct3);
        int unsigned bits;
        bits = imm & 32'hfff;
        return ((bits >> 5) << 25) | (rs2 << 20) | (rs1 << 15) |
               (funct3 << 12) | ((bits & 31) << 7) | 7'h23;
    endfunction
    function automatic logic [31:0] b_type(int signed imm, int unsigned rs2,
                                            int unsigned rs1, int unsigned funct3);
        int unsigned bits;
        bits = imm & 32'h1fff;
        return (((bits >> 12) & 1) << 31) | (((bits >> 5) & 63) << 25) |
               (rs2 << 20) | (rs1 << 15) | (funct3 << 12) |
               (((bits >> 1) & 15) << 8) | (((bits >> 11) & 1) << 7) | 7'h63;
    endfunction
    function automatic logic [31:0] j_type(int signed imm, int unsigned rd);
        int unsigned bits;
        bits = imm & 32'h1fffff;
        return (((bits >> 20) & 1) << 31) | (((bits >> 1) & 1023) << 21) |
               (((bits >> 11) & 1) << 20) | (((bits >> 12) & 255) << 12) |
               (rd << 7) | 7'h6f;
    endfunction
    function automatic logic [31:0] pkt(int unsigned funct3, int unsigned rd = 0,
                                         int unsigned offset = 0);
        return i_type(int'(offset), 0, funct3, rd, 7'h0b);
    endfunction

    function void begin_image();
        next_pc = 32'haaaaa000;
        image_fd = $fopen("sequence_program.hex", "w");
        if (!image_fd) `uvm_fatal("IMAGE", "cannot open sequence_program.hex")
        $fwrite(image_fd, "@aaaaa000\n");
    endfunction
    function void emit(logic [31:0] word);
        p_sequencer.imem_agent.write_word(next_pc, word);
        p_sequencer.dmem_agent.write_word(next_pc, word);
        $fwrite(image_fd, "%08x\n", word);
        next_pc += 4;
    endfunction
    function void end_image();
        emit(32'h0000006f); // jal x0,0: harness terminator
        $fclose(image_fd);
    endfunction
    task prepare_frames();
        ns_packet_frames_sequence frames;
        int fd;
        string path;
        frames = ns_packet_frames_sequence::type_id::create("frames");
        frames.frame_seed = seed ^ 32'h71d3a529;
        frames.start(p_sequencer.packet_sequencer);
        if (p_sequencer.vif.packet_count != 2)
            `uvm_fatal("FRAMES", "packet sequence did not publish two frames")
        for (int unsigned frame = 0; frame < 2; frame++) begin
            path = $sformatf("sequence_packet_%0d.bin", frame);
            fd = $fopen(path, "wb");
            if (!fd) `uvm_fatal("FRAMES", $sformatf("cannot open %s", path))
            for (int unsigned i = 0; i < p_sequencer.vif.packet_lengths[frame]; i++)
                $fwrite(fd, "%c", p_sequencer.vif.packet_byte(frame, i));
            $fclose(fd);
        end
    endtask
endclass

class ns_rv32_sequence extends ns_cpu_program_sequence;
    `uvm_object_utils(ns_rv32_sequence)
    function new(string name = "ns_rv32_sequence"); super.new(name); endfunction
    task body();
        ns_cpu_program_knobs knobs;
        knobs = ns_cpu_program_knobs::type_id::create("knobs");
        knobs.choose(seed);
        begin_image();
        emit(i_type(knobs.small_value, 0, 0, 1, 7'h13)); // x1 < x2
        emit(i_type(knobs.large_value, 0, 0, 2, 7'h13));
        emit(32'h123452b7); // lui x5,0x12345
        emit(32'h00000317); // auipc x6,0
        for (int unsigned funct3 = 0; funct3 < 8; funct3++) begin
            if (funct3 == 5) begin
                emit(i_type(3, 2, 5, 7, 7'h13));
                emit(i_type(32'h403, 2, 5, 8, 7'h13));
            end else if (funct3 == 1) begin
                emit(i_type(3, 2, 1, 7, 7'h13));
            end else begin
                emit(i_type(3, 1, funct3, 7, 7'h13));
            end
        end
        for (int unsigned funct3 = 0; funct3 < 8; funct3++)
            emit(r_type(0, 2, 1, funct3, 9));
        emit(r_type(7'h20, 2, 1, 0, 10)); // sub
        emit(r_type(7'h20, 2, 1, 5, 11)); // sra
        emit(s_type(256, 2, 0, 2)); // sw
        emit(i_type(256, 0, 0, 12, 7'h03)); // lb
        emit(i_type(256, 0, 4, 13, 7'h03)); // lbu
        emit(i_type(256, 0, 1, 14, 7'h03)); // lh
        emit(i_type(256, 0, 5, 15, 7'h03)); // lhu
        emit(i_type(256, 0, 2, 16, 7'h03)); // lw
        emit(s_type(259, 1, 0, 0)); // sb
        emit(s_type(260, 2, 0, 1)); // sh
        emit(i_type(260, 0, 2, 17, 7'h03));
        // Each branch kind has a taken and a not-taken instance.
        emit(b_type(8, 1, 1, 0)); emit(i_type(1, 0, 0, 31, 7'h13));
        emit(b_type(8, 2, 1, 1)); emit(i_type(2, 0, 0, 31, 7'h13));
        emit(b_type(8, 2, 1, 4)); emit(i_type(3, 0, 0, 31, 7'h13));
        emit(b_type(8, 1, 2, 5)); emit(i_type(4, 0, 0, 31, 7'h13));
        emit(b_type(8, 2, 1, 6)); emit(i_type(5, 0, 0, 31, 7'h13));
        emit(b_type(8, 1, 2, 7)); emit(i_type(6, 0, 0, 31, 7'h13));
        emit(b_type(8, 2, 1, 0)); // beq not taken
        emit(b_type(8, 1, 1, 1)); // bne not taken
        emit(b_type(8, 1, 2, 4)); // blt not taken
        emit(b_type(8, 2, 1, 5)); // bge not taken
        emit(b_type(8, 1, 2, 6)); // bltu not taken
        emit(b_type(8, 2, 1, 7)); // bgeu not taken
        emit(j_type(8, 18)); emit(i_type(7, 0, 0, 31, 7'h13));
        emit((19 << 7) | 7'h17); // auipc x19,0
        // JALR target is calculated from the AUIPC instruction's PC.
        emit(i_type(16, 19, 0, 19, 7'h13));
        emit(i_type(0, 19, 0, 20, 7'h67));
        emit(i_type(8, 0, 0, 31, 7'h13));
        emit(32'h0000000f); // fence
        emit(i_type(12'hc00, 0, 2, 21, 7'h73)); // rdcycle
        emit(i_type(12'hc02, 0, 2, 22, 7'h73)); // rdinstret
        end_image();
    endtask
endclass

class ns_packet_isa_sequence extends ns_cpu_program_sequence;
    `uvm_object_utils(ns_packet_isa_sequence)
    function new(string name = "ns_packet_isa_sequence"); super.new(name); endfunction
    task body();
        prepare_frames();
        begin_image();
        emit(pkt(3, 1)); emit(pkt(4, 2));
        emit(pkt(0, 3, 0)); emit(pkt(1, 4, 1)); emit(pkt(2, 5, 4));
        emit(pkt(0, 6, 31)); emit(pkt(1, 7, 31)); emit(pkt(2, 8, 30));
        emit(pkt(5));
        emit(pkt(3, 9)); emit(pkt(4, 10));
        emit(pkt(0, 11, 0)); emit(pkt(1, 12, 7)); emit(pkt(2, 13, 44));
        emit(pkt(5));
        emit(pkt(3, 14)); emit(pkt(4, 15)); emit(pkt(2, 16, 0));
        emit(pkt(5)); // POP on an empty window is harmless
        end_image();
    endtask
endclass

class ns_mixed_isa_sequence extends ns_cpu_program_sequence;
    `uvm_object_utils(ns_mixed_isa_sequence)
    function new(string name = "ns_mixed_isa_sequence"); super.new(name); endfunction
    task body();
        prepare_frames();
        begin_image();
        emit(pkt(3, 1));
        emit(i_type(1, 1, 0, 2, 7'h13));
        emit(pkt(4, 3));
        emit(r_type(0, 2, 3, 0, 4));
        emit(pkt(0, 5, 0));
        emit(s_type(300, 5, 0, 0));
        emit(pkt(1, 6, 1));
        emit(i_type(300, 0, 4, 7, 7'h03));
        emit(pkt(2, 8, 4));
        emit(r_type(0, 4, 8, 4, 9));
        emit(b_type(8, 5, 5, 0));
        emit(i_type(1, 0, 0, 31, 7'h13));
        emit(pkt(5));
        emit(pkt(3, 10));
        emit(i_type(5, 10, 0, 11, 7'h13));
        emit(pkt(4, 12));
        emit(s_type(304, 12, 0, 2));
        emit(pkt(0, 13, 0));
        emit(i_type(304, 0, 2, 14, 7'h03));
        emit(pkt(5));
        emit(pkt(3, 15));
        emit(i_type(9, 15, 0, 16, 7'h13));
        emit(pkt(4, 17));
        end_image();
    endtask
endclass
