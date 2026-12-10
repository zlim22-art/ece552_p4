`default_nettype none

module branch_predictor #(
    parameter TABLE_BITS = 4
) (
    input  wire                  i_clk,
    input  wire                  i_rst,
    input  wire [31:0]           i_fetch_pc,
    input  wire [31:0]           i_fetch_inst,
    output wire [31:0]           o_pred_next_pc,
    output wire [TABLE_BITS-1:0] o_pred_index,
    input  wire                  i_update_valid,
    input  wire [TABLE_BITS-1:0] i_update_index,
    input  wire                  i_update_taken
);
    localparam TABLE_ENTRIES = 1 << TABLE_BITS;

    reg [TABLE_ENTRIES * 2 - 1:0] branch_table;

    wire [TABLE_BITS-1:0] fetch_index = i_fetch_pc[TABLE_BITS+1:2];
    wire [1:0] fetch_state = branch_table[{fetch_index, 1'b0} +: 2];
    wire [1:0] update_state = branch_table[{i_update_index, 1'b0} +: 2];
    wire is_branch = (i_fetch_inst[6:0] == 7'b1100011);
    wire is_jal = (i_fetch_inst[6:0] == 7'b1101111);
    // States 00/01 predict not taken; 10/11 predict taken.
    wire predict_taken = is_branch && fetch_state[1];

    wire [31:0] branch_immediate =
        {{19{i_fetch_inst[31]}}, i_fetch_inst[31], i_fetch_inst[7],
         i_fetch_inst[30:25], i_fetch_inst[11:8], 1'b0};
    wire [31:0] jal_immediate =
        {{11{i_fetch_inst[31]}}, i_fetch_inst[31], i_fetch_inst[19:12],
         i_fetch_inst[20], i_fetch_inst[30:21], 1'b0};

    assign o_pred_index = fetch_index;
    assign o_pred_next_pc = predict_taken ?
                            (i_fetch_pc + branch_immediate) :
                            is_jal ? (i_fetch_pc + jal_immediate) :
                            (i_fetch_pc + 32'd4);

    always @(posedge i_clk) begin
        if (i_rst) begin
            branch_table <= {TABLE_ENTRIES{2'b01}};
        end else if (i_update_valid) begin
            case (update_state)
                2'b00: begin
                    if (i_update_taken)
                        branch_table[{i_update_index, 1'b0} +: 2] <= 2'b01;
                end
                2'b01: begin
                    branch_table[{i_update_index, 1'b0} +: 2] <=
                        i_update_taken ? 2'b10 : 2'b00;
                end
                2'b10: begin
                    branch_table[{i_update_index, 1'b0} +: 2] <=
                        i_update_taken ? 2'b11 : 2'b01;
                end
                2'b11: begin
                    if (!i_update_taken)
                        branch_table[{i_update_index, 1'b0} +: 2] <= 2'b10;
                end
                default: begin
                    branch_table[{i_update_index, 1'b0} +: 2] <= 2'b01;
                end
            endcase
        end
    end
endmodule

`default_nettype wire
