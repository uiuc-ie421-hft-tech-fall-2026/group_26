// Fixed prefix for untagged Ethernet, IPv4/IHL 5, UDP and MoldUDP64.
module rx_feed_header
    import rx_pkg::*;
(
    input logic [15:0] frame_length,
    input logic [15:0] header [31],
    input logic [15:0] ip_checksum_sum,
    input feed_config_t feed_config,
    output frame_header_result_t result,
    output logic [15:0] udp_end, udp_pseudo_sum
);
    logic [16:0] ip_end;
    assign ip_end = 17'd14 + {1'b0, header[8]};
    assign udp_end = 16'd34 + header[19];
    assign udp_pseudo_sum = checksum_add(
        checksum_add(checksum_add(header[13], header[14]), checksum_add(header[15], header[16])),
        checksum_add(16'd17, header[19])
    );

    always_comb begin
        if (frame_length < 14)
            result = HEADER_LENGTH;
        else if (header[6] != 16'h0800)
            result = HEADER_UNSUPPORTED;
        else if (frame_length < 34 || header[7][15:12] != 4 || header[7][11:8] < 5)
            result = HEADER_LENGTH;
        else if (header[7][11:8] > 5 || (header[10] & 16'h3fff) != 0 || header[11][7:0] != 17)
            result = HEADER_UNSUPPORTED;
        else if ({header[13], header[14]} != feed_config.source_ip ||
                 {header[15], header[16]} != feed_config.destination_ip)
            result = HEADER_FOREIGN;
        else if (frame_length < 42)
            result = HEADER_LENGTH;
        else if (header[17] != feed_config.source_port || header[18] != feed_config.destination_port)
            result = HEADER_FOREIGN;
        else if (header[10][15] || frame_length < 62 || ip_end != {1'b0, frame_length} ||
                 header[19] < 28 || {1'b0, header[19]} + 17'd20 != {1'b0, header[8]})
            result = HEADER_LENGTH;
        else if (ip_checksum_sum != 16'hffff)
            result = HEADER_CHECKSUM;
        else
            result = HEADER_OK;
    end
endmodule
