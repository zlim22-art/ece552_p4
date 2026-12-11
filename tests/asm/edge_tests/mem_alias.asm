.text
main:
  li s0, 0x340

  li gp, 2
  lui t0, 0x11111
  addi t0, t0, 0x111
  sw t0, 0(s0)
  lw t1, 0(s0)
  bne t0, t1, fail

  # A store to the next word must leave the first word alone.
  li gp, 3
  lui t2, 0x22222
  addi t2, t2, 0x222
  sw t2, 4(s0)
  lw t1, 0(s0)
  bne t0, t1, fail
  lw t1, 4(s0)
  bne t2, t1, fail

  # Overwrite the first word and read it back from the same line.
  li gp, 4
  lui t0, 0x33333
  addi t0, t0, 0x333
  sw t0, 0(s0)
  lw t1, 0(s0)
  bne t0, t1, fail
  lw t1, 4(s0)
  bne t2, t1, fail

pass:
  li a0, 1
  ebreak
fail:
  li a0, 0xdead
  ebreak
