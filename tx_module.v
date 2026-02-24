/**
 * TX Module - UDP Measurement Result Transmitter with Reliability
 * 
 * Sends measurement results from TDP RAM as UDP packets
 * Generates CRC-16 checksum for each packet
 * Handles NACK-based retransmission (up to 3 retries, 100ms timeout)
 * 
 * Packet Format:
 * [Msg ID (8)] [Seq ID (12)] [Total Pkts (12)] [Payload (32)] [CRC-16 (16)]
 */

module tx_module (
    input clk,
    input rst,
    
    // Measurement control interface
    input meas_done,                // Measurement complete signal
    input [3:0] meas_n,             // Number of qubits (0-10, maps to 2^n results)
    
    // NACK input interface (for retry handling)
    input nack_valid,               // NACK received
    input [7:0] nack_msg_id,        // NACK: Message ID
    input [11:0] nack_seq_id,       // NACK: Sequence ID to retry
    
    // TDP RAM Read Interface (for measurement results)
    output reg tdp_ram_en,          // TDP RAM read enable
    output reg [9:0] tdp_ram_addr,  // Read address
    input [31:0] tdp_ram_dout,      // Read data from RAM
    
    // UDP Output Interface
    output reg udp_payload_valid,   // UDP payload ready to transmit
    output reg [79:0] udp_payload,  // 10 bytes (80 bits) UDP payload
    
    // Status outputs
    output reg tx_busy,             // Module busy transmitting
    output reg [7:0] current_msg_id,// Current message ID
    output reg [11:0] current_seq_id,// Current sequence ID
    output reg [11:0] total_packets // Total packets to transmit
);

    // Internal registers
    reg [7:0] msg_id;
    reg [11:0] seq_id;
    reg [11:0] total_pkts;
    reg [31:0] payload;
    reg [15:0] crc_value;
    wire [15:0] crc_value_wire;
    reg [2:0] retry_count;          // Retry counter (0-3)
    reg [31:0] timeout_counter;     // Timeout counter for retries
    reg ram_read_pending;           // Flag for RAM read latency
    
    // State machine
    reg [3:0] state;
    parameter IDLE = 4'd0;
    parameter INIT = 4'd1;
    parameter READ_RAM = 4'd2;
    parameter WAIT_RAM = 4'd3;
    parameter CRC_CALC = 4'd4;
    parameter SEND_PACKET = 4'd5;
    parameter WAIT_NACK = 4'd6;
    parameter RETRY = 4'd7;
    parameter NEXT_SEQ = 4'd8;
    parameter DONE = 4'd9;
    
    // Timeout parameter - can be overridden at instantiation
    // Normal: TIMEOUT_BITS = 32'd24 (takes 24 clk cycles)
    // Test: TIMEOUT_BITS = 32'd3 (takes 3 clk cycles for faster testing)
    parameter TIMEOUT_BITS = 32'd24;
    
    // CRC-16 instance for generation
    crc16_combinational #(.DATA_WIDTH(64)) crc_generator (
        .data_in({msg_id, seq_id, total_pkts, payload}),  // 8+12+12+32 = 64 bits
        .crc_out(crc_value_wire)
    );

    always @* begin
        crc_value = crc_value_wire;
    end

    always @(posedge clk) begin
        if (rst) begin
            msg_id <= 8'b0;
            seq_id <= 12'b0;
            total_pkts <= 12'b0;
            payload <= 32'b0;
            crc_value <= 16'b0;
            retry_count <= 3'b0;
            timeout_counter <= 32'b0;
            ram_read_pending <= 1'b0;
            
            tdp_ram_en <= 1'b0;
            tdp_ram_addr <= 10'b0;
            udp_payload_valid <= 1'b0;
            udp_payload <= 80'b0;
            tx_busy <= 1'b0;
            
            current_msg_id <= 8'b0;
            current_seq_id <= 12'b0;
            total_packets <= 12'b0;
            
            state <= IDLE;
        end
        else begin
            // Default: clear pulse signals
            udp_payload_valid <= 1'b0;
            tdp_ram_en <= 1'b0;
            
            case (state)
                IDLE: begin
                    if (meas_done) begin
                        state <= INIT;
                        tx_busy <= 1'b1;
                    end
                end
                
                INIT: begin
                    // Initialize transmission parameters
                    msg_id <= msg_id + 1;  // Increment message ID for new session
                    seq_id <= 12'b0;       // Start from sequence 0
                    total_pkts <= (12'd1 << meas_n);  // 2^meas_n packets
                    retry_count <= 3'b0;
                    
                    current_msg_id <= msg_id + 1;
                    total_packets <= (12'd1 << meas_n);
                    
                    state <= READ_RAM;
                end
                
                READ_RAM: begin
                    // Request read from TDP RAM
                    tdp_ram_en <= 1'b1;
                    tdp_ram_addr <= seq_id[9:0];
                    ram_read_pending <= 1'b1;
                    
                    state <= WAIT_RAM;
                end
                
                WAIT_RAM: begin
                    // Wait for RAM read latency (1 cycle typical)
                    if (ram_read_pending) begin
                        payload <= tdp_ram_dout;  // Capture read data
                        ram_read_pending <= 1'b0;
                        state <= CRC_CALC;
                    end
                end
                
                CRC_CALC: begin
                    // CRC is calculated combinationally, just format packet
                    // Packet layout (80 bits):
                    // [79:72] = Msg ID
                    // [71:60] = Seq ID
                    // [59:48] = Total Pkts
                    // [47:16] = Payload
                    // [15:0] = CRC-16
                    
                    udp_payload <= {msg_id, seq_id, total_pkts, payload, crc_value};
                    state <= SEND_PACKET;
                end
                
                SEND_PACKET: begin
                    // Transmit packet
                    udp_payload_valid <= 1'b1;
                    retry_count <= 3'b0;  // Reset retry counter for new packet
                    timeout_counter <= 32'b0;
                    
                    current_seq_id <= seq_id;
                    
                    state <= WAIT_NACK;
                end
                
                WAIT_NACK: begin
                    // Wait for NACK or timeout
                    timeout_counter <= timeout_counter + 1;
                    
                    if (nack_valid && (nack_msg_id == msg_id) && (nack_seq_id == seq_id)) begin
                        // NACK for this packet received
                        if (retry_count < 3'd3) begin
                            state <= RETRY;
                        end
                        else begin
                            // Max retries exceeded, move to next packet
                            state <= NEXT_SEQ;
                        end
                    end
                    else if (timeout_counter >= TIMEOUT_BITS) begin
                        // Timeout: assume packet lost, move to next
                        // (In practice, you might want to retry here too)
                        state <= NEXT_SEQ;
                    end
                    else begin
                        // Still waiting
                        state <= WAIT_NACK;
                    end
                end
                
                RETRY: begin
                    // Retransmit packet
                    retry_count <= retry_count + 1;
                    udp_payload_valid <= 1'b1;
                    udp_payload <= {msg_id, seq_id, total_pkts, payload, crc_value};
                    timeout_counter <= 32'b0;
                    
                    state <= WAIT_NACK;
                end
                
                NEXT_SEQ: begin
                    // Move to next sequence
                    if (seq_id + 1 < total_pkts) begin
                        seq_id <= seq_id + 1;
                        state <= READ_RAM;
                    end
                    else begin
                        // All packets sent
                        state <= DONE;
                    end
                end
                
                DONE: begin
                    // Transmission complete
                    tx_busy <= 1'b0;
                    state <= IDLE;
                end
                
                default: begin
                    state <= IDLE;
                end
            endcase
        end
    end

endmodule
