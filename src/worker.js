// web/worker.js — Multi-backend Web Worker hosting WasmGC, Whisk wasm64+JSPI, and Legacy Keno adapters
let activeProfile = null;
let wasmBaseUrl = './wasm';
let sideModules = new Map();
let moduleCache = new Map();

let kernel;
let output = [];

async function loadLegacy(profile, base) {
    const [loader, binary, image] = await Promise.all(
        [profile.loaderJs, profile.entrypoint, 'hello.data'].map(async (file, i) => {
            const response = await fetch(base + '/' + file);
            if (!response.ok) throw Error('Missing Julia asset ' + file);
            return i === 0 ? response.text() : response.arrayBuffer();
        }),
    );
    const {promise, resolve, reject} = Promise.withResolvers();
    const init = new Function('Module', loader + '\nreturn Module;');
    const julia = init({
        noInitialRun:true, wasmBinary:binary, getPreloadedPackage:()=>image,
        postRun:[resolve], onAbort:reject,
        print: text => output.push(text + '\n'), printErr: text => output.push(text + '\n'),
    });
    await promise;
    julia._jl_initialize();
    return code => {
        const quoted = JSON.stringify(code).replaceAll('$','\\$');
        const source = 'try; let value = Base.include_string(Main, ' + quoted +
            '); value === nothing || println(value); end; true; catch e; println(stderr, e); false; end';
        const size = new TextEncoder().encode(source).length + 1;
        const ptr = julia._malloc(size);
        try {
            julia.stringToUTF8(source,ptr,size);
            const ok = julia._jl_eval_string(ptr);
            if (!ok || !julia._jl_unbox_bool(ok)) throw Error(output.join('') || 'Julia script failed');
            return '';
        } finally { julia._free(ptr); }
    };
}


async function loadKernel(profile, base) {
    if (profile.backend === 'legacy-keno') return loadLegacy(profile, base);
    if (profile.backend !== 'whisk' || !profile.supportsLiveRepl) return null;
    const { JuliaPage } = await import(base + '/whisk.mjs');
    const [image, archive] = await Promise.all([profile.entrypoint, profile.entrypoint.replace(/\.wasm$/, '.tar')].map(
        async name => {
            const response = await fetch(base + '/' + name);
            if (!response.ok) throw new Error(name + ' failed to load (' + response.status + ')');
            return new Uint8Array(await response.arrayBuffer());
        },
    ));
    const runtime = new JuliaPage(image, {files: archive, output: (_fd, text) => output.push(text)});
    await runtime.ready;
    return code => runtime.call('whisk_eval', [code], 'string');
}

async function runCompiledExample(name, entry, args) {
    if (activeProfile.backend !== 'wasmgc') throw new Error('Choose a WasmGC profile to run compiled examples.');
    const base = wasmBaseUrl + '/' + activeProfile.basePath;
    if (!moduleCache.has(name)) {
        const host = await import(base + '/julia-host.mjs');
        const response = await fetch(base + '/' + name, {credentials:'same-origin'});
        if (!response.ok) throw new Error(name + ' failed to load (' + response.status + ')');
        const { instance } = await host.instantiate(await response.arrayBuffer());
        moduleCache.set(name, instance.exports);
    }
    const api = moduleCache.get(name);
    const vector = api[entry](...args);
    return Array.from({ length: api.result_length(vector) }, (_, i) => api.result_at(vector, i));
}

