# GNUmakefile — PrintManagerHelper privileged command helper

GNUSTEP_INSTALLATION_DOMAIN = LOCAL

# When running `sudo make install`, sudo commonly clears the user's
# GNUSTEP_MAKEFILES environment variable.  If that happens,
# `include $(GNUSTEP_MAKEFILES)/common.make` expands to `/common.make`
# and the install fails.  Try common GNUstep/NEXTSPACE locations before
# stopping with a clear error.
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
$(error GNUSTEP_MAKEFILES is not set and common.make was not found. Source your GNUstep/NEXTSPACE environment first or run: sudo -E make install)
endif

include $(GNUSTEP_MAKEFILES)/common.make

.DEFAULT_GOAL := all

TOOL_NAME = PrintManagerHelper
PrintManagerHelper_OBJC_FILES = PrintManagerHelper.m

# libcups — needed for direct IPP write operations in the helper.
PrintManagerHelper_LDFLAGS = -lcups

# Privileged install path — requires root
HELPER_INSTALL_DIR = /usr/libexec/PrintManager
HELPER_BINARY      = $(HELPER_INSTALL_DIR)/PrintManagerHelper

-include ../../GNUmakefile.preamble
include $(GNUSTEP_MAKEFILES)/tool.make

before-install::
	@echo "Creating helper install directory: $(HELPER_INSTALL_DIR)"
	@mkdir -p "$(HELPER_INSTALL_DIR)"

after-install::
	@echo "Installing privileged helper to $(HELPER_BINARY)"
	@BINARY=$$(find obj -name PrintManagerHelper -type f 2>/dev/null | head -1); \
	if [ -z "$$BINARY" ]; then \
	    echo "ERROR: compiled binary not found in obj/"; exit 1; \
	fi; \
	install -m 0755 "$$BINARY" "$(HELPER_BINARY)" && \
	chown root:root "$(HELPER_BINARY)" && \
	echo "Helper installed (no setuid): $$(ls -la $(HELPER_BINARY))"
	@echo ""
	@echo "NOTE: setuid bit removed (was 4755, now 0755)."
	@echo "      The helper now runs as the calling user's uid."
	@echo "      Privileged CUPS operations are handled by printmanagerd."
	@echo "      To install the daemon: cd Helpers/printmanagerd && sudo make install"

-include ../../GNUmakefile.postamble
