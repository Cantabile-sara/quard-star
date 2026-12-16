.macro loop,cunt
    li   t1, 0xffff
    li   t2, \cunt
1:
    nop
    addi t1, t1, -1
    bne  t1, x0, 1b
    li   t1, 0xffff
    addi t2, t2, -1
    bne  t2, x0, 1b
.endm

.macro load_data,_src_start,_dst_start,_dst_end
    bgeu \_dst_start, \_dst_end, 2f
1:
    lw   t0, (\_src_start)
    sw   t0, (\_dst_start)
    addi \_src_start, \_src_start, 4
    addi \_dst_start, \_dst_start, 4
    bltu \_dst_start, \_dst_end, 1b
2:
.endm
    .section .text
    .globl _start
    .type _start,@function

_start:
    /* ① 把 OpenSBI 从 Flash 搬到 DDR */
    /* [0x20200000:0x20400000] --> [0x80000000:0x80200000] */
    li   a0, 0x202
    slli a0, a0, 20       /* a0 = 0x20200000  （0x202 << 20）*/
    li   a1, 0x800
    slli a1, a1, 20       /* a1 = 0x80000000  */
    li   a2, 0x802
    slli a2, a2, 20       /* a2 = 0x80200000  */
    load_data a0,a1,a2    /* 搬 2MB 的 OpenSBI（预留空间，实际 fw_jump 约 74KB）*/

    /* ② 把 DTB 从 Flash 搬到 DDR */
    /* [0x20080000:0x20100000] --> [0x82200000:0x82280000] */
    li   a0, 0x2008
    slli a0, a0, 16       /* a0 = 0x20080000  （注意这里是 <<16，不是 <<20）*/
    li   a1, 0x822
    slli a1, a1, 20       /* a1 = 0x82200000  */
    li   a2, 0x8228
    slli a2, a2, 16       /* a2 = 0x82280000  （<<16）*/
    load_data a0,a1,a2

    /* ③ 判断是不是 core0 */
    csrr a0, mhartid      /* 读机器模式的 hart id 到 a0 */
    li   t0, 0x0
    beq  a0, t0, _no_wait /* 是 core0 就直接往下走 */
    loop 0x1000           /* 不是 core0：先延时，让 core0 搬完 */

_no_wait:
    /* ④ 设置 SBI 启动参数并跳转 */
    li   a1, 0x822
    slli a1, a1, 20       /* a1 = 0x82200000 = DTB 在 DDR 中的地址 */
    li   t0, 0x800
    slli t0, t0, 20       /* t0 = 0x80000000 = OpenSBI 入口 */
    jr   t0               /* 跳！此时 a0=hartid，a1=DTB 地址 */

    .end
