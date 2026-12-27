.PHONY: all build test clean

all: build

build:
	bash scripts/build_app.sh

test:
	RUN_TESTS=1 BUILD_DEVICE=0 bash scripts/build_app.sh

clean:
	rm -rf build dist WanxiangIOS.xcodeproj WanxiangIOS.xcodegen.json
