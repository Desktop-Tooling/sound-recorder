/// Domain model for recordings, SPL previews, lock-free rename, DSP actions, and formatting.
module sr.model;

import dui.display.waveform : SplBarSample, WaveformMarker;
import soundproc;
import sr.config;
import std.algorithm : sort;
import std.file : dirEntries, exists, getSize, mkdirRecurse, remove, SpanMode, timeLastModified;
import std.format : format;
import std.path : baseName, buildPath, dirName, extension, stripExtension;

struct RecordingItem
{
    string path;
    string fileName;
    string title;
    string dateText;
    string durationText;
    double durationSec = 0.0;
    ulong fileSize = 0;
    long mtimeTicks = 0;
    uint sampleRate = 48_000;
    ushort channels = 1;
    WaveformPyramid pyramid;
    SplBarSample[] previewBars;
    RecordingMarker[] markers;
}

SplBarSample[] toDuiBars(const(SplPoint)[] pts) @safe nothrow
{
    if (!pts.length)
        return null;
    auto out_ = new SplBarSample[pts.length];
    foreach (i, ref p; pts)
        out_[i] = SplBarSample(p.peak, p.rms, p.dbFs);
    return out_;
}

WaveformMarker[] toDuiMarkers(const(RecordingMarker)[] mks) @safe nothrow
{
    if (!mks.length)
        return null;
    auto out_ = new WaveformMarker[mks.length];
    foreach (i, ref m; mks)
        out_[i] = WaveformMarker(m.timeSec, m.label);
    return out_;
}

string formatTimerMs(double sec) @safe
{
    if (sec < 0.0 || sec != sec)
        sec = 0.0;
    const ulong totalCs = cast(ulong)(sec * 100.0);
    const ulong cs = totalCs % 100;
    const ulong totalS = totalCs / 100;
    const ulong s = totalS % 60;
    const ulong m = (totalS / 60) % 60;
    const ulong h = totalS / 3600;
    return format("%02d:%02d:%02d.%02d", h, m, s, cs);
}

string formatShortDuration(double sec) @safe
{
    if (sec < 0.0 || sec != sec)
        sec = 0.0;
    const ulong total = cast(ulong) sec;
    const ulong h = total / 3600;
    const ulong m = (total % 3600) / 60;
    const ulong s = total % 60;
    if (h > 0)
        return format("%d:%02d:%02d", h, m, s);
    return format("%d:%02d", m, s);
}

string sanitizeRecordingTitle(string raw) @safe pure nothrow
{
    string out_;
    foreach (c; raw)
    {
        if (c == '\\' || c == '/' || c == ':' || c == '*' || c == '?' || c == '"' || c == '<' || c == '>' || c == '|')
            out_ ~= '_';
        else if (c >= 0x20)
            out_ ~= c;
    }
    import std.string : strip;
    return out_.strip;
}

/// Scan `dir` for supported audio recordings and build/load cached SPL pyramids.
RecordingItem[] scanRecordings(
    string dir,
    SplSliceMode sliceMode = SplSliceMode.fullDuration,
    double sliceSeconds = 30.0,
    size_t previewBuckets = 48,
    bool decodeWaveforms = true
) @trusted
{
    RecordingItem[] items;
    if (!exists(dir))
        return items;

    try
    {
        foreach (de; dirEntries(dir, SpanMode.shallow, false))
        {
            if (!de.isFile)
                continue;
            const p = de.name;
            if (!isSupportedAudioPath(p))
                continue;

            RecordingItem it;
            it.path = p;
            it.fileName = baseName(p);
            it.title = stripExtension(it.fileName);
            it.fileSize = cast(ulong) de.size;
            const mt = de.timeLastModified;
            it.mtimeTicks = mt.stdTime;
            const int hr12 = (mt.hour % 12 == 0) ? 12 : (mt.hour % 12);
            it.dateText = format("%d/%d/%d at %d:%02d %s",
                cast(int) mt.month, mt.day, mt.year, hr12, mt.minute, mt.hour >= 12 ? "PM" : "AM");
            it.markers = loadMarkers(p);

            const wfCache = waveformCachePath(p);
            WaveformPyramid pyr;
            if (WaveformPyramid.loadIfFresh(wfCache, it.fileSize, it.mtimeTicks, pyr))
            {
                it.pyramid = pyr;
                it.durationSec = pyr.durationSec;
                it.sampleRate = pyr.sampleRate;
                it.channels = pyr.channels;
                it.previewBars = toDuiBars(pyr.query(previewBuckets, sliceMode, 0.0, sliceSeconds));
            }
            else if (decodeWaveforms)
            {
                AudioBuffer buf;
                string err;
                if (decodeAudioFile(p, buf, err))
                {
                    it.pyramid = WaveformPyramid.fromBuffer(buf, 512, it.fileSize, it.mtimeTicks);
                    it.pyramid.saveToFile(wfCache);
                    it.durationSec = it.pyramid.durationSec;
                    it.sampleRate = it.pyramid.sampleRate;
                    it.channels = it.pyramid.channels;
                    it.previewBars = toDuiBars(it.pyramid.query(previewBuckets, sliceMode, 0.0, sliceSeconds));
                }
                else
                {
                    AudioFormatInfo info;
                    if (probeAudioFile(p, info, err))
                    {
                        it.durationSec = info.durationSec;
                        it.sampleRate = info.sampleRate;
                        it.channels = info.channels;
                    }
                }
            }
            else
            {
                AudioFormatInfo info;
                string err;
                if (probeAudioFile(p, info, err))
                {
                    it.durationSec = info.durationSec;
                    it.sampleRate = info.sampleRate;
                    it.channels = info.channels;
                }
            }
            it.durationText = formatShortDuration(it.durationSec);
            items ~= it;
        }
    }
    catch (Exception)
    {
    }

    items.sort!((a, b) => a.mtimeTicks > b.mtimeTicks);
    return items;
}

