/// Headless smoke + GPU windowed (GLFW + Vello) host for `sound-recorder`.
module sr.host;

import app_essentials;
import dew;
import dui;
import soundproc;
import soundproc.wasapi : enumerateInputDevices;
import sr.config;
import sr.model;
import sr.ui;
import sr.versioninfo;
import std.file : exists, mkdirRecurse, remove;
import std.format : format;
import std.path : buildPath;
import std.stdio : stderr, writeln;

void initSession(ref RecorderSession s) @trusted
{
    s.cfg = loadConfig();
    s.recorder = new AudioRecorder();
    s.player = new AudioPlayer();
    s.mics = enumerateInputDevices();
    s.folderPath = State!string(s.cfg.storageDir);
    s.cardGridView = State!bool(s.cfg.cardGridView);
    s.darkMode = State!bool(s.cfg.darkMode);
    s.autoCheckUpdates = State!bool(s.cfg.autoCheckUpdates);
    s.verboseLogging = State!bool(s.cfg.verboseLogging);

    BuildInfo bi;
    bi.appId = APP_ID;
    bi.appName = APP_NAME;
    bi.appVersion = APP_VERSION;
    bi.toolkit = "D + dui / dew / tgc + soundproc";
    bi.repoSlug = APP_REPO;
    bi.issuesUrl = "https://github.com/" ~ APP_REPO ~ "/issues";
    s.essentials = new AppEssentials(bi, s.cfg.verboseLogging);
}

