# L6 Pro 固件组件

日常使用项目根目录的 `make firmware`，见 [根目录说明](../README.md)。本目录管理组件编译和打包。容器构建环境见 ../env/docker/Dockerfile。工具链位于 ../toolchain，仅支持 C 和汇编，保留普通链接所需的插件。

## 直接修改源码

在 Windows 仓库根目录运行 make。用 make sdk-shell 进入 Linux 卷内的仓库，以下路径均相对 /work/sdk/rootfs。内核改 `src/linux-5.4`、`kernel.config` 和 `board/linux-5.4/board.dts`。启动链改 `src/brandy`。BusyBox 改 `src/l6-storage/busybox.config`，WiFi 改 `src/l6-wifi/*.config`。保留构建需要的 Kconfig 非交互步骤，不需要 menuconfig。裁剪过的驱动和包不能只靠打开配置恢复。

`volume.py` 读取卷内工作树，包括未提交文件。不要将临时文件放到 src 下。源码字节由 Git 原样保存，编辑时保持原有换行。新增普通文件可直接放入 src。跨平台特例写在 `source-layout.json` 中，names 从检出路径映射到 Linux 路径，links 记录链接和目标，modes 按 Linux 路径记录十进制权限（可执行文件 493，普通文件默认 420），dirs 记录空目录和特殊目录。修改或删除有映射的文件时同步维护清单。

编译时只在容器内应用补丁。改动涉及补丁的代码时同步调整补丁，避免重复应用。输入未变时优先复用校验通过的固件。组件缓存依据源码内容、配置、构建脚本、容器镜像和工具链校验值匹配。修改后可用 `make firmware CACHE=0` 做全新验证。所有 target 下的文件可再生成。

## 启动与打包

* 共享镜像带有 L8 使用的 GCC 插件头文件。kernel.config 显式固定 L6 原有的 GCC_PLUGINS=n，保留 STACKPROTECTOR_STRONG=y，避免旧内核自动选中未保留完整源码的每任务插件。
* 用户态保留硬浮点 ABI。内核、U-Boot 与 SPL 使用各自的 ARM 编译选项，输出软浮点 ABI。boot-gcc10.patch 去掉旧工具链自动解包并修复 U-Boot 的属性冲突、GPT 名称和 UUID 未对齐访问。先编 U-Boot，再将其 ARM 除法目标文件组成 spl-div.a 供 SPL 优先链接，避免引入硬浮点版本的 64 位除法例程。保留链接器 ABI 检查。
* make firmware 打包前自动执行 python3 verify_boot.py，校验 BusyBox、内核、U-Boot 和 9 个 SPL 的 ELF 标志及原始 SPL 文件头、长度和校验和。切换编译器会改变机器码，仍需在板上验证启动、存储、WiFi 和升级。
* board 保存设备树、分区表、启动配置和环境变量。src/brandy 包含裁剪后的 SPL、U-Boot 2018 源码和厂商静态库。
* src/vendor 保留原厂打包工具、授权文件、OP-TEE、烧录辅助文件、资源和模板。pack.py 在临时目录中启动本地 buildserver，生成 boot、启动包、环境、分区表和量产镜像。仅内部使用，勿公开分发。
* out/t113_i_linux_l6pro_uart0.img 为量产镜像。out/boot.img 和 out/rootfs.img 为分区镜像。pack.sha256 记录打包中间文件和成品哈希，manifest.sha256 与 listing.txt 记录根文件系统内容。rootfs.squashfs 按原布局补零至 3932160 字节。构建不会烧写设备。

## 源码与运行条件

* src/linux-5.4 是裁剪后的 Linux 5.4.61 源码。内核和模块由同一次构建产生。kernel.config 为产品配置。已有启动分区需与该内核版本、配置和导出符号匹配。ATBM 驱动中包含厂商固件数据。
* src/l6-storage 提供 BusyBox、mtd-utils、U-Boot 2021.01 环境工具源码子集、zlib、libuuid、LZO 等。src/l6-wifi 提供上游 hostapd、wpa_supplicant 和 libnl。仅使用二者的源码构建目标。
* src/devices 提供本地 adbd 源码以及 evtest 和 TinyALSA 补丁。src/squashfs-tools-4.6.1 来自 https://deb.debian.org/debian/pool/main/s/squashfs-tools/squashfs-tools_4.6.1.orig.tar.gz 。使用宿主编译的 LZO 与 squashfs-tools 4.6.1。
* overlay 维护板级脚本和静态配置。保留启动、UDISK overlay、App 守护、USB 升级、音频及 WiFi 配置。ADB 脚本直接调用 adbd，不依赖 rc.common。未引入 OpenWrt 包管理、ubus、uci 或运行时网络框架。部分通用脚本和补丁具有 OpenWrt/Tina 来源，须保留原许可。
* 从 GCC 10.3 sysroot 提取 glibc 2.33、libgcc 和加载器共 9 个文件，不在这里重建工具链。WiFi 以新硬件分支的 ATBM、WPA2 热点和客户端为目标，不含完整 wpad 功能。用户 App 仍单独部署。
* 仅用于开发验证。真实网络、存储、设备初始化、ADB、启动时序和升级均须真机复核。镜像和 overlay 含产品配置，仅在内部保管。


## L6 固定板型的源码裁剪

此版按 kernel.config、设备树、U-Boot 和 SPL 实际编译路径保留输入。在 Linux 上先解出 src/linux-5.4 和 src/brandy，跟踪 make kernel bootloaders 打开的文件，再结合 kbuild、U-Boot、SPL 生成的 .cmd 依赖检查头文件。裁剪只作用于内核和 U-Boot 目录，保留构建脚本、配置、补丁涉及的 include/linux/log2.h 和 SPL 源码。更换硬件、驱动或配置前，需要从裁剪前的 Git 版本补回相关输入。

* ATBM 采用 SDIO、ASMLITE 内嵌固件。保留 drivers/net/wireless/atbm/hal_apollo/firmware_lite_sdio.h，移除其他总线、芯片和测试固件。verify.py 在最终 SquashFS 中检查 atbm603x_X_wifi_sdio.ko 是否含有该头文件的 fw_code、fw_data 两段完整数据。
* src/l6-storage 里的 util-linux 仅用来编译 libuuid。移除 po 下的翻译目录文件、文档和测试样例，保留 tests/Makemodule.am 和 tests/helpers/Makemodule.am。缺少这两项会触发不必要的 Automake 重建。

## App 守护与 USB 换包

板上 `/tmp/app_daemon.ctrl` 继续接收逐行的 `start` 和 `stop`。重复启动不会创建第二个实例。守护进程按顺序处理命令，每秒检查一次意外退出。主动停止时先发 TERM，约 3 秒仍未退出则发 KILL，收回子进程后才创建 `/tmp/app_daemon.stopped`。发送 stop 前需要清除上次的确认文件，写入 FIFO 本身不能证明进程已经退出。

`mount_usb` 在 /mnt 下新建临时目录，先解包检查 user_app，再等停止确认并换目录。换包期间需要同时容纳新旧两份 App。目录切换失败时尝试恢复原目录。此流程不保证断电回滚。

真机回归时确认重复 start 后只有一个 user_app，stop 后等待超过一秒仍没有实例，意外终止后只有一个新 PID。用损坏的 ZIP 检查原 PID 不变，再用正式包验证换包后只剩新进程。内核构建会应用 `led-unlock.patch`，修复重复设置相同 LED 亮度后遗漏解锁的问题，否则升级入口的清灯操作会阻塞。
