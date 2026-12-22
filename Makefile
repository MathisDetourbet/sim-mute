PREFIX ?= $(HOME)/.local

sim-mute: sim-mute.swift
	swiftc -O sim-mute.swift -o sim-mute

.PHONY: install uninstall clean

install: sim-mute
	install -d "$(PREFIX)/bin"
	install -m 755 sim-mute "$(PREFIX)/bin/sim-mute"

uninstall:
	rm -f "$(PREFIX)/bin/sim-mute"

clean:
	rm -f sim-mute
