# Checkpoints

`termlib-gen1-baseline.tar.gz` is the recoverable snapshot of the project
**before** the second-generation changes (60 files, source only: no build
outputs, no caches).

- sha256: `54bf03594c4f7690f5a9f4c37ff1f8d1c6059653f81c33b0fd7e316b19a1fa35`

Restore into an empty directory:

```sh
mkdir -p /path/to/restore
tar -xzf checkpoints/termlib-gen1-baseline.tar.gz -C /path/to/restore
```

Or compare against the current tree:

```sh
tar -xzf checkpoints/termlib-gen1-baseline.tar.gz -C /tmp/termlib-gen1
diff -r /tmp/termlib-gen1 . --exclude=build --exclude=.git --exclude=.luamake
```

The second generation itself is tracked by the local git repository in this
directory (no remote is configured or touched).
