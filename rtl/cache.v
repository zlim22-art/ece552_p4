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
    // 32 sets * 2 ways per set * 16 bytes per way = 1K cache
    localparam O = 4;            // 4 bit offset => 16 byte cache line
    localparam S = 5;            // 5 bit set index => 32 sets
    // ** and / are course-rules-banned (real hardware power/divide
    // operators synthesize poorly); O and S are fixed per the note above,
    // so these are equivalent shift-based constant expressions, not a
    // behavior change.
    localparam DEPTH = 1 << S;   // 32 sets
    localparam W = 2;            // 2 way set associative, NMRU
    localparam T = 32 - O - S;   // 23 bit tag
    localparam D = (1 << O) >> 2; // 16 bytes per line / 4 bytes per word = 4 words per line

    // The following memory arrays model the cache structure. As this is
    // an internal implementation detail, you are *free* to modify these
    // arrays as you please.

    // Backing memory, modeled as two separate ways.
    reg [   31:0] datas0 [DEPTH - 1:0][D - 1:0]; // 4 words per line, 32 sets,  way 1
    reg [   31:0] datas1 [DEPTH - 1:0][D - 1:0]; // 4 words per line, 32 sets, way 2
    reg [T - 1:0] tags0  [DEPTH - 1:0]; // 23 bit tag, way 1
    reg [T - 1:0] tags1  [DEPTH - 1:0]; // 23 bit tag, way 2
    reg [1:0] valid [DEPTH - 1:0]; // 2 bit valid vector, one per way
    //reg       lru   [DEPTH - 1:0]; // 1 bit LRU vector, one per set
    reg       nru   [DEPTH - 1:0]; // 1 bit NMRU vector, one per set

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
    reg [2:0] req_cnt;      // 0..4: counts read requests issued to memory
    reg [1:0] resp_cnt;     // 0..3: counts returning words written to cache
    reg       req_is_write;
    reg       miss_way;

    wire [T - 1:0] tag_in    = i_req_addr[31:9];
    wire [S - 1:0] set_in    = i_req_addr[8:4];
    wire [    1:0] offset_in = i_req_addr[3:2];

    wire hit_way_0   = valid[set_in][0] && (tags0[set_in] == tag_in);
    wire hit_way_1   = valid[set_in][1] && (tags1[set_in] == tag_in);
    wire hit         = hit_way_0 || hit_way_1;
    wire miss        = !hit;
    wire reqs_done   = req_cnt[2];          // 1 once all 4 read requests are sent
    wire resp_done   = (resp_cnt == 2'd3);  // 1 when final (4th) word is arriving
    wire replace_way = !valid[set_in][0] ? 1'b0 :
                       !valid[set_in][1] ? 1'b1 : nru[set_in];

    // Write hit updates the hit way in IDLE; write miss updates miss_way in STORE_WORD.
    wire store_way_0 = (state == IDLE) ? hit_way_0 : (miss_way == 1'b0);
    wire [31:0] old_word = store_way_0 ? datas0[set_in][offset_in] : datas1[set_in][offset_in];

    wire [31:0] masked_data = {
        i_req_mask[3] ? i_req_wdata[31:24] : old_word[31:24],
        i_req_mask[2] ? i_req_wdata[23:16] : old_word[23:16],
        i_req_mask[1] ? i_req_wdata[15:8]  : old_word[15:8],
        i_req_mask[0] ? i_req_wdata[7:0]   : old_word[7:0]
    };

    // 1-entry store hold for write hits when memory is not immediately ready
    reg        hold_valid;
    reg [31:0] hold_addr;
    reg [31:0] hold_data;

    // THIS is essetially needed beocuse if you dont use this it will asset o_bussy wich is trure
    // beocuse your still wrttiing to memeory but the cache itself is not bussy so theortically you can move on now
    wire hold_drain    = !i_rst && hold_valid && i_mem_ready;
    wire write_hit_req = !i_rst && (state == IDLE) && i_req_wen && hit;
    wire send_direct   = write_hit_req && !hold_valid && i_mem_ready;
    wire latch_hold    = write_hit_req && !send_direct && (!hold_valid || hold_drain);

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

    reg         vc_lookup_en;
    reg         vc_evict_en;
    reg         vc_promote_en;
    wire        vc_hit;
    wire [31:0] vc_rdata;
    wire [31:0] vc_word0;
    wire [31:0] vc_word1;
    wire [31:0] vc_word2;
    wire [31:0] vc_word3;

    wire         vc_evict_way   = ((state == IDLE) && vc_hit) ? replace_way : miss_way;
    wire [T-1:0] evict_tag_val  = (vc_evict_way == 1'b0) ? tags0[set_in] : tags1[set_in];
    wire [31:0]  evict_addr_val = {evict_tag_val, set_in, 4'b0000};
    wire [31:0]  evict_w0_val   = (vc_evict_way == 1'b0) ? datas0[set_in][0] : datas1[set_in][0];
    wire [31:0]  evict_w1_val   = (vc_evict_way == 1'b0) ? datas0[set_in][1] : datas1[set_in][1];
    wire [31:0]  evict_w2_val   = (vc_evict_way == 1'b0) ? datas0[set_in][2] : datas1[set_in][2];
    wire [31:0]  evict_w3_val   = (vc_evict_way == 1'b0) ? datas0[set_in][3] : datas1[set_in][3];

    victim_cache u_victim_cache (
        .i_clk         (i_clk),
        .i_rst         (i_rst),
        .i_lookup_en   (vc_lookup_en),
        .i_req_addr    (i_req_addr),
        .i_word_sel    (offset_in),
        .o_hit         (vc_hit),
        .o_rdata       (vc_rdata),
        .o_word0       (vc_word0),
        .o_word1       (vc_word1),
        .o_word2       (vc_word2),
        .o_word3       (vc_word3),
        .i_evict_en    (vc_evict_en),
        .i_evict_addr  (evict_addr_val),
        .i_evict_word0 (evict_w0_val),
        .i_evict_word1 (evict_w1_val),
        .i_evict_word2 (evict_w2_val),
        .i_evict_word3 (evict_w3_val)
    );

    reg           req_inc;
    reg           resp_inc;
    reg           write_enable_to_cache;
    reg           update_nru_only;
    reg [    1:0] target_word;
    reg [   31:0] next_data_0, next_data_1;
    reg [T - 1:0] next_tag_0,  next_tag_1;
    reg [    1:0] next_valid;
    reg           next_nru;

    // Internal regs to drive output wires from always @(*)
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

    genvar g_idx;
    genvar w_inx;
    // TODO this part fine:
    generate
        for (g_idx = 0; g_idx < DEPTH; g_idx = g_idx + 1) begin : gen_valid_zero
            for (w_inx = 0; w_inx < 4; w_inx = w_inx + 1) begin : gen_word_zero
                always @(posedge i_clk) begin
                    if (i_rst) begin
                        datas0[g_idx][w_inx] <= 32'b0;
                        datas1[g_idx][w_inx] <= 32'b0;
                    end else if (vc_promote_en && (g_idx == set_in)) begin
                        if (replace_way == 1'b0) begin
                            datas0[g_idx][w_inx] <= (w_inx == 2'd0) ? vc_word0 :
                                                    (w_inx == 2'd1) ? vc_word1 :
                                                    (w_inx == 2'd2) ? vc_word2 : vc_word3;
                        end else begin
                            datas1[g_idx][w_inx] <= (w_inx == 2'd0) ? vc_word0 :
                                                    (w_inx == 2'd1) ? vc_word1 :
                                                    (w_inx == 2'd2) ? vc_word2 : vc_word3;
                        end
                    end else if (write_enable_to_cache && (g_idx == set_in) && (w_inx == target_word)) begin
                        datas0[g_idx][w_inx] <= next_data_0;
                        datas1[g_idx][w_inx] <= next_data_1;
                    end
                end
            end

            always @(posedge i_clk) begin
                if (i_rst) begin
                    valid[g_idx] <= 2'b00;
                    nru[g_idx]   <= 1'b0;
                    tags0[g_idx] <= {T{1'b0}};
                    tags1[g_idx] <= {T{1'b0}};
                end else if (write_enable_to_cache && (g_idx == set_in)) begin
                    tags0[g_idx] <= next_tag_0;
                    tags1[g_idx] <= next_tag_1;
                    valid[g_idx] <= next_valid;
                    nru[g_idx]   <= next_nru;
                end else if (update_nru_only && (g_idx == set_in)) begin
                    nru[g_idx]   <= next_nru;
                end
            end
        end
    endgenerate
    // TODO this part done end loop

    always @(posedge i_clk) begin
        if (i_rst) begin
            state        <= IDLE;
            req_cnt      <= 3'd0;
            resp_cnt     <= 2'd0;
            req_is_write <= 1'b0;
            miss_way     <= 1'b0;
        end else begin
            state <= next_state;

            if ((state == IDLE) && (i_req_ren || i_req_wen) && miss) begin
                req_is_write <= i_req_wen;
                miss_way     <= replace_way;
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
        update_nru_only       = 1'b0;
        vc_lookup_en          = 1'b0;
        vc_evict_en           = 1'b0;
        vc_promote_en         = 1'b0;

        target_word = (state == LOAD_CACHE) ? resp_cnt : offset_in;
        next_data_0 = datas0[set_in][target_word];
        next_data_1 = datas1[set_in][target_word];
        next_tag_0  = tags0[set_in];
        next_tag_1  = tags1[set_in];
        next_valid  = valid[set_in];
        next_nru    = nru[set_in];

        busy_r      = 1'b0;
        res_rdata_r = hit_way_0 ? datas0[set_in][offset_in] :
                      hit_way_1 ? datas1[set_in][offset_in] : 32'b0;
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
                        update_nru_only = 1'b1;
                        res_rdata_r     = hit_way_0 ? datas0[set_in][offset_in] : datas1[set_in][offset_in];
                        next_nru        = hit_way_0 ? 1'b1 : 1'b0;
                    end

                    REQ_WRITE_HIT: begin
                        // CHnage cache imiediealty otherwise  utlize the 1 slot hod
                        mem_wen_r             = send_direct;
                        mem_addr_r            = send_direct ? i_req_addr  : 32'b0;
                        mem_wdata_r           = send_direct ? masked_data : 32'b0;
                        busy_r                = 1'b0;
                        write_enable_to_cache = 1'b1;
                        next_state            = IDLE;
                        next_data_0 = hit_way_0  ? masked_data : datas0[set_in][offset_in];
                        next_data_1 = !hit_way_0 ? masked_data : datas1[set_in][offset_in];
                        next_nru    = hit_way_0 ? 1'b1 : 1'b0;
                    end

                    REQ_READ_MISS: begin
                        vc_lookup_en = 1'b1;
                        vc_promote_en = vc_hit;
                        vc_evict_en   = vc_hit && valid[set_in][replace_way];
                        write_enable_to_cache = vc_hit;
                        next_tag_0    = (vc_hit && (replace_way == 1'b0)) ? tag_in : tags0[set_in];
                        next_tag_1    = (vc_hit && (replace_way == 1'b1)) ? tag_in : tags1[set_in];
                        next_valid[0] = (vc_hit && (replace_way == 1'b0)) ? 1'b1 : valid[set_in][0];
                        next_valid[1] = (vc_hit && (replace_way == 1'b1)) ? 1'b1 : valid[set_in][1];
                        next_nru      = vc_hit ? ((replace_way == 1'b0) ? 1'b1 : 1'b0) : nru[set_in];
                        busy_r        = vc_hit ? 1'b0 : 1'b1;
                        res_rdata_r   = vc_hit ? vc_rdata : 32'b0;
                        next_state    = vc_hit ? IDLE : LOAD_CACHE;
                    end

                    REQ_WRITE_MISS: begin
                        vc_lookup_en = 1'b1;
                        vc_promote_en = vc_hit;
                        vc_evict_en   = vc_hit && valid[set_in][replace_way];
                        write_enable_to_cache = vc_hit;
                        next_tag_0    = (vc_hit && (replace_way == 1'b0)) ? tag_in : tags0[set_in];
                        next_tag_1    = (vc_hit && (replace_way == 1'b1)) ? tag_in : tags1[set_in];
                        next_valid[0] = (vc_hit && (replace_way == 1'b0)) ? 1'b1 : valid[set_in][0];
                        next_valid[1] = (vc_hit && (replace_way == 1'b1)) ? 1'b1 : valid[set_in][1];
                        next_nru      = vc_hit ? ((replace_way == 1'b0) ? 1'b1 : 1'b0) : nru[set_in];
                        busy_r        = 1'b1;
                        next_state    = vc_hit ? STORE_WORD : LOAD_CACHE;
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

                // Response side: write each returning word into the replacement way
                case (i_mem_valid && ((req_cnt > {1'b0, resp_cnt}) || req_inc))
                    1'b1: begin
                        resp_inc              = 1'b1;
                        write_enable_to_cache = 1'b1;
                        vc_evict_en           = resp_done && valid[set_in][miss_way];

                        next_data_0   = (miss_way == 1'b0) ? i_mem_rdata : datas0[set_in][target_word];
                        next_data_1   = (miss_way != 1'b0) ? i_mem_rdata : datas1[set_in][target_word];

                        next_tag_0    = (miss_way == 1'b0) ? tag_in : tags0[set_in];
                        next_tag_1    = (miss_way != 1'b0) ? tag_in : tags1[set_in];

                        next_valid[0] = (miss_way == 1'b0) ? (resp_done ? 1'b1 : valid[set_in][0]) : valid[set_in][0];
                        next_valid[1] = (miss_way != 1'b0) ? (resp_done ? 1'b1 : valid[set_in][1]) : valid[set_in][1];
                        next_nru      = resp_done ? ((miss_way == 1'b0) ? 1'b1 : 1'b0) : nru[set_in];

                        // Once all 4 words are loaded route to write or return value and return to idel
                        // NOTE Chnaging this to return isnatnly on READ saves a lot of CPI 3%-6%
                        busy_r      = !(resp_done && !req_is_write);
                        res_rdata_r = (resp_done && !req_is_write) ?
                                      ((offset_in == 2'd3) ? i_mem_rdata :
                                       (miss_way == 1'b0)  ? datas0[set_in][offset_in] :
                                                             datas1[set_in][offset_in]) : res_rdata_r;
                        next_state  = resp_done ? (req_is_write ? STORE_WORD : IDLE) : LOAD_CACHE;
                    end

                    default: begin
                        // Wait for returning memory word
                    end
                endcase
            end

            // RUNS POST MISS OR POST HIT
            STORE_WORD: begin
                busy_r      = 1'b1;
                mem_wen_r   = i_mem_ready && !hold_valid;
                mem_addr_r  = (i_mem_ready && !hold_valid) ? i_req_addr  : 32'b0;
                mem_wdata_r = (i_mem_ready && !hold_valid) ? masked_data : 32'b0;

                case (i_mem_ready && !hold_valid)
                    1'b1: begin
                        // Keep busy until the write is accepted at the clock edge.
                        write_enable_to_cache = 1'b1;
                        next_state            = IDLE;
                        next_data_0 = store_way_0  ? masked_data : datas0[set_in][offset_in];
                        next_data_1 = !store_way_0 ? masked_data : datas1[set_in][offset_in];
                        next_nru    = store_way_0  ? 1'b1 : 1'b0;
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
    // Fill in your implementation here.
endmodule