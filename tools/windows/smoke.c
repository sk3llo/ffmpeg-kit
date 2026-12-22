// Checks a built Windows bundle through the C API: a debug log level delivers
// lines above info, a session read back has its arguments, and the statistics
// size is right past 2 GiB. Exits non-zero on the first check that fails.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "ffmpegkit_c_api.h"

static long session_id(const char* json) {
    const char* p = strstr(json, "\"sessionId\":");
    return p ? atol(p + 12) : -1;
}

static long run(const char** arguments, int count) {
    char* json = ffmpegkit_create_ffmpeg_session(arguments, count);
    long id = session_id(json);
    ffmpegkit_free(json);
    ffmpegkit_ffmpeg_execute(id);
    return id;
}

static int lines_above_info(long id) {
    char* logs = ffmpegkit_session_get_all_logs_json(id, 5000);
    int above = 0;
    for (const char* p = logs; (p = strstr(p, "\"level\":")); p += 8) {
        if (atoi(p + 8) > 32) above++;
    }
    ffmpegkit_free(logs);
    return above;
}

int main(void) {
    const char* tone[] = {"-f", "lavfi", "-i", "sine=duration=0.2", "-metadata", "title=two words",
                          "-f", "null", "-"};

    ffmpegkit_set_log_level(48);
    long id = run(tone, 9);
    int above = lines_above_info(id);
    printf("debug level: %d lines above info\n", above);
    if (above == 0) return 1;

    char* session = ffmpegkit_get_session_json(id);
    int whole = strstr(session, "\"arguments\":[") && strstr(session, "\"title=two words\"");
    ffmpegkit_free(session);
    printf("arguments in the session: %s\n", whole ? "whole" : "missing or split");
    if (!whole) return 2;

    // 1920x1080 rgb24 is 6 220 800 bytes a frame; 420 frames are 2 612 736 000 bytes.
    const char* big[] = {"-hide_banner", "-y", "-f", "lavfi", "-i", "color=c=black:s=1920x1080:r=30",
                         "-frames:v", "420", "-pix_fmt", "rgb24", "-c:v", "rawvideo", "-f", "rawvideo", "NUL"};
    ffmpegkit_set_log_level(32);
    id = run(big, 15);
    char* statistics = ffmpegkit_session_get_all_statistics_json(id, 5000);
    const char* last = NULL;
    for (const char* p = statistics; (p = strstr(p, "\"size\":")); p += 7) last = p;
    long long size = last ? atoll(last + 7) : -1;
    ffmpegkit_free(statistics);
    printf("last statistics size: %lld\n", size);
    return size == 2612736000LL ? 0 : 3;
}
