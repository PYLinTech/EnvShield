/*
 * EnvShield — Shared config trailer & Android package-path utilities
 * Shared between dex2oat-guard (bound over /apex/.../dex2oat{64,32})
 * and dex2oat-ctl (root CLI for scope sync & tainted ODEX scanning).
 */
#ifndef ENVSHIELD_DEX2OAT_CFG_H
#define ENVSHIELD_DEX2OAT_CFG_H

#include <stddef.h>
#include <stdint.h>
#include <string.h>

#define DEX2OAT_CFG_BLOCK_SIZE   16384u
#define DEX2OAT_CFG_MAGIC_LEN    16u
#define DEX2OAT_CFG_HEADER_SIZE  32u
#define DEX2OAT_CFG_MAX_PAYLOAD  (DEX2OAT_CFG_BLOCK_SIZE - DEX2OAT_CFG_HEADER_SIZE - 1u)
#define DEX2OAT_CFG_VERSION      1u

#define DEX2OAT_FLAG_GUARD_ON    (1u << 0)
#define DEX2OAT_FLAG_ALL_APPS    (1u << 1)

static const uint8_t kDex2OatCfgMagic[DEX2OAT_CFG_MAGIC_LEN] = {
    'E', 'S', '_', 'D', '2', 'O', '_', 'C',
    'F', 'G', '_', 'V', '1',  0,   0,   0
};

static inline uint32_t d2o_le32_read(const uint8_t *p) {
    return (uint32_t)p[0] |
           ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) |
           ((uint32_t)p[3] << 24);
}

static inline void d2o_le32_write(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v & 0xffu);
    p[1] = (uint8_t)((v >> 8) & 0xffu);
    p[2] = (uint8_t)((v >> 16) & 0xffu);
    p[3] = (uint8_t)((v >> 24) & 0xffu);
}

static inline uint32_t d2o_crc32_update(uint32_t crc, const uint8_t *buf, size_t len) {
    crc = ~crc;
    for (size_t i = 0; i < len; i++) {
        crc ^= (uint32_t)buf[i];
        for (int b = 0; b < 8; b++) {
            uint32_t mask = -(crc & 1u);
            crc = (crc >> 1) ^ (0xEDB88320u & mask);
        }
    }
    return ~crc;
}

static inline uint32_t d2o_cfg_calc_crc(const uint8_t *block, uint32_t payload_len) {
    uint32_t crc = d2o_crc32_update(0u, block + 16u, 12u);
    if (payload_len > 0u) {
        crc = d2o_crc32_update(crc, block + DEX2OAT_CFG_HEADER_SIZE, payload_len);
    }
    return crc;
}

typedef struct {
    uint32_t flags;
    uint32_t payload_len;
    const char *payload; /* points inside caller's 16KB block buffer */
} dex2oat_cfg_view_t;

static inline int d2o_cfg_parse(const uint8_t *block, size_t block_len, dex2oat_cfg_view_t *out) {
    if (!block || block_len != DEX2OAT_CFG_BLOCK_SIZE || !out) return 0;
    if (memcmp(block, kDex2OatCfgMagic, DEX2OAT_CFG_MAGIC_LEN) != 0) return 0;
    uint32_t version = d2o_le32_read(block + 16u);
    uint32_t flags = d2o_le32_read(block + 20u);
    uint32_t payload_len = d2o_le32_read(block + 24u);
    uint32_t stored_crc = d2o_le32_read(block + 28u);
    if (version != DEX2OAT_CFG_VERSION) return 0;
    if (payload_len > DEX2OAT_CFG_MAX_PAYLOAD) return 0;
    if (d2o_cfg_calc_crc(block, payload_len) != stored_crc) return 0;
    out->flags = flags;
    out->payload_len = payload_len;
    out->payload = (const char *)(block + DEX2OAT_CFG_HEADER_SIZE);
    return 1;
}

static inline void d2o_cfg_build(uint8_t *block, uint32_t flags, const char *payload, uint32_t payload_len) {
    memset(block, 0, DEX2OAT_CFG_BLOCK_SIZE);
    memcpy(block, kDex2OatCfgMagic, DEX2OAT_CFG_MAGIC_LEN);
    if (payload_len > DEX2OAT_CFG_MAX_PAYLOAD) payload_len = DEX2OAT_CFG_MAX_PAYLOAD;
    d2o_le32_write(block + 16u, DEX2OAT_CFG_VERSION);
    d2o_le32_write(block + 20u, flags);
    d2o_le32_write(block + 24u, payload_len);
    if (payload && payload_len > 0u) {
        memcpy(block + DEX2OAT_CFG_HEADER_SIZE, payload, payload_len);
    }
    uint32_t crc = d2o_cfg_calc_crc(block, payload_len);
    d2o_le32_write(block + 28u, crc);
    /* Sentinel newline keeps POSIX sed -i byte-length-invariant on install-time socket patching */
    block[DEX2OAT_CFG_BLOCK_SIZE - 1u] = '\n';
}

