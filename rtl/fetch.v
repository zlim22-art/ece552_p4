`default_nettype none

module fetch #(
    parameter RESET_ADDR = 32'h0000_0000,
    parameter TABLE_BITS = 5
) (
    input  wire                      clk,
    input  wire                      rst_n,
    input  wire                      redirect,
    input  wire [31:0]               next_pc,
    input  wire                      pipe_ready,
    input  wire                      cache_busy,
    input  wire [31:0]               cache_rdata,
    input  wire                      resolve_valid,
    input  wire [TABLE_BITS-1:0]     resolve_index,
    input  wire                      resolve_taken,
    output wire [31:0]               current_pc,
    output wire [31:0]               pc_plus4,
    output wire                      if_valid,
    output wire [31:0]               if_inst,
    output wire [31:0]               cache_addr,
    output wire                      cache_ren,
    output wire [31:0]               predicted_next_pc,
    output wire [TABLE_BITS-1:0]     prediction_index
);
    wire [31:0]           candidate_pc;
    wire [31:0]           candidate_inst;
    wire                  candidate_valid;
    wire [31:0]           candidate_next_pc;
    wire [TABLE_BITS-1:0] candidate_index;
    wire                  prefetch_response_valid;
    wire [31:0]           prefetch_response_pc;
    wire [31:0]           prefetch_response_inst;
    wire [31:0]           prefetch_next_pc;
    wire [TABLE_BITS-1:0] prefetch_index;
    wire                  prefetch_indirect;
    wire                  take;

    assign take              = rst_n && pipe_ready && candidate_valid && !redirect;
    assign if_valid          = candidate_valid;
    assign current_pc        = candidate_pc;
    assign if_inst           = candidate_inst;
    assign pc_plus4          = candidate_pc + 32'd4;
    assign predicted_next_pc = candidate_next_pc;
    assign prediction_index  = candidate_index;

    prefetcher #(
        .RESET_ADDR(RESET_ADDR),
        .TABLE_BITS(TABLE_BITS)
    ) prefetcher_inst (
        .clk(clk),
        .rst_n(rst_n),
        .redirect(redirect),
        .redirect_pc(next_pc),
        .slot_taken(take),
        .prefetch_next_pc(prefetch_next_pc),
        .prefetch_index(prefetch_index),
        .prefetch_indirect(prefetch_indirect),
        .cache_busy(cache_busy),
        .cache_rdata(cache_rdata),
        .cache_addr(cache_addr),
        .cache_ren(cache_ren),
        .instruction_valid(candidate_valid),
        .instruction_pc(candidate_pc),
        .instruction_data(candidate_inst),
        .instruction_next_pc(candidate_next_pc),
        .instruction_index(candidate_index),
        .prefetch_response_valid(prefetch_response_valid),
        .prefetch_response_pc(prefetch_response_pc),
        .prefetch_response_inst(prefetch_response_inst)
    );

    branch_predictor #(
        .TABLE_BITS(TABLE_BITS)
    ) branch_predictor_inst (
        .i_clk(clk),
        .i_rst(!rst_n),
        .i_redirect(redirect),
        .i_fetch_valid(prefetch_response_valid),
        .i_fetch_pc(prefetch_response_pc),
        .i_fetch_inst(prefetch_response_inst),
        .o_pred_next_pc(prefetch_next_pc),
        .o_pred_index(prefetch_index),
        .o_pred_indirect(prefetch_indirect),
        .i_update_valid(resolve_valid),
        .i_update_index(resolve_index),
        .i_update_taken(resolve_taken)
    );
endmodule

`default_nettype wire