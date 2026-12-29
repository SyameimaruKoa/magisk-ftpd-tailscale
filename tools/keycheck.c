/*
 * keycheck: 音量キーの選択を、音量を変えずに受け付ける。
 *
 * 音量キーを持つ入力デバイスを EVIOCGRAB で排他取得するため、
 * キーイベントはこのプロセスだけに届き、Android 側は反応しない。
 * 押下後はキーが離されるまで (最大3秒) 取得を続け、
 * 長押しリピートが Android へ漏れることも防ぐ。
 *
 * 終了コード: 42=音量上, 41=音量下, 0=時間切れ(30秒), 1=エラー
 *
 * libc を使わない静的バイナリとしてビルドする (build-keycheck.sh)。
 */
typedef unsigned char u8;
typedef unsigned short u16;
typedef int s32;
typedef unsigned int u32;
typedef long s64;

#if defined(__aarch64__)
#define SYS_openat 56
#define SYS_close 57
#define SYS_read 63
#define SYS_ppoll 73
#define SYS_ioctl 29
#define SYS_clock_gettime 113
#define SYS_exit_group 94
static s64 syscall3(s64 n, s64 a, s64 b, s64 c)
{
    register s64 x8 __asm__("x8") = n;
    register s64 x0 __asm__("x0") = a;
    register s64 x1 __asm__("x1") = b;
    register s64 x2 __asm__("x2") = c;
    __asm__ volatile("svc 0" : "+r"(x0) : "r"(x8), "r"(x1), "r"(x2) : "memory");
    return x0;
}
static s64 syscall5(s64 n, s64 a, s64 b, s64 c, s64 d, s64 e)
{
    register s64 x8 __asm__("x8") = n;
    register s64 x0 __asm__("x0") = a;
    register s64 x1 __asm__("x1") = b;
    register s64 x2 __asm__("x2") = c;
    register s64 x3 __asm__("x3") = d;
    register s64 x4 __asm__("x4") = e;
    __asm__ volatile("svc 0" : "+r"(x0)
                     : "r"(x8), "r"(x1), "r"(x2), "r"(x3), "r"(x4) : "memory");
    return x0;
}
#elif defined(__arm__)
#define SYS_openat 322
#define SYS_close 6
#define SYS_read 3
#define SYS_ppoll 336
#define SYS_ioctl 54
#define SYS_clock_gettime 263
#define SYS_exit_group 248
static s64 syscall3(s64 n, s64 a, s64 b, s64 c)
{
    register s32 r7 __asm__("r7") = (s32)n;
    register s32 r0 __asm__("r0") = (s32)a;
    register s32 r1 __asm__("r1") = (s32)b;
    register s32 r2 __asm__("r2") = (s32)c;
    __asm__ volatile("svc 0" : "+r"(r0) : "r"(r7), "r"(r1), "r"(r2) : "memory");
    return r0;
}
static s64 syscall5(s64 n, s64 a, s64 b, s64 c, s64 d, s64 e)
{
    register s32 r7 __asm__("r7") = (s32)n;
    register s32 r0 __asm__("r0") = (s32)a;
    register s32 r1 __asm__("r1") = (s32)b;
    register s32 r2 __asm__("r2") = (s32)c;
    register s32 r3 __asm__("r3") = (s32)d;
    register s32 r4 __asm__("r4") = (s32)e;
    __asm__ volatile("svc 0" : "+r"(r0)
                     : "r"(r7), "r"(r1), "r"(r2), "r"(r3), "r"(r4) : "memory");
    return r0;
}
#elif defined(__x86_64__)
/* 開発機での動作確認用 */
#define SYS_openat 257
#define SYS_close 3
#define SYS_read 0
#define SYS_ppoll 271
#define SYS_ioctl 16
#define SYS_clock_gettime 228
#define SYS_exit_group 231
static s64 syscall3(s64 n, s64 a, s64 b, s64 c)
{
    s64 ret;
    __asm__ volatile("syscall" : "=a"(ret)
                     : "a"(n), "D"(a), "S"(b), "d"(c)
                     : "rcx", "r11", "memory");
    return ret;
}
static s64 syscall5(s64 n, s64 a, s64 b, s64 c, s64 d, s64 e)
{
    s64 ret;
    register s64 r10 __asm__("r10") = d;
    register s64 r8 __asm__("r8") = e;
    __asm__ volatile("syscall" : "=a"(ret)
                     : "a"(n), "D"(a), "S"(b), "d"(c), "r"(r10), "r"(r8)
                     : "rcx", "r11", "memory");
    return ret;
}
#else
#error unsupported architecture
#endif

#define AT_FDCWD (-100)
#define O_RDONLY 0
#define O_NONBLOCK 2048
#define POLLIN 1
#define CLOCK_MONOTONIC 1
#define EINTR 4

#define EV_KEY 1
#define KEY_VOLUMEDOWN 114
#define KEY_VOLUMEUP 115
#define KEY_MAX 0x2ff

/* _IOR('E', 0x20 + ev, len) / _IOW('E', 0x90, int) */
#define EVIOCGBIT(ev, len) ((u32)(2u << 30) | ((u32)(len) << 16) | (0x45u << 8) | (0x20u + (ev)))
#define EVIOCGRAB 0x40044590u

