`default_nettype none

module data_cache (
    input  wire        i_clk,
    input  wire        i_rst,
    input  wire        i_mem_ready,
    output wire [31:0] o_mem_addr,
    output wire        o_mem_ren,
    output wire        o_mem_wen,
    output wire [31:0] o_mem_wdata,
    input  wire [31:0] i_mem_rdata,
    input  wire        i_mem_valid,
    output wire        o_busy,
    input  wire [31:0] i_req_addr,
    input  wire        i_req_ren,
    input  wire        i_req_wen,
    input  wire [ 3:0] i_req_mask,
    input  wire [31:0] i_req_wdata,
    output wire [31:0] o_res_rdata
);

    wire         vc_hit;
    wire         vc_hit_way;
    wire         vc_hit_dirty;
    wire [ 31:0] vc_rdata;
    wire [127:0] vc_words;
    wire [127:0] vc_will_evict_vector;
    wire [ 31:0] vc_will_evict_addr;
    wire         vc_will_evict_dirty;

    wire         main_cache_busy;
    wire [ 31:0] main_cache_rdata;
    wire         main_cache_evict_en;
    wire         main_cache_evict_dirty;
    wire [ 31:0] main_cache_evict_addr;
    wire [127:0] main_cache_evict_vector;

    wire         req_active = i_req_ren | i_req_wen;
    wire         vc_lookup_en = req_active & ~main_cache_busy;
    wire         main_lookup_en = req_active & (~vc_hit | main_cache_busy);

    wire         vc_evict_capture = main_cache_evict_en & i_req_wen;

    victim_cache u_victim_cache (
        .i_clk               (i_clk),
        .i_rst               (i_rst),
        .i_lookup_en         (vc_lookup_en),
        .i_req_addr          (i_req_addr),
        .i_word_sel          (i_req_addr[3:2]),
        .o_hit               (vc_hit),
        .o_hit_way           (vc_hit_way),
        .o_hit_dirty         (vc_hit_dirty),
        .o_rdata             (vc_rdata),
        .o_words             (vc_words),
        .o_will_evict_vector (vc_will_evict_vector),
        .o_will_evict_addr   (vc_will_evict_addr),
        .o_will_evict_dirty  (vc_will_evict_dirty),
        .i_evict_en          (vc_evict_capture),
        .i_evict_dirty       (main_cache_evict_dirty),
        .i_evict_addr        (main_cache_evict_addr),
        .i_evict_vector      (main_cache_evict_vector)
    );

    cache u_cache (
        .i_clk               (i_clk),
        .i_rst               (i_rst),
        .i_lookup_en         (main_lookup_en),
        .i_mem_ready         (i_mem_ready),
        .o_mem_addr          (o_mem_addr),
        .o_mem_ren           (o_mem_ren),
        .o_mem_wen           (o_mem_wen),
        .o_mem_wdata         (o_mem_wdata),
        .i_mem_rdata         (i_mem_rdata),
        .i_mem_valid         (i_mem_valid),
        .o_busy              (main_cache_busy),
        .i_req_addr          (i_req_addr),
        .i_req_ren           (i_req_ren),
        .i_req_wen           (i_req_wen),
        .i_req_mask          (i_req_mask),
        .i_req_wdata         (i_req_wdata),
        .o_res_rdata         (main_cache_rdata),
        .o_evict_en          (main_cache_evict_en),
        .o_evict_dirty       (main_cache_evict_dirty),
        .o_evict_addr        (main_cache_evict_addr),
        .o_evict_vector      (main_cache_evict_vector)
    );

    assign o_res_rdata = (~main_cache_busy & vc_hit) ? vc_rdata : main_cache_rdata;
    assign o_busy      = main_cache_busy;

endmodule

`default_nettype wire