using FormerHorse
using Test

@testset "FormerHorse" begin
    include("test_proc.jl")
    include("test_sock.jl")
    include("test_fs.jl")
    include("test_text.jl")
    include("test_json.jl")
    include("test_http.jl")
    include("test_cli.jl")
    include("test_log.jl")
end
