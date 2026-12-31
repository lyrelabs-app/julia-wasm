# 4. Multi-File Closed-Loop PID + RK4 Plant
# Exact numerical counterpart to xoctave-wasm/content/04_closed_loop_pid.ipynb
module ClosedLoopPIDDemo

include("pid_step.jl")
using .PIDStep: pid_step

export simulate_closed_loop_pid, run_pid_smoke

@inline plant_rhs(s1::Float64, s2::Float64, u::Float64) = (s2, -4.0 * s1 - 1.2 * s2 + u)

function simulate_closed_loop_pid(kp::Float64, ki::Float64, kd::Float64, Nfilt::Float64, nsteps::Int)::Vector{Float64}
    dt = 0.01
    x1, x2, xi, xd = 0.0, 0.0, 0.0, 0.0
    y_hist = Vector{Float64}(undef, nsteps + 1)
    y_hist[1] = x1
    @inbounds for k in 1:nsteps
        u, xi, xd = pid_step(1.0 - x1, xi, xd, dt, kp, ki, kd, Nfilt)
        k1_1, k1_2 = plant_rhs(x1, x2, u)
        k2_1, k2_2 = plant_rhs(x1 + 0.5 * dt * k1_1, x2 + 0.5 * dt * k1_2, u)
        k3_1, k3_2 = plant_rhs(x1 + 0.5 * dt * k2_1, x2 + 0.5 * dt * k2_2, u)
        k4_1, k4_2 = plant_rhs(x1 + dt * k3_1, x2 + dt * k3_2, u)
        x1 += (dt / 6.0) * (k1_1 + 2.0 * k2_1 + 2.0 * k3_1 + k4_1)
        x2 += (dt / 6.0) * (k1_2 + 2.0 * k2_2 + 2.0 * k3_2 + k4_2)
        y_hist[k + 1] = x1
    end
    return y_hist
end

function run_pid_smoke(kp::Float64, ki::Float64, kd::Float64)::Vector{Float64}
    y = simulate_closed_loop_pid(kp, ki, kd, 50.0, 500)
    ymax = maximum(y)
    return Float64[y[end], (ymax - 1.0) * 100.0, ymax]
end

end # module ClosedLoopPIDDemo