static inline int d2o_is_valid_pkg(const char *s, size_t len) {
    if (!s || len < 3u || len >= 192u) return 0;
    if (!((s[0] >= 'a' && s[0] <= 'z') || (s[0] >= 'A' && s[0] <= 'Z'))) return 0;
    int has_dot = 0;
    for (size_t i = 0; i < len; i++) {
        char c = s[i];
        int ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
                 (c >= '0' && c <= '9') || c == '_' || c == '.';
        if (!ok) return 0;
        if (c == '.') {
            if (i + 1u == len || s[i + 1u] == '.') return 0;
            has_dot = 1;
        }
    }
    return has_dot;
}

/*
 * Extract user-installed package name from an Android /data/app, /data/user,
 * /data/user_de, /data/data, or /mnt/expand/<uuid>/{app,user,user_de} path.
 * Returns 1 if path belongs to a user app (and writes pkg to out), 0 otherwise
 * (e.g. /system/framework/services.jar, /apex/..., /system_ext/..., /product/...).
 */
static inline int d2o_extract_user_pkg(const char *path, char *out, size_t out_sz) {
    if (!path || !out || out_sz < 4u) return 0;
    const char *p = path;

    /* Handle adoptable storage: /mnt/expand/<uuid>/... */
    if (strncmp(p, "/mnt/expand/", 12u) == 0) {
        p += 12u;
        const char *slash = strchr(p, '/');
        if (!slash || slash == p) return 0;
        p = slash; /* now at "/app/..." or "/user/..." */
    } else if (strncmp(p, "/data/", 6u) == 0) {
        p += 5u; /* now at "/app/...", "/user/...", "/user_de/...", "/data/..." */
    } else {
        return 0;
    }

    int strip_dash_suffix = 0;
    if (strncmp(p, "/app/", 5u) == 0) {
        p += 5u;
        /* Android 11+ randomized parent directory: /data/app/~~<rand>/<pkg>-<rand>/... */
        if (p[0] == '~' && p[1] == '~') {
            const char *slash = strchr(p, '/');
            if (!slash) return 0;
            p = slash + 1;
        }
        strip_dash_suffix = 1;
    } else if (strncmp(p, "/user/", 6u) == 0 || strncmp(p, "/user_de/", 9u) == 0) {
        p += (p[5] == '/') ? 6u : 9u;
        const char *u = p;
        while (*u >= '0' && *u <= '9') u++;
        if (u == p || *u != '/') return 0;
        p = u + 1;
    } else if (strncmp(p, "/data/", 6u) == 0) {
        p += 6u;
    } else {
        return 0;
    }

    if (*p == '\0' || *p == '/') return 0;
    const char *seg_end = strchr(p, '/');
    size_t seg_len = seg_end ? (size_t)(seg_end - p) : strlen(p);
    if (strip_dash_suffix) {
        /* Package names cannot contain '-'; Android appends -<base64url>== (which may contain '-') */
        const char *dash = (const char *)memchr(p, '-', seg_len);
        if (dash) seg_len = (size_t)(dash - p);
    }

    if (seg_len == 0u || seg_len >= out_sz || !d2o_is_valid_pkg(p, seg_len)) return 0;
    memcpy(out, p, seg_len);
    out[seg_len] = '\0';
    return 1;
}

static inline int d2o_pkg_in_scope(const char *payload, uint32_t payload_len, const char *pkg) {
    if (!payload || payload_len == 0u || !pkg) return 0;
    size_t pkg_len = strlen(pkg);
    if (pkg_len == 0u) return 0;

    size_t pos = 0u;
    while (pos < payload_len) {
        size_t start = pos;
        while (pos < payload_len && payload[pos] != '\n' && payload[pos] != '\0') {
            pos++;
        }
        size_t len = pos - start;
        if (len == pkg_len && memcmp(payload + start, pkg, pkg_len) == 0) {
            return 1;
        }
        if (pos < payload_len && payload[pos] == '\0') break;
        pos++;
    }
    return 0;
}

#endif /* ENVSHIELD_DEX2OAT_CFG_H */
