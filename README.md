# FormerHorse.jl

**The zero-dependency, stdlib-only Julia glue library — built so you never have to reach for Python for subprocesses, Unix sockets, atomic filesystem operations, strict JSON, HTTP, CLI parsing, or structured logging.**

Built at [Orcein Labs](https://github.com/Orcein-Labs) to replace the last 4,157 lines of Python test & host glue in [Palette.jl](https://github.com/Orcein-Labs/Palette) (`6.5% -> 0.0%` Python).

## Why FormerHorse?

- **Zero external dependencies:** Uses only Julia's standard library (`Dates`, `Downloads`, `Printf`, `SHA`, `Sockets`, `UUIDs`, `Unicode`). Builds and tests 100% offline on Julia `1.10+`.
- **Fail-closed, typed outcomes:** No bare tuples or silent fallbacks. Subprocesses return `ProcResult` (`:exited`, `:timed_out`, `:spawn_failed`), HTTP returns `HttpResult`, CLI parsing throws `CliHelp`/`CliError` instead of calling `exit()`.
- **Battle-tested:** `863 / 863` unit tests passing, plus verified 1-for-1 parity replacing Palette's real-host security test suites.

## Submodules

| Module | Purpose |
|---|---|
| `FormerHorse.Proc` | Deadlock-free `run_capture` (concurrent stdout/stderr readers, SIGTERM -> SIGKILL timeout escalation), long-lived `spawn` / `ProcHandle`, `sigkill_proc` (direct SIGKILL without closing stdin), clean env overrides |
| `FormerHorse.Sock` | Unix domain socket client (`unix_connect`, `send_line`, `read_line` with non-destructive `SockTimeoutError`, `request_line`) |
| `FormerHorse.Fs` | `walk_files` (explicit symlink policy & cycle detection), `glob_match` / `glob_files`, `atomic_write` (temp + fsync + rename), rollback-safe `copy_tree` / `move_tree`, idempotent NFKC `path_key` |
| `FormerHorse.Json` | Strict RFC-8259 parser & writer (rejects duplicate keys, depth-capped at 100, exact big integers) |
| `FormerHorse.Http` | Typed HTTP client (`http`/`https` only) returning `HttpResult` |
| `FormerHorse.Cli` | Declarative flag/subcommand parser throwing `CliHelp` / `CliError` |
| `FormerHorse.Text` | Single-pass template `render` (substituted values are never re-expanded) |
| `FormerHorse.Log` | Explicit-logger structured logging with zero global state |

## Quick Start

```julia
using Pkg
Pkg.add(url="https://github.com/Orcein-Labs/FormerHorse.jl")
```

```julia
using FormerHorse.Proc
using FormerHorse.Fs
using FormerHorse.Json

res = Proc.run_capture(`echo '{"ok": true}'`; timeout_s=5.0)
Proc.check(res)
data = Json.parse(res.stdout)

Fs.atomic_write("status.json", Json.stringify(data))
```

## Running Tests

```bash
julia --project=. -e 'using Pkg; Pkg.test()'
```

## Honest Boundaries

- Designed for **glue-sized payloads** (CLI output, JSON-RPC lines, config files). If you are reading untrusted network streams at multi-gigabyte scale, add explicit byte caps at the transport boundary.
- `Proc.run_capture` timeout escalation targets the direct child PID (not process groups) unless the caller creates a session/group.

## License

Apache License 2.0 — see [LICENSE](LICENSE).
