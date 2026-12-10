`default_nettype none

// Next-line instruction prefetcher.
//
// Keeps up to two instructions that the pipeline has not accepted yet and
// asks the instruction cache for the following word while those sit in the
// buffer. A cache hit is bypassed the same cycle when the buffer is empty,
// matching the old demand-fetch timing. On a miss the requested address is
// held until o_busy falls. A redirect drops the buffer and any in-flight line.
module prefetcher #(
    parameter RESET_ADDR = 32'h0000_0000
) (
    input  wire        clk,
    input  wire        rst_n,

    input  wire        redirect,
    input  wire [31:0] next_pc,
    // Pipeline can capture if_pc/if_inst this cycle (IF/ID not full, not flushing).
    input  wire        pipe_ready,

    input  wire        cache_busy,
    input  wire [31:0] cache_rdata,
    output wire [31:0] cache_addr,
    output wire        cache_ren,

    output wire        if_valid,
    output wire [31:0] if_pc,
    output wire [31:0] if_inst
);
    reg [1:0]  count;
    reg [31:0] req_pc;
    reg [31:0] restart_pc;
    reg        outstanding;
    reg [31:0] outstanding_pc;
    reg        discard;

    reg [31:0] q_pc0, q_pc1;
    reg [31:0] q_inst0, q_inst1;

    wire arrive_hit  = cache_ren && !cache_busy;
    wire arrive_miss = outstanding && !cache_busy && !discard;
    wire arrive      = arrive_hit || arrive_miss;
    wire [31:0] arrive_pc = outstanding ? outstanding_pc : req_pc;

    assign cache_ren  = rst_n && !redirect && !outstanding && (count != 2'd2);
    assign cache_addr = outstanding ? outstanding_pc : req_pc;

    assign if_valid = rst_n && !redirect && ((count != 2'd0) || arrive);
    assign if_pc    = (count != 2'd0) ? q_pc0 : arrive_pc;
    assign if_inst  = (count != 2'd0) ? q_inst0 : cache_rdata;

    wire take = pipe_ready && if_valid;

    always @(posedge clk) begin
        if (!rst_n) begin
            count           <= 2'd0;
            req_pc          <= RESET_ADDR;
            restart_pc      <= RESET_ADDR;
            outstanding     <= 1'b0;
            outstanding_pc  <= RESET_ADDR;
            discard         <= 1'b0;
            q_pc0           <= 32'b0;
            q_pc1           <= 32'b0;
            q_inst0         <= 32'b0;
            q_inst1         <= 32'b0;
        end else if (redirect) begin
            count      <= 2'd0;
            restart_pc <= next_pc;
            if (outstanding && cache_busy) begin
                discard <= 1'b1;
            end else begin
                outstanding <= 1'b0;
                discard     <= 1'b0;
                req_pc      <= next_pc;
            end
        end else begin
            if (cache_ren && cache_busy) begin
                outstanding    <= 1'b1;
                outstanding_pc <= req_pc;
            end else if (outstanding && !cache_busy) begin
                outstanding <= 1'b0;
                discard     <= 1'b0;
                if (!discard)
                    req_pc <= outstanding_pc + 32'd4;
                else
                    req_pc <= restart_pc;
            end else if (arrive_hit) begin
                req_pc <= req_pc + 32'd4;
            end

            if (take && arrive) begin
                if (count == 2'd1) begin
                    q_pc0   <= arrive_pc;
                    q_inst0 <= cache_rdata;
                end else if (count == 2'd2) begin
                    q_pc0   <= q_pc1;
                    q_inst0 <= q_inst1;
                    q_pc1   <= arrive_pc;
                    q_inst1 <= cache_rdata;
                end
            end else if (take && !arrive) begin
                if (count == 2'd1) begin
                    count <= 2'd0;
                end else if (count == 2'd2) begin
                    q_pc0   <= q_pc1;
                    q_inst0 <= q_inst1;
                    count   <= 2'd1;
                end
            end else if (!take && arrive && !discard) begin
                if (count == 2'd0) begin
                    q_pc0   <= arrive_pc;
                    q_inst0 <= cache_rdata;
                    count   <= 2'd1;
                end else if (count == 2'd1) begin
                    q_pc1   <= arrive_pc;
                    q_inst1 <= cache_rdata;
                    count   <= 2'd2;
                end
            end
        end
    end

endmodule

`default_nettype wire
