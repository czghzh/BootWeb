.PHONY: all bootweb flasher dist clean

all: bootweb flasher

bootweb:
	$(MAKE) -C bootweb all

flasher: bootweb
	$(MAKE) -C windows-flasher all
	$(MAKE) -C macos-flasher all

dist: bootweb
	mkdir -p dist
	cp bootweb/bootweb.uImage dist/bootweb.uImage
	cp bootweb/bootweb-g7615.uImage dist/bootweb-g7615.uImage
	cp bootweb/bootweb-133.uImage dist/bootweb-133.uImage
	cp bootweb/ctl/zx_bootweb_ctl dist/zx_bootweb_ctl
	cp bootweb/ctl/zx_bootweb_ctl_ponwrt dist/zx_bootweb_ctl_ponwrt
	$(MAKE) -C windows-flasher dist OUT_DIR="$(abspath dist)"
	$(MAKE) -C macos-flasher dist OUT_DIR="$(abspath dist)"

clean:
	$(MAKE) -C bootweb clean
	$(MAKE) -C windows-flasher clean
	$(MAKE) -C macos-flasher clean
	rm -rf dist
