# Shared process engine

`shared/process.lua` is the pure-Lua process/job engine used by luamake's
parallel scheduler and by TermLib Studio's asynchronous builds. It launches
commands through `sh`, redirects output to files and polls them, so the Lua
side never blocks on a child.

## Lifecycle

```
process.spawn(command, opts)  -> job
job:poll()                    -> "running" | "exited", code
job:read_output()             -> drains new stdout/stderr bytes
job:cancel() / job:kill()      -> TERM / KILL
job:wait{timeout_ms=,interval=}-> code | nil, "timeout"
job:collect()                 -> { code, error, stdout, stderr, cancelled }
job:cleanup()                 -> removes the temporary directory
```

`opts`: `cwd`, `env` (table), `timeout_ms`, `max_output_bytes` (default 4 MiB,
shared between stdout and stderr).

`process.manager{max_jobs=N}` bounds concurrency and keeps stats
(`started`, `completed`, `failed`, `cancelled`, `polls`).

## The wrapper and why it writes its own pid

Each job runs:

```
setsid sh -c 'echo $$ > pid; (CMD); echo $? > status.tmp; mv status.tmp status'
    > stdout 2> stderr < /dev/null &
```

One private temporary base directory is created per Lua process with
`mktemp -d` (0700). All jobs of that process keep their unique `j<N>.pid`,
`.status`, `.stdout` and `.stderr` files inside it; `Job:cleanup()` removes
each job's files with `os.remove` (no shell) and the base directory is removed
when the last active job cleans up. `Manager:poll` also cleans up completed
jobs automatically. This replaces a `mktemp` + `rm -rf` shell pair per spawned
process. A job object that is never cleaned up keeps the base directory until
the process exits (same bounded per-process lifetime, no per-job leak).

- The pid file is written by the wrapper itself. The launching shell's `$!`
  is not necessarily the session leader: `setsid(1)` forks when it is already
  a process-group leader, and relying on `$!` made group cancellation racy.
- The status is published with `mv` (atomic rename). `process.parse_status`
  accepts only a complete integer: an empty or partial read is never
  mistaken for an exit code. This closed an intermittent failure that had
  survived several generations.
- `setsid` gives the wrapper a new session and process group; when it is not
  available the job runs in the caller's group and cancellation falls back
  to signalling the bare pid.

## Cancellation and pid reuse

`/proc/<pid>/stat` is parsed after the last `)` (the `comm` field may contain
spaces and parentheses). It provides:

- **identity** = pid + kernel start time (+ state), compared before every
  signal so a recycled pid is never killed;
- **pgrp**, so `kill -SIGNAL -pid` targets the whole group only when the job
  really is its leader.

`cancel()` sends `TERM`; `poll()` escalates to `KILL` after ten polls and
synthesizes `-15` after thirty if the OS never reports a status. Descendants
that deliberately leave the process group are outside this guarantee.

## Output bounds

`read_output` drains each stream from its last offset and keeps at most
`max_output_bytes` in total. Once the limit is hit, the rest is discarded but
the file offsets still advance, and a single `[output truncated]` marker is
appended. This keeps a runaway compiler from exhausting memory.

## Limits (honest list)

- No signal handlers can be installed from pure Lua: a Ctrl-C in the parent
  is handled by the host process, not by the engine.
- The status file is checked before `/proc`; identity is loaded lazily while
  running, and `_signal` re-reads `/proc` before signalling.
- Scheduler polling backs off from 5 ms to 50 ms while no job finishes, so a
  long compile does not spawn a `sleep` shell 50 times a second.
- Timeouts are measured in poll intervals (`sleep`), because Lua has no
  monotonic clock; they are approximate.
- Without `/proc`, pid-reuse protection and group detection degrade to
  bare-pid signalling.
- Windows is not supported (POSIX shell assumed).
