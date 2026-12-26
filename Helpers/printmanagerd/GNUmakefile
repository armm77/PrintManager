# GNUmakefile — printmanagerd privilege daemon
#
# Builds as a command-line tool (no GUI) that runs as root under systemd, or
# under rc on FreeBSD. Links against libcups for direct IPP access.
#
# Usage (gmake on FreeBSD):
#   make              — build
#   sudo make install — install it (mode 0755, no setuid) where PMPlatform.h says
#   make clean        — remove build artifacts
#
# To install the service too, and check that it works, use instead
# Packaging/scripts/printmanager-install-daemon.sh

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

# sudo does not keep the PATH of NEXTSPACE, which a terminal may also lack, and
# gnustep-make needs its tools, such as pl2link.
ifeq ($(shell command -v pl2link 2>/dev/null),)
empty :=
export PATH := $(PATH):$(subst $(empty) $(empty),:,$(wildcard \
  /usr/NextSpace/bin /usr/local/NextSpace/bin /Library/bin))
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
    PMPlatform.h \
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

# The same paths as in PMPlatform.h.
ifeq ($(shell uname -s),FreeBSD)
ADDITIONAL_INCLUDE_DIRS += -I/usr/local/include
ADDITIONAL_LIB_DIRS     += -L/usr/local/lib
DAEMON_INSTALL_DIR = /usr/local/libexec/PrintManager
else
DAEMON_INSTALL_DIR = /usr/libexec/PrintManager
endif
DAEMON_BINARY      = $(DAEMON_INSTALL_DIR)/printmanagerd

include $(GNUSTEP_MAKEFILES)/tool.make

before-install::
	@mkdir -p "$(DAEMON_INSTALL_DIR)"

after-install::
	@BINARY=$$(find obj -name printmanagerd -type f 2>/dev/null | head -1); \
	if [ -z "$$BINARY" ]; then \
	    echo "ERROR: compiled binary not found in obj/"; exit 1; \
	fi; \
	install -m 0755 "$$BINARY" "$(DAEMON_BINARY)" && \
	chown 0:0 "$(DAEMON_BINARY)" && \
	echo "Daemon installed: $$(ls -la $(DAEMON_BINARY))"
	@echo ""
	@echo "NOTE: no setuid bit — the daemon runs as root as a system service."
	@echo "To install and start that service, from the root of the project:"
	@echo "  sudo Packaging/scripts/printmanager-install-daemon.sh"
