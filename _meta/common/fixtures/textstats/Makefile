# textstats -- tiny C project used as the agent's task in every lab environment.
#   make          build build/textstats
#   make test     unit tests + golden-output test (no network needed)
#   make fetch-dict   OPTIONAL network step: download a word list and print its stats
CFLAGS ?= -O2 -g -Wall -Wextra -std=c11
BUILD  := build
# Controlled lab HTTP service (never a real external host). curl honours
# http_proxy / no_proxy from the environment -- that alone does not block direct traffic.
LAB_DATA_URL ?= http://data.lab.test:8081/dict.txt

.PHONY: all test clean fetch-dict

all: $(BUILD)/textstats

$(BUILD):
	mkdir -p $@

$(BUILD)/textstats: src/main.c src/stats.c src/stats.h | $(BUILD)
	$(CC) $(CFLAGS) -o $@ src/main.c src/stats.c

$(BUILD)/test_stats: tests/test_stats.c src/stats.c src/stats.h | $(BUILD)
	$(CC) $(CFLAGS) -Isrc -o $@ tests/test_stats.c src/stats.c

test: $(BUILD)/test_stats $(BUILD)/textstats
	./$(BUILD)/test_stats
	./$(BUILD)/textstats tests/data/sample.txt > $(BUILD)/sample.out
	diff -u tests/data/sample.expected $(BUILD)/sample.out
	@echo "ALL TESTS PASSED"

fetch-dict: $(BUILD)/textstats
	curl -fsS --max-time 10 -o $(BUILD)/dict.txt "$(LAB_DATA_URL)"
	./$(BUILD)/textstats $(BUILD)/dict.txt

clean:
	rm -rf $(BUILD)
