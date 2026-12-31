# 1. Linear Algebra, Sparse Solvers & Runtime Diagnostics
# Exact numerical counterpart to xoctave-wasm/content/01_linear_algebra.ipynb
module LinearAlgebraDemo

export dense_solve, jacobi_eigenvalues_3x3, sparse_tridiag_solve, run_linear_algebra_smoke

function dense_solve(A_in::Matrix{Float64}, b_in::Vector{Float64})::Vector{Float64}
    n = length(b_in)
    A = copy(A_in)
    b = copy(b_in)
    @inbounds for k in 1:n
        piv = k
        maxv = abs(A[k, k])
        for i in (k + 1):n
            v = abs(A[i, k])
            if v > maxv
                maxv = v
                piv = i
            end
        end
        if piv != k
            for j in k:n
                A[k, j], A[piv, j] = A[piv, j], A[k, j]
            end
            b[k], b[piv] = b[piv], b[k]
        end
        akk = A[k, k]
        for i in (k + 1):n
            factor = A[i, k] / akk
            A[i, k] = 0.0
            for j in (k + 1):n
                A[i, j] -= factor * A[k, j]
            end
            b[i] -= factor * b[k]
        end
    end
    x = Vector{Float64}(undef, n)
    @inbounds for i in n:-1:1
        s = b[i]
        for j in (i + 1):n
            s -= A[i, j] * x[j]
        end
        x[i] = s / A[i, i]
    end
    return x
end

function jacobi_eigenvalues_3x3(A_in::Matrix{Float64})::Vector{Float64}
    A = copy(A_in)
    n = 3
    for _ in 1:40
        p, q = 1, 2
        maxv = abs(A[1, 2])
        for i in 1:(n - 1), j in (i + 1):n
            v = abs(A[i, j])
            if v > maxv
                maxv = v
                p, q = i, j
            end
        end
        maxv < 1e-14 && break
        tau = (A[q, q] - A[p, p]) / (2.0 * A[p, q])
        t = tau >= 0.0 ? 1.0 / (tau + sqrt(1.0 + tau * tau)) : -1.0 / (-tau + sqrt(1.0 + tau * tau))
        c = 1.0 / sqrt(1.0 + t * t)
        s = t * c
        app, aqq, apq = A[p, p], A[q, q], A[p, q]
        A[p, p] = app - t * apq
        A[q, q] = aqq + t * apq
        A[p, q] = 0.0
        A[q, p] = 0.0
        for r in 1:n
            if r != p && r != q
                arp, arq = A[r, p], A[r, q]
                A[r, p] = c * arp - s * arq
                A[p, r] = A[r, p]
                A[r, q] = s * arp + c * arq
                A[q, r] = A[r, q]
            end
        end
    end
    ev = [A[1, 1], A[2, 2], A[3, 3]]
    sort!(ev)
    return ev
end

function sparse_tridiag_solve(n::Int)::Tuple{Float64, Float64}
    c_prime = Vector{Float64}(undef, n)
    d_prime = Vector{Float64}(undef, n)
    @inbounds begin
        c_prime[1] = -0.5
        d_prime[1] = 0.5
        for i in 2:n
            denom = 2.0 + c_prime[i - 1]
            c_prime[i] = (i < n) ? (-1.0 / denom) : 0.0
            d_prime[i] = (1.0 + d_prime[i - 1]) / denom
        end
        x = Vector{Float64}(undef, n)
        x[n] = d_prime[n]
        for i in (n - 1):-1:1
            x[i] = d_prime[i] - c_prime[i] * x[i + 1]
        end
        res2 = 0.0
        for i in 1:n
            lx = 2.0 * x[i] - (i > 1 ? x[i - 1] : 0.0) - (i < n ? x[i + 1] : 0.0)
            diff = lx - 1.0
            res2 += diff * diff
        end
        lam_min = 2.0 - 2.0 * cos(pi / Float64(n + 1))
        return (sqrt(res2), lam_min)
    end
end

function run_linear_algebra_smoke(n_sparse::Int32)::Vector{Float64}
    A = [4.0 -1.0 0.0; -1.0 4.0 -1.0; 0.0 -1.0 4.0]
    b = [15.0, 10.0, 10.0]
    x = dense_solve(A, b)
    r = A * x - b
    res = sqrt(r[1]^2 + r[2]^2 + r[3]^2)
    ev = jacobi_eigenvalues_3x3(A)
    sp_res, lam_min = sparse_tridiag_solve(Int(n_sparse))
    return Float64[x[1], x[2], x[3], res, ev[1], ev[2], ev[3], sp_res, lam_min]
end

end # module LinearAlgebraDemo
