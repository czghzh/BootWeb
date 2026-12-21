# SK-D840L (ZX279133) BootWeb 适配说明

## 硬件要点

- SoC：ZX279133，2× Cortex-A53，512 MiB DDR3，256 MiB W25N02KV SPI-NAND（2 KiB page / 128 KiB block / 2048 blocks）。
- LAN1：RTL8221B-VB-CG 2.5G PHY，挂在 MDIO1 (`0x14f02000`) 地址 5，Clause-45。
- LAN2~4：1G PHY，挂在 MDIO0 (`0x14f01000`) 地址 11 / 12 / 13，Clause-22。
- Reset 键：GPIO0.0（低有效，pinmux1+0x00 [30:29]=1）；WPS 键：GPIO1.7；LED：power GPIO0.10、PON GPIO3.15、LOS GPIO0.9、net GPIO1.8、lan2~4 GPIO4.3~4.5、usb GPIO0.13。

## ZWRT 6 分区布局（128 KiB 块号）

| MTD | 名称 | 大小 | 起始块 | 说明 |
| --- | --- | --- | --- | --- |
| mtd0 | u-boot | 2 MiB | 0 | 代码块 0..11 只读；env 位于 `0x180000`（块 12，4 块容量） |
| mtd1 | parameter tags | 3 MiB | 232 | 只读，仅备份下载 |
| mtd2 | kernel | 22 MiB | 16 | 原生 RAW FIT（`d00dfeed`），写保护白名单允许 blocks 16..191 |
| mtd3 | others | 1 MiB | 192 | 镜像槽 `others+0xC0000`（块 198）；状态 `others+0xE0000`（块 199） |
| mtd4 | wlan | 4 MiB | 200 | 只读，仅备份下载 |
| mtd5 | ubi | 224 MiB | 256 | rootfs-only UBI 区（blocks 256..2047） |

- BootWeb 镜像槽仅一个 NAND 块（128 KiB），`BOOTWEB_MAX_UIMAGE_SIZE=0x20000`。
- `bootcmd`：
  `mw.l 0x8c000000 0; mtd read others 0x8e000000; bootm 0x8ec0000; setenv bootargs; bootm 0x8c000000#config-1; run bootcmd_orig`
- `bootcmd_orig=zxboot`；BootWeb 加载/入口地址 `0x8f000000`，FIT 加载地址 `0x8c000000`。

## 刷写流程差异

- 刷 ZWRT `sysupgrade.bin` 时解析 tar 中 `kernel`（FIT，按 `totalsize` 取值）与 `root`（SquashFS `hsqs`）。
- 在 RAM 构造 rootfs-only UBI（layout PEB×2：静态 `rootfs` + 动态 `rootfs_data`，compat=5，保留 PEB=42），先写入 `ubi` 分区，再将 RAW FIT 顺序写入 `kernel` 分区（跳过坏块）。
- **不提供「重建 UBI」**；`/api/rebuild_ubi` 在该机型上为 no-op。
- 单独上传 FIT `.itb` 时仅更新 kernel 分区；原始 UBI 仅写 `ubi` 分区。
- 刷入 22 MiB kernel FIT 会覆盖原厂 kernel1（块 64 起 6 MiB），之后原厂启动/卸载校验会安全拦截。

## 网络初始化顺序（LAN1 2.5G）

1. 解除 LSP1 MDIO1 时钟复位并设置 `0x0001381b`（LSP1CRPM+0x08）。
2. 写入 ZX279133 Uni-SerDes 2500BASE-X 49-word profile，触发 PLL 并等待 lock。
3. 若 RTL8221B C45 PMAPMD 处于 LPOWER，则唤醒并等待 20 ms；执行 PHY_HOLD (VEND2 0xa400 bit14) 与 0x75b5[3:0]=8 arm 流程，写入 Gen2 调优 0x6a04/0x6f10/0x6f11。
4. 初始化/复位 XMAC0 与 XPCS0 2500BASE-X quirk（PCS type 0x0e、VEND2 配置、PCS bypass），配置 XMAC0 speed=2500、使能 TX/RX。
5. LAN2~4 初始化 SMAC1~3 并唤醒 GEPHY 11/12/13。

## 构建与安装

```sh
make -C bootweb bootweb-d840l.uImage   # 需 aarch64 交叉工具链
# 已运行 ZWRT 且开启 telnet 时：
python3 bootweb/install_from_telnet.py --host 192.168.1.1
# 或手动：
/tmp/zx_bootweb_ctl install /tmp/bootweb-d840l.uImage
```

进入恢复台：上电时按住 Reset 键约 3 秒（覆盖 U-Boot 启动 + BootWeb 3 秒检测窗）。
