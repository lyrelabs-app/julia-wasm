# recipes/whisk/kernel_app.jl
# Full Julia C runtime kernel compiled via SimonDanisch/Whisk.jl (wasm64 + JSPI).
module JuliaWasmWhiskKernel

using LinearAlgebra
using SparseArrays
using Statistics
using Printf

const CONTENT_DIR = joinpath(dirname(dirname(@__DIR__)), "content")
for jlfile in (
    "01_linear_algebra.jl",
    "02_ode45_mass_spring.jl",
    "03_fft_spectrum.jl",
    "04_closed_loop_pid.jl",
    "05_autodiff_optim.jl",
)
    include(joinpath(CONTENT_DIR, jlfile))
end

const USER_MOD = Module(:UserWorkspace)

function eval_cell(src::String)::String
    io = IOBuffer()
    try
        expr = Meta.parseall(src)
        val = Core.eval(USER_MOD, expr)
        if val !== nothing
            show(IOContext(io, :limit => true, :displaysize => (24, 96)), MIME("text/plain"), val)
            println(io)
        end
    catch err
        println(io, "ERROR: ", sprint(showerror, err))
    end
    return String(take!(io))
end

Base.@ccallable function wasm_eval_cell(ptr::Ptr{UInt8}, len::Csize_t)::Cstring
    return Base.unsafe_convert(Cstring, eval_cell(unsafe_string(ptr, len)))
end

Base.@ccallable function wasm_smoke()::Cstring
    v = LinearAlgebraDemo.run_linear_algebra_smoke(Int32(40))
    out = @sprintf(
        "Solution x = [%.6f, %.6f, %.6f]\nResidual norm ||Ax - b|| = %.3e\nJULIA_SMOKE_OK",
        v[1], v[2], v[3], v[4]
    )
    return Base.unsafe_convert(Cstring, out)
end

end # module JuliaWasmWhiskKernel
