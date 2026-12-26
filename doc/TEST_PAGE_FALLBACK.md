# PrintManager Phase 45 — Test Page Fallback

This phase improves the **Test** action in the Printers window.

Previously, `PrinterManager` required one of the standard CUPS test-page files to exist, such as:

- `/usr/share/cups/data/testprint`
- `/usr/share/cups/data/default-testpage.pdf`
- `/usr/share/cups/data/testprint.ps`

Some distributions do not install those files by default. When no standard CUPS test page is found, PrintManager now creates a temporary plain-text test page under `NSTemporaryDirectory()` and submits that file.

- the page is sent straight to CUPS, with `cupsPrintFile2()`: any user may print, so `printmanagerd` takes no part

No passwords are stored by PrintManager.
