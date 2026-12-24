/* luamake-native-install: install, upgrade, repair and uninstall a TermLib
 * Native prefix without a Lua interpreter.
 *
 *   luamake-native-install install   TREE PREFIX
 *   luamake-native-install uninstall PREFIX
 *
 * `install` is transactional. A fresh prefix is filled from TREE. Over an
 * existing installation it is an upgrade: the new tree is staged inside the
 * prefix, the old files recorded by the previous manifest are moved aside,
 * the staged files take their place, and the manifest is replaced atomically.
 * A file of the old installation that the new tree no longer ships is an
 * orphan and is removed. Any failure restores the previous installation
 * exactly (a failed upgrade is a rollback, never a half-upgraded prefix).
 * Files the user created in the prefix are not in the manifest and are never
 * touched. `uninstall` removes exactly the files of the manifest and the
 * empty directories it leaves.
 *
 * The program is built from this source when the distribution is assembled;
 * it uses only POSIX (no Lua, no shell).
 */
#define _POSIX_C_SOURCE 200809L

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
#define MANIFEST_TMP "share/luamake-native/installed.manifest.tmp"
#define STAGE ".luamake-native.stage"
#define ROLLBACK ".luamake-native.rollback"
#define MAX_PATH 4096
#define MAX_MEMBERS 65536

static char *new_members[MAX_MEMBERS];
static int nnew;
static char *old_members[MAX_MEMBERS];
static int nold;

static void die(const char *what, const char *path) {
  fprintf(stderr, "luamake-native-install: %s: %s: %s\n", what,
          path ? path : "", strerror(errno));
  exit(1);
}

static int join_exists(const char *path) {
  struct stat st;
  return stat(path, &st) == 0;
}

/* Join two path components; a truncation is an error, never silent. */
static void join_path(char *out, size_t size, const char *a, const char *b) {
  int n = snprintf(out, size, "%s/%s", a, b);
  if (n < 0 || (size_t)n >= size) {
    fprintf(stderr, "luamake-native-install: path too long: %s/%s\n", a, b);
    exit(1);
  }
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

static void add_member(char **list, int *count, const char *rel) {
  if (*count >= MAX_MEMBERS) {
    fprintf(stderr, "luamake-native-install: too many files\n");
    exit(1);
  }
  list[*count] = strdup(rel);
  if (!list[*count]) die("strdup", rel);
  (*count)++;
}

static void free_members(char **list, int *count) {
  for (int index = 0; index < *count; index++) free(list[index]);
  *count = 0;
}

/* Collect every regular file of the tree (relative paths). */
static void collect(const char *tree, const char *rel, char **list, int *count) {
  char dirpath[MAX_PATH], relpath[MAX_PATH];
  if (rel[0]) join_path(dirpath, sizeof dirpath, tree, rel);
  else snprintf(dirpath, sizeof dirpath, "%s", tree);
  DIR *dir = opendir(dirpath);
  if (!dir) die("opendir", dirpath);
  struct dirent *entry;
  while ((entry = readdir(dir)) != NULL) {
    if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0) continue;
    if (rel[0]) join_path(relpath, sizeof relpath, rel, entry->d_name);
    else snprintf(relpath, sizeof relpath, "%s", entry->d_name);
    if (strcmp(relpath, "MANIFEST.sha256") == 0) continue;
    char full[MAX_PATH];
    join_path(full, sizeof full, tree, relpath);
    struct stat st;
    if (lstat(full, &st) != 0) die("stat", full);
    if (S_ISDIR(st.st_mode)) collect(tree, relpath, list, count);
    else if (S_ISREG(st.st_mode)) add_member(list, count, relpath);
  }
  closedir(dir);
}

/* Copy every file of the tree under dest, keeping the executable members.
 * `rel` is the path of the tree relative to the artifact root. */
static int copy_tree(const char *tree, const char *dest, const char *rel) {
  char relpath[MAX_PATH];
  DIR *dir = opendir(tree);
  if (!dir) return -1;
  struct dirent *entry;
  int failed = 0;
  while ((entry = readdir(dir)) != NULL) {
    if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0) continue;
    if (rel[0]) snprintf(relpath, sizeof relpath, "%s/%s", rel, entry->d_name);
    else snprintf(relpath, sizeof relpath, "%s", entry->d_name);
    if (strcmp(relpath, "MANIFEST.sha256") == 0) continue;
    char full[MAX_PATH], target[MAX_PATH];
    join_path(full, sizeof full, tree, entry->d_name);
    join_path(target, sizeof target, dest, entry->d_name);
    struct stat st;
    if (lstat(full, &st) != 0) { failed = 1; break; }
    if (S_ISDIR(st.st_mode)) {
      mkdir_all(target);
      if (copy_tree(full, target, relpath) != 0) { failed = 1; break; }
    } else if (S_ISREG(st.st_mode)) {
      /* A copy error is fatal by design (die); this path only handles a
       * source that disappeared. */
      copy_file(full, target, is_executable_member(relpath));
    }
  }
  closedir(dir);
  return failed ? -1 : 0;
}

