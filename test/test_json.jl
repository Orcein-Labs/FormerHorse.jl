# Tests for FormerHorse.Json. Included from runtests.jl (which does
# `using FormerHorse, Test`); also runnable standalone via a driver that
# defines a FormerHorse module including only src/Json.jl.

J = FormerHorse.Json

# Run f, returning the exception it threw (or nothing if it didn't throw).
function json_capture_err(f)
    try
        f()
        return nothing
    catch e
        return e
    end
end

@testset "Json" begin

    @testset "top-level scalars" begin
        @test J.parse("true") === true
        @test J.parse("false") === false
        @test J.parse("null") === nothing
        @test J.parse("42") === Int64(42)
        @test J.parse("-7") === Int64(-7)
        @test J.parse("0") === Int64(0)
        @test J.parse("-0") === Int64(0)
        @test J.parse("\"hello\"") == "hello"
        @test J.parse("3.14") === 3.14
        @test J.parse("1e3") === 1000.0
        @test J.parse("1E3") === 1000.0
        @test J.parse("-2.5e-2") === -0.025
        @test J.parse("0e0") === 0.0
        @test J.parse("0.0") === 0.0
        @test !signbit(J.parse("0.0"))
        @test signbit(J.parse("-0.0"))
        @test J.parse("  [ 1 ,\t2 ]\r\n") == Any[1, 2]
        @test J.parse("\n\t {\"a\" : 1} \n") == Dict{String,Any}("a" => 1)
    end

    @testset "number policy: Int64 / BigInt / Float64" begin
        @test J.parse("9223372036854775807") === typemax(Int64)
        v = J.parse("9223372036854775808")
        @test v isa BigInt
        @test v == big"9223372036854775808"
        @test J.parse("-9223372036854775808") === typemin(Int64)
        v = J.parse("-9223372036854775809")
        @test v isa BigInt
        @test v == big"-9223372036854775809"
        big1 = J.parse("123456789012345678901234567890123456789")
        @test big1 isa BigInt
        @test J.stringify(big1) == "123456789012345678901234567890123456789"
        @test J.parse("1.0") isa Float64
        @test J.parse("1e0") isa Float64
        # Underflow rounds to zero (correct IEEE rounding), sign preserved.
        @test J.parse("1e-999") === 0.0
        @test signbit(J.parse("-1e-999"))
        @test J.parse("2e-324") === 0.0          # below half of min subnormal
        @test J.parse("4e-324") === 5e-324       # rounds up to min subnormal
        @test J.parse("1.7976931348623157e308") === floatmax(Float64)
        @test_throws J.JsonParseError J.parse("1.8e308")   # overflow
        @test_throws J.JsonParseError J.parse("1e309")
    end

    @testset "number rejections" begin
        for bad in ["01", "00", "-01", "+1", "-", "1.", ".5", "1e", "1e+",
                    "1e-", "NaN", "Infinity", "-Infinity", "0x10", "--1",
                    "1..2", "1e5.5", "1e999", "-1e999", "1_000"]
            @test_throws J.JsonParseError J.parse(bad)
        end
    end

    @testset "float round-trip" begin
        for x in [0.1, 1e308, -0.0, 0.0, 1.0, -1.5, 5e-324,
                  1.7976931348623157e308, 123456.789, 1e-5, 3.141592653589793]
            y = J.parse(J.stringify(x))
            @test y === x
        end
        @test J.stringify(0.1) == "0.1"
        @test J.stringify(-0.0) == "-0.0"
        @test J.stringify(1.0) == "1.0"
        @test J.stringify(1e308) == "1.0e308"
        @test_throws ArgumentError J.stringify(NaN)
        @test_throws ArgumentError J.stringify(Inf)
        @test_throws ArgumentError J.stringify(-Inf)
        @test_throws ArgumentError J.stringify(Any[1.0, NaN])
    end

    @testset "strings and escapes" begin
        @test J.parse("\"a\\nb\"") == "a\nb"
        @test J.parse("\"\\\"\\\\\\/\\b\\f\\n\\r\\t\"") == "\"\\/\b\f\n\r\t"
        @test J.parse("\"\\u0041\"") == "A"
        @test J.parse("\"\\u00e9\"") == "é"
        @test J.parse("\"\\u00E9\"") == "é"
        # Surrogate pair: U+1D11E MUSICAL SYMBOL G CLEF
        s = J.parse("\"\\ud834\\udd1e\"")
        @test s == "𝄞"
        @test length(s) == 1
        @test J.parse("\"é𝄞\"") == "é𝄞"
        @test J.parse("\"a\x7fb\"") == "a\x7fb"  # DEL is allowed raw
        @test J.parse("\"\"") == ""
        # Rejections
        @test_throws J.JsonParseError J.parse("\"\\ud834\"")          # lone high
        @test_throws J.JsonParseError J.parse("\"\\udd1e\"")          # lone low
        @test_throws J.JsonParseError J.parse("\"\\ud834\\u0041\"")   # high + non-low
        @test_throws J.JsonParseError J.parse("\"\\ud834x\"")         # high + raw char
        @test_throws J.JsonParseError J.parse("\"\\ud834\\n\"")       # high + other escape
        @test_throws J.JsonParseError J.parse("\"\\x\"")              # bad escape
        @test_throws J.JsonParseError J.parse("\"\\u00g1\"")          # bad hex
        @test_throws J.JsonParseError J.parse("\"\\u041\"")           # short hex
        @test_throws J.JsonParseError J.parse("\"abc")                # unterminated
        @test_throws J.JsonParseError J.parse("\"abc\\")              # unterminated escape
        @test_throws J.JsonParseError J.parse("\"a\x01b\"")           # raw control char
        @test_throws J.JsonParseError J.parse("\"a\nb\"")             # raw newline
        @test_throws J.JsonParseError J.parse("\"a\tb\"")             # raw tab
        # Invalid UTF-8
        @test_throws J.JsonParseError J.parse(String(UInt8[0x22, 0xFF, 0x22]))
        @test_throws J.JsonParseError J.parse(String(UInt8[0x22, 0xC0, 0x80, 0x22]))  # overlong
        @test_throws J.JsonParseError J.parse(String(UInt8[0x22, 0xC3, 0x22]))        # truncated seq
        @test_throws J.JsonParseError J.parse(String(UInt8[0xED, 0xA0, 0x80]))        # encoded surrogate
        # BOM is rejected (documented policy)
        @test_throws J.JsonParseError J.parse("\ufeff{}")
    end

    @testset "stringify strings" begin
        @test J.stringify("a\"b\\c\nd\x01e") == "\"a\\\"b\\\\c\\nd\\u0001e\""
        @test J.stringify("\b\f\n\r\t") == "\"\\b\\f\\n\\r\\t\""
        @test J.stringify("/") == "\"/\""          # slash not escaped
        @test J.stringify("\x1f") == "\"\\u001f\""
        @test J.stringify("𝄞") == "\"𝄞\""          # non-ASCII emitted raw
        @test J.stringify("") == "\"\""
        @test_throws ArgumentError J.stringify(String(UInt8[0xFF]))
    end

    @testset "objects and arrays" begin
        @test J.parse("{}") == Dict{String,Any}()
        @test J.parse("[]") == Any[]
        @test J.parse("{\"a\":[1,{\"b\":null}],\"c\":{}}") ==
              Dict{String,Any}("a" => Any[1, Dict{String,Any}("b" => nothing)],
                               "c" => Dict{String,Any}())
        @test J.parse("[[[[1]]]]") == Any[Any[Any[Any[1]]]]
        # Duplicate keys rejected, key named in the message
        e = json_capture_err(() -> J.parse("{\"a\":1,\"a\":2}"))
        @test e isa J.JsonParseError
        @test occursin("duplicate", e.msg)
        @test occursin("\"a\"", e.msg)
        # Duplicate after escape decoding is still a duplicate
        @test_throws J.JsonParseError J.parse("{\"a\":1,\"\\u0061\":2}")
        # Structural rejections
        for bad in ["[1,]", "{\"a\":1,}", "{\"a\" 1}", "{\"a\":}", "{a:1}",
                    "[1 2]", "", "   ", "{", "[", "\"", "tru", "nul", "fals",
                    "{]", "[}", "'a'", "[1,2", "{\"a\":1", "{\"a\":1]",
                    "[1}", "\x0b1", "\x0c1", "[,]", "{,}", "[1,,2]"]
            @test_throws J.JsonParseError J.parse(bad)
        end
    end

    @testset "trailing garbage" begin
        for bad in ["{} x", "1 2", "truefalse", "[1,2]extra", "x{}", "null null",
                    "\"a\" \"b\"", "1]"]
            @test_throws J.JsonParseError J.parse(bad)
        end
        @test J.parse("{} \n\t ") == Dict{String,Any}()  # trailing ws is fine
    end

    @testset "depth cap" begin
        deep = "["^10_000 * "]"^10_000
        t = @elapsed e = json_capture_err(() -> J.parse(deep))
        @test e isa J.JsonParseError
        @test t < 5  # errors at the cap, does not grind through 10k levels
        deep_obj = "{\"a\":"^10_000 * "1" * "}"^10_000
        @test_throws J.JsonParseError J.parse(deep_obj)
        # Boundary at the default cap
        @test J.parse("["^100 * "1" * "]"^100) isa Vector{Any}
        @test_throws J.JsonParseError J.parse("["^101 * "1" * "]"^101)
        # Custom caps
        @test J.parse("[[[1]]]"; max_depth=3) == Any[Any[Any[1]]]
        @test_throws J.JsonParseError J.parse("[[[[1]]]]"; max_depth=3)
        @test J.parse("1"; max_depth=0) === Int64(1)
        @test_throws J.JsonParseError J.parse("[]"; max_depth=0)
        @test_throws ArgumentError J.parse("1"; max_depth=-1)
        @test_throws ArgumentError J.parse("1"; max_depth=1001)
    end

    @testset "error positions and rendering" begin
        e = json_capture_err(() -> J.parse("[1, x]"))
        @test e isa J.JsonParseError
        @test e.pos == 5  # byte of 'x'
        @test e.line == 1
        @test e.col == 5
        rendered = sprint(showerror, e)
        @test occursin("byte 5", rendered)
        @test occursin("[1, x]", rendered)
        @test occursin("^", rendered)
        e2 = json_capture_err(() -> J.parse("{\n  \"a\": tru\n}"))
        @test e2 isa J.JsonParseError
        @test e2.line == 2
        # EOF errors point one past the last byte
        e3 = json_capture_err(() -> J.parse("[1,"))
        @test e3 isa J.JsonParseError
        @test e3.pos == 4
        # Empty input
        e4 = json_capture_err(() -> J.parse(""))
        @test e4 isa J.JsonParseError
        @test e4.pos == 1
    end

    @testset "stringify structures" begin
        @test J.stringify(Dict("b" => 1, "a" => 2)) == "{\"a\":2,\"b\":1}"
        @test J.stringify(Dict{String,Any}()) == "{}"
        @test J.stringify(Any[]) == "[]"
        @test J.stringify(nothing) == "null"
        @test J.stringify(true) == "true"
        @test J.stringify(false) == "false"
        @test J.stringify(big"123456789012345678901234567890") ==
              "123456789012345678901234567890"
        @test J.stringify([1, 2, 3]) == "[1,2,3]"
        @test J.stringify(Any[1, "x", nothing, true]) == "[1,\"x\",null,true]"
        # Determinism: insertion order does not matter, keys are sorted
        d1 = Dict{String,Any}("z" => 1, "a" => 2, "m" => 3)
        d2 = Dict{String,Any}("m" => 3, "z" => 1, "a" => 2)
        @test J.stringify(d1) == J.stringify(d2) == "{\"a\":2,\"m\":3,\"z\":1}"
        # Pretty printing
        @test J.stringify(Dict("a" => Any[1, 2]); indent=2) ==
              "{\n  \"a\": [\n    1,\n    2\n  ]\n}"
        @test J.stringify(Dict("a" => Dict("b" => 1)); indent=4) ==
              "{\n    \"a\": {\n        \"b\": 1\n    }\n}"
        @test J.stringify(Dict{String,Any}(); indent=2) == "{}"
        @test J.stringify(Any[]; indent=2) == "[]"
        @test J.stringify(Any[Any[]]; indent=2) == "[\n  []\n]"
        @test J.stringify(42; indent=2) == "42"
        @test_throws ArgumentError J.stringify(42; indent=-1)
        # Unsupported types / keys
        @test_throws ArgumentError J.stringify(:symbol)
        @test_throws ArgumentError J.stringify('a')
        @test_throws ArgumentError J.stringify(Dict(1 => "x"))
        @test_throws ArgumentError J.stringify(missing)
        # Cyclic structure hits the depth guard instead of recursing forever
        cyc = Dict{String,Any}()
        cyc["self"] = cyc
        @test_throws ArgumentError J.stringify(cyc)
    end

    @testset "round-trip property" begin
        x = Dict{String,Any}(
            "name" => "𝄞 test \"quoted\" \\ path",
            "nums" => Any[1, -2, 3.5, 1e308, 0.1],
            "nested" => Dict{String,Any}(
                "empty_obj" => Dict{String,Any}(),
                "empty_arr" => Any[],
                "flag" => true,
                "off" => false,
                "nil" => nothing,
                "deep" => Any[Any[Any["bottom"]]],
            ),
            "big" => big"123456789012345678901234567890",
        )
        s = J.stringify(x)
        @test J.parse(s) == x
        @test J.stringify(J.parse(s)) == s          # canonical form is stable
        sp = J.stringify(x; indent=2)
        @test J.parse(sp) == x
        @test J.stringify(J.parse(sp); indent=2) == sp
        # parse ∘ stringify == identity on scalars too
        for v in Any["text", Int64(-5), 2.5, true, false, nothing, Any[], Dict{String,Any}()]
            @test J.parse(J.stringify(v)) == v
        end
    end

    @testset "accessors" begin
        obj = J.parse("{\"s\":\"x\",\"i\":42,\"b\":true,\"f\":1.5," *
                      "\"o\":{\"k\":1},\"a\":[1,2],\"n\":null," *
                      "\"big\":9223372036854775808}")
        @test J.get_str(obj, "s") == "x"
        @test J.get_int(obj, "i") === Int64(42)
        @test J.get_bool(obj, "b") === true
        @test J.get_float(obj, "f") === 1.5
        @test J.get_obj(obj, "o") == Dict{String,Any}("k" => 1)
        @test J.get_arr(obj, "a") == Any[1, 2]
        @test J.get_bigint(obj, "big") == big"9223372036854775808"
        @test J.get_bigint(obj, "i") == big"42"
        # Missing keys
        @test_throws KeyError J.get_str(obj, "missing")
        @test_throws KeyError J.get_int(obj, "missing")
        # Wrong types fail closed (no coercion)
        @test_throws ArgumentError J.get_str(obj, "i")
        @test_throws ArgumentError J.get_int(obj, "f")    # 1.5 is not an int
        @test_throws ArgumentError J.get_int(obj, "b")    # bool is not an int
        @test_throws ArgumentError J.get_int(obj, "big")  # out of Int64 range
        @test_throws ArgumentError J.get_float(obj, "i")  # int is not a float
        @test_throws ArgumentError J.get_bool(obj, "i")
        @test_throws ArgumentError J.get_obj(obj, "a")
        @test_throws ArgumentError J.get_arr(obj, "o")
        @test_throws ArgumentError J.get_str(obj, "n")    # null is not a string
        # Integral floats are still floats
        @test_throws ArgumentError J.get_int(J.parse("{\"x\":3.0}"), "x")
        # Hand-built dicts with other integer widths convert exactly
        @test J.get_int(Dict("x" => Int32(5)), "x") === Int64(5)
        # Optional accessors: default only for missing keys
        @test J.opt_str(obj, "missing", "dflt") == "dflt"
        @test J.opt_str(obj, "s", "dflt") == "x"
        @test_throws ArgumentError J.opt_str(obj, "i", "dflt")
        @test J.opt_int(obj, "missing", 7) === Int64(7)
        @test J.opt_int(obj, "i", 7) === Int64(42)
        @test_throws ArgumentError J.opt_int(obj, "f", 7)
        @test J.opt_float(obj, "missing", 2.5) === 2.5
        @test J.opt_bool(obj, "missing", false) === false
        @test J.opt_bool(obj, "b", false) === true
        @test J.opt_obj(obj, "missing", Dict("d" => 1)) == Dict{String,Any}("d" => 1)
        @test J.opt_arr(obj, "missing", Any[9]) == Any[9]
        @test J.opt_arr(obj, "a", Any[9]) == Any[1, 2]
    end

    @testset "files" begin
        mktempdir() do dir
            path = joinpath(dir, "data.json")
            x = Dict{String,Any}("a" => Any[1, 2.5, "x"], "b" => nothing)
            @test J.write_file(path, x) == path
            @test J.parse_file(path) == x
            @test endswith(read(path, String), "\n")
            J.write_file(path, x; indent=2)
            @test J.parse_file(path) == x
            @test occursin("\n  ", read(path, String))
            # Malformed file: JsonParseError naming the file
            write(path, "{oops")
            e = json_capture_err(() -> J.parse_file(path))
            @test e isa J.JsonParseError
            @test occursin(path, e.msg)
            # Missing file: loud SystemError, not a silent default
            @test_throws SystemError J.parse_file(joinpath(dir, "nope.json"))
        end
    end

end
