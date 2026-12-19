/*
 * EnvShield — Scope-Filtered Vector dex2oat Wrapper (ARM64 / ARM32)
 *
 * Replaces Vector's bin/dex2oat64 (and bin/dex2oat32) with a minimal, zero-bloat
 * native wrapper that speaks Vector Dex2OatServer's exact abstract-socket FD protocol:
 *   - System framework / APEX / system-partition targets and Vector-scoped user apps
 *     receive full Vector behavior (--inline-max-code-units=0 + LD_PRELOAD liboat_hook).
 *   - Non-scoped user apps (/data/app, /data/user*, /data/data) are passed through
 *     directly to stock dex2oat with zero --inline-max-code-units=0 and zero LD_PRELOAD,
 *     eliminating ART ODEX inlining fingerprints on Android 11-18 while restoring full
 *     ART inlining performance.
 *
 * Config & scope allowlist are read from the 16KB CRC32-verified trailer at EOF of
 * /proc/self/exe (no extra files, mounts, sockets, or SELinux rules required).
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/sendfile.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/un.h>
#include <unistd.h>

#include "dex2oat_cfg.h"

extern char **environ;

/*
 * Exact 32-byte placeholder patched in-place by customize.sh alongside daemon.apk.
 * Kept as a single contiguous ASCII literal in .rodata.
 */
static const char kSockName[33] = "5291374ceda0aef7c5d86cd2a4f6a3ac";

static int recv_fd_once(int sock) {
    uint8_t dummy = 0;
    struct iovec iov;
    iov.iov_base = &dummy;
    iov.iov_len = sizeof(dummy);

    union {
        struct cmsghdr align;
        uint8_t buf[CMSG_SPACE(sizeof(int))];
    } cmsg_buf;
    memset(&cmsg_buf, 0, sizeof(cmsg_buf));

    struct msghdr msg;
    memset(&msg, 0, sizeof(msg));
    msg.msg_iov = &iov;
    msg.msg_iovlen = 1;
    msg.msg_control = cmsg_buf.buf;
    msg.msg_controllen = sizeof(cmsg_buf.buf);

    ssize_t n;
    do {
        n = recvmsg(sock, &msg, 0);
    } while (n < 0 && errno == EINTR);
    if (n <= 0) return -1;

    for (struct cmsghdr *c = CMSG_FIRSTHDR(&msg); c != NULL; c = CMSG_NXTHDR(&msg, c)) {
        if (c->cmsg_level == SOL_SOCKET &&
            c->cmsg_type == SCM_RIGHTS &&
            c->cmsg_len >= CMSG_LEN(sizeof(int))) {
            int fd = -1;
            memcpy(&fd, CMSG_DATA(c), sizeof(fd));
            return fd;
        }
    }
    return -1;
}

static int request_server_fd(int32_t idx) {
    int sock = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (sock < 0) return -1;

    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    addr.sun_path[0] = '\0';
    memcpy(addr.sun_path + 1, kSockName, 32u);
    socklen_t addrlen = (socklen_t)(offsetof(struct sockaddr_un, sun_path) + 1u + 32u);

    int rc;
    do {
        rc = connect(sock, (const struct sockaddr *)&addr, addrlen);
    } while (rc < 0 && errno == EINTR);
    if (rc < 0) {
        close(sock);
        return -1;
    }

    ssize_t wn;
    do {
        wn = write(sock, &idx, sizeof(idx));
    } while (wn < 0 && errno == EINTR);
    if (wn != (ssize_t)sizeof(idx)) {
        close(sock);
        return -1;
    }

    int fd = recv_fd_once(sock);

    /* Drain peer EOF cleanly (matches upstream protocol) */
    uint8_t drain[4];
    (void)read(sock, drain, sizeof(drain));
    close(sock);

    if (fd >= 0) {
        int fl = fcntl(fd, F_GETFD);
        if (fl >= 0 && (fl & FD_CLOEXEC)) {
            (void)fcntl(fd, F_SETFD, fl & ~FD_CLOEXEC);
        }
    }
    return fd;
}

