/**
 * Network Top-Level Module
 * 
 * Integrates RX and TX modules with reliability mechanisms
 * Handles UDP packet reception/transmission for quantum instruction/measurement
 * 
 * Architecture:
 *   UDP RX → RX Module → SDP RAM (Instructions)
 *   TDP RAM (Measurements) → TX Module → UDP TX
 *   
 *   Reliability:
 *   - NACK signals pass between TX/RX for error recovery
 */

module network_top (
    input clk,
    input rst,
    
    // === UDP Interface ===
    // RX: Incoming instruction packets from network
    input rx_udp_valid,
    input [79:0] rx_udp_payload,
    
    // TX: Outgoing measurement packets to network
    output tx_udp_valid,
    output [79:0] tx_udp_payload,
    
    // === SDP RAM Interface (Instruction Buffer) ===
    output sdp_ram_we,
    output [9:0] sdp_ram_addr,
    output [31:0] sdp_ram_din,
    
    // === TDP RAM Interface (Measurement Buffer) ===
    output tdp_ram_en,
    output [9:0] tdp_ram_addr,
    input [31:0] tdp_ram_dout,
    
    // === Measurement Control ===
    input meas_done,                // Measurement complete from QPU
    input [3:0] meas_n,             // Number of qubits measured
    
    // === Status Outputs ===
    output rx_busy,
    output tx_busy,
    output [7:0] last_rx_msg_id,
    output [11:0] last_rx_seq_id,
    output [7:0] current_tx_msg_id,
    output [11:0] current_tx_seq_id,
    output [11:0] tx_total_packets
);

    // Timeout parameter for TX module (can be overridden at instantiation)
    parameter TIMEOUT_BITS = 32'd24;

    // Internal NACK signals for error recovery
    wire rx_nack_valid;
    wire [7:0] rx_nack_msg_id;
    wire [11:0] rx_nack_seq_id;

    // === RX Module Instance ===
    rx_module rx_inst (
        .clk(clk),
        .rst(rst),
        .udp_data_valid(rx_udp_valid),
        .udp_payload(rx_udp_payload),
        .ram_we(sdp_ram_we),
        .ram_addr(sdp_ram_addr),
        .ram_din(sdp_ram_din),
        .nack_valid(rx_nack_valid),
        .nack_msg_id(rx_nack_msg_id),
        .nack_seq_id(rx_nack_seq_id),
        .rx_busy(rx_busy),
        .last_msg_id(last_rx_msg_id),
        .last_seq_id(last_rx_seq_id)
    );

    // === TX Module Instance ===
    tx_module #(.TIMEOUT_BITS(TIMEOUT_BITS)) tx_inst (
        .clk(clk),
        .rst(rst),
        .meas_done(meas_done),
        .meas_n(meas_n),
        .nack_valid(rx_nack_valid),
        .nack_msg_id(rx_nack_msg_id),
        .nack_seq_id(rx_nack_seq_id),
        .tdp_ram_en(tdp_ram_en),
        .tdp_ram_addr(tdp_ram_addr),
        .tdp_ram_dout(tdp_ram_dout),
        .udp_payload_valid(tx_udp_valid),
        .udp_payload(tx_udp_payload),
        .tx_busy(tx_busy),
        .current_msg_id(current_tx_msg_id),
        .current_seq_id(current_tx_seq_id),
        .total_packets(tx_total_packets)
    );

endmodule
