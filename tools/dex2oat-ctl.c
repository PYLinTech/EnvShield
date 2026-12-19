/*
 * EnvShield — Vector dex2oat Guard Controller & Tainted ODEX Scanner
 *
 * Commands:
 *   dex2oat-ctl sync <guard_bin> <enabled 0|1> [modules_config.db]
 *   dex2oat-ctl status <guard_bin>
 *   dex2oat-ctl scan-tainted <guard_bin> [data_app_dir]
 *   dex2oat-ctl check-path <guard_bin> <target_path>
 *
 * Reads Vector's SQLite DB via dlopen("libsqlite.so") against a private WAL-safe
 * temp copy (zero lock contention, zero reliance on /system/bin/sqlite3).
 */
#define _GNU_SOURCE
#include <dirent.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include "dex2oat_cfg.h"

#define SQLITE_OK             0
#define SQLITE_ROW            100
#define SQLITE_DONE           101
#define SQLITE_OPEN_READONLY  0x00000001
#define SQLITE_OPEN_READWRITE 0x00000002

#define ODEX_SCAN_BYTES       131072u
#define ODEX_NEEDLE           "inline-max-code-units="
#define ODEX_NEEDLE_LEN       22u

typedef struct sqlite3 sqlite3;
typedef struct sqlite3_stmt sqlite3_stmt;

typedef int (*fn_sqlite3_open_v2)(const char *, sqlite3 **, int, const char *);
typedef int (*fn_sqlite3_prepare_v2)(sqlite3 *, const char *, int, sqlite3_stmt **, const char **);
typedef int (*fn_sqlite3_step)(sqlite3_stmt *);
typedef const unsigned char *(*fn_sqlite3_column_text)(sqlite3_stmt *, int);
typedef int (*fn_sqlite3_column_int)(sqlite3_stmt *, int);
typedef int (*fn_sqlite3_finalize)(sqlite3_stmt *);
typedef int (*fn_sqlite3_close)(sqlite3 *);

