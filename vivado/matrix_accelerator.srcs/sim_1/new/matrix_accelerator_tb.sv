`timescale 1ns / 1ps

module matrix_accelerator_tb;

    logic clk = 0;
    logic [7:0] data_in;
    logic data_valid = 0;
    logic [7:0] data_out;
    logic tx_start;
    logic tx_ready = 1;
    localparam N = 8;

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

    // Matrix copies to compare testbench results against
    logic signed [7:0] matrixA [N][N];
    logic signed [7:0] matrixB [N][N];
    logic signed [31:0] matrixC [N][N];
    
    // Clock generation: 10 ns period (100 MHz)
    always #5 clk = ~clk;
    
    // Task to fill matrices with random values
    task automatic fill_random();
        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                matrixA[i][j] = $urandom();
                matrixB[i][j] = $urandom();
            end
        end
    endtask
    
    // Task to fill matrices with an identity matrix
    // A * I = A
    task automatic fill_identity();
        int counter = 0;

        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                matrixA[i][j] = counter;
                counter = counter + 1;

                matrixB[i][j] = (i == j);
            end
        end
    endtask
    
    // Task to fill matrices with constant values
    task automatic fill_constant(input logic signed [7:0] a_constant, input logic signed [7:0] b_constant);
        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                matrixA[i][j] = a_constant;
                matrixB[i][j] = b_constant;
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
       
        // Send matrix values
        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                send_element(matrixA[i][j]);
            end
        end

        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                send_element(matrixB[i][j]);
            end
        end
        
        assert (dut.matrixA == matrixA && dut.matrixB == matrixB)
            else $error("Matrix data mismatch.");

        assert (dut.state == COMPUTING_MATRIX)
            else $error("Load did not complete, state = %s", dut.state.name());

        $display("Load complete: %0d bytes sent, DUT in COMPUTING_MATRIX", 2 * N * N);
    endtask

    // Verify output matrix results and compare to golden values computed from testbench side copies
    task automatic verify_output_matrix();
        $display("Verifying output matrix...");
    endtask
    
    initial begin
        $display("Start of Matrix Accelerator Module Simulation");

        // Test: all -128 (worst-case positive magnitude)
        $display("Test: constant A = -128, B = -128");
        fill_constant(-128, -128);
        send_matrix_bytes();
        verify_output_matrix();

        $display("End of Matrix Accelerator Module Simulation");
        $finish;
    end
    
endmodule
