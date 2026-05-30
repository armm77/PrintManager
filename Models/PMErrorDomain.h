#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/*
 * PMErrorDomain.h
 * Centralized error domains and error codes for all PrintManager subsystems.
 *
 * Usage:
 *   [NSError errorWithDomain:PMPrinterManagerErrorDomain
 *                       code:PMPrinterErrorNameRequired
 *                   userInfo:@{NSLocalizedDescriptionKey: @"..."}];
 */

/* ------------------------------------------------------------------ */
#pragma mark - Error domains
/* ------------------------------------------------------------------ */

extern NSString * const PMPrinterManagerErrorDomain;
extern NSString * const PMQueueManagerErrorDomain;
extern NSString * const PMCommandRunnerErrorDomain;
extern NSString * const PMPrivilegedHelperClientErrorDomain;
extern NSString * const PMAuditLoggerErrorDomain;
extern NSString * const PMCUPSClientErrorDomain;
extern NSString * const PMHelperConnectionErrorDomain;


/* ------------------------------------------------------------------ */
#pragma mark - PMPrinterManager error codes
/* ------------------------------------------------------------------ */

typedef NS_ENUM(NSInteger, PMPrinterManagerError) {
    /** lpstat executable not found. */
    PMPrinterErrorLpstatNotFound        = 10,
    /** lpstat returned no usable output. */
    PMPrinterErrorLpstatNoOutput        = 11,
    /** lpinfo executable not found. */
    PMPrinterErrorLpinfoNotFound        = 12,

    /** Printer name is nil or empty. */
    PMPrinterErrorNameRequired          = 20,
    /** Printer name contains unsupported characters. */
    PMPrinterErrorNameInvalidCharacters = 21,
    /** Device URI is nil or empty. */
    PMPrinterErrorURIRequired           = 22,

    /** Write operations are disabled at compile time. */
    PMPrinterErrorWritesDisabled        = 30,
    /** Required CUPS command (lpadmin, etc.) was not found. */
    PMPrinterErrorCommandNotFound       = 31,
    /** No test page file found and temporary file could not be created. */
    PMPrinterErrorTestPageNotFound      = 32,
};


/* ------------------------------------------------------------------ */
#pragma mark - PMQueueManager error codes
/* ------------------------------------------------------------------ */

typedef NS_ENUM(NSInteger, PMQueueManagerError) {
    /** Job ID is nil or empty. */
    PMQueueErrorJobIDRequired           = 20,
    /** Job ID contains unsupported characters. */
    PMQueueErrorJobIDInvalidCharacters  = 21,

    /** Write operations are disabled at compile time. */
    PMQueueErrorWritesDisabled          = 30,
    /** Required CUPS queue command (cancel, lp, etc.) was not found. */
    PMQueueErrorCommandNotFound         = 31,

    /** CUPS command returned a non-zero exit status. Code is the exit status. */
    PMQueueErrorCommandFailed           = 1,
};


/* ------------------------------------------------------------------ */
#pragma mark - PMCommandRunner error codes
/* ------------------------------------------------------------------ */

typedef NS_ENUM(NSInteger, PMCommandRunnerError) {
    /** Launch path is nil or empty. */
    PMCommandRunnerErrorEmptyPath       = 1,
    /** NSTask threw an exception during launch. */
    PMCommandRunnerErrorLaunchException = 2,
    /** sudo(8) executable not found. */
    PMCommandRunnerErrorSudoNotFound    = 3,
    /** pkexec(1) executable not found. */
    PMCommandRunnerErrorPkexecNotFound  = 4,
};


/* ------------------------------------------------------------------ */
#pragma mark - PMPrivilegedHelperClient error codes
/* ------------------------------------------------------------------ */

typedef NS_ENUM(NSInteger, PMPrivilegedHelperClientError) {
    /** Helper executable not found or not executable. */
    PMHelperErrorNotFound               = 1,
    /** Helper returned a non-zero exit status. */
    PMHelperErrorCommandFailed          = 2,
};


/* ------------------------------------------------------------------ */
#pragma mark - PMAuditLogger error codes
/* ------------------------------------------------------------------ */

typedef NS_ENUM(NSInteger, PMAuditLoggerError) {
    /** Could not create log directory. */
    PMAuditLoggerErrorDirectoryCreate   = 1,
    /** Log file rotate failed. */
    PMAuditLoggerErrorRotateFailed      = 2,
    /** Log file write failed. */
    PMAuditLoggerErrorWriteFailed       = 3,
    /** Log file clear failed. */
    PMAuditLoggerErrorClearFailed       = 4,
    /** Log directory does not exist and auto-create was skipped. */
    PMAuditLoggerErrorDirectoryMissing  = 5,
    /** Log file open failed. */
    PMAuditLoggerErrorOpenFailed        = 6,
};

NS_ASSUME_NONNULL_END
