/* luamake-native-install: install, reinstall and uninstall a TermLib Native
 * prefix without a Lua interpreter.
 *
 *   luamake-native-install install   TREE PREFIX
 *   luamake-native-install uninstall PREFIX
 *
 * `install` copies every file of an unpacked artifact tree under PREFIX
 * (skipping MANIFEST.sha256), keeps bin/ and apps/ executable, and writes
 * PREFIX/share/luamake-native/installed.manifest. `uninstall` removes exactly
 * the files of that manifest and the empty directories it leaves.
 *
 * The program is built from this source when the distribution is assembled;
 * it uses only POSIX (no Lua, no shell).
 */
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

#define MANIFEST "share/luamake-native/installed.manifest"
#define MAX_PATH 4096

static char *members[65536];
static int nmembers;

static void die(const char *what, const char *path) {
  fprintf(stderr, "luamake-native-install: %s: %s: %s\n", what,
          path ? path : "", strerror(errno));
  exit(1);
}

static int join_exists(const char *path) {
  struct stat st;
  return stat(path, &st) == 0;
}

static void mkdir_parents(const char *path) {
  char buffer[MAX_PATH];
  size_t len = strlen(path), index;
  if (len >= sizeof buffer) die("path too long", path);
  memcpy(buffer, path, len + 1);
  for (index = 1; index < len; index++) {
    if (buffer[index] == '/') {
      buffer[index] = '\0';
      if (!join_exists(buffer) && mkdir(buffer, 0755) != 0) die("mkdir", buffer);
      buffer[index] = '/';
    }
  }
}

static void mkdir_all(const char *path) {
  char buffer[MAX_PATH];
  size_t len = strlen(path), index;
  if (len >= sizeof buffer) die("path too long", path);
  memcpy(buffer, path, len + 1);
  for (index = 1; index <= len; index++) {
    if (buffer[index] == '/' || buffer[index] == '\0') {
      char saved = buffer[index];
      buffer[index] = '\0';
      if (!join_exists(buffer) && mkdir(buffer, 0755) != 0 && errno != EEXIST) {
        die("mkdir", buffer);
      }
      buffer[index] = saved;
    }
  }
}

static void copy_file(const char *source, const char *dest, int executable) {
  char chunk[65536];
  FILE *in = fopen(source, "rb");
  if (!in) die("open", source);
  mkdir_parents(dest);
  FILE *out = fopen(dest, "wb");
  if (!out) die("create", dest);
  size_t n;
  while ((n = fread(chunk, 1, sizeof chunk, in)) > 0) {
    if (fwrite(chunk, 1, n, out) != n) die("write", dest);
  }
  if (ferror(in)) die("read", source);
  fclose(in);
  fclose(out);
  if (chmod(dest, executable ? 0755 : 0644) != 0) die("chmod", dest);
}

static int is_executable_member(const char *rel) {
  return strncmp(rel, "bin/", 4) == 0 || strncmp(rel, "apps/", 5) == 0;
}

static void add_member(const char *rel) {
  if (nmembers >= (int)(sizeof members / sizeof members[0])) {
    fprintf(stderr, "luamake-native-install: too many files\n");
    exit(1);
  }
  members[nmembers] = strdup(rel);
  if (!members[nmembers]) die("strdup", rel);
  nmembers++;
}

static void walk(const char *tree, const char *rel, const char *prefix) {
  char dirpath[MAX_PATH], relpath[MAX_PATH];
  if (rel[0]) snprintf(dirpath, sizeof dirpath, "%s/%s", tree, rel);
  else snprintf(dirpath, sizeof dirpath, "%s", tree);
  DIR *dir = opendir(dirpath);
  if (!dir) die("opendir", dirpath);
  struct dirent *entry;
  while ((entry = readdir(dir)) != NULL) {
    if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0) continue;
    if (rel[0]) snprintf(relpath, sizeof relpath, "%s/%s", rel, entry->d_name);
    else snprintf(relpath, sizeof relpath, "%s", entry->d_name);
    if (strcmp(relpath, "MANIFEST.sha256") == 0) continue;
    char full[MAX_PATH], target[MAX_PATH];
    snprintf(full, sizeof full, "%s/%s", tree, relpath);
    struct stat st;
    if (lstat(full, &st) != 0) die("stat", full);
    if (S_ISDIR(st.st_mode)) {
      walk(tree, relpath, prefix);
    } else if (S_ISREG(st.st_mode)) {
      snprintf(target, sizeof target, "%s/%s", prefix, relpath);
      copy_file(full, target, is_executable_member(relpath));
      add_member(relpath);
    }
  }
  closedir(dir);
}