struct pollfd {
    s32 fd;
    short events;
    short revents;
};
struct timespec {
    s64 tv_sec;
    s64 tv_nsec;
};
struct input_event {
    s64 tv_sec;
    s64 tv_usec;
    u16 type;
    u16 code;
    s32 value;
};

static s64 now_ms(void)
{
    struct timespec ts;
    syscall3(SYS_clock_gettime, CLOCK_MONOTONIC, (s64)&ts, 0);
    return ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

static int bit_is_set(const u8 *bits, int bit)
{
    return (bits[bit / 8] >> (bit % 8)) & 1;
}

/* 音量キーを持つデバイスを開いて排他取得し、fd 配列へ入れる。戻り値は個数。 */
static int grab_volume_devices(s32 *fds, int max_fds)
{
    int count = 0;
    int i;
    for (i = 0; i < 64 && count < max_fds; i++) {
        char path[24] = "/dev/input/event";
        int pos = 16;
        u8 ev_bits[8];
        u8 key_bits[(KEY_MAX + 8) / 8];
        s64 fd;
        int j;
        if (i >= 10)
            path[pos++] = (char)('0' + i / 10);
        path[pos++] = (char)('0' + i % 10);
        path[pos] = 0;

        fd = syscall5(SYS_openat, AT_FDCWD, (s64)path, O_RDONLY | O_NONBLOCK, 0, 0);
        if (fd < 0)
            continue;
        for (j = 0; j < (int)sizeof(ev_bits); j++)
            ev_bits[j] = 0;
        if (syscall3(SYS_ioctl, fd, EVIOCGBIT(0, sizeof(ev_bits)), (s64)ev_bits) < 0 ||
            !bit_is_set(ev_bits, EV_KEY)) {
            syscall3(SYS_close, fd, 0, 0);
            continue;
        }
        for (j = 0; j < (int)sizeof(key_bits); j++)
            key_bits[j] = 0;
        if (syscall3(SYS_ioctl, fd, EVIOCGBIT(EV_KEY, sizeof(key_bits)), (s64)key_bits) < 0 ||
            (!bit_is_set(key_bits, KEY_VOLUMEUP) && !bit_is_set(key_bits, KEY_VOLUMEDOWN))) {
            syscall3(SYS_close, fd, 0, 0);
            continue;
        }
        if (syscall3(SYS_ioctl, fd, EVIOCGRAB, 1) < 0) {
            syscall3(SYS_close, fd, 0, 0);
            continue;
        }
        fds[count++] = (s32)fd;
    }
    return count;
}

/*
 * deadline_ms まで待ち、音量キーの押下 (value=1) または
 * want_code の解放 (value=0、want_code=0 の時は無効) を返す。
 * 戻り値: キーコード、0=時間切れ。
 */
static int wait_key(s32 *fds, int count, s64 deadline_ms, int want_release_code)
{
    struct pollfd pfds[16];
    int i;
    for (i = 0; i < count; i++) {
        pfds[i].fd = fds[i];
        pfds[i].events = POLLIN;
        pfds[i].revents = 0;
    }
    for (;;) {
        s64 remain = deadline_ms - now_ms();
        struct timespec ts;
        s64 ret;
        if (remain <= 0)
            return 0;
        ts.tv_sec = remain / 1000;
        ts.tv_nsec = (remain % 1000) * 1000000;
        ret = syscall5(SYS_ppoll, (s64)pfds, count, (s64)&ts, 0, 0);
        if (ret < 0) {
            if (ret == -EINTR)
                continue;
            return 0;
        }
        if (ret == 0)
            return 0;
        for (i = 0; i < count; i++) {
            struct input_event ev[16];
            s64 n;
            int k, num;
            if (!(pfds[i].revents & POLLIN))
                continue;
            n = syscall3(SYS_read, fds[i], (s64)ev, sizeof(ev));
            if (n < (s64)sizeof(struct input_event))
                continue;
            num = (int)(n / (s64)sizeof(struct input_event));
            for (k = 0; k < num; k++) {
                if (ev[k].type != EV_KEY)
                    continue;
                if (want_release_code) {
                    if (ev[k].code == want_release_code && ev[k].value == 0)
                        return ev[k].code;
                } else if ((ev[k].code == KEY_VOLUMEUP || ev[k].code == KEY_VOLUMEDOWN) &&
                           ev[k].value == 1) {
                    return ev[k].code;
                }
            }
        }
    }
}

void _start(void)
{
    s32 fds[16];
    int count = grab_volume_devices(fds, 16);
    int code;
    if (count == 0)
        syscall3(SYS_exit_group, 1, 0, 0);
    code = wait_key(fds, count, now_ms() + 30000, 0);
    if (code == 0)
        syscall3(SYS_exit_group, 0, 0, 0);
    /* 離されるまで取得を続け、リピートを Android へ漏らさない。 */
    wait_key(fds, count, now_ms() + 3000, code);
    syscall3(SYS_exit_group, code == KEY_VOLUMEUP ? 42 : 41, 0, 0);
    __builtin_unreachable();
}
