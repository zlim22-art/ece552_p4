// `default_nettype none

// module victim_cache #(
//     parameter integer SETS       = 4,
//     parameter integer SET_W      = 2,
//     parameter integer TAG_W      = 26,
//     parameter integer FULL_TAG_W = TAG_W + SET_W,
//     parameter integer WORDS      = 4,
//     parameter integer WORD_W     = 2
// )(
//     input  wire                i_clk,
//     input  wire                i_rst,

//     input  wire                i_lookup_en,
//     input  wire [        31:0] i_req_addr,
//     input  wire [WORD_W-1:0]   i_word_sel,
//     output wire                o_hit,
//     output wire                o_hit_way,
//     output wire [        31:0] o_rdata,
//     output wire [        31:0] o_word0,
//     output wire [        31:0] o_word1,
//     output wire [        31:0] o_word2,
//     output wire [        31:0] o_word3,

//     input  wire                i_evict_en,
//     input  wire [        31:0] i_evict_addr,
//     input  wire [        31:0] i_evict_word0,
//     input  wire [        31:0] i_evict_word1,
//     input  wire [        31:0] i_evict_word2,
//     input  wire [        31:0] i_evict_word3
// );

//     localparam S = 2;             // 2-bit set index -> 4 sets
//     localparam T = 32 - 4 - S;    // 26-bit tag (32 total - 4 offset - 2 set)

//     reg [    31:0] datas0 [SETS-1:0][WORDS-1:0];
//     reg [    31:0] datas1 [SETS-1:0][WORDS-1:0];
//     reg [ TAG_W-1:0] tags0  [SETS-1:0];
//     reg [ TAG_W-1:0] tags1  [SETS-1:0];
//     reg [       1:0] valid  [SETS-1:0];
//     reg              nru    [SETS-1:0];

//     wire [T - 1:0] tag_in    = i_req_addr[31:6];
//     wire [S - 1:0] set_in    = i_req_addr[5:4];
//     wire [    1:0] offset_in = i_req_addr[3:2];

//     wire [T - 1:0] evict_tag_in = i_evict_addr[31:6];
//     wire [S - 1:0] evict_set_in = i_evict_addr[5:4];

//     wire hit_way_0 = i_lookup_en && valid[set_in][0] && (tags0[set_in] == tag_in);
//     wire hit_way_1 = i_lookup_en && valid[set_in][1] && (tags1[set_in] == tag_in);
//     wire hit       = hit_way_0 || hit_way_1;

//     assign o_hit     = hit;
//     assign o_hit_way = hit_way_1;
//     assign o_rdata   = hit_way_0 ? datas0[set_in][i_word_sel] :
//                        hit_way_1 ? datas1[set_in][i_word_sel] : 32'b0;

//     assign o_word0   = hit_way_0 ? datas0[set_in][0] :
//                        hit_way_1 ? datas1[set_in][0] : 32'b0;
//     assign o_word1   = hit_way_0 ? datas0[set_in][1] :
//                        hit_way_1 ? datas1[set_in][1] : 32'b0;
//     assign o_word2   = hit_way_0 ? datas0[set_in][2] :
//                        hit_way_1 ? datas1[set_in][2] : 32'b0;
//     assign o_word3   = hit_way_0 ? datas0[set_in][3] :
//                        hit_way_1 ? datas1[set_in][3] : 32'b0;

//     reg               write_enable_to_cache;
//     reg               update_nru_only;
//     reg [SET_W-1:0]   target_set;
//     reg [TAG_W-1:0]   next_tag_0, next_tag_1;
//     reg [      1:0]   next_valid;
//     reg               next_nru;

//     wire replace_way = !valid[target_set][0] ? 1'b0 :
//                        !valid[target_set][1] ? 1'b1 : nru[target_set];

//     wire [31:0] evict_words [WORDS-1:0];
//     assign evict_words[0] = i_evict_word0;
//     assign evict_words[1] = i_evict_word1;
//     assign evict_words[2] = i_evict_word2;
//     assign evict_words[3] = i_evict_word3;

//     genvar g_idx;
//     genvar w_inx;
//     generate
//         for (g_idx = 0; g_idx < SETS; g_idx = g_idx + 1) begin : gen_v_set
//             for (w_inx = 0; w_inx < WORDS; w_inx = w_inx + 1) begin : gen_v_word
//                 always @(posedge i_clk) begin
//                     if (i_rst) begin
//                         datas0[g_idx][w_inx] <= 32'b0;
//                         datas1[g_idx][w_inx] <= 32'b0;
//                     end else if (write_enable_to_cache && (g_idx == target_set)) begin
//                         if (replace_way == 1'b0) begin
//                             datas0[g_idx][w_inx] <= evict_words[w_inx];
//                         end else begin
//                             datas1[g_idx][w_inx] <= evict_words[w_inx];
//                         end
//                     end
//                 end
//             end

//             always @(posedge i_clk) begin
//                 if (i_rst) begin
//                     valid[g_idx] <= 2'b00;
//                     nru[g_idx]   <= 1'b0;
//                     tags0[g_idx] <= {TAG_W{1'b0}};
//                     tags1[g_idx] <= {TAG_W{1'b0}};
//                 end else if (write_enable_to_cache && (g_idx == target_set)) begin
//                     tags0[g_idx] <= next_tag_0;
//                     tags1[g_idx] <= next_tag_1;
//                     valid[g_idx] <= next_valid;
//                     nru[g_idx]   <= next_nru;
//                 end else if (update_nru_only && (g_idx == target_set)) begin
//                     nru[g_idx]   <= next_nru;
//                 end
//             end
//         end
//     endgenerate

//     always @(*) begin
//         write_enable_to_cache = i_evict_en ? 1'b1 : 1'b0;
//         update_nru_only       = (!i_evict_en && i_lookup_en && (hit_way_0 || hit_way_1)) ? 1'b1 : 1'b0;
//         target_set            = i_evict_en ? evict_set_in : set_in;

//         next_tag_0  = (i_evict_en && (replace_way == 1'b0)) ? evict_tag_in : tags0[target_set];
//         next_tag_1  = (i_evict_en && (replace_way == 1'b1)) ? evict_tag_in : tags1[target_set];

//         next_valid  = i_evict_en ? ((replace_way == 1'b0) ? {valid[target_set][1], 1'b1}
//                                                            : {1'b1, valid[target_set][0]})
//                                  : valid[target_set];

//         next_nru    = i_evict_en ? ((replace_way == 1'b0) ? 1'b1 : 1'b0)
//                                  : (i_lookup_en && hit_way_0) ? 1'b1
//                                  : (i_lookup_en && hit_way_1) ? 1'b0
//                                  : nru[target_set];
//     end

// endmodule

// `default_nettype wire