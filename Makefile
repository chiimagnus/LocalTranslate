# LocalTranslate · native SwiftPM/Xcode build.
.DEFAULT_GOAL := help
.NOTPARALLEL:
SHELL := /bin/bash

OUTPUT ?= .build/runtime
export OUTPUT
DESTINATION := platform=macOS,arch=arm64
XCODEBUILD = xcodebuild -scheme LocalTranslate -configuration Release \
	-destination '$(DESTINATION)' -clonedSourcePackagesDirPath "$$PWD/.build/xcode-packages" \
	-disableAutomaticPackageResolution CODE_SIGNING_ALLOWED=NO ENABLE_CODE_COVERAGE=NO \
	CLANG_ENABLE_CODE_COVERAGE=NO CLANG_COVERAGE_MAPPING=NO

.PHONY: help doctor build install install-tinycast test test-swift test-install test-extension test-lifetime clean

help:
	@printf '%s\n' \
		'LocalTranslate · 开发命令' \
		'  make build             构建独立 Local Translate Release' \
		'  make install           安装独立 CLI' \
		'  make install-tinycast  安装 Tinycast 插件（CLI 需独立安装）' \
		'  make test              运行 Swift、安装和插件测试' \
		'  make test-swift        运行 Swift 宿主测试' \
		'  make test-install      运行安装事务测试' \
		'  make test-extension    运行 Tinycast 插件测试' \
		'  make test-lifetime     实测已构建 CLI 的进程生命周期' \
		'  make clean             清理项目内本地翻译构建产物' \
		'  make doctor            检查工具链' \
		'  make build OUTPUT=路径  将 Release 构建到空目录'

doctor:
	@command -v xcodebuild >/dev/null
	@command -v node >/dev/null
	@xcodebuild -version
	@node --version

build:
	@set -euo pipefail; \
		output="$$OUTPUT"; \
		test -n "$$output" || { echo 'OUTPUT must not be empty' >&2; exit 2; }; \
		while [[ "$$output" == ?*/ ]]; do output="$${output%/}"; done; \
		if [[ "$$output" != /* ]]; then output="$$PWD/$$output"; fi; \
		if [[ -L "$$output" ]]; then echo "Build destination must not be a symlink: $$output" >&2; exit 1; fi; \
		mkdir -p "$$output"; \
		if [[ -n "$$(find "$$output" -mindepth 1 -maxdepth 1 -print)" ]]; then \
			echo "Build destination must be empty: $$output" >&2; exit 1; \
		fi; \
		derived="$$output/.xcode"; \
		trap 'rm -rf "$$derived"' EXIT; \
		trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM; \
		$(XCODEBUILD) -quiet -derivedDataPath "$$derived" build; \
		products="$$derived/Build/Products/Release"; binary="$$products/local-translate"; \
		if [[ ! -f "$$binary" || -L "$$binary" || ! -s "$$binary" || ! -x "$$binary" ]]; then \
			echo "Missing built executable: $$binary" >&2; exit 1; \
		fi; \
		install -m 755 "$$binary" "$$output/local-translate"; \
		for bundle in "$$products"/*.bundle; do cp -R "$$bundle" "$$output/"; done; \
		test -s "$$output/mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib"; \
		"$$output/local-translate" --help >/dev/null

install:
	@/bin/bash scripts/install.sh

install-tinycast:
	@/bin/bash scripts/install.sh --tinycast

test: test-swift test-install test-extension

test-swift:
	$(XCODEBUILD) -quiet -derivedDataPath "$$PWD/.build/xcode-tests" ENABLE_TESTABILITY=YES test

test-install:
	node --test Tests/InstallTests/*.test.js

test-extension:
	node --test extensions/tinycast/extension.test.js

test-lifetime:
	node --test Tests/RuntimeTests/lifetime.test.js

clean:
	rm -rf .build
