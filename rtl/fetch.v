`default_nettype none

module fetch #(
    parameter RESET_ADDR = 32'h0000_0000,
    parameter TABLE_BITS = 4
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
    wire [31:0] candidate_pc;
    wire [31:0] candidate_inst;
    wire candidate_valid;
    wire [31:0] candidate_next_pc;
    wire [TABLE_BITS-1:0] candidate_index;
    wire [31:0] prefetch_response_pc;
    wire [31:0] prefetch_response_inst;
    wire [31:0] prefetch_next_pc;
    wire [TABLE_BITS-1:0] prefetch_index;
    wire prefetch_indirect;
    wire take;
    wire candidate_ready;
    wire accept;

    reg slot_valid;
    reg [31:0] slot_pc;
    reg [31:0] slot_inst;
    reg [31:0] slot_next_pc;
    reg [TABLE_BITS-1:0] slot_index;

    assign take = rst_n && pipe_ready && slot_valid && !redirect;
    assign candidate_ready = rst_n && (!slot_valid || take) && !redirect;
    assign accept = candidate_valid && candidate_ready;

    assign if_valid = rst_n && slot_valid && !redirect;
    assign current_pc = slot_pc;
    assign if_inst = slot_inst;
    assign pc_plus4 = slot_pc + 32'd4;
    assign predicted_next_pc = slot_next_pc;
    assign prediction_index = slot_index;
    assign prefetch_indirect =
        prefetch_response_inst[6:0] == 7'b1100111;

    prefetcher #(
        .RESET_ADDR(RESET_ADDR)
    ) prefetcher_inst (
        .clk(clk),
        .rst_n(rst_n),
        .redirect(redirect),
        .redirect_pc(next_pc),
        .slot_taken(accept),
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
        .prefetch_response_pc(prefetch_response_pc),
        .prefetch_response_inst(prefetch_response_inst)
    );

    branch_predictor #(
        .TABLE_BITS(TABLE_BITS)
    ) branch_predictor_inst (
        .i_clk(clk),
        .i_rst(!rst_n),
        .i_fetch_pc(prefetch_response_pc),
        .i_fetch_inst(prefetch_response_inst),
        .o_pred_next_pc(prefetch_next_pc),
        .o_pred_index(prefetch_index),
        .i_update_valid(resolve_valid),
        .i_update_index(resolve_index),
        .i_update_taken(resolve_taken)
    );

    always @(posedge clk) begin
        if (!rst_n || redirect) begin
            slot_valid <= 1'b0;
            slot_pc <= 32'b0;
            slot_inst <= 32'b0;
            slot_next_pc <= 32'b0;
            slot_index <= {TABLE_BITS{1'b0}};
        end else if (accept) begin
            slot_valid <= 1'b1;
            slot_pc <= candidate_pc;
            slot_inst <= candidate_inst;
            slot_next_pc <= candidate_next_pc;
            slot_index <= candidate_index;
        end else if (take) begin
            slot_valid <= 1'b0;
        end
    end
endmodule

`default_nettype wire
