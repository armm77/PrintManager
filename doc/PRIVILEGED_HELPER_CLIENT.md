# Privileged Helper Client Backend

`PMPrivilegedHelperClient` is the application-side bridge between `PrintManager.app` and the future privileged helper binary:

```text
/usr/libexec/PrintManager/PrintManagerHelper
```

The helper backend is disabled by default.

## Build modes

Safe mode, no CUPS writes:

```bash
make clean
make
```

Direct CUPS command backend:

```bash
make clean
make enable_cups_writes=yes cups_privilege=sudo
```

Helper backend with polkit/pkexec:

```bash
make clean
make enable_cups_writes=yes enable_helper_backend=yes cups_privilege=pkexec
```

Helper backend with sudo:

```bash
make clean
make enable_cups_writes=yes enable_helper_backend=yes cups_privilege=sudo
```

## Install helper manually

Build the helper:

```bash
cd Helpers/PrintManagerHelper
make clean
make
```

Install manually for testing:

```bash
sudo mkdir -p /usr/libexec/PrintManager
sudo cp obj/PrintManagerHelper /usr/libexec/PrintManager/PrintManagerHelper
sudo chmod 0755 /usr/libexec/PrintManager/PrintManagerHelper
```

Do not install it as setuid. Use sudoers or polkit/pkexec for authorization.
