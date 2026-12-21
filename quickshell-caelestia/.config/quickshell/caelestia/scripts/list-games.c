#define _GNU_SOURCE

#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <limits.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
#include <unistd.h>

/* ── Small utilities ─────────────────────────────────────────────────────── */

static void *xmalloc(size_t n) {
    void *p = malloc(n ? n : 1);
    if (!p)
        exit(1);
    return p;
}

static void *xcalloc(size_t count, size_t size) {
    void *p = calloc(count ? count : 1, size ? size : 1);
    if (!p)
        exit(1);
    return p;
}

static void *xrealloc(void *ptr, size_t n) {
    void *p = realloc(ptr, n ? n : 1);
    if (!p)
        exit(1);
    return p;
}

static char *xstrdup(const char *s) {
    if (!s)
        return xstrdup("");
    size_t len = strlen(s);
    char *copy = xmalloc(len + 1);
    memcpy(copy, s, len + 1);
    return copy;
}

static char *xstrndup(const char *s, size_t n) {
    char *copy = xmalloc(n + 1);
    memcpy(copy, s, n);
    copy[n] = '\0';
    return copy;
}

static char *strtolower_dup(const char *s) {
    size_t len = strlen(s);
    char *out = xmalloc(len + 1);
    for (size_t i = 0; i < len; i++)
        out[i] = (char)tolower((unsigned char)s[i]);
    out[len] = '\0';
    return out;
}

static char *trim_inplace(char *s) {
    while (*s && isspace((unsigned char)*s))
        s++;
    size_t len = strlen(s);
    while (len > 0 && isspace((unsigned char)s[len - 1]))
        s[--len] = '\0';
    return s;
}

static bool is_file(const char *path) {
    struct stat st;
    return stat(path, &st) == 0 && S_ISREG(st.st_mode);
}

static bool is_dir(const char *path) {
    struct stat st;
    return stat(path, &st) == 0 && S_ISDIR(st.st_mode);
}

static bool file_exists(const char *path) {
    struct stat st;
    return stat(path, &st) == 0;
}

static long long file_size(const char *path) {
    struct stat st;
    if (stat(path, &st) != 0 || !S_ISREG(st.st_mode))
        return -1;
    return (long long)st.st_size;
}

static long long file_mtime(const char *path) {
    struct stat st;
    if (stat(path, &st) != 0)
        return -1;
    return (long long)st.st_mtime;
}

static char *str_alnum_lower_dup(const char *s) {
    size_t len = strlen(s);
    char *out = xmalloc(len + 1);
    size_t pos = 0;
    for (size_t i = 0; i < len; i++) {
        unsigned char c = (unsigned char)s[i];
        if (isalnum(c))
            out[pos++] = (char)tolower(c);
    }
    out[pos] = '\0';
    return out;
}

static char *get_self_exe(const char *argv0) {
    char buf[PATH_MAX];
    ssize_t n = readlink("/proc/self/exe", buf, sizeof(buf) - 1);
    if (n > 0) {
        buf[n] = '\0';
        return xstrdup(buf);
    }
    if (argv0 && realpath(argv0, buf))
        return xstrdup(buf);
    return xstrdup(argv0 ? argv0 : "list-games");
}

static char *read_entire_file(const char *path, size_t *out_len) {
    FILE *fp = fopen(path, "rb");
    if (!fp)
        return NULL;
    size_t cap = 4096;
    size_t len = 0;
    char *buf = xmalloc(cap);
    for (;;) {
        if (len + 4096 + 1 > cap) {
            cap *= 2;
            if (cap > 64 * 1024 * 1024) {
                free(buf);
                fclose(fp);
                return NULL;
            }
            buf = xrealloc(buf, cap);
        }
        size_t n = fread(buf + len, 1, 4096, fp);
        len += n;
        if (n < 4096)
            break;
    }
    fclose(fp);
    buf[len] = '\0';
    if (out_len)
        *out_len = len;
    return buf;
}

static char *path_join(const char *a, const char *b) {
    size_t la = strlen(a);
    size_t lb = strlen(b);
    bool need_slash = la > 0 && a[la - 1] != '/';
    char *out = xmalloc(la + (need_slash ? 1 : 0) + lb + 1);
    memcpy(out, a, la);
    size_t pos = la;
    if (need_slash)
        out[pos++] = '/';
    memcpy(out + pos, b, lb);
    out[pos + lb] = '\0';
    return out;
}

static bool find_in_path(const char *exe) {
    const char *path_env = getenv("PATH");
    if (!path_env || !*path_env)
        return false;
    const char *p = path_env;
    while (*p) {
        const char *colon = strchr(p, ':');
        size_t dir_len = colon ? (size_t)(colon - p) : strlen(p);
        if (dir_len > 0) {
            size_t exe_len = strlen(exe);
            char *cand = xmalloc(dir_len + 1 + exe_len + 1);
            memcpy(cand, p, dir_len);
            cand[dir_len] = '/';
            memcpy(cand + dir_len + 1, exe, exe_len + 1);
            bool ok = (access(cand, X_OK) == 0 && is_file(cand));
            free(cand);
            if (ok)
                return true;
        }
        if (!colon)
            break;
        p = colon + 1;
    }
    return false;
}

static bool ends_with_ci(const char *s, const char *suffix) {
    size_t ls = strlen(s);
    size_t lf = strlen(suffix);
    if (ls < lf)
        return false;
    return strcasecmp(s + ls - lf, suffix) == 0;
}

static bool starts_with(const char *s, const char *prefix) {
    return strncmp(s, prefix, strlen(prefix)) == 0;
}

static bool is_unreserved_uri_char(unsigned char c) {
    return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') ||
           (c >= '0' && c <= '9') || c == '-' || c == '.' ||
           c == '_' || c == '~' || c == '/';
}

static char *path_to_uri(const char *path) {
    if (!path || !*path)
        return xstrdup("");
    char resolved[PATH_MAX];
    if (!realpath(path, resolved))
        return xstrdup("");
    if (!is_file(resolved))
        return xstrdup("");

    static const char hex[] = "0123456789ABCDEF";
    size_t len = strlen(resolved);
    char *uri = xmalloc(7 + len * 3 + 1);
    memcpy(uri, "file://", 7);
    size_t pos = 7;
    for (size_t i = 0; i < len; i++) {
        unsigned char c = (unsigned char)resolved[i];
        if (is_unreserved_uri_char(c)) {
            uri[pos++] = (char)c;
        } else {
            uri[pos++] = '%';
            uri[pos++] = hex[(c >> 4) & 0xF];
            uri[pos++] = hex[c & 0xF];
        }
    }
    uri[pos] = '\0';
    return uri;
}

static void json_print_str(const char *s) {
    putchar('"');
    if (s) {
        for (const unsigned char *p = (const unsigned char *)s; *p; p++) {
            switch (*p) {
            case '"':  fputs("\\\"", stdout); break;
            case '\\': fputs("\\\\", stdout); break;
            case '\b': fputs("\\b", stdout); break;
            case '\f': fputs("\\f", stdout); break;
            case '\n': fputs("\\n", stdout); break;
            case '\r': fputs("\\r", stdout); break;
            case '\t': fputs("\\t", stdout); break;
            default:
                if (*p < 0x20)
                    printf("\\u%04x", *p);
                else
                    putchar(*p);
                break;
            }
        }
    }
    putchar('"');
}

/* ── String list / set ───────────────────────────────────────────────────── */

typedef struct {
    char **items;
    size_t len;
    size_t cap;
} StrVec;

static void strvec_push(StrVec *v, char *owned) {
    if (v->len == v->cap) {
        v->cap = v->cap ? v->cap * 2 : 8;
        v->items = xrealloc(v->items, v->cap * sizeof(char *));
    }
    v->items[v->len++] = owned;
}

static bool strvec_contains(const StrVec *v, const char *s) {
    for (size_t i = 0; i < v->len; i++) {
        if (strcmp(v->items[i], s) == 0)
            return true;
    }
    return false;
}

static bool strvec_add_unique(StrVec *v, const char *s) {
    if (strvec_contains(v, s))
        return false;
    strvec_push(v, xstrdup(s));
    return true;
}

static void strvec_add_real_dir_unique(StrVec *v, const char *dir) {
    char resolved[PATH_MAX];
    if (!realpath(dir, resolved))
        return;
    if (!is_dir(resolved))
        return;
    strvec_add_unique(v, resolved);
}

static void strvec_free(StrVec *v) {
    for (size_t i = 0; i < v->len; i++)
        free(v->items[i]);
    free(v->items);
    v->items = NULL;
    v->len = v->cap = 0;
}

/* ── Game list ───────────────────────────────────────────────────────────── */

typedef struct {
    char *id;
    char *name;
    char *source;
    char *keywords;
    char *image;
    char *icon_name;
    long long last_played;
    StrVec command;
} Game;

typedef struct {
    Game *items;
    size_t len;
    size_t cap;
    StrVec seen_ids;
} GameList;