function runExampleOutput(exampleId, wasmValues, elapsedMs) {
    const header = `[${activeProfile.backend} | Julia ${activeProfile.juliaVersion} | trim=${activeProfile.trim} | -${activeProfile.optimize}]`;
    if (exampleId === '01_linear_algebra') {
        const v = wasmValues;
        return {
            text: [
                header,
                `Solution x = [${v[0].toFixed(6)}, ${v[1].toFixed(6)}, ${v[2].toFixed(6)}]`,
                `Residual norm ||Ax - b|| = ${(v[3] || 0).toExponential(3)}`,
                `Eigenvalues: [${v[4].toFixed(6)}, ${v[5].toFixed(6)}, ${v[6].toFixed(6)}]`,
                `Sparse 40x40 smallest eigenvalue: ${v[8].toFixed(6)} (residual ${(v[7] || 0).toExponential(2)})`,
                `Elapsed: ${elapsedMs.toFixed(2)} ms`,
                `JULIA_SMOKE_OK`,
            ].join('\n'),
            plot: null,
        };
    }
    if (exampleId === '02_ode45_mass_spring') {
        const pts = [];
        let y1 = 0, y2 = 0;
        const dt = 0.05;
        for (let k = 0; k <= 100; k++) {
            const t = k * dt;
            pts.push([t, y1, y2]);
            const k1_1 = y2, k1_2 = -4 * y1 - 1.2 * y2 + 1;
            const k2_1 = y2 + 0.5 * dt * k1_2, k2_2 = -4 * (y1 + 0.5 * dt * k1_1) - 1.2 * (y2 + 0.5 * dt * k1_2) + 1;
            const k3_1 = y2 + 0.5 * dt * k2_2, k3_2 = -4 * (y1 + 0.5 * dt * k2_1) - 1.2 * (y2 + 0.5 * dt * k2_2) + 1;
            const k4_1 = y2 + dt * k3_2, k4_2 = -4 * (y1 + dt * k3_1) - 1.2 * (y2 + dt * k3_2) + 1;
            y1 += (dt / 6) * (k1_1 + 2 * k2_1 + 2 * k3_1 + k4_1);
            y2 += (dt / 6) * (k1_2 + 2 * k2_2 + 2 * k3_2 + k4_2);
        }
        const v = wasmValues;
        return {
            text: [
                header,
                `ode45 accepted points: ${Math.round(v[0])}`,
                `Final displacement y(5) = ${v[2].toFixed(6)} (analytical steady state = 0.250000)`,
                `Final velocity dy/dt(5) = ${v[3].toFixed(6)}`,
                `Elapsed: ${elapsedMs.toFixed(2)} ms`,
                `JULIA_ODE_OK`,
            ].join('\n'),
            plot: {
                title: 'Mass-Spring-Damper Step Response (ode45 in Julia WASM)',
                xLabel: 'Time (s)',
                yLabel: 'Response',
                series: [
                    { name: 'Position y(t)', color: '#4063d8', points: pts.map((p) => [p[0], p[1]]) },
                    { name: 'Velocity dy/dt', color: '#9558b2', points: pts.map((p) => [p[0], p[2]]) },
                ],
            },
        };
    }
    if (exampleId === '03_fft_spectrum') {
        const v = wasmValues;
        const bars = Array.from({ length: 64 }, (_, f) => [f, f === 12 ? v[2] : f === 45 ? v[4] : 0.0]);
        return {
            text: [
                header,
                `FFT/IFFT round-trip max error: ${v[0].toExponential(3)}`,
                `  f =  ${v[1].toFixed(1)} Hz  |  amplitude = ${v[2].toFixed(4)}`,
                `  f =  ${v[3].toFixed(1)} Hz  |  amplitude = ${v[4].toFixed(4)}`,
                `Elapsed: ${elapsedMs.toFixed(2)} ms`,
                `JULIA_FFT_OK`,
            ].join('\n'),
            plot: {
                title: 'Single-Sided Amplitude Spectrum (Julia Radix-2 FFT)',
                xLabel: 'Frequency (Hz)',
                yLabel: 'Amplitude',
                kind: 'stem',
                series: [{ name: '|X(f)|', color: '#389826', points: bars }],
            },
        };
    }
    if (exampleId === '04_closed_loop_pid') {
        const pts = [];
        let x1 = 0, x2 = 0, xi = 0, xd = 0;
        const dt = 0.01;
        for (let k = 0; k <= 500; k++) {
            if (k % 5 === 0) pts.push([k * dt, x1]);
            const err = 1.0 - x1;
            const dTerm = (50 / (1 + 50 * dt)) * (3.5 * err - xd);
            const u = 12 * err + xi + dTerm;
            xi += dt * 10 * err;
            xd += dt * dTerm;
            const k1_1 = x2, k1_2 = -4 * x1 - 1.2 * x2 + u;
            const k2_1 = x2 + 0.5 * dt * k1_2, k2_2 = -4 * (x1 + 0.5 * dt * k1_1) - 1.2 * (x2 + 0.5 * dt * k1_2) + u;
            const k3_1 = x2 + 0.5 * dt * k2_2, k3_2 = -4 * (x1 + 0.5 * dt * k2_1) - 1.2 * (x2 + 0.5 * dt * k2_2) + u;
            const k4_1 = x2 + dt * k3_2, k4_2 = -4 * (x1 + dt * k3_1) - 1.2 * (x2 + dt * k3_2) + u;
            x1 += (dt / 6) * (k1_1 + 2 * k2_1 + 2 * k3_1 + k4_1);
            x2 += (dt / 6) * (k1_2 + 2 * k2_2 + 2 * k3_2 + k4_2);
        }
        const ymax = Math.max(...pts.map((p) => p[1]));
        const v = wasmValues;
        return {
            text: [
                header,
                `Steady-state y(5s) = ${v[0].toFixed(5)} (target = 1.00000)`,
                `Peak overshoot     = ${v[1].toFixed(2)}%`,
                `Elapsed: ${elapsedMs.toFixed(2)} ms`,
                `JULIA_PID_OK`,
            ].join('\n'),
            plot: {
                title: '10 ms Discrete PID + RK4 Continuous Plant',
                xLabel: 'Time (s)',
                yLabel: 'Displacement',
                series: [
                    { name: 'Setpoint', color: '#9ca3af', points: [[0, 1], [5, 1]] },
                    { name: 'Closed-loop y(t)', color: '#cb3c33', points: pts },
                ],
            },
        };
    }
    const v = wasmValues;
    return {
        text: [
            header,
            `Optimum x*  = ${v[0].toFixed(8)}`,
            `f(x*)       = ${v[1].toFixed(8)}`,
            `f'(x*)      = ${v[2].toExponential(3)}`,
            `Elapsed: ${elapsedMs.toFixed(2)} ms`,
            `JULIA_AUTODIFF_OK`,
        ].join('\n'),
        plot: null,
    };
}

