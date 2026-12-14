using FormerHorse.Sock
using Sockets
using Test

function echo_conn(conn)
    try
        while true
            line = readline(conn; keep=true)
            isempty(line) && break
            s = chomp(line)
            if s == "ping"
                write(conn, "pong\n")
            elseif s == "ignore"
                # Deliberately silent: exercises client timeouts.
                continue
            elseif s == "partial"
                write(conn, "part")
                flush(conn)
                sleep(0.2)
                write(conn, "ial-done\n")
            elseif s == "bye"
                write(conn, "bye-ack\n")
                flush(conn)
                close(conn)
                return nothing
            else
                write(conn, "echo:" * s * "\n")
            end
            flush(conn)
        end
    catch
        # Client vanished mid-conversation; nothing useful to do.
    finally
        try close(conn) catch end
    end
    return nothing
end

function start_server(path::String, handler)
    server = Sockets.listen(path)
    @async begin
        try
            while true
                conn = Sockets.accept(server)
                @async handler(conn)
            end
        catch
            # Server closed during teardown.
        end
    end
    return server
end

function silent_conn(conn)
    try
        while true
            line = readline(conn; keep=true)
            isempty(line) && break
            # Swallow everything, reply to nothing.
        end
    catch
    finally
        try close(conn) catch end
    end
    return nothing
end

@testset "Sock" begin
    @testset "connect failures are loud" begin
        dir = mktempdir()
        @test_throws ErrorException Sock.unix_connect(joinpath(dir, "missing.sock"))
        @test_throws ArgumentError Sock.unix_connect("")
    end

    @testset "echo round-trip, timeout recovery, EOF" begin
        dir = mktempdir()
        path = joinpath(dir, "echo.sock")
        server = start_server(path, echo_conn)
        try
            c = Sock.unix_connect(path)
            @test isopen(c)

            @test Sock.request_line(c, "hello"; timeout_s=10) == "echo:hello"

            Sock.send_line(c, "ping")
            @test Sock.read_line(c; timeout_s=10) == "pong"

            # A line split across writes is reassembled.
            @test Sock.request_line(c, "partial"; timeout_s=10) == "partial-done"

            @test_throws ArgumentError Sock.read_line(c; timeout_s=0)
            @test_throws ArgumentError Sock.read_line(c; timeout_s=NaN)

            # Timeout throws, and the connection survives it.
            Sock.send_line(c, "ignore")
            @test_throws Sock.SockTimeoutError Sock.read_line(c; timeout_s=0.3)
            @test Sock.request_line(c, "ping"; timeout_s=10) == "pong"

            # Peer closes: queued reply first, then EOF as `nothing`.
            Sock.send_line(c, "bye")
            @test Sock.read_line(c; timeout_s=10) == "bye-ack"
            @test Sock.read_line(c; timeout_s=10) === nothing
            @test Sock.read_line(c) === nothing
            @test_throws ErrorException Sock.request_line(c, "ping"; timeout_s=10)

            Sock.close_conn(c)
            Sock.close_conn(c)  # idempotent
            @test !isopen(c)
            @test_throws ErrorException Sock.send_line(c, "x")
        finally
            close(server)
        end
    end

    @testset "silent server: request timeout, close unblocks read" begin
        dir = mktempdir()
        path = joinpath(dir, "silent.sock")
        server = start_server(path, silent_conn)
        try
            c = Sock.unix_connect(path)
            @test_throws Sock.SockTimeoutError Sock.request_line(c, "anything";
                                                                 timeout_s=0.3)

            # A read blocked with a long timeout unblocks promptly on close.
            t = @async Sock.read_line(c; timeout_s=30)
            sleep(0.2)
            Sock.close_conn(c)
            @test timedwait(() -> istaskdone(t), 5.0; pollint=0.01) === :ok
            @test fetch(t) === nothing
        finally
            close(server)
        end
    end

    @testset "second client on the same server" begin
        dir = mktempdir()
        path = joinpath(dir, "echo2.sock")
        server = start_server(path, echo_conn)
        try
            c1 = Sock.unix_connect(path)
            c2 = Sock.unix_connect(path)
            @test Sock.request_line(c1, "one"; timeout_s=10) == "echo:one"
            @test Sock.request_line(c2, "two"; timeout_s=10) == "echo:two"
            @test Sock.request_line(c1, "three"; timeout_s=10) == "echo:three"
            Sock.close_conn(c1)
            Sock.close_conn(c2)
        finally
            close(server)
        end
    end
end
