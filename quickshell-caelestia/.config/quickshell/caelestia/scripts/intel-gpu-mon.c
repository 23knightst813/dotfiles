#define _GNU_SOURCE

#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <math.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

enum {
    ENG_RCS = 0,
    ENG_CCS = 1,
    ENG_BCS = 2,
    ENG_VCS = 3,
    ENG_VECS = 4,
    ENG_COUNT = 5
};

typedef struct {
    char driver[16];
    char pci_slot[32];
    char card_path[PATH_MAX];
    char dev_path[PATH_MAX];
    char act_freq_path[PATH_MAX];
    char cur_freq_path[PATH_MAX];
    char max_freq_path[PATH_MAX];
    char temp_path[PATH_MAX];
    bool has_temp;
} gpu_info_t;

typedef struct {
    uint64_t client_id;
    uint64_t cycles[ENG_COUNT];
    uint64_t total_cycles[ENG_COUNT];
    uint64_t busy_ns[ENG_COUNT];
    bool has_cycles[ENG_COUNT];
    bool has_total[ENG_COUNT];
    bool has_ns[ENG_COUNT];
} drm_client_t;

typedef struct {
    drm_client_t *clients;
    size_t count;
    size_t cap;
    unsigned int eng_cap[ENG_COUNT];
    struct timespec ts;
} drm_snapshot_t;

static volatile sig_atomic_t g_stop = 0;

static void handle_signal(int sig) {
    (void)sig;
    g_stop = 1;
}

static char *trim_ascii(char *s) {
    while (*s && isspace((unsigned char)*s))
        s++;
    size_t len = strlen(s);
    while (len > 0 && isspace((unsigned char)s[len - 1]))
        s[--len] = '\0';
    return s;
}

static bool read_text_file(const char *path, char *buf, size_t buf_sz) {
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0)
        return false;

    size_t off = 0;
    while (off + 1 < buf_sz) {
        ssize_t n = read(fd, buf + off, buf_sz - 1 - off);
        if (n > 0) {
            off += (size_t)n;
        } else if (n == 0) {
            break;
        } else if (errno != EINTR) {
            close(fd);
            return false;
        }
    }
    close(fd);
    buf[off] = '\0';
    return off > 0;
}

static bool read_int_file(const char *path, int *out) {
    char buf[64];
    if (!read_text_file(path, buf, sizeof(buf)))
        return false;
    char *end = NULL;
    errno = 0;
    long v = strtol(trim_ascii(buf), &end, 10);
    if (errno != 0 || end == buf || v < INT_MIN || v > INT_MAX)
        return false;
    *out = (int)v;
    return true;
}

static bool read_double_file(const char *path, double *out) {
    char buf[64];
    if (!read_text_file(path, buf, sizeof(buf)))
        return false;
    char *end = NULL;
    errno = 0;
    double v = strtod(trim_ascii(buf), &end);
    if (errno != 0 || end == buf || !isfinite(v))
        return false;
    *out = v;
    return true;
}

static void print_json_escaped(const char *s) {
    putchar('"');
    for (; *s; s++) {
        unsigned char c = (unsigned char)*s;
        if (c == '"' || c == '\\') {
            putchar('\\');
            putchar(c);
        } else if (c == '\b') {
            fputs("\\b", stdout);
        } else if (c == '\f') {
            fputs("\\f", stdout);
        } else if (c == '\n') {
            fputs("\\n", stdout);
        } else if (c == '\r') {
            fputs("\\r", stdout);
        } else if (c == '\t') {
            fputs("\\t", stdout);
        } else if (c < 0x20) {
            printf("\\u%04x", c);
        } else {
            putchar(c);
        }
    }
    putchar('"');
}

static bool is_valid_pci_slot(const char *s) {
    if (!s || !*s)
        return false;
    for (const char *p = s; *p; p++) {
        if (!isxdigit((unsigned char)*p) && *p != ':' && *p != '.')
            return false;
    }
    return true;
}

