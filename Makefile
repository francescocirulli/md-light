.PHONY: build install default clean

build:
	./scripts/build.sh

install:
	./scripts/install.sh

default:
	./scripts/set-default-md.sh

clean:
	rm -rf build
