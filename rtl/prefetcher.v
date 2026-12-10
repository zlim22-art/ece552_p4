`default_nettype none

// Fills groups of 2 instructions from the instruction cache.
//
// A cache line is 16 bytes. The word inside that line is addr[3:2], which
// the cache uses as offset_in. Each request is the full instruction address,
// so a pair that starts mid-line wraps onto the next line.
//
// The completed pair is held here until fetch takes it. Fetch then issues
// the two instructions one at a time, while this module fills the next pair
// into the temporary registers.
module prefetcher #(
    parameter RESET_ADDR = 32'h0000_0000
) (
    input  wire        clk,
    input  wire        rst_n,

    input  wire        redirect,
    input  wire [31:0] next_pc,
    // Fetch latched the pair presented on grp_* this cycle.
    input  wire        group_taken,

    input  wire        cache_busy,
    input  wire [31:0] cache_rdata,
    output wire [31:0] cache_addr,
    output wire        cache_ren,

    output wire        group_valid,
    output wire [31:0] grp_pc0,
    output wire [31:0] grp_pc1,
    output wire [31:0] grp_inst0,
    output wire [31:0] grp_inst1
);
    reg [31:0] fill_base;
    reg [31:0] restart_pc;
    reg        filled;
    reg        group_full;
    reg        outstanding;
    reg        discard;
    reg [31:0] outstanding_pc;

    reg [31:0] t_pc0, t_pc1;
    reg [31:0] t_inst0, t_inst1;

    // Word offset inside the 16-byte line, plus a carry into the next line.
    wire [3:0] word_sum   = {2'b00, fill_base[3:2]} + {3'b000, filled};
    wire [1:0] offset_in  = word_sum[1:0];
    wire       line_carry = word_sum[2];
    wire [27:0] line_id   = fill_base[31:4] + {27'b0, line_carry};
    wire [31:0] req_addr  = {line_id, offset_in, 2'b00};

    wire arrive_hit  = cache_ren && !cache_busy;
    wire arrive_miss = outstanding && !cache_busy && !discard;
    wire arrive      = arrive_hit || arrive_miss;
    wire [31:0] arrive_pc = outstanding ? outstanding_pc : req_addr;
    wire last_arriving = arrive && filled && !group_full && !redirect;

    assign cache_ren  = rst_n && !redirect && !outstanding && !group_full && !discard;
    assign cache_addr = outstanding ? outstanding_pc : req_addr;

    assign group_valid = rst_n && !redirect && (group_full || last_arriving);
    assign grp_pc0     = t_pc0;
    assign grp_pc1     = last_arriving ? arrive_pc : t_pc1;
    assign grp_inst0   = t_inst0;
    assign grp_inst1   = last_arriving ? cache_rdata : t_inst1;

    always @(posedge clk) begin
        if (!rst_n) begin
            fill_base      <= RESET_ADDR;
            restart_pc     <= RESET_ADDR;
            filled         <= 1'b0;
            group_full     <= 1'b0;
            outstanding    <= 1'b0;
            discard        <= 1'b0;
            outstanding_pc <= RESET_ADDR;
            t_pc0          <= 32'b0;
            t_pc1          <= 32'b0;
            t_inst0        <= 32'b0;
            t_inst1        <= 32'b0;
        end else if (redirect) begin
            group_full <= 1'b0;
            filled     <= 1'b0;
            restart_pc <= next_pc;
            if (outstanding && cache_busy) begin
                discard <= 1'b1;
            end else begin
                outstanding <= 1'b0;
                discard     <= 1'b0;
                fill_base   <= next_pc;
            end
        end else if (group_taken && last_arriving) begin
            // Fetch took the pair on the same cycle the 2nd word arrived.
            group_full  <= 1'b0;
            filled      <= 1'b0;
            fill_base   <= fill_base + 32'd8;
            outstanding <= 1'b0;
            discard     <= 1'b0;
        end else if (group_taken) begin
            group_full <= 1'b0;
            filled     <= 1'b0;
        end else if (arrive && !discard) begin
            outstanding <= 1'b0;
            if (!filled) begin
                t_pc0   <= arrive_pc;
                t_inst0 <= cache_rdata;
                filled  <= 1'b1;
            end else begin
                t_pc1      <= arrive_pc;
                t_inst1    <= cache_rdata;
                filled     <= 1'b0;
                group_full <= 1'b1;
                fill_base  <= fill_base + 32'd8;
            end
        end else if (cache_ren && cache_busy) begin
            outstanding    <= 1'b1;
            outstanding_pc <= req_addr;
        end else if (outstanding && !cache_busy && discard) begin
            outstanding <= 1'b0;
            discard     <= 1'b0;
            filled      <= 1'b0;
            group_full  <= 1'b0;
            fill_base   <= restart_pc;
        end
    end

endmodule

`default_nettype wire
