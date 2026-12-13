.POSIX:

PREFIX ?= $(HOME)/.local

SWIFTC   ?= swiftc
SWIFT    ?= swift
CODESIGN ?= codesign
SCDOC    ?= scdoc
INSTALL  ?= install

SWIFTFLAGS ?= -O
IDENTITY   ?= -

.PHONY: all
all: build/bin/vm build/man/man1/vm.1 ;

build/bin/vm: vm.swift vm.entitlements
	@ mkdir -p $(@D)
	@ $(SWIFTC) $(SWIFTFLAGS) vm.swift -o $@
	@ $(CODESIGN) --sign $(IDENTITY) --entitlements vm.entitlements $@

build/man/man1/vm.1: vm.1.scd
	@ mkdir -p $(@D)
	@ $(SCDOC) <$< >$@

.PHONY: install
install: all
	@ $(INSTALL) -d $(PREFIX)/bin $(PREFIX)/man/man1
	@ $(INSTALL) -m 755 build/bin/vm $(PREFIX)/bin/vm
	@ $(INSTALL) -m 644 build/man/man1/vm.1 $(PREFIX)/man/man1/vm.1

.PHONY: clean
clean:
	@ rm -rf build/

.PHONY: fmt
fmt: vm.swift
	@ $(SWIFT) format -i $^
	@ $(SWIFT) format lint -s $^
