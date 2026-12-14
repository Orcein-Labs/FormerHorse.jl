using FormerHorse.Proc
using Test

const SH = Sys.which("sh")
const SLEEP = Sys.which("sleep")

shcmd(script::AbstractString) = Cmd([SH, "-c", script])

function pid_dead(pid::Integer)
    Sys.islinux() || return true  # /proc check is Linux-only; skip elsewhere
    return !isdir("/proc/$(pid)")
end

@testset "Proc" begin
    @test SH !== nothing
    @test SLEEP !== nothing

    @testset "run_capture basics" begin
        r = Proc.run_capture(`echo hello`)
        @test r.outcome === :exited
        @test r.exitcode === 0
        @test r.stdout == "hello\n"
        @test r.stderr == ""
        @test r.error == ""
        @test r.elapsed >= 0
        @test Proc.succeeded(r)
        @test Proc.check(r) === r
    end

    @testset "nonzero exit and stderr" begin
        r = Proc.run_capture(shcmd("echo out-text; echo some-error-text >&2; exit 3"))
        @test r.outcome === :exited
        @test r.exitcode === 3
        @test r.stdout == "out-text\n"
        @test occursin("some-error-text", r.stderr)
        @test !Proc.succeeded(r)
        err = try
            Proc.check(r)
            nothing
        catch e
            e
        end
        @test err isa ErrorException
        @test occursin("3", err.msg)
        @test occursin("some-error-text", err.msg)
    end

    @testset "signal death maps to 128+signal" begin
        r = Proc.run_capture(shcmd(raw"kill -TERM $$"))
        @test r.outcome === :exited
        @test r.exitcode === 128 + 15
        @test !Proc.succeeded(r)
    end

    @testset "spawn failure is an outcome, not an exception" begin
        r = Proc.run_capture(Cmd(["/nonexistent/binary-xyz"]))
        @test r.outcome === :spawn_failed
        @test r.exitcode === nothing
        @test !isempty(r.error)
        @test r.stdout == ""
        @test r.stderr == ""
        @test !Proc.succeeded(r)
        @test_throws ErrorException Proc.check(r)

        r2 = Proc.run_capture(Cmd(["/tmp"]))  # a directory is not executable
        @test r2.outcome === :spawn_failed
        @test !isempty(r2.error)
    end

    @testset "timeout kills the process" begin
        pidfile = joinpath(mktempdir(), "pid")
        r = Proc.run_capture(shcmd("echo \$\$ > $(pidfile); exec $(SLEEP) 30");
                             timeout_s=0.5)
        @test r.outcome === :timed_out
        @test r.exitcode === nothing
        @test r.elapsed >= 0.5
        @test r.elapsed < 20
        @test !Proc.succeeded(r)
        pid = parse(Int, strip(read(pidfile, String)))
        @test pid_dead(pid)
        err = try
            Proc.check(r)
            nothing
        catch e
            e
        end
        @test err isa ErrorException
        @test occursin("timed out", err.msg)
    end

    @testset "SIGTERM-ignoring process escalates to SIGKILL" begin
        pidfile = joinpath(mktempdir(), "pid")
        # SIG_IGN survives exec, so the sleep ignores SIGTERM and only
        # SIGKILL can stop it.
        r = Proc.run_capture(
            shcmd("trap '' TERM; echo \$\$ > $(pidfile); exec $(SLEEP) 30");
            timeout_s=0.5)
        @test r.outcome === :timed_out
        @test r.elapsed >= 1.0  # timeout + SIGTERM grace before SIGKILL
        @test r.elapsed < 20
        pid = parse(Int, strip(read(pidfile, String)))
        @test pid_dead(pid)
    end

    @testset "stdin feeding" begin
        r = Proc.run_capture(`cat`; stdin_data="abc\ndef\n")
        @test r.stdout == "abc\ndef\n"
        @test Proc.succeeded(r)

        r = Proc.run_capture(shcmd(raw"read x; echo got:$x"); stdin_data="hi\n")
        @test r.stdout == "got:hi\n"

        # No stdin_data: stdin is closed, cat sees EOF and exits at once.
        r = Proc.run_capture(`cat`; timeout_s=15)
        @test r.stdout == ""
        @test Proc.succeeded(r)

        r = Proc.run_capture(`cat`; stdin_data="")
        @test r.stdout == ""
        @test Proc.succeeded(r)
    end

    @testset "env merge, replace, delete, validation" begin
        withenv("FH_PARENT" => "parentval") do
            r = Proc.run_capture(shcmd(raw"echo $FH_PARENT/$FH_NEW");
                                 env=Dict("FH_NEW" => "newval"))
            @test strip(r.stdout) == "parentval/newval"

            r = Proc.run_capture(shcmd(raw"echo $FH_PARENT/$FH_VEC");
                                 env=["FH_VEC" => "vecval"])
            @test strip(r.stdout) == "parentval/vecval"

            r = Proc.run_capture(shcmd(raw"echo ${FH_PARENT:-gone}/$FH_NEW");
                                 env=Dict("FH_NEW" => "newval"),
                                 replace_env=true)
            @test strip(r.stdout) == "gone/newval"

            r = Proc.run_capture(shcmd(raw"echo ${FH_PARENT:-gone}");
                                 env=["FH_PARENT" => nothing])
            @test strip(r.stdout) == "gone"

            # replace_env with no overrides: empty environment.
            r = Proc.run_capture(shcmd(raw"echo ${FH_PARENT:-gone}");
                                 replace_env=true)
            @test strip(r.stdout) == "gone"
        end

        @test_throws ArgumentError Proc.run_capture(`true`; env=Dict("" => "x"))
        @test_throws ArgumentError Proc.run_capture(`true`; env=Dict("A" => 1))
        @test_throws ArgumentError Proc.run_capture(`true`; env="nope")
    end

    @testset "timeout validation" begin
        @test_throws ArgumentError Proc.run_capture(`true`; timeout_s=0)
        @test_throws ArgumentError Proc.run_capture(`true`; timeout_s=-1)
        @test_throws ArgumentError Proc.run_capture(`true`; timeout_s=NaN)
    end

    @testset "streaming callback" begin
        lines = String[]
        r = Proc.run_capture(shcmd("echo one; echo two; echo three");
                             on_stdout_line=l -> push!(lines, l))
        @test lines == ["one", "two", "three"]
        @test r.stdout == "one\ntwo\nthree\n"

        # Lines arrive as they are produced, not at process exit.
        times = Float64[]
        t0 = time()
        r = Proc.run_capture(shcmd("echo first; $(SLEEP) 3; echo second");
                             on_stdout_line=l -> push!(times, time() - t0))
        @test length(times) == 2
        # A batch-at-exit implementation would show a ~0 gap here.
        @test times[2] - times[1] >= 1.5
        @test r.elapsed >= 3.0

        # A final line without a trailing newline is still delivered.
        lines = String[]
        r = Proc.run_capture(shcmd("printf abc");
                             on_stdout_line=l -> push!(lines, l))
        @test r.stdout == "abc"
        @test lines == ["abc"]
    end

    @testset "callback failure kills process and propagates" begin
        t0 = time()
        err = try
            Proc.run_capture(shcmd("echo boom; $(SLEEP) 30");
                             on_stdout_line=l -> error("cb fail"),
                             timeout_s=20)
            nothing
        catch e
            e
        end
        @test err isa ErrorException
        @test occursin("cb fail", err.msg)
        @test time() - t0 < 20
    end

    @testset "large interleaved output does not deadlock" begin
        script = raw"i=0; while [ $i -lt 20000 ]; do echo out$i; echo err$i >&2; i=$((i+1)); done"
        r = Proc.run_capture(shcmd(script); timeout_s=30)
        @test Proc.succeeded(r)
        @test occursin("out0\n", r.stdout)
        @test occursin("out19999\n", r.stdout)
        @test occursin("err19999\n", r.stderr)
        @test sizeof(r.stdout) > 100_000
        @test sizeof(r.stderr) > 100_000
    end

    @testset "interactive spawn: round-trip, timeout, EOF" begin
        helper = joinpath(mktempdir(), "helper.jl")
        write(helper, """
            println(stderr, "helper-stderr-ready")
            flush(stderr)
            println("ready")
            flush(stdout)
            for line in eachline(stdin)
                if line == "quit"
                    println("bye")
                    flush(stdout)
                    exit(0)
                elseif line == "die"
                    exit(7)
                else
                    println("echo:", line)
                    flush(stdout)
                end
            end
            """)
        julia = Base.julia_cmd()
        helper_cmd = Cmd([julia.exec..., "--startup-file=no", helper])

        h = Proc.spawn(helper_cmd)
        @test Proc.pid(h) > 0
        @test Proc.is_running(h)
        @test Proc.poll(h) === nothing
        @test Proc.read_line(h; timeout_s=30) == "ready"

        Proc.write_line(h, "hello")
        @test Proc.read_line(h; timeout_s=15) == "echo:hello"

        @test timedwait(() -> occursin("helper-stderr-ready", Proc.stderr_text(h)),
                        15.0; pollint=0.01) === :ok

        # Timeout throws (distinct from EOF) and the handle survives it.
        @test_throws Proc.ProcTimeoutError Proc.read_line(h; timeout_s=0.3)
        Proc.write_line(h, "again")
        @test Proc.read_line(h; timeout_s=15) == "echo:again"

        Proc.write_line(h, "quit")
        @test Proc.read_line(h; timeout_s=15) == "bye"
        r = Proc.wait_exit(h; timeout_s=15)
        @test r.outcome === :exited
        @test r.exitcode === 0
        @test occursin("echo:hello", r.stdout)
        @test occursin("helper-stderr-ready", r.stderr)
        @test Proc.poll(h) === 0
        @test Proc.pid(h) > 0
        @test !Proc.is_running(h)
        @test Proc.read_line(h; timeout_s=15) === nothing
        @test Proc.read_line(h) === nothing
        @test_throws ErrorException Proc.write_line(h, "x")
        # Cached result.
        @test Proc.wait_exit(h) === r

        # EOF on stdin ends the helper cleanly.
        h2 = Proc.spawn(helper_cmd)
        @test Proc.read_line(h2; timeout_s=30) == "ready"
        Proc.write_line(h2, "hi")
        @test Proc.read_line(h2; timeout_s=15) == "echo:hi"
        Proc.close_stdin(h2)
        Proc.close_stdin(h2)  # idempotent
        @test_throws ErrorException Proc.write_line(h2, "x")
        r2 = Proc.wait_exit(h2; timeout_s=20)
        @test r2.outcome === :exited
        @test r2.exitcode === 0
        @test Proc.read_line(h2; timeout_s=15) === nothing

        # Nonzero exit through the interactive path.
        h3 = Proc.spawn(helper_cmd)
        @test Proc.read_line(h3; timeout_s=30) == "ready"
        Proc.write_line(h3, "die")
        r3 = Proc.wait_exit(h3; timeout_s=20)
        @test r3.outcome === :exited
        @test r3.exitcode === 7
    end

    @testset "wait_exit timeout and kill_proc" begin
        h = Proc.spawn(Cmd([SLEEP, "30"]))
        p = Proc.pid(h)
        r = Proc.wait_exit(h; timeout_s=0.3)
        @test r.outcome === :timed_out
        @test r.exitcode === nothing
        @test r.elapsed >= 0.3
        @test r.elapsed < 20
        @test !Proc.is_running(h)
        @test pid_dead(p)
        @test Proc.wait_exit(h).outcome === :timed_out

        h = Proc.spawn(Cmd([SLEEP, "30"]))
        Proc.kill_proc(h)
        @test Proc.poll(h) === 128 + 15
        r = Proc.wait_exit(h; timeout_s=15)
        @test r.outcome === :exited
        @test r.exitcode === 128 + 15
        Proc.kill_proc(h)  # idempotent on a dead process
    end

    @testset "spawn failure throws" begin
        @test_throws ErrorException Proc.spawn(Cmd(["/nonexistent/binary-xyz"]))
    end

    @testset "read_line timeout validation" begin
        h = Proc.spawn(Cmd([SLEEP, "30"]))
        @test_throws ArgumentError Proc.read_line(h; timeout_s=0)
        @test_throws ArgumentError Proc.wait_exit(h; timeout_s=-2)
        Proc.kill_proc(h)
    end
end