static bool game_list_has_id(const GameList *gl, const char *id) {
    return strvec_contains(&gl->seen_ids, id);
}

static void game_list_add(GameList *gl, Game g) {
    if (strvec_contains(&gl->seen_ids, g.id)) {
        free(g.id);
        free(g.name);
        free(g.source);
        free(g.keywords);
        free(g.image);
        free(g.icon_name);
        strvec_free(&g.command);
        return;
    }
    strvec_add_unique(&gl->seen_ids, g.id);
    if (gl->len == gl->cap) {
        gl->cap = gl->cap ? gl->cap * 2 : 16;
        gl->items = xrealloc(gl->items, gl->cap * sizeof(Game));
    }
    gl->items[gl->len++] = g;
}

static void game_list_free(GameList *gl) {
    for (size_t i = 0; i < gl->len; i++) {
        free(gl->items[i].id);
        free(gl->items[i].name);
        free(gl->items[i].source);
        free(gl->items[i].keywords);
        free(gl->items[i].image);
        free(gl->items[i].icon_name);
        strvec_free(&gl->items[i].command);
    }
    free(gl->items);
    strvec_free(&gl->seen_ids);
}

static int cmp_games(const void *a, const void *b) {
    const Game *ga = (const Game *)a;
    const Game *gb = (const Game *)b;
    if (ga->last_played != gb->last_played)
        return (ga->last_played > gb->last_played) ? -1 : 1;
    int c = strcasecmp(ga->name, gb->name);
    if (c != 0)
        return c;
    return strcmp(ga->id, gb->id);
}

static void game_list_print_json(const GameList *gl) {
    putchar('[');
    for (size_t i = 0; i < gl->len; i++) {
        const Game *g = &gl->items[i];
        if (i > 0)
            putchar(',');
        fputs("{\"id\":", stdout);
        json_print_str(g->id);
        fputs(",\"name\":", stdout);
        json_print_str(g->name);
        fputs(",\"source\":", stdout);
        json_print_str(g->source);
        fputs(",\"keywords\":", stdout);
        json_print_str(g->keywords);
        fputs(",\"image\":", stdout);
        json_print_str(g->image);
        fputs(",\"iconName\":", stdout);
        json_print_str(g->icon_name);
        printf(",\"lastPlayed\":%lld,\"command\":[", g->last_played);
        for (size_t j = 0; j < g->command.len; j++) {
            if (j > 0)
                putchar(',');
            json_print_str(g->command.items[j]);
        }
        fputs("]}", stdout);
    }
    puts("]");
}

/* ── Minimal bounds-safe JSON parser (for Heroic metadata) ───────────────── */

typedef enum {
    J_NULL,
    J_BOOL,
    J_NUM,
    J_STR,
    J_ARRAY,
    J_OBJECT
} JsonType;

typedef struct JsonVal JsonVal;

typedef struct {
    char *key;
    JsonVal *val;
} JsonPair;

struct JsonVal {
    JsonType type;
    union {
        bool b;
        double num;
        char *str;
        struct {
            JsonVal **items;
            size_t len;
            size_t cap;
        } arr;
        struct {
            JsonPair *pairs;
            size_t len;
            size_t cap;
        } obj;
    } u;
};

typedef struct {
    const char *s;
    size_t len;
    size_t pos;
    int depth;
} JsonParser;

static void json_free(JsonVal *v) {
    if (!v)
        return;
    switch (v->type) {
    case J_STR:
        free(v->u.str);
        break;
    case J_ARRAY:
        for (size_t i = 0; i < v->u.arr.len; i++)
            json_free(v->u.arr.items[i]);
        free(v->u.arr.items);
        break;
    case J_OBJECT:
        for (size_t i = 0; i < v->u.obj.len; i++) {
            free(v->u.obj.pairs[i].key);
            json_free(v->u.obj.pairs[i].val);
        }
        free(v->u.obj.pairs);
        break;
    default:
        break;
    }
    free(v);
}

static void json_skip_ws(JsonParser *p) {
    while (p->pos < p->len) {
        char c = p->s[p->pos];
        if (c == ' ' || c == '\t' || c == '\r' || c == '\n')
            p->pos++;
        else
            break;
    }
}

