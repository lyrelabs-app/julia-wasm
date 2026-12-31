#!/usr/bin/env julia
# Native Julia differential oracle test suite for content/01..05.
using Test

const ROOT = dirname(@__DIR__)
for f in (
    "01_linear_algebra.jl",
    "02_ode45_mass_spring.jl",
    "03_fft_spectrum.jl",
    "04_closed_loop_pid.jl",
    "05_autodiff_optim.jl",
)
    include(joinpath(ROOT, "content", f))
end

@testset "julia-wasm content/ Numerical Oracle" begin
    @testset "01 Linear Algebra & Sparse" begin
        v = LinearAlgebraDemo.run_linear_algebra_smoke(Int32(40))
        @test isapprox(v[1], 4.9107142857; atol=1e-6)
        @test isapprox(v[2], 4.6428571429; atol=1e-6)
        @test isapprox(v[3], 3.6607142857; atol=1e-6)
        @test v[4] < 1e-12
        @test isapprox(v[5], 4.0 - sqrt(2.0); atol=1e-10)
        @test isapprox(v[7], 4.0 + sqrt(2.0); atol=1e-10)
        @test v[8] < 1e-11
    end

    @testset "02 ODE45 Mass-Spring-Damper" begin
        v = ODE45Demo.run_ode45_smoke()
        @test v[1] >= 15
        @test isapprox(v[3], 0.26281276; atol=1e-3)
    end

    @testset "03 FFT Spectrum" begin
        v = FFTDemo.run_fft_smoke(12.0, 1.5, 45.0, 0.8)
        @test v[1] < 1e-12
        @test isapprox(v[2], 12.0; atol=1e-9) && isapprox(v[3], 1.5; atol=1e-6)
        @test isapprox(v[4], 45.0; atol=1e-9) && isapprox(v[5], 0.8; atol=1e-6)
    end

    @testset "04 Multi-File PID + RK4" begin
        v = ClosedLoopPIDDemo.run_pid_smoke(12.0, 10.0, 3.5)
        @test isapprox(v[1], 1.0; atol=0.02)
    end

    @testset "05 Forward Autodiff" begin
        v = AutodiffOptimDemo.run_autodiff_smoke(0.5)
        @test abs(v[3]) < 1e-12
    end
end

println("JULIA_NATIVE_ORACLE_PASS")
