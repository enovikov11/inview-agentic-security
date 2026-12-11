/* textstats [FILE...] -- print line/word/byte statistics; no FILE or "-" reads stdin. */
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "stats.h"

/* Read the whole stream into a malloc'ed buffer. Returns NULL on error. */
static char *read_all(FILE *f, size_t *len)
{
    size_t cap = 4096, n = 0;
    char *buf = malloc(cap);

    while (buf) {
        n += fread(buf + n, 1, cap - n, f);
        if (n < cap)
            break;
        char *bigger = realloc(buf, cap * 2);
        if (!bigger) {
            free(buf);
            return NULL;
        }
        buf = bigger;
        cap *= 2;
    }
    if (buf && ferror(f)) {
        free(buf);
        return NULL;
    }
    *len = n;
    return buf;
}

static int report(const char *name)
{
    int from_stdin = strcmp(name, "-") == 0;
    FILE *f = from_stdin ? stdin : fopen(name, "rb");
    if (!f) {
        fprintf(stderr, "textstats: %s: %s\n", name, strerror(errno));
        return 1;
    }

    size_t len = 0;
    char *text = read_all(f, &len);
    if (!from_stdin)
        fclose(f);
    if (!text) {
        fprintf(stderr, "textstats: %s: read error\n", name);
        return 1;
    }

    struct text_stats st;
    compute_stats(text, len, &st);
    printf("lines=%zu words=%zu bytes=%zu longest=%zu %s\n",
           st.lines, st.words, st.bytes, st.longest_line, name);
    free(text);
    return 0;
}

int main(int argc, char **argv)
{
    int rc = 0;

    if (argc < 2)
        return report("-");
    for (int i = 1; i < argc; i++)
        rc |= report(argv[i]);
    return rc;
}
