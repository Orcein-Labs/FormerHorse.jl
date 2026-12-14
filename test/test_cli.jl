const Cli = FormerHorse.Cli

function _cli_test_spec()
    s = Cli.spec(prog="fh-tool", description="A test tool.")
    Cli.add_flag!(s, "verbose"; short='v', help="Chatty output")
    Cli.add_flag!(s, "quiet"; short='q', help="Silent output")
    Cli.add_flag!(s, "force"; short='f', help="Force it")
    Cli.add_flag!(s, "dry-run"; help="Do not write anything")
    Cli.add_option!(s, "output"; short='o', default="out.txt", help="Output file", metavar="FILE")
    Cli.add_option!(s, "count"; short='n', help="Repeat count")
    Cli.add_positional!(s, "input"; required=true, help="Input file")
    Cli.add_positional!(s, "extra"; required=false, help="Optional extra")
    return s
end

@testset "Cli" begin
    s = _cli_test_spec()

    @testset "long forms: --k=v and --k v" begin
        r = Cli.parse_args(s, ["--output=result.txt", "in.txt"])
        @test Cli.opt(r, "output") == "result.txt"
        r = Cli.parse_args(s, ["--output", "result.txt", "in.txt"])
        @test Cli.opt(r, "output") == "result.txt"
        r = Cli.parse_args(s, ["--verbose", "--dry-run", "in.txt"])
        @test Cli.has_flag(r, "verbose")
        @test Cli.has_flag(r, "dry-run")
        @test !Cli.has_flag(r, "quiet")
    end

    @testset "short forms: -oFILE, -o FILE, -o=FILE, -v" begin
        @test Cli.opt(Cli.parse_args(s, ["-oresult.txt", "in.txt"]), "output") == "result.txt"
        @test Cli.opt(Cli.parse_args(s, ["-o", "result.txt", "in.txt"]), "output") == "result.txt"
        @test Cli.opt(Cli.parse_args(s, ["-o=result.txt", "in.txt"]), "output") == "result.txt"
        r = Cli.parse_args(s, ["-v", "in.txt"])
        @test Cli.has_flag(r, "verbose")
    end

    @testset "combined shorts" begin
        r = Cli.parse_args(s, ["-vqf", "in.txt"])
        @test Cli.has_flag(r, "verbose")
        @test Cli.has_flag(r, "quiet")
        @test Cli.has_flag(r, "force")
        # Flag then option in one cluster: option takes the rest as value.
        r = Cli.parse_args(s, ["-voout.txt", "in.txt"])
        @test Cli.has_flag(r, "verbose")
        @test Cli.opt(r, "output") == "out.txt"
        # Option at cluster end takes the next token.
        r = Cli.parse_args(s, ["-vfo", "out.txt", "in.txt"])
        @test Cli.has_flag(r, "verbose")
        @test Cli.has_flag(r, "force")
        @test Cli.opt(r, "output") == "out.txt"
    end

    @testset "defaults and absent options" begin
        r = Cli.parse_args(s, ["in.txt"])
        @test Cli.opt(r, "output") == "out.txt"          # spec default applied
        @test Cli.opt(r, "count") === nothing            # no default, not given
        @test Cli.opt(r, "count", "3") == "3"            # caller default
        @test Cli.opt(r, "output", "ignored") == "out.txt"
        r = Cli.parse_args(s, ["--count=7", "in.txt"])
        @test Cli.opt(r, "count") == "7"
    end

    @testset "positionals" begin
        r = Cli.parse_args(s, ["in.txt"])
        @test r.positionals == ["in.txt"]
        @test Cli.positional(r, "input") == "in.txt"
        @test Cli.positional(r, "extra") === nothing
        r = Cli.parse_args(s, ["in.txt", "more.txt"])
        @test Cli.positional(r, "extra") == "more.txt"
        # Flags/options may interleave with positionals.
        r = Cli.parse_args(s, ["in.txt", "-v", "more.txt"])
        @test Cli.has_flag(r, "verbose")
        @test r.positionals == ["in.txt", "more.txt"]
        # Lone "-" is a positional.
        r = Cli.parse_args(s, ["-"])
        @test Cli.positional(r, "input") == "-"
    end

    @testset "-- terminator" begin
        r = Cli.parse_args(s, ["--", "-v"])
        @test !Cli.has_flag(r, "verbose")
        @test Cli.positional(r, "input") == "-v"
        r = Cli.parse_args(s, ["-v", "--", "--help"])
        @test Cli.has_flag(r, "verbose")
        @test Cli.positional(r, "input") == "--help"
    end

    @testset "repeated option: last wins; repeated flag idempotent" begin
        r = Cli.parse_args(s, ["--count=1", "--count=2", "-v", "-v", "in.txt"])
        @test Cli.opt(r, "count") == "2"
        @test Cli.has_flag(r, "verbose")
    end

    @testset "option value may start with dash (consumed verbatim)" begin
        r = Cli.parse_args(s, ["--count", "-5", "in.txt"])
        @test Cli.opt(r, "count") == "-5"
    end

    @testset "unknown flag/option throws CliError with usage" begin
        err = try
            Cli.parse_args(s, ["--bogus", "in.txt"])
            nothing
        catch e
            e
        end
        @test err isa Cli.CliError
        @test occursin("--bogus", err.msg)
        @test occursin("fh-tool", err.usage)
        @test occursin("fh-tool", sprint(showerror, err))
        @test_throws Cli.CliError Cli.parse_args(s, ["-z", "in.txt"])
        @test_throws Cli.CliError Cli.parse_args(s, ["-vz", "in.txt"])
        @test_throws Cli.CliError Cli.parse_args(s, ["--verb", "in.txt"])  # no abbreviation
    end

    @testset "missing value throws CliError" begin
        @test_throws Cli.CliError Cli.parse_args(s, ["in.txt", "--count"])
        @test_throws Cli.CliError Cli.parse_args(s, ["in.txt", "-n"])
        @test_throws Cli.CliError Cli.parse_args(s, ["--verbose=yes", "in.txt"])  # flag takes no value
    end

    @testset "missing required throws CliError" begin
        @test_throws Cli.CliError Cli.parse_args(s, String[])
        @test_throws Cli.CliError Cli.parse_args(s, ["-v"])
        s2 = Cli.spec(prog="req-tool")
        Cli.add_option!(s2, "token"; required=true, help="API token")
        Cli.add_positional!(s2, "input")
        err = try
            Cli.parse_args(s2, ["in.txt"])
            nothing
        catch e
            e
        end
        @test err isa Cli.CliError
        @test occursin("--token", err.msg)
        r = Cli.parse_args(s2, ["--token=abc", "in.txt"])
        @test Cli.opt(r, "token") == "abc"
    end

    @testset "unexpected extra positional throws CliError" begin
        @test_throws Cli.CliError Cli.parse_args(s, ["a", "b", "c"])
        s2 = Cli.spec(prog="noargs")
        @test_throws Cli.CliError Cli.parse_args(s2, ["surprise"])
    end

    @testset "help throws CliHelp carrying usage" begin
        for args in (["-h"], ["--help"], ["-vh"], ["in.txt", "--help"])
            err = try
                Cli.parse_args(s, args)
                nothing
            catch e
                e
            end
            @test err isa Cli.CliHelp
            @test occursin("fh-tool", err.usage)
            @test occursin("--verbose", err.usage)
        end
        @test_throws Cli.CliError Cli.parse_args(s, ["--help=x"])
    end

    @testset "usage text shape" begin
        u = Cli.usage(s)
        @test startswith(u, "Usage: fh-tool [OPTIONS] <input> [extra]")
        @test occursin("A test tool.", u)
        @test occursin("-v, --verbose", u)
        @test occursin("Chatty output", u)
        @test occursin("-o, --output FILE", u)
        @test occursin("(default: out.txt)", u)
        @test occursin("-h, --help", u)
        @test occursin("Arguments:", u)
        @test occursin("Input file", u)
        @test !endswith(u, "\n")
    end

    @testset "accessors reject undeclared names" begin
        r = Cli.parse_args(s, ["in.txt"])
        @test_throws ArgumentError Cli.has_flag(r, "verbos")
        @test_throws ArgumentError Cli.opt(r, "outpt")
        @test_throws ArgumentError Cli.positional(r, "inpt")
    end

    @testset "spec-build validation fails closed" begin
        @test_throws ArgumentError Cli.spec(prog="")
        s2 = Cli.spec(prog="x")
        Cli.add_flag!(s2, "verbose"; short='v')
        @test_throws ArgumentError Cli.add_flag!(s2, "verbose")               # duplicate name
        @test_throws ArgumentError Cli.add_option!(s2, "other"; short='v')    # duplicate short
        @test_throws ArgumentError Cli.add_flag!(s2, "help")                  # reserved name
        @test_throws ArgumentError Cli.add_flag!(s2, "host"; short='h')       # reserved short
        @test_throws ArgumentError Cli.add_flag!(s2, "-bad")                  # illegal name
        @test_throws ArgumentError Cli.add_option!(s2, "tok"; required=true, default="x")
        s3 = Cli.spec(prog="y")
        Cli.add_positional!(s3, "maybe"; required=false)
        @test_throws ArgumentError Cli.add_positional!(s3, "must"; required=true)
        @test_throws ArgumentError Cli.add_positional!(s3, "maybe")           # duplicate positional
    end

    @testset "exit_with validates code (does not exit here)" begin
        @test_throws ArgumentError Cli.exit_with(256)
        @test_throws ArgumentError Cli.exit_with(-1)
    end
end
