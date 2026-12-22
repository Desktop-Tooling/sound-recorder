/// DUI layout for `sound-recorder`: mirrors Windows Sound Recorder dark studio + SPL card grid + Updates & Diagnostics.
module sr.ui;

import app_essentials;
import dew;
import dui;
import soundproc;
import sr.config;
import sr.model;
import sr.versioninfo;
import std.format : format;

struct RecorderSession
{
    RecorderConfig cfg;
    RecordingItem[] items;
    AudioDeviceInfo[] mics;
    AudioRecorder recorder;
    AudioPlayer player;
    AppEssentials essentials;

    State!size_t selectedIndex;
    State!size_t activePage; // 0 = Library + Studio, 1 = Settings (Updates & Diagnostics)
    State!bool cardGridView;
    State!bool darkMode;
    State!string folderPath;
    State!string renameText;
    State!bool renameEditing;
    State!bool micMenuOpen;
    State!size_t selectedMic;
    State!bool autoCheckUpdates;
    State!bool verboseLogging;
    State!string statusMsg;
    State!string searchQuery;
    State!ulong rev;

    float windowWidth = 1180f;
    SplBarSample[] studioBars;
    SplBarSample[] liveBars;

    void bump() @safe
    {
        rev = rev.value + 1;
    }

    RecordingItem* activeItem() @trusted
    {
        const idx = selectedIndex.value;
        if (idx >= items.length)
            return null;
        return &items[idx];
    }

    void delegate() @safe onRefresh;
    void delegate() @safe onApplyFolder;
    void delegate() @safe onToggleRecord;
    void delegate() @safe onTogglePlay;
    void delegate() @safe onSkipStart;
    void delegate() @safe onCycleSpeed;
    void delegate() @safe onAddMarker;
    void delegate() @safe onToggleSliceMode;
    void delegate() @safe onToggleFormat;
    void delegate() @safe onNormalize;
    void delegate() @safe onTrimSilence;
    void delegate() @safe onDeleteSelected;
    void delegate() @safe onRevealSelected;
    void delegate(string) @safe onRenameCommit;
    void delegate(size_t) @safe onSelectRecording;
    void delegate() @safe onToggleTheme;
    void delegate() @safe onCheckUpdates;
    void delegate() @safe onInstallUpdate;
    void delegate() @safe onCopyDebug;
    void delegate() @safe onExportDebugDump;
    void delegate() @safe onOpenLogFile;
    void delegate() @safe onOpenLogsFolder;
    void delegate(bool) @safe onToggleAutoCheck;
    void delegate(bool) @safe onToggleVerbose;
}

void bindRecorderStates(ref DuiApp app, ref RecorderSession s) @trusted
{
    app.bind(s.selectedIndex);
    app.bind(s.activePage);
    app.bind(s.cardGridView);
    app.bind(s.darkMode);
    app.bind(s.folderPath);
    app.bind(s.renameText);
    app.bind(s.renameEditing);
    app.bind(s.micMenuOpen);
    app.bind(s.selectedMic);
    app.bind(s.autoCheckUpdates);
    app.bind(s.verboseLogging);
    app.bind(s.statusMsg);
    app.bind(s.searchQuery);
    app.bind(s.rev);
}

private ClickHandler makeSelectRecHandler(RecorderSession* sp, size_t idx) @trusted
{
    return () @trusted {
        if (sp.onSelectRecording !is null)
            sp.onSelectRecording(idx);
    };
}

private Widget buildTopBar(ref RecorderSession s) @trusted
{
    auto sp = &s;
    const isSettings = s.activePage.value == 1;
    const sliceLabel = s.cfg.sliceMode == SplSliceMode.fixedSlice
        ? format("Slice: %.0fs", s.cfg.sliceSeconds)
        : "Slice: Full";

    return hintSurface(
        HStack(
            VectorIcon(lucideSlidersHorizontal(), 18),
            Label(APP_NAME, LabelStyle.headline),
            Container().width(8).height(1),
            StyledButton(isSettings ? "Studio" : "Library", isSettings ? ButtonVariant.plain : ButtonVariant.secondary,
                () @trusted { sp.activePage = 0; }),
            StyledButton(s.cardGridView.value ? "Grid" : "List", ButtonVariant.bordered,
                () @trusted {
                    sp.cardGridView = !sp.cardGridView.value;
                    sp.cfg.cardGridView = sp.cardGridView.value;
                    saveConfig(sp.cfg);
                    sp.bump();
                }),
            StyledButton(sliceLabel, ButtonVariant.bordered, sp.onToggleSliceMode),
            StyledButton("Refresh", ButtonVariant.plain, sp.onRefresh),
            Spacer(),
            Badge(s.cfg.saveFormat == AudioSaveFormat.wav ? "WAV" : "M4A", BadgeVariant.outline),
            ThemeToggleButton(s.darkMode.value, sp.onToggleTheme),
            StyledButton("Settings", isSettings ? ButtonVariant.secondary : ButtonVariant.plain,
                () @trusted { sp.activePage = 1; })
        )
        .spacing(6)
        .paddingXY(12, 6)
        .width(Length.percent(100))
        .height(StandardTopBarHeight)
        .alignItems(AlignItems.Center),
        SurfaceRole.toolbar, true
    );
}

