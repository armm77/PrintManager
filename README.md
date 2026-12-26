# PrintManager

A printer manager for [NEXTSPACE](https://github.com/trunkmaster/nextspace),
after the one of OPENSTEP. It is a GNUstep front end for CUPS, for Linux and
FreeBSD.

- List of printers with their state, updated on its own.
- Find the printers of the network and those connected to the computer.
- Create printers over IPP, JetDirect and the other protocols of CUPS, or with
  any address, such as those of USB; modify and delete them.
- Driver, paper size, resolution, two-sided printing and media source.
- Print queue: state, owner, pages, paper and size of each job; pause, resume
  and delete them.
- [Test page](doc/TEST_PAGE.md) of its own.
- Log of the administrative operations, and diagnostics.
- In English and Spanish.

It has two parts: the application, which any user runs, and `printmanagerd`, a
small service that runs as root and makes the changes in CUPS.

## Screenshots

![The list of printers](Screenshots/Printers.png)

![The print queue of a printer](Screenshots/Queue.png)

![Creating a printer](Screenshots/Create.png)

![Modifying a printer](Screenshots/Modify.png)

## Requirements

- GNUstep with ARC (clang and libobjc2), as NEXTSPACE has, and libdispatch.
- CUPS 2 and its development files.
- `cups-filters`, to print text, images or PDF. The test page needs it only if
  the printer does not take PostScript.
- On Linux, `avahi-daemon`, to find the printers that announce themselves with
  Bonjour. Those that answer over SNMP are found without it.

Fedora:

```sh
sudo dnf install cups cups-devel cups-filters cups-filters-driverless avahi nss-mdns
sudo systemctl enable --now cups avahi-daemon
```

Debian:

```sh
sudo apt install cups libcups2-dev cups-filters cups-filters-core-drivers \
    avahi-daemon libnss-mdns
sudo systemctl enable --now cups avahi-daemon
```

FreeBSD:

```sh
sudo pkg install cups cups-filters
sudo sysrc cupsd_enable=YES
sudo service cupsd start
```

## Building

This builds the application and the service. On FreeBSD use `gmake` instead of
`make`:

```sh
make
```

If `make` says that `pl2link` or another tool of GNUstep is not found, the
terminal lacks the environment of NEXTSPACE. Load it and build again:

```sh
. /etc/profile.d/nextspace.sh
```

After updating the sources, build again and reinstall the service.

## Installing

The application runs from where it is built, with
`openapp ./PrintManager.app`, or can be installed with `sudo make install`.

Without the service it lists printers and prints, but cannot administer them. To
install it and let a user administer printers:

```sh
sudo Packaging/scripts/printmanager-install-daemon.sh
sudo usermod -aG lpadmin USER         # Linux
sudo pw groupmod lpadmin -m USER      # FreeBSD
```

The script creates the `lpadmin` group if it does not exist, and starts the
service now and with the system. **The user must log out and back in**: sessions
that were already open, those of `ssh` and `tmux` included, do not get the new
group. Then, as that user:

```sh
Packaging/scripts/printmanager-verify-daemon.sh
```

| | Linux (systemd) | FreeBSD (rc) |
|---|---|---|
| Program | `/usr/libexec/PrintManager/printmanagerd` | `/usr/local/libexec/PrintManager/printmanagerd` |
| Service | `/etc/systemd/system/printmanagerd.service` | `/usr/local/etc/rc.d/printmanagerd` |
| Socket | `/run/printmanager/cups.sock` | `/var/run/printmanager/cups.sock` |
| CUPS | `/etc/cups` | `/usr/local/etc/cups` |
| Messages | `journalctl -u printmanagerd` | `grep printmanagerd /var/log/messages` |

These paths are in `Helpers/printmanagerd/PMPlatform.h` for the code and in
`Packaging/scripts/printmanager-platform.sh` for the scripts.

To stop the service, or to uninstall it:

```sh
sudo Packaging/scripts/printmanager-rollback-daemon.sh
sudo Packaging/scripts/printmanager-rollback-daemon.sh --remove
```

## Creating a printer

- **Name** — CUPS does not take spaces in it: "HP Laser" becomes `HP_Laser`, and
  the name as typed is kept as the description if that is empty.
- **Model** — for a PostScript printer, "Generic PostScript Printer" is enough.
- **Found** — choosing a printer fills in the rest. One that announces itself in
  several ways is there more than once: any of them will do.
- **Paper Size** — "Automatic" asks the printer, over IPP, also if it is used with
  JetDirect or LPD. If it does not answer, as with those of USB, the size is that
  of the driver, almost always Letter: choose it by hand.
- On Linux, CUPS makes a "driverless" driver by asking the printer, so creating
  one with it takes some 4 seconds.
- The list only has the printers that somebody has created. Those that Linux
  detects by itself, which `lpstat -e` shows, are in *Found*.
- **A deleted printer comes back** — on Debian, `cups-browsed` creates the
  printers that it sees on the network, and creates them again if they are
  deleted. Their address starts with `implicitclass:`. To have only those that you
  create, stop it, and delete the printer once more if it is still there:

  ```sh
  sudo systemctl disable --now cups-browsed
  ```

  *Found* does not need it.

## Security

The application never gains privileges: there is no setuid program, `sudo` nor
`pkexec`. It reads from CUPS, prints and handles the jobs directly, as the user
who runs it; what needs an administrator it asks of `printmanagerd`:

```
PrintManager (user)                              printmanagerd (root)
  PMPrinterManager
  PMPrivilegedHelperClient
  PMHelperConnection ── JSON, Unix socket ──▶  who is calling?
                        root:lpadmin, 0660     is the request valid?
                                               libcups
```

- **Who is calling** — the kernel says it (`SO_PEERCRED` on Linux,
  `getpeereid()` on FreeBSD). Only root and the users of `lpadmin` are served.
- **Validation** — the service checks every request again: names, addresses,
  types and options.
- **Log** — the application writes the operations in
  `~/Library/Logs/PrintManager/admin-operations.log`; they can be seen in the
  Security menu.

## Source code

Objective-C with ARC, organized as MVC.

```
Controllers/
  PrintManagerController      Application delegate: menu, security and log
  PMOperationCoordinator      Permission and log of each operation, alerts
  PMPrintersController        Printers window
  PMQueueController           Queue window
  PMPrinterFormController     What Create and Modify share
  PMCreatePrinterController   Create window
  PMModifyPrinterController   Modify window
  PMTableSetup                Columns of the tables
  PMWindow                    Opens the windows in the middle of the screen
  PMLocalization              Translation of the windows and the states

Managers/
  PMCUPSClient                Access to CUPS, through libcups
  PMPrinterManager            Operations on printers
  PMQueueManager              Operations on jobs
  PMModelCatalog              List of drivers, kept in a cache
  PMTestPage                  Test page
  PMPrivilegedHelperClient    Requests to printmanagerd
  PMHelperConnection          Its socket
  PMSecurityManager           Whether the user can administer printers
  PMAuditLogger               Log of operations
  PMDiagnosticsManager        Diagnostics

Models/
  PMPrinter, PMPrintJob       A printer and a job
  PMDeviceURI                 Address of a printer
  PMFoundPrinter              A printer that the search has found
  PMDriver, PMPaperSize       A driver and a paper size
  PMErrorDomain               Error codes

Helpers/printmanagerd/        The service
Packaging/scripts/            Its installation, check and tests
Resources/                    Windows (.gorm), images and test page
Screenshots/                  Images of this file
```

- CUPS is always used through libcups: no commands such as `lpstat` are run.
- What takes time goes in the background. The printer list is refreshed every 3
  seconds, and the table changes only if the list does.
- *Create* asks the service for the printers that CUPS finds: those that answer
  over SNMP, by USB and, if `avahi-daemon` is running, over Bonjour. It takes up
  to 10 seconds, and the window may be used meanwhile.
- The options of the driver are written as defaults of the printer's PPD, as
  `lpadmin` does, and also in `lpoptions`.

### Windows and languages

Each window is a single `.gorm` file in English, whose owner is the controller of
the same name. Its texts are translated when it is loaded, with
`<Language>.lproj/Windows.strings`; those of the code are in
`Localizable.strings`. To add a language, create its `.lproj` folder with both
files and add it to `PrintManager_LANGUAGES` in the `GNUmakefile`. The replies of
`printmanagerd`, the diagnostics and the names of the drivers are not translated.

### Tests

With the service running, as a user of `lpadmin`, `make test-security` tests it.
It creates a printer in CUPS, makes it the default one and deletes it: choose
your default printer again afterwards.

## License

GNU General Public License, version 2 or later: see [LICENSE](LICENSE).
Copyright (C) 2020-2026 Andres Morales.