static bool path_join(char *dst, size_t dst_sz, const char *a, const char *b) {
    size_t la = strlen(a);
    size_t lb = strlen(b);
    if (la + 1 + lb + 1 > dst_sz)
        return false;
    memcpy(dst, a, la);
    dst[la] = '/';
    memcpy(dst + la + 1, b, lb + 1);
    return true;
}

static void find_temp_sensor(gpu_info_t *gpu) {
    char hwmon_dir[PATH_MAX];
    if (!path_join(hwmon_dir, sizeof(hwmon_dir), gpu->dev_path, "hwmon"))
        return;
    DIR *dir = opendir(hwmon_dir);
    if (!dir)
        return;

    struct dirent *ent;
    while ((ent = readdir(dir)) != NULL) {
        if (strncmp(ent->d_name, "hwmon", 5) != 0)
            continue;
        char sub[PATH_MAX];
        char candidate[PATH_MAX];
        if (!path_join(sub, sizeof(sub), hwmon_dir, ent->d_name))
            continue;
        if (!path_join(candidate, sizeof(candidate), sub, "temp1_input"))
            continue;
        int mdeg = 0;
        if (read_int_file(candidate, &mdeg) && mdeg > 0) {
            memcpy(gpu->temp_path, candidate, strlen(candidate) + 1);
            gpu->has_temp = true;
            break;
        }
    }
    closedir(dir);
}

static bool discover_gpu(gpu_info_t *gpu) {
    memset(gpu, 0, sizeof(*gpu));

    DIR *dir = opendir("/sys/class/drm");
    if (!dir)
        return false;

    bool found = false;
    struct dirent *ent;
    while ((ent = readdir(dir)) != NULL) {
        const char *name = ent->d_name;
        if (strncmp(name, "card", 4) != 0 || !isdigit((unsigned char)name[4]))
            continue;
        if (strchr(name, '-') != NULL)
            continue;

        char card_path[PATH_MAX];
        char vendor_path[PATH_MAX];
        char uevent_path[PATH_MAX];
        char dev_link[PATH_MAX];

        if (!path_join(card_path, sizeof(card_path), "/sys/class/drm", name))
            continue;
        if (!path_join(vendor_path, sizeof(vendor_path), card_path, "device/vendor"))
            continue;

        char vendor_buf[64];
        if (!read_text_file(vendor_path, vendor_buf, sizeof(vendor_buf)))
            continue;
        if (strcasecmp(trim_ascii(vendor_buf), "0x8086") != 0)
            continue;

        if (!path_join(dev_link, sizeof(dev_link), card_path, "device"))
            continue;
        if (!realpath(dev_link, gpu->dev_path))
            memcpy(gpu->dev_path, dev_link, strlen(dev_link) + 1);

        if (!path_join(uevent_path, sizeof(uevent_path), gpu->dev_path, "uevent"))
            continue;
        char uevent_buf[2048];
        if (!read_text_file(uevent_path, uevent_buf, sizeof(uevent_buf)))
            continue;

        char *saveptr = NULL;
        for (char *line = strtok_r(uevent_buf, "\n", &saveptr);
             line != NULL;
             line = strtok_r(NULL, "\n", &saveptr)) {
            if (strncmp(line, "PCI_SLOT_NAME=", 14) == 0) {
                snprintf(gpu->pci_slot, sizeof(gpu->pci_slot), "%s", trim_ascii(line + 14));
            } else if (strncmp(line, "DRIVER=", 7) == 0) {
                snprintf(gpu->driver, sizeof(gpu->driver), "%s", trim_ascii(line + 7));
            }
        }

        if (!is_valid_pci_slot(gpu->pci_slot))
            continue;
        if (gpu->driver[0] == '\0')
            snprintf(gpu->driver, sizeof(gpu->driver), "xe");

        memcpy(gpu->card_path, card_path, strlen(card_path) + 1);

        if (strcmp(gpu->driver, "i915") == 0) {
            if (!path_join(gpu->act_freq_path, sizeof(gpu->act_freq_path), gpu->card_path, "gt_act_freq_mhz") ||
                !path_join(gpu->cur_freq_path, sizeof(gpu->cur_freq_path), gpu->card_path, "gt_cur_freq_mhz") ||
                !path_join(gpu->max_freq_path, sizeof(gpu->max_freq_path), gpu->card_path, "gt_RP0_freq_mhz"))
                continue;
            if (access(gpu->max_freq_path, R_OK) != 0)
                path_join(gpu->max_freq_path, sizeof(gpu->max_freq_path), gpu->card_path, "gt_max_freq_mhz");
        } else {
            if (!path_join(gpu->act_freq_path, sizeof(gpu->act_freq_path), gpu->dev_path, "tile0/gt0/freq0/act_freq") ||
                !path_join(gpu->cur_freq_path, sizeof(gpu->cur_freq_path), gpu->dev_path, "tile0/gt0/freq0/cur_freq") ||
                !path_join(gpu->max_freq_path, sizeof(gpu->max_freq_path), gpu->dev_path, "tile0/gt0/freq0/rp0_freq"))
                continue;
            if (access(gpu->max_freq_path, R_OK) != 0)
                path_join(gpu->max_freq_path, sizeof(gpu->max_freq_path), gpu->dev_path, "tile0/gt0/freq0/max_freq");
        }

        find_temp_sensor(gpu);
        found = true;
        break;
    }

    closedir(dir);
    return found;
}

