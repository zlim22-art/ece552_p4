.text
main:
  li s0, 0x280

  # A misaligned store must not overwrite an aligned word.
  li gp, 2
  lui t0, 0x11111
  addi t0, t0, 0x111
  sw t0, 0(s0)
  lui t1, 0x22222
  addi t1, t1, 0x222
  sw t1, 1(s0)
  lw t2, 0(s0)
  bne t2, t0, fail

  # A misaligned halfword store must not change that word either.
  li gp, 3
  li t1, 0x7fff
  sh t1, 1(s0)
  lw t2, 0(s0)
  bne t2, t0, fail

  # A misaligned load must not replace the destination register.
  li gp, 4
  li t3, 0x111
  lw t3, 1(s0)
  li t4, 0x111
  bne t3, t4, fail

  li gp, 5
  li t3, 0x222
  lh t3, 1(s0)
  li t4, 0x222
  bne t3, t4, fail

pass:
  li a0, 1
  ebreak
fail:
  li a0, 0xdead
  ebreak
