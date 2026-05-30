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
    Controllers/PrivilegeController.h \
    Controllers/PMOperationCoordinator.h \
    Controllers/PMPrintersController.h \
    Controllers/PMQueueController.h \
    Controllers/PMPrinterFormController.h \
    Managers/PMCommandResult.h \
    Managers/PMCUPSPathResolver.h \
    Managers/PMWritableManager.h \
    Managers/PMPrinterManagerDelegate.h \
    Managers/PMQueueManagerDelegate.h \
    Managers/PMCommandRunner.h \
    Managers/PMSecurityManager.h \
    Managers/PMAuditLogger.h \
    Managers/PMDiagnosticsManager.h \
    Managers/PMPrivilegedHelperClient.h \
    Managers/PMHelperConnection.h \
    Managers/PMCUPSClient.h \
    Managers/PMPrinterManager.h \
    Managers/PMQueueManager.h \
    Models/PMPrinter.h \
    Models/PMPrintJob.h \
    Models/PMDevice.h \
    Models/PMErrorDomain.h

# ── Objective-C source files ───────────────────────────────────────────────────
PrintManager_OBJC_FILES = \
    PrintManager_main.m \
    Controllers/PrintManagerController.m \
    Controllers/PrivilegeController.m \
    Controllers/PMOperationCoordinator.m \
    Controllers/PMPrintersController.m \
    Controllers/PMQueueController.m \
    Controllers/PMPrinterFormController.m \
    Managers/PMCommandResult.m \
    Managers/PMCommandRunner.m \
    Managers/PMCUPSPathResolver.m \
    Managers/PMSecurityManager.m \
    Managers/PMAuditLogger.m \
    Managers/PMDiagnosticsManager.m \
    Managers/PMPrivilegedHelperClient.m \
    Managers/PMHelperConnection.m \
    Managers/PMCUPSClient.m \
    Managers/PMPrinterManager.m \
    Managers/PMQueueManager.m \
    Models/PMPrinter.m \
    Models/PMPaperSize.m \
    Models/PMPrintJob.m \
    Models/PMDevice.m \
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
    Resources/Privilege.gorm \
    Resources/modify.tiff \
    Resources/continue.tiff \
    Resources/delete.tiff \
    Resources/create.tiff \
    Resources/pause.tiff \
    Resources/test.tiff \
    Resources/queue.tiff

# ── Localized resource files ───────────────────────────────────────────────────
PrintManager_LOCALIZED_RESOURCE_FILES = Localizable.strings
PrintManager_LANGUAGES = English Spanish

# ── gnustep-make rules ─────────────────────────────────────────────────────────
-include GNUmakefile.preamble
include $(GNUSTEP_MAKEFILES)/application.make
-include GNUmakefile.postamble

# ── Privileged helper convenience targets ──────────────────────────────────────
.PHONY: helper helper-clean install-helper uninstall-helper verify-helper dryrun-helper install-polkit verify-polkit uninstall-polkit install-sudoers verify-sudoers uninstall-sudoers verify-security install-security-templates live-test-helper security-report build-safe build-direct-sudo build-helper-sudo build-helper-pkexec build-helper-current-user security-ready-check security-final-check

helper:
	$(MAKE) -C Helpers/PrintManagerHelper all

helper-clean:
	$(MAKE) -C Helpers/PrintManagerHelper clean

install-helper:
	Packaging/scripts/printmanager-helper-install.sh

uninstall-helper:
	Packaging/scripts/printmanager-helper-uninstall.sh

verify-helper:
	Packaging/scripts/printmanager-helper-verify.sh


dryrun-helper::
	@Packaging/scripts/printmanager-helper-dryrun.sh

install-polkit:
	Packaging/scripts/printmanager-polkit-install.sh

verify-polkit:
	Packaging/scripts/printmanager-polkit-verify.sh

uninstall-polkit:
	Packaging/scripts/printmanager-polkit-uninstall.sh


install-sudoers:
	Packaging/scripts/printmanager-sudoers-install.sh

verify-sudoers:
	Packaging/scripts/printmanager-sudoers-verify.sh

uninstall-sudoers:
	Packaging/scripts/printmanager-sudoers-uninstall.sh


verify-security:
	Packaging/scripts/printmanager-security-verify.sh

install-security-templates:
	Packaging/scripts/printmanager-security-install-templates.sh all


live-test-helper:
	Packaging/scripts/printmanager-helper-live-test.sh


security-report:
	Packaging/scripts/printmanager-security-mode-report.sh


# ── Security build profile targets ────────────────────────────────────────────
# These targets do not install privileges. They only compile the app with the
# requested administrative backend profile.
build-safe:
	$(MAKE) clean
	$(MAKE)

build-direct-sudo:
	$(MAKE) clean
	$(MAKE) enable_cups_writes=yes cups_privilege=sudo

build-helper-sudo:
	$(MAKE) clean
	$(MAKE) enable_cups_writes=yes enable_helper_backend=yes cups_privilege=sudo

build-helper-pkexec:
	$(MAKE) clean
	$(MAKE) enable_cups_writes=yes enable_helper_backend=yes cups_privilege=pkexec

build-helper-current-user:
	$(MAKE) clean
	$(MAKE) enable_cups_writes=yes enable_helper_backend=yes cups_privilege=none

security-ready-check:
	Packaging/scripts/printmanager-security-verify.sh
	Packaging/scripts/printmanager-security-mode-report.sh

validate-helper-hardening::
	Packaging/scripts/printmanager-helper-validation-test.sh

# ── test-security: validación completa del módulo de seguridad ─────
# Ejecuta en orden:
#   1. Validación de hardening del helper (args inválidos rechazados)
#   2. Suite de regresión de 8 escenarios de operaciones reales
# Uso: make test-security
# Con helper en ruta alternativa: PRINTMANAGER_HELPER_PATH=/ruta make test-security
.PHONY: test-security
test-security:
	@echo "=== PrintManager security test suite ==="
	@echo "--- Step 1: helper argument hardening ---"
	Packaging/scripts/printmanager-helper-validation-test.sh
	@echo "--- Step 2: operation regression tests ---"
	Packaging/scripts/test-security-regression.sh
ifeq ($(use_daemon),yes)
	@echo "--- Step 3: daemon integration tests ---"
	Packaging/scripts/test-integration-daemon.sh
endif
	@echo "=== All security tests passed ==="

security-final-check:
	Packaging/scripts/printmanager-security-final-check.sh
