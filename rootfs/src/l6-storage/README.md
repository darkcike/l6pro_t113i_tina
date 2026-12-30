# L6 Pro 独立存储构建

从 SDK 根目录运行 `make rootfs`。容器从当前工作树编译，产物和生成文件不会写回源码目录。

原始源码来自 l6pro-deep-05 的 openwrt/dl。保留各上游许可证。保留 L6 的 BusyBox 1.33.2 配置和 18 份补丁、zlib 1.2.11 的 deflate 修正以及 U-Boot 2021.01 的 2 份全志环境适配补丁。u-boot-2021.01 按原构建 .o.cmd 收集上游源码、头文件及 Licenses，直接使用 CC 编译，省去原构建系统和编译参数补丁。pkgconf 1.7.3 仅供宿主探测工具使用。util-linux 2.36.1 只取 libuuid。mtd-utils 2.1.2 仅构建 mkfs.ubifs 和 ubinfo，使用 zlib、LZO 2.10、libuuid。原厂的 JFFS2 与 FIFO 补丁不在这两个目标路径中。ubiupdatevol、flashcp 和 flash_eraseall 沿用实际产品的 BusyBox 实现。
