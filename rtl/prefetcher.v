// //First instantiate pc in here
// module prefetcher #(
//     parameter RESET_ADDR = 32'h00000000
// ) (
//     input  wire        i_clk,
//     input  wire        i_rst,

//     // Instruction memory interface
//     input  wire        i_imem_ready,
//     output wire [31:0] o_imem_raddr,
//     output wire        o_imem_ren,
//     input  wire        i_imem_valid,
//     input  wire [31:0] i_imem_rdata,

//     // Output to IF/ID pipeline register
//     input  wire        i_if_ready,       // Connect to: !stall_if_id && !ifid_buffer_full
//     output wire        o_if_valid,
//     output wire [31:0] o_if_pc,
//     output wire [31:0] o_if_inst,
//     output wire        o_if_pred_taken,
//     output wire [31:0] o_if_pred_target,
//     output wire [2:0]  o_if_pred_bhr,

//     // Feedback from EX stage
//     input  wire        i_ex_is_cond_branch,
//     input  wire        i_ex_actual_taken,
//     input  wire [31:0] i_ex_pc,
//     input  wire [2:0]  i_ex_bhr,
//     input  wire        i_ex_mispredict,
//     input  wire [31:0] i_ex_correct_pc
// );

//Logic for prefetching with branch prediction

//Instantiate cache here as well

// endmodule

//if there is a redirect, then you change pc to correct target pc
//And if there is no redirect, then you change it to pc+4

module prefetcher(
    input  wire        i_clk,
    input  wire        i_rst,
    
    input  wire        i_mem_ready,
    input  wire        i_mem_valid,
    input  wire [31:0] i_mem_rdata,
    input  wire [31:0] o_mem_addr,
    input  wire        o_mem_ren,
    //instruction cache does not need write write signals


    input  wire        o_busy,
    input  wire [31:0] o_res_rdata,
    
    output wire         o_if_valid,
    output wire [31:0]  o_if_pc,
    output wire [31:0]  o_if_inst,
    output wire         i_if_ready

);

always @(posedge i_clk or negedge i_rst) begin
    if (!i_rst) begin
        // Reset logic
    end else begin
        // Prefetching logic
        if (o_busy) begin
            // Handle busy state
        end else if (i_mem_valid) begin
            // Handle valid memory response
            i_if_ready <= 1'b1;
            o_if_valid <= 1'b1;
        end else begin
            // Handle idle state
            i_if_ready <= 1'b0;
            o_if_valid <= 1'b0;
        end
    end
end
