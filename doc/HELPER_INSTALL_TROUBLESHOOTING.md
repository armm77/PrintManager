# PrintManager Helper Install Troubleshooting

If `sudo make install-helper` fails with:

```text
GNUmakefile: /common.make: No such file or directory
```

then `sudo` cleared `GNUSTEP_MAKEFILES`. The main `GNUmakefile` now detects common GNUstep/NEXTSPACE Makefile paths before including `common.make`.

Recommended reinstall sequence after updating the source tree:

```bash
make helper-clean
make helper
sudo make install-helper
/usr/libexec/PrintManager/PrintManagerHelper --version
make validate-helper-hardening
```

Expected helper version for the hardened helper is:

```text
PrintManagerHelper 0.2
```
