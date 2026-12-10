`timescale 1ns/1ps

module prefetcher_tb;
    reg clk = 1'b0;
    reg rst_n = 1'b0;
    reg redirect = 1'b0;
    reg [31:0] redirect_pc = 32'b0;
    reg slot_taken = 1'b0;
    reg cache_busy = 1'b0;
    reg stop_on_indirect = 1'b0;
    wire [31:0] cache_addr;
    wire [31:0] cache_rdata;
    wire [31:0] predicted_next_pc;
    wire [3:0] prediction_index;
    wire cache_ren;
    wire instruction_valid;
    wire [31:0] instruction_pc;
    wire [31:0] instruction_data;
    wire [31:0] instruction_next_pc;
    wire [3:0] instruction_index;
    localparam TABLE_BITS = 4;

    always #5 clk = ~clk;
    assign cache_rdata = cache_addr;
    assign predicted_next_pc = (cache_addr == 32'd4) ?
                               32'h0000_0040 : cache_addr + 32'd4;
    assign prediction_index = cache_addr[5:2];

    prefetcher #(
        .RESET_ADDR(32'b0),
        .TABLE_BITS(TABLE_BITS)
    ) dut (
        .clk(clk),
        .rst_n(rst_n),
        .redirect(redirect),
        .redirect_pc(redirect_pc),
        .slot_taken(slot_taken),
        .prefetch_next_pc(predicted_next_pc),
        .prefetch_index(prediction_index),
        .prefetch_indirect(stop_on_indirect &&
                           (cache_addr == 32'h0000_0044)),
        .cache_busy(cache_busy),
        .cache_rdata(cache_rdata),
        .cache_addr(cache_addr),
        .cache_ren(cache_ren),
        .instruction_valid(instruction_valid),
        .instruction_pc(instruction_pc),
        .instruction_data(instruction_data),
        .instruction_next_pc(instruction_next_pc),
        .instruction_index(instruction_index)
    );

    task tick;
        begin
            @(posedge clk);
            #1;
        end
    endtask

    task pop_instruction;
        begin
            slot_taken = 1'b1;
            tick();
            slot_taken = 1'b0;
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

        pop_instruction();
        expect_pc(32'h0000_0004);
        if (!cache_ren || cache_addr !== 32'h0000_0048)
            $fatal(1, "Prefetcher did not run ahead along the predicted path");

        tick();
        expect_pc(32'h0000_0004);
        pop_instruction();
        expect_pc(32'h0000_0040);
        if (instruction_next_pc !== 32'h0000_0044)
            $fatal(1, "Predicted target metadata was not saved with its instruction");
        if (instruction_index !== 4'd0)
            $fatal(1, "Prediction index was not saved with its instruction");

        pop_instruction();
        expect_pc(32'h0000_0044);

        redirect = 1'b1;
        redirect_pc = 32'h0000_0040;
        stop_on_indirect = 1'b1;
        tick();
        redirect = 1'b0;
        tick();
        tick();
        expect_pc(32'h0000_0040);
        pop_instruction();
        expect_pc(32'h0000_0044);
        if (cache_ren)
            $fatal(1, "Prefetcher did not pause after an indirect branch");

        redirect = 1'b1;
        redirect_pc = 32'h0000_0100;
        tick();
        redirect = 1'b0;
        #1;
        if (!cache_ren || cache_addr !== 32'h0000_0100) begin
            $display("After redirect: ren=%b addr=%h count=%d outstanding=%b discard=%b indirect=%b",
                     cache_ren, cache_addr, dut.queue_count, dut.outstanding,
                     dut.discard, dut.indirect_wait);
            $fatal(1, "Redirect did not restart prefetch at the resolved PC");
        end

        cache_busy = 1'b1;
        tick();
        if (cache_ren)
            $fatal(1, "Outstanding cache miss was reissued");
        redirect = 1'b1;
        redirect_pc = 32'h0000_0200;
        tick();
        redirect = 1'b0;
        cache_busy = 1'b0;
        tick();
        if (!cache_ren || cache_addr !== 32'h0000_0200)
            $fatal(1, "Discarded miss did not restart from redirected PC");
        tick();
        expect_pc(32'h0000_0200);

        $display("prefetcher_tb PASS");
        $finish;
    end
endmodule
