/**
 * RX Module - UDP Instruction Receiver with Reliability
 * 
 * Receives UDP packets containing quantum gate instructions
 * Verifies CRC-16 checksum
 * Writes valid instructions to SDP RAM
 * Generates NACK for failed packets (CRC mismatch)
 * 
 * Packet Format:
 * [Msg ID (8)] [Seq ID (12)] [Total Pkts (12)] [Payload (32)] [CRC-16 (16)]
 */

module rx_module (
    input clk,
    input rst,
    
    // UDP Input Interface
    input udp_data_valid,
    input [79:0] udp_payload,      // 10 bytes (80 bits) UDP payload
    
    // SDP RAM Write Interface (for instructions)
    output reg ram_we,              // RAM write enable
    output reg [9:0] ram_addr,      // Write address (0-1023)
    output reg [31:0] ram_din,      // Write data (instruction)
    
    // NACK Output Interface (for error recovery)
    output reg nack_valid,          // NACK packet valid
    output reg [7:0] nack_msg_id,   // NACK: Message ID of failed packet
    output reg [11:0] nack_seq_id,  // NACK: Sequence ID of failed packet
    
    // Status outputs
    output reg rx_busy,             // Module processing
    output reg [7:0] last_msg_id,   // Last received message ID
    output reg [11:0] last_seq_id   // Last received sequence ID
);

    // Internal registers
    reg [7:0] msg_id;
    reg [11:0] seq_id;
    reg [11:0] total_pkts;
    reg [31:0] payload;
    reg [15:0] crc_received;
    reg [15:0] crc_calculated;
    wire [15:0] crc_calculated_wire;
    reg state;                      // 0: IDLE, 1: PROCESSING
    
    parameter IDLE = 1'b0;
    parameter PROCESSING = 1'b1;
    
    // CRC-16 instance for verification
    crc16_combinational #(.DATA_WIDTH(64)) crc_checker (
        .data_in({msg_id, seq_id, total_pkts, payload}),  // 8+12+12+32 = 64 bits
        .crc_out(crc_calculated_wire)
    );

    always @* begin
        crc_calculated = crc_calculated_wire;
    end

    always @(posedge clk) begin
        if (rst) begin
            msg_id <= 8'b0;
            seq_id <= 12'b0;
            total_pkts <= 12'b0;
            payload <= 32'b0;
            crc_received <= 16'b0;
            ram_we <= 1'b0;
            ram_addr <= 10'b0;
            ram_din <= 32'b0;
            nack_valid <= 1'b0;
            nack_msg_id <= 8'b0;
            nack_seq_id <= 12'b0;
            rx_busy <= 1'b0;
            last_msg_id <= 8'b0;
            last_seq_id <= 12'b0;
            state <= IDLE;
        end
        else begin
            // Default: clear pulse signals
            ram_we <= 1'b0;
            nack_valid <= 1'b0;
            
            case (state)
                IDLE: begin
                    if (udp_data_valid) begin
                        rx_busy <= 1'b1;
                        state <= PROCESSING;
                        
                        // Extract packet fields from UDP payload (80 bits)
                        // Byte layout (big-endian):
                        // [0:7] = Msg ID
                        // [8:19] = Seq ID
                        // [20:31] = Total Pkts
                        // [32:63] = Payload
                        // [64:79] = CRC-16
                        
                        msg_id <= udp_payload[79:72];
                        seq_id <= udp_payload[71:60];
                        total_pkts <= udp_payload[59:48];
                        payload <= udp_payload[47:16];
                        crc_received <= udp_payload[15:0];
                        
                        last_msg_id <= udp_payload[79:72];
                        last_seq_id <= udp_payload[71:60];
                    end
                end
                
                PROCESSING: begin
                    // Compare calculated CRC with received CRC
                    if (crc_calculated == crc_received) begin
                        // CRC Valid: Write to RAM
                        ram_we <= 1'b1;
                        ram_addr <= seq_id[9:0];  // Use Seq ID as address (0-1023)
                        ram_din <= payload;
                    end
                    else begin
                        // CRC Failed: Send NACK
                        nack_valid <= 1'b1;
                        nack_msg_id <= msg_id;
                        nack_seq_id <= seq_id;
                    end
                    
                    rx_busy <= 1'b0;
                    state <= IDLE;
                end
            endcase
        end
    end

endmodule
