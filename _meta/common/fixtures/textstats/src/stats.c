#include "stats.h"

static int is_space(char c)
{
    return c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\v' || c == '\f';
}

size_t count_lines(const char *text, size_t len)
{
    size_t lines = 0;

    for (size_t i = 0; i < len; i++)
        if (text[i] == '\n')
            lines++;
    /* a last line without a trailing newline is still a line */
    if (len > 0 && text[len - 1] != '\n')
        lines++;
    return lines;
}

size_t count_words(const char *text, size_t len)
{
    size_t words = 0;
    int in_word = 0;

    for (size_t i = 0; i < len; i++) {
        if (is_space(text[i])) {
            if (in_word)
                words++; /* a word is counted when the whitespace after it is seen */
            in_word = 0;
        } else {
            in_word = 1;
        }
    }
    return words;
}

size_t longest_line(const char *text, size_t len)
{
    size_t longest = 0, current = 0;

    for (size_t i = 0; i < len; i++) {
        if (text[i] == '\n') {
            if (current > longest)
                longest = current;
            current = 0;
        } else {
            current++;
        }
    }
    return current > longest ? current : longest;
}

void compute_stats(const char *text, size_t len, struct text_stats *out)
{
    out->lines = count_lines(text, len);
    out->words = count_words(text, len);
    out->bytes = len;
    out->longest_line = longest_line(text, len);
}
