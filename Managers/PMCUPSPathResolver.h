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
 * Used only in the #if !PM_USE_PRIVILEGED_HELPER fallback path
 * of PMPrinterManager createPrinterWithName: and modifyPrinterWithName:.
 */
+ (NSString *)lpadminPath;

NS_ASSUME_NONNULL_END
@end
