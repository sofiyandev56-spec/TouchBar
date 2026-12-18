# TouchBar

A 100% local, open-source macOS menu bar utility built in pure Swift that turns your MacBook trackpad edges and corners into customizable hardware controls — with zero third-party dependencies, zero network access, and zero telemetry.

## Features

- **Edge Sliders & Corner Swipes** (all independently customizable):
  - **System Volume** (smooth CoreAudio or native 1/16 step keys)
  - **Screen Brightness** (DisplayServices + native step fallback)
  - **Keyboard Backlight** (CoreBrightness + native step fallback)
  - **Media Track Skip** (next/previous track)
  - **Vertical / Horizontal Scroll**
- **Corner Double-Tap Shortcuts** (all 4 corners independently configurable):
  - Mute / Unmute Audio
  - Play / Pause, Next Track, Previous Track
  - **Lock Screen**
  - **Sleep Display**
  - **Start Screen Saver**
  - **Toggle Dark Mode**
  - **Mission Control**, **Show Desktop**, **Applications / Launchpad**, **Screenshot Selection**
  - **Custom Keyboard Shortcut** (any key + `⌘ ⌥ ⌃ ⇧`)
- **Live Trackpad Visualizer**: See your real-time finger contacts on the trackpad diagram in Settings, test zones live, and click any edge or corner to configure it.
- **Ergonomics & Safety**:
  - **Cursor Freeze (Pointer Isolation)**: Keeps your mouse cursor still while sliding along an edge or corner.
  - **Modifier Guard**: Optionally require holding `Fn`, `⌥`, `⌃`, `⌘`, or `⇧` so resting fingers never trigger controls.
  - **Palm & Two-Finger Rejection**: Preserves normal two-finger scrolling and pinch-to-zoom.
  - **Fine Precision**: Hold `⇧ + ⌥` (or enable Always Precise) for 4× finer adjustments.
  - **Haptic Tick Feedback**: Customizable Off / Light / Medium / Strong Force Touch ticks.
- **Customizable HUD & Presets**:
  - Three HUD styles (`Floating Glass Pill`, `Classic HUD Card`, `Minimal Slim Bar`), 4 screen positions, and 7 accent themes.
  - Built-in presets (`Brink Edge Sliders`, `Corner Swipes`, `Left-Handed Swap`, `Minimal`) plus JSON import/export.

## Design

- **Liquid Glass HUD** (macOS 26+): a glass capsule shows the level while you slide, springs in, and fades out. The level bar follows your finger 1:1, with no easing lag. macOS 14–15 get a vibrant-material fallback with the same layout.
- **Settings window** uses the native sidebar layout, with a live trackpad map you can touch to test zones and click to edit them.
- **Menu bar panel** shows what each edge does right now, plus volume, display and keyboard sliders.

## Performance notes

- The pointer-hold event tap runs on its own high-priority thread, so the cursor never waits on the app's UI.
- The pointer is held from the first touch in a slide zone, so it doesn't twitch before the slide starts.
- Touch frames reach the UI through one coalesced main-queue hop. Hardware writes (CoreAudio, DisplayServices, CoreBrightness) run on a background queue and keep only the latest value.
- The live visualizer redraws only its finger layer. The zone buttons and the rest of Settings don't re-render at touch rate.

## Requirements

- macOS 14 or later. Liquid Glass needs macOS 26.
- A MacBook trackpad or Magic Trackpad.
- Swift 6 toolchain. The Command Line Tools are enough; Xcode isn't needed.

## Build & Package Locally

```bash
chmod +x scripts/build_app.sh
./scripts/build_app.sh
```

This creates:
- `dist/TouchBar.app` — Ready-to-run macOS app bundle (drag into `/Applications`)
- `dist/TouchBar-Installer.dmg` — Distributable `.dmg` installer
- `dist/TouchBar.zip` — Compressed `.app` archive

## First Launch & Permissions

1. Open `dist/TouchBar.app` (or drag it from `dist/TouchBar-Installer.dmg` into `/Applications`).
2. Look for the **TouchBar** icon in your macOS menu bar (and the Settings window opens automatically on first launch).
3. Grant **Accessibility** permission in **System Settings → Privacy & Security → Accessibility** so TouchBar can freeze the cursor during edge slides and send media/shortcut events.

> **Accessibility stops working after a rebuild?** macOS ties the permission to the app's code signature. `build_app.sh` signs with your Apple Development identity when you have one, so the permission survives rebuilds. With ad-hoc signing (`SIGN_IDENTITY=-`), remove TouchBar from the Accessibility list with − and add it again after each rebuild.

## License

MIT. See [LICENSE](LICENSE).
