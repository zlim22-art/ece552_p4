`default_nettype none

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

    prefetcher #(
        .RESET_ADDR(RESET_ADDR)
    ) prefetcher_inst (
        .clk(clk),
        .rst_n(rst_n),
        .redirect(redirect),
        .next_pc(next_pc),
        .pipe_ready(pipe_ready),
        .cache_busy(cache_busy),
        .cache_rdata(cache_rdata),
        .cache_addr(cache_addr),
        .cache_ren(cache_ren),
        .if_valid(if_valid),
        .if_pc(current_pc),
        .if_inst(if_inst)
    );

    assign pc_plus4 = current_pc + 32'd4;

endmodule

`default_nettype wire
