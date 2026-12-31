#!/usr/bin/env julia
# recipes/wasmgc/build_wasmgc.jl
# Compiles content/01..05 into compact WasmGC modules on Julia 1.13.6 / 1.14.0-rc2 / 1.13.4 / 1.12.7
# via JuliaWASM/WasmCodegen.jl (default) or GroupTherapyOrg/WasmTarget.jl,
# honoring TRIM_LEVEL (safe | unsafe-warn | unsafe) and Binaryen OPT_LEVEL (Oz | Os | O3 | O2 | O0).
using Pkg
using Dates

const ROOT_DIR = dirname(dirname(@__DIR__))
const OUT_DIR = ARGS[1]
const COMPILER = get(ENV, "WASM_COMPILER", "WasmCodegen")
const TRIM_LEVEL = get(ENV, "TRIM_LEVEL", "safe")
const OPT_LEVEL = get(ENV, "OPT_LEVEL", "Oz")
const ABI_HASH = get(ENV, "ABI_HASH", "unknown")

mkpath(OUT_DIR)

for jlfile in (
    "content/01_linear_algebra.jl",
    "content/02_ode45_mass_spring.jl",
    "content/03_fft_spectrum.jl",
    "content/04_closed_loop_pid.jl",
    "content/05_autodiff_optim.jl",
)
    Base.include(Main, joinpath(ROOT_DIR, jlfile))
end

env_dir = joinpath(ROOT_DIR, "build-work", "envs", "wasmgc-$(VERSION)")
mkpath(env_dir)
Pkg.activate(env_dir)

const TARGETS = [
    ("01_linear_algebra.wasm", Main.LinearAlgebraDemo.run_linear_algebra_smoke, Tuple{Int32}),
    ("02_ode45_mass_spring.wasm", Main.ODE45Demo.run_ode45_smoke, Tuple{}),
    ("03_fft_spectrum.wasm", Main.FFTDemo.run_fft_smoke, Tuple{Float64, Float64, Float64, Float64}),
    ("04_closed_loop_pid.wasm", Main.ClosedLoopPIDDemo.run_pid_smoke, Tuple{Float64, Float64, Float64}),
    ("05_autodiff_optim.wasm", Main.AutodiffOptimDemo.run_autodiff_smoke, Tuple{Float64}),
]

if COMPILER == "WasmCodegen"
    if Base.find_package("WasmCodegen") === nothing
        Pkg.add(url = "https://github.com/JuliaWASM/WasmCodegen.jl.git")
    end
    @eval using WasmCodegen
    # A WasmGC vector is opaque in JavaScript. Keep access in the originating module.
    result_length(values::Vector{Float64}) = Int32(length(values))
    result_at(values::Vector{Float64}, i::Int32) = values[i + 1]
    cfg = WasmCodegen.Config(host = :js, optimize = OPT_LEVEL == "O0" ? nothing : Cmd(["-" * OPT_LEVEL]))
    for (fname, fn, argtypes) in TARGETS
        out_wasm = joinpath(OUT_DIR, fname)
        @info "Compiling $(fname) via WasmCodegen.jl (Julia $(VERSION), trim=$(TRIM_LEVEL)) ..."
        entries = [
            WasmCodegen.Entry(fn, tuple(argtypes.parameters...)),
            WasmCodegen.Entry(result_length, (Vector{Float64},)),
            WasmCodegen.Entry(result_at, (Vector{Float64}, Int32)),
        ]
        write(out_wasm, WasmCodegen.compile(entries; config = cfg).bytes)
    end
    cp(joinpath(pkgdir(WasmCodegen), "js", "julia.mjs"), joinpath(OUT_DIR, "julia-host.mjs"); force = true)

else
    if Base.find_package("WasmTarget") === nothing
        Pkg.add("WasmTarget")
    end
    @eval using WasmTarget
    for (fname, fn, argtypes) in TARGETS
        out_wasm = joinpath(OUT_DIR, fname)
        @info "Compiling $(fname) via WasmTarget.jl (Julia $(VERSION), trim=$(TRIM_LEVEL)) ..."
        write(out_wasm, WasmTarget.compile_to_wasm(fn, argtypes))
    end
end

if COMPILER == "WasmTarget" && OPT_LEVEL != "O0" && Sys.which("wasm-opt") !== nothing
    opt_flag = "-" * OPT_LEVEL
    for (fname, _, _) in TARGETS
        wf = joinpath(OUT_DIR, fname)
        isfile(wf) || continue
        run(`wasm-opt $opt_flag --enable-gc --enable-exception-handling --enable-reference-types --enable-multivalue $wf -o $(wf).opt`)
        mv(wf * ".opt", wf; force = true)
    end
end

open(joinpath(OUT_DIR, "profile-meta.json"), "w") do io
    write(io, """{
  "backend": "$(COMPILER == "WasmTarget" ? "wasmtarget" : "wasmgc")",
  "compiler": "$(COMPILER).jl",
  "juliaVersion": "$(VERSION)",
  "trim": "$(TRIM_LEVEL)",
  "optimize": "$(OPT_LEVEL)",
  "inBrowserCompiler": false,
  "abiHash": "$(ABI_HASH)",
  "entrypoint": "01_linear_algebra.wasm",
  "builtAtUtc": "$(Dates.format(now(UTC), dateformat"yyyy-mm-ddTHH:MM:SSZ"))"
}
""")
end
