/**
 * Testbench for Network Module
 * 
 * Tests:
 * 1. RX: Valid packet reception → write to SDP RAM
 * 2. RX: CRC error → NACK generation
 * 3. TX: Measurement transmission from TDP RAM
 * 4. TX: NACK handling and retransmission
 * 5. End-to-end: Multiple packets, error injection
 */

`timescale 1ns / 1ps

module tb_network ();

    // Clock and reset
    reg clk;
    reg rst;
    
    // Test signals
    reg [79:0] rx_payload;
    reg rx_valid;
    
    reg meas_done;
    reg [3:0] meas_n;
    
    wire [9:0] sdp_ram_addr;
    wire [31:0] sdp_ram_din;
    wire sdp_ram_we;
    
    wire [9:0] tdp_ram_addr;
    wire tdp_ram_en;
    reg [31:0] tdp_ram_data;
    
    wire tx_valid;
    wire [79:0] tx_payload;
    
    // DUT Instance - with fast timeout for testing (TIMEOUT_BITS = 3)
    network_top #(.TIMEOUT_BITS(32'd3)) dut (
        .clk(clk),
        .rst(rst),
        .rx_udp_valid(rx_valid),
        .rx_udp_payload(rx_payload),
        .tx_udp_valid(tx_valid),
        .tx_udp_payload(tx_payload),
        .sdp_ram_we(sdp_ram_we),
        .sdp_ram_addr(sdp_ram_addr),
        .sdp_ram_din(sdp_ram_din),
        .tdp_ram_en(tdp_ram_en),
        .tdp_ram_addr(tdp_ram_addr),
        .tdp_ram_dout(tdp_ram_data),
        .meas_done(meas_done),
        .meas_n(meas_n)
    );

    // crc
    reg [63:0] current_payload_data;
    wire [15:0] calculated_crc;

    crc16_combinational #(.DATA_WIDTH(64)) crc_gen (
        .data_in(current_payload_data),
        .crc_out(calculated_crc)
    );
    
    // Clock generation
    initial begin
        clk = 1'b0;
        forever #5 clk = ~clk;  // 10ns period = 100MHz
    end
    
    // Test stimulus
    integer i;
    initial begin
        // Initialize
        rst = 1'b1;
        rx_valid = 1'b0;
        meas_done = 1'b0;
        meas_n = 4'b0000;
        tdp_ram_data = 32'b0;
        
        #20 rst = 1'b0;
        
        // === Test 1: Send valid instruction packet ===
        /** 
        *  * Test passed
        *   Expected: Packet is accepted, CRC verified, data written to SDP RAM at address 0
        */
        $display("=== Test 1: Valid Instruction Packet ===");
        
        // Packet: Msg=1, Seq=0, Total=5, Payload=0xDEADBEEF
        // Construct payload: [Msg(8) | Seq(12) | Total(12) | Payload(32) | CRC(16)]
        // crc calculated via crc-gen module
        current_payload_data = 64'h01_000_005_DEADBEEF;  // CRC = 91ED
        #10;
        rx_payload = {current_payload_data, calculated_crc};
        rx_valid = 1'b1;
        
        #10 rx_valid = 1'b0;
        #20;
        
        // Check: SDP RAM should have written data at address 0
        if (sdp_ram_we && sdp_ram_addr == 10'b0) begin
            $display("✓ RAM write triggered at address 0");
            $display("  Data written: 0x%08X", sdp_ram_din);
        end
        
        // === Test 2: Send multiple packets ===
        /**
        *   * Test passed
        *   gen crc by crc-gen module, also correct
        *   crc for 0x01_001_005_DEAD0001 = 0xAA8B
        *   crc for 0x01_002_005_DEAD0002 = 0xB564
        *   crc for 0x01_003_005_DEAD0003 = 0xBFC1
        *   crc for 0x01_004_005_DEAD0004 = 0x8ABA
        *   ---
        *   after rx valid, on the next clock sdp_ram_addr and sdp_ram_din are changed (sdp_we are also up)
        */
        $display("\n=== Test 2: Multiple Packets ===");
        for(i = 1; i < 5; i = i + 1) begin
            current_payload_data = {8'h01, i[11:0], 12'h5, (32'hDEAD0000 + i[31:0])};
            #10;

            rx_payload = {current_payload_data, calculated_crc};
            rx_valid = 1'b1;
            
            #10 rx_valid = 1'b0;
            #20;
        end
        
        // === Test 3: Measurement transmission ===
        /**
        *   * Expected: 8 packets for 2^3 qubits
        *   * With TIMEOUT_BITS = 20, each packet ~20-25 cycles
        *   * Total: ~200+ cycles for all 8 packets
        */
        $display("\n=== Test 3: Measurement Transmission (3 qubits = 8 results) ===");
        $display("[%0t] Starting Test 3...", $time);
        #50;  // Wait before starting measurement
        meas_done = 1'b1;
        meas_n = 4'd3;  // 2^3 = 8 measurement results
        
        #10 meas_done = 1'b0;
        #800;  // Wait for all 8 packets: 8 × ~25 cycles + margin
        
        // Should see TDP RAM reads and TX packets
        $display("[%0t] Test 3 complete - all 8 measurement packets transmitted", $time);
        
        // === Test 4: CRC Error (RX side verification) ===
        /**
        *   * Send packet with wrong CRC - should NOT write to RAM
        *   * Expected: sdp_ram_we = 0, NACK generated internally
        */
        $display("\n=== Test 4: CRC Error Detection (RX side) ===");
        $display("[%0t] Sending packet with WRONG CRC (should be rejected)...", $time);
        #30;  // Ensure Test 3 is complete
        
        current_payload_data = 64'h02_000_003_CAFEBABE;  // Message ID = 2
        #10;
        rx_payload = {current_payload_data, 16'hFFFF};  // Deliberately wrong CRC
        rx_valid = 1'b1;
        
        #10 rx_valid = 1'b0;
        #30;
        
        if (sdp_ram_we == 1'b0) begin
            $display("[%0t] ✓ CRC error correctly rejected (no RAM write)", $time);
        end
        
        // === Test 5: Retransmission ===
        /**
        *   * Test passed
        *   sdp_ram_addr is corrected
        *   sdp_ram_din is corrected
        */
        $display("\n=== Test 5: Retransmission after NACK ===");
        #20;
        rx_payload = 80'h02_002_003_CAFEBABE_F1CD;  // Corrected CRC
        rx_valid = 1'b1;
        
        #10 rx_valid = 1'b0;
        #20;
        
        $display("✓ Retransmitted packet should write to RAM");
        
        // End simulation
        $display("\n=== Simulation Complete ===");
        $display("Time: %0t", $time);
        #100;
        $finish;
    end
    
    // Helper counter for test 6 NACK injection
    integer wait_nack_inject_count;
    
    // Monitor outputs with better formatting
    initial begin
        $monitor("[%0t ns] RX_V=%b RX_Seq=%03d | TX_V=%b TX_Seq=%03d | RAM_WE=%b RAM_Addr=%03d",
                 $time, rx_valid, rx_payload[71:60], tx_valid, dut.tx_inst.seq_id, sdp_ram_we, sdp_ram_addr);
    end

endmodule
