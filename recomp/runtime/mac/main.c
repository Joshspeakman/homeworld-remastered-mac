/* Host entry for the recompiled Homeworld Remastered (HW2HD_Exe):
 *   hw2hd <path to HomeworldRemastered.app> [game arguments...]
 * The game's executable is read from the app for its data segments (the code is the recompiled copy linked into this
 * program). Environment switches: HW_TRACE=1 (log import calls), HW_STUB=1 (unimplemented imports return 0). */
#include "mac.h"
#include <sys/mman.h>
#include <unistd.h>
#include <fcntl.h>

void hw_load(const char *exe);
int hw_run(int argc, char **argv);
extern char hw_exe_path[1024];

#include <signal.h>
#include <time.h>
/* Opened from Finder the runtime's messages would go nowhere: they go to <data>/userdata/hw2hd.log (the run before
 * kept as hw2hd.old.log), with the time each run started and how it ended. */
static void log_to_file(void)
{
    if (isatty(2) && !getenv("HW_LOG_FILE")) return;
    const char *hw_data_dir(void); char path[1100], old[1100];
    snprintf(path, sizeof path, "%s/hw2hd.log", hw_data_dir()); snprintf(old, sizeof old, "%s/hw2hd.old.log", hw_data_dir());
    rename(path, old);
    if (!freopen(path, "w", stderr)) return;
    setvbuf(stderr, 0, _IOLBF, 0);
    time_t t = time(0); char when[64]; strftime(when, sizeof when, "%Y-%m-%d %H:%M:%S", localtime(&t));
    fprintf(stderr, "hw: started %s\n", when);
}
/* The crash log (the launcher's "Keep a crash log", on unless turned off): the launcher names a session file
 * (HW_CRASH_SESSION) and itself (HW_CRASH_LAUNCHER). The run writes how it ended there; a crash on a signal or a
 * failing exit starts the launcher again with --crash-report, which shows the log (hw_launcher.m). Off: none of this. */
static int session_fd = -1; static char *report_argv[3];
static void session_line(const char *what, long v)       /* async-signal-safe: "what v\n" */
{
    if (session_fd < 0) return;
    char b[48]; int n = 0; while (what[n] && n < 30) { b[n] = what[n]; n++; } b[n++] = ' ';
    char d[24]; int m = 0; unsigned long u = v < 0 ? (unsigned long)-v : (unsigned long)v; do { d[m++] = (char)('0' + u % 10); u /= 10; } while (u && m < 22);
    if (v < 0) b[n++] = '-'; while (m) b[n++] = d[--m]; b[n++] = '\n';
    write(session_fd, b, (size_t)n);
}
static void session_report(void)                         /* the launcher, in a process of its own, shows the log */
{
    if (session_fd < 0 || !report_argv[0]) return;
    pid_t p = fork();
    if (p == 0) { setsid(); execv(report_argv[0], report_argv); _exit(127); }
}
static void session_begin(void)
{
    const char *f = getenv("HW_CRASH_SESSION"), *l = getenv("HW_CRASH_LAUNCHER"), *on = getenv("CRASH_LOG");
    if (!f || !*f || (on && !strcmp(on, "0"))) return;
    session_fd = open(f, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
    session_line("start", (long)time(0));
    if (l && *l) { report_argv[0] = strdup(l); report_argv[1] = "--crash-report"; }
}
void hw_session_end(int code)                             /* exit(), _exit() (libsystem.c) and main's return */
{
    if (session_fd < 0) return;
    session_line("exit", code);
    if (code != 0) session_report();
    close(session_fd); session_fd = -1;
}
static void on_signal(int sig)                          /* how a run ended, when the system ended it */
{
    char msg[96]; int n = snprintf(msg, sizeof msg, "hw: signal %d (%s): the game is stopping\n", sig, strsignal(sig));
    if (n > 0) write(2, msg, (size_t)n);
    session_line("signal", sig);
    if (sig != SIGHUP) session_report();
    signal(sig, SIG_DFL); raise(sig);
}
int main(int argc, char **argv)
{
#ifdef DS_EASY_INSTALL
    if (argc < 2) {   /* the downloaded app: setup builds the game from the player's copy (setup/setup_ui.m), then it plays */
        int ds_easy_install(const char **, const char **, const char **);   /* returns only when the game is ready */
        const char *exe = 0, *game = 0, *data = 0;
        if (ds_easy_install(&exe, &game, &data) > 0) {
            char ud[1100]; snprintf(ud, sizeof ud, "%s/userdata", data); if (!getenv("HW_DATA")) setenv("HW_DATA", ud, 1);
            static char *av[3]; av[0] = argv[0]; av[1] = strdup(game); argc = 2; argv = av;   /* game-files: the copied HomeworldRemastered.app */
        }
    }
#endif
    if (argc < 2) { fprintf(stderr, "usage: %s <HomeworldRemastered.app> [arguments]\n", argv[0]); return 2; }
    log_to_file();
    session_begin();
    static const int sigs[] = {SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGABRT, SIGHUP, SIGTRAP};
    for (unsigned k = 0; k < sizeof sigs / sizeof sigs[0]; k++) signal(sigs[k], on_signal);
    rt_seh_scan_calls = 0;                              /* landing pads are entered only by the C++ unwinder */
    extern int rt_cpuid_sse2, rt_cpuid_sse3; rt_cpuid_sse2 = rt_cpuid_sse3 = 1;   /* a Core 2 era Mac */
    extern int hw_test_mode; hw_test_mode = getenv("HW_TEST") != 0;
    hw_trace = getenv("HW_TRACE") != 0; hw_stub = getenv("HW_STUB") != 0;
    snprintf(hw_game_dir, sizeof hw_game_dir, "%s/Contents", argv[1]);
    snprintf(hw_exe_path, sizeof hw_exe_path, "%s/MacOS/HW2HD_Exe", hw_game_dir);
    void *p = mmap(0, 1ull << 32, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON | MAP_NORESERVE, -1, 0);
    if (p == MAP_FAILED) { perror("guest memory"); return 1; }
    G_MEM = p;
    hw_load(hw_exe_path);
    char wd[1100]; snprintf(wd, sizeof wd, "%s/Assets/HomeworldRM", hw_game_dir);   /* the engine finds Data/ from here */
    if (chdir(wd)) hw_log("cannot enter %s", wd);
    /* the game sees argv[0] = its executable inside the app, then the remaining arguments */
    char **gargv = calloc((size_t)argc, sizeof *gargv); gargv[0] = hw_exe_path;
    for (int k = 2; k < argc; k++) gargv[k - 1] = argv[k];
    int code = hw_run(argc - 1, gargv);
    hw_session_end(code);
    return code;
}
