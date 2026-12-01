`timescale 1ns / 1ps

module matrix_accelerator_tb;

    logic clk = 0;
    logic [7:0] data_in;
    logic data_valid = 0;
    logic [7:0] data_out;
    logic tx_start;
    logic tx_ready = 1;
    localparam N = 8;

    // Real value is 10 x CLKS_PER_BIT in hardware
    localparam TX_BUSY_CLKS = 20;

    // Width of the accumulator and each output matrix element, in bits
    // Worst case magnitude: (-128) * (-128) * N; +1 inside $clog2 to hold that value itself, +1 for the sign bit (19 for N = 8)
    localparam ACCELERATOR_WIDTH = $clog2(128 * 128 * N + 1) + 1;
    
    // Bytes sent over UART per output element: ceil(ACCELERATOR_WIDTH / 8) (3 for N = 8)
    localparam BYTES_PER_ELEMENT = (ACCELERATOR_WIDTH + 7) / 8;

    // Total bytes the DUT sends for one output matrix (192 for N = 8)
    localparam EXPECTED_TX_BYTES = N * N * BYTES_PER_ELEMENT;

    // Timeout for the output wait: TX busy time for every byte, x3 margin to cover the N^3 compute cycles and handshake edges
    localparam EXPECTED_MAX_CLOCK_CYCLES = EXPECTED_TX_BYTES * TX_BUSY_CLKS * 3;

    // Seed for reproducibility
    localparam RANDOM_SEED = 12345;

    matrix_accelerator #(.N(N)) dut (
        .clk(clk),
        .data_in(data_in),
        .data_valid(data_valid),
        .data_out(data_out),
        .tx_start(tx_start),
        .tx_ready(tx_ready)
    );
    
    // Package imports
    import matrix_accelerator_pkg::*;

    // Testbench copies of A and B, and golden C computed from them (32-bit, independent of ACCELERATOR_WIDTH)
    logic signed [7:0] matrix_a [N][N];
    logic signed [7:0] matrix_b [N][N];
    logic signed [31:0] matrix_c [N][N];

    // Output matrix C as received over the TX interface, reassembled and sign-extended
    logic signed [31:0] received_output_matrix [N][N];

    // Queue to hold TX bytes received from the DUT
    logic [7:0] tx_bytes[$];
    
    // Clock generation: 10 ns period (100 MHz)
    always #5 clk = ~clk;

    // UART TX model: capture each byte and push to TX byte queue for value comparison
    always @ (posedge clk) begin
        if (tx_start && tx_ready) begin
            tx_bytes.push_back(data_out);
            tx_ready <= 0;

            // Hold TX ready low to simulate UART TX load
            repeat (TX_BUSY_CLKS) @(posedge clk);

            // Signal ready for DUT to send next TX byte
            tx_ready <= 1;
        end
    end
    
    // Task to fill matrices with random values using a seed for reproducibility
    task automatic fill_random(input int seed);
        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                matrix_a[i][j] = $random(seed);
                matrix_b[i][j] = $random(seed);
            end
        end
    endtask
    
    // Task to fill matrices with an identity matrix
    // A * I = A
    task automatic fill_identity();
        int counter = 0;

        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                matrix_a[i][j] = counter;
                counter = counter + 1;

                matrix_b[i][j] = (i == j);
            end
        end
    endtask
    
    // Task to fill matrices with constant values
    task automatic fill_constant(input logic signed [7:0] a_constant, input logic signed [7:0] b_constant);
        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                matrix_a[i][j] = a_constant;
                matrix_b[i][j] = b_constant;
            end
        end
    endtask

    // Drive one byte on the RX interface: data_valid high for exactly one clock
    // Driven on negedges so values are stable at the posedge the DUT samples on
    task automatic send_element(input logic signed [7:0] element);
        @ (negedge clk);
        data_valid = 1;
        data_in = element;
        @ (negedge clk);
        data_valid = 0;
    endtask
   
    // Load bytes into A and B matrices
    task automatic send_matrix_bytes();
        // Reset TX byte queue when sending new matrix values
        tx_bytes.delete();
       
        // Send matrix values
        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                send_element(matrix_a[i][j]);
            end
        end

        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                send_element(matrix_b[i][j]);
            end
        end
        
        assert (dut.matrix_a == matrix_a && dut.matrix_b == matrix_b)
            else $error("Matrix data mismatch");

        assert (dut.state == COMPUTING_MATRIX)
            else $error("Load did not complete, state = %s", dut.state.name());

        $display("Load complete: %0d bytes sent, DUT in COMPUTING_MATRIX", 2 * N * N);
    endtask

    // Compute golden output matrix C in simulation for comparison
    task automatic compute_golden_output_matrix();
        int accumulator = 0;

        // Compute Matrix C
        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                accumulator = 0;
                for (int k = 0; k < N; k++) begin
                    accumulator = accumulator + (matrix_a[i][k] * matrix_b[k][j]);
                end

                // Exit k loop iteration: assign matrix C element
                matrix_c[i][j] = accumulator;
            end
        end
    endtask

    // Verify output matrix results and compare to golden values computed from testbench side copies
    task automatic verify_output_matrix();
        int counter = 0;
        int error_count = 0;
        logic signed [BYTES_PER_ELEMENT * 8 - 1:0] rx_element;

        $display("Verifying output matrix...");

        // Loop until either tx bytes are present or terminate condition is reached
        while (tx_bytes.size() < EXPECTED_TX_BYTES && (counter < EXPECTED_MAX_CLOCK_CYCLES)) begin
            @ (posedge clk);
            counter = counter + 1;
        end

        // Check if there are sufficient bytes after the loop breaks
        if (tx_bytes.size() < EXPECTED_TX_BYTES) begin
            $error("Timed out waiting for output matrix: received %0d of %0d bytes", tx_bytes.size(), EXPECTED_TX_BYTES);
            return;
        end

        // Assemble DUT output matrix and compare to golden output matrix C
        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                // Assemble rx element from tx bytes, LSB first
                for (int byte_index = 0; byte_index < BYTES_PER_ELEMENT; byte_index++) begin
                    rx_element[byte_index*8 +: 8] = tx_bytes.pop_front();
                end

                // Padding check: bits above the sign bit must all match it (all 0s or all 1s)
                assert (rx_element[BYTES_PER_ELEMENT*8-1 : ACCELERATOR_WIDTH-1] == '0 ||
                        rx_element[BYTES_PER_ELEMENT*8-1 : ACCELERATOR_WIDTH-1] == '1)
                    else begin
                        $error("Bad sign extension at [%0d][%0d]: raw element = %h", i, j, rx_element);
                        error_count = error_count + 1;
                    end

                // Convert rx element to signed 32-bit integer
                received_output_matrix[i][j] = $signed(rx_element);

                assert (received_output_matrix[i][j] == matrix_c[i][j])
                    else begin
                        $error("Output matrix mismatch at [%0d][%0d]: received %0d, expected %0d", i, j, received_output_matrix[i][j], matrix_c[i][j]);
                        error_count = error_count + 1;
                    end
            end
        end

        if (error_count > 0) begin
            $error("Test failed with %0d errors", error_count);
        end else begin
            $display("Test passed: all %0d output elements matched", N * N);
        end
    endtask
    
    initial begin
        $display("Start of matrix accelerator module simulation");

        // Test: all -128 (worst-case positive magnitude)
        $display("Test: constant A = -128, B = -128");
        fill_constant(-128, -128);
        compute_golden_output_matrix();
        send_matrix_bytes();
        verify_output_matrix();

        // Test: A = -128, B = 127 (worst-case negative magnitude)
        $display("Test: constant A = -128, B = 127");
        fill_constant(-128, 127);
        compute_golden_output_matrix();
        send_matrix_bytes();
        verify_output_matrix();

        // Test: Identity matrix
        $display("Test: Identity matrix");
        fill_identity();
        compute_golden_output_matrix();
        send_matrix_bytes();
        verify_output_matrix();

        // Test: Random matrix with seed for reproducibility
        $display("Test: Random matrix with seed %0d", RANDOM_SEED);
        fill_random(RANDOM_SEED);
        compute_golden_output_matrix();
        send_matrix_bytes();
        verify_output_matrix();

        $display("End of matrix accelerator module simulation");
        $finish;
    end
    
endmodule
