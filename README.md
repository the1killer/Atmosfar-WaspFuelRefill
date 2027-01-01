# Wasp Fuel Refilling Mod v1.0.0

Automatically refuels docked Fighter Wasps from the CloudCruiser's fuel reserves.

## Installation

1. Copy entire `WaspFuelRefill` folder to `UE4SS\Mods\`
2. Launch game
3. Done! Check console for `[WaspFuelRefill] Status: LOADED`

**Folder structure:**
```
UE4SS/Mods/WaspFuelRefill/
├── Scripts/main.lua
└── mods.txt
```

## What It Does

Automatically refuels docked Fighter Wasps from the CloudCruiser's fuel reserves. Runs every 0.5 seconds and rounds fuel UP to whole numbers.

## Configuration

Edit `main.lua`:

**Line 7:** `REFUEL_INTERVAL = 0.5`
- `0.1` = fast (more CPU)
- `0.5` = balanced (DEFAULT)
- `1.0+` = slow (less CPU)

**Line 8:** `ENABLE_DEBUG_LOGGING = true`
- `true` = show console logs
- `false` = silent operation

## Troubleshooting

**Mod not loading**
- Check console for LUA errors
- Verify file at: `UE4SS\Mods\WaspFuelRefill\Scripts\main.lua`

**Wasps not refueling**
- Confirm wasp is actually docked on pad
- Check CloudCruiser has fuel available
- Check console logs (enable `ENABLE_DEBUG_LOGGING`)

**Performance issues**
- Increase `REFUEL_INTERVAL` to 1.0 or higher

## Features

- ✓ Automatic detection of all landing pads (3+)
- ✓ Works with large and small landing pads
- ✓ Rounds fuel UP (always uses ceiling)
- ✓ Error handling with console logging
- ✓ Minimal CPU impact (~1-2ms per check)