static int copy_to_memfd(int src_fd) {
    struct stat st;
    if (fstat(src_fd, &st) != 0 || st.st_size <= 0) return src_fd;

    int mfd = (int)syscall(__NR_memfd_create, "liboat_hook_memfd", 0u);
    if (mfd < 0) return src_fd;

    off_t off = 0;
    size_t remaining = (size_t)st.st_size;
    while (remaining > 0u) {
        ssize_t sent = sendfile(mfd, src_fd, &off, remaining);
        if (sent < 0) {
            if (errno == EINTR) continue;
            break;
        }
        if (sent == 0) break;
        remaining -= (size_t)sent;
    }

    if (remaining > 0u) {
        /* Fallback read/write copy if sendfile is unsupported on source fs */
        if (lseek(src_fd, 0, SEEK_SET) < 0 || ftruncate(mfd, 0) < 0 || lseek(mfd, 0, SEEK_SET) < 0) {
            close(mfd);
            return src_fd;
        }
        uint8_t buf[8192];
        size_t total = 0u;
        for (;;) {
            ssize_t r = read(src_fd, buf, sizeof(buf));
            if (r < 0) {
                if (errno == EINTR) continue;
                close(mfd);
                return src_fd;
            }
            if (r == 0) break;
            size_t pos = 0u;
            while (pos < (size_t)r) {
                ssize_t w = write(mfd, buf + pos, (size_t)r - pos);
                if (w < 0) {
                    if (errno == EINTR) continue;
                    close(mfd);
                    return src_fd;
                }
                pos += (size_t)w;
            }
            total += (size_t)r;
        }
        if (total != (size_t)st.st_size) {
            close(mfd);
            return src_fd;
        }
    }

    (void)lseek(mfd, 0, SEEK_SET);
    close(src_fd);
    return mfd;
}

static int load_self_cfg(uint8_t *block, dex2oat_cfg_view_t *view) {
    int fd = open("/proc/self/exe", O_RDONLY | O_CLOEXEC);
    if (fd < 0) return 0;

    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_size < (off_t)DEX2OAT_CFG_BLOCK_SIZE) {
        close(fd);
        return 0;
    }

    off_t offset = st.st_size - (off_t)DEX2OAT_CFG_BLOCK_SIZE;
    size_t got = 0u;
    while (got < DEX2OAT_CFG_BLOCK_SIZE) {
        ssize_t r = pread(fd, block + got, DEX2OAT_CFG_BLOCK_SIZE - got, offset + (off_t)got);
        if (r < 0) {
            if (errno == EINTR) continue;
            close(fd);
            return 0;
        }
        if (r == 0) break;
        got += (size_t)r;
    }
    close(fd);

    if (got != DEX2OAT_CFG_BLOCK_SIZE) return 0;
    return d2o_cfg_parse(block, DEX2OAT_CFG_BLOCK_SIZE, view);
}

static const char *match_target_path_arg(const char *arg) {
    static const char *const kPrefixes[] = {
        "--zip-location=",
        "--dex-file=",
        "--dex-location=",
        "--oat-file=",
        "--oat-location=",
        "--app-image-file="
    };
    for (size_t i = 0; i < sizeof(kPrefixes) / sizeof(kPrefixes[0]); i++) {
        size_t plen = strlen(kPrefixes[i]);
        if (strncmp(arg, kPrefixes[i], plen) == 0) {
            return arg + plen;
        }
    }
    return NULL;
}

