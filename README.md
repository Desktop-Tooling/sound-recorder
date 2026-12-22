# sound-recorder

A modern Windows Sound Recorder replacement built in **D**, **Dew/DUI**, **soundproc**, and **tgc**.

## Highlights

- **Configurable storage folder:** Defaults to `A:\Documents\Sound recordings` if present (otherwise `%USERPROFILE%\Documents\Sound recordings`), persisted in `%APPDATA%\Desktop-Tooling\sound-recorder\config.kdl`.
- **Zero file-lock renaming:** Playback streams from decoded memory so renaming a recording never hits Windows "file in use" errors; `.markers.json` and `.wfcache` sidecars move atomically with retry backoff.
- **SPL / waveform card grid:** Browse recordings as a responsive card grid (`dui.grid.CardGrid` + `dui.waveform.SplGraphCard`) with cached volume-vs-time waveform previews, toggleable between **Full** duration and **Fixed slice** (`10s` / `30s` / `60s`), or switch to compact list view.
- **Studio waveform stage & transport bar:** Dark-studio mirrored waveform with timestamp ruler, playhead scrubber, clickable bookmark markers, circular crimson record button, tabular elapsed/total timer, live microphone selector, variable playback speed (`0.5x`–`2x`), peak normalize (`-1 dB`), silence trimming, and native Windows Media Foundation `.m4a` (AAC) + `.wav` encoding.
- **Standardized Settings → Updates & Diagnostics:** Powered by `dev-centr/app-essentials` + `dui.updates_diagnostics`, with rotating log startup banner and Light/Dark OS-synced themes.

## Build & Run

```powershell
dub test --compiler=ldc2
dub build --compiler=ldc2 --config=application
bin\sound-recorder.exe list --json
bin\sound-recorder.exe smoke
```

For the windowed GPU build:

```powershell
$env:VELLO_BRIDGE_DIR = "Z:\code\github.com\dlang-supplemental\vello-d\vello_bridge\target\release"
dub build --compiler=ldc2 --config=windowed
```

## License

MIT — see [`LICENSE`](LICENSE).
