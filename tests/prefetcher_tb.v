`timescale 1ns/1ps

module prefetcher_tb;
    reg clk = 1'b0;
    reg rst_n = 1'b0;
    reg redirect = 1'b0;
    reg [31:0] redirect_pc = 32'b0;
    reg slot_taken = 1'b0;
    reg [31:0] predicted_next_pc = 32'd4;
    reg cache_busy = 1'b0;
    wire [31:0] cache_addr;
    wire [31:0] cache_rdata;
    wire cache_ren;
    wire instruction_valid;
    wire [31:0] instruction_pc;
    wire [31:0] instruction_data;

    always #5 clk = ~clk;
    assign cache_rdata = cache_addr;

    prefetcher #(
        .RESET_ADDR(32'b0)
    ) dut (
        .clk(clk),
        .rst_n(rst_n),
        .redirect(redirect),
        .redirect_pc(redirect_pc),
        .slot_taken(slot_taken),
        .predicted_next_pc(predicted_next_pc),
        .cache_busy(cache_busy),
        .cache_rdata(cache_rdata),
        .cache_addr(cache_addr),
        .cache_ren(cache_ren),
        .instruction_valid(instruction_valid),
        .instruction_pc(instruction_pc),
        .instruction_data(instruction_data)
    );

    task tick;
        begin
            @(posedge clk);
            #1;
        end
    endtask

    task expect_pc;
        input [31:0] expected_pc;
        begin
            if (!instruction_valid || instruction_pc !== expected_pc ||
                instruction_data !== expected_pc) begin
                $display("Expected queued PC/data %h, got valid=%b pc=%h data=%h",
                         expected_pc, instruction_valid, instruction_pc,
                         instruction_data);
                $fatal(1);
            end
        end
    endtask

    initial begin
        tick();
        tick();
        rst_n = 1'b1;

        tick();
        tick();
        tick();
        tick();
        expect_pc(32'h0000_0000);
        if (cache_ren)
            $fatal(1, "Prefetch queue did not stop when full");

        slot_taken = 1'b1;
        predicted_next_pc = 32'h0000_0004;
        tick();
        slot_taken = 1'b0;
        expect_pc(32'h0000_0004);
        tick();
        expect_pc(32'h0000_0004);

        slot_taken = 1'b1;
        predicted_next_pc = 32'h0000_0040;
        tick();
        slot_taken = 1'b0;
        if (instruction_valid || !cache_ren || cache_addr !== 32'h0000_0040)
            $fatal(1, "Predicted-taken branch did not flush and redirect prefetch");
        tick();
        expect_pc(32'h0000_0040);

        redirect = 1'b1;
        redirect_pc = 32'h0000_0100;
        tick();
        redirect = 1'b0;
        cache_busy = 1'b1;
        tick();
        redirect = 1'b1;
        redirect_pc = 32'h0000_0200;
        tick();
        redirect = 1'b0;
        cache_busy = 1'b0;
        tick();
        if (cache_addr !== 32'h0000_0200 || !cache_ren)
            $fatal(1, "Discarded miss did not restart from redirected PC");
        tick();
        expect_pc(32'h0000_0200);

        $display("prefetcher_tb PASS");
        $finish;
    end
endmodule