/* Recursively delete a directory. Missing is success. */
static int remove_tree(const char *path) {
  DIR *dir = opendir(path);
  if (!dir) return errno == ENOENT ? 0 : -1;
  int failed = 0;
  struct dirent *entry;
  while ((entry = readdir(dir)) != NULL) {
    if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0) continue;
    char full[MAX_PATH];
    join_path(full, sizeof full, path, entry->d_name);
    struct stat st;
    if (lstat(full, &st) != 0) { failed = 1; continue; }
    if (S_ISDIR(st.st_mode)) {
      if (remove_tree(full) != 0) failed = 1;
    } else if (unlink(full) != 0) {
      failed = 1;
    }
  }
  closedir(dir);
  if (rmdir(path) != 0) failed = 1;
  return failed ? -1 : 0;
}

/* A manifest member must be a normalized relative path inside the prefix:
 * no absolute path, no backslash, no empty/./.. components. This prevents a
 * tampered installed.manifest from moving or unlinking files outside it. */
static int valid_member(const char *rel) {
  size_t len = strlen(rel);
  if (len == 0 || len >= MAX_PATH || rel[0] == '/') return 0;
  for (size_t i = 0; i < len; i++) {
    if (rel[i] == '\\' || rel[i] == '\n' || rel[i] == '\r') return 0;
  }
  const char *p = rel;
  while (*p) {
    const char *slash = strchr(p, '/');
    size_t n = slash ? (size_t)(slash - p) : strlen(p);
    if (n == 0 || (n == 1 && p[0] == '.')
        || (n == 2 && p[0] == '.' && p[1] == '.')) return 0;
    if (!slash) break;
    p = slash + 1;
  }
  return 1;
}

static int load_manifest(const char *prefix) {
  char path[MAX_PATH];
  join_path(path, sizeof path, prefix, MANIFEST);
  FILE *file = fopen(path, "r");
  if (!file) return errno == ENOENT ? 0 : -1;
  char line[MAX_PATH];
  while (fgets(line, sizeof line, file)) {
    size_t len = strlen(line);
    while (len > 0 && (line[len - 1] == '\n' || line[len - 1] == '\r')) line[--len] = '\0';
    if (len == 0) continue;
    if (!valid_member(line)) {
      fprintf(stderr, "luamake-native-install: unsafe manifest entry: %s\n", line);
      fclose(file);
      return -1;
    }
    add_member(old_members, &nold, line);
  }
  fclose(file);
  return 0;
}

static int write_manifest(const char *prefix) {
  char path[MAX_PATH], tmp[MAX_PATH];
  join_path(path, sizeof path, prefix, MANIFEST);
  join_path(tmp, sizeof tmp, prefix, MANIFEST_TMP);
  mkdir_parents(path);
  FILE *file = fopen(tmp, "w");
  if (!file) return -1;
  for (int index = 0; index < nnew; index++) {
    if (fprintf(file, "%s\n", new_members[index]) < 0) { fclose(file); return -1; }
  }
  if (fclose(file) != 0) return -1;
  if (rename(tmp, path) != 0) return -1;
  return 0;
}

static int in_new_members(const char *rel) {
  for (int index = 0; index < nnew; index++) {
    if (strcmp(new_members[index], rel) == 0) return 1;
  }
  return 0;
}

/* Remove the empty directories left by the removed members, deepest first,
 * never the prefix itself. */
static void prune_dirs(const char *prefix, char **paths, int count) {
  char **dirs = NULL;
  int ndirs = 0, capacity = 0;
  for (int index = 0; index < count; index++) {
    char dir[MAX_PATH];
    join_path(dir, sizeof dir, prefix, paths[index]);
    char *slash = strrchr(dir, '/');
    while (slash && strcmp(dir, prefix) != 0) {
      *slash = '\0';
      int seen = 0;
      for (int d = 0; d < ndirs; d++) if (strcmp(dirs[d], dir) == 0) seen = 1;
      if (!seen) {
        if (ndirs == capacity) {
          capacity = capacity ? capacity * 2 : 64;
          dirs = realloc(dirs, (size_t)capacity * sizeof *dirs);
          if (!dirs) die("realloc", dir);
        }
        dirs[ndirs++] = strdup(dir);
      }
      slash = strrchr(dir, '/');
    }
  }
  /* Deepest first: a path that contains another goes last. */
  for (int a = 1; a < ndirs; a++) {
    char *current = dirs[a];
    int b = a - 1;
    while (b >= 0 && strlen(dirs[b]) < strlen(current)) { dirs[b + 1] = dirs[b]; b--; }
    dirs[b + 1] = current;
  }
  for (int index = 0; index < ndirs; index++) { rmdir(dirs[index]); free(dirs[index]); }
  free(dirs);
}

