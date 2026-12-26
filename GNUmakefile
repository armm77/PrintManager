#
# GNUmakefile — PrintManager Application
# ARC build (Automatic Reference Counting)
#

GNUSTEP_INSTALLATION_DOMAIN = LOCAL


# When running targets through sudo, sudo commonly clears GNUSTEP_MAKEFILES.
# If that happens, the include below expands to /common.make and make fails
# before reaching targets such as install-helper. Try common GNUstep/NEXTSPACE
# locations first.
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
$(error GNUSTEP_MAKEFILES is not set and common.make was not found. Source your GNUstep/NEXTSPACE environment first or run: sudo -E make install-helper)
endif

# Nor does sudo keep the PATH of NEXTSPACE, which a terminal may also lack, and
# gnustep-make needs its tools, such as pl2link.
ifeq ($(shell command -v pl2link 2>/dev/null),)
empty :=
export PATH := $(PATH):$(subst $(empty) $(empty),:,$(wildcard \
  /usr/NextSpace/bin /usr/local/NextSpace/bin /Library/bin))
endif

include $(GNUSTEP_MAKEFILES)/common.make

# ── App metadata ───────────────────────────────────────────────────────────────
VERSION      = 0.0.1
PACKAGE_NAME = PrintManager
APP_NAME = PrintManager

PrintManager_APPLICATION_ICON = PrintManager.app.tiff
PrintManager_PRINCIPAL_CLASS = NSApplication

# ── Header files ───────────────────────────────────────────────────────────────
PrintManager_HEADER_FILES = \
    Controllers/PrintManagerController.h \
    Controllers/PMOperationCoordinator.h \
    Controllers/PMLocalization.h \
    Controllers/PMPrintersController.h \
    Controllers/PMQueueController.h \
    Controllers/PMPrinterFormController.h \
    Controllers/PMCreatePrinterController.h \
    Controllers/PMModifyPrinterController.h \
    Controllers/PMTableSetup.h \
    Controllers/PMWindow.h \
    Managers/PMPrinterManagerDelegate.h \
    Managers/PMQueueManagerDelegate.h \
    Managers/PMSecurityManager.h \
    Managers/PMAuditLogger.h \
    Managers/PMDiagnosticsManager.h \
    Managers/PMPrivilegedHelperClient.h \
    Managers/PMHelperConnection.h \
    Managers/PMCUPSClient.h \
    Managers/PMModelCatalog.h \
    Managers/PMTestPage.h \
    Managers/PMPrinterManager.h \
    Managers/PMQueueManager.h \
    Models/PMPrinter.h \
    Models/PMDeviceURI.h \
    Models/PMDriver.h \
    Models/PMFoundPrinter.h \
    Models/PMPrintJob.h \
    Models/PMErrorDomain.h

# ── Objective-C source files ───────────────────────────────────────────────────
PrintManager_OBJC_FILES = \
    PrintManager_main.m \
    Controllers/PrintManagerController.m \
    Controllers/PMOperationCoordinator.m \
    Controllers/PMLocalization.m \
    Controllers/PMPrintersController.m \
    Controllers/PMQueueController.m \
    Controllers/PMPrinterFormController.m \
    Controllers/PMCreatePrinterController.m \
    Controllers/PMModifyPrinterController.m \
    Controllers/PMTableSetup.m \
    Controllers/PMWindow.m \
    Managers/PMSecurityManager.m \
    Managers/PMAuditLogger.m \
    Managers/PMDiagnosticsManager.m \
    Managers/PMPrivilegedHelperClient.m \
    Managers/PMHelperConnection.m \
    Managers/PMCUPSClient.m \
    Managers/PMModelCatalog.m \
    Managers/PMTestPage.m \
    Managers/PMPrinterManager.m \
    Managers/PMQueueManager.m \
    Models/PMPrinter.m \
    Models/PMDeviceURI.m \
    Models/PMDriver.m \
    Models/PMFoundPrinter.m \
    Models/PMPaperSize.m \
    Models/PMPrintJob.m \
    Models/PMErrorDomain.m

# ── Resource files ─────────────────────────────────────────────────────────────
PrintManager_RESOURCE_FILES = \
    Resources/PrintManagerInfo.plist \
    Resources/PrintManager.app.tiff \
    Resources/PrintManager.gorm \
    Resources/Printers.gorm \
    Resources/ModifyPrinter.gorm \
    Resources/CreatePrinter.gorm \
    Resources/Queue.gorm \
    Resources/modify.tiff \
    Resources/continue.tiff \
    Resources/delete.tiff \
    Resources/create.tiff \
    Resources/pause.tiff \
    Resources/test.tiff \
    Resources/TestPage.ps \
    Resources/queue.tiff

# ── Localized resource files ───────────────────────────────────────────────────
PrintManager_LOCALIZED_RESOURCE_FILES = Localizable.strings Windows.strings
PrintManager_LANGUAGES = English Spanish

# ── gnustep-make rules ─────────────────────────────────────────────────────────
-include GNUmakefile.preamble
include $(GNUSTEP_MAKEFILES)/application.make
-include GNUmakefile.postamble

# ── Deployment & verification targets ──────────────────────────────────────────
# printmanagerd (the Unix-domain-socket daemon) is the single privileged backend.
# The legacy sudo / pkexec / setuid-helper build profiles and their polkit and
# sudoers install targets were removed as part of the security migration.
#
# Deploy / verify the daemon with:
#   sudo ./Packaging/scripts/printmanager-install-daemon.sh
#        ./Packaging/scripts/printmanager-verify-daemon.sh
#   sudo ./Packaging/scripts/printmanager-rollback-daemon.sh   # emergency stop

# ── test-security ──────────────────────────────────────────────────────────────
# Integration tests of printmanagerd, which must be running. Usage:
#   make test-security
.PHONY: test-security
test-security:
	@echo "=== PrintManager security test suite ==="
	@echo "--- Daemon integration tests (printmanagerd) ---"
	Packaging/scripts/test-integration-daemon.sh
	@echo "=== All security tests passed ==="
