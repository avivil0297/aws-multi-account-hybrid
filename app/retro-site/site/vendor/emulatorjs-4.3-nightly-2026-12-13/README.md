# EmulatorJS 4.3 snapshot for PSP (self-hosted)

> The binaries are not included in this repository. Download them as described below and check them with `SHA256SUMS`.
> Without them every system except PSP works.

Only the PSP system uses these files. Every other system loads EmulatorJS 4.2.3 from
`https://cdn.emulatorjs.org/4.2.3/data/` (see `EJS_CDN` in `../../app.js`).

## Why a self-hosted copy

The PPSSPP core in EmulatorJS 4.2.3 (core 2.0.2, built 2025-06) asks RetroArch for a desktop
OpenGL context. The web build only has OpenGL ES, so the request fails and PPSSPP falls back to
its **software renderer**: the PSP GPU is drawn by the CPU. It also forces the CPU interpreter and
is built without `-O3`. Measured on the test PC (i5-9400F + GTX 1650 SUPER, Chrome, a real
gameplay save state): **28-44% of real speed**, whatever the core options.

The EmulatorJS PPSSPP fork fixed this in May 2026 (OpenGL ES 3 hardware rendering, `-O3`, the faster
IR JIT CPU mode, frame pacing) and fixed save states on 2026-05-31. These fixes exist only in
the nightly channel. Same PC, same game and level: **100% speed at 60 FPS** with `vsync: "disabled"`.

| Channel on the CDN | Core | Result |
|---|---|---|
| `4.2.3` (= `stable`) | 2.0.2, software renderer | 28-44% speed |
| `4.3.0-pre` (pinned) | 2.0.3, built 2026-05-17 | fast, but **save state crashes** (`RuntimeError: null function`) |
| `nightly` | 2.0.3, built 2026-07-25 | fast, save and load work |

`nightly` cannot be pinned on the CDN: it changes in place (files republished on 2026-12-01 and
2026-12-04). A moving dependency in production can break the site with no change on our side,
so this folder is a frozen copy served by our own origin (same origin, so no CORS / COEP issues).
The folder name carries the snapshot date, so a new snapshot gets a new URL and no cache
(browser, CloudFront, EmulatorJS IndexedDB) can serve a mix of old and new files.

One request still goes to the CDN: the frontend's update check
(`https://cdn.emulatorjs.org/stable/data/version.json`, hard-coded). It only prints a console
message; if the CDN is down nothing breaks.

## What is here

Downloaded from `https://cdn.emulatorjs.org/nightly/data/` on 2026-12-13: exactly the files a
PSP session requests (checked in the browser's resource list).

| File | What it is |
|---|---|
| `loader.js`, `emulator.min.js`, `emulator.min.css` | EmulatorJS frontend `4.3.0-pre` (2026-12-01) |
| `version.json` | read by the frontend at start-up |
| `cores/ppsspp-thread-wasm.data` | PPSSPP libretro core 2.0.3 (threads build), 7z archive |
| `cores/ppsspp-assets.zip` | PPSSPP assets (fonts, shaders) |
| `cores/reports/ppsspp.json` | core metadata (`requireThreads`, `defaultWebGL2`) |
| `compression/extract7z.js`, `compression/extractzip.js` | unpack the core and zipped games |

`SHA256SUMS` lists the hash of every file. Check the copy with:

```bash
cd app/retro-site/site/vendor/emulatorjs-4.3-nightly-2026-12-13 && sha256sum -c SHA256SUMS
```

## Updating

1. Download the same files into a new folder named with the new date.
2. Regenerate `SHA256SUMS`, change the PSP path in `app.js`, test PSP (speed + save + load).
3. Delete the old folder.

## Licenses and source code

These are unmodified binaries of free software. Source code:

- EmulatorJS frontend: GPL-3.0, <https://github.com/EmulatorJS/EmulatorJS>
- PPSSPP core: GPL-2.0-or-later, <https://github.com/EmulatorJS/ppsspp> (fork of <https://github.com/hrydgard/ppsspp>)
- RetroArch (bundled in the core): GPL-3.0, <https://github.com/EmulatorJS/RetroArch>
