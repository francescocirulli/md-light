.PHONY: build test install default clean

build:
	./scripts/build.sh

test:
	./scripts/test.sh

install:
	./scripts/install.sh

default:
	./scripts/set-default-md.sh

clean:
	rm -rf build