void wireActions(ref RecorderSession s) @trusted
{
    auto sp = &s;

    void loadActiveWaveform()
    {
        auto it = sp.activeItem();
        if (it is null)
        {
            sp.studioBars = null;
            return;
        }
        sp.renameText = it.title;
        sp.renameEditing = false;
        sp.studioBars = toDuiBars(it.pyramid.query(160, sp.cfg.sliceMode, 0.0, sp.cfg.sliceSeconds));
        string err;
        if (!sp.player.loadFile(it.path, err))
            sp.statusMsg = "Could not load audio: " ~ err;
        else
            sp.statusMsg = format("Loaded %s (%s)", it.title, it.durationText);
    }

    sp.onRefresh = () @trusted {
        sp.mics = enumerateInputDevices();
        sp.items = scanRecordings(sp.cfg.storageDir, sp.cfg.sliceMode, sp.cfg.sliceSeconds, 48, true);
        if (sp.selectedIndex.value >= sp.items.length)
            sp.selectedIndex = 0;
        loadActiveWaveform();
        sp.bump();
    };

    sp.onApplyFolder = () @trusted {
        const nextDir = sp.folderPath.value;
        if (!nextDir.length)
            return;
        try { mkdirRecurse(nextDir); } catch (Exception) {}
        sp.cfg.storageDir = nextDir;
        saveConfig(sp.cfg);
        sp.onRefresh();
    };

    sp.onSelectRecording = (size_t idx) @trusted {
        if (idx >= sp.items.length)
            return;
        if (sp.player.isPlaying())
            sp.player.pause();
        sp.selectedIndex = idx;
        loadActiveWaveform();
        sp.bump();
    };

    sp.onRenameCommit = (string newTitle) @trusted {
        auto it = sp.activeItem();
        if (it is null)
            return;
        string err;
        if (!renameRecordingItem(*it, newTitle, sp.player, err))
            sp.statusMsg = "Rename failed: " ~ err;
        else
            sp.statusMsg = "Renamed to " ~ it.title;
        sp.renameText = it.title;
        sp.bump();
    };

    sp.onToggleRecord = () @trusted {
        if (sp.recorder.isRecording())
        {
            const outPath = nextRecordingPath(sp.cfg.storageDir, sp.cfg.saveFormat);
            AudioBuffer saved;
            string err;
            if (sp.recorder.stopAndSave(outPath, sp.cfg.saveFormat, saved, err))
            {
                sp.statusMsg = "Saved " ~ outPath;
                sp.items = scanRecordings(sp.cfg.storageDir, sp.cfg.sliceMode, sp.cfg.sliceSeconds, 48, true);
                sp.selectedIndex = 0;
                loadActiveWaveform();
            }
            else
            {
                sp.statusMsg = "Save failed: " ~ err;
            }
        }
        else
        {
            if (sp.player.isPlaying())
                sp.player.pause();
            string devId;
            if (sp.selectedMic.value < sp.mics.length)
                devId = sp.mics[sp.selectedMic.value].id;
            if (sp.recorder.start(devId))
                sp.statusMsg = "Recording...";
            else
                sp.statusMsg = "Failed to start recording.";
        }
        sp.bump();
    };

    sp.onTogglePlay = () @trusted {
        if (sp.player.isPlaying())
            sp.player.pause();
        else
            sp.player.play();
        sp.bump();
    };

    sp.onSkipStart = () @trusted {
        sp.player.seekSec(0.0);
        sp.bump();
    };

    sp.onCycleSpeed = () @trusted {
        static immutable float[5] speeds = [0.5f, 0.75f, 1.0f, 1.5f, 2.0f];
        const cur = sp.player.playbackSpeed();
        size_t next = 0;
        foreach (i, v; speeds)
        {
            if (v > cur + 0.05f)
            {
                next = i;
                break;
            }
        }
        sp.player.setPlaybackSpeed(speeds[next]);
        sp.bump();
    };

    sp.onAddMarker = () @trusted {
        auto it = sp.activeItem();
        if (it is null)
            return;
        const t = sp.player.positionSec();
        it.markers ~= RecordingMarker(t, format("Mark %d", it.markers.length + 1));
        saveMarkers(it.path, it.markers);
        sp.statusMsg = format("Added marker at %s", formatShortDuration(t));
        sp.bump();
    };

    sp.onToggleSliceMode = () @trusted {
        if (sp.cfg.sliceMode == SplSliceMode.fullDuration)
        {
            sp.cfg.sliceMode = SplSliceMode.fixedSlice;
            sp.cfg.sliceSeconds = 10.0;
        }
        else if (sp.cfg.sliceSeconds < 20.0)
            sp.cfg.sliceSeconds = 30.0;
        else if (sp.cfg.sliceSeconds < 50.0)
            sp.cfg.sliceSeconds = 60.0;
        else
            sp.cfg.sliceMode = SplSliceMode.fullDuration;

        saveConfig(sp.cfg);
        refreshPreviewBars(sp.items, sp.cfg.sliceMode, sp.cfg.sliceSeconds, 48);
        if (auto it = sp.activeItem())
            sp.studioBars = toDuiBars(it.pyramid.query(160, sp.cfg.sliceMode, 0.0, sp.cfg.sliceSeconds));
        sp.bump();
    };

    sp.onToggleFormat = () @trusted {
        sp.cfg.saveFormat = sp.cfg.saveFormat == AudioSaveFormat.m4a ? AudioSaveFormat.wav : AudioSaveFormat.m4a;
        saveConfig(sp.cfg);
        sp.bump();
    };

    sp.onNormalize = () @trusted {
        auto it = sp.activeItem();
        if (it is null)
            return;
        AudioBuffer buf;
        string err;
        if (!decodeAudioFile(it.path, buf, err))
        {
            sp.statusMsg = "Decode failed: " ~ err;
            return;
        }
        normalizePeak(buf.samples, -1.0f);
        sp.player.pause();
        const ok = isM4aPath(it.path) ? encodeM4aFile(it.path, buf, err) : encodeWavFile(it.path, buf, err);
        sp.statusMsg = ok ? "Normalized to -1.0 dBFS" : ("Normalize save failed: " ~ err);
        if (ok)
        {
            try { if (exists(waveformCachePath(it.path))) remove(waveformCachePath(it.path)); } catch (Exception) {}
            sp.onRefresh();
        }
    };

    sp.onTrimSilence = () @trusted {
        auto it = sp.activeItem();
        if (it is null)
            return;
        AudioBuffer buf;
        string err;
        if (!decodeAudioFile(it.path, buf, err))
        {
            sp.statusMsg = "Decode failed: " ~ err;
            return;
        }
        auto trimmed = trimSilence(buf.samples, buf.channels, buf.sampleRate, -42.0f, 0.08);
        if (!trimmed.length)
        {
            sp.statusMsg = "Recording appears completely silent; trim cancelled.";
            return;
        }
        buf.samples = trimmed;
        sp.player.pause();
        const ok = isM4aPath(it.path) ? encodeM4aFile(it.path, buf, err) : encodeWavFile(it.path, buf, err);
        sp.statusMsg = ok ? "Trimmed leading/trailing silence" : ("Trim save failed: " ~ err);
        if (ok)
        {
            try { if (exists(waveformCachePath(it.path))) remove(waveformCachePath(it.path)); } catch (Exception) {}
            sp.onRefresh();
        }
    };

    sp.onDeleteSelected = () @trusted {
        auto it = sp.activeItem();
        if (it is null)
            return;
        sp.player.stop();
        try
        {
            if (exists(it.path)) remove(it.path);
            if (exists(markerSidecarPath(it.path))) remove(markerSidecarPath(it.path));
            if (exists(waveformCachePath(it.path))) remove(waveformCachePath(it.path));
            sp.statusMsg = "Deleted " ~ it.title;
        }
        catch (Exception e)
        {
            sp.statusMsg = "Delete failed: " ~ e.msg;
        }
        sp.onRefresh();
    };

    sp.onRevealSelected = () @trusted {
        auto it = sp.activeItem();
        if (it is null)
            return;
        version (Windows)
        {
            import std.process : Config, spawnProcess;
            try { spawnProcess(["explorer.exe", "/select," ~ it.path], null, Config.suppressConsole); } catch (Exception) {}
        }
    };

    sp.onCheckUpdates = () @trusted {
        if (sp.essentials !is null)
            sp.essentials.checkForUpdates();
        sp.bump();
    };
    sp.onInstallUpdate = () @trusted {
        if (sp.essentials !is null)
            sp.essentials.installUpdate();
        sp.bump();
    };
    sp.onCopyDebug = () @trusted {
        if (sp.essentials !is null)
            sp.essentials.copyDebugInfo();
        sp.bump();
    };
    sp.onExportDebugDump = () @trusted {
        if (sp.essentials !is null)
        {
            auto p = sp.essentials.exportDebugDumpFile();
            sp.statusMsg = "Exported debug dump: " ~ p;
        }
        sp.bump();
    };
    sp.onOpenLogFile = () @trusted {
        if (sp.essentials !is null)
            sp.essentials.openLogFile();
    };
    sp.onOpenLogsFolder = () @trusted {
        if (sp.essentials !is null)
            sp.essentials.openLogsFolder();
    };
    sp.onToggleAutoCheck = (bool enabled) @trusted {
        sp.cfg.autoCheckUpdates = enabled;
        saveConfig(sp.cfg);
        if (sp.essentials !is null)
            sp.essentials.setAutoCheck(enabled);
    };
    sp.onToggleVerbose = (bool enabled) @trusted {
        sp.cfg.verboseLogging = enabled;
        saveConfig(sp.cfg);
        if (sp.essentials !is null)
            sp.essentials.setVerboseLogging(enabled);
    };
}

