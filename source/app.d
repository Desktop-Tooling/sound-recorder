/// CLI & GUI entry point for `sound-recorder`.
module app;

import prohelp.config : InterceptConfig;
import prohelp.intercept : interceptHelp;
import soundproc;
import sr.config;
import sr.host;
import sr.model;
import sr.versioninfo;
import std.conv : to;
import std.json : JSONValue;
import std.stdio : stderr, writeln;
import std.string : strip, toLower;
import tgc.gcobj;

private immutable string embeddedHelpKdl = import("help.kdl");

version (Windows)
{
    import core.sys.windows.windows : AttachConsole, ATTACH_PARENT_PROCESS,
        GetStdHandle, GetFileType, STD_INPUT_HANDLE, STD_OUTPUT_HANDLE,
        STD_ERROR_HANDLE, FILE_TYPE_UNKNOWN;
    import core.stdc.stdio : freopen, stdout, stderrC = stderr, stdin;

    private void attachParentConsoleIfPresent() @trusted nothrow
    {
        if (AttachConsole(ATTACH_PARENT_PROCESS))
        {
            if (GetFileType(GetStdHandle(STD_OUTPUT_HANDLE)) == FILE_TYPE_UNKNOWN)
                freopen("CONOUT$", "w", stdout);
            if (GetFileType(GetStdHandle(STD_ERROR_HANDLE)) == FILE_TYPE_UNKNOWN)
                freopen("CONOUT$", "w", stderrC);
            if (GetFileType(GetStdHandle(STD_INPUT_HANDLE)) == FILE_TYPE_UNKNOWN)
                freopen("CONIN$", "r", stdin);
        }
    }
}

int main(string[] args)
{
    version (SrWindowed)
    {
        if (args.length <= 1 || args[1] == "gui" || args[1] == "--gui")
            return runWindowedApp();
        version (Windows)
            attachParentConsoleIfPresent();
    }
    else
    {
        if (args.length <= 1 || args[1] == "gui" || args[1] == "--gui")
            return runHeadlessSmoke();
    }

    auto helpCfg = InterceptConfig.fromContent(embeddedHelpKdl, "help.kdl");
    auto helpResult = interceptHelp(args, helpCfg);
    if (helpResult.consumed)
        return helpResult.exitCode;

    const cmd = args[1].strip().toLower();
    if (cmd == "version" || cmd == "--version")
    {
        writeln(appVersionLine());
        return 0;
    }
    if (cmd == "smoke")
        return runHeadlessSmoke();

    if (cmd == "list")
    {
        string dir = loadConfig().storageDir;
        bool asJson = false;
        for (size_t i = 2; i < args.length; i++)
        {
            if (args[i] == "--json") asJson = true;
            else if (args[i] == "--dir" && i + 1 < args.length) dir = args[++i];
        }
        auto items = scanRecordings(dir, SplSliceMode.fullDuration, 30.0, 24, false);
        if (asJson)
        {
            JSONValue[] arr;
            foreach (ref it; items)
            {
                arr ~= JSONValue([
                    "fileName": JSONValue(it.fileName),
                    "title": JSONValue(it.title),
                    "path": JSONValue(it.path),
                    "durationSec": JSONValue(it.durationSec),
                    "sampleRate": JSONValue(it.sampleRate),
                    "channels": JSONValue(it.channels),
                    "sizeBytes": JSONValue(it.fileSize),
                ]);
            }
            writeln(JSONValue(arr).toPrettyString());
        }
        else
        {
            foreach (ref it; items)
                writeln(it.durationText, "\t", it.fileName);
        }
        return 0;
    }

    if (cmd == "probe" && args.length >= 3)
    {
        AudioFormatInfo info;
        string err;
        if (!probeAudioFile(args[2], info, err))
        {
            stderr.writeln("error: ", err);
            return 1;
        }
        JSONValue obj = JSONValue([
            "path": JSONValue(args[2]),
            "sampleRate": JSONValue(info.sampleRate),
            "channels": JSONValue(info.channels),
            "durationSec": JSONValue(info.durationSec),
            "totalFrames": JSONValue(info.totalFrames),
        ]);
        writeln(obj.toPrettyString());
        return 0;
    }

    if (cmd == "spl" && args.length >= 3)
    {
        size_t buckets = 64;
        double sliceSec = 0.0;
        for (size_t i = 3; i < args.length; i++)
        {
            if (args[i] == "--buckets" && i + 1 < args.length) buckets = args[++i].to!size_t;
            else if (args[i] == "--slice" && i + 1 < args.length) sliceSec = args[++i].to!double;
        }
        AudioBuffer buf;
        string err;
        if (!decodeAudioFile(args[2], buf, err))
        {
            stderr.writeln("error: ", err);
            return 1;
        }
        const mode = sliceSec > 0.0 ? SplSliceMode.fixedSlice : SplSliceMode.fullDuration;
        auto pts = computeSplBuckets(buf, buckets, mode, 0.0, sliceSec);
        JSONValue[] arr;
        foreach (ref p; pts)
        {
            arr ~= JSONValue([
                "peak": JSONValue(p.peak),
                "rms": JSONValue(p.rms),
                "dbFs": JSONValue(p.dbFs),
            ]);
        }
        writeln(JSONValue([
            "path": JSONValue(args[2]),
            "durationSec": JSONValue(buf.durationSec),
            "sampleRate": JSONValue(buf.sampleRate),
            "channels": JSONValue(buf.channels),
            "buckets": JSONValue(arr),
        ]).toPrettyString());
        return 0;
    }

    if (cmd == "rename" && args.length >= 4)
    {
        string err;
        if (!safeRenameAudioFile(args[2], args[3], err))
        {
            stderr.writeln("error: ", err);
            return 1;
        }
        writeln("renamed ok: ", args[3]);
        return 0;
    }

    stderr.writeln("unknown command: ", cmd);
    return 1;
}
