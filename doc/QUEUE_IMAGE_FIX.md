# Queue Pause/Continue Image Fix

The queue Pause/Continue button now loads `pause.tiff` and `continue.tiff` directly from the application resources instead of relying first on GNUstep's global `NSImage imageNamed:` cache.

This prevents the Continue state from reusing the Pause image stored in the GORM button cell.

Expected resource names:

- `Resources/pause.tiff`
- `Resources/continue.tiff`
- optional copies under `Resources/Queue.gorm/`

The generated ZIP intentionally excludes `Resources/` and all `.gorm` files.
