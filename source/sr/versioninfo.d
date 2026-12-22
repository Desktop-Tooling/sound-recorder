/// Single-source version metadata for `sound-recorder`.
module sr.versioninfo;

import std.string : strip;

enum string APP_ID = "sound-recorder";
enum string APP_NAME = "Sound Recorder";
enum string APP_VERSION = import("VERSION").strip;
enum string APP_REPO = "Desktop-Tooling/sound-recorder";

string appVersionLine() @safe pure nothrow
{
    return APP_NAME ~ " v" ~ APP_VERSION;
}
