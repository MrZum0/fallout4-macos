/* Native Steam Overlay & IPC Launcher for Fallout 4 (AppID 377160).
 * Modeled after `pedroh77/MacBeth`'s `FNVSteamLauncher.c`:
 * Starts Mac Steam silently if installed and not running, waits for Steam IPC readiness,
 * configures SteamAppId/SteamGameId/SteamOverlayGameId + DYLD_INSERT_LIBRARIES for
 * Valve's `gameoverlayrenderer.dylib`, then execv's the native ARM64 `Fallout4` binary. */
#include <dlfcn.h>
#include <fcntl.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <spawn.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;

#define F4_DEFAULT_APPID "377160"

static int is_flag_set(const char *name) {
    const char *v = getenv(name);
    return v && *v && strcmp(v, "0") != 0;
}

static int run_quiet(const char *path, char *const argv[]) {
    posix_spawn_file_actions_t fa;
    if (posix_spawn_file_actions_init(&fa) != 0) return -1;
    posix_spawn_file_actions_addopen(&fa, STDIN_FILENO, "/dev/null", O_RDONLY, 0);
    posix_spawn_file_actions_addopen(&fa, STDOUT_FILENO, "/dev/null", O_WRONLY, 0);
    posix_spawn_file_actions_addopen(&fa, STDERR_FILENO, "/dev/null", O_WRONLY, 0);
    pid_t pid = 0;
    int rc = posix_spawn(&pid, path, &fa, NULL, argv, environ);
    posix_spawn_file_actions_destroy(&fa);
    if (rc != 0) return -1;
    int st = 0;
    if (waitpid(pid, &st, 0) < 0) return -1;
    return (WIFEXITED(st) && WEXITSTATUS(st) == 0) ? 0 : 1;
}

static int steam_is_installed(const char *home) {
    if (access("/Applications/Steam.app", F_OK) == 0) return 1;
    if (!home) return 0;
    char p[PATH_MAX];
    if (snprintf(p, sizeof(p), "%s/Applications/Steam.app", home) < (int)sizeof(p) &&
        access(p, F_OK) == 0) return 1;
    if (snprintf(p, sizeof(p),
                 "%s/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steam_osx",
                 home) < (int)sizeof(p) && access(p, F_OK) == 0) return 1;
    return 0;
}

static void read_appid(const char *dir, char *out, size_t n) {
    const char *env = getenv("SteamAppId");
    if (!env || !*env) env = getenv("MACFO4_STEAM_APPID");
    if (env && *env) {
        snprintf(out, n, "%s", env);
        return;
    }
    char path[PATH_MAX];
    if (snprintf(path, sizeof(path), "%s/steam_appid.txt", dir) < (int)sizeof(path)) {
        FILE *f = fopen(path, "rb");
        if (f) {
            size_t k = fread(out, 1, n - 1, f);
            fclose(f);
            out[k] = '\0';
            while (k && (out[k - 1] == '\n' || out[k - 1] == '\r' || out[k - 1] == ' ')) out[--k] = '\0';
            if (out[0]) return;
        }
    }
    snprintf(out, n, "%s", F4_DEFAULT_APPID);
}

int main(int argc, char **argv) {
    (void)argc;
    char raw[PATH_MAX], realp[PATH_MAX];
    uint32_t sz = sizeof(raw);
    if (_NSGetExecutablePath(raw, &sz) != 0 || !realpath(raw, realp)) {
        fprintf(stderr, "Fallout4SteamLauncher: failed to resolve executable path\n");
        return 1;
    }
    char *slash = strrchr(realp, '/');
    if (!slash) return 1;
    *slash = '\0';

    const char *home = getenv("HOME");
    char appid[32];
    read_appid(realp, appid, sizeof(appid));

    if (!is_flag_set("MACFO4_STEAM_DISABLE") && steam_is_installed(home)) {
        setenv("SteamAppId", appid, 0);
        setenv("SteamGameId", appid, 0);
        setenv("SteamOverlayGameId", appid, 0);

        char *const pgrep_argv[] = { "pgrep", "-qx", "steam_osx", NULL };
        if (run_quiet("/usr/bin/pgrep", pgrep_argv) != 0) {
            char *const open_argv[] = { "open", "-g", "-a", "Steam", "--args", "-silent", NULL };
            run_quiet("/usr/bin/open", open_argv);
            usleep(600000);
        }

        if (home && !is_flag_set("MACFO4_NO_OVERLAY")) {
            char overlay[PATH_MAX];
            if (snprintf(overlay, sizeof(overlay),
                         "%s/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/gameoverlayrenderer.dylib",
                         home) < (int)sizeof(overlay) && access(overlay, R_OK) == 0) {
                const char *existing = getenv("DYLD_INSERT_LIBRARIES");
                if (!existing || !*existing) {
                    setenv("DYLD_INSERT_LIBRARIES", overlay, 1);
                } else if (!strstr(existing, "gameoverlayrenderer.dylib")) {
                    char merged[PATH_MAX * 2];
                    if (snprintf(merged, sizeof(merged), "%s:%s", existing, overlay) < (int)sizeof(merged)) {
                        setenv("DYLD_INSERT_LIBRARIES", merged, 1);
                    }
                }
            }
        }
    }

    char target[PATH_MAX];
    if (snprintf(target, sizeof(target), "%s/Fallout4", realp) >= (int)sizeof(target)) return 1;
    argv[0] = target;
    execv(target, argv);
    perror("Fallout4SteamLauncher: execv Fallout4 failed");
    return 127;
}