static int read_trailer(const char *bin_path, uint8_t *block, dex2oat_cfg_view_t *view) {
    int fd = open(bin_path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return 0;

    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_size < (off_t)DEX2OAT_CFG_BLOCK_SIZE) {
        close(fd);
        return 0;
    }
    off_t off = st.st_size - (off_t)DEX2OAT_CFG_BLOCK_SIZE;
    size_t got = 0u;
    while (got < DEX2OAT_CFG_BLOCK_SIZE) {
        ssize_t r = pread(fd, block + got, DEX2OAT_CFG_BLOCK_SIZE - got, off + (off_t)got);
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

static int count_scope_entries(const char *payload, uint32_t payload_len) {
    int cnt = 0;
    size_t pos = 0u;
    while (pos < payload_len) {
        size_t start = pos;
        while (pos < payload_len && payload[pos] != '\n' && payload[pos] != '\0') pos++;
        if (pos > start) cnt++;
        if (pos < payload_len && payload[pos] == '\0') break;
        pos++;
    }
    return cnt;
}

static int copy_file(const char *src, const char *dst) {
    int sfd = open(src, O_RDONLY | O_CLOEXEC);
    if (sfd < 0) return -1;
    int dfd = open(dst, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
    if (dfd < 0) {
        close(sfd);
        return -1;
    }
    uint8_t buf[16384];
    for (;;) {
        ssize_t r = read(sfd, buf, sizeof(buf));
        if (r < 0) {
            if (errno == EINTR) continue;
            close(sfd);
            close(dfd);
            return -1;
        }
        if (r == 0) break;
        size_t pos = 0u;
        while (pos < (size_t)r) {
            ssize_t w = write(dfd, buf + pos, (size_t)r - pos);
            if (w < 0) {
                if (errno == EINTR) continue;
                close(sfd);
                close(dfd);
                return -1;
            }
            pos += (size_t)w;
        }
    }
    close(sfd);
    close(dfd);
    return 0;
}

static void *open_sqlite_lib(void) {
    static const char *const kLibs[] = {
        "libsqlite.so",
        "/system/lib64/libsqlite.so",
        "libsqlite3.so",
        "libsqlite3.so.0",
        "/usr/lib/libsqlite3.dylib",
        "/opt/homebrew/opt/sqlite/lib/libsqlite3.dylib"
    };
    for (size_t i = 0; i < sizeof(kLibs) / sizeof(kLibs[0]); i++) {
        void *h = dlopen(kLibs[i], RTLD_LAZY);
        if (h) return h;
    }
    return NULL;
}

typedef struct {
    char payload[DEX2OAT_CFG_MAX_PAYLOAD + 1u];
    uint32_t payload_len;
    int scope_count;
    int all_apps;
} scope_result_t;

static int query_vector_db(const char *db_path, scope_result_t *res) {
    memset(res, 0, sizeof(*res));
    if (!db_path || db_path[0] == '\0') return 0;

    struct stat st;
    if (stat(db_path, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size == 0) {
        return 0; /* Fresh install without Vector DB yet -> 0 scoped user apps */
    }

    void *lib = open_sqlite_lib();
    if (!lib) {
        fprintf(stderr, "dex2oat-ctl: failed to load libsqlite\n");
        return -1;
    }

    fn_sqlite3_open_v2 p_open = (fn_sqlite3_open_v2)dlsym(lib, "sqlite3_open_v2");
    fn_sqlite3_prepare_v2 p_prep = (fn_sqlite3_prepare_v2)dlsym(lib, "sqlite3_prepare_v2");
    fn_sqlite3_step p_step = (fn_sqlite3_step)dlsym(lib, "sqlite3_step");
    fn_sqlite3_column_text p_text = (fn_sqlite3_column_text)dlsym(lib, "sqlite3_column_text");
    fn_sqlite3_column_int p_int = (fn_sqlite3_column_int)dlsym(lib, "sqlite3_column_int");
    fn_sqlite3_finalize p_fin = (fn_sqlite3_finalize)dlsym(lib, "sqlite3_finalize");
    fn_sqlite3_close p_close = (fn_sqlite3_close)dlsym(lib, "sqlite3_close");
    if (!p_open || !p_prep || !p_step || !p_text || !p_int || !p_fin || !p_close) {
        dlclose(lib);
        fprintf(stderr, "dex2oat-ctl: missing sqlite3 symbols\n");
        return -1;
    }

    /* Copy DB (+ optional WAL) to a private temp location so vectord locks are never touched */
    const char *tmp_base = getenv("TMPDIR");
    if (!tmp_base || access(tmp_base, W_OK) != 0) {
        tmp_base = (access("/data/adb/envshield", W_OK) == 0) ? "/data/adb/envshield" : "/tmp";
    }
    char tmp_db[512], tmp_wal[544], tmp_shm[544], src_wal[544];
    if (snprintf(tmp_db, sizeof(tmp_db), "%s/.es_vscope_%d.db", tmp_base, (int)getpid()) >= (int)sizeof(tmp_db) ||
        snprintf(tmp_wal, sizeof(tmp_wal), "%s-wal", tmp_db) >= (int)sizeof(tmp_wal) ||
        snprintf(tmp_shm, sizeof(tmp_shm), "%s-shm", tmp_db) >= (int)sizeof(tmp_shm) ||
        snprintf(src_wal, sizeof(src_wal), "%s-wal", db_path) >= (int)sizeof(src_wal)) {
        dlclose(lib);
        return -1;
    }

    int use_copy = 0;
    const char *open_target = db_path;
    int open_flags = SQLITE_OPEN_READONLY;
    if (copy_file(db_path, tmp_db) == 0) {
        use_copy = 1;
        if (stat(src_wal, &st) == 0 && st.st_size > 0) {
            (void)copy_file(src_wal, tmp_wal);
        }
        open_target = tmp_db;
        open_flags = SQLITE_OPEN_READWRITE;
    }

    sqlite3 *db = NULL;
    if (p_open(open_target, &db, open_flags, NULL) != SQLITE_OK || !db) {
        if (db) p_close(db);
        if (use_copy) {
            unlink(tmp_db);
            unlink(tmp_wal);
            unlink(tmp_shm);
        }
        dlclose(lib);
        fprintf(stderr, "dex2oat-ctl: failed to open %s\n", db_path);
        return -1;
    }

    /* 1. Check if any enabled module has auto_include = 1 */
    sqlite3_stmt *stmt = NULL;
    const char *q_auto =
        "SELECT COALESCE(MAX(auto_include), 0) FROM modules "
        "WHERE enabled = 1 AND module_pkg_name != 'lspd';";
    if (p_prep(db, q_auto, -1, &stmt, NULL) == SQLITE_OK && stmt) {
        if (p_step(stmt) == SQLITE_ROW) {
            if (p_int(stmt, 0) != 0) res->all_apps = 1;
        }
        p_fin(stmt);
    }

    /* 2. Collect distinct app scopes of enabled modules (skip system/android pseudonames) */
    int q_rc = 0;
    stmt = NULL;
    const char *q_scope =
        "SELECT DISTINCT s.app_pkg_name "
        "FROM scope s INNER JOIN modules m ON s.mid = m.mid "
        "WHERE m.enabled = 1 AND m.module_pkg_name != 'lspd' "
        "ORDER BY s.app_pkg_name;";
    if (p_prep(db, q_scope, -1, &stmt, NULL) == SQLITE_OK && stmt) {
        int sr;
        while ((sr = p_step(stmt)) == SQLITE_ROW) {
            const char *pkg = (const char *)p_text(stmt, 0);
            if (!pkg) continue;
            size_t len = strlen(pkg);
            if (strcmp(pkg, "system") == 0 || strcmp(pkg, "android") == 0) continue;
            if (!d2o_is_valid_pkg(pkg, len)) continue;
            if (d2o_pkg_in_scope(res->payload, res->payload_len, pkg)) continue;

            if (res->payload_len + len + 1u > DEX2OAT_CFG_MAX_PAYLOAD) {
                /* Safe overflow fallback: never miss a scoped app */
                res->all_apps = 1;
                break;
            }
            memcpy(res->payload + res->payload_len, pkg, len);
            res->payload_len += (uint32_t)len;
            res->payload[res->payload_len++] = '\n';
            res->payload[res->payload_len] = '\0';
            res->scope_count++;
        }
        if (sr != SQLITE_DONE && !res->all_apps) {
            q_rc = -1;
        }
        p_fin(stmt);
    }

    p_close(db);
    if (use_copy) {
        unlink(tmp_db);
        unlink(tmp_wal);
        unlink(tmp_shm);
    }
    dlclose(lib);
    return q_rc;
}

static int cmd_sync(const char *bin_path, int enabled, const char *db_path) {
    uint8_t cur_block[DEX2OAT_CFG_BLOCK_SIZE];
    dex2oat_cfg_view_t cur_view;
    int has_valid_cur = read_trailer(bin_path, cur_block, &cur_view);
    if (!has_valid_cur) {
        fprintf(stderr, "dex2oat-ctl: %s lacks valid config trailer\n", bin_path);
        return 1;
    }

    scope_result_t sc;
    memset(&sc, 0, sizeof(sc));
    if (enabled && db_path && db_path[0] != '\0') {
        if (query_vector_db(db_path, &sc) != 0) {
            /* Safe fallback if DB unreadable: keep guard on only if safe, or mark all_apps */
            sc.all_apps = 1;
        }
    }

    uint32_t flags = 0u;
    if (enabled) flags |= DEX2OAT_FLAG_GUARD_ON;
    if (sc.all_apps) flags |= DEX2OAT_FLAG_ALL_APPS;

    uint8_t new_block[DEX2OAT_CFG_BLOCK_SIZE];
    d2o_cfg_build(new_block, flags, sc.payload, sc.payload_len);

    int changed = 0;
    if (memcmp(cur_block, new_block, DEX2OAT_CFG_BLOCK_SIZE) != 0) {
        int fd = -1;
        for (int attempt = 0; attempt < 25; attempt++) {
            fd = open(bin_path, O_RDWR | O_CLOEXEC);
            if (fd >= 0) break;
            if (errno != ETXTBSY && errno != EINTR) break;
            usleep(100000);
        }
        if (fd < 0) {
            fprintf(stderr, "dex2oat-ctl: cannot open %s for update: %s\n", bin_path, strerror(errno));
            return 1;
        }
        struct stat st;
        if (fstat(fd, &st) != 0 || st.st_size < (off_t)DEX2OAT_CFG_BLOCK_SIZE) {
            close(fd);
            return 1;
        }
        off_t off = st.st_size - (off_t)DEX2OAT_CFG_BLOCK_SIZE;
        size_t written = 0u;
        while (written < DEX2OAT_CFG_BLOCK_SIZE) {
            ssize_t w = pwrite(fd, new_block + written, DEX2OAT_CFG_BLOCK_SIZE - written, off + (off_t)written);
            if (w < 0) {
                if (errno == EINTR) continue;
                close(fd);
                return 1;
            }
            written += (size_t)w;
        }
        close(fd);
        changed = 1;
    }

    printf("enabled=%d\nall_apps=%d\nscope_count=%d\nchanged=%d\n",
           enabled ? 1 : 0, sc.all_apps ? 1 : 0, sc.scope_count, changed);
    return 0;
}

static int cmd_status(const char *bin_path) {
    uint8_t block[DEX2OAT_CFG_BLOCK_SIZE];
    dex2oat_cfg_view_t view;
    if (!read_trailer(bin_path, block, &view)) {
        printf("valid=0\nenabled=0\nall_apps=0\nscope_count=0\n");
        return 1;
    }
    int en = (view.flags & DEX2OAT_FLAG_GUARD_ON) ? 1 : 0;
    int all = (view.flags & DEX2OAT_FLAG_ALL_APPS) ? 1 : 0;
    int scnt = count_scope_entries(view.payload, view.payload_len);
    printf("valid=1\nenabled=%d\nall_apps=%d\nscope_count=%d\n", en, all, scnt);
    return 0;
}

static int odex_is_tainted(const char *odex_path, uint8_t *buf) {
    int fd = open(odex_path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return 0;
    size_t got = 0u;
    while (got < ODEX_SCAN_BYTES) {
        ssize_t r = read(fd, buf + got, ODEX_SCAN_BYTES - got);
        if (r < 0) {
            if (errno == EINTR) continue;
            break;
        }
        if (r == 0) break;
        got += (size_t)r;
    }
    close(fd);
    if (got < ODEX_NEEDLE_LEN) return 0;
    return memmem(buf, got, ODEX_NEEDLE, ODEX_NEEDLE_LEN) != NULL;
}

static int scan_pkg_dir_tainted(const char *pkg_dir, uint8_t *buf) {
    char oat_dir[1024];
    int n = snprintf(oat_dir, sizeof(oat_dir), "%s/oat", pkg_dir);
    if (n < 0 || (size_t)n >= sizeof(oat_dir)) return 0;
    DIR *od = opendir(oat_dir);
    if (!od) return 0;

    int tainted = 0;
    struct dirent *arch_ent;
    while (!tainted && (arch_ent = readdir(od)) != NULL) {
        if (arch_ent->d_name[0] == '.') continue;
        char arch_dir[1300];
        n = snprintf(arch_dir, sizeof(arch_dir), "%s/%s", oat_dir, arch_ent->d_name);
        if (n < 0 || (size_t)n >= sizeof(arch_dir)) continue;
        DIR *ad = opendir(arch_dir);
        if (!ad) continue;
        struct dirent *fe;
        while ((fe = readdir(ad)) != NULL) {
            size_t nlen = strlen(fe->d_name);
            if (nlen <= 5u || strcmp(fe->d_name + nlen - 5u, ".odex") != 0) continue;
            char fpath[1600];
            n = snprintf(fpath, sizeof(fpath), "%s/%s", arch_dir, fe->d_name);
            if (n < 0 || (size_t)n >= sizeof(fpath)) continue;
            if (odex_is_tainted(fpath, buf)) {
                tainted = 1;
                break;
            }
        }
        closedir(ad);
    }
    closedir(od);
    return tainted;
}

static void check_app_entry(const char *entry_dir, const char *entry_name,
                            const dex2oat_cfg_view_t *cfg, uint8_t *buf) {
    size_t slen = strlen(entry_name);
    const char *dash = (const char *)memchr(entry_name, '-', slen);
    if (dash) slen = (size_t)(dash - entry_name);
    if (slen >= 192u || !d2o_is_valid_pkg(entry_name, slen)) return;

    char pkg[192];
    memcpy(pkg, entry_name, slen);
    pkg[slen] = '\0';

    if (d2o_pkg_in_scope(cfg->payload, cfg->payload_len, pkg)) return;
    if (scan_pkg_dir_tainted(entry_dir, buf)) {
        printf("%s\n", pkg);
    }
}

static int cmd_scan_tainted(const char *bin_path, const char *data_app_dir) {
    uint8_t block[DEX2OAT_CFG_BLOCK_SIZE];
    dex2oat_cfg_view_t cfg;
    if (!read_trailer(bin_path, block, &cfg)) return 0;
    if (!(cfg.flags & DEX2OAT_FLAG_GUARD_ON) || (cfg.flags & DEX2OAT_FLAG_ALL_APPS)) {
        return 0;
    }

    DIR *root = opendir(data_app_dir);
    if (!root) return 0;

    uint8_t *buf = (uint8_t *)malloc(ODEX_SCAN_BYTES);
    if (!buf) {
        closedir(root);
        return 1;
    }

    struct dirent *e;
    while ((e = readdir(root)) != NULL) {
        if (e->d_name[0] == '.') continue;
        char sub[512];
        int sn = snprintf(sub, sizeof(sub), "%s/%s", data_app_dir, e->d_name);
        if (sn < 0 || (size_t)sn >= sizeof(sub)) continue;

        if (e->d_name[0] == '~' && e->d_name[1] == '~') {
            DIR *rd = opendir(sub);
            if (!rd) continue;
            struct dirent *pe;
            while ((pe = readdir(rd)) != NULL) {
                if (pe->d_name[0] == '.') continue;
                char pdir[800];
                int pn = snprintf(pdir, sizeof(pdir), "%s/%s", sub, pe->d_name);
                if (pn < 0 || (size_t)pn >= sizeof(pdir)) continue;
                check_app_entry(pdir, pe->d_name, &cfg, buf);
            }
            closedir(rd);
        } else {
            check_app_entry(sub, e->d_name, &cfg, buf);
        }
    }

    free(buf);
    closedir(root);
    return 0;
}

static int cmd_check_path(const char *bin_path, const char *target_path) {
    uint8_t block[DEX2OAT_CFG_BLOCK_SIZE];
    dex2oat_cfg_view_t cfg;
    if (!read_trailer(bin_path, block, &cfg) ||
        !(cfg.flags & DEX2OAT_FLAG_GUARD_ON) ||
        (cfg.flags & DEX2OAT_FLAG_ALL_APPS)) {
        printf("deinline\n");
        return 0;
    }
    char pkg[192];
    if (d2o_extract_user_pkg(target_path, pkg, sizeof(pkg)) &&
        !d2o_pkg_in_scope(cfg.payload, cfg.payload_len, pkg)) {
        printf("passthrough:%s\n", pkg);
    } else {
        printf("deinline\n");
    }
    return 0;
}

int main(int argc, char **argv) {
    if (argc < 3) {
        fprintf(stderr, "Usage: dex2oat-ctl <sync|status|scan-tainted|check-path> <guard_bin> [args...]\n");
        return 2;
    }
    const char *cmd = argv[1];
    const char *bin_path = argv[2];

    if (strcmp(cmd, "sync") == 0) {
        if (argc < 4) return 2;
        int enabled = (strcmp(argv[3], "1") == 0) ? 1 : 0;
        const char *db_path = (argc >= 5) ? argv[4] : "/data/adb/lspd/config/modules_config.db";
        return cmd_sync(bin_path, enabled, db_path);
    }
    if (strcmp(cmd, "status") == 0) {
        return cmd_status(bin_path);
    }
    if (strcmp(cmd, "scan-tainted") == 0) {
        const char *app_dir = (argc >= 4) ? argv[3] : "/data/app";
        return cmd_scan_tainted(bin_path, app_dir);
    }
    if (strcmp(cmd, "check-path") == 0) {
        if (argc < 4) return 2;
        return cmd_check_path(bin_path, argv[3]);
    }
    return 2;
}
