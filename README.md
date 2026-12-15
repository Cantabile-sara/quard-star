# riscv_linux_driver  嵌入式 Linux 项目（ch1 → ch5）

基于开源教程 [quard\_star\_tutorial](https://quard-star-tutorial.readthedocs.io/) 的  
"基于 QEMU RISC-V 从零构建嵌入式 Linux 系统" 系列实践记录。  
本仓库保存从 ch1 到 ch5 完成后的现场，作为后续继续学习的稳定基线。

---

## 一、环境

- 系统：Ubuntu 22.04（虚拟机）
- 目标架构：RISC-V 64 位（rv64）
- QEMU：6.0.0，自行编译，安装在本项目 `output/qemu/`
- 交叉工具链：Bootlin `riscv64--glibc--bleeding-edge-2020.08-1`，安装在 `/opt/`
- 参考教程：<https://quard-star-tutorial.readthedocs.io/zh-cn/latest/>

---

## 二、ch1 到 ch5 各做了什么

### ch1 编译 QEMU

下载 `qemu-6.0.0.tar.xz` 并解压，编写 `build.sh`：  
用 `./configure --target-list=riscv64-softmmu --enable-gtk --enable-virtfs --disable-gio`  
配置后 `make && make install`，把 QEMU 装到项目内 `output/qemu/`，  
产出 `qemu-system-riscv64`。**此时是原版 QEMU，没有任何自定义板卡。**

### ch2 添加自定义板卡 `quard-star`

在 QEMU 源码里新增一块自己的板卡：

- 新增 `hw/riscv/quard_star.c`（190 行）与 `include/hw/riscv/quard_star.h`（53 行）：  
  创建 8 个 hart、片上内存，映射 MROM(`0x0`)、SRAM(`0x8000`)、  
  UART(`0x10000000`)、DRAM(`0x80000000`)，并在复位向量里写入 hart id 与设备树地址。
- 修改 4 个构建配置文件：`meson.build`、`hw/riscv/Kconfig`、  
  `riscv64-softmmu.mak`、`riscv32-softmmu.mak`，让板卡被编译进 QEMU。
- 新增 `run.sh`，用 `-M quard-star -m 1G -smp 8 -nographic` 启动。
- 现象：进入 QEMU monitor `(qemu)`，无 Linux 日志（只有 CPU + 内存，复位代码跳回 `0x0` 循环）。

### ch3 加入中断控制器与 Flash

丰富板卡硬件：

- 板卡源码升级到 `quard_star.c`（291 行）/ `quard_star.h`（75 行），新增：  
  **3 个 UART**（分别接 PLIC IRQ 10/11/12）、**CLINT**（`0x02000000`，定时器与软件中断）、  
  **PLIC**（`0x0C000000`，8 hart × M/S = 16 上下文）、**32MB pflash**（`0x20000000`）。
- 复位跳转目标从 `0x0` 改为 Flash 地址 `0x20000000`。
- `hw/riscv/Kconfig` 的 `config QUARD_STAR` 增加 3 行：  
  `select SIFIVE_CLINT`、`select SIFIVE_PLIC`、`select PFLASH_CFI01`。
- `build.sh`、`run.sh` 不变。现象：串口界面无输出（Flash 里还没有固件）。

### ch4 第一段固件

让板卡真正打印出字符：

- 新增 `lowlevelboot/startup.s`：第一段汇编固件，只有 hart0 执行，  
  向 UART0(`0x10000000`) 写字节，打印 `Hello Quard Star board!`。
- 新增 `lowlevelboot/boot.lds`：链接脚本，把代码放到 Flash `0x20000000`（XIP 原地执行）。
- 修改 `build.sh`：追加固件编译，用交叉工具链产出 `fw.bin`（32MB 空 Flash + 固件写到开头）。
- 修改 `run.sh`：增加 `-drive if=pflash,bus=0,unit=0,format=raw,file=.../lowlevelboot/fw.bin`。
- 现象：`./run.sh` 后串口打印 `Hello Quard Star board!`，  
  标志 **MROM → Flash → startup.s → UART0** 启动链打通。

### ch5 移植 OpenSBI 0.9（ch5-1 理论 + ch5-2 实操）
- ch5-1：理解多级 BootLoader（BL0→BL1→BL2）与 OpenSBI 概念。
  启动链：MaskROM → lowlevelboot(BL1) → OpenSBI(BL2) → Linux。
  OpenSBI 运行于 M 模式，用设备树描述硬件，放在 DDR 0x80000000。
- ch5-2：下载 opensbi 0.9 源码，新增自定义平台 opensbi-0.9/platform/quard_star/：
  - config.mk：FW_JUMP=y，FW_TEXT_START=0x80000000，FW_JUMP_ADDR=0x0。
  - objects.mk：platform-objs-y += platform.o。
  - platform.c（166 行）：platform_ops 函数表把串口/中断/定时器/IPI
    全部指向 fdt_xxx 通用函数，从设备树读取硬件信息；
    fw_platform_init() 从设备树读 hart 数量，final_init() 修订设备树。
- 修改 build.sh：追加 OpenSBI 编译（make CROSS_COMPILE=... PLATFORM=quard_star），
  固件合成目录改为 output/fw/，并新增第三条 dd 把 fw_jump.bin 写到 fw.bin 的 2MB 偏移处。
- 修改 run.sh：固件路径从 output/lowlevelboot/fw.bin 改为 output/fw/fw.bin。
- 验证：output/opensbi/fw_jump.bin（74KB）生成，output/fw/fw.bin 为 32MB。
- 现象：./run.sh 仍只打印 Hello Quard Star board!，看不到 OpenSBI 输出。
  因为此时 lowlevelboot 固件和设备树还没改，程序尚未真正跳转进 OpenSBI，
  ch6 才写设备树完成真正跳转。

---

## 三、目录结构

```
riscv_linux_driver/
├── build.sh                    # 编译脚本：QEMU + lowlevelboot + OpenSBI + 32MB fw.bin
├── run.sh                      # 启动脚本：-M quard-star -m 1G -smp 8 -drive if=pflash ...
├── qemu-6.0.0/                 # QEMU 源码（已加入自定义板卡代码）
│   ├── hw/riscv/quard_star.c
│   └── include/hw/riscv/quard_star.h
├── opensbi-0.9/                # OpenSBI 0.9 源码（ch5 新增）
│   └── platform/quard_star/    # 自定义平台（ch5 核心成果）
│       ├── config.mk
│       ├── objects.mk
│       └── platform.c
├── output/                     # 编译产物（不入库，可由 build.sh 重新生成）
│   ├── qemu/                   # 编译好的 qemu-system-riscv64
│   ├── lowlevelboot/           # 第一段固件产物
│   ├── opensbi/                # OpenSBI 的 fw_jump.bin
│   └── fw/fw.bin               # 最终 32MB Flash 镜像（BL1 + BL2）
├── lowlevelboot/               # 第一段固件源码
│   ├── startup.s
│   └── boot.lds
├── README.md
└── v0.9.tar.gz                 # OpenSBI 源码包（不入库）
```

---

## 四、编译与运行

```bash
cd ~/quard_star
./build.sh          # 编译 QEMU 与固件
./run.sh            # 启动，应打印 Hello Quard Star board!
```

若 `build.sh` 中 `make -j16` 导致内存不足，改成 `-j$(nproc)` 或 `-j2`。

---

## 五、分支说明

- **master**：当前稳定基线（ch1–ch4 完成状态），不在此分支上做日常修改。
- **develop**：日常开发分支，以后每一次改动（ch5 及以后、最终项目复刻）都提交到这里。


