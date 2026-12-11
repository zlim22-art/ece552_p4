.text
main:
  li s0, 0x300
  lui t0, 0x10
  addi t0, t0, 0x20
  sw t0, 0(s0)
  lui t1, 0x30
  addi t1, t1, 0x40
  sw t1, 4(s0)

  # Use a load result on the next instruction (load-use stall).
  li gp, 2
  lw t2, 0(s0)
  addi t2, t2, 5
  lui t3, 0x10
  addi t3, t3, 0x25
  bne t2, t3, fail

  # Two loads back to back, then an add of both results.
  li gp, 3
  lw t2, 0(s0)
  lw t4, 4(s0)
  add t5, t2, t4
  lui t3, 0x40
  addi t3, t3, 0x60
  bne t5, t3, fail

pass:
  li a0, 1
  ebreak
fail:
  li a0, 0xdead
  ebreak
