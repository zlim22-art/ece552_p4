`default_nettype none

module prefetcher #(
    parameter RESET_ADDR = 32'h0000_0000
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        redirect,
    input  wire [31:0] redirect_pc,
    input  wire        slot_taken,
    input  wire [31:0] predicted_next_pc,
    input  wire        cache_busy,
    input  wire [31:0] cache_rdata,
    output wire [31:0] cache_addr,
    output wire        cache_ren,
    output wire        instruction_valid,
    output wire [31:0] instruction_pc,
    output wire [31:0] instruction_data
);
    reg [31:0] fill_pc;
    reg [31:0] restart_pc;
    reg [31:0] outstanding_pc;
    reg [31:0] slot_pc;
    reg [31:0] slot_data;
    reg slot_valid;
    reg outstanding;
    reg discard;

    wire [31:0] request_pc;
    wire cache_response_hit;
    wire cache_response_miss;
    wire cache_response;
    wire response_for_next;
    wire [31:0] response_pc;

    assign request_pc = slot_valid && slot_taken ?
                        predicted_next_pc : fill_pc;
    assign cache_ren = rst_n && !redirect && !outstanding && !discard &&
                       (!slot_valid || slot_taken);
    assign cache_addr = outstanding ? outstanding_pc : request_pc;

    assign cache_response_hit = cache_ren && !cache_busy;
    assign cache_response_miss = outstanding && !cache_busy && !discard;
    assign cache_response = cache_response_hit || cache_response_miss;
    assign response_for_next = slot_valid && slot_taken && !outstanding;
    assign response_pc = outstanding ? outstanding_pc : request_pc;

    assign instruction_valid = rst_n && !redirect &&
                               (slot_valid || cache_response);
    assign instruction_pc = slot_valid ? slot_pc : response_pc;
    assign instruction_data = slot_valid ? slot_data : cache_rdata;

    always @(posedge clk) begin
        if (!rst_n) begin
            fill_pc <= RESET_ADDR;
            restart_pc <= RESET_ADDR;
            outstanding_pc <= RESET_ADDR;
            slot_pc <= 32'b0;
            slot_data <= 32'b0;
            slot_valid <= 1'b0;
            outstanding <= 1'b0;
            discard <= 1'b0;
        end else if (redirect) begin
            slot_valid <= 1'b0;
            restart_pc <= redirect_pc;
            if (outstanding && cache_busy) begin
                discard <= 1'b1;
            end else begin
                outstanding <= 1'b0;
                discard <= 1'b0;
                fill_pc <= redirect_pc;
            end
        end else if (cache_response) begin
            outstanding <= 1'b0;
            discard <= 1'b0;
            if (response_for_next) begin
                slot_valid <= 1'b1;
                slot_pc <= response_pc;
                slot_data <= cache_rdata;
                fill_pc <= response_pc;
            end else if (slot_taken) begin
                slot_valid <= 1'b0;
                fill_pc <= predicted_next_pc;
            end else begin
                slot_valid <= 1'b1;
                slot_pc <= response_pc;
                slot_data <= cache_rdata;
                fill_pc <= response_pc;
            end
        end else if (cache_ren && cache_busy) begin
            outstanding <= 1'b1;
            outstanding_pc <= request_pc;
            if (slot_taken) begin
                slot_valid <= 1'b0;
                fill_pc <= predicted_next_pc;
            end
        end else if (outstanding && !cache_busy && discard) begin
            outstanding <= 1'b0;
            discard <= 1'b0;
            slot_valid <= 1'b0;
            fill_pc <= restart_pc;
        end else if (slot_taken) begin
            slot_valid <= 1'b0;
            fill_pc <= predicted_next_pc;
        end
    end
endmodule

`default_nettype wire
