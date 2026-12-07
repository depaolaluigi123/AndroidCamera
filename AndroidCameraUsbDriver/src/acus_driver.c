/*
 * acus_driver — userspace USB Device driver for AndroidCamera.
 *
 * Receives binary ACUS frames from the phone over ADB forward (USB debug)
 * and feeds a v4l2loopback node so the phone appears as a real webcam in OBS.
 *
 * The phone listens on 127.0.0.1:PORT; we map a host port → device:PORT with
 * `adb forward` (more reliable than `adb reverse` on many ROMs). The host port
 * is picked by adb (`adb forward tcp:0 tcp:PORT`) so every driver instance
 * owns its own forward: two phones on the same device port never share (and
 * steal) one host port.
 *
 * Usage:
 *   acus_driver --probe --serial SERIAL --port 2743
 *   acus_driver --serial SERIAL --port 2743 --device /dev/videoN
 */

#define _GNU_SOURCE
#include "acus_protocol.h"

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <getopt.h>
#include <linux/videodev2.h>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

#define ACUS_DEFAULT_PORT 2743

/* Consecutive failed writes to the loopback before giving up. */
#define MAX_WRITE_FAILURES 200

static volatile sig_atomic_t g_running = 1;

static void on_signal(int sig)
{
    (void)sig;
    g_running = 0;
}

/* Install on_signal WITHOUT SA_RESTART: a SIGTERM must interrupt a blocking
 * read() on the phone socket instead of being restarted transparently. */
static void install_signal_handlers(void)
{
    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_handler = on_signal;
    sigemptyset(&sa.sa_mask);
    sigaction(SIGINT, &sa, NULL);
    sigaction(SIGTERM, &sa, NULL);
    signal(SIGPIPE, SIG_IGN);
}

static uint16_t rd_be16(const uint8_t *p)
{
    return (uint16_t)((p[0] << 8) | p[1]);
}

