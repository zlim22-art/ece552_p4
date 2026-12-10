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
    localparam QUEUE_DEPTH = 4;

    reg [31:0] pc_buffer [0:QUEUE_DEPTH-1];
    reg [31:0] data_buffer [0:QUEUE_DEPTH-1];
    reg [31:0] fill_pc;
    reg [31:0] restart_pc;
    reg [31:0] outstanding_pc;
    reg [1:0] read_pointer;
    reg [1:0] write_pointer;
    reg [2:0] queue_count;
    reg outstanding;
    reg discard;

    wire pop;
    wire cache_response_hit;
    wire cache_response_miss;
    wire cache_response;
    wire predicted_redirect;
    wire [31:0] response_pc;

    assign pop = slot_taken && instruction_valid;
    assign predicted_redirect = pop &&
                                (predicted_next_pc !=
                                 (instruction_pc + 32'd4));

    assign cache_ren = rst_n && !redirect && !predicted_redirect &&
                       !outstanding && !discard &&
                       (queue_count < 3'd4);
    assign cache_addr = outstanding ? outstanding_pc : fill_pc;

    assign cache_response_hit = cache_ren && !cache_busy;
    assign cache_response_miss = outstanding && !cache_busy && !discard;
    assign cache_response = cache_response_hit || cache_response_miss;
    assign response_pc = outstanding ? outstanding_pc : fill_pc;

    assign instruction_valid = rst_n && !redirect && (queue_count != 3'b000);
    assign instruction_pc = pc_buffer[read_pointer];
    assign instruction_data = data_buffer[read_pointer];

    always @(posedge clk) begin
        if (!rst_n) begin
            fill_pc <= RESET_ADDR;
            restart_pc <= RESET_ADDR;
            outstanding_pc <= RESET_ADDR;
            read_pointer <= 2'b00;
            write_pointer <= 2'b00;
            queue_count <= 3'b000;
            outstanding <= 1'b0;
            discard <= 1'b0;
        end else if (redirect || predicted_redirect) begin
            read_pointer <= 2'b00;
            write_pointer <= 2'b00;
            queue_count <= 3'b000;
            restart_pc <= redirect ? redirect_pc : predicted_next_pc;
            if (outstanding && cache_busy) begin
                discard <= 1'b1;
            end else begin
                outstanding <= 1'b0;
                discard <= 1'b0;
                fill_pc <= redirect ? redirect_pc : predicted_next_pc;
            end
        end else if (outstanding && !cache_busy && discard) begin
            outstanding <= 1'b0;
            discard <= 1'b0;
            fill_pc <= restart_pc;
        end else begin
            if (cache_response) begin
                outstanding <= 1'b0;
                discard <= 1'b0;
                fill_pc <= response_pc + 32'd4;
                pc_buffer[write_pointer] <= response_pc;
                data_buffer[write_pointer] <= cache_rdata;
                write_pointer <= write_pointer + 2'b01;
            end else if (cache_ren && cache_busy) begin
                outstanding <= 1'b1;
                outstanding_pc <= fill_pc;
            end

            if (pop)
                read_pointer <= read_pointer + 2'b01;

            case ({cache_response, pop})
                2'b10: queue_count <= queue_count + 3'b001;
                2'b01: queue_count <= queue_count - 3'b001;
                default: queue_count <= queue_count;
            endcase
        end
    end
endmodule

`default_nettype wire
