<p align="center">
  <img src="assets/logo.png" alt="Shifter logo" width="128" height="128" />
</p>

<h1 align="center">Shifter</h1>

Image visualizer for macOS, built as a lightweight alternative to the Photos app and native Finder / Preview viewing. Designed after the OG Windows Photo Viewer: open a file from Finder and easily **shift(er)** through the entire folder.

Written natively in Swift to avoid external dependencies and to be as fast as possible.

## What is the point of this app?

The built-in **Photos** app on macOS is great, but it only lets you view photos that have been imported into your library. If you just want to browse image files directly — for example from an external hard drive or a local folder — you'd first have to import them onto your Mac, or settle for the (pretty bad) image viewer built into Finder and Preview.

So I built Shifter for that exact reason: to make shifting through images you don't want to import into your Mac library fast and painless.

## Key Features

- **Instant folder browsing**: Open any image from Finder and immediately browse all media in the same folder with natural sorting (matching Finder).
- **Live Finder sync**: Delete, add, or rename files directly in Finder and Shifter updates the gallery in real time.
- **Zero external dependencies**: Written purely in Swift with native macOS frameworks (AppKit, ImageIO, AVKit, QuartzCore), with background preloading of adjacent images.
- **Supported formats**: JPG, PNG, HEIC/HEIF, WebP, animated GIF (plus animated WebP/APNG), TIFF, BMP, ICO, AVIF, RAW (DNG, CR2, CR3, NEF, ARW, etc.), SVG, and short video clips (MP4, MOV, M4V).
- **Classic control bar**: Fixed bottom toolbar with zoom, previous/next, slideshow/playback, 90° rotate left/right, flip, crop, resize, photo adjustments, filmstrip toggle, info overlay, Reveal in Finder, Copy, and Trash.
- **Quick Crop & Resize**: Interactive crop rectangle with aspect ratio presets (`Free`, `Original`, `1:1`, `4:3`, `16:9`, `3:2`) and a Paint-style resize dialog (pixels or percentage, lock aspect ratio, quick presets) — save either as a non-destructive copy or overwrite directly.
- **Apple Photos-style Adjustments & Red-Eye Removal**: Collapsible GPU-accelerated right sidebar (`A`) powered by CoreImage with Exposure, Brightness, Contrast, Highlights, Shadows, Saturation, Vibrance, Warmth, Tint, Hue, Sharpness, Noise Reduction, Vignette, Black & White, Auto-Enhance, Auto & click-to-fix Red-Eye removal, and hold-to-compare Original.
- **Custom Presets & Batch Apply**: Save any set of adjustments as reusable named presets (stored locally as JSON) and apply them to a batch of selected photos from the current folder (`B`) — export to a `Modificate/` subfolder, side-by-side `_edited` copies, or overwrite directly with live progress.
- **Safe deletion with Undo**: `⌫` or `⌘⌫` moves the file to the macOS Trash and advances to the next item; `⌘Z` immediately restores it from Trash.
- **Collapsible filmstrip**: Toggle the bottom thumbnail strip with `T` to quickly jump across large folders.
- **Slideshow mode**: Start/stop with `S` (or `Space` on images), with configurable intervals (`2s`, `3s`, `5s`, `10s`) in the menu bar.

## Keyboard Shortcuts

| Key | Action |
| --- | --- |
| `←` / `→` | Previous / next item |
| `Home` / `End` | First / last item |
| `F` / `Return` / Double-click | Toggle fullscreen |
| `Esc` | Stop slideshow, close edit/crop, or exit fullscreen |
| `+` / `-` / Mouse wheel / Pinch | Zoom in / out |
| `0` / `1` | Fit to window / Actual size (100%) |
| `R` / `L` (or `⌘]` / `⌘[`) | Rotate 90° clockwise / counter-clockwise |
| `H` / `V` | Flip horizontal / vertical |
| `C` | Crop image (interactive rectangle) |
| `E` | Resize image (pixels or percentage) |
| `A` | Toggle photo adjustments & presets sidebar |
| `B` | Batch apply preset to multiple photos |
| `⌘S` | Save rotation/flip to disk |
| `T` | Toggle bottom filmstrip |
| `I` | Cycle info overlay (compact / EXIF / hidden) |
| `Tab` | Hide/show UI bars (zen mode) |
| `S` / `Space` | Toggle slideshow (or play/pause on videos) |
| `M` | Mute/unmute video |
| `⌫` / `⌘⌫` | Move to Trash |
| `⌘Z` | Restore last trashed file |
| `⌘R` | Reveal in Finder |
| `⌘C` | Copy image to clipboard |
| `⌘O` | Open image, video, or folder |

## Build & Install

Requires only the macOS Command Line Tools (`swift`).

```bash
# Build the dist/Shifter.app bundle
make app

# Or build and install directly to /Applications/Shifter.app
make install
```

You can drag `dist/Shifter.app` into your Mac's **Applications** folder so it appears in Launchpad / App Library.

### Setting Shifter as the default image viewer in Finder

1. Select an image in Finder (e.g. `.jpg` or `.png`) and press `⌘I` (*Get Info*).
2. Under **Open with**, choose **Shifter.app**.
3. Click **Change All…** to always open that format with Shifter.

## Uninstall

You can cleanly uninstall Shifter using the included [uninstall script](scripts/uninstall.sh):

```bash
make uninstall
# or run the script directly:
./scripts/uninstall.sh
```

This quits Shifter if running, unregisters it from Finder's *Open With* menu, removes `Shifter.app` from `/Applications` (and `~/Applications`), and deletes its preferences, cache, and saved state in `~/Library` without touching any of your media files.


## License

Released under the [MIT License](LICENSE).
