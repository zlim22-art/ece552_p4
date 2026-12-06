`default_nettype none


module cache (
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
    // These parameters are equivalent to those provided in the project
    // 6 specification. Feel free to use them, but hardcoding these numbers
    // rather than using the localparams is also permitted, as long as the
    // same values are used (and consistent with the project specification).
    //
    // 16 sets * 4 ways per set * 16 bytes per way = 1K cache
    localparam O = 4;
    localparam S = 4;
    // ** and / are course-rules-banned (real hardware power/divide
    // operators synthesize poorly); O and S are fixed per the note above,
    // so these are equivalent shift-based constant expressions, not a
    // behavior change.
    localparam DEPTH = 1 << S;
    localparam W = 4;
    localparam T = 32 - O - S;
    localparam D = (1 << O) >> 2;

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

    localparam [2:0]
        IDLE       = 3'b001,
        LOAD_CACHE = 3'b010,
        STORE_WORD = 3'b100;

    localparam [2:0]
        REQ_READ_HIT   = 3'b101,
        REQ_WRITE_HIT  = 3'b011,
        REQ_READ_MISS  = 3'b100,
        REQ_WRITE_MISS = 3'b010;

    reg [2:0] state, next_state;
    reg [2:0] req_cnt;      // 3'b000..3'b100: counts read requests issued to memory
    reg [1:0] resp_cnt;
    reg [1:0] wb_cnt;       // 2'b00..2'b11: counts dirty words flushed in STORE_WORD
    reg       req_is_write;
    reg [1:0] miss_way;
    reg       write_back_time;

    reg [127:0] wb_line_r;
    reg [ 31:0] wb_base_addr_r;

    wire hit_way_0 = valid[set_in][0] && (tags0[set_in] == tag_in);
    wire hit_way_1 = valid[set_in][1] && (tags1[set_in] == tag_in);
    wire hit_way_2 = valid[set_in][2] && (tags2[set_in] == tag_in);
    wire hit_way_3 = valid[set_in][3] && (tags3[set_in] == tag_in);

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

    wire pop_dirty = valid[set_in][pop_way] && dirty[set_in][pop_way];

    wire [1:0] push_way = (state == IDLE) ? hit_way : miss_way;

    wire [1:0] push_level = (push_way == 2'b00) ? level0[set_in] :
                            (push_way == 2'b01) ? level1[set_in] :
                            (push_way == 2'b10) ? level2[set_in] : pop_level[set_in];

    wire [1:0] store_way = (state == IDLE) ? hit_way : miss_way;

    wire [31:0] old_word = (store_way == 2'b00) ? datas0[set_in][offset_in] :
                           (store_way == 2'b01) ? datas1[set_in][offset_in] :
                           (store_way == 2'b10) ? datas2[set_in][offset_in] :
                                                  datas3[set_in][offset_in];

    wire [31:0] masked_data = {
        i_req_mask[3] ? i_req_wdata[31:24] : old_word[31:24],
        i_req_mask[2] ? i_req_wdata[23:16] : old_word[23:16],
        i_req_mask[1] ? i_req_wdata[15:8]  : old_word[15:8],
        i_req_mask[0] ? i_req_wdata[7:0]   : old_word[7:0]
    };

    // Victim tag & data word for dirty write-back in STORE_WORD
    wire [31:0] miss_addr = {wb_base_addr_r[31:4], wb_cnt, 2'b00};

    wire [31:0] miss_data = (wb_cnt == 2'b00) ? wb_line_r[31:0]   :
                            (wb_cnt == 2'b01) ? wb_line_r[63:32]  :
                            (wb_cnt == 2'b10) ? wb_line_r[95:64]  :
                                                wb_line_r[127:96];

    reg           req_inc;
    reg           resp_inc;
    reg           wb_inc;
    reg           assert_write_back;
    reg           clear_write_back;
    reg           write_enable_to_cache;
    reg           write_full_line;
    reg           push_level_only;
    reg [    1:0] target_word;

    reg           v_lookup_en_r;
    reg           v_evict_en_r;

    reg [   31:0] next_data_0, next_data_1, next_data_2, next_data_3;
    reg [  127:0] next_line_0, next_line_1, next_line_2, next_line_3;
    reg [T - 1:0] next_tag_0,  next_tag_1,  next_tag_2,  next_tag_3;
    reg [    3:0] next_valid;
    reg [    3:0] next_dirty;
    reg [    1:0] next_level_0, next_level_1, next_level_2, next_pop_level;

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

    wire         v_hit;
    wire         v_way;
    wire         v_hit_dirty;
    wire [31:0]  v_rdata;
    wire [127:0] v_words;
    wire [127:0] v_will_evict_vector;
    wire [31:0]  v_will_evict_addr;
    wire         v_will_evict_dirty;

    wire         v_evict_dirty  = pop_dirty;
    wire [T-1:0] v_evict_tag    = (pop_way == 2'b00) ? tags0[set_in] :
                                  (pop_way == 2'b01) ? tags1[set_in] :
                                  (pop_way == 2'b10) ? tags2[set_in] : tags3[set_in];
    wire [31:0]  v_evict_addr   = {v_evict_tag, set_in, 4'b0000};
    wire [127:0] v_evict_vector = (pop_way == 2'b00) ? {datas0[set_in][3], datas0[set_in][2], datas0[set_in][1], datas0[set_in][0]} :
                                  (pop_way == 2'b01) ? {datas1[set_in][3], datas1[set_in][2], datas1[set_in][1], datas1[set_in][0]} :
                                  (pop_way == 2'b10) ? {datas2[set_in][3], datas2[set_in][2], datas2[set_in][1], datas2[set_in][0]} :
                                                       {datas3[set_in][3], datas3[set_in][2], datas3[set_in][1], datas3[set_in][0]};

    victim_cache #(
        .SETS       (4),
        .SET_W      (2),
        .TAG_W      (26),
        .FULL_TAG_W (28),
        .WORDS      (4),
        .WORD_W     (2)
    ) u_victim_cache (
        .i_clk               (i_clk),
        .i_rst               (i_rst),
        .i_lookup_en         (v_lookup_en_r),
        .i_req_addr          (i_req_addr),
        .i_word_sel          (offset_in),
        .o_hit               (v_hit),
        .o_hit_way           (v_way),
        .o_hit_dirty         (v_hit_dirty),
        .o_rdata             (v_rdata),
        .o_words             (v_words),
        .o_will_evict_vector (v_will_evict_vector),
        .o_will_evict_addr   (v_will_evict_addr),
        .o_will_evict_dirty  (v_will_evict_dirty),
        .i_evict_en          (v_evict_en_r),
        .i_evict_dirty       (v_evict_dirty),
        .i_evict_addr        (v_evict_addr),
        .i_evict_vector      (v_evict_vector)
    );

    always @(posedge i_clk) begin
        if (write_enable_to_cache) begin
            if (write_full_line) begin
                datas0[set_in][0] <= next_line_0[31:0];
                datas0[set_in][1] <= next_line_0[63:32];
                datas0[set_in][2] <= next_line_0[95:64];
                datas0[set_in][3] <= next_line_0[127:96];

                datas1[set_in][0] <= next_line_1[31:0];
                datas1[set_in][1] <= next_line_1[63:32];
                datas1[set_in][2] <= next_line_1[95:64];
                datas1[set_in][3] <= next_line_1[127:96];

                datas2[set_in][0] <= next_line_2[31:0];
                datas2[set_in][1] <= next_line_2[63:32];
                datas2[set_in][2] <= next_line_2[95:64];
                datas2[set_in][3] <= next_line_2[127:96];

                datas3[set_in][0] <= next_line_3[31:0];
                datas3[set_in][1] <= next_line_3[63:32];
                datas3[set_in][2] <= next_line_3[95:64];
                datas3[set_in][3] <= next_line_3[127:96];
            end else begin
                datas0[set_in][0] <= (target_word == 2'b00) ? next_data_0 : datas0[set_in][0];
                datas0[set_in][1] <= (target_word == 2'b01) ? next_data_0 : datas0[set_in][1];
                datas0[set_in][2] <= (target_word == 2'b10) ? next_data_0 : datas0[set_in][2];
                datas0[set_in][3] <= (target_word == 2'b11) ? next_data_0 : datas0[set_in][3];

                datas1[set_in][0] <= (target_word == 2'b00) ? next_data_1 : datas1[set_in][0];
                datas1[set_in][1] <= (target_word == 2'b01) ? next_data_1 : datas1[set_in][1];
                datas1[set_in][2] <= (target_word == 2'b10) ? next_data_1 : datas1[set_in][2];
                datas1[set_in][3] <= (target_word == 2'b11) ? next_data_1 : datas1[set_in][3];

                datas2[set_in][0] <= (target_word == 2'b00) ? next_data_2 : datas2[set_in][0];
                datas2[set_in][1] <= (target_word == 2'b01) ? next_data_2 : datas2[set_in][1];
                datas2[set_in][2] <= (target_word == 2'b10) ? next_data_2 : datas2[set_in][2];
                datas2[set_in][3] <= (target_word == 2'b11) ? next_data_2 : datas2[set_in][3];

                datas3[set_in][0] <= (target_word == 2'b00) ? next_data_3 : datas3[set_in][0];
                datas3[set_in][1] <= (target_word == 2'b01) ? next_data_3 : datas3[set_in][1];
                datas3[set_in][2] <= (target_word == 2'b10) ? next_data_3 : datas3[set_in][2];
                datas3[set_in][3] <= (target_word == 2'b11) ? next_data_3 : datas3[set_in][3];
            end
        end
    end

    genvar g_idx;
    generate
        for (g_idx = 0; g_idx < DEPTH; g_idx = g_idx + 1) begin : gen_cache_sets
            always @(posedge i_clk) begin
                if (i_rst) begin
                    valid[g_idx]     <= 4'b0000;
                    dirty[g_idx]     <= 4'b0000;
                    level0[g_idx]    <= 2'b00;
                    level1[g_idx]    <= 2'b01;
                    level2[g_idx]    <= 2'b10;
                    pop_level[g_idx] <= 2'b11;
                    tags0[g_idx]     <= {T{1'b0}};
                    tags1[g_idx]     <= {T{1'b0}};
                    tags2[g_idx]     <= {T{1'b0}};
                    tags3[g_idx]     <= {T{1'b0}};
                end else if (write_enable_to_cache && (g_idx == set_in)) begin
                    tags0[g_idx]     <= next_tag_0;
                    tags1[g_idx]     <= next_tag_1;
                    tags2[g_idx]     <= next_tag_2;
                    tags3[g_idx]     <= next_tag_3;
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
            state           <= IDLE;
            req_cnt         <= 3'b000;
            resp_cnt        <= 2'b00;
            wb_cnt          <= 2'b00;
            req_is_write    <= 1'b0;
            miss_way        <= 2'b00;
            write_back_time <= 1'b0;
            wb_line_r       <= 128'b0;
            wb_base_addr_r  <= 32'b0;
        end else begin
            state <= next_state;

            if (assert_write_back) begin
                write_back_time <= 1'b1;
                wb_line_r       <= v_will_evict_vector;
                wb_base_addr_r  <= v_will_evict_addr;
            end else if (clear_write_back) begin
                write_back_time <= 1'b0;
            end

            if ((state == IDLE) && (i_req_ren || i_req_wen) && miss) begin
                req_is_write <= i_req_wen;
                miss_way     <= pop_way;
            end

            req_cnt  <= (state == LOAD_CACHE) ? (req_inc  ? (req_cnt  + 3'b001) : req_cnt)  : 3'b000;
            resp_cnt <= (state == LOAD_CACHE) ? (resp_inc ? (resp_cnt + 2'b01)  : resp_cnt) : 2'b00;
            wb_cnt   <= (state == STORE_WORD && write_back_time) ? (wb_inc ? (wb_cnt + 2'b01) : wb_cnt) : 2'b00;
        end
    end

    reg [127:0] promoted_line;
    reg         promoted_dirty;

    always @(*) begin
        next_state            = state;
        req_inc               = 1'b0;
        resp_inc              = 1'b0;
        wb_inc                = 1'b0;
        assert_write_back     = 1'b0;
        clear_write_back      = 1'b0;
        write_enable_to_cache = 1'b0;
        write_full_line       = 1'b0;
        push_level_only       = 1'b0;
        v_lookup_en_r         = 1'b0;
        v_evict_en_r          = 1'b0;

        target_word = (state == LOAD_CACHE) ? resp_cnt : offset_in;

        next_data_0 = datas0[set_in][target_word];
        next_data_1 = datas1[set_in][target_word];
        next_data_2 = datas2[set_in][target_word];
        next_data_3 = datas3[set_in][target_word];

        next_line_0 = {datas0[set_in][3], datas0[set_in][2], datas0[set_in][1], datas0[set_in][0]};
        next_line_1 = {datas1[set_in][3], datas1[set_in][2], datas1[set_in][1], datas1[set_in][0]};
        next_line_2 = {datas2[set_in][3], datas2[set_in][2], datas2[set_in][1], datas2[set_in][0]};
        next_line_3 = {datas3[set_in][3], datas3[set_in][2], datas3[set_in][1], datas3[set_in][0]};

        promoted_line  = v_words;
        promoted_dirty = v_hit_dirty;

        next_tag_0     = tags0[set_in];
        next_tag_1     = tags1[set_in];
        next_tag_2     = tags2[set_in];
        next_tag_3     = tags3[set_in];

        next_valid     = valid[set_in];
        next_dirty     = dirty[set_in];
        next_level_0   = level0[set_in];
        next_level_1   = level1[set_in];
        next_level_2   = level2[set_in];
        next_pop_level = pop_level[set_in];

        busy_r      = 1'b0;
        res_rdata_r = hit_way_0 ? datas0[set_in][offset_in] :
                      hit_way_1 ? datas1[set_in][offset_in] :
                      hit_way_2 ? datas2[set_in][offset_in] :
                      hit_way_3 ? datas3[set_in][offset_in] : 32'b0;
        mem_addr_r  = 32'b0;
        mem_ren_r   = 1'b0;
        mem_wen_r   = 1'b0;
        mem_wdata_r = 32'b0;

        case (state)
            IDLE: begin
                next_state = IDLE;
                case ({i_req_ren, i_req_wen, hit})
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
                        next_data_0    = hit_way_0 ? masked_data : datas0[set_in][offset_in];
                        next_data_1    = hit_way_1 ? masked_data : datas1[set_in][offset_in];
                        next_data_2    = hit_way_2 ? masked_data : datas2[set_in][offset_in];
                        next_data_3    = hit_way_3 ? masked_data : datas3[set_in][offset_in];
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
                        v_lookup_en_r = 1'b1;

                        case (v_hit) 
                            1'b1: begin 
                            busy_r                = 1'b0;
                            write_enable_to_cache = 1'b1;
                            write_full_line       = 1'b1;
                            promoted_line         = v_words;
                            case (i_req_wen)
                                1'b1: begin
                                    case (offset_in)
                                        2'b00: promoted_line[31:0]   = masked_data;
                                        2'b01: promoted_line[63:32]  = masked_data;
                                        2'b10: promoted_line[95:64]  = masked_data;
                                        2'b11: promoted_line[127:96] = masked_data;
                                        default: begin 

                                        end
                                    endcase
                                end
                                default: begin
                                end
                            endcase
                            promoted_dirty = i_req_wen ? 1'b1 : v_hit_dirty;

                            next_line_0 = (pop_way == 2'b00) ? promoted_line : next_line_0;
                            next_line_1 = (pop_way == 2'b01) ? promoted_line : next_line_1;
                            next_line_2 = (pop_way == 2'b10) ? promoted_line : next_line_2;
                            next_line_3 = (pop_way == 2'b11) ? promoted_line : next_line_3;

                            next_tag_0  = (pop_way == 2'b00) ? tag_in : tags0[set_in];
                            next_tag_1  = (pop_way == 2'b01) ? tag_in : tags1[set_in];
                            next_tag_2  = (pop_way == 2'b10) ? tag_in : tags2[set_in];
                            next_tag_3  = (pop_way == 2'b11) ? tag_in : tags3[set_in];

                            next_valid[0] = (pop_way == 2'b00) ? 1'b1 : valid[set_in][0];
                            next_valid[1] = (pop_way == 2'b01) ? 1'b1 : valid[set_in][1];
                            next_valid[2] = (pop_way == 2'b10) ? 1'b1 : valid[set_in][2];
                            next_valid[3] = (pop_way == 2'b11) ? 1'b1 : valid[set_in][3];

                            next_dirty[0] = (pop_way == 2'b00) ? promoted_dirty : dirty[set_in][0];
                            next_dirty[1] = (pop_way == 2'b01) ? promoted_dirty : dirty[set_in][1];
                            next_dirty[2] = (pop_way == 2'b10) ? promoted_dirty : dirty[set_in][2];
                            next_dirty[3] = (pop_way == 2'b11) ? promoted_dirty : dirty[set_in][3];

                            next_level_0   = (pop_way == 2'b00)             ? 2'b00 :
                                             (level0[set_in] < push_level)    ? (level0[set_in] + 2'b01)    : level0[set_in];
                            next_level_1   = (pop_way == 2'b01)             ? 2'b00 :
                                             (level1[set_in] < push_level)    ? (level1[set_in] + 2'b01)    : level1[set_in];
                            next_level_2   = (pop_way == 2'b10)             ? 2'b00 :
                                             (level2[set_in] < push_level)    ? (level2[set_in] + 2'b01)    : level2[set_in];
                            next_pop_level = (pop_way == 2'b11)             ? 2'b00 :
                                             (pop_level[set_in] < push_level) ? (pop_level[set_in] + 2'b01) : pop_level[set_in];

                            res_rdata_r = (offset_in == 2'b00) ? v_words[31:0]  :
                                          (offset_in == 2'b01) ? v_words[63:32] :
                                          (offset_in == 2'b10) ? v_words[95:64] :
                                                                 v_words[127:96];
                            next_state  = IDLE;
                        end 
                        default: begin
                            v_lookup_en_r     = 1'b0;
                            v_evict_en_r      = valid[set_in][pop_way];
                            busy_r            = 1'b1;
                            assert_write_back = valid[set_in][pop_way] && v_will_evict_dirty;
                            next_state        = (valid[set_in][pop_way] && v_will_evict_dirty) ? STORE_WORD : LOAD_CACHE;
                        end
                        endcase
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
                        resp_inc              = 1'b1;
                        write_enable_to_cache = 1'b1;

                        next_data_0    = (miss_way == 2'b00) ? i_mem_rdata : datas0[set_in][target_word];
                        next_data_1    = (miss_way == 2'b01) ? i_mem_rdata : datas1[set_in][target_word];
                        next_data_2    = (miss_way == 2'b10) ? i_mem_rdata : datas2[set_in][target_word];
                        next_data_3    = (miss_way == 2'b11) ? i_mem_rdata : datas3[set_in][target_word];

                        next_tag_0     = (miss_way == 2'b00) ? tag_in : tags0[set_in];
                        next_tag_1     = (miss_way == 2'b01) ? tag_in : tags1[set_in];
                        next_tag_2     = (miss_way == 2'b10) ? tag_in : tags2[set_in];
                        next_tag_3     = (miss_way == 2'b11) ? tag_in : tags3[set_in];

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
                                       (miss_way == 2'b00)  ? datas0[set_in][offset_in] :
                                       (miss_way == 2'b01)  ? datas1[set_in][offset_in] :
                                       (miss_way == 2'b10)  ? datas2[set_in][offset_in] :
                                                              datas3[set_in][offset_in]) : res_rdata_r;
                        next_state  = resp_done ? (req_is_write ? STORE_WORD : IDLE) : LOAD_CACHE;
                    end

                    default: begin
                    end
                endcase
            end

            STORE_WORD: begin
                busy_r = 1'b1;

                case (write_back_time)
                    1'b1: begin
                        mem_wen_r        = i_mem_ready;
                        mem_addr_r       = i_mem_ready ? miss_addr : 32'b0;
                        mem_wdata_r      = i_mem_ready ? miss_data : 32'b0;
                        wb_inc           = i_mem_ready;
                        clear_write_back = (i_mem_ready && wb_done);
                        next_state       = (i_mem_ready && wb_done) ? LOAD_CACHE : STORE_WORD;
                    end

                    1'b0: begin
                        write_enable_to_cache = 1'b1;
                        next_state            = IDLE;
                        next_data_0    = (miss_way == 2'b00) ? masked_data : datas0[set_in][offset_in];
                        next_data_1    = (miss_way == 2'b01) ? masked_data : datas1[set_in][offset_in];
                        next_data_2    = (miss_way == 2'b10) ? masked_data : datas2[set_in][offset_in];
                        next_data_3    = (miss_way == 2'b11) ? masked_data : datas3[set_in][offset_in];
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

                    default: begin
                        next_state = IDLE;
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