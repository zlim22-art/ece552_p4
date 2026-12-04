`default_nettype none

module ins_cache (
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
    reg [1:0] resp_cnt;     // 2'b00..2'b11: counts returning words written to cache
    reg       req_is_write;
    reg [1:0] miss_way;

    wire hit_way_0 = valid[set_in][0] && (tags0[set_in] == tag_in);
    wire hit_way_1 = valid[set_in][1] && (tags1[set_in] == tag_in);
    wire hit_way_2 = valid[set_in][2] && (tags2[set_in] == tag_in);
    wire hit_way_3 = valid[set_in][3] && (tags3[set_in] == tag_in);

    wire [1:0] hit_way = hit_way_0 ? 2'b00 :
                         hit_way_1 ? 2'b01 :
                         hit_way_2 ? 2'b10 : 2'b11;

    wire hit       = hit_way_0 || hit_way_1 || hit_way_2 || hit_way_3;
    wire miss      = !hit;
    wire reqs_done = req_cnt[2];            // 1'b1 once all 4 read requests are sent
    wire resp_done = (resp_cnt == 2'b11);   // 1'b1 when final (4th) word is arriving

    // Pop/evict any invalid way first, otherwise pop the bottom of the stack (2'b11)
    wire [1:0] pop_way = !valid[set_in][0]            ? 2'b00 :
                         !valid[set_in][1]            ? 2'b01 :
                         !valid[set_in][2]            ? 2'b10 :
                         !valid[set_in][3]            ? 2'b11 :
                         (level0[set_in] == 2'b11)    ? 2'b00 :
                         (level1[set_in] == 2'b11)    ? 2'b01 :
                         (level2[set_in] == 2'b11)    ? 2'b10 : 2'b11;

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

    reg        hold_valid;
    reg [31:0] hold_addr;
    reg [31:0] hold_data;

    wire hold_drain    = !i_rst && hold_valid && i_mem_ready;
    wire write_hit_req = !i_rst && (state == IDLE) && i_req_wen && hit;
    wire send_direct   = write_hit_req && !hold_valid && i_mem_ready;
    wire latch_hold    = write_hit_req && !send_direct && (!hold_valid || hold_drain);
    wire write_hit_ok  = send_direct || latch_hold;

    always @(posedge i_clk) begin
        if (i_rst) begin
            hold_valid <= 1'b0;
            hold_addr  <= 32'b0;
            hold_data  <= 32'b0;
        end else if (latch_hold) begin
            hold_valid <= 1'b1;
            hold_addr  <= i_req_addr;
            hold_data  <= masked_data;
        end else if (hold_drain) begin
            hold_valid <= 1'b0;
        end
    end

    reg           req_inc;
    reg           resp_inc;
    reg           write_enable_to_cache;
    reg           push_level_only;
    reg [    1:0] target_word;

    reg [   31:0] next_data_0, next_data_1, next_data_2, next_data_3;
    reg [T - 1:0] next_tag_0,  next_tag_1,  next_tag_2,  next_tag_3;
    reg [    3:0] next_valid;
    reg [    1:0] next_level_0, next_level_1, next_level_2, next_pop_level;

    reg [31:0] mem_addr_r;
    reg        mem_ren_r;
    reg        mem_wen_r;
    reg [31:0] mem_wdata_r;
    reg        busy_r;
    reg [31:0] res_rdata_r;

    assign o_mem_addr  = hold_drain ? hold_addr : mem_addr_r;
    assign o_mem_ren   = !i_rst && mem_ren_r;
    assign o_mem_wen   = !i_rst && (hold_drain || mem_wen_r);
    assign o_mem_wdata = hold_drain ? hold_data : mem_wdata_r;
    assign o_busy      = !i_rst && busy_r;
    assign o_res_rdata = res_rdata_r;

    // chnaged to see if it owuld compile
    genvar g_idx;
    generate
        for (g_idx = 0; g_idx < DEPTH; g_idx = g_idx + 1) begin : gen_sets
            always @(posedge i_clk) begin
                if (i_rst) begin
                    datas0[g_idx][0] <= 32'b0;
                    datas0[g_idx][1] <= 32'b0;
                    datas0[g_idx][2] <= 32'b0;
                    datas0[g_idx][3] <= 32'b0;

                    datas1[g_idx][0] <= 32'b0;
                    datas1[g_idx][1] <= 32'b0;
                    datas1[g_idx][2] <= 32'b0;
                    datas1[g_idx][3] <= 32'b0;

                    datas2[g_idx][0] <= 32'b0;
                    datas2[g_idx][1] <= 32'b0;
                    datas2[g_idx][2] <= 32'b0;
                    datas2[g_idx][3] <= 32'b0;

                    datas3[g_idx][0] <= 32'b0;
                    datas3[g_idx][1] <= 32'b0;
                    datas3[g_idx][2] <= 32'b0;
                    datas3[g_idx][3] <= 32'b0;

                    valid[g_idx]     <= 4'b0000;
                    level0[g_idx]    <= 2'b00;
                    level1[g_idx]    <= 2'b01;
                    level2[g_idx]    <= 2'b10;
                    pop_level[g_idx] <= 2'b11;

                    tags0[g_idx]     <= {T{1'b0}};
                    tags1[g_idx]     <= {T{1'b0}};
                    tags2[g_idx]     <= {T{1'b0}};
                    tags3[g_idx]     <= {T{1'b0}};
                end else if (write_enable_to_cache && (g_idx == set_in)) begin
                    datas0[g_idx][0] <= (target_word == 2'b00) ? next_data_0 : datas0[g_idx][0];
                    datas0[g_idx][1] <= (target_word == 2'b01) ? next_data_0 : datas0[g_idx][1];
                    datas0[g_idx][2] <= (target_word == 2'b10) ? next_data_0 : datas0[g_idx][2];
                    datas0[g_idx][3] <= (target_word == 2'b11) ? next_data_0 : datas0[g_idx][3];

                    datas1[g_idx][0] <= (target_word == 2'b00) ? next_data_1 : datas1[g_idx][0];
                    datas1[g_idx][1] <= (target_word == 2'b01) ? next_data_1 : datas1[g_idx][1];
                    datas1[g_idx][2] <= (target_word == 2'b10) ? next_data_1 : datas1[g_idx][2];
                    datas1[g_idx][3] <= (target_word == 2'b11) ? next_data_1 : datas1[g_idx][3];

                    datas2[g_idx][0] <= (target_word == 2'b00) ? next_data_2 : datas2[g_idx][0];
                    datas2[g_idx][1] <= (target_word == 2'b01) ? next_data_2 : datas2[g_idx][1];
                    datas2[g_idx][2] <= (target_word == 2'b10) ? next_data_2 : datas2[g_idx][2];
                    datas2[g_idx][3] <= (target_word == 2'b11) ? next_data_2 : datas2[g_idx][3];

                    datas3[g_idx][0] <= (target_word == 2'b00) ? next_data_3 : datas3[g_idx][0];
                    datas3[g_idx][1] <= (target_word == 2'b01) ? next_data_3 : datas3[g_idx][1];
                    datas3[g_idx][2] <= (target_word == 2'b10) ? next_data_3 : datas3[g_idx][2];
                    datas3[g_idx][3] <= (target_word == 2'b11) ? next_data_3 : datas3[g_idx][3];

                    tags0[g_idx]     <= next_tag_0;
                    tags1[g_idx]     <= next_tag_1;
                    tags2[g_idx]     <= next_tag_2;
                    tags3[g_idx]     <= next_tag_3;
                    valid[g_idx]     <= next_valid;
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
            state        <= IDLE;
            req_cnt      <= 3'b000;
            resp_cnt     <= 2'b00;
            req_is_write <= 1'b0;
            miss_way     <= 2'b00;
        end else begin
            state <= next_state;

            if ((state == IDLE) && (i_req_ren || i_req_wen) && miss) begin
                req_is_write <= i_req_wen;
                miss_way     <= pop_way;
            end

            req_cnt  <= (state == LOAD_CACHE) ? (req_inc  ? (req_cnt  + 3'b001) : req_cnt)  : 3'b000;
            resp_cnt <= (state == LOAD_CACHE) ? (resp_inc ? (resp_cnt + 2'b01)  : resp_cnt) : 2'b00;
        end
    end

    always @(*) begin
        next_state            = state;
        req_inc               = 1'b0;
        resp_inc              = 1'b0;
        write_enable_to_cache = 1'b0;
        push_level_only       = 1'b0;

        target_word = (state == LOAD_CACHE) ? resp_cnt : offset_in;

        next_data_0    = datas0[set_in][target_word];
        next_data_1    = datas1[set_in][target_word];
        next_data_2    = datas2[set_in][target_word];
        next_data_3    = datas3[set_in][target_word];

        next_tag_0     = tags0[set_in];
        next_tag_1     = tags1[set_in];
        next_tag_2     = tags2[set_in];
        next_tag_3     = tags3[set_in];

        next_valid     = valid[set_in];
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
                        res_rdata_r     = hit_way_0 ? datas0[set_in][offset_in] :
                                          hit_way_1 ? datas1[set_in][offset_in] :
                                          hit_way_2 ? datas2[set_in][offset_in] :
                                                      datas3[set_in][offset_in];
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
                        mem_wen_r             = send_direct;
                        mem_addr_r            = send_direct ? i_req_addr  : 32'b0;
                        mem_wdata_r           = send_direct ? masked_data : 32'b0;
                        busy_r                = !write_hit_ok;
                        write_enable_to_cache = write_hit_ok;
                        next_state            = IDLE;
                        next_data_0    = hit_way_0 ? masked_data : datas0[set_in][offset_in];
                        next_data_1    = hit_way_1 ? masked_data : datas1[set_in][offset_in];
                        next_data_2    = hit_way_2 ? masked_data : datas2[set_in][offset_in];
                        next_data_3    = hit_way_3 ? masked_data : datas3[set_in][offset_in];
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
                        busy_r     = 1'b1;
                        next_state = LOAD_CACHE;
                    end

                    default: begin
                        // No active request
                    end
                endcase
            end

            LOAD_CACHE: begin
                busy_r     = 1'b1;
                mem_addr_r = {tag_in, set_in, req_cnt[1:0], 2'b00};

                // Request side: wait for any held store to drain before issuing reads
                case ({reqs_done, (i_mem_ready && !hold_valid)})
                    2'b01: begin
                        mem_ren_r = 1'b1;
                        req_inc   = 1'b1;
                    end
                    default: begin
                        mem_ren_r = 1'b0;
                        req_inc   = 1'b0;
                    end
                endcase

                // Response side: write each returning word into the popped way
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

                        next_valid[0]  = (miss_way == 2'b00) ? (resp_done ? 1'b1 : 1'b0) : valid[set_in][0];
                        next_valid[1]  = (miss_way == 2'b01) ? (resp_done ? 1'b1 : 1'b0) : valid[set_in][1];
                        next_valid[2]  = (miss_way == 2'b10) ? (resp_done ? 1'b1 : 1'b0) : valid[set_in][2];
                        next_valid[3]  = (miss_way == 2'b11) ? (resp_done ? 1'b1 : 1'b0) : valid[set_in][3];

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
                        // Wait for returning memory word
                    end
                endcase
            end

            // RUNS POST MISS only
            STORE_WORD: begin
                busy_r      = 1'b1;
                mem_wen_r   = i_mem_ready && !hold_valid;
                mem_addr_r  = (i_mem_ready && !hold_valid) ? i_req_addr  : 32'b0;
                mem_wdata_r = (i_mem_ready && !hold_valid) ? masked_data : 32'b0;

                case (i_mem_ready && !hold_valid)
                    1'b1: begin
                        write_enable_to_cache = 1'b1;
                        next_state            = IDLE;
                        next_data_0    = (miss_way == 2'b00) ? masked_data : datas0[set_in][offset_in];
                        next_data_1    = (miss_way == 2'b01) ? masked_data : datas1[set_in][offset_in];
                        next_data_2    = (miss_way == 2'b10) ? masked_data : datas2[set_in][offset_in];
                        next_data_3    = (miss_way == 2'b11) ? masked_data : datas3[set_in][offset_in];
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
                        // Wait until backing memory is ready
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