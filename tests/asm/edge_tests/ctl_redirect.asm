.text
main:
  # Not-taken branch falls into the next check.
  li gp, 2
  li t0, 1
  li t1, 2
  beq t0, t1, fail

  # Taken branch must skip a store. The wrong-path store must not commit.
  li gp, 3
  li s0, 0x380
  sw zero, 0(s0)
  li t0, 1
  beq t0, t0, skip_store
  lui t1, 0xdeadb
  addi t1, t1, -273
  sw t1, 0(s0)
skip_store:
  lw t2, 0(s0)
  bne t2, zero, fail

  # Backward branch, three trips.
  li gp, 4
  li t0, 0
  li t1, 3
loop:
  addi t0, t0, 1
  bne t0, t1, loop
  bne t0, t1, fail

  # jal skips the fail path.
  li gp, 5
  jal ra, after_jal
  jal x0, fail
after_jal:

  # jalr into the middle of a cache line (0x128 is word offset 2).
  li gp, 6
  lui t0, 0
  addi t0, t0, 0x128
  jalr zero, t0, 0
  jal x0, fail

.org 0x128
  jal x0, pass

.org 0x140
pass:
  li a0, 1
  ebreak
fail:
  li a0, 0xdead
  ebreak
