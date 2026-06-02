# GNUmakefile — printmanagerd privilege daemon
#
# Builds as a command-line tool (no GUI) that runs as root under systemd.
# Links against libcups for direct IPP access.
#
# Usage:
#   make              — build
#   sudo make install — install to /usr/libexec/PrintManager/printmanagerd (chmod 0755, no setuid)
#   make clean        — remove build artifacts

GNUSTEP_INSTALLATION_DOMAIN = LOCAL

ifeq ($(strip $(GNUSTEP_MAKEFILES)),)
GNUSTEP_MAKEFILES := $(firstword $(wildcard \
  /usr/NextSpace/System/Library/Makefiles \
  /usr/NextSpace/Library/Makefiles \
  /Developer/Makefiles \
  /usr/GNUstep/System/Library/Makefiles \
  /usr/local/share/GNUstep/Makefiles \
  /usr/share/GNUstep/Makefiles))
endif

ifeq ($(strip $(GNUSTEP_MAKEFILES)),)
$(error GNUSTEP_MAKEFILES is not set. Source your GNUstep/NEXTSPACE environment first.)
endif

include $(GNUSTEP_MAKEFILES)/common.make

.DEFAULT_GOAL := all

TOOL_NAME = printmanagerd

printmanagerd_OBJC_FILES = \
    main.m \
    PMDaemonServer.m \
    PMDaemonDispatcher.m \
    PMDaemonValidation.m

printmanagerd_HEADER_FILES = \
    PMDaemonProtocol.h \
    PMDaemonServer.h \
    PMDaemonDispatcher.h \
    PMDaemonValidation.h

printmanagerd_LDFLAGS = -lcups

# Enable ARC
ADDITIONAL_OBJCFLAGS += -fobjc-arc -fobjc-runtime=gnustep-2.0
ADDITIONAL_OBJCFLAGS += -Wall -Wextra -Wno-unused-parameter -Werror
# _GNU_SOURCE is required for SO_PEERCRED / struct ucred on Linux.
ADDITIONAL_OBJCFLAGS += -D_GNU_SOURCE

DAEMON_INSTALL_DIR = /usr/libexec/PrintManager
DAEMON_BINARY      = $(DAEMON_INSTALL_DIR)/printmanagerd
SERVICE_INSTALL_DIR = /etc/systemd/system
SERVICE_FILE        = printmanagerd.service

include $(GNUSTEP_MAKEFILES)/tool.make

before-install::
	@mkdir -p "$(DAEMON_INSTALL_DIR)"

after-install::
	@BINARY=$$(find obj -name printmanagerd -type f 2>/dev/null | head -1); \
	if [ -z "$$BINARY" ]; then \
	    echo "ERROR: compiled binary not found in obj/"; exit 1; \
	fi; \
	install -m 0755 "$$BINARY" "$(DAEMON_BINARY)" && \
	chown root:root "$(DAEMON_BINARY)" && \
	echo "Daemon installed: $$(ls -la $(DAEMON_BINARY))"
	@echo ""
	@echo "NOTE: no setuid bit — the daemon runs as root via systemd, not setuid."
	@echo "Install the systemd unit with:"
	@echo "  sudo cp $(SERVICE_FILE) $(SERVICE_INSTALL_DIR)/"
	@echo "  sudo systemctl daemon-reload"
	@echo "  sudo systemctl enable --now printmanagerd"