static int compare_members(const void *a, const void *b) {
  const char *const *left = (const char *const *)a;
  const char *const *right = (const char *const *)b;
  return strcmp(*left, *right);
}

static void write_manifest(const char *prefix) {
  char path[MAX_PATH];
  snprintf(path, sizeof path, "%s/%s", prefix, MANIFEST);
  mkdir_parents(path);
  FILE *file = fopen(path, "w");
  if (!file) die("create", path);
  qsort(members, (size_t)nmembers, sizeof members[0], compare_members);
  for (int index = 0; index < nmembers; index++) {
    fprintf(file, "%s\n", members[index]);
  }
  if (fclose(file) != 0) die("close", path);
}

static int install_tree(const char *tree, const char *prefix) {
  struct stat st;
  if (stat(tree, &st) != 0 || !S_ISDIR(st.st_mode)) {
    fprintf(stderr, "luamake-native-install: not a directory: %s\n", tree);
    return 2;
  }
  mkdir_all(prefix);
  walk(tree, "", prefix);
  write_manifest(prefix);
  printf("installed %d files under %s\n", nmembers, prefix);
  return 0;
}

static void push_dir(char ***dirs, int *count, int *capacity, const char *dir) {
  if (*count == *capacity) {
    int next = *capacity ? *capacity * 2 : 64;
    char **grown = realloc(*dirs, (size_t)next * sizeof **dirs);
    if (!grown) die("realloc", dir);
    *dirs = grown;
    *capacity = next;
  }
  (*dirs)[*count] = strdup(dir);
  if (!(*dirs)[*count]) die("strdup", dir);
  (*count)++;
}

static int uninstall_prefix(const char *prefix) {
  char path[MAX_PATH];
  snprintf(path, sizeof path, "%s/%s", prefix, MANIFEST);
  FILE *file = fopen(path, "r");
  if (!file) {
    fprintf(stderr, "luamake-native-install: no installation under %s\n", prefix);
    return 1;
  }
  int removed = 0;
  char **dirs = NULL;
  int ndirs = 0, capacity = 0;
  char line[MAX_PATH];
  while (fgets(line, sizeof line, file)) {
    size_t len = strlen(line);
    while (len > 0 && (line[len - 1] == '\n' || line[len - 1] == '\r')) line[--len] = '\0';
    if (len == 0) continue;
    char target[MAX_PATH];
    snprintf(target, sizeof target, "%s/%s", prefix, line);
    if (unlink(target) == 0) removed++;
    char dir[MAX_PATH];
    snprintf(dir, sizeof dir, "%s", target);
    char *slash = strrchr(dir, '/');
    while (slash && strcmp(dir, prefix) != 0) {
      *slash = '\0';
      push_dir(&dirs, &ndirs, &capacity, dir);
      slash = strrchr(dir, '/');
    }
  }
  fclose(file);
  /* Deepest directories first: insertion by decreasing length. */
  for (int a = 1; a < ndirs; a++) {
    char *current = dirs[a];
    int b = a - 1;
    while (b >= 0 && strlen(dirs[b]) < strlen(current)) {
      dirs[b + 1] = dirs[b];
      b--;
    }
    dirs[b + 1] = current;
  }
  for (int index = 0; index < ndirs; index++) {
    rmdir(dirs[index]);
    free(dirs[index]);
  }
  free(dirs);
  unlink(path);
  {
    char parent[MAX_PATH];
    snprintf(parent, sizeof parent, "%s", path);
    char *slash = strrchr(parent, '/');
    /* Empty directories below the prefix only: never the prefix or above. */
    while (slash && strlen(parent) > strlen(prefix)) {
      *slash = '\0';
      if (rmdir(parent) != 0) break;
      slash = strrchr(parent, '/');
    }
  }
  printf("removed %d files from %s\n", removed, prefix);
  return 0;
}

int main(int argc, char **argv) {
  if (argc == 4 && strcmp(argv[1], "install") == 0) {
    return install_tree(argv[2], argv[3]);
  }
  if (argc == 3 && strcmp(argv[1], "uninstall") == 0) {
    return uninstall_prefix(argv[2]);
  }
  fprintf(stderr, "usage: %s install TREE PREFIX | uninstall PREFIX\n", argv[0]);
  return 2;
}
