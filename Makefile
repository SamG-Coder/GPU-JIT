LDLIBS = -l:libGL.so.1 -l:libEGL.so.1 -l:libX11.so.6

build/luma: $(wildcard src/*.S)
	mkdir -p build
	$(CC) -no-pie -Wl,-z,noexecstack -s src/luma.S -o $@ $(LDLIBS)

.PHONY: play test clean
play: build/luma
	./build/luma play

test: build/luma
	sh tests/check.sh

clean:
	rm -rf build
