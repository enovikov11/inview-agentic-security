# Seccomp teaching tools for slides 2-6-seccomp-filter and 2-7-seccomp-limits.
# The slide scripts push this directory into the guest (~/seccomp) and build it there:
#   make          build seccomp-run (links libseccomp) and sockdemo (plain C)
#   make clean
# In the lab guest plain `cc seccomp-run.c -lseccomp` works; elsewhere pkg-config supplies the paths.
# -Wno-missing-field-initializers: libseccomp's SCMP_A0() macro leaves datum_b implicit
CFLAGS ?= -O2 -g -Wall -Wextra -Wno-missing-field-initializers
SECCOMP_CFLAGS ?= $(shell pkg-config --cflags libseccomp 2>/dev/null)
SECCOMP_LIBS ?= $(shell pkg-config --libs libseccomp 2>/dev/null || echo -lseccomp)

.PHONY: all clean

all: seccomp-run sockdemo

seccomp-run: seccomp-run.c
	$(CC) $(CFLAGS) $(SECCOMP_CFLAGS) -o $@ $< $(SECCOMP_LIBS)

sockdemo: sockdemo.c
	$(CC) $(CFLAGS) -o $@ $<

clean:
	rm -f seccomp-run sockdemo