static int should_deinline(int argc, char **argv) {
    static uint8_t cfg_block[DEX2OAT_CFG_BLOCK_SIZE];
    dex2oat_cfg_view_t cfg;
    if (!load_self_cfg(cfg_block, &cfg)) {
        return 1; /* Fail-safe: preserve Vector default behavior */
    }
    if (!(cfg.flags & DEX2OAT_FLAG_GUARD_ON)) {
        return 1; /* Guard explicitly disabled */
    }
    if (cfg.flags & DEX2OAT_FLAG_ALL_APPS) {
        return 1; /* An enabled Vector module has auto_include=1 */
    }

    int found_user_pkg = 0;
    int matched_scope = 0;
    int found_non_user_target = 0;

    for (int i = 1; i < argc; i++) {
        if (!argv[i]) continue;
        const char *val = match_target_path_arg(argv[i]);
        if (!val || val[0] != '/') continue;
        if (strncmp(val, "/proc/", 6u) == 0) continue;

        char pkg[192];
        if (d2o_extract_user_pkg(val, pkg, sizeof(pkg))) {
            found_user_pkg = 1;
            if (d2o_pkg_in_scope(cfg.payload, cfg.payload_len, pkg)) {
                matched_scope = 1;
                break;
            }
        } else {
            found_non_user_target = 1;
        }
    }

    /* Only bypass --inline-max-code-units=0 for pure non-scoped user app compilations */
    if (found_user_pkg && !found_non_user_target && !matched_scope) {
        return 0;
    }
    return 1;
}

int main(int argc, char **argv) {
#if defined(__aarch64__) || defined(__x86_64__)
    int32_t dex_idx = (argc > 0 && argv[0] && strstr(argv[0], "dex2oatd")) ? 3 : 2;
    int32_t hook_idx = 5;
    const char *linker = "/apex/com.android.runtime/bin/linker64";
    const char *linker_fallback = "/system/bin/linker64";
#else
    int32_t dex_idx = (argc > 0 && argv[0] && strstr(argv[0], "dex2oatd")) ? 1 : 0;
    int32_t hook_idx = 4;
    const char *linker = "/apex/com.android.runtime/bin/linker";
    const char *linker_fallback = "/system/bin/linker";
#endif

    int dex_fd = request_server_fd(dex_idx);
    if (dex_fd < 0) {
        return 1;
    }

    if (access(linker, X_OK) != 0) {
        linker = linker_fallback;
    }

    int deinline = should_deinline(argc, argv);

    char fd_path[64];
    snprintf(fd_path, sizeof(fd_path), "/proc/self/fd/%d", dex_fd);

    int has_inline_flag = 0;
    for (int i = 1; i < argc; i++) {
        if (argv[i] && strncmp(argv[i], "--inline-max-code-units=", 24u) == 0) {
            has_inline_flag = 1;
            break;
        }
    }

    size_t extra = (deinline && !has_inline_flag) ? 1u : 0u;
    size_t count = (size_t)(argc > 0 ? argc : 1) + 1u + extra + 1u;
    char **new_argv = (char **)malloc(count * sizeof(char *));
    if (!new_argv) {
        close(dex_fd);
        return 1;
    }

    size_t pos = 0u;
    new_argv[pos++] = (char *)linker;
    new_argv[pos++] = fd_path;
    for (int i = 1; i < argc; i++) {
        new_argv[pos++] = argv[i];
    }
    if (deinline && !has_inline_flag) {
        new_argv[pos++] = (char *)"--inline-max-code-units=0";
    }
    new_argv[pos] = NULL;

    unsetenv("LD_LIBRARY_PATH");

    if (deinline) {
        int hook_fd = request_server_fd(hook_idx);
        if (hook_fd >= 0) {
            hook_fd = copy_to_memfd(hook_fd);
            char preload_val[64];
            snprintf(preload_val, sizeof(preload_val), "/proc/self/fd/%d", hook_fd);
            setenv("LD_PRELOAD", preload_val, 1);
        }
        if (argc > 0 && argv[0]) {
            setenv("DEX2OAT_CMD", argv[0], 1);
        }
    }

    execve(linker, new_argv, environ);
    free(new_argv);
    return 2;
}