static int hex_val(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

static void append_utf8(char **buf, size_t *len, size_t *cap, uint32_t cp) {
    if (*len + 5 > *cap) {
        *cap = *cap ? *cap * 2 : 32;
        *buf = xrealloc(*buf, *cap);
    }
    if (cp <= 0x7F) {
        (*buf)[(*len)++] = (char)cp;
    } else if (cp <= 0x7FF) {
        (*buf)[(*len)++] = (char)(0xC0 | (cp >> 6));
        (*buf)[(*len)++] = (char)(0x80 | (cp & 0x3F));
    } else if (cp <= 0xFFFF) {
        (*buf)[(*len)++] = (char)(0xE0 | (cp >> 12));
        (*buf)[(*len)++] = (char)(0x80 | ((cp >> 6) & 0x3F));
        (*buf)[(*len)++] = (char)(0x80 | (cp & 0x3F));
    } else if (cp <= 0x10FFFF) {
        (*buf)[(*len)++] = (char)(0xF0 | (cp >> 18));
        (*buf)[(*len)++] = (char)(0x80 | ((cp >> 12) & 0x3F));
        (*buf)[(*len)++] = (char)(0x80 | ((cp >> 6) & 0x3F));
        (*buf)[(*len)++] = (char)(0x80 | (cp & 0x3F));
    }
}

static char *json_parse_raw_str(JsonParser *p) {
    if (p->pos >= p->len || p->s[p->pos] != '"')
        return NULL;
    p->pos++;
    size_t cap = 32;
    size_t len = 0;
    char *buf = xmalloc(cap);
    while (p->pos < p->len) {
        unsigned char c = (unsigned char)p->s[p->pos++];
        if (c == '"') {
            buf[len] = '\0';
            return buf;
        }
        if (c == '\\') {
            if (p->pos >= p->len)
                break;
            char esc = p->s[p->pos++];
            switch (esc) {
            case '"':  append_utf8(&buf, &len, &cap, '"'); break;
            case '\\': append_utf8(&buf, &len, &cap, '\\'); break;
            case '/':  append_utf8(&buf, &len, &cap, '/'); break;
            case 'b':  append_utf8(&buf, &len, &cap, '\b'); break;
            case 'f':  append_utf8(&buf, &len, &cap, '\f'); break;
            case 'n':  append_utf8(&buf, &len, &cap, '\n'); break;
            case 'r':  append_utf8(&buf, &len, &cap, '\r'); break;
            case 't':  append_utf8(&buf, &len, &cap, '\t'); break;
            case 'u': {
                if (p->pos + 4 > p->len) {
                    free(buf);
                    return NULL;
                }
                int h0 = hex_val(p->s[p->pos]), h1 = hex_val(p->s[p->pos + 1]);
                int h2 = hex_val(p->s[p->pos + 2]), h3 = hex_val(p->s[p->pos + 3]);
                if (h0 < 0 || h1 < 0 || h2 < 0 || h3 < 0) {
                    free(buf);
                    return NULL;
                }
                p->pos += 4;
                uint32_t cp = (uint32_t)((h0 << 12) | (h1 << 8) | (h2 << 4) | h3);
                if (cp >= 0xD800 && cp <= 0xDBFF && p->pos + 6 <= p->len &&
                    p->s[p->pos] == '\\' && p->s[p->pos + 1] == 'u') {
                    int l0 = hex_val(p->s[p->pos + 2]), l1 = hex_val(p->s[p->pos + 3]);
                    int l2 = hex_val(p->s[p->pos + 4]), l3 = hex_val(p->s[p->pos + 5]);
                    if (l0 >= 0 && l1 >= 0 && l2 >= 0 && l3 >= 0) {
                        uint32_t lo = (uint32_t)((l0 << 12) | (l1 << 8) | (l2 << 4) | l3);
                        if (lo >= 0xDC00 && lo <= 0xDFFF) {
                            cp = 0x10000 + (((cp - 0xD800) << 10) | (lo - 0xDC00));
                            p->pos += 6;
                        }
                    }
                }
                append_utf8(&buf, &len, &cap, cp);
                break;
            }
            default:
                free(buf);
                return NULL;
            }
        } else {
            if (len + 2 > cap) {
                cap *= 2;
                buf = xrealloc(buf, cap);
            }
            buf[len++] = (char)c;
        }
    }
    free(buf);
    return NULL;
}

static JsonVal *json_parse_val(JsonParser *p) {
    if (p->depth > 64)
        return NULL;
    json_skip_ws(p);
    if (p->pos >= p->len)
        return NULL;

    char c = p->s[p->pos];
    if (c == '"') {
        char *str = json_parse_raw_str(p);
        if (!str)
            return NULL;
        JsonVal *v = xcalloc(1, sizeof(JsonVal));
        v->type = J_STR;
        v->u.str = str;
        return v;
    }
    if (c == '{') {
        p->pos++;
        p->depth++;
        JsonVal *v = xcalloc(1, sizeof(JsonVal));
        v->type = J_OBJECT;
        json_skip_ws(p);
        if (p->pos < p->len && p->s[p->pos] == '}') {
            p->pos++;
            p->depth--;
            return v;
        }
        for (;;) {
            json_skip_ws(p);
            char *key = json_parse_raw_str(p);
            if (!key) {
                json_free(v);
                p->depth--;
                return NULL;
            }
            json_skip_ws(p);
            if (p->pos >= p->len || p->s[p->pos] != ':') {
                free(key);
                json_free(v);
                p->depth--;
                return NULL;
            }
            p->pos++;
            JsonVal *child = json_parse_val(p);
            if (!child) {
                free(key);
                json_free(v);
                p->depth--;
                return NULL;
            }
            if (v->u.obj.len == v->u.obj.cap) {
                v->u.obj.cap = v->u.obj.cap ? v->u.obj.cap * 2 : 8;
                v->u.obj.pairs = xrealloc(v->u.obj.pairs, v->u.obj.cap * sizeof(JsonPair));
            }
            v->u.obj.pairs[v->u.obj.len].key = key;
            v->u.obj.pairs[v->u.obj.len].val = child;
            v->u.obj.len++;
            json_skip_ws(p);
            if (p->pos < p->len && p->s[p->pos] == ',') {
                p->pos++;
                continue;
            }
            if (p->pos < p->len && p->s[p->pos] == '}') {
                p->pos++;
                p->depth--;
                return v;
            }
            json_free(v);
            p->depth--;
            return NULL;
        }
    }
    if (c == '[') {
        p->pos++;
        p->depth++;
        JsonVal *v = xcalloc(1, sizeof(JsonVal));
        v->type = J_ARRAY;
        json_skip_ws(p);
        if (p->pos < p->len && p->s[p->pos] == ']') {
            p->pos++;
            p->depth--;
            return v;
        }
        for (;;) {
            JsonVal *child = json_parse_val(p);
            if (!child) {
                json_free(v);
                p->depth--;
                return NULL;
            }
            if (v->u.arr.len == v->u.arr.cap) {
                v->u.arr.cap = v->u.arr.cap ? v->u.arr.cap * 2 : 8;
                v->u.arr.items = xrealloc(v->u.arr.items, v->u.arr.cap * sizeof(JsonVal *));
            }
            v->u.arr.items[v->u.arr.len++] = child;
            json_skip_ws(p);
            if (p->pos < p->len && p->s[p->pos] == ',') {
                p->pos++;
                continue;
            }
            if (p->pos < p->len && p->s[p->pos] == ']') {
                p->pos++;
                p->depth--;
                return v;
            }
            json_free(v);
            p->depth--;
            return NULL;
        }
    }
    if (c == 't' && p->pos + 4 <= p->len && memcmp(p->s + p->pos, "true", 4) == 0) {
        p->pos += 4;
        JsonVal *v = xcalloc(1, sizeof(JsonVal));
        v->type = J_BOOL;
        v->u.b = true;
        return v;
    }
    if (c == 'f' && p->pos + 5 <= p->len && memcmp(p->s + p->pos, "false", 5) == 0) {
        p->pos += 5;
        JsonVal *v = xcalloc(1, sizeof(JsonVal));
        v->type = J_BOOL;
        v->u.b = false;
        return v;
    }
    if (c == 'n' && p->pos + 4 <= p->len && memcmp(p->s + p->pos, "null", 4) == 0) {
        p->pos += 4;
        JsonVal *v = xcalloc(1, sizeof(JsonVal));
        v->type = J_NULL;
        return v;
    }
    if (c == '-' || isdigit((unsigned char)c)) {
        char *end = NULL;
        double num = strtod(p->s + p->pos, &end);
        if (end == p->s + p->pos)
            return NULL;
        p->pos = (size_t)(end - p->s);
        JsonVal *v = xcalloc(1, sizeof(JsonVal));
        v->type = J_NUM;
        v->u.num = num;
        return v;
    }
    return NULL;
}

static JsonVal *json_load_file(const char *path) {
    size_t len = 0;
    char *text = read_entire_file(path, &len);
    if (!text)
        return NULL;
    JsonParser p = {text, len, 0, 0};
    JsonVal *v = json_parse_val(&p);
    free(text);
    return v;
}

static JsonVal *json_obj_get(const JsonVal *obj, const char *key) {
    if (!obj || obj->type != J_OBJECT)
        return NULL;
    for (size_t i = 0; i < obj->u.obj.len; i++) {
        if (strcmp(obj->u.obj.pairs[i].key, key) == 0)
            return obj->u.obj.pairs[i].val;
    }
    return NULL;
}

static const char *json_obj_str(const JsonVal *obj, const char *key) {
    JsonVal *v = json_obj_get(obj, key);
    return (v && v->type == J_STR) ? v->u.str : NULL;
}

static bool json_obj_bool(const JsonVal *obj, const char *key) {
    JsonVal *v = json_obj_get(obj, key);
    return (v && v->type == J_BOOL) ? v->u.b : false;
}

/* ── VDF/ACF & INI line parsers ──────────────────────────────────────────── */

static bool parse_vdf_kv_line(const char *line, char **out_key, char **out_val) {
    const char *p = line;
    while (*p && isspace((unsigned char)*p))
        p++;
    if (*p != '"')
        return false;
    p++;
    const char *k_start = p;
    while (*p && *p != '"')
        p++;
    if (*p != '"')
        return false;
    const char *k_end = p++;
    while (*p && isspace((unsigned char)*p))
        p++;
    if (*p != '"')
        return false;
    p++;
    const char *v_start = p;
    while (*p && *p != '"')
        p++;
    if (*p != '"')
        return false;
    const char *v_end = p++;
    while (*p && isspace((unsigned char)*p))
        p++;
    if (*p != '\0')
        return false;
    *out_key = xstrndup(k_start, (size_t)(k_end - k_start));
    *out_val = xstrndup(v_start, (size_t)(v_end - v_start));
    return true;
}

typedef struct {
    StrVec keys;
    StrVec vals;
} KVMap;

static void kvmap_set_first(KVMap *m, const char *k, const char *v) {
    for (size_t i = 0; i < m->keys.len; i++) {
        if (strcmp(m->keys.items[i], k) == 0)
            return;
    }
    strvec_push(&m->keys, xstrdup(k));
    strvec_push(&m->vals, xstrdup(v));
}

static const char *kvmap_get(const KVMap *m, const char *k) {
    for (size_t i = 0; i < m->keys.len; i++) {
        if (strcmp(m->keys.items[i], k) == 0)
            return m->vals.items[i];
    }
    return NULL;
}

static void kvmap_free(KVMap *m) {
    strvec_free(&m->keys);
    strvec_free(&m->vals);
}

static void parse_ini_section(const char *path, const char *section, KVMap *out) {
    char *text = read_entire_file(path, NULL);
    if (!text)
        return;
    char *cur_sec = NULL;
    char *save = NULL;
    for (char *raw = strtok_r(text, "\r\n", &save); raw; raw = strtok_r(NULL, "\r\n", &save)) {
        char *line = trim_inplace(raw);
        if (!*line || *line == '#' || *line == ';')
            continue;
        size_t len = strlen(line);
        if (line[0] == '[' && line[len - 1] == ']') {
            line[len - 1] = '\0';
            free(cur_sec);
            cur_sec = xstrdup(trim_inplace(line + 1));
            continue;
        }
        if (section != NULL && (!cur_sec || strcmp(cur_sec, section) != 0))
            continue;
        char *eq = strchr(line, '=');
        if (!eq)
            continue;
        *eq = '\0';
        char *k = trim_inplace(line);
        char *v = trim_inplace(eq + 1);
        if (*k)
            kvmap_set_first(out, k, v);
    }
    free(cur_sec);
    free(text);
}

/* ── Steam discovery ─────────────────────────────────────────────────────── */

typedef struct {
    char *appid;
    char *name;
    char *installdir;
    char *image;
    long long last_played;
} SteamRef;

typedef struct {
    SteamRef *items;
    size_t len;
    size_t cap;
} SteamRefVec;

static void steamref_push(SteamRefVec *v, const char *appid, const char *name,
                          const char *installdir, const char *image, long long last_played) {
    if (v->len == v->cap) {
        v->cap = v->cap ? v->cap * 2 : 8;
        v->items = xrealloc(v->items, v->cap * sizeof(SteamRef));
    }
    SteamRef *r = &v->items[v->len++];
    r->appid = xstrdup(appid);
    r->name = xstrdup(name);
    r->installdir = xstrdup(installdir ? installdir : "");
    r->image = xstrdup(image ? image : "");
    r->last_played = last_played;
}

static void steamref_free(SteamRefVec *v) {
    for (size_t i = 0; i < v->len; i++) {
        free(v->items[i].appid);
        free(v->items[i].name);
        free(v->items[i].installdir);
        free(v->items[i].image);
    }
    free(v->items);
    v->items = NULL;
    v->len = v->cap = 0;
}

static bool is_steam_tool(const char *appid, const char *name) {
    static const char *const tool_ids[] = {
        "228980",  "1070560", "1391110", "1628350", "4183110",
        "1493710", "2180100", "1826330", "1161040", "250820",
    };
    for (size_t i = 0; i < sizeof(tool_ids) / sizeof(tool_ids[0]); i++) {
        if (strcmp(appid, tool_ids[i]) == 0)
            return true;
    }
    if (strncasecmp(name, "Proton", 6) == 0 && (name[6] == '\0' || isspace((unsigned char)name[6])))
        return true;
    if (strncasecmp(name, "Steam Linux Runtime", 19) == 0 &&
        (name[19] == '\0' || !isalnum((unsigned char)name[19])))
        return true;
    if (strcasecmp(name, "Steamworks Common Redistributables") == 0)
        return true;
    if (strcasecmp(name, "SteamVR") == 0)
        return true;
    return false;
}

static char *find_steam_image(const StrVec *image_roots, const char *appid) {
    static const char *const preferred[] = {
        "header.jpg", "library_header.jpg", "library_600x900.jpg", "logo.png"
    };
    char legacy[3][128];
    snprintf(legacy[0], sizeof(legacy[0]), "%s_header.jpg", appid);
    snprintf(legacy[1], sizeof(legacy[1]), "%s_library_600x900.jpg", appid);
    snprintf(legacy[2], sizeof(legacy[2]), "%s_icon.jpg", appid);

    for (size_t r = 0; r < image_roots->len; r++) {
        char *cache_dir = path_join(image_roots->items[r], "appcache/librarycache");
        char *app_dir = path_join(cache_dir, appid);

        if (is_dir(app_dir)) {
            for (size_t i = 0; i < 4; i++) {
                char *cand = path_join(app_dir, preferred[i]);
                if (is_file(cand)) {
                    char *uri = path_to_uri(cand);
                    free(cand);
                    free(app_dir);
                    free(cache_dir);
                    return uri;
                }
                free(cand);
            }
            DIR *d = opendir(app_dir);
            if (d) {
                char *best_path = NULL;
                char *best_name = NULL;
                long long best_size = -1;
                struct dirent *ent;
                while ((ent = readdir(d)) != NULL) {
                    const char *fn = ent->d_name;
                    if (fn[0] == '.')
                        continue;
                    if (strcmp(fn, "library_hero.jpg") == 0 || strcmp(fn, "library_hero_blur.jpg") == 0)
                        continue;
                    if (!ends_with_ci(fn, ".jpg") && !ends_with_ci(fn, ".jpeg") && !ends_with_ci(fn, ".png"))
                        continue;
                    char *cand = path_join(app_dir, fn);
                    long long sz = file_size(cand);
                    if (sz >= 0 && (sz > best_size || (sz == best_size && (!best_name || strcmp(fn, best_name) < 0)))) {
                        free(best_path);
                        free(best_name);
                        best_path = cand;
                        best_name = xstrdup(fn);
                        best_size = sz;
                    } else {
                        free(cand);
                    }
                }
                closedir(d);
                free(best_name);
                if (best_path) {
                    char *uri = path_to_uri(best_path);
                    free(best_path);
                    free(app_dir);
                    free(cache_dir);
                    return uri;
                }
            }
        }
        free(app_dir);

        for (size_t i = 0; i < 3; i++) {
            char *cand = path_join(cache_dir, legacy[i]);
            if (is_file(cand)) {
                char *uri = path_to_uri(cand);
                free(cand);
                free(cache_dir);
                return uri;
            }
            free(cand);
        }
        free(cache_dir);
    }
    return xstrdup("");
}

static void add_steam_command(StrVec *cmd, const char *appid, bool has_xdg, bool has_steam) {
    size_t len = strlen("steam://rungameid/") + strlen(appid) + 1;
    char *uri = xmalloc(len);
    snprintf(uri, len, "steam://rungameid/%s", appid);
    if (has_xdg) {
        strvec_push(cmd, xstrdup("xdg-open"));
        strvec_push(cmd, uri);
    } else if (has_steam) {
        strvec_push(cmd, xstrdup("steam"));
        strvec_push(cmd, uri);
    } else {
        strvec_push(cmd, xstrdup("flatpak"));
        strvec_push(cmd, xstrdup("run"));
        strvec_push(cmd, xstrdup("com.valvesoftware.Steam"));
        strvec_push(cmd, uri);
    }
}

static void discover_steam(const char *home, GameList *gl, SteamRefVec *steam_refs, bool has_xdg) {
    static const char *const rel_roots[] = {
        ".var/app/com.valvesoftware.Steam/.local/share/Steam",
        ".local/share/Steam",
        ".steam/steam",
    };
    StrVec roots = {0};
    for (size_t i = 0; i < sizeof(rel_roots) / sizeof(rel_roots[0]); i++) {
        char *p = path_join(home, rel_roots[i]);
        strvec_add_real_dir_unique(&roots, p);
        free(p);
    }
    if (roots.len == 0)
        return;

    bool has_steam = find_in_path("steam");
    StrVec sa_dirs = {0};
    for (size_t i = 0; i < roots.len; i++) {
        char *sa = path_join(roots.items[i], "steamapps");
        strvec_add_real_dir_unique(&sa_dirs, sa);
        char *vdf = path_join(sa, "libraryfolders.vdf");
        char *text = read_entire_file(vdf, NULL);
        if (text) {
            char *save = NULL;
            for (char *line = strtok_r(text, "\r\n", &save); line; line = strtok_r(NULL, "\r\n", &save)) {
                char *k = NULL, *v = NULL;
                if (parse_vdf_kv_line(line, &k, &v)) {
                    if (strcmp(k, "path") == 0 && *v) {
                        char *lib_sa = path_join(v, "steamapps");
                        strvec_add_real_dir_unique(&sa_dirs, lib_sa);
                        free(lib_sa);
                    }
                    free(k);
                    free(v);
                }
            }
            free(text);
        }
        free(vdf);
        free(sa);
    }

    for (size_t i = 0; i < sa_dirs.len; i++) {
        const char *sa = sa_dirs.items[i];
        char *sa_parent = xstrdup(sa);
        char *slash = strrchr(sa_parent, '/');
        if (slash && slash != sa_parent)
            *slash = '\0';

        StrVec img_roots = {0};
        strvec_add_unique(&img_roots, sa_parent);
        for (size_t r = 0; r < roots.len; r++)
            strvec_add_unique(&img_roots, roots.items[r]);

        DIR *d = opendir(sa);
        if (d) {
            struct dirent *ent;
            while ((ent = readdir(d)) != NULL) {
                const char *fn = ent->d_name;
                if (!starts_with(fn, "appmanifest_") || !ends_with_ci(fn, ".acf"))
                    continue;
                char *acf = path_join(sa, fn);
                char *text = read_entire_file(acf, NULL);
                free(acf);
                if (!text)
                    continue;

                char *appid = NULL;
                char *name = NULL;
                char *installdir = NULL;
                long long last_played = 0;
                char *save = NULL;
                for (char *line = strtok_r(text, "\r\n", &save); line; line = strtok_r(NULL, "\r\n", &save)) {
                    char *k = NULL, *v = NULL;
                    if (parse_vdf_kv_line(line, &k, &v)) {
                        if (strcmp(k, "appid") == 0 && !appid) {
                            appid = xstrdup(trim_inplace(v));
                        } else if (strcmp(k, "name") == 0 && !name) {
                            name = xstrdup(trim_inplace(v));
                        } else if (strcmp(k, "installdir") == 0 && !installdir) {
                            installdir = xstrdup(trim_inplace(v));
                        } else if (strcmp(k, "LastPlayed") == 0) {
                            last_played = strtoll(v, NULL, 10);
                        }
                        free(k);
                        free(v);
                    }
                }
                free(text);

                if (appid && *appid && name && *name && !is_steam_tool(appid, name)) {
                    char *gid = xmalloc(strlen("steam:") + strlen(appid) + 1);
                    sprintf(gid, "steam:%s", appid);
                    if (!game_list_has_id(gl, gid)) {
                        char *lower = strtolower_dup(name);
                        char *kw = xmalloc(strlen(lower) + strlen(appid) + 16);
                        sprintf(kw, "%s steam %s", lower, appid);
                        free(lower);

                        char *img = find_steam_image(&img_roots, appid);
                        steamref_push(steam_refs, appid, name, installdir, img, last_played);

                        Game g = {0};
                        g.id = gid;
                        g.name = name;
                        g.source = xstrdup("Steam");
                        g.keywords = kw;
                        g.image = img;
                        g.icon_name = xstrdup("com.valvesoftware.Steam");
                        g.last_played = last_played;
                        add_steam_command(&g.command, appid, has_xdg, has_steam);
                        game_list_add(gl, g);
                        name = NULL;
                        gid = NULL;
                    }
                    free(gid);
                }
                free(appid);
                free(name);
                free(installdir);
            }
            closedir(d);
        }
        strvec_free(&img_roots);
        free(sa_parent);
    }

    strvec_free(&sa_dirs);
    strvec_free(&roots);
}

/* ── Prism Launcher discovery ────────────────────────────────────────────── */

static void discover_prism(const char *home, GameList *gl) {
    static const char *const rel_roots[] = {
        ".local/share/PrismLauncher",
        ".var/app/org.prismlauncher.PrismLauncher/data/PrismLauncher",
    };
    StrVec roots = {0};
    for (size_t i = 0; i < sizeof(rel_roots) / sizeof(rel_roots[0]); i++) {
        char *p = path_join(home, rel_roots[i]);
        strvec_add_real_dir_unique(&roots, p);
        free(p);
    }
    if (roots.len == 0)
        return;

    bool has_native = find_in_path("prismlauncher");
    static const char *const icon_exts[] = {".png", ".svg", ".jpg", ".jpeg", ".webp"};

    for (size_t r = 0; r < roots.len; r++) {
        char *inst_root = path_join(roots.items[r], "instances");
        DIR *d = opendir(inst_root);
        if (!d) {
            free(inst_root);
            continue;
        }
        struct dirent *ent;
        while ((ent = readdir(d)) != NULL) {
            const char *inst_id = ent->d_name;
            if (inst_id[0] == '.')
                continue;
            char *inst_dir = path_join(inst_root, inst_id);
            char *cfg = path_join(inst_dir, "instance.cfg");
            if (!is_dir(inst_dir) || !is_file(cfg)) {
                free(cfg);
                free(inst_dir);
                continue;
            }
            char *gid = xmalloc(strlen("prism:") + strlen(inst_id) + 1);
            sprintf(gid, "prism:%s", inst_id);
            if (game_list_has_id(gl, gid)) {
                free(gid);
                free(cfg);
                free(inst_dir);
                continue;
            }

            KVMap kv = {0};
            parse_ini_section(cfg, "General", &kv);
            if (kv.keys.len == 0)
                parse_ini_section(cfg, NULL, &kv);

            const char *raw_name = kvmap_get(&kv, "name");
            if (!raw_name || !*raw_name)
                raw_name = inst_id;

            char *lower_raw = strtolower_dup(raw_name);
            char *display_name;
            if (strstr(lower_raw, "minecraft")) {
                display_name = xstrdup(raw_name);
            } else {
                display_name = xmalloc(strlen(raw_name) + 16);
                sprintf(display_name, "Minecraft (%s)", raw_name);
            }
            free(lower_raw);

            const char *lp_str = kvmap_get(&kv, "lastLaunchTime");
            long long last_played = lp_str ? (long long)strtod(lp_str, NULL) : 0;
            if (last_played > 100000000000LL)
                last_played /= 1000;

            char *image = xstrdup("");
            const char *icon_key = kvmap_get(&kv, "iconKey");
            if (icon_key && *icon_key && strcmp(icon_key, "default") != 0) {
                char *icons_dir = path_join(roots.items[r], "icons");
                for (size_t e = 0; e < sizeof(icon_exts) / sizeof(icon_exts[0]); e++) {
                    char *fname = xmalloc(strlen(icon_key) + strlen(icon_exts[e]) + 1);
                    sprintf(fname, "%s%s", icon_key, icon_exts[e]);
                    char *cand = path_join(icons_dir, fname);
                    free(fname);
                    if (is_file(cand)) {
                        free(image);
                        image = path_to_uri(cand);
                        free(cand);
                        break;
                    }
                    free(cand);
                }
                free(icons_dir);
            }

            char *lower_disp = strtolower_dup(display_name);
            char *lower_id = strtolower_dup(inst_id);
            char *kw = xmalloc(strlen(lower_disp) + strlen(lower_id) + 32);
            sprintf(kw, "%s %s minecraft mc prism", lower_disp, lower_id);
            free(lower_disp);
            free(lower_id);

            Game g = {0};
            g.id = gid;
            g.name = display_name;
            g.source = xstrdup("Prism Launcher");
            g.keywords = kw;
            g.image = image;
            g.icon_name = xstrdup("org.prismlauncher.PrismLauncher");
            g.last_played = last_played;
            if (has_native) {
                strvec_push(&g.command, xstrdup("prismlauncher"));
                strvec_push(&g.command, xstrdup("-l"));
                strvec_push(&g.command, xstrdup(inst_id));
            } else {
                strvec_push(&g.command, xstrdup("flatpak"));
                strvec_push(&g.command, xstrdup("run"));
                strvec_push(&g.command, xstrdup("org.prismlauncher.PrismLauncher"));
                strvec_push(&g.command, xstrdup("-l"));
                strvec_push(&g.command, xstrdup(inst_id));
            }
            game_list_add(gl, g);

            kvmap_free(&kv);
            free(cfg);
            free(inst_dir);
        }
        closedir(d);
        free(inst_root);
    }
    strvec_free(&roots);
}

/* ── Heroic discovery ────────────────────────────────────────────────────── */

static char *heroic_local_image(const JsonVal *entry) {
    static const char *const fields[] = {"art_cover", "art_square", "art_logo", "icon"};
    if (!entry)
        return xstrdup("");
    for (size_t i = 0; i < 4; i++) {
        const char *val = json_obj_str(entry, fields[i]);
        if (val && val[0] == '/' && is_file(val))
            return path_to_uri(val);
    }
    return xstrdup("");
}

static const JsonVal *heroic_find_meta(const JsonVal *lib, const char *app_name) {
    if (!lib)
        return NULL;
    const JsonVal *arr = NULL;
    if (lib->type == J_ARRAY) {
        arr = lib;
    } else if (lib->type == J_OBJECT) {
        JsonVal *cand = json_obj_get(lib, "library");
        if (cand && cand->type == J_ARRAY)
            arr = cand;
        else if ((cand = json_obj_get(lib, "games")) && cand->type == J_ARRAY)
            arr = cand;
        else {
            for (size_t i = 0; i < lib->u.obj.len; i++) {
                const JsonVal *item = lib->u.obj.pairs[i].val;
                const char *k = json_obj_str(item, "app_name");
                if (!k)
                    k = json_obj_str(item, "id");
                if (k && strcmp(k, app_name) == 0)
                    return item;
            }
            return NULL;
        }
    }
    if (arr) {
        for (size_t i = 0; i < arr->u.arr.len; i++) {
            const JsonVal *item = arr->u.arr.items[i];
            const char *k = json_obj_str(item, "app_name");
            if (!k)
                k = json_obj_str(item, "id");
            if (k && strcmp(k, app_name) == 0)
                return item;
        }
    }
    return NULL;
}

static void add_heroic_command(StrVec *cmd, const char *runner, const char *app_name, bool has_xdg) {
    size_t len = strlen("heroic://launch/") + strlen(runner) + 1 + strlen(app_name) + 1;
    char *uri = xmalloc(len);
    snprintf(uri, len, "heroic://launch/%s/%s", runner, app_name);
    if (has_xdg) {
        strvec_push(cmd, xstrdup("xdg-open"));
        strvec_push(cmd, uri);
    } else {
        strvec_push(cmd, xstrdup("flatpak"));
        strvec_push(cmd, xstrdup("run"));
        strvec_push(cmd, xstrdup("com.heroicgameslauncher.hgl"));
        strvec_push(cmd, uri);
    }
}

static void add_heroic_entry(GameList *gl, const char *runner, const char *source_label,
                             const char *app_name, const JsonVal *item, const JsonVal *meta,
                             bool has_xdg) {
    if (!app_name || !*app_name)
        return;
    const char *title = json_obj_str(item, "title");
    if (!title || !*title)
        title = json_obj_str(meta, "title");
    if (!title || !*title)
        title = app_name;

    size_t id_len = strlen("heroic:") + strlen(runner) + 1 + strlen(app_name) + 1;
    char *gid = xmalloc(id_len);
    snprintf(gid, id_len, "heroic:%s:%s", runner, app_name);
    if (game_list_has_id(gl, gid)) {
        free(gid);
        return;
    }

    char *image = heroic_local_image(meta);
    if (!*image) {
        free(image);
        image = heroic_local_image(item);
    }

    char *lt = strtolower_dup(title);
    char *la = strtolower_dup(app_name);
    char *kw = xmalloc(strlen(lt) + strlen(runner) + strlen(la) + 16);
    sprintf(kw, "%s heroic %s %s", lt, runner, la);
    free(lt);
    free(la);

    Game g = {0};
    g.id = gid;
    g.name = xstrdup(title);
    g.source = xstrdup(source_label);
    g.keywords = kw;
    g.image = image;
    g.icon_name = xstrdup("com.heroicgameslauncher.hgl");
    g.last_played = 0;
    add_heroic_command(&g.command, runner, app_name, has_xdg);
    game_list_add(gl, g);
}

static void discover_heroic(const char *home, GameList *gl, bool has_xdg) {
    static const char *const rel_roots[] = {
        ".var/app/com.heroicgameslauncher.hgl/config/heroic",
        ".config/heroic",
    };
    static const struct {
        const char *runner;
        const char *source;
        const char *installed_rel;
        const char *lib_rel;
    } stores[] = {
        {"legendary", "Heroic (Epic)",   "legendaryConfig/legendary/installed.json", "store_cache/legendary_library.json"},
        {"gog",       "Heroic (GOG)",    "gog_store/installed.json",                 "store_cache/gog_library.json"},
        {"nile",      "Heroic (Amazon)", "nile_config/nile/installed.json",          "store_cache/nile_library.json"},
    };

    StrVec roots = {0};
    for (size_t i = 0; i < sizeof(rel_roots) / sizeof(rel_roots[0]); i++) {
        char *p = path_join(home, rel_roots[i]);
        strvec_add_real_dir_unique(&roots, p);
        free(p);
    }

    for (size_t r = 0; r < roots.len; r++) {
        for (size_t s = 0; s < sizeof(stores) / sizeof(stores[0]); s++) {
            char *inst_path = path_join(roots.items[r], stores[s].installed_rel);
            JsonVal *installed = json_load_file(inst_path);
            free(inst_path);
            if (!installed)
                continue;

            char *lib_path = path_join(roots.items[r], stores[s].lib_rel);
            JsonVal *lib = json_load_file(lib_path);
            free(lib_path);

            if (installed->type == J_OBJECT) {
                JsonVal *arr = json_obj_get(installed, "installed");
                if (arr && arr->type == J_ARRAY) {
                    for (size_t i = 0; i < arr->u.arr.len; i++) {
                        const JsonVal *item = arr->u.arr.items[i];
                        const char *app_id = json_obj_str(item, "appName");
                        if (!app_id) app_id = json_obj_str(item, "app_name");
                        if (!app_id) app_id = json_obj_str(item, "id");
                        if (app_id)
                            add_heroic_entry(gl, stores[s].runner, stores[s].source, app_id,
                                             item, heroic_find_meta(lib, app_id), has_xdg);
                    }
                } else {
                    for (size_t i = 0; i < installed->u.obj.len; i++) {
                        const char *app_id = installed->u.obj.pairs[i].key;
                        const JsonVal *item = installed->u.obj.pairs[i].val;
                        if (item && item->type == J_OBJECT)
                            add_heroic_entry(gl, stores[s].runner, stores[s].source, app_id,
                                             item, heroic_find_meta(lib, app_id), has_xdg);
                    }
                }
            } else if (installed->type == J_ARRAY) {
                for (size_t i = 0; i < installed->u.arr.len; i++) {
                    const JsonVal *item = installed->u.arr.items[i];
                    const char *app_id = json_obj_str(item, "appName");
                    if (!app_id) app_id = json_obj_str(item, "app_name");
                    if (!app_id) app_id = json_obj_str(item, "id");
                    if (app_id)
                        add_heroic_entry(gl, stores[s].runner, stores[s].source, app_id,
                                         item, heroic_find_meta(lib, app_id), has_xdg);
                }
            }
            json_free(lib);
            json_free(installed);
        }

        char *sl_path = path_join(roots.items[r], "sideload_apps/library.json");
        JsonVal *sl = json_load_file(sl_path);
        free(sl_path);
        if (sl) {
            const JsonVal *arr = (sl->type == J_OBJECT) ? json_obj_get(sl, "games") : sl;
            if (arr && arr->type == J_ARRAY) {
                for (size_t i = 0; i < arr->u.arr.len; i++) {
                    const JsonVal *item = arr->u.arr.items[i];
                    const char *app_name = json_obj_str(item, "app_name");
                    const JsonVal *inst = json_obj_get(item, "install");
                    const char *exe = json_obj_str(inst, "executable");
                    bool ok = json_obj_bool(item, "is_installed") || (exe && *exe && file_exists(exe));
                    if (app_name && ok)
                        add_heroic_entry(gl, "sideload", "Heroic", app_name, item, NULL, has_xdg);
                }
            }
            json_free(sl);
        }
    }
    strvec_free(&roots);
}

/* ── Desktop entry discovery ─────────────────────────────────────────────── */

static bool is_excluded_desktop(const char *id, const char *name) {
    static const char *const excl_ids[] = {
        "com.valvesoftware.steam", "steam", "com.heroicgameslauncher.hgl",
        "org.prismlauncher.prismlauncher", "net.lutris.lutris", "lutris",
        "com.usebottles.bottles", "r2modman-am", "r2modman",
    };
    static const char *const excl_names[] = {
        "steam", "heroic games launcher", "prism launcher", "lutris", "bottles", "r2modman",
    };
    for (size_t i = 0; i < sizeof(excl_ids) / sizeof(excl_ids[0]); i++) {
        if (strcasecmp(id, excl_ids[i]) == 0)
            return true;
    }
    for (size_t i = 0; i < sizeof(excl_names) / sizeof(excl_names[0]); i++) {
        if (strcasecmp(name, excl_names[i]) == 0)
            return true;
    }
    return false;
}

static bool has_game_category(const char *cats) {
    if (!cats)
        return false;
    const char *p = cats;
    while (*p) {
        const char *semi = strchr(p, ';');
        size_t len = semi ? (size_t)(semi - p) : strlen(p);
        while (len > 0 && isspace((unsigned char)*p)) {
            p++;
            len--;
        }
        while (len > 0 && isspace((unsigned char)p[len - 1]))
            len--;
        if (len == 4 && memcmp(p, "Game", 4) == 0)
            return true;
        if (!semi)
            break;
        p = semi + 1;
    }
    return false;
}

static bool is_desktop_field_code(const char *tok) {
    static const char *const codes[] = {"%u", "%U", "%f", "%F", "%i", "%c", "%k"};
    for (size_t i = 0; i < sizeof(codes) / sizeof(codes[0]); i++) {
        if (strcmp(tok, codes[i]) == 0)
            return true;
    }
    return false;
}

static bool split_exec_line(const char *exec_line, StrVec *out) {
    const char *p = exec_line;
    while (*p) {
        while (*p && isspace((unsigned char)*p))
            p++;
        if (!*p)
            break;
        size_t cap = 32;
        size_t len = 0;
        char *tok = xmalloc(cap);
        char quote = '\0';
        while (*p) {
            char c = *p;
            if (quote) {
                if (c == quote) {
                    quote = '\0';
                    p++;
                } else if (c == '\\' && quote == '"' && p[1] != '\0') {
                    p++;
                    c = *p++;
                    if (len + 2 > cap) { cap *= 2; tok = xrealloc(tok, cap); }
                    tok[len++] = c;
                } else {
                    if (len + 2 > cap) { cap *= 2; tok = xrealloc(tok, cap); }
                    tok[len++] = *p++;
                }
            } else {
                if (isspace((unsigned char)c))
                    break;
                if (c == '"' || c == '\'') {
                    quote = c;
                    p++;
                } else if (c == '\\' && p[1] != '\0') {
                    p++;
                    if (len + 2 > cap) { cap *= 2; tok = xrealloc(tok, cap); }
                    tok[len++] = *p++;
                } else {
                    if (len + 2 > cap) { cap *= 2; tok = xrealloc(tok, cap); }
                    tok[len++] = *p++;
                }
            }
        }
        if (quote) {
            free(tok);
            strvec_free(out);
            return false;
        }
        tok[len] = '\0';
        if (!is_desktop_field_code(tok)) {
            /* Collapse %% -> % */
            char *clean = xmalloc(len + 1);
            size_t cl = 0;
            for (size_t i = 0; i < len; i++) {
                if (tok[i] == '%' && tok[i + 1] == '%') {
                    clean[cl++] = '%';
                    i++;
                } else {
                    clean[cl++] = tok[i];
                }
            }
            clean[cl] = '\0';
            strvec_push(out, clean);
        }
        free(tok);
    }
    return out->len > 0;
}

static void discover_desktop_games(const char *home, GameList *gl) {
    char *d0 = path_join(home, ".local/share/applications");
    char *d1 = path_join(home, ".local/share/flatpak/exports/share/applications");
    const char *dirs[3] = {d0, d1, "/usr/share/applications"};
    bool has_gtk_launch = find_in_path("gtk-launch");
    StrVec seen_ids = {0};

    for (size_t i = 0; i < 3; i++) {
        DIR *d = opendir(dirs[i]);
        if (!d)
            continue;
        struct dirent *ent;
        while ((ent = readdir(d)) != NULL) {
            const char *fn = ent->d_name;
            if (!ends_with_ci(fn, ".desktop"))
                continue;
            char *desktop_id = xstrndup(fn, strlen(fn) - 8);
            if (!strvec_add_unique(&seen_ids, desktop_id)) {
                free(desktop_id);
                continue;
            }
            if (is_excluded_desktop(desktop_id, "")) {
                free(desktop_id);
                continue;
            }

            char *path = path_join(dirs[i], fn);
            KVMap kv = {0};
            parse_ini_section(path, "Desktop Entry", &kv);
            free(path);

            const char *type = kvmap_get(&kv, "Type");
            const char *no_disp = kvmap_get(&kv, "NoDisplay");
            const char *hidden = kvmap_get(&kv, "Hidden");
            const char *cats = kvmap_get(&kv, "Categories");
            const char *name = kvmap_get(&kv, "Name");
            const char *exec_line = kvmap_get(&kv, "Exec");

            if ((!type || strcmp(type, "Application") == 0) &&
                (!no_disp || strcasecmp(no_disp, "true") != 0) &&
                (!hidden || strcasecmp(hidden, "true") != 0) &&
                has_game_category(cats) &&
                name && *name && exec_line && *exec_line &&
                !is_excluded_desktop(desktop_id, name) &&
                !strstr(exec_line, "steam://rungameid/")) {

                StrVec cmd = {0};
                bool ok = true;
                if (has_gtk_launch) {
                    strvec_push(&cmd, xstrdup("gtk-launch"));
                    strvec_push(&cmd, xstrdup(desktop_id));
                } else {
                    ok = split_exec_line(exec_line, &cmd);
                }

                if (ok) {
                    const char *icon = kvmap_get(&kv, "Icon");
                    char *image = xstrdup("");
                    char *icon_name = xstrdup(icon ? icon : "");
                    if (icon && icon[0] == '/' && is_file(icon)) {
                        free(image);
                        image = path_to_uri(icon);
                        free(icon_name);
                        icon_name = xstrdup("");
                    }

                    char *ln = strtolower_dup(name);
                    char *li = strtolower_dup(desktop_id);
                    const char *raw_kw = kvmap_get(&kv, "Keywords");
                    char *extra = strtolower_dup(raw_kw ? raw_kw : "");
                    for (char *q = extra; *q; q++) {
                        if (*q == ';')
                            *q = ' ';
                    }
                    char *kw = xmalloc(strlen(ln) + strlen(li) + strlen(extra) + 8);
                    sprintf(kw, "%s %s %s", ln, li, extra);
                    free(ln);
                    free(li);
                    free(extra);

                    char *gid = xmalloc(strlen("desktop:") + strlen(desktop_id) + 1);
                    sprintf(gid, "desktop:%s", desktop_id);

                    Game g = {0};
                    g.id = gid;
                    g.name = xstrdup(name);
                    g.source = xstrdup("Game");
                    g.keywords = trim_inplace(kw) == kw ? kw : xstrdup(trim_inplace(kw));
                    if (g.keywords != kw)
                        free(kw);
                    g.image = image;
                    g.icon_name = icon_name;
                    g.last_played = 0;
                    g.command = cmd;
                    game_list_add(gl, g);
                }
            }

            kvmap_free(&kv);
            free(desktop_id);
        }
        closedir(d);
    }

    strvec_free(&seen_ids);
    free(d0);
    free(d1);
}

/* ── r2modman profile discovery & launcher ───────────────────────────────── */

static char *find_r2_preloader(const char *profile_dir) {
    static const char *const rels[] = {
        "BepInEx/core/BepInEx.Preloader.dll",
        "BepInEx/core/BepInEx.Unity.Mono.dll",
        "BepInEx/core/BepInEx.Unity.IL2CPP.dll",
    };
    for (size_t i = 0; i < sizeof(rels) / sizeof(rels[0]); i++) {
        char *cand = path_join(profile_dir, rels[i]);
        if (is_file(cand))
            return cand;
        free(cand);
    }
    return NULL;
}

static bool has_r2_linux_script(const char *profile_dir) {
    static const char *const scripts[] = {
        "run_bepinex.sh",
        "start_game_bepinex.sh",
        "run_umm.sh",
    };
    for (size_t i = 0; i < sizeof(scripts) / sizeof(scripts[0]); i++) {
        char *cand = path_join(profile_dir, scripts[i]);
        bool ok = is_file(cand);
        free(cand);
        if (ok)
            return true;
    }
    return false;
}

static bool is_doorstop_v4(const char *profile_dir) {
    char *ver_path = path_join(profile_dir, ".doorstop_version");
    char *text = read_entire_file(ver_path, NULL);
    free(ver_path);
    if (!text)
        return false;
    const char *p = text;
    while (*p && isspace((unsigned char)*p))
        p++;
    bool v4 = isdigit((unsigned char)*p) && *p >= '4';
    free(text);
    return v4;
}

static const SteamRef *find_steam_ref_by_appid(const SteamRefVec *refs, const char *appid) {
    for (size_t i = 0; i < refs->len; i++) {
        if (strcmp(refs->items[i].appid, appid) == 0)
            return &refs->items[i];
    }
    return NULL;
}

static const SteamRef *find_steam_ref_for_r2(const SteamRefVec *refs, const char *r2_root,
                                             const char *game_folder) {
    char *norm_folder = str_alnum_lower_dup(game_folder);
    const SteamRef *match = NULL;

    for (size_t i = 0; i < refs->len; i++) {
        char *norm_name = str_alnum_lower_dup(refs->items[i].name);
        char *norm_dir = str_alnum_lower_dup(refs->items[i].installdir);
        bool hit = (*norm_folder != '\0') &&
                   (strcmp(norm_folder, norm_name) == 0 || strcmp(norm_folder, norm_dir) == 0);
        free(norm_name);
        free(norm_dir);
        if (hit) {
            match = &refs->items[i];
            break;
        }
    }
    free(norm_folder);
    if (match)
        return match;

    /* Fallback: scan latest-ecosystem-schema.json for internalFolderName -> steam identifier */
    char *schema_path = path_join(r2_root, "latest-ecosystem-schema.json");
    size_t slen = 0;
    char *schema = read_entire_file(schema_path, &slen);
    free(schema_path);
    if (!schema)
        return NULL;

    const char *p = schema;
    size_t gflen = strlen(game_folder);
    while ((p = strstr(p, "\"internalFolderName\"")) != NULL) {
        p += 20;
        while (*p && isspace((unsigned char)*p))
            p++;
        if (*p != ':')
            continue;
        p++;
        while (*p && isspace((unsigned char)*p))
            p++;
        if (*p != '"')
            continue;
        p++;
        if (strncmp(p, game_folder, gflen) != 0 || p[gflen] != '"')
            continue;
        p += gflen + 1;

        /* Look forward up to 1024 bytes for Steam "identifier": "<appid>" */
        const char *limit = p + 1024;
        if (limit > schema + slen)
            limit = schema + slen;
        const char *id_key = strstr(p, "\"identifier\"");
        if (id_key && id_key < limit) {
            const char *q = id_key + 12;
            while (q < limit && isspace((unsigned char)*q))
                q++;
            if (q < limit && *q == ':') {
                q++;
                while (q < limit && isspace((unsigned char)*q))
                    q++;
                if (q < limit && *q == '"') {
                    q++;
                    const char *start = q;
                    while (q < limit && isdigit((unsigned char)*q))
                        q++;
                    if (q > start && q < limit && *q == '"') {
                        char *appid = xstrndup(start, (size_t)(q - start));
                        match = find_steam_ref_by_appid(refs, appid);
                        free(appid);
                        if (match)
                            break;
                    }
                }
            }
        }
    }

    free(schema);
    return match;
}

static bool is_skipped_r2_dir(const char *name) {
    return name[0] == '.' ||
           strcmp(name, "config") == 0 ||
           strcmp(name, "_import_cache") == 0 ||
           strcmp(name, "image-cache") == 0;
}

static void discover_r2modman(const char *home, GameList *gl,
                              const SteamRefVec *steam_refs, const char *self_exe) {
    static const char *const rel_roots[] = {
        ".config/r2modmanPlus-local",
        ".var/app/io.github.ebkr.r2modman/config/r2modmanPlus-local",
    };
    StrVec roots = {0};
    for (size_t i = 0; i < sizeof(rel_roots) / sizeof(rel_roots[0]); i++) {
        char *p = path_join(home, rel_roots[i]);
        strvec_add_real_dir_unique(&roots, p);
        free(p);
    }
    if (roots.len == 0)
        return;

    for (size_t r = 0; r < roots.len; r++) {
        DIR *gd = opendir(roots.items[r]);
        if (!gd)
            continue;
        struct dirent *gent;
        while ((gent = readdir(gd)) != NULL) {
            const char *game_folder = gent->d_name;
            if (is_skipped_r2_dir(game_folder))
                continue;
            char *r2_game_dir = path_join(roots.items[r], game_folder);
            char *profiles_dir = path_join(r2_game_dir, "profiles");
            if (!is_dir(profiles_dir)) {
                free(profiles_dir);
                free(r2_game_dir);
                continue;
            }

            const SteamRef *sref = find_steam_ref_for_r2(steam_refs, roots.items[r], game_folder);
            if (!sref) {
                free(profiles_dir);
                free(r2_game_dir);
                continue;
            }

            DIR *pd = opendir(profiles_dir);
            if (pd) {
                struct dirent *pent;
                while ((pent = readdir(pd)) != NULL) {
                    const char *profile_name = pent->d_name;
                    if (profile_name[0] == '.')
                        continue;
                    char *profile_dir = path_join(profiles_dir, profile_name);
                    if (!is_dir(profile_dir)) {
                        free(profile_dir);
                        continue;
                    }

                    char *preloader = find_r2_preloader(profile_dir);
                    bool has_linux = has_r2_linux_script(profile_dir);
                    if (!preloader && !has_linux) {
                        free(profile_dir);
                        continue;
                    }
                    free(preloader);

                    char *gid = xmalloc(strlen("r2modman:") + strlen(game_folder) + 1 + strlen(profile_name) + 1);
                    sprintf(gid, "r2modman:%s:%s", game_folder, profile_name);
                    if (!game_list_has_id(gl, gid)) {
                        char *log_path = path_join(profile_dir, "BepInEx/LogOutput.log");
                        long long last_played = file_mtime(log_path);
                        free(log_path);
                        if (last_played < 0) {
                            char *mods_path = path_join(profile_dir, "mods.yml");
                            last_played = file_mtime(mods_path);
                            free(mods_path);
                        }
                        if (last_played < 0)
                            last_played = 0;

                        size_t nlen = strlen(sref->name) + strlen(profile_name) + 4;
                        char *disp_name = xmalloc(nlen);
                        sprintf(disp_name, "%s (%s)", sref->name, profile_name);

                        char *ls = strtolower_dup(sref->name);
                        char *lp = strtolower_dup(profile_name);
                        char *lf = strtolower_dup(game_folder);
                        char *kw = xmalloc(strlen(ls) + strlen(lp) + strlen(lf) + strlen(sref->appid) + 40);
                        sprintf(kw, "%s %s %s r2modman modded modpack steam %s", ls, lp, lf, sref->appid);
                        free(ls);
                        free(lp);
                        free(lf);

                        Game g = {0};
                        g.id = gid;
                        g.name = disp_name;
                        g.source = xstrdup("r2modman \xC2\xB7 Steam");
                        g.keywords = kw;
                        g.image = xstrdup(sref->image);
                        g.icon_name = xstrdup("com.valvesoftware.Steam");
                        g.last_played = last_played;
                        strvec_push(&g.command, xstrdup(self_exe));
                        strvec_push(&g.command, xstrdup("--launch-r2"));
                        strvec_push(&g.command, xstrdup(r2_game_dir));
                        strvec_push(&g.command, xstrdup(profile_name));
                        strvec_push(&g.command, xstrdup(sref->appid));
                        game_list_add(gl, g);
                        gid = NULL;
                    }
                    free(gid);
                    free(profile_dir);
                }
                closedir(pd);
            }

            free(profiles_dir);
            free(r2_game_dir);
        }
        closedir(gd);
    }

    strvec_free(&roots);
}

static int launch_r2(const char *r2_game_dir, const char *profile_name,
                     const char *appid, bool dry_run) {
    char *profiles_dir = path_join(r2_game_dir, "profiles");
    char *profile_dir = path_join(profiles_dir, profile_name);
    free(profiles_dir);

    if (!is_dir(profile_dir)) {
        fprintf(stderr, "r2modman profile not found: %s\n", profile_dir);
        free(profile_dir);
        return 1;
    }

    char *linux_wrapper = path_join(r2_game_dir, "linux_wrapper.sh");
    bool use_linux = has_r2_linux_script(profile_dir) && is_file(linux_wrapper);

    StrVec args = {0};
    if (use_linux) {
        strvec_push(&args, linux_wrapper);
        strvec_push(&args, xstrdup("--r2profile"));
        strvec_push(&args, xstrdup(profile_name));
    } else {
        free(linux_wrapper);
        char *preloader = find_r2_preloader(profile_dir);
        if (!preloader) {
            fprintf(stderr, "No BepInEx preloader found in profile: %s\n", profile_dir);
            free(profile_dir);
            return 1;
        }
        char resolved[PATH_MAX];
        if (!realpath(preloader, resolved)) {
            fprintf(stderr, "Failed to resolve preloader path: %s\n", preloader);
            free(preloader);
            free(profile_dir);
            return 1;
        }
        free(preloader);

        bool v4 = is_doorstop_v4(profile_dir);
        char *z_path = xmalloc(strlen(resolved) + 3);
        sprintf(z_path, "Z:%s", resolved);

        strvec_push(&args, xstrdup("--"));
        strvec_push(&args, xstrdup(v4 ? "--doorstop-enabled" : "--doorstop-enable"));
        strvec_push(&args, xstrdup("true"));
        strvec_push(&args, xstrdup(v4 ? "--doorstop-target-assembly" : "--doorstop-target"));
        strvec_push(&args, z_path);
        strvec_push(&args, xstrdup("--r2profile"));
        strvec_push(&args, xstrdup(profile_name));
    }
    free(profile_dir);

    bool has_xdg = find_in_path("xdg-open");
    bool has_steam = find_in_path("steam");
    char *steam_uri = xmalloc(strlen("steam://rungameid/") + strlen(appid) + 1);
    sprintf(steam_uri, "steam://rungameid/%s", appid);

    if (dry_run) {
        char *wrapper_args = path_join(r2_game_dir, "wrapper_args.txt");
        printf("wrapper_args: %s\n", wrapper_args);
        free(wrapper_args);
        for (size_t i = 0; i < args.len; i++)
            printf("%s\n", args.items[i]);
        if (has_xdg)
            printf("launch: xdg-open %s\n", steam_uri);
        else if (has_steam)
            printf("launch: steam %s\n", steam_uri);
        else
            printf("launch: flatpak run com.valvesoftware.Steam %s\n", steam_uri);
        free(steam_uri);
        strvec_free(&args);
        return 0;
    }

    char *wrapper_args = path_join(r2_game_dir, "wrapper_args.txt");
    char *tmp_path = xmalloc(strlen(wrapper_args) + 32);
    sprintf(tmp_path, "%s.tmp.%ld", wrapper_args, (long)getpid());

    bool wrote = false;
    FILE *fp = fopen(tmp_path, "wb");
    if (fp) {
        bool ok = true;
        for (size_t i = 0; i < args.len; i++) {
            if (fprintf(fp, "%s\n", args.items[i]) < 0) {
                ok = false;
                break;
            }
        }
        if (fflush(fp) != 0)
            ok = false;
        if (fclose(fp) != 0)
            ok = false;
        if (ok && rename(tmp_path, wrapper_args) == 0)
            wrote = true;
        else
            unlink(tmp_path);
    }
    free(tmp_path);

    if (!wrote) {
        fp = fopen(wrapper_args, "wb");
        if (!fp) {
            fprintf(stderr, "Failed to write %s: %s\n", wrapper_args, strerror(errno));
            free(wrapper_args);
            free(steam_uri);
            strvec_free(&args);
            return 1;
        }
        for (size_t i = 0; i < args.len; i++)
            fprintf(fp, "%s\n", args.items[i]);
        if (fclose(fp) != 0) {
            free(wrapper_args);
            free(steam_uri);
            strvec_free(&args);
            return 1;
        }
    }
    free(wrapper_args);
    strvec_free(&args);

    if (has_xdg) {
        char *argv[] = {"xdg-open", steam_uri, NULL};
        execvp(argv[0], argv);
    } else if (has_steam) {
        char *argv[] = {"steam", steam_uri, NULL};
        execvp(argv[0], argv);
    } else {
        char *argv[] = {"flatpak", "run", "com.valvesoftware.Steam", steam_uri, NULL};
        execvp(argv[0], argv);
    }
    perror("execvp");
    free(steam_uri);
    return 1;
}

/* ── Main ────────────────────────────────────────────────────────────────── */

int main(int argc, char **argv) {
    if (argc >= 5 && strcmp(argv[1], "--launch-r2") == 0) {
        bool dry_run = (argc >= 6 && strcmp(argv[5], "--dry-run") == 0);
        return launch_r2(argv[2], argv[3], argv[4], dry_run);
    }

    const char *home = getenv("HOME");
    if (!home || !*home) {
        puts("[]");
        return 0;
    }

    char *self_exe = get_self_exe(argc > 0 ? argv[0] : NULL);
    bool has_xdg = find_in_path("xdg-open");
    GameList gl = {0};
    SteamRefVec steam_refs = {0};

    discover_steam(home, &gl, &steam_refs, has_xdg);
    discover_r2modman(home, &gl, &steam_refs, self_exe);
    discover_prism(home, &gl);
    discover_heroic(home, &gl, has_xdg);
    discover_desktop_games(home, &gl);

    if (gl.len > 1)
        qsort(gl.items, gl.len, sizeof(Game), cmp_games);

    game_list_print_json(&gl);
    steamref_free(&steam_refs);
    game_list_free(&gl);
    free(self_exe);
    return 0;
}
