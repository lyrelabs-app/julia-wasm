#!/usr/bin/env julia
# recipes/whisk/build_whisk.jl
# Compiles SimonDanisch/Whisk.jl wasm64+JSPI runtime at any requested trim level:
#   safe | unsafe-warn | unsafe | no | full-compiler
using Pkg
using Dates

const ROOT_DIR = dirname(dirname(@__DIR__))
const OUT_DIR = ARGS[1]
const TRIM_LEVEL = get(ENV, "TRIM_LEVEL", "safe")
const OPT_LEVEL = get(ENV, "OPT_LEVEL", "O3")
const ABI_HASH = get(ENV, "ABI_HASH", "unknown")
const BUILD_SUBSTRATE = get(ENV, "WHISK_BUILD_SUBSTRATE", "0") == "1"
const BUNDLED_PACKAGES = filter(!isempty, split(get(ENV, "BUNDLED_PACKAGES", "")))
const ENABLE_COMPILER = TRIM_LEVEL == "full-compiler"

mkpath(OUT_DIR)
env_dir = joinpath(ROOT_DIR, "build-work", "envs", "whisk-$(VERSION)")
mkpath(env_dir)
Pkg.activate(env_dir)

if Base.find_package("Whisk") === nothing
    Pkg.add(url = "https://github.com/SimonDanisch/Whisk.jl")
end
for pkg in BUNDLED_PACKAGES
    if Base.find_package(pkg) === nothing
        Pkg.add(pkg)
    end
end
@eval using Whisk

if BUILD_SUBSTRATE
    substrate_script = joinpath(pkgdir(Whisk), "substrate", "build.jl")
    if isfile(substrate_script)
        @info "Building Whisk C runtime substrate for Julia $(VERSION) ..."
        run(`$(Base.julia_cmd()) $substrate_script`)
    else
        @warn "WHISK_BUILD_SUBSTRATE=1 requested, but $substrate_script not found; using default Whisk.build"
    end
end

const live = TRIM_LEVEL in ("no", "full-compiler")
const app = live ? Whisk.kernel() : joinpath(@__DIR__, "kernel_app.jl")
const exports = live ? ["whisk_eval", "malloc", "free"] : ["wasm_smoke"]
const entry = first(splitext(basename(app))) * ".wasm"

mktempdir() do work
    Whisk.build(app, work; exports, compiler = ENABLE_COMPILER,
        trim = live ? :no : Symbol(TRIM_LEVEL), jobs = Threads.nthreads(),
        optlevel = OPT_LEVEL == "Oz" ? 2 : parse(Int, OPT_LEVEL[2:end]))
    cp(joinpath(work, entry), joinpath(OUT_DIR, entry); force = true)
    if live
        archive = first(splitext(entry)) * ".tar"
        cp(joinpath(work, archive), joinpath(OUT_DIR, archive); force = true)
    end
end
cp(joinpath(pkgdir(Whisk), "LICENSE"), joinpath(OUT_DIR, "LICENSE.txt"); force = true)
cp(joinpath(pkgdir(Whisk), "js", "whisk.mjs"), joinpath(OUT_DIR, "whisk.mjs"); force = true)

open(joinpath(OUT_DIR, "profile-meta.json"), "w") do io
    write(io, """{
  "backend": "whisk",
  "compiler": "Whisk.jl",
  "juliaVersion": "$(VERSION)",
  "trim": "$(TRIM_LEVEL)",
  "optimize": "$(OPT_LEVEL)",
  "inBrowserCompiler": $(ENABLE_COMPILER ? "true" : "false"),
  "abiHash": "$(ABI_HASH)",
  "bundledPackages": [$(join(["\"$p\"" for p in BUNDLED_PACKAGES], ", "))],
  "entrypoint": "$(entry)",
  "builtAtUtc": "$(Dates.format(now(UTC), dateformat"yyyy-mm-ddTHH:MM:SSZ"))"
}
""")
end
