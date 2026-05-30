# PrintManagerHelper version compatibility

PrintManager.app now checks the installed helper version before it executes administrative operations through the helper backend.

Current minimum supported helper:

```text
PrintManagerHelper 0.2
```

Why this matters:

- version 0.2 contains the hardened argument parser;
- older installed helpers can pass `--self-test` but still lack security validations;
- PrintManager must fail closed when `enable_helper_backend=yes` is used with an old helper.

Recommended update sequence after pulling a new phase:

```bash
make helper-clean
make helper
sudo make install-helper
/usr/libexec/PrintManager/PrintManagerHelper --version
make validate-helper-hardening
make verify-security
```

`Security Status...` now reports:

```text
Privileged helper version
Minimum supported helper version
Privileged helper compatibility
```

If compatibility fails, reinstall the helper before testing `Test`, `Apply`, `Pause/Continue Job`, or `Delete Job` from the application.
