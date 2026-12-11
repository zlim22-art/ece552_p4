`default_nettype none

module data_cache (
    // Global clock.
    input  wire        i_clk,
    // Synchronous active-high reset.
    input  wire        i_rst,
    // External memory interface. See hart interface for details. This
    // interface is nearly identical to the phase 5 memory interface, with the
    // exception that the byte mask (`o_mem_mask`) has been removed. This is
    // no longer needed as the cache will only access the memory at word
    // granularity, and implement masking internally.
    input  wire        i_mem_ready,
    output wire [31:0] o_mem_addr,
    output wire        o_mem_ren,
    output wire        o_mem_wen,
    output wire [31:0] o_mem_wdata,
    input  wire [31:0] i_mem_rdata,
    input  wire        i_mem_valid,
    // Interface to CPU hart. This is nearly identical to the phase 5 hart memory
    // interface, but includes a stall signal (`o_busy`), and the input/output
    // polarities are swapped for obvious reasons.
    //
    // The CPU should use this as a stall signal for both instruction fetch
    // (IF) and memory (MEM) stages, from the instruction or data cache
    // respectively. If a memory request is made (`i_req_ren` for instruction
    // cache, or either `i_req_ren` or `i_req_wen` for data cache), this
    // should be asserted *combinationally* if the request results in a cache
    // miss.
    //
    // In case of a cache miss, the CPU must stall the respective pipeline
    // stage and deassert ren/wen on subsequent cycles, until the cache
    // deasserts `o_busy` to indicate it has serviced the cache miss. However,
    // the CPU must keep the other request lines constant. For example, the
    // CPU should not change the request address while stalling.
    output wire        o_busy,
    // 32-bit read/write address to access from the cache. This should be
    // 32-bit aligned (i.e. the two LSBs should be zero). See `i_req_mask` for
    // how to perform half-word and byte accesses to unaligned addresses.
    input  wire [31:0] i_req_addr,
    // When asserted, the cache should perform a read at the aligned address
    // specified by `i_req_addr` and return the 32-bit word at that address,
    // either immediately (i.e. combinationally) on a cache hit, or
    // synchronously on a cache miss. It is illegal to assert this and
    // `i_dmem_wen` on the same cycle.
    input  wire        i_req_ren,
    // When asserted, the cache should perform a write at the aligned address
    // specified by `i_req_addr` with the 32-bit word provided in
    // `o_req_wdata` (specified by the mask). This is necessarily synchronous,
    // but may either happen on the next clock edge (on a cache hit) or after
    // multiple cycles of latency (cache miss). As a write-back, write-allocate
    // cache, writes update the cache immediately and write dirty lines back to
    // memory upon eviction.
    // It is illegal to assert this and `i_dmem_ren` on the same cycle.
    input  wire        i_req_wen,
    // The memory interface expects word (32 bit) aligned addresses. However,
    // the processor supports byte and half-word loads and stores at unaligned and
    // 16-bit aligned addresses, respectively. To support this, the access
    // mask specifies which bytes within the 32-bit word are actually read
    // from or written to memory.
    input  wire [ 3:0] i_req_mask,
    // The 32-bit word to write to memory, if the request is a write
    // (i_req_wen is asserted). Only the bytes corresponding to set bits in
    // the mask should be written into the cache (and to backing memory
    // on writeback).
    input  wire [31:0] i_req_wdata,
    // The 32-bit data word read from memory on a read request.
    output wire [31:0] o_res_rdata
);
    // 16 sets * 4 ways per set * 16 bytes per way = 1K cache
    localparam O       = 4;
    localparam S       = 4;
    localparam DEPTH   = 1 << S;
    localparam W       = 4;
    localparam T       = 32 - O - S;
    localparam D       = (1 << O) >> 2;
    localparam VC_TAGW = T + S; // Full set+tag identity for global 2-entry victim cache

    wire [T - 1:0] tag_in    = i_req_addr[31:8];
    wire [S - 1:0] set_in    = i_req_addr[7:4];
    wire [    1:0] offset_in = i_req_addr[3:2];

    reg [31:0] datas0 [DEPTH - 1:0][D - 1:0];
    reg [31:0] datas1 [DEPTH - 1:0][D - 1:0];
    reg [31:0] datas2 [DEPTH - 1:0][D - 1:0];
    reg [31:0] datas3 [DEPTH - 1:0][D - 1:0];

    reg [T - 1:0] tags0 [DEPTH - 1:0];
    reg [T - 1:0] tags1 [DEPTH - 1:0];
    reg [T - 1:0] tags2 [DEPTH - 1:0];
    reg [T - 1:0] tags3 [DEPTH - 1:0];

    reg [3:0] dirty     [DEPTH - 1:0];
    reg [3:0] valid     [DEPTH - 1:0];
    reg [1:0] level0    [DEPTH - 1:0]; // 2'b00 = top (newest)
    reg [1:0] level1    [DEPTH - 1:0];
    reg [1:0] level2    [DEPTH - 1:0];
    reg [1:0] pop_level [DEPTH - 1:0]; // 2'b11 = bottom of stack (oldest / pop)

    // Global 2-entry victim cache (32 bytes total: 2 lines * 4 words * 4 bytes)
    reg [31:0]          vc_datas0 [D - 1:0];
    reg [31:0]          vc_datas1 [D - 1:0];
    reg [VC_TAGW - 1:0] vc_tags0;
    reg [VC_TAGW - 1:0] vc_tags1;
    reg                 vc_dirty0, vc_dirty1;
    reg                 vc_valid0, vc_valid1;
    reg                 vc_nru;

    localparam [3:0]
        IDLE       = 4'b0001,
        LOAD_CACHE = 4'b0010,
        STORE_WORD = 4'b0100,
        SWAP_VC    = 4'b1000;

    // {ren, wen, hit, vc_hit}. An L1 hit ignores vc_hit, so both values are
    // listed at the case. A '?' in a constant is a Z bit, and the SkyWater
    // area mapper does not finish on the tri-state that creates.
    localparam [3:0]
        REQ_READ_HIT      = 4'b1010,
        REQ_WRITE_HIT     = 4'b0110,
        SWAP_VC_READ_HIT  = 4'b1001,
        SWAP_VC_WRITE_HIT = 4'b0101,
        REQ_READ_MISS     = 4'b1000,
        REQ_WRITE_MISS    = 4'b0100;

    reg [3:0] state, next_state;
    reg [1:0] swap_cnt;
    reg [31:0] swap_read_data;
    reg [2:0] req_cnt;
    reg [1:0] resp_cnt;

    reg [1:0] wb_cnt;

    reg       req_is_write;
    reg [1:0] miss_way;
    reg       miss_dirty;
    reg       miss_valid;
    reg [T-1:0] evicted_tag;
    reg       vc_target_way;
    reg       write_back_time;
    reg       post_miss_release;

    reg           req_inc;
    reg           resp_inc;
    reg           wb_inc;
    reg           assert_write_back;
    reg           clear_write_back;
    reg           write_enable_to_cache;
    reg           write_enable_to_vc_cache;
    reg           push_level_only;
    wire [1:0] target_word = (state == LOAD_CACHE) ? resp_cnt :
                             (state == SWAP_VC) ? swap_cnt : offset_in;

    reg [31:0] write_data;
    reg [31:0] vc_write_data;
    reg [    3:0] next_valid;
    reg [    3:0] next_dirty;
    reg [    1:0] next_level_0, next_level_1, next_level_2, next_pop_level;

    reg               next_vc_valid0, next_vc_valid1;
    reg               next_vc_dirty0, next_vc_dirty1;
    reg               next_vc_nru;

    wire [1:0] ram_wr_addr = target_word;

    // One read port per array. target_word is offset_in except during a
    // fill or a victim swap, which walk the line a word at a time.
    wire [31:0]    datas0_tw_w = datas0[set_in][target_word];
    wire [31:0]    datas1_tw_w = datas1[set_in][target_word];
    wire [31:0]    datas2_tw_w = datas2[set_in][target_word];
    wire [31:0]    datas3_tw_w = datas3[set_in][target_word];
    wire [T - 1:0] tags0_w     = tags0[set_in];
    wire [T - 1:0] tags1_w     = tags1[set_in];
    wire [T - 1:0] tags2_w     = tags2[set_in];
    wire [T - 1:0] tags3_w     = tags3[set_in];

    wire [VC_TAGW - 1:0] addr_full_tag = {tag_in, set_in};

    wire [31:0]          vc_datas0_w    = vc_datas0[offset_in];
    wire [31:0]          vc_datas1_w    = vc_datas1[offset_in];
    wire [31:0]          vc_datas0_wb_w = vc_datas0[wb_cnt];
    wire [31:0]          vc_datas1_wb_w = vc_datas1[wb_cnt];
    wire [31:0]          vc_datas0_tw_w = vc_datas0[target_word];
    wire [31:0]          vc_datas1_tw_w = vc_datas1[target_word];
    wire [VC_TAGW - 1:0] vc_tags0_w     = vc_tags0;
    wire [VC_TAGW - 1:0] vc_tags1_w     = vc_tags1;

    wire hit_way_0 = valid[set_in][0] && (tags0_w == tag_in);
    wire hit_way_1 = valid[set_in][1] && (tags1_w == tag_in);
    wire hit_way_2 = valid[set_in][2] && (tags2_w == tag_in);
    wire hit_way_3 = valid[set_in][3] && (tags3_w == tag_in);
    wire [1:0] hit_way = hit_way_0 ? 2'b00 :
                         hit_way_1 ? 2'b01 :
                         hit_way_2 ? 2'b10 : 2'b11;

    // VC HIT STUFF
    wire vc_hit_way0    = vc_valid0 && (vc_tags0_w == addr_full_tag);
    wire vc_hit_way1    = vc_valid1 && (vc_tags1_w == addr_full_tag);
    wire vc_hit         = vc_hit_way0 || vc_hit_way1;
    wire vc_hitway      = vc_hit_way1;
    wire vc_replace_way = !vc_valid0 ? 1'b0 :
                          !vc_valid1 ? 1'b1 : vc_nru;

    wire hit         = hit_way_0 || hit_way_1 || hit_way_2 || hit_way_3;
    wire miss        = !hit;
    wire reqs_done   = req_cnt[2];
    wire resp_done   = (resp_cnt == 2'b11);
    wire wb_done = (wb_cnt == 2'b11) && i_mem_ready;

    // Pop/evict any invalid way first, otherwise pop the bottom of the stack (2'b11)
    wire [1:0] pop_way = !valid[set_in][0]         ? 2'b00 :
                         !valid[set_in][1]         ? 2'b01 :
                         !valid[set_in][2]         ? 2'b10 :
                         !valid[set_in][3]         ? 2'b11 :
                         (level0[set_in] == 2'b11) ? 2'b00 :
                         (level1[set_in] == 2'b11) ? 2'b01 :
                         (level2[set_in] == 2'b11) ? 2'b10 : 2'b11;

    wire [1:0] pop_way_level = (pop_way == 2'b00) ? level0[set_in] :
                               (pop_way == 2'b01) ? level1[set_in] :
                               (pop_way == 2'b10) ? level2[set_in] : pop_level[set_in];

    wire pop_valid = valid[set_in][pop_way];
    wire pop_dirty = pop_valid && dirty[set_in][pop_way];

    wire [1:0] push_way = (state == IDLE) ? hit_way : miss_way;

    wire [1:0] push_level = (push_way == 2'b00) ? level0[set_in] :
                            (push_way == 2'b01) ? level1[set_in] :
                            (push_way == 2'b10) ? level2[set_in] : pop_level[set_in];

    wire [1:0] store_way = (state == IDLE) ? hit_way : miss_way;

    wire [31:0] old_word = (store_way == 2'b00) ? datas0_tw_w :
                           (store_way == 2'b01) ? datas1_tw_w :
                           (store_way == 2'b10) ? datas2_tw_w :
                                                  datas3_tw_w;

    wire [31:0] vc_hit_word = vc_hitway ? vc_datas1_w : vc_datas0_w;

    wire [31:0] swap_word = vc_target_way ? vc_datas1_tw_w : vc_datas0_tw_w;
    wire [31:0] write_base_word = (state == SWAP_VC) ? swap_word : old_word;

    wire [31:0] masked_data = {
        i_req_mask[3] ? i_req_wdata[31:24] : write_base_word[31:24],
        i_req_mask[2] ? i_req_wdata[23:16] : write_base_word[23:16],
        i_req_mask[1] ? i_req_wdata[15:8]  : write_base_word[15:8],
        i_req_mask[0] ? i_req_wdata[7:0]   : write_base_word[7:0]
    };

    // Victim cache eviction signals (driven by latched vc_target_way during writeback)
    wire [VC_TAGW - 1:0] vc_eviction_full_tag = (vc_target_way == 1'b0) ? vc_tags0_w : vc_tags1_w;
    wire [31:0]          vc_eviction_addr     = {vc_eviction_full_tag, wb_cnt, 2'b00};
    wire [31:0]          vc_eviction_data     = (vc_target_way == 1'b0) ? vc_datas0_wb_w : vc_datas1_wb_w;
    // IDLE must inspect the prospective victim, not the previous latched target.
    wire vc_replace_dirty = vc_replace_way ? (vc_valid1 && vc_dirty1) :
                                              (vc_valid0 && vc_dirty0);

    wire [31:0] l1_swap_word = (miss_way == 2'b00) ? datas0_tw_w :
                               (miss_way == 2'b01) ? datas1_tw_w :
                               (miss_way == 2'b10) ? datas2_tw_w : datas3_tw_w;

    wire [VC_TAGW - 1:0] l1_pop_full_tag = {
        (pop_way == 2'b00) ? tags0_w :
        (pop_way == 2'b01) ? tags1_w :
        (pop_way == 2'b10) ? tags2_w : tags3_w,
        set_in
    };

    // Single shared 32-bit write bus; only the selected way is written.
    wire [1:0] write_way = (state == IDLE) ? hit_way : miss_way;
    wire [3:0] write_way_en;
    assign write_way_en[0] = !i_rst && write_enable_to_cache && (write_way == 2'd0);
    assign write_way_en[1] = !i_rst && write_enable_to_cache && (write_way == 2'd1);
    assign write_way_en[2] = !i_rst && write_enable_to_cache && (write_way == 2'd2);
    assign write_way_en[3] = !i_rst && write_enable_to_cache && (write_way == 2'd3);
    // On a swap the old L1 word is read before the clock edge and
    // transferred to the victim entry at the same edge as the L1 write.
    // Keep tags unchanged until the last swapped word.
    wire tag_commit = (state == LOAD_CACHE) || (state == SWAP_VC && swap_cnt == 2'd3);
    wire vc_tag_commit = (state == LOAD_CACHE) || (state == SWAP_VC && swap_cnt == 2'd3);
    always @(posedge i_clk) begin
        if (write_way_en[0]) begin
            datas0[set_in][ram_wr_addr] <= write_data;
            if (tag_commit) tags0[set_in] <= tag_in;
        end
        if (write_way_en[1]) begin
            datas1[set_in][ram_wr_addr] <= write_data;
            if (tag_commit) tags1[set_in] <= tag_in;
        end
        if (write_way_en[2]) begin
            datas2[set_in][ram_wr_addr] <= write_data;
            if (tag_commit) tags2[set_in] <= tag_in;
        end
        if (write_way_en[3]) begin
            datas3[set_in][ram_wr_addr] <= write_data;
            if (tag_commit) tags3[set_in] <= tag_in;
        end
        if (!i_rst && write_enable_to_vc_cache && (vc_target_way == 1'b0)) begin
            vc_datas0[ram_wr_addr] <= vc_write_data;
            if (vc_tag_commit) vc_tags0 <= {evicted_tag, set_in};
        end
        if (!i_rst && write_enable_to_vc_cache && (vc_target_way == 1'b1)) begin
            vc_datas1[ram_wr_addr] <= vc_write_data;
            if (vc_tag_commit) vc_tags1 <= {evicted_tag, set_in};
        end
    end

    genvar g_idx;
    generate
        for (g_idx = 0; g_idx < DEPTH; g_idx = g_idx + 1) begin : gen_meta_sets
            always @(posedge i_clk) begin
                if (i_rst) begin
                    valid[g_idx]     <= 4'b0000;
                    dirty[g_idx]     <= 4'b0000;
                    level0[g_idx]    <= 2'b00;
                    level1[g_idx]    <= 2'b01;
                    level2[g_idx]    <= 2'b10;
                    pop_level[g_idx] <= 2'b11;
                end else if (write_enable_to_cache && (g_idx == set_in)) begin
                    valid[g_idx]     <= next_valid;
                    dirty[g_idx]     <= next_dirty;
                    level0[g_idx]    <= next_level_0;
                    level1[g_idx]    <= next_level_1;
                    level2[g_idx]    <= next_level_2;
                    pop_level[g_idx] <= next_pop_level;
                end else if (push_level_only && (g_idx == set_in)) begin
                    level0[g_idx]    <= next_level_0;
                    level1[g_idx]    <= next_level_1;
                    level2[g_idx]    <= next_level_2;
                    pop_level[g_idx] <= next_pop_level;
                end
            end
        end
    endgenerate

    always @(posedge i_clk) begin
        if (i_rst) begin
            vc_valid0 <= 1'b0;
            vc_valid1 <= 1'b0;
            vc_dirty0 <= 1'b0;
            vc_dirty1 <= 1'b0;
            vc_nru    <= 1'b0;
        end else if (write_enable_to_vc_cache) begin
            vc_valid0 <= next_vc_valid0;
            vc_valid1 <= next_vc_valid1;
            vc_dirty0 <= next_vc_dirty0;
            vc_dirty1 <= next_vc_dirty1;
            vc_nru    <= next_vc_nru;
        end
    end

    // Word of a line fill whose offset matches the CPU request. Captured
    // as that beat returns, so the completing cycle does not need a second
    // read port at offset_in.
    reg [31:0] fill_rdata;
    reg [31:0] mem_addr_r;
    reg        mem_ren_r;
    reg        mem_wen_r;
    reg [31:0] mem_wdata_r;
    reg        busy_r;
    reg [31:0] res_rdata_r;

    assign o_mem_addr  = mem_addr_r;
    assign o_mem_ren   = !i_rst && mem_ren_r;
    assign o_mem_wen   = !i_rst && mem_wen_r;
    assign o_mem_wdata = mem_wdata_r;
    assign o_busy      = !i_rst && busy_r;
    assign o_res_rdata = res_rdata_r;

    wire capture_swap = (state == IDLE) && !post_miss_release && (i_req_ren || i_req_wen) && miss && vc_hit;
    wire capture_miss = (state == IDLE) && !post_miss_release && (i_req_ren || i_req_wen) && miss && !vc_hit;

    always @(posedge i_clk) begin
        if (i_rst) begin
            state             <= IDLE;
            req_cnt           <= 3'b000;
            resp_cnt          <= 2'b00;

            wb_cnt            <= 2'b00;
            swap_cnt          <= 2'b00;
            swap_read_data    <= 32'b0;

            req_is_write      <= 1'b0;
            miss_way          <= 2'b00;
            miss_dirty        <= 1'b0;
            miss_valid        <= 1'b0;
            evicted_tag       <= {T{1'b0}};
            vc_target_way     <= 1'b0;
            write_back_time   <= 1'b0;
            post_miss_release <= 1'b0;
            fill_rdata        <= 32'b0;
        end else begin
            state <= next_state;
            swap_cnt <= (state == SWAP_VC) ? swap_cnt + 2'b01 : 2'b00;
            if (capture_swap) swap_read_data <= vc_hit_word;

            write_back_time <= assert_write_back ? 1'b1 :
                               clear_write_back  ? 1'b0 : write_back_time;

            req_is_write  <= (capture_miss || capture_swap) ? i_req_wen      : req_is_write;
            miss_way      <= (capture_miss || capture_swap) ? pop_way        : miss_way;
            miss_dirty    <= (capture_miss || capture_swap) ? pop_dirty      : miss_dirty;
            miss_valid    <= (capture_miss || capture_swap) ? pop_valid      : miss_valid;
            evicted_tag   <= (capture_miss || capture_swap) ? l1_pop_full_tag[VC_TAGW-1:S] : evicted_tag;
            vc_target_way <= capture_swap ? vc_hitway :
                             capture_miss ? vc_replace_way : vc_target_way;

            post_miss_release <= (state == STORE_WORD) && !write_back_time && (next_state == IDLE);

            if (state == LOAD_CACHE) begin
                req_cnt    <= req_inc ? (req_cnt + 3'b001) : req_cnt;
                resp_cnt   <= resp_inc ? (resp_cnt + 2'b01) : resp_cnt;
                if (i_mem_valid && ((req_cnt > {1'b0, resp_cnt}) || req_inc) && (resp_cnt == offset_in))
                    fill_rdata <= i_mem_rdata;

            end else begin
                req_cnt    <= 3'b000;
                resp_cnt   <= 2'b00;

            end

            if (state == STORE_WORD && write_back_time) begin
                if (i_mem_ready) begin
                    wb_cnt <= wb_cnt + 2'b01;
                end
            end else begin
                wb_cnt        <= 2'b00;

            end
        end
    end

    always @(*) begin
        next_state               = state;
        req_inc                  = 1'b0;
        resp_inc                 = 1'b0;
        wb_inc                   = 1'b0;
        assert_write_back        = 1'b0;
        clear_write_back         = 1'b0;
        write_enable_to_cache    = 1'b0;
        write_enable_to_vc_cache = 1'b0;
        push_level_only          = 1'b0;

        write_data = 32'b0;
        vc_write_data = 32'b0;
        next_valid     = valid[set_in];
        next_dirty     = dirty[set_in];
        next_level_0   = level0[set_in];
        next_level_1   = level1[set_in];
        next_level_2   = level2[set_in];
        next_pop_level = pop_level[set_in];

        next_vc_valid0 = vc_valid0;
        next_vc_valid1 = vc_valid1;
        next_vc_dirty0 = vc_dirty0;
        next_vc_dirty1 = vc_dirty1;
        next_vc_nru    = vc_nru;

        busy_r      = 1'b0;
        res_rdata_r = hit_way_0 ? datas0_tw_w :
                      hit_way_1 ? datas1_tw_w :
                      hit_way_2 ? datas2_tw_w :
                      hit_way_3 ? datas3_tw_w : 32'b0;
        mem_addr_r  = 32'b0;
        mem_ren_r   = 1'b0;
        mem_wen_r   = 1'b0;
        mem_wdata_r = 32'b0;

        case (state)
            IDLE: begin
                next_state = IDLE;
                case ({i_req_ren && !post_miss_release, i_req_wen && !post_miss_release, hit, vc_hit})
                    REQ_READ_HIT, 4'b1011: begin
                        busy_r          = 1'b0;
                        push_level_only = 1'b1;
                        next_level_0    = (push_way == 2'b00)             ? 2'b00 :
                                          (level0[set_in] < push_level)    ? (level0[set_in] + 2'b01)    : level0[set_in];
                        next_level_1    = (push_way == 2'b01)             ? 2'b00 :
                                          (level1[set_in] < push_level)    ? (level1[set_in] + 2'b01)    : level1[set_in];
                        next_level_2    = (push_way == 2'b10)             ? 2'b00 :
                                          (level2[set_in] < push_level)    ? (level2[set_in] + 2'b01)    : level2[set_in];
                        next_pop_level  = (push_way == 2'b11)             ? 2'b00 :
                                          (pop_level[set_in] < push_level) ? (pop_level[set_in] + 2'b01) : pop_level[set_in];
                    end

                    REQ_WRITE_HIT, 4'b0111: begin
                        // Write-back: update L1 line and mark dirty in one cycle without external write
                        busy_r                = 1'b0;
                        write_enable_to_cache = 1'b1;
                        write_data = masked_data;

                        next_dirty[0]  = hit_way_0 ? 1'b1 : dirty[set_in][0];
                        next_dirty[1]  = hit_way_1 ? 1'b1 : dirty[set_in][1];
                        next_dirty[2]  = hit_way_2 ? 1'b1 : dirty[set_in][2];
                        next_dirty[3]  = hit_way_3 ? 1'b1 : dirty[set_in][3];
                        next_level_0   = (push_way == 2'b00)             ? 2'b00 :
                                         (level0[set_in] < push_level)    ? (level0[set_in] + 2'b01)    : level0[set_in];
                        next_level_1   = (push_way == 2'b01)             ? 2'b00 :
                                         (level1[set_in] < push_level)    ? (level1[set_in] + 2'b01)    : level1[set_in];
                        next_level_2   = (push_way == 2'b10)             ? 2'b00 :
                                         (level2[set_in] < push_level)    ? (level2[set_in] + 2'b01)    : level2[set_in];
                        next_pop_level = (push_way == 2'b11)             ? 2'b00 :
                                         (pop_level[set_in] < push_level) ? (pop_level[set_in] + 2'b01) : pop_level[set_in];
                        next_state     = IDLE;
                    end

                    SWAP_VC_READ_HIT, SWAP_VC_WRITE_HIT: begin
                        busy_r = 1'b1;
                        next_state = SWAP_VC;
                    end

                    REQ_READ_MISS, REQ_WRITE_MISS: begin
                        busy_r            = 1'b1;
                        assert_write_back = pop_valid && vc_replace_dirty;
                        next_state        = (pop_valid && vc_replace_dirty) ? STORE_WORD : LOAD_CACHE;
                    end

                    default: begin
                    end
                endcase
            end

            LOAD_CACHE: begin
                busy_r     = 1'b1;
                mem_addr_r = {tag_in, set_in, req_cnt[1:0], 2'b00};

                case ({reqs_done, i_mem_ready})
                    2'b01: begin
                        mem_ren_r = 1'b1;
                        req_inc   = 1'b1;
                    end
                    default: begin
                        mem_ren_r = 1'b0;
                        req_inc   = 1'b0;
                    end
                endcase

                case (i_mem_valid && ((req_cnt > {1'b0, resp_cnt}) || req_inc))
                    1'b1: begin
                        resp_inc                 = 1'b1;
                        write_enable_to_cache    = 1'b1;
                        write_enable_to_vc_cache = miss_valid;
                        write_data = i_mem_rdata;
                        vc_write_data = l1_swap_word;

                        // Evict L1 miss_way line into VC vc_target_way word-by-word before overwriting L1

                        next_vc_valid0 = (vc_target_way == 1'b0) ? resp_done : vc_valid0;
                        next_vc_valid1 = (vc_target_way == 1'b1) ? resp_done : vc_valid1;

                        next_vc_dirty0 = (vc_target_way == 1'b0) ? miss_dirty : vc_dirty0;
                        next_vc_dirty1 = (vc_target_way == 1'b1) ? miss_dirty : vc_dirty1;

                        next_vc_nru = (resp_done && miss_valid) ? ~vc_target_way : vc_nru;

                        next_valid[0]  = (miss_way == 2'b00) ? resp_done : valid[set_in][0];
                        next_valid[1]  = (miss_way == 2'b01) ? resp_done : valid[set_in][1];
                        next_valid[2]  = (miss_way == 2'b10) ? resp_done : valid[set_in][2];
                        next_valid[3]  = (miss_way == 2'b11) ? resp_done : valid[set_in][3];

                        next_dirty[0]  = (miss_way == 2'b00) ? 1'b0 : dirty[set_in][0];
                        next_dirty[1]  = (miss_way == 2'b01) ? 1'b0 : dirty[set_in][1];
                        next_dirty[2]  = (miss_way == 2'b10) ? 1'b0 : dirty[set_in][2];
                        next_dirty[3]  = (miss_way == 2'b11) ? 1'b0 : dirty[set_in][3];

                        next_level_0   = resp_done ? ((push_way == 2'b00) ? 2'b00 : (level0[set_in] < push_level)    ? (level0[set_in] + 2'b01)    : level0[set_in])    : level0[set_in];
                        next_level_1   = resp_done ? ((push_way == 2'b01) ? 2'b00 : (level1[set_in] < push_level)    ? (level1[set_in] + 2'b01)    : level1[set_in])    : level1[set_in];
                        next_level_2   = resp_done ? ((push_way == 2'b10) ? 2'b00 : (level2[set_in] < push_level)    ? (level2[set_in] + 2'b01)    : level2[set_in])    : level2[set_in];
                        next_pop_level = resp_done ? ((push_way == 2'b11) ? 2'b00 : (pop_level[set_in] < push_level) ? (pop_level[set_in] + 2'b01) : pop_level[set_in]) : pop_level[set_in];

                        busy_r      = !(resp_done && !req_is_write);
                        res_rdata_r = (resp_done && !req_is_write) ?
                                      ((offset_in == 2'b11) ? i_mem_rdata : fill_rdata) :
                                      32'b0;
                        next_state  = resp_done ? (req_is_write ? STORE_WORD : IDLE) : LOAD_CACHE;
                    end

                    default: begin
                    end
                endcase
            end

            SWAP_VC: begin
                busy_r = (swap_cnt != 2'd3);
                write_enable_to_cache = 1'b1;
                write_enable_to_vc_cache = 1'b1;
                write_data = (req_is_write && (swap_cnt == offset_in)) ? masked_data : swap_word;
                vc_write_data = l1_swap_word;
                res_rdata_r = swap_read_data;
                next_state = (swap_cnt == 2'd3) ? IDLE : SWAP_VC;
                case (swap_cnt)
                    2'd3: begin
                        next_valid[0] = (miss_way == 2'd0) ? 1'b1 : valid[set_in][0];
                        next_dirty[0] = (miss_way == 2'd0) ? (req_is_write || (vc_target_way ? vc_dirty1 : vc_dirty0)) : dirty[set_in][0];
                        next_valid[1] = (miss_way == 2'd1) ? 1'b1 : valid[set_in][1];
                        next_dirty[1] = (miss_way == 2'd1) ? (req_is_write || (vc_target_way ? vc_dirty1 : vc_dirty0)) : dirty[set_in][1];
                        next_valid[2] = (miss_way == 2'd2) ? 1'b1 : valid[set_in][2];
                        next_dirty[2] = (miss_way == 2'd2) ? (req_is_write || (vc_target_way ? vc_dirty1 : vc_dirty0)) : dirty[set_in][2];
                        next_valid[3] = (miss_way == 2'd3) ? 1'b1 : valid[set_in][3];
                        next_dirty[3] = (miss_way == 2'd3) ? (req_is_write || (vc_target_way ? vc_dirty1 : vc_dirty0)) : dirty[set_in][3];
                        next_level_0 = (miss_way == 2'd0) ? 2'b00 : (level0[set_in] < push_level) ? (level0[set_in] + 2'b01) : level0[set_in];
                        next_level_1 = (miss_way == 2'd1) ? 2'b00 : (level1[set_in] < push_level) ? (level1[set_in] + 2'b01) : level1[set_in];
                        next_level_2 = (miss_way == 2'd2) ? 2'b00 : (level2[set_in] < push_level) ? (level2[set_in] + 2'b01) : level2[set_in];
                        next_pop_level = (miss_way == 2'd3) ? 2'b00 : (pop_level[set_in] < push_level) ? (pop_level[set_in] + 2'b01) : pop_level[set_in];
                        next_vc_valid0 = !vc_target_way ? miss_valid : vc_valid0;
                        next_vc_valid1 = vc_target_way ? miss_valid : vc_valid1;
                        next_vc_dirty0 = !vc_target_way ? miss_dirty : vc_dirty0;
                        next_vc_dirty1 = vc_target_way ? miss_dirty : vc_dirty1;
                        next_vc_nru = ~vc_target_way;
                    end
                    default: begin end
                endcase
            end

            STORE_WORD: begin
                busy_r = 1'b1;

                case (write_back_time)
                    1'b1: begin
                        mem_wen_r        = i_mem_ready;
                        mem_addr_r       = vc_eviction_addr;
                        mem_wdata_r      = vc_eviction_data;
                        wb_inc           = i_mem_ready;
                        clear_write_back = wb_done;
                        next_state       = wb_done ? LOAD_CACHE : STORE_WORD;
                    end

                    default: begin
                        write_enable_to_cache = 1'b1;
                        write_data = masked_data;
                        next_state            = IDLE;

                        next_dirty[0]  = (miss_way == 2'b00) ? 1'b1 : dirty[set_in][0];
                        next_dirty[1]  = (miss_way == 2'b01) ? 1'b1 : dirty[set_in][1];
                        next_dirty[2]  = (miss_way == 2'b10) ? 1'b1 : dirty[set_in][2];
                        next_dirty[3]  = (miss_way == 2'b11) ? 1'b1 : dirty[set_in][3];
                        next_level_0   = (push_way == 2'b00)             ? 2'b00 :
                                         (level0[set_in] < push_level)    ? (level0[set_in] + 2'b01)    : level0[set_in];
                        next_level_1   = (push_way == 2'b01)             ? 2'b00 :
                                         (level1[set_in] < push_level)    ? (level1[set_in] + 2'b01)    : level1[set_in];
                        next_level_2   = (push_way == 2'b10)             ? 2'b00 :
                                         (level2[set_in] < push_level)    ? (level2[set_in] + 2'b01)    : level2[set_in];
                        next_pop_level = (push_way == 2'b11)             ? 2'b00 :
                                         (pop_level[set_in] < push_level) ? (pop_level[set_in] + 2'b01) : pop_level[set_in];
                    end
                endcase
            end

            default: begin
                next_state = IDLE;
            end
        endcase
    end
endmodule

`default_nettype wire