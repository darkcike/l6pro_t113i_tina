SHELL := /bin/bash
CROSS ?= arm-none-linux-gnueabihf-
HOST := $(patsubst %-,%,$(notdir $(CROSS)))
CC := $(CROSS)gcc
NL := $(CURDIR)/libnl-3.7.0
DESTDIR ?= $(CURDIR)/root
FLAGS := -Os -ffunction-sections -fdata-sections -fstack-protector-strong -D_FORTIFY_SOURCE=2
LINK := -Wl,--gc-sections,-z,relro,-z,now
WIFI := CC=$(CC) AR=$(CROSS)ar LIBNL_INC=$(NL)/include
.PHONY: all check
all: verify
check:
	test -f $(NL)/configure
nl.stamp: Makefile | check
	cd $(NL) && FILE=file CC=$(CC) CFLAGS="$(FLAGS)" LDFLAGS="$(LINK)" ./configure --host=$(HOST) --disable-static --disable-cli --disable-pthreads --prefix=/usr
	$(MAKE) -C $(NL) lib/libnl-genl-3.la
	$(MAKE) -C $(NL) DESTDIR=$(CURDIR)/stage lib_LTLIBRARIES="lib/libnl-3.la lib/libnl-genl-3.la" install-libLTLIBRARIES
	touch $@
define program
$(1).stamp: nl.stamp $(1).config
	cp $(1).config $(1)-2.11/$(1)/.config
	CFLAGS="$$(FLAGS)" LDFLAGS="$$(LINK) -L$$(NL)/lib/.libs -Wl,-rpath-link,$$(NL)/lib/.libs" $$(MAKE) -C $(1)-2.11/$(1) $$(WIFI) $(1)
	touch $$@
endef
$(eval $(call program,hostapd))
$(eval $(call program,wpa_supplicant))
.PHONY: install
install: hostapd.stamp wpa_supplicant.stamp
	install -d $(DESTDIR)/usr/{lib,sbin}
	@test ! -L $(DESTDIR)/usr/sbin/hostapd && test ! -L $(DESTDIR)/usr/sbin/wpa_supplicant
	set -e; for p in hostapd wpa_supplicant; do $(CROSS)strip -o $(DESTDIR)/usr/sbin/$$p $$p-2.11/$$p/$$p; chmod 755 $(DESTDIR)/usr/sbin/$$p; done
	set -e; for p in libnl-3.so.200 libnl-genl-3.so.200; do $(CROSS)strip -o $(DESTDIR)/usr/lib/$$p stage/usr/lib/$$p; done

.PHONY: verify
verify: install
	@set -e; for p in usr/sbin/hostapd usr/sbin/wpa_supplicant usr/lib/libnl-3.so.200 usr/lib/libnl-genl-3.so.200; do \
	  elf="$$( $(CROSS)readelf -hd $(DESTDIR)/$$p )"; \
	  grep -q "hard-float ABI" <<< "$$elf"; \
	  if grep -Eq "RPATH|RUNPATH|libubox|libubus|libnl-tiny|wolfssl" <<< "$$elf"; then echo "Unexpected dependency in $$p" >&2; exit 1; fi; \
	done
