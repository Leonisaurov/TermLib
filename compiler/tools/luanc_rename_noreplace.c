#define _GNU_SOURCE 1

#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/syscall.h>
#include <unistd.h>

#ifndef RENAME_NOREPLACE
#define RENAME_NOREPLACE (1u << 0)
#endif

int main(int argc, char **argv) {
#if defined(__linux__) && defined(SYS_renameat2)
  if (argc != 3) {
    fputs("usage: luanc_rename_noreplace SOURCE DESTINATION\n", stderr);
    return 2;
  }
  if (syscall(SYS_renameat2, AT_FDCWD, argv[1], AT_FDCWD, argv[2],
              RENAME_NOREPLACE) == 0)
    return 0;
  fprintf(stderr, "renameat2(RENAME_NOREPLACE): %s\n", strerror(errno));
  return 1;
#else
  (void)argc;
  (void)argv;
  fputs("renameat2(RENAME_NOREPLACE) is unavailable on this platform\n", stderr);
  return 2;
#endif
}