private Widget buildFolderStrip(ref RecorderSession s) @trusted
{
    auto sp = &s;
    return hintSurface(
        HStack(
            Label("Folder:", LabelStyle.secondary),
            boundTextField(s.folderPath, "Recordings folder...", sp.onApplyFolder).flexGrow(1).height(28f),
            StyledButton("Apply", ButtonVariant.secondary, sp.onApplyFolder),
            Label(format("%d clips", s.items.length), LabelStyle.tertiary)
        )
        .spacing(8)
        .paddingXY(12, 6)
        .width(Length.percent(100))
        .alignItems(AlignItems.Center),
        SurfaceRole.sidebar, false
    );
}

private Widget buildLibraryPane(ref RecorderSession s, bool fullGrid) @trusted
{
    auto sp = &s;
    Widget[] cards;
    const query = s.searchQuery.value;
    foreach (idx, ref it; s.items)
    {
        if (query.length)
        {
            import std.string : indexOf, toLower;
            if (it.title.toLower.indexOf(query.toLower) < 0)
                continue;
        }
        const isSel = idx == s.selectedIndex.value;
        cards ~= SplGraphCard(
            it.title,
            it.dateText,
            it.durationText,
            it.previewBars,
            isSel,
            makeSelectRecHandler(sp, idx),
            !fullGrid
        );
    }

    Widget listBody;
    if (!cards.length)
    {
        listBody = Card(
            Label("No recordings found", LabelStyle.headline),
            Label("Click Record below or point Folder to an existing directory.", LabelStyle.secondary).wrap(true)
        );
    }
    else if (fullGrid)
    {
        listBody = CardGrid(cards, s.windowWidth - 40f, 230f, 12f);
    }
    else
    {
        listBody = VStack(cards).spacing(6).width(Length.percent(100)).alignItems(AlignItems.Stretch);
    }

    return VStack(
        SearchField(s.searchQuery, "Filter recordings..."),
        ScrollView(listBody).flexGrow(1).width(Length.percent(100))
    ).spacing(8).padding(10).width(fullGrid ? Length.percent(100) : Length.px(320f)).alignItems(AlignItems.Stretch);
}

private Widget buildStudioStage(ref RecorderSession s) @trusted
{
    auto it = s.activeItem();
    const bool isRec = s.recorder !is null && s.recorder.isRecording();

    Widget header;
    if (isRec)
    {
        header = HStack(
            Badge("RECORDING", BadgeVariant.destructive),
            Label("Live input SPL trace", LabelStyle.title2),
            Spacer()
        ).spacing(10).width(Length.percent(100)).alignItems(AlignItems.Center);
    }
    else if (it !is null)
    {
        header = HStack(
            InlineRenameTitle(s.renameText, s.renameEditing, s.onRenameCommit),
            Spacer(),
            StyledButton("Normalize", ButtonVariant.bordered, s.onNormalize),
            StyledButton("Trim", ButtonVariant.bordered, s.onTrimSilence),
            StyledButton("Reveal", ButtonVariant.plain, s.onRevealSelected),
            StyledButton("Delete", ButtonVariant.destructive, s.onDeleteSelected)
        ).spacing(6).width(Length.percent(100)).alignItems(AlignItems.Center);
    }
    else
    {
        header = Label("Select a recording or start recording below", LabelStyle.title2);
    }

    WaveformConfig wcfg;
    wcfg.mirrored = true;
    wcfg.showRuler = true;
    wcfg.recording = isRec;
    wcfg.barWidth = 2.5f;
    wcfg.barGap = 1.5f;
    wcfg.heightPx = 220f;
    if (isRec)
    {
        wcfg.durationSec = s.recorder.elapsedSec();
        wcfg.playheadSec = wcfg.durationSec;
    }
    else if (it !is null)
    {
        wcfg.durationSec = it.durationSec;
        wcfg.playheadSec = s.player !is null ? s.player.positionSec() : 0.0;
    }

    const(SplBarSample)[] bars = isRec ? s.liveBars : s.studioBars;
    const(WaveformMarker)[] mks = (!isRec && it !is null) ? toDuiMarkers(it.markers) : null;

    auto waveCard = hintSurface(
        VStack(WaveformView(bars, wcfg, mks))
            .padding(14)
            .width(Length.percent(100)),
        SurfaceRole.card,
        true,
        10f
    );

    Widget statusLine = s.statusMsg.value.length
        ? Label(s.statusMsg.value, LabelStyle.secondary)
        : Label(it !is null ? format("%u Hz · %d ch · %.2f MB", it.sampleRate, it.channels, cast(double) it.fileSize / 1_048_576.0) : "", LabelStyle.tertiary);

    return VStack(
        header,
        waveCard,
        statusLine
    ).spacing(12).padding(16).flexGrow(1).width(Length.percent(100)).alignItems(AlignItems.Stretch);
}

