`timescale 1ns/1ps

module branch_predictor_tb;
    reg clk = 1'b0;
    reg rst = 1'b1;
    reg [31:0] fetch_pc = 32'h0000_000c;
    reg [31:0] fetch_inst = 32'h0000_0463;
    reg update_valid = 1'b0;
    reg [3:0] update_index = 4'd3;
    reg update_taken = 1'b0;
    wire [31:0] pred_next_pc;
    wire [3:0] pred_index;

    always #5 clk = ~clk;

    branch_predictor predictor (
        .i_clk(clk),
        .i_rst(rst),
        .i_fetch_pc(fetch_pc),
        .i_fetch_inst(fetch_inst),
        .o_pred_next_pc(pred_next_pc),
        .o_pred_index(pred_index),
        .i_update_valid(update_valid),
        .i_update_index(update_index),
        .i_update_taken(update_taken)
    );

    task check_next_pc;
        input [31:0] expected_pc;
        begin
            #1;
            if (pred_next_pc !== expected_pc) begin
                $display("Expected next PC %h, got %h", expected_pc, pred_next_pc);
                $fatal(1);
            end
        end
    endtask

    task update_counter;
        input outcome;
        begin
            @(negedge clk);
            update_valid = 1'b1;
            update_taken = outcome;
            @(posedge clk);
            #1;
            update_valid = 1'b0;
        end
    endtask

    initial begin
        repeat (2) @(posedge clk);
        #1 rst = 1'b0;

        if (pred_index !== 4'd3)
            $fatal(1, "PC index was not selected from the branch PC");
        check_next_pc(32'h0000_0010);

        update_counter(1'b1);
        check_next_pc(32'h0000_0014);
        update_counter(1'b1);
        check_next_pc(32'h0000_0014);
        update_counter(1'b0);
        check_next_pc(32'h0000_0014);
        update_counter(1'b0);
        check_next_pc(32'h0000_0010);
        update_counter(1'b0);
        check_next_pc(32'h0000_0010);
        update_counter(1'b1);
        check_next_pc(32'h0000_0010);

        fetch_pc = 32'h0000_0010;
        check_next_pc(32'h0000_0014);

        fetch_pc = 32'h0000_0020;
        fetch_inst = 32'h0080_006f;
        check_next_pc(32'h0000_0028);

        $display("branch_predictor_tb PASS");
        $finish;
    end
endmodule