int runHeadlessSmoke() @trusted
{
    writeln(appVersionLine());
    RecorderSession s;
    initSession(s);
    wireActions(s);

    // Populate one synthetic item so grid + studio waveform both render in smoke test
    RecordingItem demo;
    demo.title = "Smoke Demo Recording";
    demo.dateText = "12/22/2026 at 1:00 AM";
    demo.durationText = "01:00";
    demo.durationSec = 60.0;
    demo.previewBars.length = 32;
    foreach (i, ref b; demo.previewBars)
        b = SplBarSample(cast(float)((i % 8) + 1) / 8f, 0.4f, -12f);
    s.items = [demo];
    s.studioBars = demo.previewBars;
    s.renameText = demo.title;

    DuiApp app;
    bindRecorderStates(app, s);
    s.onToggleTheme = () @trusted {
        s.darkMode = !s.darkMode.value;
        app.theme.setMode(s.darkMode.value ? ThemeMode.dark : ThemeMode.light);
        s.bump();
    };

    app.init((ref UiBuilder ui) { return buildRecorderRoot(s); }, new SoftwareBackend(1180, 760));
    app.theme.reset(ThemeMode.dark);
    app.dew.resize(1180, 760);
    app.frame();
    const darkCmds = app.dew.list.cmds.length;

    app.theme.reset(ThemeMode.light);
    s.darkMode = false;
    s.cardGridView = false;
    app.frame();
    const lightCmds = app.dew.list.cmds.length;

    s.activePage = 1;
    app.frame();
    const settingsCmds = app.dew.list.cmds.length;

    writeln("smoke OK: dark=", darkCmds, " light=", lightCmds, " settings=", settingsCmds, " mics=", s.mics.length);
    return (darkCmds > 10 && lightCmds > 10 && settingsCmds > 10) ? 0 : 1;
}

