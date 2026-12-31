# 3. Spectral Analysis (Radix-2 FFT & Inverse FFT)
# Exact numerical counterpart to xoctave-wasm/content/03_fft_spectrum.ipynb
# Recovers 12 Hz (amp 1.5) and 45 Hz (amp 0.8) from Fs=256, N=256 dual-tone signal.
module FFTDemo

export fft_radix2!, ifft_radix2!, run_fft_smoke

function bitreverse_permute!(re::Vector{Float64}, im::Vector{Float64})
    n = length(re)
    j = 1
    @inbounds for i in 1:n
        if i < j
            re[i], re[j] = re[j], re[i]
            im[i], im[j] = im[j], im[i]
        end
        m = n >> 1
        while m >= 1 && j > m
            j -= m
            m >>= 1
        end
        j += m
    end
end

function fft_core!(re::Vector{Float64}, im::Vector{Float64}, inverse::Bool)
    n = length(re)
    bitreverse_permute!(re, im)
    sign = inverse ? 1.0 : -1.0
    len = 2
    @inbounds while len <= n
        half = len >> 1
        ang = sign * (2.0 * pi / Float64(len))
        wlen_r, wlen_i = cos(ang), sin(ang)
        i = 1
        while i <= n
            wr, wi = 1.0, 0.0
            for j in 0:(half - 1)
                u_r, u_i = re[i + j], im[i + j]
                vr = re[i + j + half] * wr - im[i + j + half] * wi
                vi = re[i + j + half] * wi + im[i + j + half] * wr
                re[i + j] = u_r + vr
                im[i + j] = u_i + vi
                re[i + j + half] = u_r - vr
                im[i + j + half] = u_i - vi
                nwr = wr * wlen_r - wi * wlen_i
                wi = wr * wlen_i + wi * wlen_r
                wr = nwr
            end
            i += len
        end
        len <<= 1
    end
    if inverse
        inv_n = 1.0 / Float64(n)
        @inbounds for i in 1:n
            re[i] *= inv_n
            im[i] *= inv_n
        end
    end
end

fft_radix2!(re::Vector{Float64}, im::Vector{Float64}) = fft_core!(re, im, false)
ifft_radix2!(re::Vector{Float64}, im::Vector{Float64}) = fft_core!(re, im, true)

function run_fft_smoke(f1_hz::Float64, a1::Float64, f2_hz::Float64, a2::Float64)::Vector{Float64}
    N = 256
    Fs = 256.0
    x = [a1 * sin(2.0 * pi * f1_hz * (k / Fs)) + a2 * cos(2.0 * pi * f2_hz * (k / Fs)) for k in 0:(N - 1)]
    re, im = copy(x), zeros(Float64, N)
    fft_radix2!(re, im)

    half = div(N, 2)
    amps = [hypot(re[k], im[k]) / Float64(half) for k in 1:half]

    re_rt, im_rt = copy(re), copy(im)
    ifft_radix2!(re_rt, im_rt)
    max_err = maximum(abs.(re_rt .- x))

    idx1, idx2 = 1, 2
    if amps[idx2] > amps[idx1]
        idx1, idx2 = idx2, idx1
    end
    @inbounds for k in 3:half
        if amps[k] > amps[idx1]
            idx2, idx1 = idx1, k
        elseif amps[k] > amps[idx2]
            idx2 = k
        end
    end
    return Float64[max_err, Float64(idx1 - 1) * (Fs / N), amps[idx1], Float64(idx2 - 1) * (Fs / N), amps[idx2]]
end

end # module FFTDemo
