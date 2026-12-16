# LiquidMetal2D-Demo

Part of [LiquidMetal2D](../README.md); builds against the engine in this repo through a local
package reference, so an engine change shows up here on the next build. No tag or version bump.

## Run

1. Open `../LiquidMetal2D.xcworkspace` (engine and demo together) or `LiquidMetal2D-Demo.xcodeproj`.
2. Pick the `LiquidMetal2D-Demo` scheme and a simulator, a device or My Mac.
3. Run. If Xcode asks, trust and enable the SwiftLint build plugin.

Or from the engine root:

```bash
SIM=$(xcrun simctl list devices available | grep -oE 'iPhone [0-9]+ Pro Max' | sort -V | tail -1)   # the newest Pro Max
xcodebuild -project Demo/LiquidMetal2D-Demo.xcodeproj -scheme LiquidMetal2D-Demo \
  -destination "platform=iOS Simulator,name=$SIM" -skipPackagePluginValidation build
```

Each scene shows one engine feature; `CLAUDE.md` lists them.
