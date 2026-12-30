# L6 Pro WiFi 组件

从 SDK 根目录运行 `make rootfs`。容器从当前工作树编译，产物和生成文件不会写回源码目录。

产物在 root/usr/sbin 与 root/usr/lib。两个程序分别占用原来的 /usr/sbin/hostapd 和 /usr/sbin/wpa_supplicant 路径。原路径是指向 wpad 的符号链接。仅向全新 staging 目录安装，避免覆盖链接。不要直接解到板上或旧系统树。库采用动态链接。源码及许可证位于相应目录内。

## 上游输入

- https://w1.fi/releases/hostapd-2.11.tar.gz
- https://w1.fi/releases/wpa_supplicant-2.11.tar.gz
- https://deb.debian.org/debian/pool/main/libn/libnl3/libnl3_3.7.0.orig.tar.gz 对应 libnl-3.7.0 目录

未套用 Tina/OpenWrt 补丁。配置针对 feimi-l6 的 adapt_new_hardver 与 liao_adapt_new_hardver 分支使用的 nl80211、2.4 GHz WPA2-PSK/CCMP 热点和扫描隐藏 SSID 的客户端。沿用 BusyBox 的 udhcpc、udhcpd 以及 ATBM 内核模块。未保留原 wpad 调度命令及 ubus 接口，也没有启用原全功能配置的 WPA3-SAE、OWE、WPS、企业 EAP 或 Mesh。没有做射频、互联或安全发布验收。
