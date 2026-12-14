@testset "Text" begin
    Tx = FormerHorse.Text

    @testset "render" begin
        r = Tx.render
        @test r("hello {name}", Dict("name" => "world")) == "hello world"
        @test r("{a}-{b}-{a}", Dict("a" => "1", "b" => "2")) == "1-2-1"
        @test r("no placeholders", Dict{String,String}()) == "no placeholders"
        @test r("", Dict{String,String}()) == ""
        @test r("{n} items", Dict("n" => 42)) == "42 items"
        @test r("{x}", Dict("x" => 3.5)) == "3.5"

        # escapes
        @test r("{{literal}}", Dict{String,String}()) == "{literal}"
        @test r("{{key}}", Dict("key" => "v")) == "{key}"
        @test r("a{{b}}c{d}", Dict("d" => "!")) == "a{b}c!"
        @test r("{{{{", Dict{String,String}()) == "{{"
        @test r("}}}}", Dict{String,String}()) == "}}"

        # Symbol keys work; string key wins when both exist
        @test r("{name}", Dict(:name => "sym")) == "sym"
        @test r("{name}", Dict{Any,Any}("name" => "str", :name => "sym")) == "str"

        # Unicode template and values
        @test r("こんにちは {who} 🎉", Dict("who" => "世界")) == "こんにちは 世界 🎉"

        # missing key throws, naming the key
        err = try
            r("hi {nope}", Dict("yes" => "y"))
            nothing
        catch e
            e
        end
        @test err isa ArgumentError
        @test occursin("nope", sprint(showerror, err))
        @test_throws ArgumentError r("{a}", Dict{String,String}())

        # keys are literal: no whitespace trimming, no format specs
        @test_throws ArgumentError r("{ k }", Dict("k" => "v"))
        @test_throws ArgumentError r("{k:03d}", Dict("k" => "v"))

        # malformed templates throw
        @test_throws ArgumentError r("lone } brace", Dict{String,String}())
        @test_throws ArgumentError r("unterminated {key", Dict("key" => "v"))
        @test_throws ArgumentError r("empty {}", Dict{String,String}())
        @test_throws ArgumentError r("{a{b}}", Dict("a" => "v", "b" => "w"))
        @test_throws ArgumentError r("trailing {", Dict{String,String}())

        # nothing value is a bug, not the word "nothing"
        @test_throws ArgumentError r("{x}", Dict("x" => nothing))

        # invalid UTF-8 template throws
        @test_throws ArgumentError r(String(UInt8[0xff, 0x7b]), Dict{String,String}())
    end

    @testset "normalize_newlines" begin
        n = Tx.normalize_newlines
        @test n("a\r\nb") == "a\nb"
        @test n("a\rb") == "a\nb"
        @test n("a\r\nb\rc\nd") == "a\nb\nc\nd"
        @test n("already\nunix\n") == "already\nunix\n"
        @test n("no newlines") == "no newlines"
        @test n("") == ""
        @test n("\r\n") == "\n"
        @test n("a\r\r\nb") == "a\n\nb"
    end

    @testset "truncate_chars" begin
        t = Tx.truncate_chars
        # no-op when short enough (including exactly at budget)
        @test t("hello", 10) == "hello"
        @test t("hello", 5) == "hello"
        @test t("", 3) == ""

        # basic truncation: ellipsis counts toward the budget
        @test t("hello world", 8) == "hello w…"
        @test t("hello", 1) == "…"
        @test t("hello", 0) == ""
        @test_throws ArgumentError t("hello", -1)

        # custom and empty ellipses
        @test t("hello world", 8; ellipsis="...") == "hello..."
        @test t("hello world", 5; ellipsis="") == "hello"
        # ellipsis longer than budget: truncated ellipsis, still signals
        @test t("hello world", 2; ellipsis="...") == ".."

        # CJK: one grapheme per character
        @test t("こんにちは世界", 4) == "こんに…"
        @test t("こんにちは", 5) == "こんにちは"

        # combining accent is never separated from its base letter
        accented = "e\u0301"  # é as e + combining acute: 1 grapheme, 2 codepoints
        @test t(accented * "xyz", 2) == accented * "…"
        @test t(accented * "x", 2) == accented * "x"

        # ZWJ emoji sequence is one grapheme and is never torn apart
        family = "\U0001f468\u200d\U0001f469\u200d\U0001f467"  # 👨‍👩‍👧
        @test t("x" * family * "y", 2) == "x…"
        @test t(family * family * family, 2) == family * "…"
        @test t(family, 1) == family

        # flag (regional indicator pair) and skin-tone modifier stay whole
        flag = "\U0001f1ef\U0001f1f5"  # 🇯🇵
        @test t(flag * "ab", 2) == flag * "…"
        thumb = "\U0001f44d\U0001f3fd"  # 👍🏽
        @test t(thumb * "ab", 2) == thumb * "…"

        # result is always valid UTF-8 and within budget, for every n
        s = "a" * accented * family * flag * "z"
        for n in 0:8
            out = t(s, n)
            @test isvalid(out)
            @test length(collect(FormerHorse.Text.Unicode.graphemes(out))) <= max(n, 0)
        end

        # invalid UTF-8 input throws
        @test_throws ArgumentError t(String(UInt8[0xc3, 0x28]), 5)
    end

    @testset "lines_of" begin
        l = Tx.lines_of
        @test l("a\nb\n") == ["a", "b"]
        @test l("a\nb") == ["a", "b"]
        @test l("") == String[]
        @test l("\n") == [""]
        @test l("a\n\nb") == ["a", "", "b"]
        @test l("a\n\n") == ["a", ""]
        @test l("single") == ["single"]
        @test l("a\r\nb\r\n") == ["a", "b"]
        @test l("a\rb") == ["a", "b"]
        @test l("a\r\n\r\nb") == ["a", "", "b"]
        @test l("trailing spaces  \nkept") == ["trailing spaces  ", "kept"]
    end

    @testset "strip_prefix / strip_suffix" begin
        @test Tx.strip_prefix("hello world", "hello ") == "world"
        @test Tx.strip_prefix("hello", "bye") == "hello"      # absent: unchanged
        @test Tx.strip_prefix("hello", "") == "hello"
        @test Tx.strip_prefix("hello", "hello") == ""
        @test Tx.strip_prefix("héllo", "hé") == "llo"          # Unicode-safe
        @test Tx.strip_prefix("hi", "hello") == "hi"           # longer than s

        @test Tx.strip_suffix("hello world", " world") == "hello"
        @test Tx.strip_suffix("hello", "bye") == "hello"
        @test Tx.strip_suffix("hello", "") == "hello"
        @test Tx.strip_suffix("hello", "hello") == ""
        @test Tx.strip_suffix("héllo", "llo") == "hé"
        @test Tx.strip_suffix("file.jl", ".jl") == "file"
        @test Tx.strip_suffix("file.jl", ".txt") == "file.jl"
    end
end