static void strip_token(char *s, const char *tok) {
    size_t tok_len = strlen(tok);
    char *p;
    while ((p = strstr(s, tok)) != NULL)
        memmove(p, p + tok_len, strlen(p + tok_len) + 1);
}

static void clean_gpu_name(const char *raw, char *out, size_t out_sz) {
    char tmp[256];
    const char *colon = strstr(raw, ": ");
    snprintf(tmp, sizeof(tmp), "%s", colon ? colon + 2 : raw);
    char *s = trim_ascii(tmp);

    strip_token(s, "Corporation ");
    strip_token(s, "Series Processors ");

    /* Strip "Core Ultra <digits>V? " prefix left after "Series Processors " removal */
    char *cu = strstr(s, "Core Ultra ");
    if (cu) {
        char *p = cu + 11;
        if (isdigit((unsigned char)*p)) {
            while (isdigit((unsigned char)*p))
                p++;
            if (*p == 'V' || *p == 'v')
                p++;
            while (*p == ' ')
                p++;
            memmove(cu, p, strlen(p) + 1);
        }
    }

    /* Strip trailing "(rev XX)" */
    char *rev = strstr(s, "(rev ");
    if (rev) {
        char *close = strchr(rev, ')');
        if (close && trim_ascii(close + 1)[0] == '\0')
            *rev = '\0';
    }

    s = trim_ascii(s);

    /* Strip trailing " GPU" (case-insensitive) */
    size_t len = strlen(s);
    if (len >= 4 && strcasecmp(s + len - 4, " GPU") == 0)
        s[len - 4] = '\0';

    s = trim_ascii(s);
    if (*s == '\0')
        snprintf(out, out_sz, "Intel Arc GPU");
    else
        snprintf(out, out_sz, "%s", s);
}

static void resolve_gpu_name(const char *pci_slot, char *out, size_t out_sz) {
    snprintf(out, out_sz, "Intel Arc GPU");
    if (!is_valid_pci_slot(pci_slot))
        return;

    char cmd[96];
    snprintf(cmd, sizeof(cmd), "lspci -s %s 2>/dev/null", pci_slot);
    FILE *fp = popen(cmd, "r");
    if (!fp)
        return;

    char line[256];
    if (fgets(line, sizeof(line), fp) != NULL)
        clean_gpu_name(line, out, out_sz);
    pclose(fp);
}

