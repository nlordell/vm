.POSIX:

SWIFTC   ?= swiftc
SWIFT    ?= swift
CODESIGN ?= codesign
SCDOC    ?= scdoc

SWIFTFLAGS ?= -O
IDENTITY   ?= -

.PHONY: all
all: build/bin/vm build/man/man1/vm.1 ;

build/bin/vm: vm.swift vm.entitlements
	@ mkdir -p $(@D)
	@ $(SWIFTC) $(SWIFTFLAGS) vm.swift -o $@
	@ $(CODESIGN) --sign $(IDENTITY) --entitlements vm.entitlements $@

.PHONY: fmt
fmt: vm.swift
	@ $(SWIFT) format -i $^
	@ $(SWIFT) format lint -s $^

build/man/man1/vm.1: vm.1.scd
	@ mkdir -p $(@D)
	@ $(SCDOC) <$< >$@

.PHONY: clean
clean:
	@ rm -rf build/
