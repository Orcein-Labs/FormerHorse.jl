const Log = FormerHorse.Log

@testset "Log" begin
    @testset "level filtering" begin
        buf = IOBuffer()
        l = Log.Logger(buf; level=:info)
        @test Log.log_debug(l, "hidden") == false
        @test Log.log_info(l, "shown") == true
        @test Log.log_warn(l, "careful") == true
        @test Log.log_error(l, "broken") == true
        out = String(take!(buf))
        @test !occursin("hidden", out)
        @test occursin("[INFO] shown", out)
        @test occursin("[WARN] careful", out)
        @test occursin("[ERROR] broken", out)
    end

    @testset "each level admits itself and above" begin
        for (level, visible) in ((:debug, ["d", "i", "w", "e"]),
                                 (:info, ["i", "w", "e"]),
                                 (:warn, ["w", "e"]),
                                 (:error, ["e"]))
            buf = IOBuffer()
            l = Log.Logger(buf; level=level, timestamps=false)
            Log.log_debug(l, "d")
            Log.log_info(l, "i")
            Log.log_warn(l, "w")
            Log.log_error(l, "e")
            lines = split(chomp(String(take!(buf))), "\n")
            got = [split(line)[end] for line in lines]
            @test got == visible
        end
    end

    @testset "format shape with timestamps" begin
        buf = IOBuffer()
        l = Log.Logger(buf)
        Log.log_info(l, "hello world")
        out = String(take!(buf))
        @test occursin(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2} \[INFO\] hello world\n$", out)
    end

    @testset "format shape without timestamps" begin
        buf = IOBuffer()
        l = Log.Logger(buf; timestamps=false)
        Log.log_warn(l, "heads up")
        @test String(take!(buf)) == "[WARN] heads up\n"
    end

    @testset "defaults: stderr sink, :info, timestamps on" begin
        l = Log.Logger()
        @test l.sink === stderr
        @test l.min_level === :info
        @test l.timestamps == true
    end

    @testset "invalid level throws ArgumentError" begin
        @test_throws ArgumentError Log.Logger(IOBuffer(); level=:trace)
        @test_throws ArgumentError Log.Logger(IOBuffer(); level=:INFO)
        buf = IOBuffer()
        l = Log.Logger(buf)
        @test_throws ArgumentError Log.with_level(l, :nope)
    end

    @testset "non-string messages are stringified" begin
        buf = IOBuffer()
        l = Log.Logger(buf; timestamps=false)
        Log.log_info(l, 42)
        @test String(take!(buf)) == "[INFO] 42\n"
    end

    @testset "file sink writes and close flushes" begin
        mktempdir() do dir
            path = joinpath(dir, "app.log")
            l = Log.log_to_file(path)
            Log.log_info(l, "first")
            Log.log_error(l, "second")
            Log.close_logger(l)
            out = read(path, String)
            @test occursin(r"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2} \[INFO\] first", out)
            @test occursin("[ERROR] second", out)
            # Logging through a closed file logger fails loudly.
            @test_throws Exception Log.log_info(l, "after close")
        end
    end

    @testset "file sink appends by default, truncates on request" begin
        mktempdir() do dir
            path = joinpath(dir, "app.log")
            write(path, "preexisting\n")
            l = Log.log_to_file(path; timestamps=false)
            Log.log_info(l, "appended")
            Log.close_logger(l)
            @test read(path, String) == "preexisting\n[INFO] appended\n"

            l = Log.log_to_file(path; append=false, timestamps=false)
            Log.log_info(l, "fresh")
            Log.close_logger(l)
            @test read(path, String) == "[INFO] fresh\n"
        end
    end

    @testset "log_to_file failures are loud" begin
        @test_throws ArgumentError Log.log_to_file("")
        @test_throws Exception Log.log_to_file(joinpath(tempdir(), "fh-no-such-dir-xyz", "x.log"))
    end

    @testset "close_logger on stderr logger does not close stderr" begin
        l = Log.Logger()
        Log.close_logger(l)
        @test isopen(stderr)
    end

    @testset "with_level scopes without mutating the original" begin
        buf = IOBuffer()
        l = Log.Logger(buf; level=:info, timestamps=false)
        Log.log_debug(l, "before")
        result = Log.with_level(l, :debug) do l2
            @test l2.min_level === :debug
            Log.log_debug(l2, "inside")
            :done
        end
        @test result === :done
        @test l.min_level === :info
        Log.log_debug(l, "after")
        out = String(take!(buf))
        @test out == "[DEBUG] inside\n"

        l3 = Log.with_level(l, :error)
        @test l3.min_level === :error
        @test l3.sink === l.sink
        @test Log.log_warn(l3, "dropped") == false
    end
end
