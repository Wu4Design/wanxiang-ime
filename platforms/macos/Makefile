.PHONY: all sdk build test pkg clean

all: build

sdk:
	python3 ../apple/scripts/build_evo_sdk.py --kind macos --output build/sdk --force
	python3 ../apple/scripts/stage_scheme.py --output build/stage --cache-dir build/sdk-work/cache

build:
	bash scripts/build_app.sh

test:
	CONFIGURATION=Debug RUN_TESTS=1 bash scripts/build_app.sh

pkg: build
	bash scripts/package_pkg.sh

clean:
	rm -rf build dist WanxiangMac.xcodeproj WanxiangMac.xcodegen.json