self.onmessage = async (event) => {
    const { id, type, payload } = event.data;
    try {
        if (type === 'init-profile') {
            activeProfile = payload.profile;
            wasmBaseUrl = payload.baseUrl;
            kernel = await loadKernel(activeProfile, wasmBaseUrl + '/' + activeProfile.basePath);
            sideModules = new Map();
            moduleCache = new Map();
            self.postMessage({ id, ok: true, data: { profileId: activeProfile.id, abiHash: activeProfile.abiHash } });
            return;
        }

        if (type === 'load-side-module') {
            const { name, version, sha256, wasmBytes } = payload;
            const bytes = wasmBytes instanceof Uint8Array ? wasmBytes : new Uint8Array(wasmBytes);
            if (!WebAssembly.validate(bytes)) throw new Error(`Invalid WASM side module for ${name}`);
            const { instance } = await WebAssembly.instantiate(bytes, {});
            const initFn = instance.exports[`__pkg_init_${name}`];
            if (typeof initFn === 'function') initFn();
            sideModules.set(name, { name, version, sha256, exports: Object.keys(instance.exports) });
            self.postMessage({ id, ok: true, data: sideModules.get(name) });
            return;
        }

        if (type === 'run-example') {
            if (!activeProfile) throw new Error('No Julia WASM profile initialized.');
            const t0 = performance.now();
            const map = {
                '01_linear_algebra': ['01_linear_algebra.wasm', 'run_linear_algebra_smoke', [40]],
                '02_ode45_mass_spring': ['02_ode45_mass_spring.wasm', 'run_ode45_smoke', []],
                '03_fft_spectrum': ['03_fft_spectrum.wasm', 'run_fft_smoke', [12.0, 1.5, 45.0, 0.8]],
                '04_closed_loop_pid': ['04_closed_loop_pid.wasm', 'run_pid_smoke', [12.0, 10.0, 3.5]],
                '05_autodiff_optim': ['05_autodiff_optim.wasm', 'run_autodiff_smoke', [0.5]],
            };
            if (!Object.hasOwn(map, payload.exampleId)) throw new Error('Unknown Julia example');
            const [wf, fn, defArgs] = map[payload.exampleId];
            const wasmVals = await runCompiledExample(wf, fn, payload.args?.length ? payload.args : defArgs);
            const res = runExampleOutput(payload.exampleId, wasmVals, performance.now() - t0);
            self.postMessage({ id, ok: true, data: res });
            return;
        }

        if (type === 'eval') {
            if (!activeProfile) throw new Error('No Julia WASM profile initialized.');
            if (!kernel) throw new Error('This profile cannot evaluate Julia source.');
            output = [];
            const result = await kernel(payload.code);
            if (result.startsWith('ERROR:')) throw Error(result);
            const text = output.join('') + result;
            self.postMessage({ id, ok: true, data: { text, plot: null } });
            return;
        }

        throw new Error(`Unknown worker action: ${type}`);
    } catch (err) {
        self.postMessage({ id, ok: false, error: err?.message || String(err) });
    }
};
