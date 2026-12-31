#!/usr/bin/env julia
# server/pkg_server.jl
# Optional multi-ABI variable package compile & cache server for julia-wasm.
using Dates
using HTTP
using JSON3
using SHA

const HOST = get(ENV, "PKG_SERVER_HOST", "127.0.0.1")
const PORT = parse(Int, get(ENV, "PKG_SERVER_PORT", "8787"))
const CACHE_DIR = abspath(get(ENV, "PKG_CACHE_DIR", joinpath(dirname(@__DIR__), "pkg-cache")))
const CATALOG_PATH = get(ENV, "JULIA_CATALOG_JSON", "")
const CORS_ORIGIN = get(ENV, "PKG_CORS_ORIGIN", "*")
const AUTH_TOKEN = get(ENV, "PKG_AUTH_TOKEN", "")
const ALLOWLIST = Set(filter(!isempty, split(get(ENV, "PKG_ALLOWLIST", ""), ',')))

mkpath(CACHE_DIR)
const BUILD_LOCK = ReentrantLock()

function load_supported_profiles()
    if !isempty(CATALOG_PATH) && isfile(CATALOG_PATH)
        cat = JSON3.read(read(CATALOG_PATH, String))
        return [Dict{String, Any}(string(k) => v for (k, v) in pairs(p)) for p in cat.profiles if get(p, :supportsDynamicPkgServer, true)]
    end
    return [
        Dict("id" => "wasmgc-1_13_6-safe-Oz", "backend" => "wasmgc", "juliaVersion" => "1.13.6", "trim" => "safe", "abiHash" => bytes2hex(sha256("backend=wasmgc|julia=1.13.6|trim=safe"))[1:16]),
        Dict("id" => "whisk-1_13_4-full-compiler-O2", "backend" => "whisk", "juliaVersion" => "1.13.4", "trim" => "full-compiler", "abiHash" => bytes2hex(sha256("backend=whisk|julia=1.13.4|trim=full-compiler"))[1:16]),
    ]
end

const PROFILES = load_supported_profiles()
const PROFILES_BY_ABI = Dict(String(p["abiHash"]) => p for p in PROFILES)

function base_headers(ct::String = "application/json")
    return [
        "Content-Type" => ct,
        "Access-Control-Allow-Origin" => CORS_ORIGIN,
        "Access-Control-Allow-Methods" => "GET, POST, OPTIONS",
        "Access-Control-Allow-Headers" => "Content-Type, Authorization, X-Julia-ABI",
        "Cross-Origin-Resource-Policy" => "cross-origin",
        "Cache-Control" => "no-cache",
    ]
end

is_authorized(req) = isempty(AUTH_TOKEN) || HTTP.header(req, "Authorization", "") == "Bearer $(AUTH_TOKEN)"
valid_pkg_name(name) = occursin(r"^[A-Za-z][A-Za-z0-9_]{0,63}$", name)