version (SrWindowed)
{
    import glfw3.api;
    import std.utf : encode;

    version (Windows)
    {
        import core.sys.windows.windows : GetModuleHandleA, HINSTANCE, HWND;
        extern (C) HWND glfwGetWin32Window(GLFWwindow* window);
    }

    private struct QueuedKey { int key; int act; int mods; }
    private struct WindowCallbackCtx
    {
        double scrollOx = 0, scrollOy = 0;
        bool hasScroll = false;
        uint[64] chars;
        size_t charCount = 0;
        QueuedKey[64] keys;
        size_t keyCount = 0;
    }

    private extern (C) void srScrollCb(GLFWwindow* w, double ox, double oy) nothrow @nogc
    {
        auto ctx = cast(WindowCallbackCtx*) glfwGetWindowUserPointer(w);
        if (ctx is null) return;
        ctx.scrollOx += ox;
        ctx.scrollOy += oy;
        ctx.hasScroll = true;
    }

    private extern (C) void srCharCb(GLFWwindow* w, uint codepoint) nothrow @nogc
    {
        auto ctx = cast(WindowCallbackCtx*) glfwGetWindowUserPointer(w);
        if (ctx is null || ctx.charCount >= ctx.chars.length) return;
        ctx.chars[ctx.charCount++] = codepoint;
    }

    private extern (C) void srKeyCb(GLFWwindow* w, int key, int scancode, int act, int mods) nothrow @nogc
    {
        auto ctx = cast(WindowCallbackCtx*) glfwGetWindowUserPointer(w);
        if (ctx is null || ctx.keyCount >= ctx.keys.length) return;
        ctx.keys[ctx.keyCount++] = QueuedKey(key, act, mods);
    }

    int runWindowedApp() @trusted
    {
        if (!glfwInit())
        {
            stderr.writeln("glfwInit failed");
            return 1;
        }
        scope (exit) glfwTerminate();

        glfwWindowHint(GLFW_CLIENT_API, GLFW_NO_API);
        enum int winW = 1200;
        enum int winH = 780;
        auto window = glfwCreateWindow(winW, winH, "Sound Recorder", null, null);
        if (window is null)
            return 1;
        scope (exit) glfwDestroyWindow(window);

        auto gpu = new VelloRenderBackend();
        version (Windows)
        {
            HWND hwnd = glfwGetWin32Window(window);
            gpu.attach(cast(void*) hwnd, cast(void*) GetModuleHandleA(null), winW, winH);
        }
        if (!gpu.attached)
            return 1;
        scope (exit) gpu.shutdown();

        RecorderSession s;
        initSession(s);
        wireActions(s);
        s.essentials.onRequestQuit = () @trusted {
            glfwSetWindowShouldClose(window, 1);
        };
        s.items = scanRecordings(s.cfg.storageDir, s.cfg.sliceMode, s.cfg.sliceSeconds, 48, true);
        if (s.items.length && s.onSelectRecording !is null)
            s.onSelectRecording(0);

        DuiApp app;
        bindRecorderStates(app, s);
        s.onToggleTheme = () @trusted {
            s.darkMode = !s.darkMode.value;
            s.cfg.darkMode = s.darkMode.value;
            saveConfig(s.cfg);
            app.theme.setMode(s.darkMode.value ? ThemeMode.dark : ThemeMode.light);
            s.bump();
        };

        app.init((ref UiBuilder ui) { return buildRecorderRoot(s); }, gpu);
        app.theme.reset(s.cfg.darkMode ? ThemeMode.dark : ThemeMode.light);

        WindowCallbackCtx cbCtx;
        glfwSetWindowUserPointer(window, &cbCtx);
        glfwSetScrollCallback(window, &srScrollCb);
        glfwSetCharCallback(window, &srCharCb);
        glfwSetKeyCallback(window, &srKeyCb);

        bool mouseWasDown = false;
        double lastMx = -1, lastMy = -1;
        while (!glfwWindowShouldClose(window))
        {
            glfwWaitEventsTimeout(0.033);
            int fw, fh;
            glfwGetFramebufferSize(window, &fw, &fh);
            if (fw <= 0 || fh <= 0)
                continue;
            float sx = 1f, sy = 1f;
            glfwGetWindowContentScale(window, &sx, &sy);
            app.dew.syncFromFramebuffer(fw, fh, ScaleFactor(sx, sy));
            s.windowWidth = app.dew.width;

            double mx = 0, my = 0;
            glfwGetCursorPos(window, &mx, &my);
            if (cbCtx.hasScroll)
            {
                WheelEvent wev;
                wev.x = cast(float) mx; wev.y = cast(float) my;
                wev.dx = cast(float)(cbCtx.scrollOx * 48.0);
                wev.dy = cast(float)(-cbCtx.scrollOy * 108.0);
                cbCtx.scrollOx = 0; cbCtx.scrollOy = 0; cbCtx.hasScroll = false;
                app.wheel(wev);
            }
            if (cbCtx.charCount > 0)
            {
                foreach (ci; 0 .. cbCtx.charCount)
                {
                    char[4] cbuf;
                    const n = encode(cbuf, cast(dchar) cbCtx.chars[ci]);
                    TextInputEvent tev;
                    tev.text = cbuf[0 .. n].idup;
                    app.textInput(tev);
                }
                cbCtx.charCount = 0;
            }
            if (cbCtx.keyCount > 0)
            {
                foreach (ki; 0 .. cbCtx.keyCount)
                {
                    const qk = cbCtx.keys[ki];
                    if (qk.act != GLFW_PRESS && qk.act != GLFW_REPEAT && qk.act != GLFW_RELEASE) continue;
                    string kname;
                    switch (qk.key)
                    {
                        case GLFW_KEY_ENTER: case GLFW_KEY_KP_ENTER: kname = "Enter"; break;
                        case GLFW_KEY_BACKSPACE: kname = "Backspace"; break;
                        case GLFW_KEY_ESCAPE: kname = "Escape"; break;
                        case GLFW_KEY_TAB: kname = "Tab"; break;
                        case GLFW_KEY_LEFT: kname = "ArrowLeft"; break;
                        case GLFW_KEY_RIGHT: kname = "ArrowRight"; break;
                        case GLFW_KEY_DELETE: kname = "Delete"; break;
                        case GLFW_KEY_SPACE: kname = "Space"; break;
                        default: continue;
                    }
                    KeyEvent kev;
                    kev.key = kname;
                    kev.phase = qk.act == GLFW_RELEASE ? KeyPhase.Up : KeyPhase.Down;
                    kev.shift = (qk.mods & GLFW_MOD_SHIFT) != 0;
                    kev.ctrl = (qk.mods & GLFW_MOD_CONTROL) != 0;
                    kev.alt = (qk.mods & GLFW_MOD_ALT) != 0;
                    kev.meta = (qk.mods & GLFW_MOD_SUPER) != 0;
                    app.key(kev);
                }
                cbCtx.keyCount = 0;
            }
            const down = glfwGetMouseButton(window, GLFW_MOUSE_BUTTON_LEFT) == GLFW_PRESS;
            if (down != mouseWasDown || mx != lastMx || my != lastMy)
            {
                PointerEvent ev;
                ev.x = cast(float) mx;
                ev.y = cast(float) my;
                ev.kind = PointerKind.Mouse;
                ev.phase = (down != mouseWasDown)
                    ? (down ? PointerPhase.Down : PointerPhase.Up)
                    : PointerPhase.Move;
                ev.button = PointerButton.Left;
                ev.pressed = down;
                ev.primary = true;
                app.pointer(ev);
                if (down != mouseWasDown)
                    app.requestRebuild();
            }
            mouseWasDown = down;
            lastMx = mx;
            lastMy = my;

            if (s.recorder.isRecording())
            {
                SplPoint[128] snap;
                const n = s.recorder.liveLevels.snapshot(snap[]);
                s.liveBars = toDuiBars(snap[0 .. n]);
                app.requestRebuild();
            }
            app.frame();
        }
        return 0;
    }
}