/// Recompute preview bars on existing items when switching Full vs Fixed slice mode.
void refreshPreviewBars(ref RecordingItem[] items, SplSliceMode mode, double sliceSec, size_t buckets = 48) @safe nothrow
{
    foreach (ref it; items)
        it.previewBars = toDuiBars(it.pyramid.query(buckets, mode, 0.0, sliceSec));
}

/// Generate a unique `Recording (N).ext` file path inside `dir`.
string nextRecordingPath(string dir, AudioSaveFormat fmt) @trusted
{
    mkdirRecurse(dir);
    const ext = fmt == AudioSaveFormat.wav ? ".wav" : ".m4a";
    auto p0 = buildPath(dir, "Recording" ~ ext);
    if (!exists(p0))
        return p0;
    foreach (n; 2 .. 10_000)
    {
        auto pn = buildPath(dir, format("Recording (%d)%s", n, ext));
        if (!exists(pn))
            return pn;
    }
    return buildPath(dir, "Recording_new" ~ ext);
}

/// Lock-free rename helper updating the active `AudioPlayer` + `RecordingItem` cleanly.
bool renameRecordingItem(
    ref RecordingItem item,
    string newTitleRaw,
    AudioPlayer player,
    out string errorMsg
) @trusted
{
    const clean = sanitizeRecordingTitle(newTitleRaw);
    if (!clean.length)
    {
        errorMsg = "Recording name cannot be empty.";
        return false;
    }
    const ext = extension(item.path);
    const newPath = buildPath(dirName(item.path), clean ~ ext);
    if (newPath == item.path)
        return true;

    const wasLoaded = player !is null && player.loadedPath == item.path;
    if (wasLoaded && player.isPlaying())
        player.pause();

    if (!safeRenameAudioFile(item.path, newPath, errorMsg))
        return false;

    item.path = newPath;
    item.fileName = baseName(newPath);
    item.title = clean;
    if (wasLoaded)
        player.rebindPath(newPath);
    return true;
}

unittest
{
    import std.file : tempDir;
    import std.math : sin, PI;

    assert(sanitizeRecordingTitle("Call: 1/2/3?") == "Call_ 1_2_3_");
    assert(formatTimerMs(65.25) == "00:01:05.25");
    assert(formatShortDuration(1976.0) == "32:56");

    // Lock-free rename test while loaded in AudioPlayer
    const dir = buildPath(tempDir(), "sr_rename_ut");
    mkdirRecurse(dir);
    const p1 = buildPath(dir, "Original.wav");
    scope (exit)
    {
        import std.file : rmdirRecurse;
        () {
            try { rmdirRecurse(dir); } catch (Exception) {}
        }();
    }

    AudioBuffer buf;
    buf.sampleRate = 48_000;
    buf.channels = 1;
    buf.samples.length = 4800;
    foreach (i, ref s; buf.samples)
        s = cast(float)(0.4 * sin(2.0 * PI * 440.0 * cast(double) i / 48_000.0));
    string err;
    assert(encodeWavFile(p1, buf, err), err);

    auto items = scanRecordings(dir);
    assert(items.length == 1 && items[0].title == "Original");

    auto player = new AudioPlayer();
    assert(player.loadFile(items[0].path, err), err);
    assert(renameRecordingItem(items[0], "Renamed Call", player, err), err);
    assert(items[0].title == "Renamed Call" && exists(items[0].path));
    assert(player.loadedPath == items[0].path);
}
