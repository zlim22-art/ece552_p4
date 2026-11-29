// // TODO: PART OF EXTRA CREDIT  THE POINT OF THIS IS TO STORE RECNELTY EVICTED STUFF

// module #(
//     parameter integer ENTRIES    = 4,
//     parameter integer TAG_W      = 23,
//     parameter integer SET_W      = 5,
//     parameter integer FULL_TAG_W = TAG_W + SET_W)

// ( 
//     input  wire                       i_clk,
//     input  wire                       i_rst,

    
//     input  wire                       i_lookup_en,
//     input  wire [FULL_TAG_W-1:0]      i_lookup_tag,  // {tag_in, set_in}
//     input  wire [               1:0]  i_word_sel,    // Word offset 0..3
//     output wire                       o_hit,
//     output wire [$clog2(ENTRIES)-1:0] o_hit_idx,
//     output wire [              31:0]  o_rdata,
//     output wire [           127:0]  o_line_data,   // {word3, word2, word1, word0}
// );

//     endmodule