/*
 * EnvShield — KernelSU Supercall UID-Hide Control Tool (ARM64)
 * Communicates directly with KernelSU's anonymous driver fd via reboot() + ioctl().
 * Zero /proc or /sys nodes, root-only ioctl, 16KB ELF aligned.
 */

#include <dirent.h>
#include <errno.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/syscall.h>
#include <unistd.h>

#define KSU_INSTALL_MAGIC1 0xDEADBEEFU
#define KSU_INSTALL_MAGIC2 0xCAFEBABEU

#define KSU_GET_INFO_FLAG_LKM (1U << 0)

struct ksu_get_info_cmd {
    uint32_t version;
    uint32_t flags;
    uint32_t features;
    uint32_t uapi_version;
};

struct ksu_get_info_legacy_cmd {
    uint32_t version;
    uint32_t flags;
    uint32_t features;
};

#define KSU_UID_HIDE_API_VERSION 1U
#define KSU_UID_HIDE_OP_STATUS 0U
#define KSU_UID_HIDE_OP_SET_LIST 1U
#define KSU_UID_HIDE_OP_SET_ENABLE 2U
#define KSU_UID_HIDE_OP_CLEAR 3U
#define KSU_UID_HIDE_MAX_COUNT 2048U
#define KSU_UID_HIDE_FLAG_ENABLED (1U << 0)
#define KSU_UID_HIDE_FLAG_HOOK_ACTIVE (1U << 1)

struct ksu_uid_hide_cmd {
    uint32_t op;
    uint32_t flags;
    uint32_t count;
    uint32_t api_version;
    uint64_t uids;
};

#define KSU_IOCTL_GET_INFO _IOR('K', 2, struct ksu_get_info_cmd)
#define KSU_IOCTL_GET_INFO_LEGACY _IOC(_IOC_READ, 'K', 2, 0)
#define KSU_IOCTL_ENVSHIELD_UID_HIDE _IOWR('K', 0xE1, struct ksu_uid_hide_cmd)

static int open_ksu_fd(int *owned)
{
    DIR *dir = opendir("/proc/self/fd");
    if (dir != NULL) {
        struct dirent *ent;
        char path[64];
        char linkbuf[128];
        while ((ent = readdir(dir)) != NULL) {
            if (ent->d_name[0] < '0' || ent->d_name[0] > '9')
                continue;
            snprintf(path, sizeof(path), "/proc/self/fd/%s", ent->d_name);
            ssize_t n = readlink(path, linkbuf, sizeof(linkbuf) - 1);
            if (n > 0) {
                linkbuf[n] = '\0';
                if (strcmp(linkbuf, "anon_inode:[ksu_driver]") == 0 ||
                    strcmp(linkbuf, "anon_inode:[ksu_driver_su]") == 0) {
                    int fd = atoi(ent->d_name);
                    closedir(dir);
                    *owned = 0;
                    return fd;
                }
            }
        }
        closedir(dir);
    }

    int fd = -1;
    syscall(SYS_reboot, (unsigned long)KSU_INSTALL_MAGIC1,
            (unsigned long)KSU_INSTALL_MAGIC2, 0UL, &fd);
    *owned = (fd >= 0) ? 1 : 0;
    return fd;
}

static int parse_u32(const char *s, uint32_t *out)
{
    if (!s || *s == '\0')
        return -1;
    char *end = NULL;
    errno = 0;
    unsigned long v = strtoul(s, &end, 10);
    if (errno != 0 || end == s || *end != '\0' || v > UINT_MAX)
        return -1;
    *out = (uint32_t)v;
    return 0;
}

static int cmd_status(int fd)
{
    uint32_t ver = 0, flags = 0, uapi = 0;
    struct ksu_get_info_cmd info;
    memset(&info, 0, sizeof(info));
    if (ioctl(fd, KSU_IOCTL_GET_INFO, &info) == 0) {
        ver = info.version;
        flags = info.flags;
        uapi = info.uapi_version;
    } else {
        struct ksu_get_info_legacy_cmd legacy;
        memset(&legacy, 0, sizeof(legacy));
        if (ioctl(fd, KSU_IOCTL_GET_INFO_LEGACY, &legacy) == 0) {
            ver = legacy.version;
            flags = legacy.flags;
        }
    }

    int supported = 0, enabled = 0, hook_active = 0;
    uint32_t count = 0;
    struct ksu_uid_hide_cmd req;
    memset(&req, 0, sizeof(req));
    req.op = KSU_UID_HIDE_OP_STATUS;
    if (ioctl(fd, KSU_IOCTL_ENVSHIELD_UID_HIDE, &req) == 0 &&
        req.api_version == KSU_UID_HIDE_API_VERSION) {
        supported = 1;
        enabled = (req.flags & KSU_UID_HIDE_FLAG_ENABLED) ? 1 : 0;
        hook_active = (req.flags & KSU_UID_HIDE_FLAG_HOOK_ACTIVE) ? 1 : 0;
        count = req.count;
    }

    printf("ksu_version=%u\n", ver);
    printf("ksu_lkm=%d\n", (flags & KSU_GET_INFO_FLAG_LKM) ? 1 : 0);
    printf("ksu_uapi=%u\n", uapi);
    printf("uid_hide_supported=%d\n", supported);
    printf("uid_hide_enabled=%d\n", enabled);
    printf("uid_hide_hook=%d\n", hook_active);
    printf("uid_hide_count=%u\n", count);
    return 0;
}

