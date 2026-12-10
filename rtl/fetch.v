`default_nettype none

// Latches one 2-instruction group from the prefetcher and issues it to the
// pipeline one instruction per cycle. A stall holds the read index. A
// redirect drops the group. The prefetcher fills the next pair while this
// one is being issued.
module fetch #(
    parameter RESET_ADDR = 32'h0000_0000
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        redirect,
    input  wire [31:0] next_pc,
    input  wire        pipe_ready,
    input  wire        cache_busy,
    input  wire [31:0] cache_rdata,
    output wire [31:0] current_pc,
    output wire [31:0] pc_plus4,
    output wire        if_valid,
    output wire [31:0] if_inst,
    output wire [31:0] cache_addr,
    output wire        cache_ren
);
    wire        group_valid;
    wire        group_taken;
    wire [31:0] grp_pc0, grp_pc1;
    wire [31:0] grp_inst0, grp_inst1;

    reg        hold;
    reg        rd;
    reg [31:0] pc0, pc1;
    reg [31:0] inst0, inst1;

    wire take      = rst_n && pipe_ready && hold && !redirect;
    wire accept    = rst_n && !hold && group_valid && !redirect;
    wire swap_last = take && rd && group_valid;

    assign group_taken = accept || swap_last;
    assign if_valid    = rst_n && hold && !redirect;
    assign current_pc  = rd ? pc1 : pc0;
    assign if_inst     = rd ? inst1 : inst0;
    assign pc_plus4    = current_pc + 32'd4;

    prefetcher #(
        .RESET_ADDR(RESET_ADDR)
    ) prefetcher_inst (
        .clk(clk),
        .rst_n(rst_n),
        .redirect(redirect),
        .next_pc(next_pc),
        .group_taken(group_taken),
        .cache_busy(cache_busy),
        .cache_rdata(cache_rdata),
        .cache_addr(cache_addr),
        .cache_ren(cache_ren),
        .group_valid(group_valid),
        .grp_pc0(grp_pc0),
        .grp_pc1(grp_pc1),
        .grp_inst0(grp_inst0),
        .grp_inst1(grp_inst1)
    );

    always @(posedge clk) begin
        if (!rst_n || redirect) begin
            hold  <= 1'b0;
            rd    <= 1'b0;
            pc0   <= 32'b0;
            pc1   <= 32'b0;
            inst0 <= 32'b0;
            inst1 <= 32'b0;
        end else if (accept || swap_last) begin
            hold  <= 1'b1;
            rd    <= 1'b0;
            pc0   <= grp_pc0;
            pc1   <= grp_pc1;
            inst0 <= grp_inst0;
            inst1 <= grp_inst1;
        end else if (take) begin
            if (rd)
                hold <= 1'b0;
            else
                rd <= 1'b1;
        end
    end

endmodule

`default_nettype wire
