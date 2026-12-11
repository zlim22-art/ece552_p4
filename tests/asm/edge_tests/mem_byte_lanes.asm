.text
main:
  li s0, 0x200

  # Each byte lane of one word, including a sign-extended high byte.
  li gp, 2
  li t0, 0x11
  sb t0, 0(s0)
  lb t1, 0(s0)
  bne t0, t1, fail
  lbu t2, 0(s0)
  bne t0, t2, fail

  li gp, 3
  li t0, 0x22
  sb t0, 1(s0)
  lbu t1, 1(s0)
  bne t0, t1, fail

  li gp, 4
  li t0, 0x33
  sb t0, 2(s0)
  lbu t1, 2(s0)
  bne t0, t1, fail

  li gp, 5
  li t0, 0x80
  sb t0, 3(s0)
  lb t1, 3(s0)
  li t2, -128
  bne t1, t2, fail
  lbu t1, 3(s0)
  bne t0, t1, fail

  li gp, 6
  lw t1, 0(s0)
  lui t2, 0x80332
  addi t2, t2, 0x211
  bne t1, t2, fail

pass:
  li a0, 1
  ebreak
fail:
  li a0, 0xdead
  ebreak
