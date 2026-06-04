/*
   Project: PrintManager
   Module:  PMCUPSPathResolver
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/**
 * PMCUPSPathResolver
 *
 * Resolves filesystem paths to CUPS command-line tools by scanning the
 * standard install prefixes in priority order.  All methods are class
 * methods — no instance is required.
 *
 * Lookup order: /usr/bin  →  /usr/sbin  →  /bin  →  /usr/local/bin
 *               →  /usr/local/sbin  →  /usr/NextSpace/bin
 *
 * Returns nil when the executable cannot be found on the current system.
 *
 * POST-MIGRATION NOTE
 * ───────────────────
 * Most CUPS operations now go through PMCUPSClient (libcups direct API).
 * The only remaining subprocess caller is PMPrinterManager.runCUPSCommand:,
 * which is compiled only when PM_USE_PRIVILEGED_HELPER=0 (direct lpadmin
 * fallback for create/modify without the helper backend).
 *
 * Methods removed in this cleanup (no callers remaining):
 *   +lpstatPath, +lpinfoPath, +lpoptionsPath, +lpPath,
 *   +cupsenablePath, +cupsdisablePath,
 *   +cupsacceptPath, +cupsrejectPath, +cancelPath
 */
@interface PMCUPSPathResolver : NSObject

/**
 * Path to lpadmin(8) — add, modify, delete printers.
 * Retained for direct-CUPS fallback builds; the daemon backend issues
 * these operations through printmanagerd rather than this binary.
 */
+ (NSString *)lpadminPath;

NS_ASSUME_NONNULL_END
@end
