`default_nettype none

module victim_cache #(
    parameter integer SETS       = 4,
    parameter integer SET_W      = 2,
    parameter integer TAG_W      = 26,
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

    localparam S = 2;
    localparam T = 32 - 4 - S;

    localparam [3:0] CASE_HIT_WAY0   = 4'b1011;
    localparam [3:0] CASE_HIT_WAY1   = 4'b0111;
    localparam [3:0] CASE_EVICT_ONLY = 4'b0001;
    localparam       CASE_EVICT_WAY1 = 1'b1;
    localparam       CASE_EVICT_WAY0 = 1'b0;

    reg [    31:0] datas0     [SETS-1:0][WORDS-1:0];
    reg [    31:0] datas1     [SETS-1:0][WORDS-1:0];
    reg [ TAG_W-1:0] tags0      [SETS-1:0];
    reg [ TAG_W-1:0] tags1      [SETS-1:0];
    reg [       1:0] valid      [SETS-1:0];
    reg [       1:0] dirty      [SETS-1:0];
    reg              nru        [SETS-1:0];
    reg [       1:0] next_valid [SETS-1:0];
    reg [       1:0] next_dirty [SETS-1:0];
    reg              next_nru   [SETS-1:0];

    wire [T - 1:0] tag_in    = i_req_addr[31:6];
    wire [S - 1:0] set_in    = i_req_addr[5:4];
    wire [    1:0] offset_in = i_req_addr[3:2];

    wire [T - 1:0] evict_tag_in = i_evict_addr[31:6];
    wire [S - 1:0] evict_set_in = i_evict_addr[5:4];
    wire evict_way = nru[evict_set_in];

    wire way0_hit = valid[set_in][0] && (tags0[set_in] == tag_in);
    wire way1_hit = valid[set_in][1] && (tags1[set_in] == tag_in);

    wire [127:0] way0_line = {datas0[set_in][3],datas0[set_in][2],datas0[set_in][1],datas0[set_in][0]};
    wire [127:0] way1_line = {datas1[set_in][3],datas1[set_in][2],datas1[set_in][1],datas1[set_in][0]};

    wire [127:0] evict_way0_line = {datas0[evict_set_in][3],datas0[evict_set_in][2],datas0[evict_set_in][1],datas0[evict_set_in][0]};
    wire [127:0] evict_way1_line = {datas1[evict_set_in][3],datas1[evict_set_in][2],datas1[evict_set_in][1],datas1[evict_set_in][0]};

    integer k;

    genvar g;
    generate
        for (g = 0; g < SETS; g = g + 1) begin : gen_set_state
            always @(posedge i_clk) begin
                if (i_rst) begin
                    valid[g] <= 2'b00;
                    dirty[g] <= 2'b00;
                    nru[g]   <= 1'b0;
                end else begin
                    valid[g] <= next_valid[g];
                    dirty[g] <= next_dirty[g];
                    nru[g]   <= next_nru[g];
                end
            end
        end
    endgenerate

    always @(posedge i_clk) begin
        if (!i_rst && i_evict_en && ~i_lookup_en) begin
            if (evict_way == CASE_EVICT_WAY1) begin
                datas1[evict_set_in][0] <= i_evict_vector[31:0];
                datas1[evict_set_in][1] <= i_evict_vector[63:32];
                datas1[evict_set_in][2] <= i_evict_vector[95:64];
                datas1[evict_set_in][3] <= i_evict_vector[127:96];
                tags1[evict_set_in]     <= evict_tag_in;
            end else begin
                datas0[evict_set_in][0] <= i_evict_vector[31:0];
                datas0[evict_set_in][1] <= i_evict_vector[63:32];
                datas0[evict_set_in][2] <= i_evict_vector[95:64];
                datas0[evict_set_in][3] <= i_evict_vector[127:96];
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
        


        next_valid[0] = valid[0];
        next_dirty[0] = dirty[0];
        next_nru[0]   = nru[0];

        next_valid[1] = valid[1];
        next_dirty[1] = dirty[1];
        next_nru[1]   = nru[1];

        next_valid[2] = valid[2];
        next_dirty[2] = dirty[2];
        next_nru[2]   = nru[2];

        next_valid[3] = valid[3];
        next_dirty[3] = dirty[3];
        next_nru[3]   = nru[3];
        case ({way0_hit, way1_hit, i_lookup_en, ~i_evict_en})
            CASE_HIT_WAY0: begin
                o_hit            = 1'b1;
                o_hit_way        = 1'b0;
                o_hit_dirty      = dirty[set_in][0];
                o_words          = way0_line;
                next_nru[set_in] = 1'b1;
                case (i_word_sel)
                    2'd0:    o_rdata = way0_line[31:0];
                    2'd1:    o_rdata = way0_line[63:32];
                    2'd2:    o_rdata = way0_line[95:64];
                    2'd3:    o_rdata = way0_line[127:96];
                    default: o_rdata = 32'd0;
                endcase
            end
            CASE_HIT_WAY1: begin
                o_hit            = 1'b1;
                o_hit_way        = 1'b1;
                o_hit_dirty      = dirty[set_in][1];
                o_words          = way1_line;
                next_nru[set_in] = 1'b0;
                case (i_word_sel)
                    2'd0:    o_rdata = way1_line[31:0];
                    2'd1:    o_rdata = way1_line[63:32];
                    2'd2:    o_rdata = way1_line[95:64];
                    2'd3:    o_rdata = way1_line[127:96];
                    default: o_rdata = 32'd0;
                endcase
            end
            CASE_EVICT_ONLY: begin
                case (evict_way)
                    CASE_EVICT_WAY1: begin
                        o_will_evict_vector         = evict_way1_line;
                        o_will_evict_addr           = {tags1[evict_set_in], evict_set_in, 4'b0000};
                        o_will_evict_dirty          = valid[evict_set_in][1] && dirty[evict_set_in][1];
                        next_valid[evict_set_in][1] = 1'b1;
                        next_dirty[evict_set_in][1] = i_evict_dirty;
                        next_nru[evict_set_in]      = 1'b0;
                    end
                    CASE_EVICT_WAY0: begin
                        o_will_evict_vector         = evict_way0_line;
                        o_will_evict_addr           = {tags0[evict_set_in], evict_set_in, 4'b0000};
                        o_will_evict_dirty          = valid[evict_set_in][0] && dirty[evict_set_in][0];
                        next_valid[evict_set_in][0] = 1'b1;
                        next_dirty[evict_set_in][0] = i_evict_dirty;
                        next_nru[evict_set_in]      = 1'b1;
                    end
                    default: begin
                        next_valid[evict_set_in] = valid[evict_set_in];
                        next_dirty[evict_set_in] = dirty[evict_set_in];
                        next_nru[evict_set_in]   = nru[evict_set_in];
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