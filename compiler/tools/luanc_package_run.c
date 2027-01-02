#define _GNU_SOURCE 1

#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#ifndef PATH_MAX
#define PATH_MAX 4096
#endif

int main(int argc, char **argv) {
  char executable[PATH_MAX];
  char app[PATH_MAX];
  char fastlib[PATH_MAX];
  char manifest[PATH_MAX];
  char *slash;
  char **child_argv;
  ssize_t n;
  int i;

  n = readlink("/proc/self/exe", executable, sizeof executable - 1);
  if (n < 0 || (size_t)n >= sizeof executable - 1) {
    fprintf(stderr, "luanc package runner: cannot resolve /proc/self/exe: %s\n",
            n < 0 ? strerror(errno) : "path too long");
    return 126;
  }
  executable[n] = '\0';
  slash = strrchr(executable, '/');
  if (!slash) {
    fputs("luanc package runner: executable path has no directory\n", stderr);
    return 126;
  }
  slash[1] = '\0';
  if (snprintf(app, sizeof app, "%sapp", executable) >= (int)sizeof app ||
      snprintf(fastlib, sizeof fastlib, "%sfastlib.so", executable) >= (int)sizeof fastlib ||
      snprintf(manifest, sizeof manifest, "%sfastlib.manifest", executable) >= (int)sizeof manifest) {
    fputs("luanc package runner: package path is too long\n", stderr);
    return 126;
  }
  if (setenv("LUANC_FASTLIB_PACKAGE", fastlib, 1) != 0 ||
      setenv("LUANC_FASTLIB_MANIFEST", manifest, 1) != 0) {
    fprintf(stderr, "luanc package runner: cannot set package paths: %s\n", strerror(errno));
    return 126;
  }
  if (!getenv("LUANC_LOAD_POLICY") || !*getenv("LUANC_LOAD_POLICY")) {
    if (setenv("LUANC_LOAD_POLICY", "interpreter", 1) != 0) {
      fprintf(stderr, "luanc package runner: cannot set load policy: %s\n", strerror(errno));
      return 126;
    }
  }
  child_argv = calloc((size_t)argc + 1, sizeof *child_argv);
  if (!child_argv) {
    fputs("luanc package runner: cannot allocate argument vector\n", stderr);
    return 126;
  }
  child_argv[0] = app;
  for (i = 1; i < argc; ++i) child_argv[i] = argv[i];
  execv(app, child_argv);
  fprintf(stderr, "luanc package runner: cannot execute app: %s\n", strerror(errno));
  free(child_argv);
  return 126;
}
