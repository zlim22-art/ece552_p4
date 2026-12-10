
`default_nettype none

module hart #(
    // After reset, the program counter (PC) should be initialized to this
    // address and start executing instructions from there.
    parameter RESET_ADDR = 32'h00000000
) (
    // Global clock.
    input  wire        i_clk,
    // Synchronous active-high reset.
    input  wire        i_rst,
    // Instruction fetch goes through a read only instruction memory (imem)
    // port. The port accepts a 32-bit address (e.g. from the program counter)
    // per cycle and sequentially returns a 32-bit instruction word. For
    // projects 6 and 7, this memory has been updated to be more realistic
    // - reads are no longer combinational, and both read and write accesses
    // take multiple cycles to complete.
    //
    // The testbench memory models a fixed, multi cycle memory with partial
    // pipelining. The memory will accept a new request every N cycles by
    // asserting `mem_ready`, and if a request is made, the memory perform
    // the request (read or write) after M cycles, asserting mem_valid to
    // indicate the read data is ready (or the write is complete). Requests
    // are completed in order. The values of N and M are deterministic, but
    // may change between test cases - you must design your CPU to work
    // correctly by looking at `mem_ready` and `mem_valid` rather than
    // hardcoding a latency assumption.
    //
    // 32-bit read address for the instruction memory. This is expected to be
    // 4 byte aligned - that is, the two LSBs should be zero.
    output wire [31:0] o_imem_raddr,
    // Instruction word fetched from memory, available sequentially some
    // M cycles after a request (imem_ren) is issued.
    input  wire [31:0] i_imem_rdata,
    // Read/write address for the data memory. This should be 32-bit aligned
    // (i.e. the two LSB should be zero). See `o_dmem_mask` for how to perform
    // half-word and byte accesses at unaligned addresses.
    output wire [31:0] o_dmem_addr,
    // When asserted, the memory will perform a read at the aligned address
    // specified by `i_addr` and return the 32-bit word at that address
    // immediately (i.e. combinationally). It is illegal to assert this and
    // `o_dmem_wen` on the same cycle.
    output wire        o_dmem_ren,
    // When asserted, the memory will perform a write to the aligned address
    // `o_dmem_addr`. When asserted, the memory will write the bytes in
    // `o_dmem_wdata` (specified by the mask) to memory at the specified
    // address. It is illegal to assert this and `o_dmem_ren` on the same
    // cycle.
    output wire        o_dmem_wen,
    // The 32-bit word to write to memory when `o_dmem_wen` is asserted. When
    // write enable is asserted, the byte lanes specified by the mask will be
    // written to the memory word at the aligned address at the next rising
    // clock edge. The other byte lanes of the word will be unaffected.
    output wire [31:0] o_dmem_wdata,
    // The dmem interface expects word (32 bit) aligned addresses. However,
    // the processor supports byte and half-word loads and stores at unaligned and
    // 16-bit aligned addresses, respectively. To support this, the access
    // mask specifies which bytes within the 32-bit word are actually read
    // from or written to memory.
    //
    // To perform a half-word read at address 0x00001002, align `o_dmem_addr`
    // to 0x00001000, assert `o_dmem_ren`, and set the mask to 0b1100 to
    // indicate that only the upper two bytes should be read. Only the upper
    // two bytes of `i_dmem_rdata` can be assumed to have valid data; to
    // calculate the final value of the `lh[u]` instruction, shift the rdata
    // word right by 16 bits and sign/zero extend as appropriate.
    
    // **NEW**
    // Issue a read request to the memory on this cycle. This should not be
    // asserted if `i_imem_ready` is not asserted.
    output wire        o_imem_ren,
    
    // Indicates that the memory is ready to accept a new read request.
    input  wire        i_imem_ready,

    // Indicates that a valid instruction word is being returned from memory.
    input  wire        i_imem_valid,

    // Data memory accesses go through a separate read/write data memory (dmem)
    // that is shared between read (load) and write (stored). The port accepts
    // a 32-bit address, read or write enable, and mask (explained below) each
    // cycle.
    //
    // The timing of the dmem interface is the same as the imem interface. See
    // the documentation above.
    //
    // Indicates that the memory is ready to accept a new read or write request.
    input  wire        i_dmem_ready,

    // Indicates that a valid data word is being returned from memory.
    input  wire        i_dmem_valid,

    // The dmem interface expects word (32 bit) aligned addresses. However,
    // the processor supports byte and half-word loads and stores at unaligned
    // and 16-bit aligned addresses, respectively. To support this, the access
    // mask specifies which bytes within the 32-bit word are actually read
    // from or written to memory.
    //
    // To perform a half-word read at address 0x00001002, align `o_dmem_addr`
    // to 0x00001000, assert `o_dmem_ren`, and set the mask to 0b1100 to
    // indicate that only the upper two bytes should be read. Only the upper
    // two bytes of `i_dmem_rdata` can be assumed to have valid data; to
    // calculate the final value of the `lh[u]` instruction, shift the rdata
    // word right by 16 bits and sign/zero extend as appropriate.
    //
    // To perform a byte write at address 0x00002003, align `o_dmem_addr` to
    // `0x00002000`, assert `o_dmem_wen`, and set the mask to 0b1000 to
    // indicate that only the upper byte should be written. On the next clock
    // cycle, the upper byte of `o_dmem_wdata` will be written to memory, with
    // the other three bytes of the aligned word unaffected. Remember to shift
    // the value of the `sb` instruction left by 24 bits to place it in the
    // appropriate byte lane.
    output wire [ 3:0] o_dmem_mask,
    // The 32-bit word read from data memory. When `o_dmem_ren` is asserted,
    // this will immediately reflect the contents of memory at the specified
    // address, for the bytes enabled by the mask. When read enable is not
    // asserted, or for bytes not set in the mask, the value is undefined.
    input  wire [31:0] i_dmem_rdata,
    // The output `retire` interface is used to signal to the testbench that
    // the CPU has completed and retired an instruction. A single cycle
    // implementation will assert this every cycle; however, a pipelined
    // implementation that needs to stall (due to internal hazards or waiting
    // on memory accesses) will not assert the signal on cycles where the
    // instruction in the writeback stage is not retiring.
    //
    // Asserted when an instruction is being retired this cycle. If this is
    // not asserted, the other retire signals are ignored and may be left invalid.
    output wire        o_retire_valid,
    // The 32 bit instruction word of the instrution being retired. This
    // should be the unmodified instruction word fetched from instruction
    // memory.
    output wire [31:0] o_retire_inst,
    // Asserted if the instruction produced a trap, due to an illegal
    // instruction, unaligned data memory access, or unaligned instruction
    // address on a taken branch or jump.
    output wire        o_retire_trap,
    // Asserted if the instruction is an `ebreak` instruction used to halt the
    // processor. This is used for debugging and testing purposes to end
    // a program.
    output wire        o_retire_halt,
    // The first register address read by the instruction being retired. If
    // the instruction does not read from a register (like `lui`), this is
    // don't-care -- the grading testbench doesn't look at it in that case.
    output wire [ 4:0] o_retire_rs1_raddr,
    // The second register address read by the instruction being retired. If
    // the instruction does not read from a second register (like `addi`),
    // this is don't-care -- the grading testbench doesn't look at it in that
    // case.
    output wire [ 4:0] o_retire_rs2_raddr,
    // The first source register data read from the register file (in the
    // decode stage) for the instruction being retired. If rs1 is 5'd0, this
    // should also be 32'd0.
    output wire [31:0] o_retire_rs1_rdata,
    // The second source register data read from the register file (in the
    // decode stage) for the instruction being retired. If rs2 is 5'd0, this
    // should also be 32'd0.
    output wire [31:0] o_retire_rs2_rdata,
    // The destination register address written by the instruction being
    // retired. If the instruction does not write to a register (like `sw`),
    // this should be 5'd0.
    output wire [ 4:0] o_retire_rd_waddr,
    // The destination register data written to the register file in the
    // writeback stage by this instruction. If rd is 5'd0, this field is
    // ignored and can be treated as a don't care.
    output wire [31:0] o_retire_rd_wdata,
    output wire [31:0] o_retire_dmem_addr,
    output wire        o_retire_dmem_ren,
    output wire        o_retire_dmem_wen,
    output wire [ 3:0] o_retire_dmem_mask,
    output wire [31:0] o_retire_dmem_wdata,
    output wire [31:0] o_retire_dmem_rdata,
    // The current program counter of the instruction being retired - i.e.
    // the instruction memory address that the instruction was fetched from.
    output wire [31:0] o_retire_pc,
    // the next program counter after the instruction is retired. For most
    // instructions, this is `o_retire_pc + 4`, but must be the branch or jump
    // target for *taken* branches and jumps.
    output wire [31:0] o_retire_next_pc

`ifdef RISCV_FORMAL
    ,`RVFI_OUTPUTS
`endif
);
    // fetch
    wire [31:0] pc;
    wire [31:0] if_inst;
    wire [31:0] if_predicted_next_pc;
    wire [4:0] if_prediction_index;
    wire if_valid;

    // decode
    wire [31:0] pc_plus4;
    wire [31:0] rs1_data, rs2_data, imm;
    wire [4:0] id_rd_addr;
    wire is_rtype, is_itype_alu, is_load, is_store, is_branch;
    wire is_jal, is_jalr, is_lui, is_auipc;
    wire [2:0]  alu_opsel;
    wire alu_sub, alu_unsigned, alu_arith;
    wire is_ebreak;
    
    wire [31:0] id_pc;
    wire [31:0] id_inst;
    wire [31:0] id_predicted_next_pc;
    wire [4:0] id_prediction_index;
    wire [4:0]  id_rs1_addr;
    wire [4:0]  id_rs2_addr;
    
    wire id_valid;
    wire [5:0] id_flags;
    wire invalid_instruction;
    wire [10:0] id_inst_vector;

    // execute 
    wire [31:0] alu_result;
    wire alu_eq, alu_slt, alu_n, alu_z, alu_v, alu_c;

    wire [31:0] ex_next_pc;
    wire [31:0] ex_pc;
    wire [31:0] ex_inst;
    wire [31:0] ex_imm;
    wire [31:0] ex_rs1_data;
    wire [31:0] ex_rs2_data;
    wire [4:0] ex_rs1_addr;
    wire [4:0] ex_rs2_addr;
    wire [4:0] ex_rd_addr;
    wire ex_is_auipc;
    wire ex_is_jal;
    wire ex_is_jalr;
    wire ex_is_branch;
    wire ex_is_load;
    wire ex_is_store;
    wire ex_is_rtype;
    wire ex_is_itype;
    wire ex_is_lui;
    wire [5:0] ex_flag;
    wire [5:0] ex_mem_flgs;
    wire [5:0] mem_wb_flgs;
    wire ex_i_sub;
    wire ex_i_arith;
    wire ex_i_unsigned;
    wire [2:0] ex_op_sell;
    wire ex_regwrite;
    wire ex_valid;
    wire ex_is_ebreak;
    wire ex_invalid_instruction;
    wire id_redirect_raw;
    wire [31:0] id_next_pc;
    wire id_redirect;
    wire predictor_resolve;
    wire [31:0] predictor_target;
    wire [10:0] ex_inst_vector;

    // memory 
    wire [31:0] load_data;

    wire [31:0] mem_pc;
    wire [31:0] mem_inst_word; 
    wire [31:0] mem_imm;
    wire [31:0] mem_rs1_data;
    wire [31:0] mem_rs2_data;
    wire [31:0] mem_alu_result;
    wire [4:0] mem_rs1_addr;
    wire [4:0] mem_rs2_addr;
    wire [4:0] mem_rd_addr;
    wire [31:0] mem_next_pc;
    wire mem_is_auipc;
    wire mem_is_jal;
    wire mem_is_jalr;
    wire mem_is_branch;
    wire mem_is_load;
    wire mem_is_store;
    wire mem_is_rtype;
    wire mem_is_itype;
    wire mem_is_lui;
    wire mem_regwrite;
    wire memory_misaligned;
    wire mem_trap;
    wire mem_valid;
    wire mem_is_ebreak;
    wire mem_invalid_instruction;
    wire [31:0] dmem_addr_wire;
    wire dmem_ren_wire;
    wire dmem_wen_wire;
    wire [3:0] dmem_mask_wire;
    wire [31:0] dmem_wdata_wire;
    wire [10:0] mem_inst_vector;

    // write-back
    wire [31:0] wb_mem_pc;
    wire [31:0] wb_pc_rslt;
    wire [31:0] wb_imm;
    wire [31:0] wb_load_rslt;
    wire [31:0] wb_alu_result;
    wire [31:0] wb_inst;
    wire [4:0] wb_write_dad_addrs;
    wire [4:0] wb_rs1_addr;
    wire [4:0] wb_rs2_addr;
    wire [31:0] wb_rs1_data; 
    wire [31:0] wb_rs2_data; 
    wire wb_is_lui;
    wire wb_is_jal;
    wire wb_is_jalr;
    wire wb_is_load;
    wire wb_writes_rd;
    wire wb_valid;
    wire wb_is_ebreak;
    wire wb_trap;
    wire [4:0] wb_rd_addr;
    wire [31:0] wb_rd_data;
    wire wb_regwrite;
    wire [31:0] wb_dmem_addr;
    wire wb_dmem_ren;
    wire wb_dmem_wen;
    wire [3:0] wb_dmem_mask;
    wire [31:0] wb_dmem_wdata;
    wire [31:0] wb_dmem_rdata;
    wire [10:0] wb_inst_vector;

    // hazard control signals
    wire valid_id;
    wire hazard_trap;
    wire stall_pc;
    wire freeze_pc;
    wire stall_if_id;
    wire stall_ex_mem, stall_id_ex, stall_mem_wb;
    wire clear_ex_mem, clear_id_ex, clear_if_id, clear_mem_wb;

    // forwarding 
    wire ex_ex_forwarding_rs1, ex_ex_forwarding_rs2;
    wire mem_ex_forwarding_rs1, mem_ex_forwarding_rs2;
    wire [31:0] forwarded_rs1, forwarded_rs2;
    wire [31:0] forwarded_data;

    reg inst_pending, discard_pending, dmem_pending;
    reg [31:0] requested_pc;
    wire ifid_buffer_full, fetch_accepted;
    wire icache_busy, dcache_busy, icache_req;
    wire [31:0] icache_addr, dcache_rdata;
    wire mem_wait;

    // pc control to decode signals
    wire id_control;
    wire id_control_wait;
    wire id_ex_match1, id_ex_match2;
    wire id_mem_match1, id_mem_match2;
    wire id_wb_match1, id_wb_match2;

    wire [31:0] mem_rd_data;
    wire ex_id_forwarding_rs1, ex_id_forwarding_rs2;
    wire [31:0] ex_id_forwarding_data;
    wire id_resolve_hazard;

    wire [31:0] id_pc4, ex_pc4, mem_pc4, wb_pc4;
    wire [31:0] mem_rslt_data, ex_rslt_data;

    // first we fetch
    fetch #(
        .RESET_ADDR(RESET_ADDR)
    ) fetch_inst (
        .clk(i_clk),
        .rst_n(~i_rst),
        .stall(!fetch_accepted),
        .redirect(id_redirect),
        .next_pc(id_next_pc),
        .resolve_valid(predictor_resolve),
        .resolve_conditional(is_branch),
        .resolve_taken(is_branch ? id_redirect_raw : 1'b1),
        .resolve_pc(id_pc),
        .resolve_target(predictor_target),
        .resolve_prediction_index(id_prediction_index),
        .current_pc(pc),
        .pc_plus4(pc_plus4),
        .predicted_next_pc(if_predicted_next_pc),
        .prediction_index(if_prediction_index)
    );

    data_cache cache_data (
        .i_clk(i_clk), .i_rst(i_rst),
        .i_mem_ready(i_dmem_ready), .i_mem_valid(i_dmem_valid),
        .o_mem_addr(o_dmem_addr), .o_mem_ren(o_dmem_ren),
        .o_mem_wen(o_dmem_wen), .o_mem_wdata(o_dmem_wdata),
        .i_mem_rdata(i_dmem_rdata), .o_busy(dcache_busy),
        .i_req_addr(dmem_addr_wire),
        .i_req_ren(dmem_ren_wire && !dmem_pending),
        .i_req_wen(dmem_wen_wire && !dmem_pending),
        .i_req_mask(dmem_mask_wire), .i_req_wdata(dmem_wdata_wire),
        .o_res_rdata(dcache_rdata)
    );

    assign icache_addr = inst_pending ? requested_pc : pc;

    assign icache_req = !i_rst && 
        !inst_pending &&
        !ifid_buffer_full && 
        !clear_if_id && 
        !id_redirect;

    assign if_valid = !i_rst && 
        !icache_busy &&
        (icache_req || inst_pending) && 
        !discard_pending && 
        !id_redirect;

    assign fetch_accepted = if_valid && 
        !ifid_buffer_full && 
        !clear_if_id;

    always @(posedge i_clk) begin
        if (i_rst) begin
            inst_pending <= 1'b0;
            discard_pending <= 1'b0;
            requested_pc <= RESET_ADDR;
        end else begin
            if (icache_req && icache_busy) begin
                inst_pending <= 1'b1;
                requested_pc <= pc;
            end
            if (inst_pending && !icache_busy) begin
                inst_pending <= 1'b0;
                discard_pending <= 1'b0;
            end else if (inst_pending && id_redirect) begin
                discard_pending <= 1'b1;
            end
        end
    end

    // then we go into the instruction fetch pipe where stalling or flushing can occur
    if_id_pipline if_id_inst (
        .clk(i_clk),
        .rst_n(~i_rst),
        
        .if_pc(icache_addr),
        .if_inst(if_inst),
        .if_predicted_next_pc(if_predicted_next_pc),
        .if_prediction_index(if_prediction_index),
        .if_valid(if_valid),
        .pc_plus4(pc_plus4),

        .id_pc(id_pc),
        .id_inst(id_inst),
        .id_predicted_next_pc(id_predicted_next_pc),
        .id_prediction_index(id_prediction_index),
        .id_valid(id_valid),
        .id_pc4(id_pc4),

        .stall(stall_if_id),
        .flush(clear_if_id),

        .buffer_full(ifid_buffer_full)
    );

    // stall branches and JALR until all required operands are in the RF.
    // assign id_control = id_valid && (is_branch || is_jalr);

    // assign id_ex_match1 = ex_regwrite && (ex_rd_addr == id_rs1_addr);
    // assign id_ex_match2 = ex_regwrite && (ex_rd_addr == id_rs2_addr);
    // assign id_mem_match1 = mem_regwrite && (mem_rd_addr == id_rs1_addr);
    // assign id_mem_match2 = mem_regwrite && (mem_rd_addr == id_rs2_addr);
    // assign id_wb_match1 = wb_regwrite && (wb_rd_addr == id_rs1_addr);
    // assign id_wb_match2 = wb_regwrite && (wb_rd_addr == id_rs2_addr);

    // assign id_control_wait = id_control && (
    //     (id_ex_match1 && !ex_id_forwarding_rs1) ||
    //     (!id_ex_match1 && (id_mem_match1 || id_wb_match1)) ||
    //     (is_branch && ((id_ex_match2 && !ex_id_forwarding_rs2) || (!id_ex_match2 && (id_mem_match2 || id_wb_match2))))
    // );

    assign predictor_resolve = id_valid &&
        !id_resolve_hazard &&
        !mem_wait &&
        (is_branch || is_jal || is_jalr) &&
        !invalid_instruction;
    assign predictor_target = is_branch ? (id_pc + imm) : id_next_pc;
    assign id_redirect = predictor_resolve &&
        (id_next_pc != id_predicted_next_pc);

    // after first pipe, we decode to find out what the instruction is
    decode decode_inst (
        .clk(i_clk),
        .rst_n(~i_rst),
        .instruction(id_inst),
        .pc_curr(id_pc),
        .pc_plus4(id_pc4),
        .pc_nxt(id_next_pc),
        .redirect(id_redirect_raw),

        .ex_id_forwarding_rs1(ex_id_forwarding_rs1),
        .ex_id_forwarding_rs2(ex_id_forwarding_rs2),
        .ex_id_forwarding_data(ex_id_forwarding_data),

        .write_dad_addrs(wb_rd_addr),
        .wb_load_rslt(wb_rd_data),
        .wb_write_enable(wb_regwrite),
        .rs1_data(rs1_data),
        .rs2_data(rs2_data),
        .imm(imm),
        .flag(id_flags),
        .is_rtype(is_rtype),
        .is_itype_alu(is_itype_alu),
        .is_load(is_load),
        .is_store(is_store),
        .is_branch(is_branch),
        .is_jal(is_jal),
        .is_jalr(is_jalr),
        .is_lui(is_lui),
        .is_auipc(is_auipc),
        .o_opsel(alu_opsel),
        .o_sub(alu_sub),
        .o_unsigned(alu_unsigned),
        .o_arith(alu_arith),
        .invalid_instruction(invalid_instruction),
        .is_ebreak(is_ebreak),
        .rs1_addr(id_rs1_addr),
        .rs2_addr(id_rs2_addr),
        .rd_addr(id_rd_addr),
        .inst_vector(id_inst_vector)
    );

    // after decoding, we enter decode pipe where stalling or flushing can occur
    id_ex_pipeline id_ex_inst (
        .id_inst_vector(id_inst_vector),
        .clk(i_clk),
        .rst_n(~i_rst),
        
        .id_pc(id_pc),
        .id_next_pc(id_next_pc),
        .id_inst(id_inst),
        .id_valid(id_valid),
        .imm(imm),
        .rs1_data(rs1_data),
        .rs2_data(rs2_data),
        .rs1_addr(id_rs1_addr),
        .rs2_addr(id_rs2_addr),
        .rd_addr(id_rd_addr),
        .is_auipc(is_auipc),
        .is_jal(is_jal),
        .is_jalr(is_jalr),
        .is_branch(is_branch),
        .is_load(is_load),
        .is_store(is_store),
        .is_rtype(is_rtype),
        .is_itype(is_itype_alu),
        .is_lui(is_lui),
        .flag(id_flags),
        .i_sub(alu_sub),
        .i_arith(alu_arith),
        .i_unsigned(alu_unsigned),
        .op_sell(alu_opsel),
        .is_ebreak(is_ebreak),
        .invalid_instruction(invalid_instruction),
        .id_pc4(id_pc4),

        .ex_pc(ex_pc),
        .ex_next_pc(ex_next_pc),
        .ex_inst(ex_inst),
        .ex_imm(ex_imm),
        .ex_rs1_data(ex_rs1_data),
        .ex_rs2_data(ex_rs2_data),
        .ex_rs1_addr(ex_rs1_addr),
        .ex_rs2_addr(ex_rs2_addr),
        .ex_rd_addr(ex_rd_addr),
        .ex_is_auipc(ex_is_auipc),
        .ex_is_jal(ex_is_jal),
        .ex_is_jalr(ex_is_jalr),
        .ex_is_branch(ex_is_branch),
        .ex_is_load(ex_is_load),
        .ex_is_store(ex_is_store),
        .ex_is_rtype(ex_is_rtype),
        .ex_is_itype(ex_is_itype),
        .ex_is_lui(ex_is_lui),
        .ex_flag(ex_flag),
        .ex_i_sub(ex_i_sub),
        .ex_i_arith(ex_i_arith),
        .ex_i_unsigned(ex_i_unsigned),
        .ex_op_sell(ex_op_sell),
        .ex_valid(ex_valid),
        .ex_is_ebreak(ex_is_ebreak),
        .ex_invalid_instruction(ex_invalid_instruction),
        .ex_inst_vector(ex_inst_vector),
        .ex_pc4(ex_pc4),

        .flush(clear_id_ex),
        .stall(stall_id_ex)
    );
    
    // after that, we perform required operations in executre through alu
    execute execute_inst (
        .alu_opsel(ex_op_sell),
        .alu_sub(ex_i_sub),
        .alu_unsigned(ex_i_unsigned),
        .alu_arith(ex_i_arith),
        .is_auipc(ex_is_auipc),
        .flag(ex_flag),
        .pc(ex_pc),
        //.instruction(ex_inst),
        .rs1_data(forwarded_rs1),
        .rs2_data(forwarded_rs2),
        .imm(ex_imm),
        .is_jal(ex_is_jal),
        .is_jalr(ex_is_jalr),
        .is_lui(ex_is_lui),
        .ex_pc4(ex_pc4),
        //.is_ebreak(ex_is_ebreak),
        .alu_result(alu_result),
        .alu_eq(alu_eq),
        .alu_slt(alu_slt),
        .alu_n(alu_n),
        .alu_z(alu_z),
        .alu_v(alu_v),
        .alu_c(alu_c),
        .ex_rslt_data(ex_rslt_data)
    );

    assign ex_regwrite =
        ex_valid &&
        !ex_invalid_instruction &&
        (ex_is_rtype ||
        ex_is_itype ||
        ex_is_load ||
        ex_is_lui ||
        ex_is_auipc ||
        ex_is_jal ||
        ex_is_jalr) &&
        (ex_rd_addr != 5'd0);

    assign ex_id_forwarding_data = ex_rslt_data;

    // data used for ex-ex forwarding right after ex/mem pipe
    assign forwarded_data = mem_rslt_data;

    // Preserve operands forwarded from WB while EX is frozen.
    reg held_rs1_valid, held_rs2_valid;
    reg [31:0] held_rs1, held_rs2;

    always @(posedge i_clk) begin
        if (i_rst || !stall_id_ex || clear_id_ex) begin
            held_rs1_valid <= 1'b0;
            held_rs2_valid <= 1'b0;
            held_rs1 <= 32'b0;
            held_rs2 <= 32'b0;
        end else begin
            if (mem_ex_forwarding_rs1 && !ex_ex_forwarding_rs1) begin
                held_rs1 <= wb_rd_data;
                held_rs1_valid <= 1'b1;
            end
            if (mem_ex_forwarding_rs2 && !ex_ex_forwarding_rs2) begin
                held_rs2 <= wb_rd_data;
                held_rs2_valid <= 1'b1;
            end
        end
    end

    assign forwarded_rs1 = ex_ex_forwarding_rs1 ? forwarded_data :
                           mem_ex_forwarding_rs1 ? wb_rd_data :
                           held_rs1_valid ? held_rs1 : 
                           ex_rs1_data;

    assign forwarded_rs2 = ex_ex_forwarding_rs2 ? forwarded_data :
                           mem_ex_forwarding_rs2 ? wb_rd_data :
                           held_rs2_valid ? held_rs2 : 
                           ex_rs2_data;

    // then we pass alu result into mem stage through ex_mem pipe(stalling and flushing doesnt occur)
    ex_mem_pipeline ex_mem_inst (
        .ex_inst_vector(ex_inst_vector),
        .clk(i_clk),
        .rst_n(~i_rst),
        
        .ex_pc(ex_pc),
        .ex_inst(ex_inst),
        .ex_imm(ex_imm),
        .ex_rs1_data(forwarded_rs1),
        .ex_rs2_data(forwarded_rs2),
        .ex_is_auipc(ex_is_auipc),
        .ex_is_jal(ex_is_jal),
        .ex_is_jalr(ex_is_jalr),
        .ex_is_branch(ex_is_branch),
        .ex_is_load(ex_is_load),
        .ex_is_store(ex_is_store),
        .ex_is_rtype(ex_is_rtype),
        .ex_is_itype(ex_is_itype),
        .ex_is_lui(ex_is_lui),
        .alu_result(alu_result),
        .ex_next_pc(ex_next_pc),
        .ex_valid(ex_valid),
        .ex_is_ebreak(ex_is_ebreak),
        .ex_invalid_instruction(ex_invalid_instruction),
        .ex_rs1_addr(ex_rs1_addr),
        .ex_rs2_addr(ex_rs2_addr),
        .ex_flag(ex_flag),
        .ex_rd_addr(ex_rd_addr),
        .ex_pc4(ex_pc4),
        .ex_rslt_data(ex_rslt_data),

        .mem_flag(ex_mem_flgs),
        .mem_pc(mem_pc),
        .mem_inst(mem_inst_word),
        .mem_imm(mem_imm),
        .mem_rs1_data(mem_rs1_data),
        .mem_rs2_data(mem_rs2_data),
        .mem_alu_result(mem_alu_result),
        .mem_is_auipc(mem_is_auipc),
        .mem_is_jal(mem_is_jal),
        .mem_is_jalr(mem_is_jalr),
        .mem_is_branch(mem_is_branch),
        .mem_is_load(mem_is_load),
        .mem_is_store(mem_is_store),
        .mem_is_rtype(mem_is_rtype),
        .mem_is_itype(mem_is_itype),
        .mem_is_lui(mem_is_lui),
        .mem_valid(mem_valid),
        .mem_is_ebreak(mem_is_ebreak),
        .mem_invalid_instruction(mem_invalid_instruction),
        .mem_next_pc(mem_next_pc),
        .mem_rs1_addr(mem_rs1_addr),
        .mem_rs2_addr(mem_rs2_addr),
        .mem_rd_addr(mem_rd_addr),
        .mem_inst_vector(mem_inst_vector),
        .mem_pc4(mem_pc4),
        .mem_rslt_data(mem_rslt_data),

        .flush(clear_ex_mem),
        .stall(stall_ex_mem)
    );

    // checking any invalid instr or invalid mem access
    assign mem_trap = mem_invalid_instruction || memory_misaligned;

    assign mem_regwrite = mem_valid &&
        !mem_trap &&
        (mem_is_rtype ||
        mem_is_itype ||
        mem_is_load ||
        mem_is_lui ||
        mem_is_auipc ||
        mem_is_jal ||
        mem_is_jalr) &&
        (mem_rd_addr != 5'd0);

    assign o_dmem_mask = 4'b1111;
    assign mem_wait = dcache_busy;

    always @(posedge i_clk) begin
        if (i_rst) begin
            dmem_pending <= 1'b0;
        end else if (dmem_pending && !dcache_busy) begin
            dmem_pending <= 1'b0;
        end else if (!dmem_pending && (dmem_ren_wire || dmem_wen_wire) && dcache_busy) begin
            dmem_pending <= 1'b1;
        end
    end

    ins_cache cache_inst (
        .i_clk(i_clk), .i_rst(i_rst),
        .i_mem_ready(i_imem_ready), .i_mem_valid(i_imem_valid),
        .o_mem_addr(o_imem_raddr), .o_mem_ren(o_imem_ren),
        .o_mem_wen(), .o_mem_wdata(), .i_mem_rdata(i_imem_rdata),
        .o_busy(icache_busy), .i_req_addr(icache_addr),
        .i_req_ren(icache_req), .i_req_wen(1'b0),
        .i_req_mask(4'b1111), .i_req_wdata(32'd0),
        .o_res_rdata(if_inst)
    );

    // this is where data memory is accessed and load data is generated. This is also where misaligned memory access is detected
    mem mem_inst (
        .i_dmem_rdata(dcache_rdata),
        .rs2_data(mem_rs2_data),
        .alu_result(mem_alu_result),
        .instruction(mem_inst_word),
        .is_load(mem_is_load),
        .is_store(mem_is_store),
        .illegal_instruction(mem_invalid_instruction),
        .mem_valid(mem_valid),
        .i_rst(i_rst),
        .load_data(load_data),
        .o_dmem_addr(dmem_addr_wire),
        .o_dmem_mask(dmem_mask_wire),
        .o_dmem_wdata(dmem_wdata_wire),
        .o_dmem_ren(dmem_ren_wire),
        .o_dmem_wen(dmem_wen_wire),
        .memory_misaligned(memory_misaligned)
    );

    assign mem_rd_data = mem_is_load ? load_data : mem_rslt_data;
    
    // after memory access, we enter final pipe into write back stage
    mem_wb_pipline mem_wb_inst (
        .mem_inst_vector(mem_inst_vector),
        .clk(i_clk),
        .rst_n(~i_rst),
        
        .mem_flag(ex_mem_flgs),
        .wb_flag(mem_wb_flgs),
        .mem_pc(mem_pc),
        .pc_rslt(mem_next_pc),
        .imm(mem_imm),
        .load_rslt(load_data),
        .alu_result(mem_alu_result),
        .mem_inst(mem_inst_word),
        .write_dad_addrs(mem_rd_addr),
        .mem_rs1_addr(mem_rs1_addr),
        .mem_rs2_addr(mem_rs2_addr),
        .mem_rs1_data(mem_rs1_data),
        .mem_rs2_data(mem_rs2_data),
        .is_lui(mem_is_lui),
        .is_jal(mem_is_jal),
        .is_jalr(mem_is_jalr),
        .is_load(mem_is_load),
        .mem_regwrite(mem_regwrite && !mem_wait),
        .mem_valid(mem_valid && !mem_wait),
        .mem_is_ebreak(mem_is_ebreak),
        .mem_trap(mem_trap),
        .mem_dmem_addr(dmem_addr_wire),
        .mem_dmem_ren(dmem_ren_wire),
        .mem_dmem_wen(dmem_wen_wire),
        .mem_dmem_mask(dmem_mask_wire),
        .mem_dmem_wdata(dmem_wdata_wire),
        .mem_dmem_rdata(dcache_rdata),
        .mem_rd_data(mem_rd_data),
        .mem_pc4(mem_pc4),

        .wb_mem_pc(wb_mem_pc),
        .wb_pc_rslt(wb_pc_rslt),
        .wb_imm(wb_imm),
        .wb_load_rslt(wb_load_rslt),
        .wb_alu_result(wb_alu_result),
        .wb_inst(wb_inst),
        .wb_write_dad_addrs(wb_write_dad_addrs),
        .wb_rs1_addr(wb_rs1_addr),
        .wb_rs2_addr(wb_rs2_addr),
        .wb_rs1_data(wb_rs1_data),
        .wb_rs2_data(wb_rs2_data),
        .wb_is_lui(wb_is_lui),
        .wb_is_jal(wb_is_jal),
        .wb_is_jalr(wb_is_jalr),
        .wb_is_load(wb_is_load),
        .wb_writes_rd(wb_writes_rd),
        .wb_valid(wb_valid),
        .wb_is_ebreak(wb_is_ebreak),
        .wb_trap(wb_trap),
        .wb_dmem_addr(wb_dmem_addr),
        .wb_dmem_ren(wb_dmem_ren),
        .wb_dmem_wen(wb_dmem_wen),
        .wb_dmem_mask(wb_dmem_mask),
        .wb_dmem_wdata(wb_dmem_wdata),
        .wb_dmem_rdata(wb_dmem_rdata),
        .wb_inst_vector(wb_inst_vector),
        .wb_rd_data(wb_rd_data),
        .wb_pc4(wb_pc4),

        .flush(clear_mem_wb),
        .stall(stall_mem_wb)
    );
    
    assign valid_id = id_valid;

    // this is to handle RAW hazards and branch control hazards
    hazard_forward_ctrl hazard_fw_inst (
        // from id stage
        .id_rs1_addr(id_rs1_addr),
        .id_rs2_addr(id_rs2_addr),
        .id_inst_vector(id_inst_vector),
        .valid_id(valid_id),
        .is_load(is_load),
        .is_store(is_store),
        .id_flags(id_flags),
        .ebreak_triggered(is_ebreak),

        // from execute stage
        .ex_rs1_addr(ex_rs1_addr),
        .ex_rs2_addr(ex_rs2_addr),
        .ex_inst_vector(ex_inst_vector),
        .valid_ex(ex_valid),
        .ex_is_load(ex_is_load),
        .ex_is_store(ex_is_store),
        .id_ex_flgs(ex_flag),
        .ex_rd_addr(ex_rd_addr),
        .id_redirect(id_redirect),

        // from mem stage
        .mem_rs1_addr(mem_rs1_addr),
        .mem_rs2_addr(mem_rs2_addr),
        .mem_inst_vector(mem_inst_vector),
        .valid_mem(mem_valid),
        .mem_is_load(mem_is_load),
        .mem_is_store(mem_is_store),
        .ex_mem_flgs(ex_mem_flgs),
        .mem_rd_addr(mem_rd_addr),
        .mem_wait(mem_wait),

        // from write back stage
        .wb_rs1_addr(wb_rs1_addr),
        .wb_rs2_addr(wb_rs2_addr),
        .wb_inst_vector(wb_inst_vector),
        .valid_wb(wb_valid),
        .mem_wb_flgs(mem_wb_flgs),
        .wb_rd_addr(wb_rd_addr),
        
        // control signals
        .freeze_pc(freeze_pc),
        .stall_ex_mem(stall_ex_mem),
        .stall_id_ex(stall_id_ex),
        .stall_if_id(stall_if_id),
        .stall_mem_wb(stall_mem_wb),
        .clear_ex_mem(clear_ex_mem),
        .clear_id_ex(clear_id_ex),
        .clear_if_id(clear_if_id),
        .clear_mem_wb(clear_mem_wb),
        .o_trap(hazard_trap),

        // forwarding signals
        .ex_ex_forwarding_rs1(ex_ex_forwarding_rs1),
        .ex_ex_forwarding_rs2(ex_ex_forwarding_rs2),
        .mem_ex_forwarding_rs1(mem_ex_forwarding_rs1),
        .mem_ex_forwarding_rs2(mem_ex_forwarding_rs2),
        .ex_id_forwarding_rs1(ex_id_forwarding_rs1),
        .ex_id_forwarding_rs2(ex_id_forwarding_rs2),

        .id_resolve_hazard(id_resolve_hazard)
    );

    // assign wb_rd_data =
    //     wb_is_lui ? wb_imm :
    //     (wb_is_jal || wb_is_jalr) ?
    //         (wb_mem_pc + 32'd4) :
    //     wb_is_load ? wb_load_rslt :
    //     wb_alu_result;

    assign wb_rd_addr = wb_write_dad_addrs;

    assign wb_regwrite =
        wb_valid &&
        wb_writes_rd &&
        !wb_trap &&
        (wb_rd_addr != 5'd0);
    
    // retire stage signals
    wire wb_uses_rs1 = wb_valid && (wb_inst[6:0] == 7'b0110011 || wb_inst[6:0] == 7'b0010011 || wb_inst[6:0] == 7'b0000011 || wb_inst[6:0] == 7'b0100011 || wb_inst[6:0] == 7'b1100011 || wb_inst[6:0] == 7'b1100111);
    wire wb_uses_rs2 = wb_valid && (wb_inst[6:0] == 7'b0110011 || wb_inst[6:0] == 7'b0100011 || wb_inst[6:0] == 7'b1100011);

    assign o_retire_valid = wb_valid;
    assign o_retire_inst = wb_inst;
    assign o_retire_trap = wb_trap;
    assign o_retire_halt = wb_is_ebreak;
    assign o_retire_rs1_raddr = wb_uses_rs1 ? wb_rs1_addr : 5'd0;
    assign o_retire_rs2_raddr = wb_uses_rs2 ? wb_rs2_addr : 5'd0;
    assign o_retire_rs1_rdata = (wb_rs1_addr == 5'd0) ? 32'd0 : wb_rs1_data;
    assign o_retire_rs2_rdata = (wb_rs2_addr == 5'd0) ? 32'd0 : wb_rs2_data;

    wire reg_write_allowed = wb_regwrite;
    assign o_retire_rd_waddr = reg_write_allowed ? wb_write_dad_addrs : 5'd0;

    assign o_retire_rd_wdata  = wb_rd_data;
    assign o_retire_pc = wb_mem_pc;
    assign o_retire_next_pc = wb_pc_rslt;

    assign o_retire_dmem_addr  = wb_dmem_addr;
    assign o_retire_dmem_ren   = wb_dmem_ren && wb_valid && !wb_trap;
    assign o_retire_dmem_wen   = wb_dmem_wen && wb_valid && !wb_trap;
    assign o_retire_dmem_mask  = (wb_valid && !wb_trap) ? wb_dmem_mask : 4'b0000;
    assign o_retire_dmem_wdata = wb_dmem_wdata;
    assign o_retire_dmem_rdata = wb_dmem_rdata;

endmodule

`default_nettype wire
