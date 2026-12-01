`timescale 1ns / 1ps

// FSM - Matrix Accelerator:
// 1 - Populate matrix A (row-major order) - first N*N bytes from UART RX (64 for N = 8)
// 2 - Populate matrix B (row-major order) - next N*N bytes from UART RX (64 for N = 8)
// 3 - Compute matrix C - N*N parallel MACs (one DSP each), one k step per clock, N cycles total
// 4 - Send matrix C out to UART TX - N*N*BYTES_PER_ELEMENT bytes, LSB first per element (192 for N = 8)
// 5 - Return to RECEIVING_DATA

// i - Which row/line - changing it moves up or down
// j - Which column -  how far along the line - changing it moves left or right

module matrix_accelerator #(
    parameter N = 8
)(
    input logic clk,
    input logic [7:0] data_in,
    input logic data_valid,
    output logic [7:0] data_out = 0,
    output logic tx_start = 0,
    input logic tx_ready
    );

    // Width of the accumulator and each output matrix element, in bits
    // Worst case magnitude: (-128) * (-128) * N; +1 inside $clog2 to hold that value itself, +1 for the sign bit (19 for N = 8)
    localparam ACCELERATOR_WIDTH = $clog2(128 * 128 * N + 1) + 1;
    
    // Bytes sent over UART per output element: ceil(ACCELERATOR_WIDTH / 8) (3 for N = 8)
    localparam BYTES_PER_ELEMENT = (ACCELERATOR_WIDTH + 7) / 8;
    
    // Package imports
    import matrix_accelerator_pkg::*;
    
    // Internal module declarations

    // i, j, k matrix location counters
    logic [$clog2(N)-1:0] i = 0;
    logic [$clog2(N)-1:0] j = 0;
    logic [$clog2(N)-1:0] k = 0;
    
    // Which byte of the current output element is being sent over UART TX (0 to BYTES_PER_ELEMENT - 1)
    // N = 8 (19-bit element, 3 bytes): 0 = [7:0], 1 = [15:8], 2 = [23:16] (bits 23:19 are sign extension)
    logic [$clog2(BYTES_PER_ELEMENT)-1:0] byte_index = 0;
    logic [7:0] tx_byte;
    
    // Matrix A
    logic signed [7:0] matrix_a [N][N];
    
    // Matrix B
    logic signed [7:0] matrix_b [N][N];
    
    // Output matrix C
    logic signed [ACCELERATOR_WIDTH-1:0] matrix_c [N][N];

    // State
    state_t state = RECEIVING_DATA;
    matrix_selection_t matrix_select = MATRIX_A;

    // One product per DSP Slice: product[row][column] = A[row][k] * B[k][column] for the current k
    (* use_dsp = "yes" *) logic signed [15:0] product [N][N];

    // Create a single signal that contains the entire output matrix element
    logic signed [BYTES_PER_ELEMENT*8-1:0] tx_element;

    // Copy the MSB of the output matrix and pad into the rest of the signal bits
    always_comb begin
        tx_element = {{(BYTES_PER_ELEMENT*8-ACCELERATOR_WIDTH){matrix_c[i][j][ACCELERATOR_WIDTH-1]}}, matrix_c[i][j]};
    end

    // Select bit index of the sign extended element
    always_comb begin
        tx_byte = tx_element[byte_index*8+:8];
    end

    // Compute every DSP Slice's product in parallel
    // Each row of DSP Slices shares A[row][k] and each column shares B[k][column], so only k selects operands
    always_comb begin
        for (int row = 0; row < N; row++) begin
            for (int column = 0; column < N; column++) begin
                product[row][column] = matrix_a[row][k] * matrix_b[k][column];
            end
        end
    end
    
    always_ff @ (posedge clk) begin
    
        if (tx_start) begin
            tx_start <= 0;
        end
        
        if (state == RECEIVING_DATA && data_valid) begin
            // Listen for N * N * 2 bytes to populate matrices A and B
            if (i == N-1 && j == N-1) begin
                i <= 0;
                j <= 0;
            
                if (matrix_select == MATRIX_A) begin
                    matrix_a[i][j] <= data_in;
                    matrix_select <= MATRIX_B;
                end
                
                else begin
                    matrix_b[i][j] <= data_in;
                    matrix_select <= MATRIX_A;
                    state <= COMPUTING_MATRIX;
                end
            end
            
            else if (i < N-1 && j == N-1) begin
                 i <= i + 1;
                 j <= 0;
                 
                if (matrix_select == MATRIX_A) begin
                    matrix_a[i][j] <= data_in;
                end
                
                else begin
                    matrix_b[i][j] <= data_in;
                end
            end
            
            else begin
                j <= j + 1;
                
                if (matrix_select == MATRIX_A) begin
                    matrix_a[i][j] <= data_in;
                end
                
                else begin
                    matrix_b[i][j] <= data_in;
                end
            end
        end
    
        else if (state == COMPUTING_MATRIX) begin
            // All N*N PEs accumulate in parallel
            for (int row = 0; row < N; row++) begin
                for (int column = 0; column < N; column++) begin
                    // k == 0 starts a fresh sum (adds 0 instead of the old value), discarding C from the previous transaction
                    matrix_c[row][column] <= (k == 0 ? $signed({ACCELERATOR_WIDTH{1'b0}}) : matrix_c[row][column]) + product[row][column];
                end
            end

            if (k == N-1) begin
                k <= 0;
                state <= TRANSMITTING_MATRIX;
            end

            else begin
                k <= k + 1;
            end
        end

        else if (state == TRANSMITTING_MATRIX) begin
            // Send matrix C via UART TX in row-major order
            // Don't modify i and j until all bytes for an output element are sent out
            if (i == N-1 && j == N-1 && tx_ready && !tx_start) begin
                data_out <= tx_byte;
                tx_start <= 1;
                
                if (byte_index == BYTES_PER_ELEMENT-1) begin
                    byte_index <= 0;
                    i <= 0;
                    j <= 0;
                    state <= RECEIVING_DATA;
                end
                
                else begin
                    byte_index <= byte_index + 1;
                end
            end
            
            else if (i < N-1 && j == N-1 && tx_ready && !tx_start) begin
                data_out <= tx_byte;
                tx_start <= 1;
                
                if (byte_index == BYTES_PER_ELEMENT-1) begin
                    byte_index <= 0;
                    i <= i + 1;
                    j <= 0;
                end
                
                else begin
                    byte_index <= byte_index + 1;
                end
            end
            
            else begin
                if (tx_ready && !tx_start) begin
                    data_out <= tx_byte;
                    tx_start <= 1;
                    
                    if (byte_index == BYTES_PER_ELEMENT-1) begin
                        byte_index <= 0;
                        j <= j + 1;
                    end
                
                    else begin
                        byte_index <= byte_index + 1;
                    end
                end
            end
        end
   end
endmodule