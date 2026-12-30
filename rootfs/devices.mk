SHELL := /bin/bash
CROSS ?= arm-none-linux-gnueabihf-
CC := $(CROSS)gcc
FLAGS := -Os -pipe -mglibc
LINK := -Wl,-z,now,-z,relro -lrt -lpthread
.PHONY: all adb ev audio
all: adb ev audio
A := ARCH=arm CC=$(CC) AR=$(CROSS)ar CFLAGS="$(FLAGS)" LDFLAGS="$(LINK)"
adb:
	$(MAKE) -C src/libs/libmincrypt $(A)
	$(MAKE) -C src/libs/libcutils $(A)
	cp src/libs/*/*.a src/
	$(MAKE) -C src $(A)
	$(CROSS)strip -o adbd src/adbd
ev:
	set -e; for p in evpatch/*.patch; do patch -s -d evtest-1.34 -p1 < "$$p"; done
	$(CC) $(FLAGS) -DPACKAGE_VERSION='"1.34"' -o evtest evtest-1.34/evtest.c $(LINK) -s
audio:
	mv tinyalsa-34ffa583936aeb6938636c9c0a26a322b69b0d26 tinyalsa
	set -e; for p in tinypatch/*.patch; do patch -s -d tinyalsa -p1 < "$$p"; done
	$(MAKE) -C tinyalsa/src $(A) LD=$(CC) all
	$(MAKE) -C tinyalsa/utils $(A) LD=$(CC) CFLAGS="$(FLAGS) -Wall -Wextra -Werror -Wfatal-errors -I../include -L../src -O2" all
	set -e; for x in tinyplay tinyplay_hub tinypcminfo tinycap tinymix; do $(CROSS)strip -o $$x tinyalsa/utils/$$x; done
