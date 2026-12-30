# L6 Pro 固件

适用 T113-i（sun8iw20p1）、SPI NAND、UART0。仓库内含板级配置、展开的源码、交叉工具链和原厂打包程序。无需子模块和原厂 SDK 卷。

[系统 SDK 精简记录](docs/L6系统SDK精简记录.md) 说明项目由来、源码取舍、实机验证结果和 L8 迁移建议。

## 构建

从 feimi-l6 的 linux_build 执行 `make system-build`。宿主启动器负责镜像、Git 和卷锁。SDK 在 /work/sdk 中调用 Makefile，缓存和产物验证由 rootfs 管理。启动配置由 App 仓库的 linux_build/sdk.conf 固定。不要删除存有源码的卷。

| 命令 | 默认输出 |
| --- | --- |
| make firmware | target/images/t113_i_linux_l6pro_uart0.img、boot.img、rootfs.img 和校验清单 |
| make kernel | target/kernel 下的 zImage 与 board.dtb |
| make bootloaders | target/bootloaders 下的原始 SPL 与 U-Boot 文件 |
| make rootfs | target/rootfs 下的 SquashFS、补齐分区镜像与文件清单 |

只有整包目标会运行原厂打包程序。编译不会刷写设备。产线刷机使用完整的 t113_i_linux_l6pro_uart0.img。boot.img 和 rootfs.img 是分区镜像。App 另行部署，固件不包含 /mnt/app/user_app。全片擦除会清空 App 和 UDISK。

## 维护

- rootfs/board 存放设备树、分区表、环境和启动参数。rootfs/overlay 存放板上脚本。组件构建见 [rootfs/README.md](rootfs/README.md)。
- toolchain 提供 GCC 10.3.1 的 C 和汇编工具链。仅工具链保留归档，替换时更新 toolchain/SHA256SUMS。直接修改 rootfs/src 中的代码，配置使用文本文件，无需 menuconfig 或重新压缩。构建前检查输入，整包输出在 target/images/firmware.sha256 中校验。
- 产线操作见 [刷机工具使用说明](flash_tools/tools/使用说明.md)，分发、验收和排障见 [刷机维护手册](docs/刷机方案/技术说明.md)。Windows 下 FEL 使用设备 ID 1F3A:EFE8，ADB 使用 18D1:D002。项目 FEL 的 libwdi INF 绑定系统 WinUSB，目录签名为自签名，内核驱动由微软签名。不要求关闭内存完整性。
- 仅供内部使用。原厂工具、许可文件、板级参数及镜像不应公开分发。
