# PrintManagerHelper

`PrintManagerHelper` is a small privileged command helper prepared for the future architecture of PrintManager.

The main application should remain unprivileged. Operations that modify CUPS can later be routed through this helper and authorized by sudo/polkit.

Currently the helper is **not activated automatically** by the application. It is provided as a safe, argument-validating foundation for the next phase.

## Supported actions

```bash
PrintManagerHelper --version
PrintManagerHelper --self-test
PrintManagerHelper create-printer --name NAME --uri URI [--model MODEL] [--location TEXT] [--description TEXT]
PrintManagerHelper modify-printer --name NAME [--uri URI] [--model MODEL] [--location TEXT] [--description TEXT]
PrintManagerHelper print-test-page --name NAME --file PATH
PrintManagerHelper delete-job --job JOBID
PrintManagerHelper hold-job --job JOBID
PrintManagerHelper resume-job --job JOBID
```

## Build

```bash
cd Helpers/PrintManagerHelper
make clean
make
```

## Install target

The helper makefile installs to:

```text
/usr/libexec/PrintManager/PrintManagerHelper
```

Do not install it as setuid. Prefer polkit/pkexec authorization.

## Dry-run validation

The helper supports a safe dry-run mode. It validates arguments and prints the CUPS command that would be executed, but it does not modify CUPS:

```sh
/usr/libexec/PrintManager/PrintManagerHelper --dry-run create-printer \
  --name TEST_PRINTMANAGER \
  --uri socket://192.0.2.10:9100 \
  --model everywhere
```

From the project root, after installing the helper:

```sh
make dryrun-helper
```

This is useful before enabling `enable_helper_backend=yes` in the main application.
