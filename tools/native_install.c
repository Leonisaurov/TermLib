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
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <time.h>
#include <unistd.h>

#define MANIFEST "share/luamake-native/installed.manifest"
#define MANIFEST_TMP "share/luamake-native/installed.manifest.tmp"
#define STAGE ".luamake-native.stage"
#define ROLLBACK ".luamake-native.rollback"
#define PHASE_FILE "phase"
#define LOCK ".luamake-native.lock"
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

static void prune_dirs(const char *prefix, char **paths, int count);
static void prune_manifest_dirs(const char *prefix);

static char *read_text_or_empty(const char *path) {
  FILE *file = fopen(path, "rb");
  if (!file) {
    char *empty = malloc(1);
    if (!empty) die("malloc", path);
    empty[0] = '\0';
    return empty;
  }
  if (fseek(file, 0, SEEK_END) != 0) { fclose(file); die("seek", path); }
  long size = ftell(file);
  if (size < 0) { fclose(file); die("tell", path); }
  rewind(file);
  char *data = malloc((size_t)size + 1);
  if (!data) die("malloc", path);
  size_t got = fread(data, 1, (size_t)size, file);
  data[got] = '\0';
  fclose(file);
  return data;
}

static void write_text_file(const char *path, const char *text) {
  mkdir_parents(path);
  FILE *file = fopen(path, "wb");
  if (!file) die("create", path);
  size_t len = strlen(text);
  if (len > 0 && fwrite(text, 1, len, file) != len) die("write", path);
  if (fclose(file) != 0) die("close", path);
}

static void write_phase(const char *rollback_dir, const char *phase) {
  char path[MAX_PATH], tmp[MAX_PATH];
  join_path(path, sizeof path, rollback_dir, PHASE_FILE);
  snprintf(tmp, sizeof tmp, "%s.tmp", path);
  write_text_file(tmp, phase);
  if (rename(tmp, path) != 0) die("rename", path);
}

static void write_members_file(const char *path, char **members, int count) {
  mkdir_parents(path);
  FILE *file = fopen(path, "wb");
  if (!file) die("create", path);
  for (int index = 0; index < count; index++) {
    if (fprintf(file, "%s\n", members[index]) < 0) { fclose(file); die("write", path); }
  }
  if (fclose(file) != 0) die("close", path);
}

static int load_members_file(const char *path, char **list, int *count) {
  FILE *file = fopen(path, "rb");
  if (!file) return 0;
  char line[MAX_PATH];
  while (fgets(line, sizeof line, file)) {
    size_t len = strlen(line);
    while (len > 0 && (line[len - 1] == '\n' || line[len - 1] == '\r')) line[--len] = '\0';
    if (len == 0) continue;
    if (!valid_member(line)) { fclose(file); return -1; }
    add_member(list, count, line);
  }
  fclose(file);
  return 0;
}

static void cleanup_transaction(const char *prefix) {
  char path[MAX_PATH];
  join_path(path, sizeof path, prefix, ROLLBACK);
  remove_tree(path);
  join_path(path, sizeof path, prefix, STAGE);
  remove_tree(path);
}

static void restore_manifest(const char *prefix, const char *rollback_dir) {
  char source[MAX_PATH], target[MAX_PATH];
  join_path(source, sizeof source, rollback_dir, "installed.manifest");
  if (!join_exists(source)) return;
  join_path(target, sizeof target, prefix, MANIFEST);
  mkdir_parents(target);
  if (join_exists(target)) unlink(target);
  if (rename(source, target) != 0) die("rename", target);
}

static void restore_old_members(const char *prefix, const char *rollback_dir) {
  for (int index = 0; index < nold; index++) {
    char source[MAX_PATH], target[MAX_PATH];
    snprintf(source, sizeof source, "%s/tree/%s", rollback_dir, old_members[index]);
    if (!join_exists(source)) continue;
    join_path(target, sizeof target, prefix, old_members[index]);
    struct stat st;
    if (lstat(target, &st) == 0) {
      if (S_ISDIR(st.st_mode)) die("cannot restore over directory", target);
      unlink(target);
    }
    mkdir_parents(target);
    if (rename(source, target) != 0) die("rename", target);
  }
}

static void remove_new_members(const char *prefix) {
  for (int index = 0; index < nnew; index++) {
    char path[MAX_PATH];
    join_path(path, sizeof path, prefix, new_members[index]);
    struct stat st;
    if (lstat(path, &st) == 0 && !S_ISDIR(st.st_mode)) unlink(path);
  }
}

/* Recover an interrupted install/upgrade/uninstall transaction using the
 * journal under ROLLBACK. Returns 0 when the prefix is consistent. */
