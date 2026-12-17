# riscv_linux_driver — v0.1-boot-understood

一个从零构建的 RISC-V 64 位嵌入式 Linux 实验平台：自定义 QEMU 板卡 → 第一段固件 → 设备树 → OpenSBI →（后续）Linux 与驱动。

**当前版本 v0.1-boot-understood：启动链已打通。** `./run.sh` 串口可见 OpenSBI v0.9 logo 与 `Platform HART Count : 8`，标志固件已真正跳进 OpenSBI（BL2）。

> 本项目参考开源教程 [quard_star_tutorial](https://quard-star-tutorial.readthedocs.io/) 。

---

## 一、版本路线图

| 版本 | 状态 | 里程碑 |
| --- | --- | --- |
| **v0.1-boot-understood** | ✅ 当前 | 启动链打通：设备树 + 真正跳进 OpenSBI，HART Count 8 |
| v0.2-linux-boots | 计划中 | Linux 内核 + initramfs 启动 |


---

## 二、v0.1 实现了什么

v0.1 完成了整条启动链，从"一块空板卡"到"OpenSBI 在 8 核上运行"，分四层：

### 2.1 平台层：QEMU 6.0.0 与自定义板卡 `quard-star`

- 下载 `qemu-6.0.0.tar.xz`，编写 `build.sh`：
  `./configure --target-list=riscv64-softmmu --enable-gtk --enable-virtfs --disable-gio` → `make && make install`，装到项目内 `output/qemu/`。
- 在 QEMU 源码里新增板卡：
  - `hw/riscv/quard_star.c`、`include/hw/riscv/quard_star.h`：创建 8 个 hart、片上内存，映射 MROM(`0x0`)、SRAM(`0x8000`)、UART(`0x10000000`)、DRAM(`0x80000000`)，复位向量写入 hart id 与设备树地址。
  - 修改 4 个构建配置：`meson.build`、`hw/riscv/Kconfig`、`riscv64-softmmu.mak`、`riscv32-softmmu.mak`，让板卡被编译进 QEMU。
- 新增 `run.sh`：`-M quard-star -m 1G -smp 8 -nographic`。

### 2.2 硬件层：UART / CLINT / PLIC / Flash

- 板卡源码加入：**3 个 UART**（接 PLIC IRQ 10/11/12）、**CLINT**（`0x02000000`，定时器 + IPI）、**PLIC**（`0x0C000000`，8 hart × M/S = 16 上下文）、**32MB pflash**（`0x20000000`）。
- 复位跳转目标从 `0x0` 改为 Flash `0x20000000`。
- `hw/riscv/Kconfig` 的 `config QUARD_STAR` 增加 `select SIFIVE_CLINT`、`select SIFIVE_PLIC`、`select PFLASH_CFI01`。

### 2.3 BL1：第一段固件 `lowlevelboot`

- `lowlevelboot/startup.s`：第一段汇编固件，在 Flash 中 XIP 执行。
  - 定义 `loop`（非启动核延时错峰）与 `load_data`（按 4 字节 `lw`/`sw` 把数据从 Flash 搬到 DDR）两个宏。
  - 把 OpenSBI 从 Flash `0x20200000` 搬到 DDR `0x80000000`，把 DTB 从 Flash `0x20080000` 搬到 DDR `0x82200000`。
  - 设置 `a0 = mhartid`、`a1 = DTB 物理地址` 后 `jr` 到 `0x80000000`，跳进 OpenSBI。
- `lowlevelboot/boot.lds`：把代码放到 Flash `0x20000000`。
- 产物 `output/lowlevelboot/lowlevel_fw.bin` 约 6KB（早期"只打印 Hello"的版本仅 624 字节）。

### 2.4 BL2：OpenSBI 0.9 移植

- opensbi 0.9 源码，新增自定义平台 `opensbi-0.9/platform/quard_star/`：
  - `config.mk`：`FW_JUMP=y`，`FW_TEXT_START=0x80000000`，`FW_JUMP_ADDR=0x0`。
  - `objects.mk`：`platform-objs-y += platform.o`。
  - `platform.c`：`platform_ops` 函数表把串口/中断/定时器/IPI 全部指向 `fdt_xxx` 通用函数，从设备树读取硬件信息；`fw_platform_init()` 从设备树读 hart 数量，`final_init()` 修订设备树。
- `build.sh` 追加 OpenSBI 编译（`make CROSS_COMPILE=... PLATFORM=quard_star`），固件合成目录 `output/fw/`，用 `dd` 把 `fw_jump.bin` 写到 `fw.bin` 的 2MB 偏移。

### 2.5 设备树：硬件描述与启动参数

- `dts/quard_star_sbi.dts`：根节点（`#address-cells=2` / `#size-cells=2`）、1GB `memory@80000000`、8 个 CPU 节点（各自 phandle 与内嵌 `interrupt-controller`）、`cpu-map`、3 个 UART（`ns16550a`，IRQ 10/11/12）、PLIC、CLINT、`chosen/stdout-path`。
- `build.sh` 用 `dtc` 编译 DTB，`dd seek=512`（`bs=1k`）写到 `fw.bin` 的 512KB 偏移（对应 Flash `0x20080000`）。
- **启动约定**：`a0 = hart id`、`a1 = DTB 物理地址` 是 RISC-V SBI 参数，OpenSBI 的 `fw_platform_init(arg1)` 据此解析设备树；`stdout-path` 必须与 uart0 节点路径完全一致，否则固件运行但串口无输出。

---

## 三、环境

- 系统：Ubuntu 22.04（虚拟机）
- 目标架构：RISC-V 64 位（rv64）
- QEMU：6.0.0，自行编译，安装在 `output/qemu/`
- 交叉工具链：Bootlin `riscv64--glibc--bleeding-edge-2020.08-1`，安装在 `/opt/`
- 参考教程：[基于 QEMU RISC-V 从 0 开始构建嵌入式 Linux 系统](https://quard-star-tutorial.readthedocs.io/)

---

## 四、目录结构

```
riscv_linux_driver/
├── build.sh                 # 编译：QEMU + lowlevelboot + OpenSBI + DTB + 32MB fw.bin
├── run.sh                   # 启动：-M quard-star -m 1G -smp 8 -drive if=pflash ...
├── qemu-6.0.0/              # QEMU 源码（含自定义板卡）
│   ├── hw/riscv/quard_star.c
│   └── include/hw/riscv/quard_star.h
├── opensbi-0.9/             # OpenSBI 0.9 源码
│   └── platform/quard_star/ # 自定义平台
│       ├── config.mk
│       ├── objects.mk
│       └── platform.c
├── dts/                     # 设备树源码
│   └── quard_star_sbi.dts   # CPU / UART / PLIC / CLINT / memory
├── lowlevelboot/            # 第一段固件源码
│   ├── startup.s            # 搬运 OpenSBI/DTB 到 DDR 并跳转
│   └── boot.lds
├── output/                  # 编译产物（不入库，可由 build.sh 重新生成）
│   ├── qemu/
│   ├── lowlevelboot/
│   ├── opensbi/             # fw_jump.bin 与 quard_star_sbi.dtb
│   └── fw/fw.bin            # 最终 32MB Flash 镜像（BL1 + DTB + BL2）
├── README.md
└── v0.9.tar.gz              # OpenSBI 源码包（不入库）
```

---

## 五、编译、运行与验证

```bash
cd ~/quard_star
./build.sh     # 编译 QEMU、固件、设备树与 32MB fw.bin
./run.sh       # 启动
```

成功现象（v0.1 验收标志）：

```
OpenSBI v0.9
Platform Name       : riscv-quard-star,qemu
Platform Features   : timer,mfdeleg
Platform HART Count : 8
Firmware Base       : 0x80000000
Domain0 Name        : root
Domain0 Boot HART   : 0
Domain0 HARTS       : 0*,1*,2*,3*,4*,5*,6*,7*
```

验证 DTB 是否正确写进 Flash，以及回读内容：

```bash
dd if=output/fw/fw.bin bs=1k skip=512 count=1 2>/dev/null | xxd | head -4   # 魔数 d00dfeed
dtc -I dtb -O dts output/opensbi/quard_star_sbi.dtb | less                  # 反编译核对
```


退出 QEMU：`Ctrl+A`，松开，再按 `X`。若 `make -j16` 内存不足，改成 `-j$(nproc)` 或 `-j2`。

---

## 六、分支与版本管理

- **master**：稳定版本分支。每个里程碑从 develop 合入并打版本 tag；当前为 **v0.1-boot-understood**。
- **develop**：日常开发分支，后续改动持续提交到这里。
- **tag**：`v0.1-boot-understood`（当前），后续 `v0.2-linux-boots` / `v0.3-netdrv-instrumented` / … / `v1.0-portfolio`。


