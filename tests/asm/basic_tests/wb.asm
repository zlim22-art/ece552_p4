    addi  x1, x0, 0x300
    addi  x2, x0, 64           # 64 iterations x 16 back-to-back stores = 1,024 stores
    addi  x3, x0, 42

loop:
    sw    x3, 0(x1)
    sw    x3, 4(x1)
    sw    x3, 8(x1)
    sw    x3, 12(x1)
    sw    x3, 0(x1)
    sw    x3, 4(x1)
    sw    x3, 8(x1)
    sw    x3, 12(x1)
    sw    x3, 0(x1)
    sw    x3, 4(x1)
    sw    x3, 8(x1)
    sw    x3, 12(x1)
    sw    x3, 0(x1)
    sw    x3, 4(x1)
    sw    x3, 8(x1)
    sw    x3, 12(x1)

    addi  x2, x2, -1
    bne   x2, x0, loop

    ebreak
