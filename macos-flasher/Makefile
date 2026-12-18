# BootWeb macOS Flasher 构建脚本。
# 与 windows-flasher/Makefile 对齐，底层复用 ../windows-flasher/flasher_core.c 与 gen_embed.py。
#
# 构建产物：
#   - BootWeb 刷机工具.app   （Cocoa GUI，供 macOS 桌面使用）
#   - macos-flasher-cli       （命令行客户端，与 windows/linux_cli.c 对等）
#
# 注意：zx_recv 是运行在路由器上的 AArch64 裸机二进制，需要 aarch64 交叉工具链
#（aarch64-linux-gnu-gcc 或 OpenWrt staging_dir）才能生成；若环境中未安装，
#请先安装交叉工具链，或使用已生成的 embedded_payloads.h 仅编译主机工具。

ifeq ($(shell command -v aarch64-linux-gnu-gcc 2>/dev/null),)
OPENWRT_STAGING ?= $(firstword $(wildcard /home/wen/WorkBuddy/openwrt/staging_dir /home/wen/WorkBuddy/openwrt1/openwrt/staging_dir /home/wen/WorkBuddy/openwrt1/immortalwrt-wen/staging_dir))
export STAGING_DIR ?= $(OPENWRT_STAGING)
AARCH64_CC ?= $(firstword $(wildcard $(OPENWRT_STAGING)/toolchain-*/bin/aarch64-openwrt-linux-musl-gcc))
AARCH64_STRIP ?= $(firstword $(wildcard $(OPENWRT_STAGING)/toolchain-*/bin/aarch64-openwrt-linux-musl-strip))
else
AARCH64_CC ?= aarch64-linux-gnu-gcc
AARCH64_STRIP ?= aarch64-linux-gnu-strip
endif
HOST_CC ?= clang

BOOTWEB_DIR := $(abspath ../bootweb)
WINDOWS_FLASHER_DIR := $(abspath ../windows-flasher)
OUT_DIR ?= $(abspath ../dist)

APP_NAME := BootWeb刷机工具.app
APP_EXEC := macflasher
CLI_BIN := macos-flasher-cli
ZIP_OUT := $(OUT_DIR)/BootWeb-macOS刷机工具.zip

EMBED_DEPS := zx_recv \
	$(BOOTWEB_DIR)/bootweb.uImage \
	$(BOOTWEB_DIR)/bootweb-g7615.uImage \
	$(BOOTWEB_DIR)/bootweb-133.uImage \
	$(BOOTWEB_DIR)/ctl/zx_bootweb_ctl \
	$(WINDOWS_FLASHER_DIR)/gen_embed.py

# flasher_core.c / flasher_core.h 位于 windows-flasher/，embedded_payloads.h 生成在本目录。
HOST_CFLAGS := -O2 -Wall -Wextra -Werror -fobjc-arc -I. -I$(WINDOWS_FLASHER_DIR)

all: $(APP_NAME)/Contents/MacOS/$(APP_EXEC) $(CLI_BIN)

zx_recv: ../windows-flasher/zx_recv.c
	$(AARCH64_CC) -Os -Wall -Wextra -Werror -nostdlib -static -ffreestanding \
		-fno-pic -fno-pie -no-pie \
		-fno-stack-protector -fno-asynchronous-unwind-tables -fno-unwind-tables \
		-Wl,--build-id=none -o $@ $<
	$(AARCH64_STRIP) -s -R .comment -R .note* $@

embedded_payloads.h support/zx_recv.b64: $(EMBED_DEPS)
	python3 $(WINDOWS_FLASHER_DIR)/gen_embed.py

$(APP_NAME)/Contents/MacOS/$(APP_EXEC): mac_main.m embedded_payloads.h
	mkdir -p $(APP_NAME)/Contents/MacOS $(APP_NAME)/Contents/Resources
	$(HOST_CC) $(HOST_CFLAGS) \
		-o $@ mac_main.m $(WINDOWS_FLASHER_DIR)/flasher_core.c \
		-framework Cocoa
	cp Info.plist $(APP_NAME)/Contents/Info.plist

$(CLI_BIN): macos_cli.c embedded_payloads.h
	$(HOST_CC) -O2 -Wall -Wextra -Werror -I. -I$(WINDOWS_FLASHER_DIR) \
		-o $@ macos_cli.c $(WINDOWS_FLASHER_DIR)/flasher_core.c

dist: all
	mkdir -p "$(OUT_DIR)"
	rm -rf .dist_stage "$(ZIP_OUT)"
	mkdir -p .dist_stage
	cp -R "$(APP_NAME)" .dist_stage/
	cp "$(CLI_BIN)" .dist_stage/
	python3 -c 'import pathlib, zipfile; \
	  stage = pathlib.Path(".dist_stage"); \
	  zf = zipfile.ZipFile("$(ZIP_OUT)", "w", compression=zipfile.ZIP_DEFLATED); \
	  [zf.write(p, p.relative_to(stage).as_posix()) for p in sorted(stage.rglob("*")) if p.is_file()]; \
	  zf.close()'
	rm -rf .dist_stage
	ls -lh "$(ZIP_OUT)"

clean:
	rm -rf zx_recv embedded_payloads.h support "$(APP_NAME)" "$(CLI_BIN)" .dist_stage

.PHONY: all dist clean
