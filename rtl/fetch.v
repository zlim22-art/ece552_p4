module fetch #(
    parameter RESET_ADDR = 32'h0000_0000
) (
    input wire clk,
    input wire rst_n,
    input wire stall,
    input wire redirect,
    input wire [31:0] next_pc,
    input wire resolve_valid,
    input wire resolve_conditional,
    input wire resolve_taken,
    input wire [31:0] resolve_pc,
    input wire [31:0] resolve_target,
    input wire [4:0] resolve_prediction_index,
    output wire [31:0] current_pc,
    output wire [31:0] pc_plus4,
    output wire [31:0] predicted_next_pc,
    output wire [4:0] prediction_index
);

    reg [1:0] local_history [0:7];
    reg [1:0] pattern_table [0:31];
    reg [26:0] btb_tag [0:7];
    reg [31:0] btb_target [0:7];
    reg [7:0] btb_valid;
    reg [7:0] btb_unconditional;

    wire [2:0] fetch_index;
    wire btb_hit;
    wire prediction_taken;
    wire pc_update;
    wire [31:0] pc_update_target;

    assign fetch_index = current_pc[4:2];
    assign prediction_index = {fetch_index, local_history[fetch_index]};
    assign btb_hit = btb_valid[fetch_index] &&
                     (btb_tag[fetch_index] == current_pc[31:5]);
    assign prediction_taken = btb_hit &&
                              (btb_unconditional[fetch_index] ||
                               pattern_table[prediction_index][1]);
    assign predicted_next_pc = prediction_taken ?
                               btb_target[fetch_index] :
                               pc_plus4;

    assign pc_update = redirect || !stall;
    assign pc_update_target = redirect ? next_pc : predicted_next_pc;

    pc #(
        .RESET_ADDR(RESET_ADDR)
    ) pc_inst (
        .clk(clk),
        .rst_n(rst_n),
        .stall(stall),
        .redirect(pc_update),
        .next_pc(pc_update_target),
        .current_pc(current_pc)
    );

    assign pc_plus4 = current_pc + 32'd4;

    always @(posedge clk) begin
        if (!rst_n) begin
            local_history[0] <= 2'b00;
            local_history[1] <= 2'b00;
            local_history[2] <= 2'b00;
            local_history[3] <= 2'b00;
            local_history[4] <= 2'b00;
            local_history[5] <= 2'b00;
            local_history[6] <= 2'b00;
            local_history[7] <= 2'b00;

            pattern_table[0] <= 2'b01;
            pattern_table[1] <= 2'b01;
            pattern_table[2] <= 2'b01;
            pattern_table[3] <= 2'b01;
            pattern_table[4] <= 2'b01;
            pattern_table[5] <= 2'b01;
            pattern_table[6] <= 2'b01;
            pattern_table[7] <= 2'b01;
            pattern_table[8] <= 2'b01;
            pattern_table[9] <= 2'b01;
            pattern_table[10] <= 2'b01;
            pattern_table[11] <= 2'b01;
            pattern_table[12] <= 2'b01;
            pattern_table[13] <= 2'b01;
            pattern_table[14] <= 2'b01;
            pattern_table[15] <= 2'b01;
            pattern_table[16] <= 2'b01;
            pattern_table[17] <= 2'b01;
            pattern_table[18] <= 2'b01;
            pattern_table[19] <= 2'b01;
            pattern_table[20] <= 2'b01;
            pattern_table[21] <= 2'b01;
            pattern_table[22] <= 2'b01;
            pattern_table[23] <= 2'b01;
            pattern_table[24] <= 2'b01;
            pattern_table[25] <= 2'b01;
            pattern_table[26] <= 2'b01;
            pattern_table[27] <= 2'b01;
            pattern_table[28] <= 2'b01;
            pattern_table[29] <= 2'b01;
            pattern_table[30] <= 2'b01;
            pattern_table[31] <= 2'b01;

            btb_valid <= 8'b0;
            btb_unconditional <= 8'b0;
        end else if (resolve_valid) begin
            btb_tag[resolve_pc[4:2]] <= resolve_pc[31:5];
            btb_target[resolve_pc[4:2]] <= resolve_target;
            btb_valid[resolve_pc[4:2]] <= 1'b1;
            btb_unconditional[resolve_pc[4:2]] <= !resolve_conditional;

            if (resolve_conditional) begin
                local_history[resolve_pc[4:2]] <= {
                    local_history[resolve_pc[4:2]][0],
                    resolve_taken
                };

                case (pattern_table[resolve_prediction_index])
                    2'b00: begin
                        if (resolve_taken)
                            pattern_table[resolve_prediction_index] <= 2'b01;
                    end
                    2'b01: begin
                        pattern_table[resolve_prediction_index] <=
                            resolve_taken ? 2'b10 : 2'b00;
                    end
                    2'b10: begin
                        pattern_table[resolve_prediction_index] <=
                            resolve_taken ? 2'b11 : 2'b01;
                    end
                    2'b11: begin
                        if (!resolve_taken)
                            pattern_table[resolve_prediction_index] <= 2'b10;
                    end
                    default: begin
                        pattern_table[resolve_prediction_index] <= 2'b01;
                    end
                endcase
            end
        end
    end

endmodule
