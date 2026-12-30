# Called under the launcher's volume lock.
.DEFAULT_GOAL := firmware
export SDK_VOLUME_BUILD := 1
export JOBS ?= 10
RUN := /work/sdk/rootfs
.PHONY: firmware export check kernel rootfs bootloaders
firmware export check kernel rootfs bootloaders:
	@test "$$(pwd -P)" = /work/sdk && test ! -L /work/out && test -n "$$IMAGE_ID"
	@mkdir -p /work/out
	@cd /work/out && python3 -B $(RUN)/$(if $(filter firmware export,$@),release,run).py $@
