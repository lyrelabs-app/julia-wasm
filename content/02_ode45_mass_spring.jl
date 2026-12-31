# 2. Continuous ODE45 Mass-Spring-Damper & Plotting
# Exact numerical counterpart to xoctave-wasm/content/02_ode45_mass_spring.ipynb
# Integrates y'' + 1.2 y' + 4 y = 1 on [0, 5] from rest (steady state = 0.25).
module ODE45Demo

export integrate_mass_spring, run_ode45_smoke

@inline function rhs(y1::Float64, y2::Float64, c::Float64, k::Float64, f0::Float64)::NTuple{2, Float64}
    return (y2, -k * y1 - c * y2 + f0)
end

function integrate_mass_spring(t_end::Float64, c::Float64, k::Float64, f0::Float64, tol::Float64)::Vector{Float64}
    t, y1, y2, h = 0.0, 0.0, 0.0, 0.05
    out = Float64[t, y1, y2]
    while t < t_end
        if t + h > t_end
            h = t_end - t
        end
        k1_1, k1_2 = rhs(y1, y2, c, k, f0)
        k2_1, k2_2 = rhs(y1 + h * (1/5) * k1_1, y2 + h * (1/5) * k1_2, c, k, f0)
        k3_1, k3_2 = rhs(y1 + h * ((3/40) * k1_1 + (9/40) * k2_1), y2 + h * ((3/40) * k1_2 + (9/40) * k2_2), c, k, f0)
        k4_1, k4_2 = rhs(
            y1 + h * ((44/45) * k1_1 - (56/15) * k2_1 + (32/9) * k3_1),
            y2 + h * ((44/45) * k1_2 - (56/15) * k2_2 + (32/9) * k3_2),
            c, k, f0,
        )
        k5_1, k5_2 = rhs(
            y1 + h * ((19372/6561) * k1_1 - (25360/2187) * k2_1 + (64448/6561) * k3_1 - (212/729) * k4_1),
            y2 + h * ((19372/6561) * k1_2 - (25360/2187) * k2_2 + (64448/6561) * k3_2 - (212/729) * k4_2),
            c, k, f0,
        )
        k6_1, k6_2 = rhs(
            y1 + h * ((9017/3168) * k1_1 - (355/33) * k2_1 + (46732/5247) * k3_1 + (49/176) * k4_1 - (5103/18656) * k5_1),
            y2 + h * ((9017/3168) * k1_2 - (355/33) * k2_2 + (46732/5247) * k3_2 + (49/176) * k4_2 - (5103/18656) * k5_2),
            c, k, f0,
        )
        yn1 = y1 + h * ((35/384) * k1_1 + (500/1113) * k3_1 + (125/192) * k4_1 - (2187/6784) * k5_1 + (11/84) * k6_1)
        yn2 = y2 + h * ((35/384) * k1_2 + (500/1113) * k3_2 + (125/192) * k4_2 - (2187/6784) * k5_2 + (11/84) * k6_2)
        k7_1, k7_2 = rhs(yn1, yn2, c, k, f0)
        e1 = h * ((71/57600) * k1_1 - (71/16695) * k3_1 + (71/1920) * k4_1 - (17253/339200) * k5_1 + (22/525) * k6_1 - (1/40) * k7_1)
        e2 = h * ((71/57600) * k1_2 - (71/16695) * k3_2 + (71/1920) * k4_2 - (17253/339200) * k5_2 + (22/525) * k6_2 - (1/40) * k7_2)
        err = max(abs(e1), abs(e2))
        if err <= tol || h <= 1e-6
            t += h
            y1, y2 = yn1, yn2
            push!(out, t, y1, y2)
        end
        scale = err == 0.0 ? 2.0 : clamp(0.9 * (tol / err)^0.2, 0.2, 2.5)
        h = clamp(h * scale, 1e-6, 0.25)
    end
    return out
end

function run_ode45_smoke()::Vector{Float64}
    traj = integrate_mass_spring(5.0, 1.2, 4.0, 1.0, 1e-7)
    npts = div(length(traj), 3)
    return Float64[Float64(npts), traj[end - 2], traj[end - 1], traj[end]]
end

end # module ODE45Demo
