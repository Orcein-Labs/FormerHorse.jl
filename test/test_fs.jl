@testset "Fs" begin
    Fs = FormerHorse.Fs

    # Build a small tree: root/{a.jl, b.txt, sub/{c.jl, deep/d.jl}, .git/ignored.jl, empty/}
    function make_tree()
        root = mktempdir()
        write(joinpath(root, "a.jl"), "a")
        write(joinpath(root, "b.txt"), "b")
        mkpath(joinpath(root, "sub", "deep"))
        write(joinpath(root, "sub", "c.jl"), "c")
        write(joinpath(root, "sub", "deep", "d.jl"), "d")
        mkpath(joinpath(root, ".git"))
        write(joinpath(root, ".git", "ignored.jl"), "x")
        mkpath(joinpath(root, "empty"))
        return root
    end

    @testset "walk_files" begin
        root = make_tree()
        files = Fs.walk_files(root)
        @test files == sort(files)
        @test joinpath(root, "a.jl") in files
        @test joinpath(root, "sub", "deep", "d.jl") in files
        @test joinpath(root, ".git", "ignored.jl") in files  # no skip by default
        @test length(files) == 5

        skipped = Fs.walk_files(root; skip_dirs=Set([".git"]))
        @test length(skipped) == 4
        @test !(joinpath(root, ".git", "ignored.jl") in skipped)

        # skip applies at any depth
        mkpath(joinpath(root, "sub", ".git"))
        write(joinpath(root, "sub", ".git", "nested.jl"), "n")
        @test length(Fs.walk_files(root; skip_dirs=Set([".git"]))) == 4
        @test length(Fs.walk_files(root)) == 6

        # root itself is never skipped, even if its name is in skip_dirs
        named = joinpath(root, "sub")
        @test length(Fs.walk_files(named; skip_dirs=Set(["sub"]))) == 3

        # empty dir -> empty list
        @test Fs.walk_files(joinpath(root, "empty")) == String[]

        # bad roots and bad skip names throw
        @test_throws ArgumentError Fs.walk_files(joinpath(root, "does-not-exist"))
        @test_throws ArgumentError Fs.walk_files(joinpath(root, "a.jl"))
        @test_throws ArgumentError Fs.walk_files(root; skip_dirs=Set(["a/b"]))
        @test_throws ArgumentError Fs.walk_files(root; skip_dirs=Set([""]))
    end

    @testset "walk_files symlinks" begin
        root = make_tree()
        symlink(joinpath(root, "a.jl"), joinpath(root, "link.jl"))
        symlink(joinpath(root, "sub"), joinpath(root, "linkdir"))

        files = Fs.walk_files(root)
        @test joinpath(root, "link.jl") in files          # symlink to file counts
        @test !(joinpath(root, "linkdir", "c.jl") in files) # symlinked dir not descended

        followed = Fs.walk_files(root; follow_symlinks=true)
        @test joinpath(root, "linkdir", "c.jl") in followed
        @test joinpath(root, "linkdir", "deep", "d.jl") in followed

        # cycle: sub/loop -> root
        symlink(root, joinpath(root, "sub", "loop"))
        @test_throws ArgumentError Fs.walk_files(root; follow_symlinks=true)
        # ...but not following is fine
        @test Fs.walk_files(root) isa Vector{String}
    end

    @testset "glob_match" begin
        m = Fs.glob_match
        # * stays within a segment
        @test m("*.jl", "foo.jl")
        @test !m("*.jl", "foo.txt")
        @test !m("*.jl", "a/foo.jl")
        @test m("*", "anything")
        @test !m("*", "a/b")
        @test m("a*c", "abc")
        @test m("a*c", "ac")
        @test !m("a*c", "ab")

        # ** as a full segment crosses separators, including zero segments
        @test m("**/*.jl", "foo.jl")
        @test m("**/*.jl", "a/foo.jl")
        @test m("**/*.jl", "a/b/foo.jl")
        @test !m("**/*.jl", "a/foo.txt")
        @test m("src/**", "src")
        @test m("src/**", "src/a")
        @test m("src/**", "src/a/b")
        @test !m("src/**", "srcx")
        @test !m("src/**", "other/a")
        @test m("a/**/b", "a/b")
        @test m("a/**/b", "a/x/b")
        @test m("a/**/b", "a/x/y/b")
        @test !m("a/**/b", "a/x")
        @test !m("a/**/b", "a/b/c")
        @test m("**", "anything/at/all")
        @test m("**", "x")
        @test m("src/**/*.jl", "src/a.jl")
        @test m("src/**/*.jl", "src/x/a.jl")
        @test !m("src/**/*.jl", "src/x/a.txt")

        # ** inside a segment is just *
        @test m("a**b", "axxb")
        @test !m("a**b", "a/b")

        # ? is exactly one character, never /
        @test m("f?o.jl", "foo.jl")
        @test !m("f?o.jl", "fo.jl")
        @test !m("f?o.jl", "fooo.jl")
        @test !m("a?b", "a/b")
        @test m("?", "é")
        @test !m("?", "")

        # dots and brackets are literal
        @test !m("*.jl", "foojl")
        @test !m("foo.jl", "fooXjl")
        @test m("a[b", "a[b")
        @test !m("a[b", "ab")
        @test m("a\\b", "a\\b")

        # exact segments, case sensitivity
        @test m("foo", "foo")
        @test !m("foo", "foo/bar")
        @test !m("*.JL", "foo.jl")
        @test !m("foo", "")

        # malformed patterns throw
        @test_throws ArgumentError m("", "foo")
        @test_throws ArgumentError m("/abs", "abs")
        @test_throws ArgumentError m("a//b", "a/b")
        @test_throws ArgumentError m("a/", "a")
    end

    @testset "glob_files" begin
        root = make_tree()
        top = Fs.glob_files(root, "*.jl")
        @test top == [joinpath(root, "a.jl")]
        alljl = Fs.glob_files(root, "**/*.jl")
        @test length(alljl) == 4  # a, sub/c, sub/deep/d, .git/ignored
        @test Fs.glob_files(root, "**/*.jl"; skip_dirs=Set([".git"])) |> length == 3
        @test Fs.glob_files(root, "sub/**") ==
              [joinpath(root, "sub", "c.jl"), joinpath(root, "sub", "deep", "d.jl")]
        @test Fs.glob_files(root, "*.rs") == String[]

        # bad pattern throws even when the root is empty
        @test_throws ArgumentError Fs.glob_files(joinpath(root, "empty"), "a//b")
        @test_throws ArgumentError Fs.glob_files(joinpath(root, "nope"), "*.jl")
    end

    @testset "atomic_write" begin
        mktempdir() do dir
            target = joinpath(dir, "out.txt")

            # fresh write
            @test Fs.atomic_write(target, "hello") == target
            @test read(target, String) == "hello"
            @test readdir(dir) == ["out.txt"]  # no temp litter

            # overwrite replaces content, preserves mode
            chmod(target, 0o640)
            Fs.atomic_write(target, "world!")
            @test read(target, String) == "world!"
            @test (stat(target).mode & 0o7777) == 0o640
            @test readdir(dir) == ["out.txt"]

            # bytes round-trip, including NUL
            Fs.atomic_write(target, UInt8[0x00, 0xff, 0x41])
            @test read(target) == UInt8[0x00, 0xff, 0x41]

            # writer throws mid-write: original intact, no litter
            Fs.atomic_write(target, "original")
            @test_throws ErrorException Fs.atomic_write(target) do io
                write(io, "partial garbage")
                error("simulated crash mid-write")
            end
            @test read(target, String) == "original"
            @test readdir(dir) == ["out.txt"]

            # missing parent: throws, creates nothing
            missing = joinpath(dir, "no-such-dir", "out.txt")
            @test_throws ArgumentError Fs.atomic_write(missing, "x")
            @test !ispath(joinpath(dir, "no-such-dir"))

            # target is a directory: throws
            @test_throws ArgumentError Fs.atomic_write(dir, "x")
            @test_throws ArgumentError Fs.atomic_write("", "x")

            # new file gets 0o644
            fresh = joinpath(dir, "fresh.txt")
            Fs.atomic_write(fresh, "f")
            @test (stat(fresh).mode & 0o7777) == 0o644

            # symlinked target is replaced, not written through
            real = joinpath(dir, "real.txt")
            write(real, "real-content")
            link = joinpath(dir, "link.txt")
            symlink(real, link)
            Fs.atomic_write(link, "via-link")
            @test !islink(link)
            @test read(link, String) == "via-link"
            @test read(real, String) == "real-content"
        end
    end

    @testset "read/write text and bytes" begin
        mktempdir() do dir
            p = joinpath(dir, "t.txt")
            @test Fs.write_text(p, "héllo\n") == p
            @test Fs.read_text(p) == "héllo\n"

            b = joinpath(dir, "b.bin")
            data = UInt8[0x00, 0x01, 0xfe, 0xff]
            @test Fs.write_bytes(b, data) == b
            @test Fs.read_bytes(b) == data

            @test_throws ArgumentError Fs.read_text(joinpath(dir, "missing"))
            @test_throws ArgumentError Fs.read_bytes(joinpath(dir, "missing"))
            @test_throws ArgumentError Fs.read_text(dir)  # directory is not a file

            # invalid UTF-8 is loud in both directions
            write(joinpath(dir, "bad.txt"), UInt8[0xff, 0xfe])
            @test_throws ArgumentError Fs.read_text(joinpath(dir, "bad.txt"))
            @test_throws ArgumentError Fs.write_text(p, String(UInt8[0xff]))
        end
    end

    @testset "mkdir_p and temp paths" begin
        mktempdir() do dir
            deep = joinpath(dir, "a", "b", "c")
            @test Fs.mkdir_p(deep) == deep
            @test isdir(deep)
            @test Fs.mkdir_p(deep) == deep  # already exists: fine
            f = joinpath(dir, "afile")
            write(f, "x")
            @test_throws ArgumentError Fs.mkdir_p(f)
            @test_throws ArgumentError Fs.mkdir_p("")

            seen = Ref("")
            val = Fs.with_tempdir() do d
                seen[] = d
                @test isdir(d)
                42
            end
            @test val == 42
            @test !ispath(seen[])  # cleaned up

            seen2 = Ref("")
            @test_throws ErrorException Fs.with_tempdir() do d
                seen2[] = d
                error("boom")
            end
            @test !ispath(seen2[])  # cleaned up even on throw

            td = Fs.tempdir_path()
            @test isdir(td)
            rm(td)

            tf = Fs.tempfile_path()
            @test isfile(tf)
            rm(tf)
            tf2 = Fs.tempfile_path(; suffix=".toml")
            @test isfile(tf2)
            @test endswith(tf2, ".toml")
            rm(tf2)
            @test_throws ArgumentError Fs.tempfile_path(; suffix="/evil")
        end
    end

    @testset "sha256" begin
        @test Fs.sha256_hex("") ==
              "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        @test Fs.sha256_hex("abc") ==
              "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        @test Fs.sha256_hex(codeunits("abc") |> collect) == Fs.sha256_hex("abc")

        mktempdir() do dir
            p = joinpath(dir, "data.bin")
            Fs.write_bytes(p, UInt8[0x00, 0xff, 0x10, 0x80])
            @test Fs.sha256_file(p) == Fs.sha256_hex(UInt8[0x00, 0xff, 0x10, 0x80])
            @test_throws ArgumentError Fs.sha256_file(joinpath(dir, "missing"))
            @test_throws ArgumentError Fs.sha256_file(dir)
        end
    end

    @testset "normalize_path" begin
        n = Fs.normalize_path
        @test n("./foo.jl") == "foo.jl"
        @test n("a/./b") == "a/b"
        @test n("a/../b") == "b"
        @test n("foo/") == "foo"
        @test n("a/b/") == "a/b"
        @test n("/") == "/"
        @test n("///") == "/"
        @test n("a//b") == "a/b"
        @test n("../a") == "../a"
        @test n("foo/.") == "foo"
        @test n("a/b/../../c") == "c"
        @test n(".") == "."
        @test_throws ArgumentError n("")
    end

    @testset "path_key" begin
        k = Fs.path_key
        # case folding, not lowercasing (B4): ß -> ss
        @test k("STRASSE.jl") == k("stra\u00dfe.jl")
        @test lowercase("STRASSE.jl") != lowercase("stra\u00dfe.jl")  # why casefold
        # final sigma: Σ and ς both fold to σ
        @test k("\u03a3\u0391\u0399.jl") == k("\u03c3\u03b1\u03b9.jl")   # ΣΑΙ vs σαι
        @test k("\u039f\u03a3.jl") == k("\u03bf\u03c2.jl")               # ΟΣ vs ος
        @test lowercase("\u039f\u03a3.jl") != lowercase("\u03bf\u03c2.jl") # lowercase fails here
        @test k("\u0391\u03a3.jl") == k("\u03b1\u03c3.jl")               # ΑΣ vs ασ
        # NFKC compatibility: fullwidth and ligatures fold to standard forms
        @test k("\uff26\uff2f\uff2f\uff0e\uff2a\uff2c") == k("foo.jl")   # ＦＯＯ．ＪＬ
        @test k("\ufb00.jl") == k("ff.jl")                               # ﬀ ligature
        # lexical normalization is part of the key
        @test k("./foo.jl") == k("foo.jl")
        @test k("foo.jl/") == k("foo.jl")
        @test k("a//b.jl") == k("a/b.jl")
        @test k("a/./b.jl") == k("a/b.jl")
        @test k("FOO.jl") == k("foo.jl")
        # B4 guard: single trailing dot on the final component is stripped
        @test k("foo.jl.") == k("foo.jl")
        @test k("a/foo.jl.") == k("a/foo.jl")
        # Fullwidth trailing dot (U+FF0E) folds BEFORE trailing-dot strip -> idempotent
        @test k("foo.jl\uff0e") == k("foo.jl")
        @test k(k("foo.jl\uff0e")) == k("foo.jl\uff0e")
        @test k("foo.jl..") != k("foo.jl")       # only ONE dot is stripped
        @test k("foo.jl..") == "foo.jl."         # ...leaving a one-dot key behind
        @test k("foo.jl..") != k("foo.jl.")
        # ...but "." and ".." keep their meaning
        @test k("..") == ".."
        @test k("...") != k("..")
        @test k(".") == "."
        # genuinely different paths differ
        @test k("foo.jl") != k("foo.txt")
        @test k("a/foo.jl") != k("b/foo.jl")
        @test_throws ArgumentError k("")
    end

    @testset "copy_tree / move_tree" begin
        mktempdir() do dir
            src = make_tree()
            dst = joinpath(dir, "copy")

            @test Fs.copy_tree(src, dst) == dst
            @test read(joinpath(dst, "sub", "deep", "d.jl"), String) == "d"
            @test isdir(joinpath(dst, "empty"))  # empty dirs preserved
            @test length(Fs.walk_files(dst)) == length(Fs.walk_files(src))

            # refuses to overwrite without force
            @test_throws ArgumentError Fs.copy_tree(src, dst)

            # force replaces entirely: stale files do not survive
            write(joinpath(dst, "stale.txt"), "stale")
            Fs.copy_tree(src, dst; force=true)
            @test !ispath(joinpath(dst, "stale.txt"))
            @test read(joinpath(dst, "a.jl"), String) == "a"

            # overlap guards
            @test_throws ArgumentError Fs.copy_tree(src, src)
            @test_throws ArgumentError Fs.copy_tree(src, joinpath(src, "inside"))
            @test_throws ArgumentError Fs.copy_tree(joinpath(src, "sub"), src; force=true)
            @test_throws ArgumentError Fs.copy_tree(joinpath(dir, "missing"), joinpath(dir, "x"))
            @test_throws ArgumentError Fs.copy_tree(src, joinpath(dir, "no-parent", "x"))

            # symlinks are copied as symlinks, modes preserved
            symlink(joinpath(src, "a.jl"), joinpath(src, "alink.jl"))
            chmod(joinpath(src, "a.jl"), 0o751)
            dst2 = joinpath(dir, "copy2")
            Fs.copy_tree(src, dst2)
            @test islink(joinpath(dst2, "alink.jl"))
            @test readlink(joinpath(dst2, "alink.jl")) == joinpath(src, "a.jl")
            @test (stat(joinpath(dst2, "a.jl")).mode & 0o7777) == 0o751

            # move: source gone, destination complete
            mv_dst = joinpath(dir, "moved")
            @test Fs.move_tree(dst2, mv_dst) == mv_dst
            @test !ispath(dst2)
            @test read(joinpath(mv_dst, "sub", "c.jl"), String) == "c"
            @test_throws ArgumentError Fs.move_tree(mv_dst, dst)  # dst exists
            Fs.move_tree(mv_dst, dst; force=true)
            @test !ispath(mv_dst)
            @test read(joinpath(dst, "a.jl"), String) == "a"

            # move_tree force=true restores destination if moving src fails
            ro_parent = joinpath(dir, "ro_src_parent")
            mkdir(ro_parent)
            ro_src = joinpath(ro_parent, "src_tree")
            mkdir(ro_src)
            write(joinpath(ro_src, "new.txt"), "new")
            keep_dst = joinpath(dir, "keep_dst")
            mkdir(keep_dst)
            write(joinpath(keep_dst, "precious.txt"), "keep")
            chmod(ro_parent, 0o555)
            try
                if ccall(:geteuid, UInt32, ()) != 0
                    @test_throws Exception Fs.move_tree(ro_src, keep_dst; force=true)
                    @test isdir(keep_dst)
                    @test read(joinpath(keep_dst, "precious.txt"), String) == "keep"
                end
            finally
                chmod(ro_parent, 0o755)
            end
        end
    end

    @testset "predicates and file_size" begin
        mktempdir() do dir
            f = joinpath(dir, "f.bin")
            Fs.write_bytes(f, UInt8[1, 2, 3, 4, 5])
            @test Fs.file_exists(f)
            @test !Fs.file_exists(dir)       # a directory is not a file
            @test !Fs.file_exists(joinpath(dir, "missing"))
            @test Fs.is_dir(dir)
            @test !Fs.is_dir(f)
            @test !Fs.is_dir(joinpath(dir, "missing"))
            @test Fs.file_size(f) == 5
            @test_throws ArgumentError Fs.file_size(dir)
            @test_throws ArgumentError Fs.file_size(joinpath(dir, "missing"))
        end
    end
end
