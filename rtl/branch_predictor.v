`default_nettype none

module branch_predictor #(
    parameter TABLE_BITS = 5
) (
    input  wire                  i_clk,
    input  wire                  i_rst,
    input  wire                  i_redirect,
    input  wire                  i_fetch_valid,
    input  wire [31:0]           i_fetch_pc,
    input  wire [31:0]           i_fetch_inst,
    output wire [31:0]           o_pred_next_pc,
    output wire [TABLE_BITS-1:0] o_pred_index,
    output wire                  o_pred_indirect,
    input  wire                  i_update_valid,
    input  wire [TABLE_BITS-1:0] i_update_index,
    input  wire                  i_update_taken
);
    localparam TABLE_ENTRIES = 1 << TABLE_BITS;
    localparam RAS_DEPTH = 4;

    reg [(TABLE_ENTRIES + TABLE_ENTRIES - 1):0] branch_table;
    //global history register
    reg [TABLE_BITS-1:0] ghr;

    //return address stack
    reg [31:0] ras [0:RAS_DEPTH-1];
    reg        ras_tos;
    reg [1:0]  ras_count;

    wire [TABLE_BITS-1:0] fetch_index  = i_fetch_pc[TABLE_BITS+1:2] ^ ghr;
    wire [TABLE_BITS:0] fetch_low_bit_index = {fetch_index, 1'b0};
    wire [TABLE_BITS:0] fetch_high_bit_index = {fetch_index, 1'b1};
    wire [TABLE_BITS:0] update_low_bit_index = {i_update_index, 1'b0};
    wire [TABLE_BITS:0] update_high_bit_index = {i_update_index, 1'b1};
    wire [1:0] fetch_state = {
        branch_table[fetch_high_bit_index],
        branch_table[fetch_low_bit_index]
    };
    wire [1:0] update_state = {
        branch_table[update_high_bit_index],
        branch_table[update_low_bit_index]
    };

    wire [6:0] opcode = i_fetch_inst[6:0];
    wire [4:0] rd = i_fetch_inst[11:7];
    wire [2:0] funct3 = i_fetch_inst[14:12];
    wire [4:0] rs1 = i_fetch_inst[19:15];
    wire [31:0] pc_plus4 = i_fetch_pc + 32'd4;

    wire is_branch = (opcode == 7'b1100011);
    wire is_jal = (opcode == 7'b1101111);
    wire is_jalr = (opcode == 7'b1100111) && (funct3 == 3'b000);
    // check if rd or rs1 is x1 (ra) or x5 (t0) based on register number
    wire rd_is_link  = (rd == 5'd1) || (rd == 5'd5);
    wire rs1_is_link = (rs1 == 5'd1) || (rs1 == 5'd5);

    wire is_call = (is_jal || is_jalr) && rd_is_link;
    wire is_ret  = is_jalr && (rd == 5'd0) && rs1_is_link && (i_fetch_inst[31:20] == 12'd0);
    wire ras_hit = is_ret && (ras_count != 2'd0);

    // States 00/01 predict not taken; 10/11 predict taken
    wire predict_taken = is_branch && bht_taken[fetch_index];

    wire [31:0] branch_immediate =
        {{19{i_fetch_inst[31]}}, i_fetch_inst[31], i_fetch_inst[7],
         i_fetch_inst[30:25], i_fetch_inst[11:8], 1'b0};
    wire [31:0] jal_immediate =
        {{11{i_fetch_inst[31]}}, i_fetch_inst[31], i_fetch_inst[19:12],
         i_fetch_inst[20], i_fetch_inst[30:21], 1'b0};

    // Share a single adder across taken branches, JAL, and sequential PC+4
    wire [31:0] target_offset = predict_taken ? branch_immediate :
                                is_jal        ? jal_immediate :
                                                32'd4;
    wire [31:0] seq_or_imm_pc = i_fetch_pc + target_offset;

    wire next_ras_tos = (ras_count == 2'd0) ? 1'b0 : ~ras_tos;

    assign o_pred_index = fetch_index;
    assign o_pred_indirect = is_jalr && !ras_hit;
    assign o_pred_next_pc = predict_taken ? (i_fetch_pc + branch_immediate) :
                             is_jal        ? (i_fetch_pc + jal_immediate) :
                             ras_hit       ? ras[ras_tos] :
                                             pc_plus4;

    always @(posedge i_clk) begin
        if (i_rst) begin
            branch_table <= {TABLE_ENTRIES{2'b01}};
            ghr <= {TABLE_BITS{1'b0}};
            ras_tos <= 2'd0;
            ras_count <= 3'd0;
            ras[0] <= 32'd0;
            ras[1] <= 32'd0;
            ras[2] <= 32'd0;
            ras[3] <= 32'd0;
        end else begin
            if (i_update_valid) begin
                ghr <= {ghr[TABLE_BITS-2:0], i_update_taken};
                case (update_state)
                    2'b00: begin
                        if (i_update_taken) begin
                            branch_table[update_low_bit_index] <= 1'b1;
                            branch_table[update_high_bit_index] <= 1'b0;
                        end
                    end
                    2'b01: begin
                        branch_table[update_low_bit_index] <= 1'b0;
                        branch_table[update_high_bit_index] <= i_update_taken;
                    end
                    2'b10: begin
                        branch_table[update_low_bit_index] <= 1'b1;
                        branch_table[update_high_bit_index] <= i_update_taken;
                    end
                    2'b11: begin
                        if (!i_update_taken) begin
                            branch_table[update_low_bit_index] <= 1'b0;
                            branch_table[update_high_bit_index] <= 1'b1;
                        end
                    end
                    default: begin
                        branch_table[update_low_bit_index] <= 1'b1;
                        branch_table[update_high_bit_index] <= 1'b0;
                    end
                endcase
            end

            if (i_fetch_valid && !i_redirect) begin
                if (is_call) begin
                    ras[next_ras_tos] <= pc_plus4;
                    ras_tos <= next_ras_tos;
                    if (ras_count < 3'd4)
                        ras_count <= ras_count + 3'd1;
                end else if (ras_hit) begin
                    ras_tos <= ras_tos - 2'd1;
                    ras_count <= ras_count - 3'd1;
                end
            end
        end
    end
endmodule

`default_nettype wire