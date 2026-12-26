/* PMPlatform.h
 *
 * Copyright (C) 2026 Andres Morales
 *
 * This program is free software; you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; either version 2 of the License, or
 * (at your option) any later version.
 *
 * Where each system keeps CUPS and printmanagerd, and the commands the user
 * is told to run. The only place with these paths in the Objective-C code,
 * shared by the app and the daemon; Packaging/scripts/printmanager-platform.sh
 * is its equivalent for the scripts, and both must agree.
 *
 * They are C strings: write @PM_CUPS_CONFDIR "/ppd" for an NSString.
 * Each one can be replaced when compiling, with -DPM_CUPS_CONFDIR='"…"'.
 */

#ifndef PM_PLATFORM_H
#define PM_PLATFORM_H

#if defined(__FreeBSD__) || defined(__DragonFly__)
#  define PM_DEFAULT_CONFDIR     "/usr/local/etc/cups"
#  define PM_DEFAULT_DATADIR     "/usr/local/share/cups"
#  define PM_DEFAULT_LIBEXECDIR  "/usr/local/libexec/PrintManager"
#  define PM_DEFAULT_RUNDIR      "/var/run/printmanager"
#  define PM_START_COMMAND       "sudo service printmanagerd start"
#  define PM_STATUS_COMMAND      "service printmanagerd status"
#  define PM_ADD_USER_COMMAND    "sudo pw groupmod lpadmin -m"
#else
#  define PM_DEFAULT_CONFDIR     "/etc/cups"
#  define PM_DEFAULT_DATADIR     "/usr/share/cups"
#  define PM_DEFAULT_LIBEXECDIR  "/usr/libexec/PrintManager"
#  define PM_DEFAULT_RUNDIR      "/run/printmanager"
#  define PM_START_COMMAND       "sudo systemctl start printmanagerd"
#  define PM_STATUS_COMMAND      "systemctl status printmanagerd"
#  define PM_ADD_USER_COMMAND    "sudo usermod -aG lpadmin"
#endif

/* CUPS: ppd/ and lpoptions; and data/, with the test pages. */
#ifndef PM_CUPS_CONFDIR
#  define PM_CUPS_CONFDIR  PM_DEFAULT_CONFDIR
#endif
#ifndef PM_CUPS_DATADIR
#  define PM_CUPS_DATADIR  PM_DEFAULT_DATADIR
#endif

/* printmanagerd: the program and the directory of its socket. */
#ifndef PM_LIBEXECDIR
#  define PM_LIBEXECDIR    PM_DEFAULT_LIBEXECDIR
#endif
#ifndef PM_RUNDIR
#  define PM_RUNDIR        PM_DEFAULT_RUNDIR
#endif
#define PM_DAEMON_PATH     PM_LIBEXECDIR "/printmanagerd"

#endif /* PM_PLATFORM_H */
