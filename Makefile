LDLIBS = -l:libX11.so.6
WINCC ?= x86_64-w64-mingw32-gcc

build/luma: $(wildcard src/*.S)
	mkdir -p build
	$(CC) -no-pie -Wl,-z,noexecstack -s src/luma.S -o $@ $(LDLIBS)

build/luma.exe: $(wildcard src/*.S)
	mkdir -p build
	$(WINCC) -x assembler -Wa,--defsym,WINDOWS=1 -Wl,--image-base,0x400000 -s src/luma.S -o $@ -lcfgmgr32

.PHONY: play test clean windows
windows: build/luma.exe

play: build/luma
	./build/luma play

test: build/luma
	sh tests/check.sh

clean:
	rm -rf build
