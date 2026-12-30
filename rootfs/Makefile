SHELL := /bin/bash
# Internal targets for the temporary Linux build tree. See run.py.
CROSS ?= arm-none-linux-gnueabihf-
KCROSS := $(CROSS)
export CROSS KCROSS
OUT := $(CURDIR)/out
K := $(OUT)/linux-5.4
O := $(OUT)/kbuild
KMAKE = $(MAKE) -C $(K) O=$(O) ARCH=arm CROSS_COMPILE=$(KCROSS)
.PHONY: inputs
inputs:
	mkdir -p $(OUT)
	command -v $(CROSS)gcc depmod
$(OUT)/storage.ok: | inputs
	$(MAKE) -C $(OUT)/l6-storage
	touch $@
$(OUT)/wifi.ok: | inputs
	$(MAKE) -C $(OUT)/l6-wifi
	touch $@
$(OUT)/devices.ok: devices.mk | inputs
	mkdir -p $(OUT)/devices
	cp devices.mk $(OUT)/devices/Makefile
	$(MAKE) -C $(OUT)/devices
	touch $@
$(OUT)/modules.ok: kernel.config led-unlock.patch | inputs
	patch -d $(K) -p1 --fuzz=0 < led-unlock.patch
	mkdir -p $(O)
	cp kernel.config $(O)/.config
	+$(KMAKE) olddefconfig
	+$(KMAKE) modules
	test "$$(cat $(O)/include/config/kernel.release)" = 5.4.61
	touch $@
$(OUT)/host.ok: | inputs
	cp -a $(OUT)/l6-storage/lzo-2.10 $(OUT)/lzo-2.10
	cd $(OUT)/lzo-2.10 && ./configure --disable-shared --enable-static
	$(MAKE) -C $(OUT)/lzo-2.10 src/liblzo2.la
	$(MAKE) -C $(OUT)/squashfs-tools-4.6.1/squashfs-tools LZO_SUPPORT=1 GZIP_SUPPORT=0 COMP_DEFAULT=lzo EXTRA_CFLAGS="-I$(OUT)/lzo-2.10/include" EXTRA_LDFLAGS="-L$(OUT)/lzo-2.10/src/.libs" all
	touch $@

include firmware.mk
.PHONY: components host
host: $(OUT)/host.ok
components: $(OUT)/storage.ok $(OUT)/wifi.ok $(OUT)/devices.ok

EXPORT_rootfs := rootfs.img rootfs.squashfs listing.txt manifest.sha256
EXPORT_kernel := kbuild/arch/arm/boot/zImage kbuild/arch/arm/boot/dts/board.dtb
EXPORT_bootloaders := brandy/bin/*sun8iw20p1.bin
EXPORT_firmware := t113_i_linux_l6pro_uart0.img boot.img $(EXPORT_rootfs) pack.sha256
PUBLISH_DIR ?= /images
.PHONY: publish
publish:
	mkdir -p "$(PUBLISH_DIR)"
	cd $(OUT) && cp $(EXPORT_$(GOAL)) "$(PUBLISH_DIR)/"
	cd "$(PUBLISH_DIR)" && sha256sum $(notdir $(EXPORT_$(GOAL))) > $(GOAL).sha256 && sha256sum -c $(GOAL).sha256
