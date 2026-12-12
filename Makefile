.PHONY: build test test-toolbar install default clean

build:
	./scripts/build.sh

test:
	./scripts/test.sh

test-toolbar:
	./scripts/test-toolbar.sh

install:
	./scripts/install.sh

default:
	./scripts/set-default-md.sh

clean:
	rm -rf build
