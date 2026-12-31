# 5. Forward-Mode Automatic Differentiation & Newton Optimization
# Showcases Julia multiple dispatch compiled cleanly across compact WasmGC & Whisk backends.
module AutodiffOptimDemo

export Dual, newton_minimize, run_autodiff_smoke

struct Dual{T<:Real} <: Real
    val::T
    der::T
end

Base.:+(a::Dual, b::Dual) = Dual(a.val + b.val, a.der + b.der)
Base.:-(a::Dual) = Dual(-a.val, -a.der)
Base.:-(a::Dual, b::Dual) = Dual(a.val - b.val, a.der - b.der)
Base.:*(a::Dual, b::Dual) = Dual(a.val * b.val, a.val * b.der + a.der * b.val)
Base.:/(a::Dual, b::Dual) = Dual(a.val / b.val, (a.der * b.val - a.val * b.der) / (b.val * b.val))
Base.:+(a::Dual, b::Real) = Dual(a.val + b, a.der)
Base.:+(a::Real, b::Dual) = Dual(a + b.val, b.der)
Base.:-(a::Dual, b::Real) = Dual(a.val - b, a.der)
Base.:-(a::Real, b::Dual) = Dual(a - b.val, -b.der)
Base.:*(a::Dual, b::Real) = Dual(a.val * b, a.der * b)
Base.:*(a::Real, b::Dual) = Dual(a * b.val, a * b.der)
Base.sin(a::Dual) = Dual(sin(a.val), cos(a.val) * a.der)
Base.cos(a::Dual) = Dual(cos(a.val), -sin(a.val) * a.der)
Base.exp(a::Dual) = (e = exp(a.val); Dual(e, e * a.der))

@inline objective(x) = (x - 1.75) * (x - 1.75) + 0.25 * cos(2.0 * x) + 0.1 * exp(-x)

function newton_minimize(x0::Float64, max_iters::Int)::NTuple{3, Float64}
    x = x0
    yd = objective(Dual(Dual(x, 1.0), Dual(1.0, 0.0)))
    fval, g, h = yd.val.val, yd.val.der, yd.der.der
    for _ in 1:max_iters
        abs(g) < 1e-13 && break
        x -= g / max(h, 1e-6)
        yd = objective(Dual(Dual(x, 1.0), Dual(1.0, 0.0)))
        fval, g, h = yd.val.val, yd.val.der, yd.der.der
    end
    return (x, fval, g)
end

function run_autodiff_smoke(x0::Float64)::Vector{Float64}
    x_star, f_star, g_star = newton_minimize(x0, 30)
    return Float64[x_star, f_star, g_star]
end

end # module AutodiffOptimDemo
