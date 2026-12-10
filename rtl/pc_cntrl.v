module pc_cntrl (
    input wire [2:0]   functionselect,
    input wire         jmp_flag,        // jump
    input wire         jalr_flag,       // jalr
    input wire         branchStatus,
    input wire [31:0]  rs1_data,
    input wire [31:0]  rs2_data,
    input wire         ebreak_flag,
    input wire [31:0]  pc_curr,
    input wire [31:0]  imm_j,
    input wire [31:0]  imm_b,
    input wire [31:0]  imm_i,
    input wire [31:0]  pc_plus4,
    output wire [31:0] pc_nxt,
    output wire        redirect
);

    wire branch_taken;
    wire [32:0] difference;
    wire equal;
    wire unsigned_less;
    wire signed_less;

    assign difference = {1'b0, rs1_data} - {1'b0, rs2_data};    // get difference without changing the sign
    assign equal = (difference[31:0] == 32'd0);

    assign unsigned_less = difference[32];

    assign signed_less = (rs1_data[31] ^ rs2_data[31]) ?
                         rs1_data[31] : difference[31];

    assign branch_taken = (functionselect == 3'b000) ? equal :
                          (functionselect == 3'b001) ? ~equal :
                          (functionselect == 3'b100) ? signed_less :
                          (functionselect == 3'b101) ? ~signed_less :
                          (functionselect == 3'b110) ? unsigned_less :
                          (functionselect == 3'b111) ? ~unsigned_less : 1'b0;

    assign redirect = jmp_flag || jalr_flag || (branch_taken && branchStatus);

    assign pc_nxt = ebreak_flag                   ? pc_curr :
                    jmp_flag                      ? (imm_j + pc_curr) :
                    jalr_flag                     ? ((rs1_data + imm_i) & 32'hFFFFFFFE) :
                    (branch_taken & branchStatus) ? (imm_b + pc_curr) :
                                                    (pc_plus4);

endmodule
