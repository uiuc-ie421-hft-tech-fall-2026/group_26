package tx_pkg;
    import nettsend_v1_pkg::*;

    localparam int TX_ETH_HEADER_BYTES = 14;
    localparam int TX_IP_HEADER_BYTES = 20;
    localparam int TX_UDP_HEADER_BYTES = 8;
    localparam int TX_UDP_BYTES = TX_UDP_HEADER_BYTES + NETTSEND_TICKET_BYTES;
    localparam int TX_IP_BYTES = TX_IP_HEADER_BYTES + TX_UDP_BYTES;
    localparam int TX_FRAME_BYTES = TX_ETH_HEADER_BYTES + TX_IP_BYTES;

    typedef struct packed {
        logic [47:0] source_mac, destination_mac;
        logic [31:0] source_ip, destination_ip;
        logic [15:0] source_port, destination_port;
        logic [7:0] ttl;
    } tx_network_config_t;

    localparam tx_network_config_t NETTSEND_TX_LAB = '{
        source_mac: 48'h0200_0000_0001, destination_mac: 48'h0200_0000_0002,
        source_ip: 32'hc000_0201, destination_ip: 32'hc000_0202,
        source_port: 16'd18000, destination_port: 16'd18001, ttl: 8'd64
    };
endpackage
