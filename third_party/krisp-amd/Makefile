# SPDX-License-Identifier: GPL-2.0-only
# Part of the Radeon 610M macOS port by Roger Luft: https://github.com/RLuf/hackintosh-radeon-610m-sequoia
# make          build/KrispAMD.kext
# make test     the same patch on a copy of the installed Krisp, run in a normal process
NAME := KrispAMD
VERSION := 0.1.0
MAC_KERNEL_SDK ?= $(HOME)/fzdrv/src/MacKernelSDK
LILU_ROOT ?= $(HOME)/fzdrv/src/Lilu-1.7.2/Lilu
KEXT := build/$(NAME).kext/Contents
KFLAGS := -target x86_64-apple-macos10.15 -mkernel -nostdinc -fno-builtin -fno-common -mno-red-zone -O2 \
	-fno-asynchronous-unwind-tables -DKERNEL -DKERNEL_PRIVATE -DDRIVER_PRIVATE -DAPPLE -DNeXT \
	-DPRODUCT_NAME=$(NAME) -DMODULE_VERSION=$(VERSION) -DMODULE_VERSION_STR='"$(VERSION)"' \
	-I$(MAC_KERNEL_SDK)/Headers -I$(LILU_ROOT)
CXXFLAGS := $(KFLAGS) -std=c++17 -fapple-kext -nostdlib -fno-rtti -fno-exceptions -fno-use-cxa-atexit \
	-mllvm -disable-atexit-based-global-dtor-lowering -Wno-deprecated-declarations -Wall -Wextra

all: $(KEXT)/MacOS/$(NAME)

$(KEXT)/MacOS/$(NAME): KrispAMD.cpp krisp_patch.hpp info.c Info.plist Makefile
	mkdir -p $(KEXT)/MacOS
	clang++ $(CXXFLAGS) -c KrispAMD.cpp -o build/KrispAMD.o
	clang++ $(CXXFLAGS) -c $(LILU_ROOT)/Library/plugin_start.cpp -o build/plugin_start.o
	clang $(KFLAGS) -c info.c -o build/info.o
	$$(xcrun -f ld) -arch x86_64 -kext -platform_version macos 10.15 10.15 -no_data_const -o $@ \
		build/KrispAMD.o build/plugin_start.o build/info.o $(MAC_KERNEL_SDK)/Library/x86_64/libkmod.a
	cp Info.plist $(KEXT)/Info.plist

test: test.cpp krisp_patch.hpp
	mkdir -p build
	clang++ -arch x86_64 -std=c++17 -O1 -Wall -Wextra test.cpp -o build/test
	./build/test

clean:
	rm -rf build

.PHONY: all test clean
