`default_nettype none

module prefetcher #(
    parameter RESET_ADDR = 32'h0000_0000,
    parameter TABLE_BITS = 6
) (
    input  wire                      clk,
    input  wire                      rst_n,
    input  wire                      redirect,
    input  wire [31:0]               redirect_pc,
    input  wire                      slot_taken,
    input  wire [31:0]               prefetch_next_pc,
    input  wire [TABLE_BITS-1:0]     prefetch_index,
    input  wire                      prefetch_indirect,
    input  wire                      cache_busy,
    input  wire [31:0]               cache_rdata,
    output wire [31:0]               cache_addr,
    output wire                      cache_ren,
    output wire                      instruction_valid,
    output wire [31:0]               instruction_pc,
    output wire [31:0]               instruction_data,
    output wire [31:0]               instruction_next_pc,
    output wire [TABLE_BITS-1:0]     instruction_index,
    output wire                      prefetch_response_valid,
    output wire [31:0]               prefetch_response_pc,
    output wire [31:0]               prefetch_response_inst
);
    localparam QUEUE_DEPTH = 2;

    reg [31:0]           pc_buffer      [0:QUEUE_DEPTH-1];
    reg [31:0]           data_buffer    [0:QUEUE_DEPTH-1];
    reg [31:0]           next_pc_buffer [0:QUEUE_DEPTH-1];
    reg [TABLE_BITS-1:0] index_buffer   [0:QUEUE_DEPTH-1];

    reg [31:0] fill_pc;
    reg [31:0] restart_pc;
    reg [31:0] outstanding_pc;
    reg        read_pointer;
    reg        write_pointer;
    reg [1:0]  queue_count;
    reg        outstanding;
    reg        discard;
    reg        indirect_wait;

    wire pop;
    wire cache_response_hit;
    wire cache_response_miss;
    wire cache_response;

    assign pop = slot_taken && instruction_valid;

    assign cache_ren = rst_n && !redirect && !outstanding && !discard &&
                       !indirect_wait && (queue_count < 2'd2);
    assign cache_addr = outstanding ? outstanding_pc : fill_pc;

    assign cache_response_hit  = cache_ren && !cache_busy;
    assign cache_response_miss = outstanding && !cache_busy && !discard;
    assign cache_response      = cache_response_hit || cache_response_miss;

    assign prefetch_response_valid = cache_response;
    assign prefetch_response_pc    = outstanding ? outstanding_pc : fill_pc;
    assign prefetch_response_inst  = cache_rdata;

    assign instruction_valid   = rst_n && !redirect && (queue_count != 2'd0);
    assign instruction_pc      = pc_buffer[read_pointer];
    assign instruction_data    = data_buffer[read_pointer];
    assign instruction_next_pc = next_pc_buffer[read_pointer];
    assign instruction_index   = index_buffer[read_pointer];

    always @(posedge clk) begin
        if (!rst_n) begin
            fill_pc        <= RESET_ADDR;
            restart_pc     <= RESET_ADDR;
            outstanding_pc <= RESET_ADDR;
            read_pointer   <= 1'b0;
            write_pointer  <= 1'b0;
            queue_count    <= 2'd0;
            outstanding    <= 1'b0;
            discard        <= 1'b0;
            indirect_wait  <= 1'b0;
        end else if (redirect) begin
            read_pointer  <= 1'b0;
            write_pointer <= 1'b0;
            queue_count   <= 2'd0;
            restart_pc    <= redirect_pc;
            indirect_wait <= 1'b0;
            if (outstanding && cache_busy) begin
                discard <= 1'b1;
            end else begin
                outstanding <= 1'b0;
                discard     <= 1'b0;
                fill_pc     <= redirect_pc;
            end
        end else if (outstanding && !cache_busy && discard) begin
            outstanding <= 1'b0;
            discard     <= 1'b0;
            fill_pc     <= restart_pc;
        end else begin
            if (cache_response) begin
                outstanding                   <= 1'b0;
                discard                       <= 1'b0;
                pc_buffer[write_pointer]      <= prefetch_response_pc;
                data_buffer[write_pointer]    <= cache_rdata;
                next_pc_buffer[write_pointer] <= prefetch_next_pc;
                index_buffer[write_pointer]   <= prefetch_index;
                write_pointer                 <= ~write_pointer;
                if (prefetch_indirect) begin
                    fill_pc       <= prefetch_response_pc;
                    indirect_wait <= 1'b1;
                end else begin
                    fill_pc <= prefetch_next_pc;
                end
            end else if (cache_ren && cache_busy) begin
                outstanding    <= 1'b1;
                outstanding_pc <= fill_pc;
            end

            if (pop)
                read_pointer <= ~read_pointer;

            case ({cache_response, pop})
                2'b10:   queue_count <= queue_count + 2'd1;
                2'b01:   queue_count <= queue_count - 2'd1;
                default: queue_count <= queue_count;
            endcase
        end
    end
endmodule

`default_nettype wire