static int recover_prefix(const char *prefix) {
  char rollback[MAX_PATH], stage[MAX_PATH], manifest[MAX_PATH];
  join_path(rollback, sizeof rollback, prefix, ROLLBACK);
  join_path(stage, sizeof stage, prefix, STAGE);
  if (!join_exists(rollback)) {
    if (join_exists(stage)) remove_tree(stage);
    return 0;
  }
  char phase_path[MAX_PATH];
  snprintf(phase_path, sizeof phase_path, "%s/%s", rollback, PHASE_FILE);
  char *phase = read_text_or_empty(phase_path);
  size_t plen = strlen(phase);
  while (plen > 0 && (phase[plen - 1] == '\n' || phase[plen - 1] == '\r')) phase[--plen] = '\0';
  if (phase[0] == '\0') {
    /* Crash before any managed file was moved. */
    free(phase);
    cleanup_transaction(prefix);
    return 0;
  }
  nold = 0;
  nnew = 0;
  char old_path[MAX_PATH], new_path[MAX_PATH];
  snprintf(old_path, sizeof old_path, "%s/old.manifest", rollback);
  snprintf(new_path, sizeof new_path, "%s/new.manifest", rollback);
  if (load_members_file(old_path, old_members, &nold) != 0
      || load_members_file(new_path, new_members, &nnew) != 0) {
    fprintf(stderr, "luamake-native-install: unsafe rollback journal\n");
    free(phase);
    return 1;
  }
  join_path(manifest, sizeof manifest, prefix, MANIFEST);
  char *old_text = read_text_or_empty(old_path);
  char *new_text = read_text_or_empty(new_path);
  char *current = join_exists(manifest) ? read_text_or_empty(manifest) : NULL;
  int committed = 0;
  if (strcmp(phase, "committed") == 0) committed = 1;
  else if (strcmp(phase, "placing_new") == 0 && current && strcmp(current, new_text) == 0) committed = 1;
  else if (strcmp(phase, "uninstall_committed") == 0) {
    if (current && strcmp(current, old_text) == 0) unlink(manifest);
    prune_dirs(prefix, old_members, nold);
    prune_manifest_dirs(prefix);
    free(old_text); free(new_text); free(current); free(phase);
    free_members(new_members, &nnew);
    free_members(old_members, &nold);
    cleanup_transaction(prefix);
    return 0;
  } else if (strcmp(phase, "placing_new") == 0) {
    remove_new_members(prefix);
    restore_old_members(prefix, rollback);
    restore_manifest(prefix, rollback);
  } else if (strcmp(phase, "moving_old") == 0 || strcmp(phase, "uninstall_moving") == 0) {
    restore_old_members(prefix, rollback);
    restore_manifest(prefix, rollback);
  } else {
    fprintf(stderr, "luamake-native-install: unknown rollback phase: %s\n", phase);
    free(old_text); free(new_text); free(current); free(phase);
    return 1;
  }
  if (committed) {
    prune_dirs(prefix, old_members, nold);
  }
  free(old_text); free(new_text); free(current); free(phase);
  free_members(new_members, &nnew);
  free_members(old_members, &nold);
  cleanup_transaction(prefix);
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
static void prune_manifest_dirs(const char *prefix) {
  char path[MAX_PATH];
  join_path(path, sizeof path, prefix, MANIFEST);
  char *slash = strrchr(path, '/');
  while (slash && strlen(path) > strlen(prefix)) {
    *slash = '\0';
    if (rmdir(path) != 0) break;
    slash = strrchr(path, '/');
  }
}


static long read_pid_file(const char *path) {
  FILE *file = fopen(path, "r");
  if (!file) return -1;
  long pid = -1;
  if (fscanf(file, "%ld", &pid) != 1) pid = -1;
  fclose(file);
  return pid;
}

static void lock_sleep_ms(int ms) {
  struct timespec ts;
  ts.tv_sec = ms / 1000;
  ts.tv_nsec = (long)(ms % 1000) * 1000000L;
  while (nanosleep(&ts, &ts) != 0 && errno == EINTR) {}
}

/* Serialize operations on one prefix. The lock directory is created
 * atomically with mkdir; a dead owner's pid makes it reclaimable. */
static int acquire_prefix_lock(const char *prefix) {
  char lockdir[MAX_PATH], pidpath[MAX_PATH];
  join_path(lockdir, sizeof lockdir, prefix, LOCK);
  mkdir_all(prefix);
  int missing_pid = 0;
  for (int attempt = 0; attempt < 600; attempt++) {
    if (mkdir(lockdir, 0755) == 0) {
      join_path(pidpath, sizeof pidpath, lockdir, "pid");
      char text[64];
      snprintf(text, sizeof text, "%ld\n", (long)getpid());
      write_text_file(pidpath, text);
      return 0;
    }
    if (errno != EEXIST) {
      fprintf(stderr, "luamake-native-install: cannot create lock %s: %s\n",
              lockdir, strerror(errno));
      return -1;
    }
    join_path(pidpath, sizeof pidpath, lockdir, "pid");
    long holder = read_pid_file(pidpath);
    int stale = 0;
    if (holder > 1) {
      if (kill((pid_t)holder, 0) != 0 && errno == ESRCH) stale = 1;
      missing_pid = 0;
    } else {
      missing_pid++;
      if (missing_pid >= 20) stale = 1;
    }
    if (stale) {
      unlink(pidpath);
      rmdir(lockdir);
      continue;
    }
    lock_sleep_ms(50);
  }
  fprintf(stderr, "luamake-native-install: timed out waiting for prefix lock %s\n", lockdir);
  return -1;
}

static void release_prefix_lock(const char *prefix) {
  char lockdir[MAX_PATH], pidpath[MAX_PATH];
  join_path(lockdir, sizeof lockdir, prefix, LOCK);
  join_path(pidpath, sizeof pidpath, lockdir, "pid");
  unlink(pidpath);
  rmdir(lockdir);
}

static int install_tree(const char *tree, const char *prefix) {
  struct stat st;
  if (stat(tree, &st) != 0 || !S_ISDIR(st.st_mode)) {
    fprintf(stderr, "luamake-native-install: not a directory: %s\n", tree);
    return 2;
  }
  mkdir_all(prefix);
  if (recover_prefix(prefix) != 0) {
    fprintf(stderr, "luamake-native-install: cannot recover interrupted transaction\n");
    return 1;
  }
  nnew = 0;
  nold = 0;
  collect(tree, "", new_members, &nnew);
  if (load_manifest(prefix) != 0) {
    fprintf(stderr, "luamake-native-install: cannot read the installed manifest under %s\n", prefix);
    free_members(new_members, &nnew);
    return 1;
  }
  char stage[MAX_PATH], rollback_dir[MAX_PATH], manifest_path[MAX_PATH];
  join_path(stage, sizeof stage, prefix, STAGE);
  join_path(rollback_dir, sizeof rollback_dir, prefix, ROLLBACK);
  join_path(manifest_path, sizeof manifest_path, prefix, MANIFEST);
  remove_tree(stage);
  remove_tree(rollback_dir);
  mkdir_all(stage);
  if (copy_tree(tree, stage, "") != 0) {
    remove_tree(stage);
    free_members(new_members, &nnew);
    free_members(old_members, &nold);
    fprintf(stderr, "luamake-native-install: cannot stage %s\n", tree);
    return 1;
  }
  mkdir_all(rollback_dir);
  if (join_exists(manifest_path)) {
    char saved[MAX_PATH];
    join_path(saved, sizeof saved, rollback_dir, "installed.manifest");
    copy_file(manifest_path, saved, 0);
    char old_manifest[MAX_PATH];
    join_path(old_manifest, sizeof old_manifest, rollback_dir, "old.manifest");
    copy_file(manifest_path, old_manifest, 0);
  } else {
    char old_manifest[MAX_PATH];
    join_path(old_manifest, sizeof old_manifest, rollback_dir, "old.manifest");
    write_text_file(old_manifest, "");
  }
  {
    char new_manifest[MAX_PATH];
    join_path(new_manifest, sizeof new_manifest, rollback_dir, "new.manifest");
    write_members_file(new_manifest, new_members, nnew);
  }
  write_phase(rollback_dir, "moving_old\n");
  if (join_exists(manifest_path)) {
    char saved[MAX_PATH];
    join_path(saved, sizeof saved, rollback_dir, "installed.manifest");
    if (rename(manifest_path, saved) != 0) {
      fprintf(stderr, "luamake-native-install: cannot move manifest aside: %s\n", strerror(errno));
      recover_prefix(prefix);
      return 1;
    }
  }
  /* Move the old installation aside. A member the user already deleted is
   * skipped; a rename failure restores what was moved. */
  for (int index = 0; index < nold; index++) {
    char path[MAX_PATH], target[MAX_PATH];
    join_path(path, sizeof path, prefix, old_members[index]);
    if (!join_exists(path)) continue;
    snprintf(target, sizeof target, "%s/tree/%s", rollback_dir, old_members[index]);
    mkdir_parents(target);
    if (rename(path, target) != 0) {
      fprintf(stderr, "luamake-native-install: cannot move %s aside: %s\n",
              path, strerror(errno));
      recover_prefix(prefix);
      return 1;
    }
  }
  write_phase(rollback_dir, "placing_new\n");
  /* Put the new files in place. */
  for (int index = 0; index < nnew; index++) {
    char source[MAX_PATH], target[MAX_PATH];
    join_path(source, sizeof source, stage, new_members[index]);
    join_path(target, sizeof target, prefix, new_members[index]);
    mkdir_parents(target);
    if (rename(source, target) != 0) {
      fprintf(stderr, "luamake-native-install: cannot install %s: %s\n",
              target, strerror(errno));
      recover_prefix(prefix);
      return 1;
    }
  }
  if (write_manifest(prefix) != 0) {
    fprintf(stderr, "luamake-native-install: cannot write the manifest under %s\n", prefix);
    recover_prefix(prefix);
    return 1;
  }
  write_phase(rollback_dir, "committed\n");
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
static int uninstall_prefix(const char *prefix) {
  char path[MAX_PATH];
  join_path(path, sizeof path, prefix, MANIFEST);
  if (!join_exists(path)) {
    fprintf(stderr, "luamake-native-install: no installation under %s\n", prefix);
    return 1;
  }
  if (recover_prefix(prefix) != 0) {
    fprintf(stderr, "luamake-native-install: cannot recover interrupted transaction\n");
    return 1;
  }
  if (!join_exists(path)) {
    fprintf(stderr, "luamake-native-install: no installation under %s\n", prefix);
    return 1;
  }
  nold = 0;
  if (load_manifest(prefix) != 0) {
    fprintf(stderr, "luamake-native-install: unsafe or unreadable manifest under %s\n", prefix);
    return 1;
  }
  char rollback_dir[MAX_PATH], stage[MAX_PATH];
  join_path(rollback_dir, sizeof rollback_dir, prefix, ROLLBACK);
  join_path(stage, sizeof stage, prefix, STAGE);
  remove_tree(rollback_dir);
  remove_tree(stage);
  mkdir_all(rollback_dir);
  {
    char old_manifest[MAX_PATH], new_manifest[MAX_PATH];
    join_path(old_manifest, sizeof old_manifest, rollback_dir, "old.manifest");
    copy_file(path, old_manifest, 0);
    join_path(new_manifest, sizeof new_manifest, rollback_dir, "new.manifest");
    write_text_file(new_manifest, "");
  }
  write_phase(rollback_dir, "uninstall_moving\n");
  {
    char saved[MAX_PATH];
    join_path(saved, sizeof saved, rollback_dir, "installed.manifest");
    if (rename(path, saved) != 0) {
      fprintf(stderr, "luamake-native-install: cannot move manifest aside: %s\n", strerror(errno));
      recover_prefix(prefix);
      return 1;
    }
  }
  int removed = 0;
  for (int index = 0; index < nold; index++) {
    char source[MAX_PATH], target[MAX_PATH];
    join_path(source, sizeof source, prefix, old_members[index]);
    if (!join_exists(source)) continue;
    snprintf(target, sizeof target, "%s/tree/%s", rollback_dir, old_members[index]);
    mkdir_parents(target);
    if (rename(source, target) != 0) {
      fprintf(stderr, "luamake-native-install: cannot move %s aside: %s\n",
              source, strerror(errno));
      recover_prefix(prefix);
      return 1;
    }
    removed++;
  }
  write_phase(rollback_dir, "uninstall_committed\n");
  remove_tree(rollback_dir);
  remove_tree(stage);
  prune_dirs(prefix, old_members, nold);
  prune_manifest_dirs(prefix);
  free_members(old_members, &nold);
  printf("removed %d files from %s\n", removed, prefix);
  return 0;
}
int main(int argc, char **argv) {
  const char *prefix = NULL;
  int rc = 2;
  if (argc == 4 && strcmp(argv[1], "install") == 0) {
    prefix = argv[3];
    if (acquire_prefix_lock(prefix) != 0) return 1;
    rc = install_tree(argv[2], prefix);
  } else if (argc == 3 && strcmp(argv[1], "uninstall") == 0) {
    prefix = argv[2];
    if (acquire_prefix_lock(prefix) != 0) return 1;
    rc = uninstall_prefix(prefix);
  } else if (argc == 3 && strcmp(argv[1], "recover") == 0) {
    prefix = argv[2];
    if (acquire_prefix_lock(prefix) != 0) return 1;
    if (recover_prefix(prefix) != 0) rc = 1;
    else { printf("recovered %s\n", prefix); rc = 0; }
  } else {
    fprintf(stderr, "usage: %s install TREE PREFIX | uninstall PREFIX | recover PREFIX\n", argv[0]);
    return 2;
  }
  if (prefix) release_prefix_lock(prefix);
  return rc;
}
