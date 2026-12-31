# Helper function demonstrating multi-file .jl workspace imports in julia-wasm
# Exact numerical counterpart to xoctave-wasm/content/pid_step.m
module PIDStep

export pid_step

@inline function pid_step(
    err::Float64,
    xi::Float64,
    xd::Float64,
    dt::Float64,
    kp::Float64,
    ki::Float64,
    kd::Float64,
    N::Float64,
)::NTuple{3, Float64}
    d_term = (N / (1.0 + N * dt)) * (kd * err - xd)
    u = kp * err + xi + d_term
    xi_next = xi + dt * ki * err
    xd_next = xd + dt * d_term
    return (u, xi_next, xd_next)
end

end # module PIDStep
