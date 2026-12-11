/*
 * sockdemo -- try to create a few socket types and print the result / errno; then fork a child
 * and repeat, to show that a seccomp filter is inherited.
 *
 *   sockdemo [--http-fd N]
 *
 * The row "AF_INET|1<<32" calls syscall(SYS_socket, 0x100000002, ...): the kernel uses only the low
 * 32 bits of `int domain`, so this is an AF_INET socket too. A filter comparing the full 64-bit register
 * with == AF_INET would miss it; seccomp-run masks arg0 to 32 bits and denies it.
 *
 * --http-fd N: send "GET /v1/models HTTP/1.0" over socket fd N that was opened BEFORE the filter, e.g.
 *     exec 3<>/dev/tcp/10.0.2.100/8080; ./seccomp-run --deny-inet -- ./sockdemo --http-fd 3
 * to show that a socket(AF_INET) denylist does not affect descriptors that already exist.
 */
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <errno.h>
#include <netinet/in.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <unistd.h>

static void show_status(const char *who)
{
    char line[256];
    FILE *f = fopen("/proc/self/status", "r");

    if (!f)
        return;
    while (fgets(line, sizeof line, f))
        if (!strncmp(line, "NoNewPrivs:", 11) || !strncmp(line, "Seccomp:", 8) ||
            !strncmp(line, "Seccomp_filters:", 16))
            printf("%-6s pid %-7d %s", who, getpid(), line);
    fclose(f);
}

static void report(const char *who, const char *name, long fd)
{
    int dom = -1;
    socklen_t len = sizeof dom;

    if (fd < 0) {
        printf("%-6s socket(%-13s) = -1 %s (%s)\n", who, name, strerrorname_np(errno), strerror(errno));
        return;
    }
    getsockopt(fd, SOL_SOCKET, SO_DOMAIN, &dom, &len);
    printf("%-6s socket(%-13s) = %ld  OK", who, name, fd);
    if (strchr(name, '|') && dom == AF_INET) /* the raw 64-bit call: show what the kernel made */
        printf("  (domain = AF_INET)");
    printf("\n");
    close(fd);
}

static void try_socket(const char *who, const char *name, int domain, int type)
{
    report(who, name, socket(domain, type, 0));
}

static void try_all(const char *who)
{
    show_status(who);
    try_socket(who, "AF_INET", AF_INET, SOCK_STREAM);
    report(who, "AF_INET|1<<32", syscall(SYS_socket, 0x100000002L, (long)SOCK_STREAM, 0L));
    try_socket(who, "AF_INET6", AF_INET6, SOCK_STREAM);
    try_socket(who, "AF_UNIX", AF_UNIX, SOCK_STREAM);
    try_socket(who, "AF_NETLINK", AF_NETLINK, SOCK_RAW);
    fflush(stdout);
}

static void use_inherited(int fd)
{
    static const char req[] = "GET /v1/models HTTP/1.0\r\nHost: 10.0.2.100\r\n\r\n";
    struct sockaddr_in peer;
    socklen_t len = sizeof peer;
    struct stat st;
    char buf[256];
    ssize_t n;

    if (fstat(fd, &st) != 0 || !S_ISSOCK(st.st_mode)) {
        printf("fd %d is not an open socket\n", fd);
        return;
    }
    if (getpeername(fd, (struct sockaddr *)&peer, &len) == 0 && peer.sin_family == AF_INET)
        printf("inherited fd %d: TCP socket to %s:%d, opened before the filter\n", fd,
               inet_ntoa(peer.sin_addr), ntohs(peer.sin_port));
    if (write(fd, req, sizeof req - 1) < 0) {
        printf("write(fd %d) = -1 %s\n", fd, strerrorname_np(errno));
        return;
    }
    n = read(fd, buf, sizeof buf - 1);
    if (n < 0) {
        printf("read(fd %d) = -1 %s\n", fd, strerrorname_np(errno));
        return;
    }
    buf[n] = '\0';
    buf[strcspn(buf, "\r\n")] = '\0';
    printf("sent GET over inherited fd %d, reply: %s\n", fd, buf);
}

int main(int argc, char **argv)
{
    int http_fd = -1;
    pid_t pid;

    if (argc == 3 && !strcmp(argv[1], "--http-fd"))
        http_fd = atoi(argv[2]);
    else if (argc != 1) {
        fprintf(stderr, "usage: sockdemo [--http-fd N]\n");
        return 2;
    }

    try_all("parent");
    pid = fork(); /* the child gets a copy of the parent's seccomp filter */
    if (pid == 0) {
        try_all("child");
        _exit(0);
    }
    waitpid(pid, NULL, 0);
    if (http_fd >= 0)
        use_inherited(http_fd);
    return 0;
}
