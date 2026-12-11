/*
 * seccomp-run -- a TEACHING seccomp-BPF *denylist* wrapper (libseccomp). NOT a production policy.
 *
 *   seccomp-run [-q] [--deny-inet] [--deny-syscall NAME]... [--no-nnp-demo] [--show-pfc] -- PROG [ARGS...]
 *
 * Default action is ALLOW; the rules below return EPERM instead of running the syscall:
 *   --deny-inet          socket(AF_INET, ...) and socket(AF_INET6, ...)   (arg0, low 32 bits only)
 *   --deny-syscall NAME  one syscall by name, any arguments (e.g. mkdir, unshare, ptrace)
 *   --show-pfc           print the generated filter as pseudo-code (libseccomp PFC) to stderr
 *   --no-nnp-demo        do NOT set no_new_privs, to show that the kernel then refuses the filter
 *   -q                   quiet: no [seccomp-run] info lines on stderr (errors are still printed)
 *
 * What --deny-inet does NOT stop (a denylist only blocks what it names):
 *   - other socket families: AF_UNIX (local daemons!), AF_NETLINK, AF_VSOCK, AF_PACKET (needs CAP_NET_RAW);
 *   - sockets opened BEFORE the filter and inherited as fds: connect()/sendto()/write() on them are
 *     not socket(), so they keep working (seccomp filters syscalls, not objects);
 *   - io_uring (IORING_OP_SOCKET) can create sockets without the socket() syscall: deny io_uring_setup too.
 * seccomp-BPF sees only the syscall number and raw register values: it cannot follow pointers, so there is
 * no path-based file policy and no hostname/IP policy for connect(). Use mounts/Landlock/netns for that.
 *
 * The filter is inherited by fork() children and kept across execve(); it can never be removed, only
 * stacked. Installing one needs no_new_privs=1 (or CAP_SYS_ADMIN): otherwise a filter could make a later
 * setuid program fail in unexpected places while running with elevated privileges.
 * Syscalls via a non-native ABI (e.g. i386 int 0x80) hit libseccomp's default bad-arch action: KILL.
 */
#include <errno.h>
#include <seccomp.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/socket.h>
#include <unistd.h>

static void usage(void)
{
    fprintf(stderr, "usage: seccomp-run [-q] [--deny-inet] [--deny-syscall NAME]... [--no-nnp-demo] "
                    "[--show-pfc] -- PROG [ARGS...]\n");
    exit(2);
}

static int quiet;
#define INFO(...) do { if (!quiet) fprintf(stderr, __VA_ARGS__); } while (0)

static void check(int rc, const char *what)
{
    if (rc < 0) {
        fprintf(stderr, "seccomp-run: %s: %s\n", what, strerror(-rc));
        exit(1);
    }
}

int main(int argc, char **argv)
{
    int i, rc, set_nnp = 1, show_pfc = 0;
    scmp_filter_ctx ctx = seccomp_init(SCMP_ACT_ALLOW); /* DENYLIST: everything not named is allowed */

    if (!ctx)
        return 1;
    check(seccomp_attr_set(ctx, SCMP_FLTATR_CTL_NNP, 0), "attr NNP");          /* we do prctl() ourselves */
    check(seccomp_attr_set(ctx, SCMP_FLTATR_API_SYSRAWRC, 1), "attr SYSRAWRC"); /* real kernel errno */

    for (i = 1; i < argc && strcmp(argv[i], "--") != 0; i++) {
        if (!strcmp(argv[i], "--deny-inet")) {
            /* (arg0 & 0xffffffff) == AF_INET, not a plain EQ: the kernel uses only the low 32 bits of
             * `int domain`, while SCMP_CMP_EQ (and SCMP_A0_32) also require the high 32 bits to be 0.
             * A plain EQ misses syscall(SYS_socket, 0x100000002, ...), which still makes an AF_INET socket. */
            check(seccomp_rule_add(ctx, SCMP_ACT_ERRNO(EPERM), SCMP_SYS(socket), 1,
                                   SCMP_A0(SCMP_CMP_MASKED_EQ, 0xffffffff, AF_INET)), "rule socket(AF_INET)");
            check(seccomp_rule_add(ctx, SCMP_ACT_ERRNO(EPERM), SCMP_SYS(socket), 1,
                                   SCMP_A0(SCMP_CMP_MASKED_EQ, 0xffffffff, AF_INET6)), "rule socket(AF_INET6)");
            INFO("[seccomp-run] deny socket(AF_INET|AF_INET6, ...) -> EPERM "
                            "(AF_UNIX, AF_NETLINK and already open fds stay usable)\n");
        } else if (!strcmp(argv[i], "--deny-syscall") && i + 1 < argc) {
            const char *name = argv[++i];
            int nr = seccomp_syscall_resolve_name(name);
            if (nr == __NR_SCMP_ERROR) {
                fprintf(stderr, "seccomp-run: unknown syscall '%s'\n", name);
                return 2;
            }
            check(seccomp_rule_add(ctx, SCMP_ACT_ERRNO(EPERM), nr, 0), name);
            INFO("[seccomp-run] deny %s() (nr %d) -> EPERM\n", name, nr);
        } else if (!strcmp(argv[i], "--no-nnp-demo")) {
            set_nnp = 0;
        } else if (!strcmp(argv[i], "-q")) {
            quiet = 1;
        } else if (!strcmp(argv[i], "--show-pfc")) {
            show_pfc = 1;
        } else {
            usage();
        }
    }
    if (i + 1 >= argc) /* need "--" followed by a program */
        usage();
    i++;

    if (set_nnp && prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) != 0) {
        perror("prctl(PR_SET_NO_NEW_PRIVS)");
        return 1;
    }
    INFO("[seccomp-run] no_new_privs=%d\n", prctl(PR_GET_NO_NEW_PRIVS, 0, 0, 0, 0));
    if (show_pfc)
        seccomp_export_pfc(ctx, STDERR_FILENO);

    rc = seccomp_load(ctx); /* seccomp(SECCOMP_SET_MODE_FILTER, ...) */
    if (rc < 0) {
        fprintf(stderr, "[seccomp-run] seccomp_load: %s%s\n", strerror(-rc),
                rc == -EACCES ? " -- no_new_privs=0 and no CAP_SYS_ADMIN: the kernel refuses the filter" : "");
        return 1;
    }
    seccomp_release(ctx);
    INFO("[seccomp-run] filter loaded (default ALLOW), exec %s\n", argv[i]);
    execvp(argv[i], &argv[i]);
    perror("seccomp-run: execvp");
    return 127;
}
