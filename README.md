# riscv_linux_driver  嵌入式 Linux 项目（ch1 → ch6）

基于开源教程 [quard\_star\_tutorial](https://quard-star-tutorial.readthedocs.io/) 的  
"基于 QEMU RISC-V 从零构建嵌入式 Linux 系统" 系列实践记录。  
本仓库保存从 ch1 到 ch6 完成后的现场，作为后续继续学习的稳定基线。

---

## 一、环境

- 系统：Ubuntu 22.04（虚拟机）
- 目标架构：RISC-V 64 位（rv64）
- QEMU：6.0.0，自行编译，安装在本项目 `output/qemu/`
- 交叉工具链：Bootlin `riscv64--glibc--bleeding-edge-2020.08-1`，安装在 `/opt/`
- 参考教程：<https://quard-star-tutorial.readthedocs.io/zh-cn/latest/>

---

## 二、已完成的工作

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

### ch6 设备树与跳转 OpenSBI

本章让第一段固件真正跳进 OpenSBI，启动链首次进入 BL2。

- **新增 `dts/quard_star_sbi.dts`**：完整设备树，描述根节点（`#address-cells=2` / `#size-cells=2`）、1GB `memory@80000000`、8 个 CPU 节点（各自 phandle 与内嵌 `interrupt-controller`）、`cpu-map`、3 个 UART（`ns16550a`，PLIC IRQ 10/11/12）、PLIC（`riscv,plic0`，16 个中断上下文）、CLINT（`riscv,clint0`）以及 `chosen/stdout-path`。
- **修改 `lowlevelboot/startup.s`**：从"打印 Hello"改为"搬运 + 跳转"：
  - 定义 `loop`（非启动核延时错峰）与 `load_data`（Flash → DDR，按 4 字节 `lw`/`sw` 搬运）两个宏；
  - 把 OpenSBI 从 Flash `0x20200000` 搬到 DDR `0x80000000`，把 DTB 从 Flash `0x20080000` 搬到 DDR `0x82200000`；
  - core0 直接跳转，其余核延时等待；设置 `a0 = mhartid`、`a1 = DTB 地址` 后 `jr` 到 `0x80000000`。
  - `boot.lds` 不变，代码仍在 Flash 中 XIP 执行。
- **修改 `build.sh`**：新增 `dtc` 编译 DTB 到 `output/opensbi/quard_star_sbi.dtb`；固件合成增加 `dd seek=512`（`bs=1k`），把 DTB 写到 `fw.bin` 的 512KB 偏移（对应 Flash `0x20080000`）。`run.sh` 不变。
- **验证**：
  - `dd if=output/fw/fw.bin bs=1k skip=512 count=1 2>/dev/null | xxd | head -4` 看到 DTB 魔数 `d00dfeed`；
  - `dtc -I dtb -O dts` 反编译回读，核对 phandle 与中断配置；
  - `./run.sh` 打印 OpenSBI v0.9 logo 与 `Platform HART Count : 8`。
- **关键约定**：`a0 = hart id`、`a1 = DTB 物理地址` 是 RISC-V SBI 启动参数，OpenSBI 的 `fw_platform_init(arg1)` 据此解析设备树（与 ch5 闭环）；`stdout-path` 必须与 uart0 节点路径完全一致，否则固件运行但串口无输出。

---

## 三、目录结构

```
riscv_linux_driver/
├── build.sh                    # 编译脚本：QEMU + lowlevelboot + OpenSBI + 32MB fw.bin
├── run.sh                      # 启动脚本：-M quard-star -m 1G -smp 8 -drive if=pflash ...
├── qemu-6.0.0/                 # QEMU 源码（已加入自定义板卡代码）
│   ├── hw/riscv/quard_star.c
│   └── include/hw/riscv/quard_star.h
├── opensbi-0.9/                # OpenSBI 0.9 源码
│   └── platform/quard_star/    # 自定义平台
├── dts/                     # 设备树源码（ch6 新增）
│   └── quard_star_sbi.dts   # 描述 CPU / UART / PLIC / CLINT / memory
├── lowlevelboot/            # 第一段固件源码
│   ├── startup.s            # ch6：搬运 OpenSBI/DTB 到 DDR 并跳转
│   └── boot.lds
├── output/                  # 编译产物（不入库，可由 build.sh 重新生成）
│   ├── qemu/                # 编译好的 qemu-system-riscv64
│   ├── lowlevelboot/        # 第一段固件产物
│   ├── opensbi/             # OpenSBI 的 fw_jump.bin 与 quard_star_sbi.dtb
│   └── fw/fw.bin            # 最终 32MB Flash 镜像（BL1 + DTB + BL2）
├── README.md
└── v0.9.tar.gz              # OpenSBI 源码包（不入库）
```

---

## 四、编译与运行

```bash
cd ~/quard_star
./build.sh          # 编译 QEMU 与固件
./run.sh            # 启动，应看到 OpenSBI v0.9 日志与 Platform HART Count : 8
```

若 `build.sh` 中 `make -j16` 导致内存不足，改成 `-j$(nproc)` 或 `-j2`。

---

## 五、分支说明

- **master**：当前稳定基线（ch1–ch4 完成状态），不在此分支上做日常修改。
- **develop**：日常开发分支，以后每一次改动（ch5 及以后、最终项目复刻）都提交到这里。