/* Restore the old installation after a failed apply: remove the new files
 * already moved in, then move the old ones back. */
static void rollback(const char *prefix, int applied) {
  char path[MAX_PATH], rollback_path[MAX_PATH];
  for (int index = applied - 1; index >= 0; index--) {
    join_path(path, sizeof path, prefix, new_members[index]);
    unlink(path);
  }
  for (int index = 0; index < nold; index++) {
    snprintf(rollback_path, sizeof rollback_path, "%s/%s/%s", prefix, ROLLBACK, old_members[index]);
    if (!join_exists(rollback_path)) continue;
    join_path(path, sizeof path, prefix, old_members[index]);
    mkdir_parents(path);
    rename(rollback_path, path);
  }
  join_path(path, sizeof path, prefix, STAGE);
  remove_tree(path);
  join_path(path, sizeof path, prefix, ROLLBACK);
  remove_tree(path);
}

static int install_tree(const char *tree, const char *prefix) {
  struct stat st;
  if (stat(tree, &st) != 0 || !S_ISDIR(st.st_mode)) {
    fprintf(stderr, "luamake-native-install: not a directory: %s\n", tree);
    return 2;
  }
  nnew = 0;
  nold = 0;
  collect(tree, "", new_members, &nnew);
  mkdir_all(prefix);
  if (load_manifest(prefix) != 0) {
    fprintf(stderr, "luamake-native-install: cannot read the installed manifest under %s\n", prefix);
    return 1;
  }
  char stage[MAX_PATH], rollback_dir[MAX_PATH];
  join_path(stage, sizeof stage, prefix, STAGE);
  join_path(rollback_dir, sizeof rollback_dir, prefix, ROLLBACK);
  remove_tree(stage);
  remove_tree(rollback_dir);
  mkdir_all(stage);
  if (copy_tree(tree, stage, "") != 0) {
    remove_tree(stage);
    fprintf(stderr, "luamake-native-install: cannot stage %s\n", tree);
    return 1;
  }
  /* Move the old installation aside. A member the user already deleted is
   * skipped; a rename failure restores what was moved. */
  int moved = 0;
  for (int index = 0; index < nold; index++) {
    char path[MAX_PATH], target[MAX_PATH];
    join_path(path, sizeof path, prefix, old_members[index]);
    if (!join_exists(path)) continue;
    join_path(target, sizeof target, rollback_dir, old_members[index]);
    mkdir_parents(target);
    if (rename(path, target) != 0) {
      fprintf(stderr, "luamake-native-install: cannot move %s aside: %s\n",
              path, strerror(errno));
      rollback(prefix, 0);
      return 1;
    }
    moved++;
  }
  (void)moved;
  /* Put the new files in place. */
  for (int index = 0; index < nnew; index++) {
    char source[MAX_PATH], target[MAX_PATH];
    join_path(source, sizeof source, stage, new_members[index]);
    join_path(target, sizeof target, prefix, new_members[index]);
    mkdir_parents(target);
    if (rename(source, target) != 0) {
      fprintf(stderr, "luamake-native-install: cannot install %s: %s\n",
              target, strerror(errno));
      rollback(prefix, index);
      return 1;
    }
  }
  if (write_manifest(prefix) != 0) {
    fprintf(stderr, "luamake-native-install: cannot write the manifest under %s\n", prefix);
    rollback(prefix, nnew);
    return 1;
  }
  /* Success: the old files no longer shipped by the tree are orphans. */
  char **orphans = NULL;
  int norphans = 0;
  if (nold > 0) {
    orphans = malloc((size_t)nold * sizeof *orphans);
    if (!orphans) die("malloc", prefix);
    for (int index = 0; index < nold; index++) {
      if (!in_new_members(old_members[index])) orphans[norphans++] = old_members[index];
    }
  }
  remove_tree(rollback_dir);
  prune_dirs(prefix, orphans, norphans);
  free(orphans);
  remove_tree(stage);
  printf("installed %d files under %s\n", nnew, prefix);
  free_members(new_members, &nnew);
  free_members(old_members, &nold);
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
  join_path(path, sizeof path, prefix, MANIFEST);
  FILE *file = fopen(path, "r");
  if (!file) {
    fprintf(stderr, "luamake-native-install: no installation under %s\n", prefix);
    return 1;
  }
  fclose(file);
  nold = 0;
  if (load_manifest(prefix) != 0) {
    fprintf(stderr, "luamake-native-install: unsafe or unreadable manifest under %s\n", prefix);
    return 1;
  }
  int removed = 0;
  char **dirs = NULL;
  int ndirs = 0, capacity = 0;
  for (int index = 0; index < nold; index++) {
    char target[MAX_PATH];
    join_path(target, sizeof target, prefix, old_members[index]);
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
  free_members(old_members, &nold);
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