static int parse_engine_index(const char *name) {
    if (strcmp(name, "rcs") == 0 || strcmp(name, "render") == 0)
        return ENG_RCS;
    if (strcmp(name, "ccs") == 0 || strcmp(name, "compute") == 0)
        return ENG_CCS;
    if (strcmp(name, "bcs") == 0 || strcmp(name, "copy") == 0)
        return ENG_BCS;
    if (strcmp(name, "vcs") == 0 || strcmp(name, "video") == 0)
        return ENG_VCS;
    if (strcmp(name, "vecs") == 0 || strcmp(name, "video-enhance") == 0)
        return ENG_VECS;
    return -1;
}

static bool parse_u64(const char *s, uint64_t *out, char **end_out) {
    while (*s && isspace((unsigned char)*s))
        s++;
    if (!isdigit((unsigned char)*s))
        return false;
    char *end = NULL;
    errno = 0;
    unsigned long long v = strtoull(s, &end, 10);
    if (errno != 0 || end == s)
        return false;
    *out = (uint64_t)v;
    if (end_out)
        *end_out = end;
    return true;
}

static bool parse_engine_ns(const char *s, uint64_t *out_ns) {
    char *end = NULL;
    uint64_t v = 0;
    if (!parse_u64(s, &v, &end))
        return false;
    char *unit = trim_ascii(end);
    if (*unit == '\0' || strcmp(unit, "ns") == 0) {
        *out_ns = v;
    } else if (strcmp(unit, "us") == 0) {
        *out_ns = v * 1000ULL;
    } else if (strcmp(unit, "ms") == 0) {
        *out_ns = v * 1000000ULL;
    } else {
        *out_ns = v;
    }
    return true;
}

static bool snapshot_has_client(const drm_snapshot_t *snap, uint64_t cid) {
    for (size_t i = 0; i < snap->count; i++) {
        if (snap->clients[i].client_id == cid)
            return true;
    }
    return false;
}

static void snapshot_add_client(drm_snapshot_t *snap, const drm_client_t *client) {
    if (snap->count == snap->cap) {
        size_t new_cap = snap->cap == 0 ? 32 : snap->cap * 2;
        drm_client_t *tmp = realloc(snap->clients, new_cap * sizeof(*tmp));
        if (!tmp)
            return;
        snap->clients = tmp;
        snap->cap = new_cap;
    }
    snap->clients[snap->count++] = *client;
}

static void snapshot_reset(drm_snapshot_t *snap) {
    snap->count = 0;
    for (int i = 0; i < ENG_COUNT; i++)
        snap->eng_cap[i] = 1;
}

static void snapshot_free(drm_snapshot_t *snap) {
    free(snap->clients);
    snap->clients = NULL;
    snap->count = 0;
    snap->cap = 0;
}

static bool is_numeric_str(const char *s) {
    if (!*s)
        return false;
    for (; *s; s++) {
        if (!isdigit((unsigned char)*s))
            return false;
    }
    return true;
}

