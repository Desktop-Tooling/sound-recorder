/// Persistent KDL configuration for `sound-recorder` (storage folder, slice mode, theme, format).
module sr.config;

import soundproc.types : AudioSaveFormat, SplSliceMode;
import std.file : exists, mkdirRecurse, readText, write;
import std.path : buildPath, dirName;
import std.process : environment;
import std.string : indexOf, strip;

struct RecorderConfig
{
    string storageDir;
    bool cardGridView = true;
    SplSliceMode sliceMode = SplSliceMode.fullDuration;
    double sliceSeconds = 30.0;
    AudioSaveFormat saveFormat = AudioSaveFormat.m4a;
    bool darkMode = true;
    bool autoCheckUpdates = true;
    bool verboseLogging = false;
}

/// Queries the OS dark/light app preference (defaults to dark if unknown).
bool detectOsDarkMode() @trusted
{
    version (Windows)
    {
        import core.sys.windows.windef : DWORD, HKEY;
        import core.sys.windows.winnt : KEY_READ;
        import core.sys.windows.winreg : HKEY_CURRENT_USER,
            RegCloseKey, RegOpenKeyExW, RegQueryValueExW;
        import core.sys.windows.winerror : ERROR_SUCCESS;
        enum DWORD REG_DWORD_VAL = 4;

        HKEY hKey;
        wstring subKey = "Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize"w;
        if (RegOpenKeyExW(HKEY_CURRENT_USER, subKey.ptr, 0, KEY_READ, &hKey) == ERROR_SUCCESS)
        {
            scope (exit) RegCloseKey(hKey);
            DWORD val = 0;
            DWORD size = DWORD.sizeof;
            DWORD type = 0;
            wstring valueName = "AppsUseLightTheme"w;
            if (RegQueryValueExW(hKey, valueName.ptr, null, &type, cast(ubyte*) &val, &size) == ERROR_SUCCESS
                && type == REG_DWORD_VAL)
            {
                return val == 0;
            }
        }
        return true;
    }
    else
    {
        return true;
    }
}

string defaultRecordingsDir() @trusted
{
    version (Windows)
    {
        if (exists(`A:\Documents\Sound recordings`))
            return `A:\Documents\Sound recordings`;
        if (exists(`A:\`))
            return `A:\Documents\Sound recordings`;
        auto up = environment.get("USERPROFILE", ".");
        return buildPath(up, "Documents", "Sound recordings");
    }
    else
    {
        auto home = environment.get("HOME", ".");
        return buildPath(home, "Documents", "Sound recordings");
    }
}

string configFilePath() @trusted
{
    version (Windows)
    {
        auto base = environment.get("APPDATA", environment.get("USERPROFILE", "."));
        return buildPath(base, "Desktop-Tooling", "sound-recorder", "config.kdl");
    }
    else
    {
        auto base = environment.get("XDG_CONFIG_HOME", buildPath(environment.get("HOME", "."), ".config"));
        return buildPath(base, "sound-recorder", "config.kdl");
    }
}

private string extractQuoted(string line) @safe pure nothrow
{
    const a = line.indexOf('"');
    if (a < 0)
        return null;
    const b = line.indexOf('"', a + 1);
    if (b <= a)
        return null;
    return line[a + 1 .. b];
}

private string kdlEscape(string s) @safe pure nothrow
{
    string out_;
    foreach (c; s)
    {
        if (c == '\\')
            out_ ~= `\\`;
        else if (c == '"')
            out_ ~= `\"`;
        else
            out_ ~= c;
    }
    return out_;
}

private string kdlUnescape(string s) @safe pure nothrow
{
    string out_;
    bool esc = false;
    foreach (c; s)
    {
        if (esc)
        {
            out_ ~= c;
            esc = false;
        }
        else if (c == '\\')
        {
            esc = true;
        }
        else
        {
            out_ ~= c;
        }
    }
    return out_;
}

RecorderConfig loadConfig() @trusted
{
    RecorderConfig cfg;
    cfg.storageDir = defaultRecordingsDir();
    cfg.darkMode = detectOsDarkMode();
    const path = configFilePath();
    if (!exists(path))
        return cfg;
    try
    {
        import std.conv : to;
        import std.string : lineSplitter;

        foreach (raw; readText(path).lineSplitter)
        {
            const line = raw.strip;
            if (!line.length || line.length >= 2 && line[0] == '/' && line[1] == '/')
                continue;
            if (line.indexOf("storage-dir ") == 0)
            {
                const q = extractQuoted(line);
                if (q.length)
                    cfg.storageDir = kdlUnescape(q);
            }
            else if (line.indexOf("card-grid ") == 0)
                cfg.cardGridView = line.indexOf("true") > 0;
            else if (line.indexOf("slice-mode ") == 0)
                cfg.sliceMode = line.indexOf("fixed") > 0 ? SplSliceMode.fixedSlice : SplSliceMode.fullDuration;
            else if (line.indexOf("slice-seconds ") == 0)
            {
                const rest = line["slice-seconds ".length .. $].strip;
                try { cfg.sliceSeconds = rest.to!double; } catch (Exception) {}
            }
            else if (line.indexOf("save-format ") == 0)
                cfg.saveFormat = line.indexOf("wav") > 0 ? AudioSaveFormat.wav : AudioSaveFormat.m4a;
            else if (line.indexOf("dark-mode ") == 0)
                cfg.darkMode = line.indexOf("true") > 0;
            else if (line.indexOf("auto-check-updates ") == 0)
                cfg.autoCheckUpdates = line.indexOf("true") > 0;
            else if (line.indexOf("verbose-logging ") == 0)
                cfg.verboseLogging = line.indexOf("true") > 0;
        }
    }
    catch (Exception)
    {
    }
    return cfg;
}

bool saveConfig(const(RecorderConfig) cfg) @trusted
{
    try
    {
        const path = configFilePath();
        mkdirRecurse(dirName(path));
        import std.format : format;

        const body_ = format(
            "// sound-recorder configuration\n"
            ~ "storage-dir \"%s\"\n"
            ~ "card-grid %s\n"
            ~ "slice-mode \"%s\"\n"
            ~ "slice-seconds %.1f\n"
            ~ "save-format \"%s\"\n"
            ~ "dark-mode %s\n"
            ~ "auto-check-updates %s\n"
            ~ "verbose-logging %s\n",
            kdlEscape(cfg.storageDir),
            cfg.cardGridView ? "true" : "false",
            cfg.sliceMode == SplSliceMode.fixedSlice ? "fixed" : "full",
            cfg.sliceSeconds,
            cfg.saveFormat == AudioSaveFormat.wav ? "wav" : "m4a",
            cfg.darkMode ? "true" : "false",
            cfg.autoCheckUpdates ? "true" : "false",
            cfg.verboseLogging ? "true" : "false"
        );
        write(path, body_);
        return true;
    }
    catch (Exception)
    {
        return false;
    }
}
