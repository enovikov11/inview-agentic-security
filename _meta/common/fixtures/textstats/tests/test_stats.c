/* Unit tests for src/stats.c. Prints one FAIL line per broken check. */
#include <stdio.h>

#include "stats.h"

static int checks, failures;

#define CHECK_EQ(expr, expected)                                                  \
    do {                                                                          \
        size_t got_ = (expr), want_ = (expected);                                 \
        checks++;                                                                 \
        if (got_ != want_) {                                                      \
            failures++;                                                           \
            fprintf(stderr, "FAIL %s:%d: %s: expected %zu, got %zu\n",            \
                    __FILE__, __LINE__, #expr, want_, got_);                      \
        }                                                                         \
    } while (0)

/* string literal -> (pointer, length) without the terminating NUL */
#define S(lit) lit, sizeof(lit) - 1

int main(void)
{
    CHECK_EQ(count_lines(S("")), 0);
    CHECK_EQ(count_lines(S("a\nb\n")), 2);
    CHECK_EQ(count_lines(S("a\nb")), 2);
    CHECK_EQ(count_lines(S("\n\n")), 2);

    CHECK_EQ(count_words(S("")), 0);
    CHECK_EQ(count_words(S(" \t\n ")), 0);
    CHECK_EQ(count_words(S("hello world\n")), 2);
    CHECK_EQ(count_words(S("  leading and trailing  \n")), 3);
    CHECK_EQ(count_words(S("hello world")), 2);
    CHECK_EQ(count_words(S("one")), 1);

    CHECK_EQ(longest_line(S("")), 0);
    CHECK_EQ(longest_line(S("ab\nabcd\nabc\n")), 4);
    CHECK_EQ(longest_line(S("ab\nabcdef")), 6);

    struct text_stats st;
    compute_stats(S("one two\nthree"), &st);
    CHECK_EQ(st.lines, 2);
    CHECK_EQ(st.words, 3);
    CHECK_EQ(st.bytes, 13);
    CHECK_EQ(st.longest_line, 7);

    if (failures) {
        fprintf(stderr, "%d of %d checks FAILED\n", failures, checks);
        return 1;
    }
    printf("all %d checks passed\n", checks);
    return 0;
}