static void parse_fdinfo_buf(char *buf, const gpu_info_t *gpu, drm_snapshot_t *snap) {
    bool pdev_match = false;
    bool has_cid = false;
    drm_client_t client;
    memset(&client, 0, sizeof(client));

    unsigned int local_cap[ENG_COUNT];
    for (int i = 0; i < ENG_COUNT; i++)
        local_cap[i] = 1;

    char *saveptr = NULL;
    for (char *line = strtok_r(buf, "\n", &saveptr);
         line != NULL;
         line = strtok_r(NULL, "\n", &saveptr)) {
        if (strncmp(line, "drm-pdev:", 9) == 0) {
            if (strcmp(trim_ascii(line + 9), gpu->pci_slot) == 0)
                pdev_match = true;
            else
                return;
        } else if (strncmp(line, "drm-client-id:", 14) == 0) {
            if (parse_u64(line + 14, &client.client_id, NULL))
                has_cid = true;
        } else if (strncmp(line, "drm-cycles-", 11) == 0) {
            char *colon = strchr(line + 11, ':');
            if (!colon)
                continue;
            *colon = '\0';
            int eng = parse_engine_index(line + 11);
            if (eng >= 0 && parse_u64(colon + 1, &client.cycles[eng], NULL))
                client.has_cycles[eng] = true;
        } else if (strncmp(line, "drm-total-cycles-", 17) == 0) {
            char *colon = strchr(line + 17, ':');
            if (!colon)
                continue;
            *colon = '\0';
            int eng = parse_engine_index(line + 17);
            if (eng >= 0 && parse_u64(colon + 1, &client.total_cycles[eng], NULL))
                client.has_total[eng] = true;
        } else if (strncmp(line, "drm-engine-capacity-", 20) == 0) {
            char *colon = strchr(line + 20, ':');
            if (!colon)
                continue;
            *colon = '\0';
            int eng = parse_engine_index(line + 20);
            uint64_t cap_val = 1;
            if (eng >= 0 && parse_u64(colon + 1, &cap_val, NULL) && cap_val >= 1 && cap_val <= 64)
                local_cap[eng] = (unsigned int)cap_val;
        } else if (strncmp(line, "drm-engine-", 11) == 0) {
            char *colon = strchr(line + 11, ':');
            if (!colon)
                continue;
            *colon = '\0';
            int eng = parse_engine_index(line + 11);
            if (eng >= 0 && parse_engine_ns(colon + 1, &client.busy_ns[eng]))
                client.has_ns[eng] = true;
        }
    }

    if (!pdev_match || !has_cid)
        return;

    for (int i = 0; i < ENG_COUNT; i++) {
        if (local_cap[i] > snap->eng_cap[i])
            snap->eng_cap[i] = local_cap[i];
    }

    if (!snapshot_has_client(snap, client.client_id))
        snapshot_add_client(snap, &client);
}

