`timescale 1ns / 1ps

module uart_echo_top_tb;

    logic RsRx = 1;
    logic RsTx;
    logic clk = 0;
    logic [7:0] received;
    localparam CLKS_PER_BIT = 4;
    
    uart_echo_top #(.CLKS_PER_BIT(CLKS_PER_BIT)) dut (
        .RsRx(RsRx),
        .RsTx(RsTx),
        .clk(clk)
    );
    
    task send_byte(input [7:0] data);
    
        // Send start bit
        RsRx = 1'b0;
        repeat (CLKS_PER_BIT) @(posedge clk);
        
        // Send 8 data bits
        for (int i = 0; i < 8; i++) begin
            RsRx = data[i];
            repeat (CLKS_PER_BIT) @(posedge clk);
        end
        
        // Send stop bit
        RsRx = 1'b1;
        repeat (CLKS_PER_BIT) @(posedge clk);
    endtask
    
    task receive_byte(output [7:0] data);
    
        // Listen for start bit
        @(negedge RsTx)
        repeat (CLKS_PER_BIT / 2) @(posedge clk);
        assert (RsTx == 0);
        
        // Receive 8 data bits
        for (int i = 0; i < 8; i++) begin
            repeat (CLKS_PER_BIT) @(posedge clk);
            data[i] = RsTx;
        end
        
        // Receive stop bit
        repeat (CLKS_PER_BIT) @(posedge clk);
        assert (RsTx == 1);
    endtask
    
    // Initial simulation setup
    always #5 clk = ~clk;
    
    initial begin
    
        $display("Start of UART echo application simulation");
        
        $monitor("Time = %0d, Data Sent Through RX Line = %b", $time, RsRx);
        
        send_byte(8'hAA);
        
        receive_byte(received);
    
        $display("End of UART echo application simulation");   
    
    end
    
endmodule