static uint32_t rd_be32(const uint8_t *p)
{
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

static int read_full(int fd, void *buf, size_t len)
{
    uint8_t *p = buf;
    size_t got = 0;
    while (got < len) {
        ssize_t n = read(fd, p + got, len - got);
        if (n == 0)
            return -1;
        if (n < 0) {
            if (errno == EINTR && g_running)
                continue;
            return -1;
        }
        got += (size_t)n;
    }
    return 0;
}

static int write_full(int fd, const void *buf, size_t len)
{
    const uint8_t *p = buf;
    size_t sent = 0;
    while (sent < len) {
        ssize_t n = write(fd, p + sent, len - sent);
        if (n < 0) {
            if (errno == EINTR && g_running)
                continue;
            return -1;
        }
        sent += (size_t)n;
    }
    return 0;
}

static const char *find_adb(void)
{
    static char path[512];
    const char *env = getenv("ANDROID_HOME");
    if (!env || !env[0])
        env = getenv("ANDROID_SDK_ROOT");
    if (env && env[0]) {
        snprintf(path, sizeof(path), "%s/platform-tools/adb", env);
        if (access(path, X_OK) == 0)
            return path;
    }
    snprintf(path, sizeof(path), "%s/Android/Sdk/platform-tools/adb", getenv("HOME") ? getenv("HOME") : "");
    if (access(path, X_OK) == 0)
        return path;
    if (access("/usr/bin/adb", X_OK) == 0)
        return "/usr/bin/adb";
    if (access("/usr/local/bin/adb", X_OK) == 0)
        return "/usr/local/bin/adb";
    return "adb";
}

static int wait_child(pid_t pid)
{
    int status = 0;
    while (waitpid(pid, &status, 0) < 0) {
        if (errno != EINTR)
            return -1;
    }
    if (WIFEXITED(status))
        return WEXITSTATUS(status);
    return -1;
}

/* Run adb capturing its stdout into out (NUL-terminated, truncated to fit).
 * Capturing is not optional: recent adb versions print the forwarded port on
 * stdout, which would otherwise end up in the middle of the --probe JSON. */
static int run_adb(const char *adb, char *const argv[], char *out, size_t out_len)
{
    int pfd[2];
    if (pipe(pfd) != 0)
        return -1;
    pid_t pid = fork();
    if (pid < 0) {
        close(pfd[0]);
        close(pfd[1]);
        return -1;
    }
    if (pid == 0) {
        dup2(pfd[1], STDOUT_FILENO);
        close(pfd[0]);
        close(pfd[1]);
        execvp(adb, argv);
        _exit(127);
    }
    close(pfd[1]);
    size_t got = 0;
    for (;;) {
        char tmp[256];
        ssize_t n = read(pfd[0], tmp, sizeof(tmp));
        if (n < 0 && errno == EINTR)
            continue;
        if (n <= 0)
            break;
        size_t room = out_len - 1 - got;
        size_t take = (size_t)n < room ? (size_t)n : room;
        memcpy(out + got, tmp, take);
        got += take;
    }
    out[got] = '\0';
    close(pfd[0]);
    return wait_child(pid);
}

/* Forward a host port to the phone's device:PORT and return the host port,
 * or -1 on failure. The host port is allocated by adb (`tcp:0`) so it is
 * private to this process; adb releases without tcp:0 support fall back to
 * the legacy shared mapping host:PORT → device:PORT (*owned is then false). */
static int adb_forward_open(const char *adb, const char *serial, int port, bool *owned)
{
    char out[128];
    char remote[32];
    snprintf(remote, sizeof(remote), "tcp:%d", port);
    char *argv_auto[] = {
        (char *)adb, "-s", (char *)serial, "forward", "tcp:0", remote, NULL
    };
    if (run_adb(adb, argv_auto, out, sizeof(out)) == 0) {
        char *end = NULL;
        long host_port = strtol(out, &end, 10);
        if (end != out && host_port > 0 && host_port <= 65535) {
            *owned = true;
            return (int)host_port;
        }
    }
    char *argv_same[] = {
        (char *)adb, "-s", (char *)serial, "forward", remote, remote, NULL
    };
    if (run_adb(adb, argv_same, out, sizeof(out)) != 0)
        return -1;
    *owned = false;
    return port;
}

static void adb_forward_close(const char *adb, const char *serial, int host_port)
{
    char out[128];
    char local[32];
    snprintf(local, sizeof(local), "tcp:%d", host_port);
    char *argv[] = {
        (char *)adb, "-s", (char *)serial, "forward", "--remove", local, NULL
    };
    run_adb(adb, argv, out, sizeof(out));
}

static int connect_host(const char *host, int port)
{
    char port_s[16];
    snprintf(port_s, sizeof(port_s), "%d", port);
    struct addrinfo hints;
    memset(&hints, 0, sizeof(hints));
    hints.ai_family = AF_UNSPEC;
    hints.ai_socktype = SOCK_STREAM;
    struct addrinfo *res = NULL;
    if (getaddrinfo(host, port_s, &hints, &res) != 0)
        return -1;

    int fd = -1;
    for (struct addrinfo *ai = res; ai != NULL; ai = ai->ai_next) {
        fd = socket(ai->ai_family, ai->ai_socktype, ai->ai_protocol);
        if (fd < 0)
            continue;
        int one = 1;
        setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
        if (connect(fd, ai->ai_addr, ai->ai_addrlen) == 0)
            break;
        close(fd);
        fd = -1;
    }
    freeaddrinfo(res);
    return fd;
}

/* Print s as a JSON string literal (the device name is user-controlled). */
static void json_print_string(FILE *f, const char *s)
{
    fputc('"', f);
    for (const unsigned char *p = (const unsigned char *)s; *p; p++) {
        switch (*p) {
        case '"':
            fputs("\\\"", f);
            break;
        case '\\':
            fputs("\\\\", f);
            break;
        case '\n':
            fputs("\\n", f);
            break;
        case '\r':
            fputs("\\r", f);
            break;
        case '\t':
            fputs("\\t", f);
            break;
        default:
            if (*p < 0x20)
                fprintf(f, "\\u%04x", *p);
            else
                fputc(*p, f);
        }
    }
    fputc('"', f);
}

typedef struct {
    uint16_t width;
    uint16_t height;
    uint16_t fps;
    uint16_t rotation;
    bool jpeg;
    uint8_t jpeg_quality;  /* 10..100; meaningful iff jpeg */
    char name[256];
} acus_info_t;

static int read_handshake(int fd, acus_info_t *info)
{
    uint8_t prefix[4 + 1 + 1 + 2 + 2 + 2 + 2 + 1];
    if (read_full(fd, prefix, sizeof(prefix)) != 0)
        return -1;
    if (memcmp(prefix, ACUS_MAGIC, 4) != 0) {
        fprintf(stderr, "Invalid ACUS magic\n");
        return -1;
    }
    uint8_t version = prefix[4];
    /* ACUS Protocol v1. The version byte is always 1. Refuse anything else
     * so a stale phone/app pairing fails loudly. */
    if (version != ACUS_VERSION) {
        fprintf(stderr, "Unsupported ACUS version %u (expected %d)\n",
                version, ACUS_VERSION);
        return -1;
    }
    info->width = rd_be16(prefix + 6);
    info->height = rd_be16(prefix + 8);
    info->fps = rd_be16(prefix + 10);
    info->rotation = rd_be16(prefix + 12);
    info->jpeg = false;
    info->jpeg_quality = ACUS_DEFAULT_JPEG_QUALITY;

    uint8_t flags = prefix[5];
    uint8_t name_len = prefix[14];
    {
        size_t max_name = sizeof(info->name) - 1;
        if ((size_t)name_len > max_name)
            name_len = (uint8_t)max_name;
    }
    if (name_len > 0) {
        if (read_full(fd, info->name, name_len) != 0)
            return -1;
    }
    info->name[name_len] = '\0';

    /* Trailing bytes are FLAG-DRIVEN (not a fixed pair): exactly 0/1 bytes
     * depending on the JPEG flag. We never read a fixed 1 byte because that
     * desynchronises the receiver for raw YUV streams (flags=0, no trailing
     * bytes) which is the common case.
     *
     *   FLAG_JPEG set → 1 byte  jpeg_quality (10..100)
     *   otherwise    → 0 bytes
     */
    uint8_t extra[1];
    int n_extra = 0;
    if (flags & ACUS_FLAG_JPEG)
        extra[n_extra++] = 0;  /* placeholder, overwritten below */
    if (n_extra > 0) {
        if (read_full(fd, extra, (size_t)n_extra) != 0) {
            fprintf(stderr, "Failed to read ACUS trailing bytes\n");
            return -1;
        }
    }
    if (flags & ACUS_FLAG_JPEG) {
        uint8_t q = extra[0];
        if (q >= 10 && q <= 100)
            info->jpeg_quality = q;
        info->jpeg = true;
    }

    if (info->width == 0 || info->height == 0) {
        fprintf(stderr, "Invalid handshake size %ux%u\n", info->width, info->height);
        return -1;
    }
    return 0;
}

static int v4l2_open_and_format(const char *device, int width, int height, int fps, bool jpeg)
{
    int fd = open(device, O_RDWR | O_NONBLOCK);
    if (fd < 0) {
        /* Some loopback nodes prefer blocking write. */
        fd = open(device, O_RDWR);
    }
    if (fd < 0) {
        perror(device);
        return -1;
    }

    /* Clear nonblock for steady write() pacing. */
    int flags = fcntl(fd, F_GETFL, 0);
    if (flags >= 0)
        fcntl(fd, F_SETFL, flags & ~O_NONBLOCK);

    /* Choose the V4L2 pixel format. JPEG multi-frame (MJPG) requires the
     * loopback to accept V4L2_PIX_FMT_MJPEG; we fall back to V4L2_PIX_FMT_JPEG
     * for single-frame streams when the loopback does not advertise MJPEG. */
    if (jpeg) {
        struct v4l2_format fmt;
        memset(&fmt, 0, sizeof(fmt));
        fmt.type = V4L2_BUF_TYPE_VIDEO_OUTPUT;
        fmt.fmt.pix.width = (uint32_t)width;
        fmt.fmt.pix.height = (uint32_t)height;
        fmt.fmt.pix.pixelformat = V4L2_PIX_FMT_MJPEG;
        fmt.fmt.pix.field = V4L2_FIELD_NONE;
        fmt.fmt.pix.sizeimage = (uint32_t)(width * height * 4);  /* generous cap */
        if (ioctl(fd, VIDIOC_S_FMT, &fmt) == 0)
            goto set_parm;
        memset(&fmt, 0, sizeof(fmt));
        fmt.type = V4L2_BUF_TYPE_VIDEO_OUTPUT;
        fmt.fmt.pix.width = (uint32_t)width;
        fmt.fmt.pix.height = (uint32_t)height;
        fmt.fmt.pix.pixelformat = V4L2_PIX_FMT_JPEG;
        fmt.fmt.pix.field = V4L2_FIELD_NONE;
        fmt.fmt.pix.sizeimage = (uint32_t)(width * height * 4);
        if (ioctl(fd, VIDIOC_S_FMT, &fmt) < 0) {
            perror("VIDIOC_S_FMT (jpeg)");
            close(fd);
            return -1;
        }
      set_parm:
        if (fps > 0) {
            struct v4l2_streamparm parm;
            memset(&parm, 0, sizeof(parm));
            parm.type = V4L2_BUF_TYPE_VIDEO_OUTPUT;
            parm.parm.output.timeperframe.numerator = 1;
            parm.parm.output.timeperframe.denominator = (uint32_t)fps;
            if (ioctl(fd, VIDIOC_S_PARM, &parm) < 0) {
                memset(&parm, 0, sizeof(parm));
                parm.type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
                parm.parm.capture.timeperframe.numerator = 1;
                parm.parm.capture.timeperframe.denominator = (uint32_t)fps;
                ioctl(fd, VIDIOC_S_PARM, &parm);
            }
        }
        return fd;
    }

    struct v4l2_format fmt;
    memset(&fmt, 0, sizeof(fmt));
    fmt.type = V4L2_BUF_TYPE_VIDEO_OUTPUT;
    fmt.fmt.pix.width = (uint32_t)width;
    fmt.fmt.pix.height = (uint32_t)height;
    fmt.fmt.pix.pixelformat = V4L2_PIX_FMT_YUV420;
    fmt.fmt.pix.field = V4L2_FIELD_NONE;
    fmt.fmt.pix.bytesperline = (uint32_t)width;
    fmt.fmt.pix.sizeimage = (uint32_t)(width * height * 3 / 2);
    if (ioctl(fd, VIDIOC_S_FMT, &fmt) < 0) {
        /* Fallback: some builds expose CAPTURE for loopback writers. */
        memset(&fmt, 0, sizeof(fmt));
        fmt.type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
        fmt.fmt.pix.width = (uint32_t)width;
        fmt.fmt.pix.height = (uint32_t)height;
        fmt.fmt.pix.pixelformat = V4L2_PIX_FMT_YUV420;
        fmt.fmt.pix.field = V4L2_FIELD_NONE;
        fmt.fmt.pix.sizeimage = (uint32_t)(width * height * 3 / 2);
        if (ioctl(fd, VIDIOC_S_FMT, &fmt) < 0) {
            perror("VIDIOC_S_FMT");
            close(fd);
            return -1;
        }
    }

    if (fps > 0) {
        struct v4l2_streamparm parm;
        memset(&parm, 0, sizeof(parm));
        parm.type = V4L2_BUF_TYPE_VIDEO_OUTPUT;
        parm.parm.output.timeperframe.numerator = 1;
        parm.parm.output.timeperframe.denominator = (uint32_t)fps;
        if (ioctl(fd, VIDIOC_S_PARM, &parm) < 0) {
            memset(&parm, 0, sizeof(parm));
            parm.type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
            parm.parm.capture.timeperframe.numerator = 1;
            parm.parm.capture.timeperframe.denominator = (uint32_t)fps;
            ioctl(fd, VIDIOC_S_PARM, &parm);
        }
    }
    return fd;
}

/* Copy FRME payloads from the phone socket to the loopback until EOF, a
 * signal or an error. Returns the process exit code (0 = stream ended). */
static int stream_frames(int sock, int vfd, const acus_info_t *info, const char *device)
{
    int rc = 0;
    /* YUV frames have exactly the I420 size announced by the handshake. JPEG
     * frames vary — we pick a generous upper bound (8 MB) that still rejects
     * nonsense traffic. */
    const size_t expected = (size_t)info->width * (size_t)info->height * 3 / 2;
    const size_t max_frame = info->jpeg ? (8u * 1024u * 1024u) : expected;
    size_t frame_cap = expected + 4096;
    uint8_t hdr[12];
    int write_failures = 0;
    uint8_t *frame = malloc(frame_cap);
    if (!frame)
        return 6;

    while (g_running) {
        if (read_full(sock, hdr, sizeof(hdr)) != 0)
            break;
        if (memcmp(hdr, FRME_MAGIC, 4) != 0) {
            fprintf(stderr, "Bad frame magic\n");
            rc = 7;
            break;
        }
        uint32_t seq = rd_be32(hdr + 4);
        uint32_t size = rd_be32(hdr + 8);
        (void)seq;
        if (!info->jpeg && size != expected) {
            /* The loopback format was negotiated from the handshake: a
             * different I420 size means the phone changed resolution and a
             * new handshake (= a new connection) is needed. Writing the
             * frame anyway would only produce a torn image. */
            fprintf(stderr,
                    "Frame size %u does not match the handshake %ux%u "
                    "(%zu bytes): reconnect needed\n",
                    size, info->width, info->height, expected);
            rc = 7;
            break;
        }
        if (size == 0 || size > max_frame) {
            fprintf(stderr, "Invalid frame size %u\n", size);
            rc = 7;
            break;
        }
        if (size > frame_cap) {
            uint8_t *nbuf = realloc(frame, size);
            if (!nbuf) {
                rc = 6;
                break;
            }
            frame = nbuf;
            frame_cap = size;
        }
        if (read_full(sock, frame, size) != 0)
            break;

        /* YUV: exactly one I420 frame. JPEG: forward the whole payload as-is
         * (the loopback node is MJPEG-aware and we trust the FRME size). */
        if (write_full(vfd, frame, size) != 0) {
            int err = errno;
            if (!g_running)
                break;
            if (err == EAGAIN || err == EWOULDBLOCK) {
                usleep(2000);
                continue;
            }
            /* Device busy (e.g. format change) — keep trying briefly, but a
             * permanent error must not leave a "live" driver feeding nothing. */
            if (++write_failures >= MAX_WRITE_FAILURES) {
                fprintf(stderr, "Writing to %s keeps failing: %s\n",
                        device, strerror(err));
                rc = 8;
                break;
            }
            usleep(5000);
            continue;
        }
        write_failures = 0;
    }
    free(frame);
    return rc;
}

static void usage(const char *argv0)
{
    fprintf(stderr,
            "Usage:\n"
            "  %s --probe --serial SERIAL [--port PORT] [--adb PATH]\n"
            "  %s --serial SERIAL --device /dev/videoN [--port PORT] [--adb PATH]\n"
            "\n"
            "Options:\n"
            "  --probe          Read handshake and print JSON, then exit\n"
            "  --serial SERIAL  ADB device serial (not needed with --no-forward)\n"
            "  --port PORT      Phone ACUS port (default %d)\n"
            "  --device PATH    v4l2loopback device to feed\n"
            "  --adb PATH       adb binary (default: auto)\n"
            "  --no-forward     Do not run adb forward: connect to HOST:PORT\n"
            "  --host HOST      Connect host (default 127.0.0.1)\n"
            "\n"
            "The driver negotiates ACUS Protocol v1 with the phone; JPEG\n"
            "compression is picked up automatically and the v4l2loopback\n"
            "node is configured accordingly (V4L2_PIX_FMT_MJPEG for JPEG\n"
            "streams). The adb forward uses a host port picked by adb and is\n"
            "removed on exit.\n",
            argv0, argv0, ACUS_DEFAULT_PORT);
}

int main(int argc, char **argv)
{
    const char *serial = NULL;
    const char *device = NULL;
    const char *adb = NULL;
    const char *host = "127.0.0.1";
    int port = ACUS_DEFAULT_PORT;
    bool probe = false;
    bool do_forward = true;

    static struct option long_opts[] = {
        {"probe", no_argument, 0, 'P'},
        {"serial", required_argument, 0, 's'},
        {"port", required_argument, 0, 'p'},
        {"device", required_argument, 0, 'd'},
        {"adb", required_argument, 0, 'a'},
        {"no-forward", no_argument, 0, 'n'},
        {"no-reverse", no_argument, 0, 'n'}, /* alias */
        {"host", required_argument, 0, 'H'},
        {"help", no_argument, 0, 'h'},
        {0, 0, 0, 0}
    };

    int opt;
    while ((opt = getopt_long(argc, argv, "Ps:p:d:a:nH:h", long_opts, NULL)) != -1) {
        switch (opt) {
        case 'P':
            probe = true;
            break;
        case 's':
            serial = optarg;
            break;
        case 'p':
            port = atoi(optarg);
            break;
        case 'd':
            device = optarg;
            break;
        case 'a':
            adb = optarg;
            break;
        case 'n':
            do_forward = false;
            break;
        case 'H':
            host = optarg;
            break;
        case 'h':
        default:
            usage(argv[0]);
            return opt == 'h' ? 0 : 1;
        }
    }

    if ((do_forward && (!serial || !serial[0])) || port <= 0 || port > 65535) {
        usage(argv[0]);
        return 1;
    }
    if (!probe && (!device || !device[0])) {
        usage(argv[0]);
        return 1;
    }
    if (!adb)
        adb = find_adb();

    install_signal_handlers();

    /* Host port to connect to: the one adb allocated for us, or --port as-is
     * when the caller manages the forward (--no-forward). */
    int host_port = port;
    bool own_forward = false;
    if (do_forward) {
        host_port = adb_forward_open(adb, serial, port, &own_forward);
        if (host_port < 0) {
            fprintf(stderr, "adb forward failed (adb=%s serial=%s port=%d)\n",
                    adb, serial, port);
            return 2;
        }
    }

    int rc = 0;
    int sock = -1;
    int vfd = -1;

    /* Retry connect briefly — phone service may still be binding. */
    int max_attempts = probe ? 8 : 40;
    for (int attempt = 0; attempt < max_attempts && g_running; attempt++) {
        sock = connect_host(host, host_port);
        if (sock >= 0)
            break;
        usleep(probe ? 100000 : 250000);
    }
    if (sock < 0) {
        fprintf(stderr, "Cannot connect to %s:%d%s. "
                        "Is the phone streaming in USB Device mode?\n",
                host, host_port, do_forward ? " via ADB forward" : "");
        rc = 3;
        goto out;
    }

    /* Fail fast when an HTTP server is listening instead of ACUS. */
    {
        struct timeval tv;
        tv.tv_sec = probe ? 1 : 5;
        tv.tv_usec = 0;
        setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    }

    acus_info_t info;
    memset(&info, 0, sizeof(info));
    if (read_handshake(sock, &info) != 0) {
        fprintf(stderr, "ACUS handshake failed\n");
        rc = 4;
        goto out;
    }

    if (probe) {
        const char *pix = info.jpeg ? "mjpeg" : "yuv420p";
        const char *fmt = info.jpeg ? "JPEG" : "YUV";
        /* jpeg_quality is meaningful iff JPEG; for YUV the phone sends 0 and
         * the GUI shows "-". */
        unsigned short jpeg_q = info.jpeg ? info.jpeg_quality : 0;
        printf("{\"deviceName\":");
        json_print_string(stdout, info.name);
        printf(
            ",\"width\":%u,\"height\":%u,"
            "\"outputWidth\":%u,\"outputHeight\":%u,\"fps\":%u,"
            "\"rotation\":%u,\"pixelFormat\":\"%s\",\"format\":\"%s\","
            "\"ready\":true,\"transport\":\"acus\","
            "\"protocol_version\":%d,"
            "\"jpeg_supported\":%s,"
            "\"jpeg_quality\":%u}\n",
            info.width, info.height, info.width, info.height,
            info.fps ? info.fps : 30, info.rotation, pix, fmt,
            ACUS_VERSION,
            info.jpeg ? "true" : "false",
            jpeg_q);
        fflush(stdout);
        goto out;
    }

    fprintf(stderr, "ACUS connected: %s %ux%u@%u → %s",
            info.name, info.width, info.height,
            info.fps ? info.fps : 30, device);
    if (info.jpeg)
        fprintf(stderr, " (JPEG q=%u)", info.jpeg_quality);
    fprintf(stderr, "\n");

    vfd = v4l2_open_and_format(device, info.width, info.height,
                               info.fps ? info.fps : 30, info.jpeg);
    if (vfd < 0) {
        rc = 5;
        goto out;
    }

    rc = stream_frames(sock, vfd, &info, device);
    fprintf(stderr, "acus_driver stopped\n");

out:
    if (vfd >= 0)
        close(vfd);
    if (sock >= 0)
        close(sock);
    if (own_forward)
        adb_forward_close(adb, serial, host_port);
    return rc;
}