static void capture_snapshot(const gpu_info_t *gpu, uid_t my_uid, drm_snapshot_t *snap) {
    snapshot_reset(snap);
    clock_gettime(CLOCK_MONOTONIC, &snap->ts);

    int proc_fd = open("/proc", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (proc_fd < 0)
        return;

    DIR *proc_dir = fdopendir(proc_fd);
    if (!proc_dir) {
        close(proc_fd);
        return;
    }

    struct dirent *ent;
    while ((ent = readdir(proc_dir)) != NULL) {
        if (!is_numeric_str(ent->d_name))
            continue;

        struct stat st;
        if (fstatat(proc_fd, ent->d_name, &st, 0) != 0)
            continue;
        if (!S_ISDIR(st.st_mode) || st.st_uid != my_uid)
            continue;

        int pid_fd = openat(proc_fd, ent->d_name, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
        if (pid_fd < 0)
            continue;

        int fd_dir_fd = openat(pid_fd, "fd", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
        int fdinfo_dir_fd = (fd_dir_fd >= 0)
            ? openat(pid_fd, "fdinfo", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
            : -1;
        close(pid_fd);

        if (fd_dir_fd < 0)
            continue;
        if (fdinfo_dir_fd < 0) {
            close(fd_dir_fd);
            continue;
        }

        DIR *fd_dir = fdopendir(fd_dir_fd);
        if (!fd_dir) {
            close(fd_dir_fd);
            close(fdinfo_dir_fd);
            continue;
        }

        struct dirent *fd_ent;
        while ((fd_ent = readdir(fd_dir)) != NULL) {
            if (!is_numeric_str(fd_ent->d_name))
                continue;

            char target[128];
            ssize_t tlen = readlinkat(fd_dir_fd, fd_ent->d_name, target, sizeof(target) - 1);
            if (tlen <= 0)
                continue;
            target[tlen] = '\0';
            if (strncmp(target, "/dev/dri/", 9) != 0)
                continue;

            int info_fd = openat(fdinfo_dir_fd, fd_ent->d_name, O_RDONLY | O_CLOEXEC);
            if (info_fd < 0)
                continue;

            char buf[4096];
            size_t off = 0;
            while (off + 1 < sizeof(buf)) {
                ssize_t n = read(info_fd, buf + off, sizeof(buf) - 1 - off);
                if (n > 0) {
                    off += (size_t)n;
                } else if (n == 0) {
                    break;
                } else if (errno != EINTR) {
                    off = 0;
                    break;
                }
            }
            close(info_fd);

            if (off > 0) {
                buf[off] = '\0';
                parse_fdinfo_buf(buf, gpu, snap);
            }
        }

        closedir(fd_dir);
        close(fdinfo_dir_fd);
    }

    closedir(proc_dir);
}

static const drm_client_t *find_client(const drm_snapshot_t *snap, uint64_t cid) {
    for (size_t i = 0; i < snap->count; i++) {
        if (snap->clients[i].client_id == cid)
            return &snap->clients[i];
    }
    return NULL;
}

static double clamp01(double v) {
    if (!isfinite(v) || v < 0.0)
        return 0.0;
    if (v > 1.0)
        return 1.0;
    return v;
}

static void compute_utilization(const drm_snapshot_t *prev, const drm_snapshot_t *curr, double out_eng[ENG_COUNT], double *out_pct) {
    int64_t dt_wall_ns = ((int64_t)curr->ts.tv_sec - (int64_t)prev->ts.tv_sec) * 1000000000LL +
                         ((int64_t)curr->ts.tv_nsec - (int64_t)prev->ts.tv_nsec);

    double cycles_sum[ENG_COUNT] = {0};
    double ns_sum[ENG_COUNT] = {0};
    bool used_cycles[ENG_COUNT] = {false};

    for (size_t i = 0; i < curr->count; i++) {
        const drm_client_t *c2 = &curr->clients[i];
        const drm_client_t *c1 = find_client(prev, c2->client_id);
        if (!c1)
            continue;

        for (int e = 0; e < ENG_COUNT; e++) {
            if (c2->has_cycles[e] && c2->has_total[e] && c1->has_cycles[e] && c1->has_total[e]) {
                if (c2->cycles[e] >= c1->cycles[e] && c2->total_cycles[e] > c1->total_cycles[e]) {
                    uint64_t dc = c2->cycles[e] - c1->cycles[e];
                    uint64_t dt = c2->total_cycles[e] - c1->total_cycles[e];
                    cycles_sum[e] += (double)dc / (double)dt;
                    used_cycles[e] = true;
                }
            } else if (dt_wall_ns > 0 && c2->has_ns[e] && c1->has_ns[e]) {
                if (c2->busy_ns[e] >= c1->busy_ns[e]) {
                    uint64_t dns = c2->busy_ns[e] - c1->busy_ns[e];
                    ns_sum[e] += (double)dns / (double)dt_wall_ns;
                }
            }
        }
    }

    double max_pct = 0.0;
    for (int e = 0; e < ENG_COUNT; e++) {
        unsigned int cap = curr->eng_cap[e] >= 1 ? curr->eng_cap[e] : 1;
        double raw = used_cycles[e] ? cycles_sum[e] : ns_sum[e];
        out_eng[e] = clamp01(raw / (double)cap);
        if (out_eng[e] > max_pct)
            max_pct = out_eng[e];
    }
    *out_pct = max_pct;
}

static void timespec_add_ms(struct timespec *ts, int ms) {
    ts->tv_sec += ms / 1000;
    ts->tv_nsec += (long)(ms % 1000) * 1000000L;
    if (ts->tv_nsec >= 1000000000L) {
        ts->tv_sec += 1;
        ts->tv_nsec -= 1000000000L;
    }
}

static bool sleep_until(const struct timespec *target) {
    while (!g_stop) {
        int rc = clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, target, NULL);
        if (rc == 0)
            return true;
        if (rc != EINTR)
            return false;
    }
    return false;
}

static int run_probe(void) {
    gpu_info_t gpu;
    if (!discover_gpu(&gpu)) {
        puts("{\"available\":false}");
        return 0;
    }

    char name[256];
    resolve_gpu_name(gpu.pci_slot, name, sizeof(name));

    int max_freq = 0;
    read_int_file(gpu.max_freq_path, &max_freq);

    fputs("{\"available\":true,\"driver\":", stdout);
    print_json_escaped(gpu.driver);
    fputs(",\"pciSlot\":", stdout);
    print_json_escaped(gpu.pci_slot);
    fputs(",\"name\":", stdout);
    print_json_escaped(name);
    printf(",\"maxFreq\":%d,\"hasTemp\":%s}\n",
           max_freq > 0 ? max_freq : 0,
           gpu.has_temp ? "true" : "false");
    fflush(stdout);
    return 0;
}

static int run_monitor(int interval_ms) {
    gpu_info_t gpu;
    if (!discover_gpu(&gpu))
        return 1;

    prctl(PR_SET_PDEATHSIG, SIGTERM);
    if (getppid() == 1)
        return 0;

    signal(SIGPIPE, SIG_IGN);
    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_handler = handle_signal;
    sigemptyset(&sa.sa_mask);
    sigaction(SIGTERM, &sa, NULL);
    sigaction(SIGINT, &sa, NULL);

    uid_t my_uid = getuid();
    int max_freq = 0;
    read_int_file(gpu.max_freq_path, &max_freq);

    drm_snapshot_t snap_a = {0};
    drm_snapshot_t snap_b = {0};
    drm_snapshot_t *prev = &snap_a;
    drm_snapshot_t *curr = &snap_b;

    capture_snapshot(&gpu, my_uid, prev);

    struct timespec next_wake;
    clock_gettime(CLOCK_MONOTONIC, &next_wake);
    int warmup_ms = interval_ms < 200 ? interval_ms : 200;
    timespec_add_ms(&next_wake, warmup_ms);

    while (!g_stop) {
        if (!sleep_until(&next_wake))
            break;

        capture_snapshot(&gpu, my_uid, curr);

        double eng[ENG_COUNT] = {0};
        double pct = 0.0;
        compute_utilization(prev, curr, eng, &pct);

        int act_freq = 0;
        int cur_freq = 0;
        read_int_file(gpu.act_freq_path, &act_freq);
        read_int_file(gpu.cur_freq_path, &cur_freq);
        if (max_freq <= 0)
            read_int_file(gpu.max_freq_path, &max_freq);

        int freq = 0;
        if (act_freq > 0)
            freq = act_freq;
        else if (pct >= 0.01 && cur_freq > 0)
            freq = cur_freq;

        char temp_json[32] = "null";
        if (gpu.has_temp) {
            double mdeg = 0.0;
            if (read_double_file(gpu.temp_path, &mdeg) && mdeg > 0.0)
                snprintf(temp_json, sizeof(temp_json), "%.1f", mdeg / 1000.0);
        }

        printf("{\"pct\":%.4f,\"rcs\":%.4f,\"ccs\":%.4f,\"bcs\":%.4f,\"vcs\":%.4f,\"vecs\":%.4f,\"freq\":%d,\"maxFreq\":%d,\"temp\":%s}\n",
               pct, eng[ENG_RCS], eng[ENG_CCS], eng[ENG_BCS], eng[ENG_VCS], eng[ENG_VECS],
               freq, max_freq > 0 ? max_freq : 0, temp_json);

        if (fflush(stdout) != 0 || ferror(stdout))
            break;

        drm_snapshot_t *tmp = prev;
        prev = curr;
        curr = tmp;

        clock_gettime(CLOCK_MONOTONIC, &next_wake);
        timespec_add_ms(&next_wake, interval_ms);
    }

    snapshot_free(&snap_a);
    snapshot_free(&snap_b);
    return 0;
}

int main(int argc, char **argv) {
    bool probe = false;
    int interval_ms = 1000;

    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--probe") == 0) {
            probe = true;
        } else if (strcmp(argv[i], "--interval") == 0 && i + 1 < argc) {
            long val = strtol(argv[++i], NULL, 10);
            if (val < 250)
                val = 250;
            else if (val > 60000)
                val = 60000;
            interval_ms = (int)val;
        } else {
            fprintf(stderr, "Usage: %s [--probe | --interval <ms>]\n", argv[0]);
            return 2;
        }
    }

    return probe ? run_probe() : run_monitor(interval_ms);
}
