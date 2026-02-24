/**
 * CRC-16-CCITT Module
 * 
 * Polynomial: 0x1021
 * Initial Value: 0xFFFF
 * Final XOR: 0x0000
 * 
 * Implements CRC-16 for UDP packet integrity checking
 */

module crc16 (
    input clk,
    input rst,
    input data_valid,
    input [7:0] data_in,           // 8-bit data input
    output reg [15:0] crc_out,     // 16-bit CRC output
    output reg crc_done            // CRC calculation complete
);

    reg [15:0] crc;
    reg [4:0] bit_counter;
    reg [7:0] shift_data;
    reg computing;

    // CRC-16-CCITT polynomial calculation (serial)
    wire crc_in_bit = shift_data[7];
    wire feedback = crc_in_bit ^ crc[15];
    
    always @(posedge clk) begin
        if (rst) begin
            crc <= 16'hFFFF;
            bit_counter <= 5'b0;
            shift_data <= 8'b0;
            computing <= 1'b0;
            crc_done <= 1'b0;
            crc_out <= 16'b0;
        end
        else if (data_valid && !computing) begin
            // Start new byte processing
            shift_data <= data_in;
            bit_counter <= 5'b0;
            computing <= 1'b1;
            crc_done <= 1'b0;
        end
        else if (computing) begin
            // Process one bit
            if (feedback) begin
                crc <= {crc[14:0], 1'b0} ^ 16'h1021;
            end
            else begin
                crc <= {crc[14:0], 1'b0};
            end
            
            shift_data <= {shift_data[6:0], 1'b0};
            bit_counter <= bit_counter + 1;
            
            // 8 bits processed
            if (bit_counter == 5'd7) begin
                computing <= 1'b0;
                crc_out <= crc;
                crc_done <= 1'b1;
            end
        end
        else begin
            crc_done <= 1'b0;
        end
    end

endmodule

/**
 * CRC-16 Combinational Module
 * 
 * Faster version for calculating CRC of fixed-size data
 * Suitable for packet payload (10 bytes = 80 bits)
 */

module crc16_combinational #(parameter DATA_WIDTH = 80) (
    input [DATA_WIDTH-1:0] data_in,  // Data to calculate CRC on
    output [15:0] crc_out            // Calculated CRC
);

    // CRC calculation combinational logic for 80-bit data (10 bytes)
    // This uses a parallel CRC computation for speed
    
    genvar i;
    
    // For simplicity, we can create a lookup-based or bit-serial approach
    // Here's a practical parallel CRC-16-CCITT implementation
    
    function [15:0] crc16_calc;
        input [DATA_WIDTH-1:0] data;
        reg [15:0] c;
        integer i, j;
        begin
            c = 16'hFFFF;
            for (i = 0; i < DATA_WIDTH; i = i + 1) begin
                for (j = 0; j < 1; j = j + 1) begin
                    if ((c[15] ^ data[DATA_WIDTH-1-i]) == 1'b1) begin
                        c = (c << 1) ^ 16'h1021;
                    end
                    else begin
                        c = c << 1;
                    end
                    c = c & 16'hFFFF;
                end
            end
            crc16_calc = c;
        end
    endfunction

    assign crc_out = crc16_calc(data_in);

endmodule
