BOARD := $(CURDIR)/board
B := $(OUT)/brandy
BOOTCC = $(patsubst %gcc,%,$(shell command -v $(CROSS)gcc))
UARM := $(B)/u-boot-2018/arch/arm/lib
SPL_ARGS = CROSS_COMPILE=$(BOOTCC) TARGETDIR=$(B)/bin PLATFORM_LIBGCC="$(B)/spl-div.a $$($(CROSS)gcc -print-libgcc-file-name)"
export LICHEE_BOARD_CONFIG_DIR := $(BOARD)
export LICHEE_CHIP_CONFIG_DIR := $(B)
export LICHEE_PLAT_OUT := $(B)/bin
export LICHEE_IC := t113_i
export LICHEE_CHIP := sun8iw20p1
export LICHEE_BOARD := l6pro
export LICHEE_ARCH := arm
.PHONY: firmware bootloaders kernel images
firmware: images
	python3 verify_boot.py
	python3 pack.py
images:
	python3 assemble.py
	python3 verify.py
kernel: $(OUT)/modules.ok
	cp $(BOARD)/linux-5.4/board.dts $(K)/arch/arm/boot/dts/board.dts
	+$(KMAKE) DTC=/usr/bin/dtc zImage
	+$(KMAKE) DTC=/usr/bin/dtc board.dtb
	+$(KMAKE) DTC=/usr/bin/dtc modules
bootloaders: $(B)/ready
	+cd $(B)/u-boot-2018 && $(MAKE) CROSS_COMPILE=$(BOOTCC) DTC=/usr/bin/dtc sun8iw20p1_auto_t113_i_l6pro_defconfig
	+cd $(B)/u-boot-2018 && $(MAKE) CROSS_COMPILE=$(BOOTCC) DTC=/usr/bin/dtc
	test -s $(B)/bin/u-boot-sun8iw20p1.bin
	# Resolve SPL's soft-float 64-bit division references with U-Boot's
	# ARM routines before searching the hard-float compiler runtime.
	# U-Boot builds C with -fshort-wchar. Compile its handler for SPL's ABI.
	$(CROSS)gcc -Os -ffreestanding -march=armv7-a -marm -msoft-float -fno-short-wchar -c $(UARM)/div0.c -o $(B)/div0.o
	$(CROSS)ar rcs $(B)/spl-div.a $(UARM)/uldivmod.o $(B)/div0.o
	+cd $(B)/spl-pub && $(MAKE) b=t113_i $(SPL_ARGS)
	+cd $(B)/spl-pub && $(MAKE) $(SPL_ARGS)
	test -s $(B)/bin/boot0_nand_sun8iw20p1.bin
$(B)/ready: boot-gcc10.patch | inputs
	mkdir -p $(B)/bin
	patch -d $(B) -p1 --fuzz=0 < boot-gcc10.patch
	touch $@
