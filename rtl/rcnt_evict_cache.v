`default_nettype none

module victim_cache #(
    parameter integer SETS       = 8,
    parameter integer SET_W      = 3,
    parameter integer TAG_W      = 25,
    parameter integer FULL_TAG_W = TAG_W + SET_W,
    parameter integer WORDS      = 4,
    parameter integer WORD_W     = 2
)(
    input  wire              i_clk,
    input  wire              i_rst,

    input  wire              i_lookup_en,
    input  wire [31:0]       i_req_addr,
    input  wire [WORD_W-1:0] i_word_sel,
    output reg               o_hit,
    output reg               o_hit_way,
    output reg               o_hit_dirty,
    output reg  [31:0]       o_rdata,
    output reg  [127:0]      o_words,

    output reg  [127:0]      o_will_evict_vector,
    output reg  [31:0]       o_will_evict_addr,
    output reg               o_will_evict_dirty,

    input  wire              i_evict_en,
    input  wire              i_evict_dirty,
    input  wire [31:0]       i_evict_addr,
    input  wire [127:0]      i_evict_vector
);

    localparam [3:0] CASE_HIT_WAY0   = 4'b1011;
    localparam [3:0] CASE_HIT_WAY1   = 4'b0111;
    localparam [3:0] CASE_EVICT_ONLY = 4'b0001;
    localparam       CASE_EVICT_WAY1 = 1'b1;
    localparam       CASE_EVICT_WAY0 = 1'b0;

    // Unpacked memory arrays for cache line data (unreset so synthesis infers RAM, not flip-flops)
    reg [127:0]     data0_mem  [0:SETS-1];
    reg [127:0]     data1_mem  [0:SETS-1];
    reg [TAG_W-1:0] tags0      [SETS-1:0];
    reg [TAG_W-1:0] tags1      [SETS-1:0];
    reg [1:0]       valid      [SETS-1:0];
    reg [1:0]       dirty      [SETS-1:0];
    reg             nru        [SETS-1:0];

    wire [TAG_W-1:0] tag_in       = i_req_addr[31:7];
    wire [SET_W-1:0] set_in       = i_req_addr[6:4];
    wire [TAG_W-1:0] evict_tag_in = i_evict_addr[31:7];
    wire [SET_W-1:0] evict_set_in = i_evict_addr[6:4];
    wire             evict_way    = nru[evict_set_in];

    wire           way0_hit     = valid[set_in][0] && (tags0[set_in] == tag_in);
    wire           way1_hit     = valid[set_in][1] && (tags1[set_in] == tag_in);

    wire [127:0]   way0_line       = data0_mem[set_in];
    wire [127:0]   way1_line       = data1_mem[set_in];
    wire [127:0]   evict_way0_line = data0_mem[evict_set_in];
    wire [127:0]   evict_way1_line = data1_mem[evict_set_in];

    wire [1:0]     set_in_valid    = valid[set_in];
    wire [1:0]     set_in_dirty    = dirty[set_in];
    wire           set_in_nru      = nru[set_in];

    wire [1:0]     evict_set_valid = valid[evict_set_in];
    wire [1:0]     evict_set_dirty = dirty[evict_set_in];
    wire           evict_set_nru   = nru[evict_set_in];

    reg [1:0]       sel_next_valid;
    reg [1:0]       sel_next_dirty;
    reg             sel_next_nru;
    reg [SET_W-1:0] active_set;
    reg             state_we;

    genvar g;
    generate
        for (g = 0; g < SETS; g = g + 1) begin : gen_set_state
            always @(posedge i_clk) begin
                if (i_rst) begin
                    valid[g] <= 2'b00;
                    dirty[g] <= 2'b00;
                    nru[g]   <= 1'b0;
                end else if (state_we && (active_set == g[SET_W-1:0])) begin
                    valid[g] <= sel_next_valid;
                    dirty[g] <= sel_next_dirty;
                    nru[g]   <= sel_next_nru;
                end
            end
        end
    endgenerate

    always @(posedge i_clk) begin
        if (!i_rst && i_evict_en) begin
            if (evict_way == CASE_EVICT_WAY1) begin
                data1_mem[evict_set_in] <= i_evict_vector;
                tags1[evict_set_in]     <= evict_tag_in;
            end else begin
                data0_mem[evict_set_in] <= i_evict_vector;
                tags0[evict_set_in]     <= evict_tag_in;
            end
        end
    end

    always @(*) begin
        o_hit               = 1'b0;
        o_hit_way           = 1'b0;
        o_hit_dirty         = 1'b0;
        o_rdata             = 32'd0;
        o_words             = 128'd0;
        o_will_evict_vector = 128'd0;
        o_will_evict_addr   = 32'd0;
        o_will_evict_dirty  = 1'b0;

        active_set          = set_in;
        sel_next_valid      = set_in_valid;
        sel_next_dirty      = set_in_dirty;
        sel_next_nru        = set_in_nru;
        state_we            = 1'b0;

        case ({way0_hit, way1_hit, i_lookup_en, ~i_evict_en})
            CASE_HIT_WAY0: begin
                o_hit          = 1'b1;
                o_hit_way      = 1'b0;
                o_hit_dirty    = set_in_dirty[0];
                o_words        = way0_line;
                active_set     = set_in;
                sel_next_nru   = 1'b1;
                state_we       = 1'b1;
                case (i_word_sel)
                    2'd0:    o_rdata = way0_line[31:0];
                    2'd1:    o_rdata = way0_line[63:32];
                    2'd2:    o_rdata = way0_line[95:64];
                    2'd3:    o_rdata = way0_line[127:96];
                    default: o_rdata = 32'd0;
                endcase
            end
            CASE_HIT_WAY1: begin
                o_hit          = 1'b1;
                o_hit_way      = 1'b1;
                o_hit_dirty    = set_in_dirty[1];
                o_words        = way1_line;
                active_set     = set_in;
                sel_next_nru   = 1'b0;
                state_we       = 1'b1;
                case (i_word_sel)
                    2'd0:    o_rdata = way1_line[31:0];
                    2'd1:    o_rdata = way1_line[63:32];
                    2'd2:    o_rdata = way1_line[95:64];
                    2'd3:    o_rdata = way1_line[127:96];
                    default: o_rdata = 32'd0;
                endcase
            end
            CASE_EVICT_ONLY: begin
                active_set     = evict_set_in;
                sel_next_valid = evict_set_valid;
                sel_next_dirty = evict_set_dirty;
                sel_next_nru   = evict_set_nru;
                state_we       = 1'b1;
                case (evict_way)
                    CASE_EVICT_WAY1: begin
                        o_will_evict_vector = evict_way1_line;
                        o_will_evict_addr   = {tags1[evict_set_in], evict_set_in, 4'b0000};
                        o_will_evict_dirty  = evict_set_valid[1] && evict_set_dirty[1];
                        sel_next_valid[1]   = 1'b1;
                        sel_next_dirty[1]   = i_evict_dirty;
                        sel_next_nru        = 1'b0;
                    end
                    CASE_EVICT_WAY0: begin
                        o_will_evict_vector = evict_way0_line;
                        o_will_evict_addr   = {tags0[evict_set_in], evict_set_in, 4'b0000};
                        o_will_evict_dirty  = evict_set_valid[0] && evict_set_dirty[0];
                        sel_next_valid[0]   = 1'b1;
                        sel_next_dirty[0]   = i_evict_dirty;
                        sel_next_nru        = 1'b1;
                    end
                    default: begin
                        sel_next_valid = evict_set_valid;
                        sel_next_dirty = evict_set_dirty;
                        sel_next_nru   = evict_set_nru;
                    end
                endcase
            end
            default: begin
                o_hit     = 1'b0;
                o_hit_way = 1'b0;
                o_rdata   = 32'd0;
                o_words   = 128'd0;
            end
        endcase
    end

endmodule

`default_nettype wire