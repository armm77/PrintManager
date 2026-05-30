# PrintManager Helper Installation

`PrintManagerHelper` is intentionally installed outside `PrintManager.app` because it is the component intended to execute privileged CUPS operations after authorization.

Recommended location:

```text
/usr/libexec/PrintManager/PrintManagerHelper
```

## Build helper

```bash
cd Helpers/PrintManagerHelper
make clean
make
```

## Install helper

Option A, with helper GNUmakefile:

```bash
cd Helpers/PrintManagerHelper
sudo make install
```

Option B, with explicit installer script from the project root:

```bash
sudo Packaging/scripts/printmanager-helper-install.sh Helpers/PrintManagerHelper/obj/PrintManagerHelper
```

If your GNUstep make build places the binary somewhere else, pass that path as the first argument.

## Verify helper

```bash
Packaging/scripts/printmanager-helper-verify.sh
```

Expected output includes:

```text
PrintManagerHelper 0.1
PrintManagerHelper 0.1 self-test
lpadmin: ...
lp: ...
cancel: ...
```

## Uninstall helper

```bash
sudo Packaging/scripts/printmanager-helper-uninstall.sh
```

## Package-build support

All scripts honor `DESTDIR`:

```bash
DESTDIR=/tmp/pkgroot Packaging/scripts/printmanager-helper-install.sh Helpers/PrintManagerHelper/obj/PrintManagerHelper
```

This creates:

```text
/tmp/pkgroot/usr/libexec/PrintManager/PrintManagerHelper
```

## Security policy templates

These scripts do not install sudoers or polkit rules automatically. Install those templates manually after review:

```text
Packaging/sudoers.d/printmanager-helper.example
Packaging/polkit/com.nextspace.PrintManager.helper.policy.example
Packaging/polkit/printmanager-helper-pkexec-wrapper.example
```

## Safe dry-run validation

After installing the helper, validate the full helper command surface without changing CUPS:

```sh
make dryrun-helper
```

or directly:

```sh
Packaging/scripts/printmanager-helper-dryrun.sh
```

The dry-run mode validates arguments and prints the command that would be executed. It does not call `lpadmin`, `lp`, or `cancel` for real operations.


## Phase 51 install target correction

The top-level `install-helper` target installs the helper using `Packaging/scripts/printmanager-helper-install.sh` instead of invoking GNUstep Make's direct tool install rule. This avoids GNUstep's tool install path mismatch on NEXTSPACE where the compiled binary may be located under `obj/PrintManagerHelper.obj/PrintManagerHelper`.

Recommended sequence:

```sh
make helper-clean
make helper
sudo make install-helper
/usr/libexec/PrintManager/PrintManagerHelper --version
make validate-helper-hardening
```

Expected version after hardening: `PrintManagerHelper 0.2`.