private Widget buildTransportBar(ref RecorderSession s) @trusted
{
    const bool isRec = s.recorder !is null && s.recorder.isRecording();
    const bool isPlay = s.player !is null && s.player.isPlaying();
    const double curSec = isRec ? s.recorder.elapsedSec() : (s.player !is null ? s.player.positionSec() : 0.0);
    auto it = s.activeItem();
    const double totSec = isRec ? curSec : (it !is null ? it.durationSec : 0.0);
    const float spd = s.player !is null ? s.player.playbackSpeed() : 1.0f;

    const(char)[][] micNames;
    foreach (ref m; s.mics)
        micNames ~= m.name;
    if (!micNames.length)
        micNames = ["Default Microphone"];

    return hintSurface(
        HStack(
            HStack(
                VectorIcon(lucideSlidersHorizontal(), 14),
                ComboBox(micNames, s.selectedMic, s.micMenuOpen, "Microphone")
            ).spacing(6).width(230f).alignItems(AlignItems.Center),
            Spacer(),
            RecordButton(isRec, s.onToggleRecord, 44f),
            Label(format("%s / %s", formatTimerMs(curSec), formatShortDuration(totSec)), LabelStyle.headline),
            StyledButton(isPlay ? "Pause" : "Play", ButtonVariant.secondary, s.onTogglePlay, isRec || it is null),
            StyledButton("|<", ButtonVariant.plain, s.onSkipStart, isRec || it is null),
            Spacer(),
            StyledButton(format("%.2gx", spd), ButtonVariant.bordered, s.onCycleSpeed),
            StyledButton("Mark", ButtonVariant.bordered, s.onAddMarker, isRec || it is null),
            StyledButton(s.cfg.saveFormat == AudioSaveFormat.wav ? "WAV" : "M4A", ButtonVariant.plain, s.onToggleFormat)
        )
        .spacing(10)
        .paddingXY(14, 10)
        .width(Length.percent(100))
        .alignItems(AlignItems.Center),
        SurfaceRole.toolbar, true
    );
}

private Widget buildSettingsPage(ref RecorderSession s) @trusted
{
    UpdatesDiagnosticsModel dm;
    dm.appName = APP_NAME;
    dm.currentVersion = APP_VERSION;
    dm.buildId = APP_VERSION;
    dm.toolkit = "dui / dew + soundproc";
    dm.daemonStatus = "standalone";
    if (s.essentials !is null)
    {
        auto snap = s.essentials.snapshot();
        dm.installChannel = snap.installChannel;
        dm.updatePolicy = snap.updatePolicy;
        dm.updateStatus = snap.updateStatus;
        dm.statusMessage = snap.statusMessage;
        dm.latestVersion = snap.latestVersion;
        dm.managedCommand = snap.managedCommand;
        dm.releaseNotesUrl = snap.releaseNotesUrl;
        dm.canApply = snap.canApply;
        dm.busy = snap.busy;
        dm.osVersion = snap.osVersion;
        dm.configDir = snap.configDir;
        dm.dataDir = snap.dataDir;
        dm.executablePath = snap.executablePath;
        dm.logFilePath = snap.logFilePath;
        dm.logsDir = snap.logsDir;
        dm.debugPreview = snap.debugReportMarkdown;
    }
    UpdatesDiagnosticsActions acts;
    acts.onCheckForUpdates = s.onCheckUpdates;
    acts.onInstallUpdate = s.onInstallUpdate;
    acts.onCopyDebugInfo = s.onCopyDebug;
    acts.onExportDebugDump = s.onExportDebugDump;
    acts.onOpenLogFile = s.onOpenLogFile;
    acts.onOpenLogsFolder = s.onOpenLogsFolder;

    return ScrollView(
        VStack(
            PageHeader("Updates & Diagnostics", "Version checks, redacted debug summary, and rotating application logs."),
            UpdatesDiagnosticsSection(dm, acts, s.autoCheckUpdates, s.verboseLogging)
        ).spacing(14).padding(20).width(Length.percent(100)).alignItems(AlignItems.Stretch)
    ).flexGrow(1).width(Length.percent(100));
}

Widget buildRecorderRoot(ref RecorderSession s) @trusted
{
    Widget mainBody;
    if (s.activePage.value == 1)
    {
        mainBody = buildSettingsPage(s);
    }
    else if (s.cardGridView.value)
    {
        mainBody = VStack(
            buildFolderStrip(s),
            buildStudioStage(s),
            Separator(false),
            buildLibraryPane(s, true).flexGrow(1)
        ).spacing(0).flexGrow(1).width(Length.percent(100)).alignItems(AlignItems.Stretch);
    }
    else
    {
        mainBody = VStack(
            buildFolderStrip(s),
            SplitView(buildLibraryPane(s, false), buildStudioStage(s))
        ).spacing(0).flexGrow(1).width(Length.percent(100)).alignItems(AlignItems.Stretch);
    }

    return hintSurface(
        VStack(
            buildTopBar(s),
            mainBody,
            buildTransportBar(s)
        ).spacing(0).width(Length.percent(100)).height(Length.percent(100)).alignItems(AlignItems.Stretch),
        SurfaceRole.window
    );
}