static int send_uid_list(int fd, const uint32_t *list, uint32_t count)
{
    struct ksu_uid_hide_cmd req;
    memset(&req, 0, sizeof(req));
    req.op = KSU_UID_HIDE_OP_SET_LIST;
    req.count = count;
    req.uids = (uint64_t)(uintptr_t)list;
    if (ioctl(fd, KSU_IOCTL_ENVSHIELD_UID_HIDE, &req) != 0)
        return (errno == ENOTTY) ? 2 : 1;
    printf("%u\n", req.count);
    return 0;
}

static int cmd_sync_args(int fd, int argc, char **argv)
{
    uint32_t buf[KSU_UID_HIDE_MAX_COUNT];
    uint32_t count = 0;
    for (int i = 0; i < argc && count < KSU_UID_HIDE_MAX_COUNT; i++) {
        uint32_t v = 0;
        if (parse_u32(argv[i], &v) == 0)
            buf[count++] = v;
    }
    return send_uid_list(fd, buf, count);
}

static int cmd_sync_file(int fd, const char *path)
{
    FILE *fp = (strcmp(path, "-") == 0) ? stdin : fopen(path, "r");
    if (!fp)
        return 1;
    uint32_t buf[KSU_UID_HIDE_MAX_COUNT];
    uint32_t count = 0;
    char line[64];
    while (fgets(line, sizeof(line), fp) != NULL && count < KSU_UID_HIDE_MAX_COUNT) {
        size_t len = strlen(line);
        while (len > 0 && (line[len - 1] == '\n' || line[len - 1] == '\r' ||
                           line[len - 1] == ' ' || line[len - 1] == '\t')) {
            line[--len] = '\0';
        }
        uint32_t v = 0;
        if (parse_u32(line, &v) == 0)
            buf[count++] = v;
    }
    if (fp != stdin)
        fclose(fp);
    return send_uid_list(fd, buf, count);
}

static int cmd_enable(int fd, int on)
{
    struct ksu_uid_hide_cmd req;
    memset(&req, 0, sizeof(req));
    req.op = KSU_UID_HIDE_OP_SET_ENABLE;
    req.flags = on ? 1U : 0U;
    if (ioctl(fd, KSU_IOCTL_ENVSHIELD_UID_HIDE, &req) != 0)
        return (errno == ENOTTY) ? 2 : 1;
    return 0;
}

static int cmd_clear(int fd)
{
    struct ksu_uid_hide_cmd req;
    memset(&req, 0, sizeof(req));
    req.op = KSU_UID_HIDE_OP_CLEAR;
    if (ioctl(fd, KSU_IOCTL_ENVSHIELD_UID_HIDE, &req) != 0)
        return (errno == ENOTTY) ? 2 : 1;
    return 0;
}

int main(int argc, char **argv)
{
    if (argc < 2) {
        fprintf(stderr, "Usage: ksu-uidctl <status|sync [uids...]|sync-file <path|->|enable <0|1>|clear>\n");
        return 1;
    }

    int owned = 0;
    int fd = open_ksu_fd(&owned);
    if (fd < 0) {
        if (strcmp(argv[1], "status") == 0) {
            printf("ksu_version=0\nksu_lkm=0\nksu_uapi=0\nuid_hide_supported=0\nuid_hide_enabled=0\nuid_hide_hook=0\nuid_hide_count=0\n");
            return 0;
        }
        return 2;
    }

    int rc = 1;
    if (strcmp(argv[1], "status") == 0) {
        rc = cmd_status(fd);
    } else if (strcmp(argv[1], "sync") == 0) {
        rc = cmd_sync_args(fd, argc - 2, argv + 2);
    } else if (strcmp(argv[1], "sync-file") == 0 && argc >= 3) {
        rc = cmd_sync_file(fd, argv[2]);
    } else if (strcmp(argv[1], "enable") == 0 && argc >= 3) {
        rc = cmd_enable(fd, strcmp(argv[2], "0") != 0);
    } else if (strcmp(argv[1], "clear") == 0) {
        rc = cmd_clear(fd);
    } else {
        fprintf(stderr, "Unknown command: %s\n", argv[1]);
        rc = 1;
    }

    if (owned && fd >= 0)
        close(fd);
    return rc;
}
