using Sockets

const Http = FormerHorse.Http

# --- local canned-response HTTP server (raw TCP, 127.0.0.1 ephemeral port) ---

function _http_reply(sock, status, reason, body; extra="")
    payload = "HTTP/1.1 $status $reason\r\n" *
              "Content-Type: text/plain\r\n" *
              "Content-Length: $(sizeof(body))\r\n" *
              "X-Test: formerhorse\r\n" *
              extra *
              "Connection: close\r\n\r\n" * body
    write(sock, payload)
    flush(sock)
    return nothing
end

function _http_handle(sock)
    try
        reqline = readline(sock)
        headers = Dict{String,String}()
        while true
            line = readline(sock)
            isempty(line) && break
            parts = split(line, ":"; limit=2)
            length(parts) == 2 &&
                (headers[lowercase(strip(parts[1]))] = strip(parts[2]))
        end
        path = split(reqline)[2]
        if path == "/ok"
            _http_reply(sock, 200, "OK", "hello formerhorse")
        elseif path == "/notfound"
            _http_reply(sock, 404, "Not Found", "no such thing")
        elseif path == "/error"
            _http_reply(sock, 500, "Internal Server Error", "boom")
        elseif path == "/redirect"
            _http_reply(sock, 302, "Found", ""; extra="Location: /ok\r\n")
        elseif path == "/echo"
            _http_reply(sock, 200, "OK", get(headers, "x-custom", "missing"))
        elseif path == "/slow"
            sleep(3)
            _http_reply(sock, 200, "OK", "slow done")
        else
            _http_reply(sock, 418, "I'm a teapot", "teapot")
        end
    catch
        # Client disappeared (e.g. timeout test) — nothing to do.
    finally
        close(sock)
    end
    return nothing
end

@testset "Http" begin
    server = listen(ip"127.0.0.1", 0)
    port = Int(getsockname(server)[2])
    @async begin
        while isopen(server)
            sock = try
                accept(server)
            catch
                break
            end
            @async _http_handle(sock)
        end
    end
    base = "http://127.0.0.1:$port"

    try
        @testset "200 ok: status, body, headers" begin
            r = Http.fetch("$base/ok")
            @test r.outcome === :ok
            @test Http.is_ok(r)
            @test r.status == 200
            @test r.error == ""
            @test Http.body_text(r) == "hello formerhorse"
            @test r.headers["x-test"] == "formerhorse"
            @test Http.header(r, "X-Test") == "formerhorse"
            @test Http.header(r, "x-absent") === nothing
            @test Http.header(r, "x-absent", "fallback") == "fallback"
            @test r.elapsed >= 0
            @test Http.check(r) === r
        end

        @testset "request headers are sent" begin
            r = Http.fetch("$base/echo"; headers=["X-Custom" => "sent-value"])
            @test Http.body_text(r) == "sent-value"
        end

        @testset "redirect is followed" begin
            r = Http.fetch("$base/redirect")
            @test r.outcome === :ok
            @test Http.body_text(r) == "hello formerhorse"
        end

        @testset "404 is :http_error with body preserved" begin
            r = Http.fetch("$base/notfound")
            @test r.outcome === :http_error
            @test !Http.is_ok(r)
            @test r.status == 404
            @test String(copy(r.body)) == "no such thing"
            @test occursin("404", r.error)
            @test_throws ErrorException Http.body_text(r)
            @test_throws ErrorException Http.check(r)
            err = try
                Http.check(r)
                nothing
            catch e
                e
            end
            @test err isa ErrorException
            @test occursin("http_error", err.msg)
            @test occursin("404", err.msg)
        end

        @testset "connection refused is :transport_error" begin
            tmp = listen(ip"127.0.0.1", 0)
            dead_port = Int(getsockname(tmp)[2])
            close(tmp)
            r = Http.fetch("http://127.0.0.1:$dead_port/ok"; timeout_s=5)
            @test r.outcome === :transport_error
            @test r.status === nothing
            @test !isempty(r.error)
        end

        @testset "slow server + short timeout is :timeout" begin
            r = Http.fetch("$base/slow"; timeout_s=0.3)
            @test r.outcome === :timeout
            @test r.elapsed < 2.5
            @test !isempty(r.error)
        end

        @testset "fetch_file success writes file" begin
            mktempdir() do dir
                path = joinpath(dir, "out.txt")
                r = Http.fetch_file("$base/ok", path)
                @test r.outcome === :ok
                @test isfile(path)
                @test read(path, String) == "hello formerhorse"
                @test Http.body_text(r) == "hello formerhorse"
                # No temp leftovers beside the destination.
                @test readdir(dir) == ["out.txt"]
            end
        end

        @testset "fetch_file on 500 leaves no partial file" begin
            mktempdir() do dir
                path = joinpath(dir, "out.txt")
                r = Http.fetch_file("$base/error", path)
                @test r.outcome === :http_error
                @test r.status == 500
                @test !isfile(path)
                @test isempty(readdir(dir))
            end
        end

        @testset "fetch_file on transport error leaves no file" begin
            mktempdir() do dir
                tmp = listen(ip"127.0.0.1", 0)
                dead_port = Int(getsockname(tmp)[2])
                close(tmp)
                path = joinpath(dir, "out.txt")
                r = Http.fetch_file("http://127.0.0.1:$dead_port/ok", path; timeout_s=5)
                @test r.outcome === :transport_error
                @test !isfile(path)
                @test isempty(readdir(dir))
            end
        end

        @testset "malformed URL / args throw ArgumentError" begin
            @test_throws ArgumentError Http.fetch("")
            @test_throws ArgumentError Http.fetch("not a url")
            @test_throws ArgumentError Http.fetch("ftp://127.0.0.1/x")
            @test_throws ArgumentError Http.fetch("http://")
            @test_throws ArgumentError Http.fetch("http:///path")
            @test_throws ArgumentError Http.fetch("$base/ok"; timeout_s=0)
            @test_throws ArgumentError Http.fetch("$base/ok"; timeout_s=-1)
            @test_throws ArgumentError Http.fetch("$base/ok"; timeout_s=NaN)
            @test_throws ArgumentError Http.fetch("$base/ok"; headers=["Bad Name" => "x"])
            @test_throws ArgumentError Http.fetch("$base/ok"; headers=["X-A" => "a\r\nInjected: 1"])
            @test_throws ArgumentError Http.fetch_file("$base/ok", "")
            @test_throws ArgumentError Http.fetch_file("$base/ok", joinpath(tempdir(), "fh-no-such-dir-xyz", "f.txt"))
        end
    finally
        close(server)
    end
end
