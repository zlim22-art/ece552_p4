.text
main:
  li s0, 0x240

  li gp, 2
  li t0, -1
  sh t0, 0(s0)
  lh t1, 0(s0)
  bne t0, t1, fail
  lhu t1, 0(s0)
  li t2, 65535
  bne t1, t2, fail

  li gp, 3
  lui t0, 0x8
  addi t0, t0, -1348
  sh t0, 2(s0)
  lh t1, 2(s0)
  bne t0, t1, fail
  lhu t1, 2(s0)
  lui t2, 0x8
  addi t2, t2, -1348
  bne t1, t2, fail

  li gp, 4
  lui t0, 0x12345
  addi t0, t0, 0x678
  sw t0, 4(s0)
  lw t1, 4(s0)
  bne t0, t1, fail

pass:
  li a0, 1
  ebreak
fail:
  li a0, 0xdead
  ebreak
