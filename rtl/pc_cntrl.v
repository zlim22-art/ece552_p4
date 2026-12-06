module pc_cntrl (
    input wire [2:0]   functionselect,
    input wire         jmp_flag,        // jump
    input wire         jalr_flag,       // jalr
    input wire         branchStatus,
    input wire         ebreak_flag,
    input wire [31:0]  pc_curr,
    input wire [31:0]  imm_j,
    input wire [31:0]  imm_b,
    input wire [31:0]  rs1_data,
    input wire [31:0]  rs2_data,
    output wire [31:0] pc_nxt,
    output wire        redirect
);

    wire branch_taken;
    wire [32:0] compare_result;
    wire unsigned_lt;
    wire signed_lt;

    assign compare_result = {1'b0, rs1_data} + {1'b0, ~rs2_data} + 33'd1;
    assign unsigned_lt = ~compare_result[32];
    assign signed_lt = (rs1_data[31] != rs2_data[31]) ? rs1_data[31] : unsigned_lt;
    assign branch_taken = (functionselect == 3'b000) ? (rs1_data == rs2_data) :
                          (functionselect == 3'b001) ? (rs1_data != rs2_data) :
                          (functionselect == 3'b100) ? signed_lt :
                          (functionselect == 3'b101) ? ~signed_lt :
                          (functionselect == 3'b110) ? unsigned_lt :
                          (functionselect == 3'b111) ? ~unsigned_lt : 1'b0;

    assign redirect = jmp_flag || jalr_flag || (branch_taken && branchStatus);

    assign pc_nxt = ebreak_flag                   ? pc_curr :
                    jmp_flag                      ? (imm_j + pc_curr) :
                    jalr_flag                     ? ((rs1_data + imm_j) & 32'hFFFFFFFE) :
                    (branch_taken & branchStatus) ? (imm_b + pc_curr) :
                                                    (pc_curr + 32'd4);

endmodule