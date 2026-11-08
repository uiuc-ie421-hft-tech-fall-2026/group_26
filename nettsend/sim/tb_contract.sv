// Compile and exercise the future interface without attaching it to legacy RTL.
module tb_contract;
    import nettsend_v1_pkg::*;
    pkt_request_t request;
    pkt_response_t response;
    message_context_t context_data;
    ticket_command_t command_data;
    send_response_t send_result;

    initial begin
        assert (NETTSEND_ISA_VERSION == 1 && NETTSEND_CUSTOM_OPCODE == 7'h0b) else $fatal;
        assert (NETTSEND_PKT_POP == 5 && NETTSEND_NET_SEND == 6) else $fatal;
        assert (NETTSEND_MMIO_BASE == 32'h40000000 && NETTSEND_REG_CONTROL == 32'h200) else $fatal;
        assert (NETTSEND_TICKET_MAGIC == 32'h4e545344 && NETTSEND_TICKET_BYTES == 56) else $fatal;
        assert ($bits(pkt_request_t) == 99 && $bits(pkt_response_t) == 100) else $fatal;
        assert ($bits(message_descriptor_t) == 448 && $bits(message_context_t) == 513) else $fatal;
        assert ($bits(release_request_t) == 64 && $bits(send_request_t) == 129) else $fatal;
        assert ($bits(send_response_t) == 68 && $bits(ticket_command_t) == 353) else $fatal;
        request = '{context_generation:64'h12345678abcdef01, offset:32'd32, width:NETTSEND_WIDTH_WORD};
        response = '{context_generation:request.context_generation, data:32'h89abcdef, fault:NETTSEND_READ_OK};
        context_data = '0;
        context_data.valid = 1;
        context_data.context_generation = request.context_generation;
        context_data.descriptor.feed_sequence = 64'hfedcba9876543210;
        context_data.descriptor.ingress_timestamp = 64'h1122334455667788;
        command_data = '0;
        command_data.trigger_sequence = context_data.descriptor.feed_sequence;
        command_data.ingress_timestamp = context_data.descriptor.ingress_timestamp;
        command_data.staging.side = NETTSEND_SIDE_SELL;
        send_result = '{context_generation:request.context_generation, success:1'b0, reason:NETTSEND_SEND_FULL};
        assert (response.context_generation == 64'h12345678abcdef01) else $fatal;
        assert (command_data.trigger_sequence == 64'hfedcba9876543210) else $fatal;
        assert (command_data.ingress_timestamp == 64'h1122334455667788) else $fatal;
        assert (!send_result.success && send_result.reason == NETTSEND_SEND_FULL) else $fatal;
        $display("PASS version 1 contract constants, packed types, and full-width identities");
        $finish;
    end
endmodule