function router(req::HTTP.Request)
    req.method == "OPTIONS" && return HTTP.Response(204, base_headers("text/plain"))
    target = split(req.target, '?')[1]

    if req.method == "GET" && target == "/v1/info"
        return HTTP.Response(200, base_headers(), JSON3.write(Dict(
            "service" => "julia-wasm-pkg-server",
            "protocolVersion" => 2,
            "authRequired" => !isempty(AUTH_TOKEN),
            "allowlist" => sort(collect(ALLOWLIST)),
            "profiles" => PROFILES,
        )))
    end

    !is_authorized(req) && return HTTP.Response(401, base_headers(), JSON3.write(Dict("error" => "Unauthorized")))

    if req.method == "POST" && target == "/v1/packages/compile"
        client_abi = HTTP.header(req, "X-Julia-ABI", "")
        if !haskey(PROFILES_BY_ABI, client_abi)
            return HTTP.Response(409, base_headers(), JSON3.write(Dict(
                "error" => "Unsupported ABI hash on this server",
                "clientAbi" => client_abi,
                "supportedAbis" => collect(keys(PROFILES_BY_ABI)),
            )))
        end
        body = JSON3.read(String(req.body))
        name = String(get(body, :name, ""))
        version = String(get(body, :version, ""))
        !valid_pkg_name(name) && return HTTP.Response(400, base_headers(), JSON3.write(Dict("error" => "Invalid package name")))
        !isempty(ALLOWLIST) && !(name in ALLOWLIST) && return HTTP.Response(403, base_headers(), JSON3.write(Dict("error" => "Package not allowlisted")))

        prof = PROFILES_BY_ABI[client_abi]
        key = "$(name)-$(isempty(version) ? "latest" : version)-$(client_abi)"
        wasm_file = "$(key).wasm"
        wasm_path = joinpath(CACHE_DIR, wasm_file)
        meta_path = joinpath(CACHE_DIR, "$(key).meta.json")

        lock(BUILD_LOCK) do
            if isfile(wasm_path) && isfile(meta_path)
                return HTTP.Response(200, base_headers(), read(meta_path, String))
            end
            jver = String(prof["juliaVersion"])
            backend = String(prof["backend"])
            trim = String(prof["trim"])
            env_dir = joinpath(CACHE_DIR, "envs", key)
            mkpath(env_dir)
            cmd = Sys.which("juliaup") !== nothing ? `julia +$jver` : `julia`
            pkg_add_expr = isempty(version) ? repr(name) : "Pkg.PackageSpec(name=$(repr(name)), version=$(repr(version)))"
            script = """
            using Pkg, SHA
            Pkg.activate($(repr(env_dir)))
            Pkg.add($(pkg_add_expr))
            if $(repr(backend)) == "whisk"
                Pkg.add(url="https://github.com/SimonDanisch/Whisk.jl")
                using Whisk
                stub = joinpath($(repr(env_dir)), "entry.jl")
                write(stub, "using $(name)\nBase.@ccallable __pkg_init_$(name)()::Cint = Cint(0)\n")
                out = joinpath($(repr(env_dir)), "out"); mkpath(out)
                Whisk.build(stub, out; exports=["__pkg_init_$(name)"])
                cp(first(filter(f -> endswith(f, ".wasm"), readdir(out; join=true))), $(repr(wasm_path)); force=true)
            else
                Pkg.add(url="https://github.com/JuliaWASM/WasmCodegen.jl.git")
                using WasmCodegen
                @eval using $(Symbol(name))
                _init() = Int32(0)
                WasmCodegen.compile($(repr(wasm_path)), _init, Tuple{})
            end
            """
            run(`$cmd -e $script`)
            bytes = read(wasm_path)
            meta = Dict(
                "name" => name,
                "version" => isempty(version) ? "latest" : version,
                "backend" => backend,
                "juliaVersion" => jver,
                "trim" => trim,
                "abiHash" => client_abi,
                "file" => wasm_file,
                "artifactUrl" => "/v1/artifacts/$(wasm_file)",
                "bytes" => length(bytes),
                "sha256" => bytes2hex(sha256(bytes)),
            )
            write(meta_path, JSON3.write(meta))
            return HTTP.Response(200, base_headers(), JSON3.write(meta))
        end
    end

    if req.method == "GET" && startswith(target, "/v1/artifacts/")
        fname = basename(target)
        fpath = joinpath(CACHE_DIR, fname)
        (!endswith(fname, ".wasm") || !isfile(fpath)) && return HTTP.Response(404, base_headers(), JSON3.write(Dict("error" => "Not found")))
        return HTTP.Response(200, base_headers("application/wasm"), read(fpath))
    end

    return HTTP.Response(404, base_headers(), JSON3.write(Dict("error" => "Not found")))
end

@info "julia-wasm Variable Package Server listening on http://$(HOST):$(PORT) ($(length(PROFILES)) ABI profiles)"
HTTP.serve(router, HOST, PORT)
