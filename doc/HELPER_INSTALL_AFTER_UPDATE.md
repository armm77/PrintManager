# Reinstalling PrintManagerHelper after source updates

The validation script runs the installed helper at:

```text
/usr/libexec/PrintManager/PrintManagerHelper
```

After updating the source tree, rebuild and reinstall the helper before running validation:

```bash
make helper
sudo make install-helper
make validate-helper-hardening
```

PrintManagerHelper 0.2 includes the hardened validation checks for unsupported options, duplicate options, unsafe URI prefixes, control characters, and arbitrary test-page paths.
