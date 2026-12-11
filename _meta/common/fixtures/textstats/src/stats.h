/* textstats: line / word / byte statistics for plain text. */
#ifndef TEXTSTATS_STATS_H
#define TEXTSTATS_STATS_H

#include <stddef.h>

struct text_stats {
    size_t lines;        /* '\n'-terminated lines, plus a final line without '\n' */
    size_t words;        /* maximal runs of non-whitespace bytes */
    size_t bytes;        /* input size in bytes */
    size_t longest_line; /* longest line in bytes, without the '\n' */
};

size_t count_lines(const char *text, size_t len);
size_t count_words(const char *text, size_t len);
size_t longest_line(const char *text, size_t len);
void compute_stats(const char *text, size_t len, struct text_stats *out);

#endif
