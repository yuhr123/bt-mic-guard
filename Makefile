PREFIX ?= $(HOME)/.local
BINDIR := $(PREFIX)/bin
TARGET := bt-mic-guard
PLIST_NAME := com.herald.bt-mic-guard.plist
LAUNCH_AGENTS_DIR := $(HOME)/Library/LaunchAgents
LOG_DIR := $(HOME)/Library/Logs

.PHONY: test build install uninstall install-agent uninstall-agent clean

build:
	mkdir -p .build/release
	swiftc -O Sources/*.swift -framework AppKit -framework CoreAudio -framework Foundation -o .build/release/$(TARGET)

test:
	mkdir -p .build/tests
	swiftc Sources/MusicPolicy.swift Sources/BluetoothLaunchMonitor.swift Tests/main.swift -o .build/tests/music-policy-tests
	.build/tests/music-policy-tests

install: build
	mkdir -p $(BINDIR)
	cp .build/release/$(TARGET) $(BINDIR)/$(TARGET)
	chmod +x $(BINDIR)/$(TARGET)
	@echo "Installed to $(BINDIR)/$(TARGET)"

uninstall: uninstall-agent
	rm -f $(BINDIR)/$(TARGET)

install-agent: install
	mkdir -p $(LAUNCH_AGENTS_DIR) $(LOG_DIR)
	sed -e "s|__BIN_PATH__|$(BINDIR)/$(TARGET)|g" \
	    -e "s|__LOG_DIR__|$(LOG_DIR)|g" \
	    launchd/$(PLIST_NAME) > $(LAUNCH_AGENTS_DIR)/$(PLIST_NAME)
	-launchctl bootout gui/$$(id -u) $(LAUNCH_AGENTS_DIR)/$(PLIST_NAME) 2>/dev/null || true
	launchctl bootstrap gui/$$(id -u) $(LAUNCH_AGENTS_DIR)/$(PLIST_NAME)
	@echo "LaunchAgent installed and started: $(LAUNCH_AGENTS_DIR)/$(PLIST_NAME)"

uninstall-agent:
	-launchctl bootout gui/$$(id -u) $(LAUNCH_AGENTS_DIR)/$(PLIST_NAME) 2>/dev/null || true
	rm -f $(LAUNCH_AGENTS_DIR)/$(PLIST_NAME)

clean:
	rm -rf .build
