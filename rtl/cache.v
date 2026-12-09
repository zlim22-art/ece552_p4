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
    // multiple cycles of latency (cache miss). As the cache is write-through
    // and write-allocate, writes must be applied to both the cache and
    // underlying memory.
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
    // the mask should be written into the cache (and to backing memory).
    input  wire [31:0] i_req_wdata,
    // THe 32-bit data word read from memory on a read request.
    output wire [31:0] o_res_rdata
);
    // 16 sets * 4 ways per set * 16 bytes per way = 1K cache
    localparam O          = 4;
    localparam S          = 4;
    localparam DEPTH      = 1 << S;
    localparam W          = 4;
    localparam T          = 32 - O - S;
    localparam D          = (1 << O) >> 2;
    localparam FULL_TAG_W = T + S; // 28-bit line address {tag, set}

    wire [T - 1:0]          tag_in      = i_req_addr[31:8];
    wire [S - 1:0]          set_in      = i_req_addr[7:4];
    wire [    1:0]          offset_in   = i_req_addr[3:2];
    wire [FULL_TAG_W - 1:0] full_tag_in = i_req_addr[31:4];

    reg [31:0] datas0 [DEPTH - 1:0][D - 1:0];
    reg [31:0] datas1 [DEPTH - 1:0][D - 1:0];
    reg [31:0] datas2 [DEPTH - 1:0][D - 1:0];
    reg [31:0] datas3 [DEPTH - 1:0][D - 1:0];

    reg [T - 1:0] tags0 [DEPTH - 1:0];
    reg [T - 1:0] tags1 [DEPTH - 1:0];
    reg [T - 1:0] tags2 [DEPTH - 1:0];
    reg [T - 1:0] tags3 [DEPTH - 1:0];

    // 2-entry fully associative victim cache (4 words per entry)
    reg [31:0]             vc_datas0 [0:D - 1];
    reg [31:0]             vc_datas1 [0:D - 1];
    reg [FULL_TAG_W - 1:0] vc_tag0;
    reg [FULL_TAG_W - 1:0] vc_tag1;
    reg [1:0]              vc_valid;
    reg [1:0]              vc_dirty;
    reg                    vc_lru; // 0 = way 0 is LRU, 1 = way 1 is LRU

    // Write-back buffer for dirty line evicted from the victim cache
    reg [31:0]             wb_data_buf [0:D - 1];
    reg [FULL_TAG_W - 1:0] wb_tag_buf;

    reg [3:0] dirty     [DEPTH - 1:0];
    reg [3:0] valid     [DEPTH - 1:0];
    reg [1:0] level0    [DEPTH - 1:0];
    reg [1:0] level1    [DEPTH - 1:0];
    reg [1:0] level2    [DEPTH - 1:0];
    reg [1:0] pop_level [DEPTH - 1:0];

    localparam [3:0]
        IDLE       = 4'b0001,
        SWAP_VC    = 4'b0010,
        LOAD_CACHE = 4'b0100,
        STORE_WORD = 4'b1000;

    localparam [2:0]
        REQ_READ_HIT   = 3'b101,
        REQ_WRITE_HIT  = 3'b011,
        REQ_READ_MISS  = 3'b100,
        REQ_WRITE_MISS = 3'b010;

    reg [3:0] state, next_state;
    reg [2:0] req_cnt;      // 3'b000..3'b100: counts read requests issued to memory
    reg [1:0] resp_cnt;     // 2'b00..2'b11: counts returning words written to cache
    reg [1:0] wb_cnt;       // 2'b00..2'b11: counts dirty words flushed in STORE_WORD
    reg       req_is_write;
    reg [1:0] miss_way;
    reg       vc_hit_way_r;
    reg       write_back_time;
    reg       post_miss_release;

    reg           req_inc;
    reg           resp_inc;
    reg           wb_inc;
    reg           assert_write_back;
    reg           clear_write_back;
    reg           write_enable_to_cache;
    reg           push_level_only;
    reg           vc_swap_en;
    reg           vc_push_en;
    reg [    1:0] target_word;

    reg [   31:0] next_data_0, next_data_1, next_data_2, next_data_3;
    reg [T - 1:0] next_tag_0,  next_tag_1,  next_tag_2,  next_tag_3;
    reg [    3:0] next_valid;
    reg [    3:0] next_dirty;
    reg [    1:0] next_level_0, next_level_1, next_level_2, next_pop_level;

    wire [1:0] ram_wr_addr = target_word;

    wire [31:0]    datas0_w    = datas0[set_in][offset_in];
    wire [31:0]    datas1_w    = datas1[set_in][offset_in];
    wire [31:0]    datas2_w    = datas2[set_in][offset_in];
    wire [31:0]    datas3_w    = datas3[set_in][offset_in];
    wire [31:0]    datas0_tw_w = datas0[set_in][target_word];
    wire [31:0]    datas1_tw_w = datas1[set_in][target_word];
    wire [31:0]    datas2_tw_w = datas2[set_in][target_word];
    wire [31:0]    datas3_tw_w = datas3[set_in][target_word];
    wire [T - 1:0] tags0_w     = tags0[set_in];
    wire [T - 1:0] tags1_w     = tags1[set_in];
    wire [T - 1:0] tags2_w     = tags2[set_in];
    wire [T - 1:0] tags3_w     = tags3[set_in];

    // Victim cache hit detection
    wire vc_way0_hit = vc_valid[0] && (vc_tag0 == full_tag_in);
    wire vc_way1_hit = vc_valid[1] && (vc_tag1 == full_tag_in);
    wire vc_hit      = vc_way0_hit || vc_way1_hit;
    wire vc_hit_way  = vc_way1_hit; // 0 if way 0 hit, 1 if way 1 hit

    // Victim slot selected when pushing a new eviction from main cache
    wire vc_evict_way   = !vc_valid[0] ? 1'b0 :
                          !vc_valid[1] ? 1'b1 : vc_lru;
    wire vc_evict_dirty = vc_valid[vc_evict_way] && vc_dirty[vc_evict_way];

    // Main cache hit detection
    wire hit_way_0 = valid[set_in][0] && (tags0_w == tag_in);
    wire hit_way_1 = valid[set_in][1] && (tags1_w == tag_in);
    wire hit_way_2 = valid[set_in][2] && (tags2_w == tag_in);
    wire hit_way_3 = valid[set_in][3] && (tags3_w == tag_in);

    wire [1:0] hit_way = hit_way_0 ? 2'b00 :
                         hit_way_1 ? 2'b01 :
                         hit_way_2 ? 2'b10 : 2'b11;

    wire hit       = hit_way_0 || hit_way_1 || hit_way_2 || hit_way_3;
    wire miss      = !hit;
    wire reqs_done = req_cnt[2];
    wire resp_done = (resp_cnt == 2'b11);
    wire wb_done   = (wb_cnt == 2'b11);

    // Pop/evict any invalid way first, otherwise pop the bottom of the stack (2'b11)
    wire [1:0] pop_way = !valid[set_in][0]         ? 2'b00 :
                         !valid[set_in][1]         ? 2'b01 :
                         !valid[set_in][2]         ? 2'b10 :
                         !valid[set_in][3]         ? 2'b11 :
                         (level0[set_in] == 2'b11) ? 2'b00 :
                         (level1[set_in] == 2'b11) ? 2'b01 :
                         (level2[set_in] == 2'b11) ? 2'b10 : 2'b11;

    wire pop_valid = valid[set_in][pop_way];
    wire pop_dirty = pop_valid && dirty[set_in][pop_way];

    wire [T - 1:0] pop_tag = (pop_way == 2'b00) ? tags0_w :
                             (pop_way == 2'b01) ? tags1_w :
                             (pop_way == 2'b10) ? tags2_w : tags3_w;

    wire [1:0] push_way = (state == IDLE) ? hit_way : miss_way;

    wire [1:0] push_level = (push_way == 2'b00) ? level0[set_in] :
                            (push_way == 2'b01) ? level1[set_in] :
                            (push_way == 2'b10) ? level2[set_in] : pop_level[set_in];

    wire [1:0] store_way = (state == IDLE) ? hit_way : miss_way;

    wire [31:0] old_word = (store_way == 2'b00) ? datas0_w :
                           (store_way == 2'b01) ? datas1_w :
                           (store_way == 2'b10) ? datas2_w :
                                                  datas3_w;

    wire [31:0] masked_data = {
        i_req_mask[3] ? i_req_wdata[31:24] : old_word[31:24],
        i_req_mask[2] ? i_req_wdata[23:16] : old_word[23:16],
        i_req_mask[1] ? i_req_wdata[15:8]  : old_word[15:8],
        i_req_mask[0] ? i_req_wdata[7:0]   : old_word[7:0]
    };

    // Buffered dirty line write-back address and data (from victim cache eviction)
    wire [31:0] wb_addr = {wb_tag_buf, wb_cnt, 2'b00};
    wire [31:0] wb_data = wb_data_buf[wb_cnt];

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

    wire capture_miss = (state == IDLE) && !post_miss_release && (i_req_ren || i_req_wen) && miss;

    // Main cache RAM write
    always @(posedge i_clk) begin
        if (write_enable_to_cache) begin
            datas0[set_in][ram_wr_addr] <= next_data_0;
            datas1[set_in][ram_wr_addr] <= next_data_1;
            datas2[set_in][ram_wr_addr] <= next_data_2;
            datas3[set_in][ram_wr_addr] <= next_data_3;

            tags0[set_in] <= next_tag_0;
            tags1[set_in] <= next_tag_1;
            tags2[set_in] <= next_tag_2;
            tags3[set_in] <= next_tag_3;
        end
    end

    // Victim cache & write-back buffer sequential update
    integer w_i;
    always @(posedge i_clk) begin
        if (i_rst) begin
            vc_valid   <= 2'b00;
            vc_dirty   <= 2'b00;
            vc_lru     <= 1'b0;
            vc_tag0    <= {FULL_TAG_W{1'b0}};
            vc_tag1    <= {FULL_TAG_W{1'b0}};
            wb_tag_buf <= {FULL_TAG_W{1'b0}};
            for (w_i = 0; w_i < D; w_i = w_i + 1) begin
                vc_datas0[w_i]   <= 32'b0;
                vc_datas1[w_i]   <= 32'b0;
                wb_data_buf[w_i] <= 32'b0;
            end
        end else if (vc_swap_en) begin
            // Swap displaced main-cache line (pop_way) into the hitting victim way
            if (vc_hit_way == 1'b0) begin
                vc_valid[0] <= pop_valid;
                vc_dirty[0] <= pop_dirty;
                vc_tag0     <= {pop_tag, set_in};
                vc_lru      <= 1'b1;
                for (w_i = 0; w_i < D; w_i = w_i + 1) begin
                    vc_datas0[w_i] <= (pop_way == 2'b00) ? datas0[set_in][w_i] :
                                      (pop_way == 2'b01) ? datas1[set_in][w_i] :
                                      (pop_way == 2'b10) ? datas2[set_in][w_i] :
                                                           datas3[set_in][w_i];
                end
            end else begin
                vc_valid[1] <= pop_valid;
                vc_dirty[1] <= pop_dirty;
                vc_tag1     <= {pop_tag, set_in};
                vc_lru      <= 1'b0;
                for (w_i = 0; w_i < D; w_i = w_i + 1) begin
                    vc_datas1[w_i] <= (pop_way == 2'b00) ? datas0[set_in][w_i] :
                                      (pop_way == 2'b01) ? datas1[set_in][w_i] :
                                      (pop_way == 2'b10) ? datas2[set_in][w_i] :
                                                           datas3[set_in][w_i];
                end
            end
        end else if (vc_push_en && pop_valid) begin
            // Latch displaced dirty victim line into wb_buffer before overwriting
            if (vc_evict_dirty) begin
                wb_tag_buf <= (vc_evict_way == 1'b0) ? vc_tag0 : vc_tag1;
                for (w_i = 0; w_i < D; w_i = w_i + 1) begin
                    wb_data_buf[w_i] <= (vc_evict_way == 1'b0) ? vc_datas0[w_i] : vc_datas1[w_i];
                end
            end
            // Install evicted main-cache line into victim cache
            if (vc_evict_way == 1'b0) begin
                vc_valid[0] <= 1'b1;
                vc_dirty[0] <= pop_dirty;
                vc_tag0     <= {pop_tag, set_in};
                vc_lru      <= 1'b1;
                for (w_i = 0; w_i < D; w_i = w_i + 1) begin
                    vc_datas0[w_i] <= (pop_way == 2'b00) ? datas0[set_in][w_i] :
                                      (pop_way == 2'b01) ? datas1[set_in][w_i] :
                                      (pop_way == 2'b10) ? datas2[set_in][w_i] :
                                                           datas3[set_in][w_i];
                end
            end else begin
                vc_valid[1] <= 1'b1;
                vc_dirty[1] <= pop_dirty;
                vc_tag1     <= {pop_tag, set_in};
                vc_lru      <= 1'b0;
                for (w_i = 0; w_i < D; w_i = w_i + 1) begin
                    vc_datas1[w_i] <= (pop_way == 2'b00) ? datas0[set_in][w_i] :
                                      (pop_way == 2'b01) ? datas1[set_in][w_i] :
                                      (pop_way == 2'b10) ? datas2[set_in][w_i] :
                                                           datas3[set_in][w_i];
                end
            end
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
            state             <= IDLE;
            req_cnt           <= 3'b000;
            resp_cnt          <= 2'b00;
            wb_cnt            <= 2'b00;
            req_is_write      <= 1'b0;
            miss_way          <= 2'b00;
            vc_hit_way_r      <= 1'b0;
            write_back_time   <= 1'b0;
            post_miss_release <= 1'b0;
        end else begin
            state <= next_state;

            write_back_time <= assert_write_back ? 1'b1 :
                               clear_write_back  ? 1'b0 : write_back_time;

            req_is_write <= capture_miss ? i_req_wen  : req_is_write;
            miss_way     <= capture_miss ? pop_way    : miss_way;
            vc_hit_way_r <= capture_miss ? vc_hit_way : vc_hit_way_r;

            post_miss_release <= ((state == STORE_WORD) && !write_back_time && (next_state == IDLE)) ||
                                 ((state == SWAP_VC) && (next_state == IDLE));

            req_cnt  <= (state == LOAD_CACHE) ? (req_inc  ? (req_cnt  + 3'b001) : req_cnt)  : 3'b000;
            resp_cnt <= (state == LOAD_CACHE) ? (resp_inc ? (resp_cnt + 2'b01)  : resp_cnt) : 2'b00;
            wb_cnt   <= (state == STORE_WORD && write_back_time) ? (wb_inc ? (wb_cnt + 2'b01) : wb_cnt) : 2'b00;
        end
    end

    wire [31:0] vc_swap_word = (vc_hit_way_r == 1'b0) ? vc_datas0[wb_cnt] : vc_datas1[wb_cnt];
    wire        vc_swap_dirty_bit = (vc_hit_way_r == 1'b0) ? vc_dirty[0] : vc_dirty[1];
    wire [31:0] vc_swap_masked = {
        i_req_mask[3] ? i_req_wdata[31:24] : vc_swap_word[31:24],
        i_req_mask[2] ? i_req_wdata[23:16] : vc_swap_word[23:16],
        i_req_mask[1] ? i_req_wdata[15:8]  : vc_swap_word[15:8],
        i_req_mask[0] ? i_req_wdata[7:0]   : vc_swap_word[7:0]
    };

    always @(*) begin
        next_state            = state;
        req_inc               = 1'b0;
        resp_inc              = 1'b0;
        wb_inc                = 1'b0;
        assert_write_back     = 1'b0;
        clear_write_back      = 1'b0;
        write_enable_to_cache = 1'b0;
        push_level_only       = 1'b0;
        vc_swap_en            = 1'b0;
        vc_push_en            = 1'b0;

        target_word = (state == LOAD_CACHE) ? resp_cnt :
                      (state == SWAP_VC)    ? wb_cnt   : offset_in;

        next_data_0    = datas0_tw_w;
        next_data_1    = datas1_tw_w;
        next_data_2    = datas2_tw_w;
        next_data_3    = datas3_tw_w;

        next_tag_0     = tags0_w;
        next_tag_1     = tags1_w;
        next_tag_2     = tags2_w;
        next_tag_3     = tags3_w;

        next_valid     = valid[set_in];
        next_dirty     = dirty[set_in];
        next_level_0   = level0[set_in];
        next_level_1   = level1[set_in];
        next_level_2   = level2[set_in];
        next_pop_level = pop_level[set_in];

        busy_r      = 1'b0;
        res_rdata_r = hit_way_0 ? datas0_w :
                      hit_way_1 ? datas1_w :
                      hit_way_2 ? datas2_w :
                      hit_way_3 ? datas3_w : 32'b0;
        mem_addr_r  = 32'b0;
        mem_ren_r   = 1'b0;
        mem_wen_r   = 1'b0;
        mem_wdata_r = 32'b0;

        case (state)
            IDLE: begin
                next_state = IDLE;
                case ({i_req_ren && !post_miss_release, i_req_wen && !post_miss_release, hit})
                    REQ_READ_HIT: begin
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

                    REQ_WRITE_HIT: begin
                        busy_r                = 1'b0;
                        write_enable_to_cache = 1'b1;
                        next_state            = IDLE;
                        next_data_0    = hit_way_0 ? masked_data : datas0_w;
                        next_data_1    = hit_way_1 ? masked_data : datas1_w;
                        next_data_2    = hit_way_2 ? masked_data : datas2_w;
                        next_data_3    = hit_way_3 ? masked_data : datas3_w;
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
                    end

        
                    REQ_READ_MISS, REQ_WRITE_MISS: begin
                        case (vc_hit)
                            1'b1: begin
                                vc_swap_en  = 1'b1;
                                busy_r      = i_req_wen;
                                res_rdata_r = (vc_hit_way == 1'b0) ? vc_datas0[offset_in] : vc_datas1[offset_in];
                                next_state  = SWAP_VC;
                            end
                            default: begin
                                vc_push_en        = pop_valid;
                                busy_r            = 1'b1;
                                assert_write_back = pop_valid && vc_evict_dirty;
                                next_state        = (pop_valid && vc_evict_dirty) ? STORE_WORD : LOAD_CACHE;
                            end
                        endcase
                    end
                

                    default: begin
                    end
                endcase
            end

            SWAP_VC: begin
                // Copy the 4 words from the hitting victim slot into miss_way of the main cache
                busy_r                = req_is_write;
                write_enable_to_cache = 1'b1;
                wb_inc                = 1'b1;

                next_data_0 = (miss_way == 2'b00) ? ((req_is_write && (wb_cnt == offset_in)) ? vc_swap_masked : vc_swap_word) : datas0_tw_w;
                next_data_1 = (miss_way == 2'b01) ? ((req_is_write && (wb_cnt == offset_in)) ? vc_swap_masked : vc_swap_word) : datas1_tw_w;
                next_data_2 = (miss_way == 2'b10) ? ((req_is_write && (wb_cnt == offset_in)) ? vc_swap_masked : vc_swap_word) : datas2_tw_w;
                next_data_3 = (miss_way == 2'b11) ? ((req_is_write && (wb_cnt == offset_in)) ? vc_swap_masked : vc_swap_word) : datas3_tw_w;

                next_tag_0 = (miss_way == 2'b00) ? tag_in : tags0_w;
                next_tag_1 = (miss_way == 2'b01) ? tag_in : tags1_w;
                next_tag_2 = (miss_way == 2'b10) ? tag_in : tags2_w;
                next_tag_3 = (miss_way == 2'b11) ? tag_in : tags3_w;

                next_valid[0] = (miss_way == 2'b00) ? wb_done : valid[set_in][0];
                next_valid[1] = (miss_way == 2'b01) ? wb_done : valid[set_in][1];
                next_valid[2] = (miss_way == 2'b10) ? wb_done : valid[set_in][2];
                next_valid[3] = (miss_way == 2'b11) ? wb_done : valid[set_in][3];

                next_dirty[0] = (miss_way == 2'b00) ? (vc_swap_dirty_bit || req_is_write) : dirty[set_in][0];
                next_dirty[1] = (miss_way == 2'b01) ? (vc_swap_dirty_bit || req_is_write) : dirty[set_in][1];
                next_dirty[2] = (miss_way == 2'b10) ? (vc_swap_dirty_bit || req_is_write) : dirty[set_in][2];
                next_dirty[3] = (miss_way == 2'b11) ? (vc_swap_dirty_bit || req_is_write) : dirty[set_in][3];

                next_level_0   = wb_done ? ((push_way == 2'b00) ? 2'b00 : (level0[set_in] < push_level)    ? (level0[set_in] + 2'b01)    : level0[set_in])    : level0[set_in];
                next_level_1   = wb_done ? ((push_way == 2'b01) ? 2'b00 : (level1[set_in] < push_level)    ? (level1[set_in] + 2'b01)    : level1[set_in])    : level1[set_in];
                next_level_2   = wb_done ? ((push_way == 2'b10) ? 2'b00 : (level2[set_in] < push_level)    ? (level2[set_in] + 2'b01)    : level2[set_in])    : level2[set_in];
                next_pop_level = wb_done ? ((push_way == 2'b11) ? 2'b00 : (pop_level[set_in] < push_level) ? (pop_level[set_in] + 2'b01) : pop_level[set_in]) : pop_level[set_in];

                next_state = wb_done ? IDLE : SWAP_VC;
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
                        resp_inc              = 1'b1;
                        write_enable_to_cache = 1'b1;

                        next_data_0    = (miss_way == 2'b00) ? i_mem_rdata : datas0_tw_w;
                        next_data_1    = (miss_way == 2'b01) ? i_mem_rdata : datas1_tw_w;
                        next_data_2    = (miss_way == 2'b10) ? i_mem_rdata : datas2_tw_w;
                        next_data_3    = (miss_way == 2'b11) ? i_mem_rdata : datas3_tw_w;

                        next_tag_0     = (miss_way == 2'b00) ? tag_in : tags0_w;
                        next_tag_1     = (miss_way == 2'b01) ? tag_in : tags1_w;
                        next_tag_2     = (miss_way == 2'b10) ? tag_in : tags2_w;
                        next_tag_3     = (miss_way == 2'b11) ? tag_in : tags3_w;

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
                                      ((offset_in == 2'b11) ? i_mem_rdata :
                                       (miss_way == 2'b00)  ? datas0_w :
                                       (miss_way == 2'b01)  ? datas1_w :
                                       (miss_way == 2'b10)  ? datas2_w :
                                                              datas3_w) : res_rdata_r;
                        next_state  = resp_done ? (req_is_write ? STORE_WORD : IDLE) : LOAD_CACHE;
                    end

                    default: begin
                    end
                endcase
            end

            STORE_WORD: begin
                busy_r = 1'b1;

                case ({write_back_time, i_mem_ready && wb_done})
                    2'b10: begin
                        mem_wen_r        = i_mem_ready;
                        mem_addr_r       = i_mem_ready ? wb_addr : 32'b0;
                        mem_wdata_r      = i_mem_ready ? wb_data : 32'b0;
                        wb_inc           = i_mem_ready;
                        clear_write_back = 1'b0;
                        next_state       = STORE_WORD;
                    end

                    2'b11: begin
                        mem_wen_r        = 1'b1;
                        mem_addr_r       = wb_addr;
                        mem_wdata_r      = wb_data;
                        wb_inc           = 1'b1;
                        clear_write_back = 1'b1;
                        next_state       = LOAD_CACHE;
                    end

                    default: begin
                        write_enable_to_cache = 1'b1;
                        next_state            = IDLE;
                        next_data_0    = (miss_way == 2'b00) ? masked_data : datas0_w;
                        next_data_1    = (miss_way == 2'b01) ? masked_data : datas1_w;
                        next_data_2    = (miss_way == 2'b10) ? masked_data : datas2_w;
                        next_data_3    = (miss_way == 2'b11) ? masked_data : datas3_w;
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