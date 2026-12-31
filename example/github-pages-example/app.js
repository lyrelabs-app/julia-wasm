// example/github-pages-example/app.js
import { JuliaRunner } from './sdk/index.js';

const EXAMPLE_FILES = {
    '01_linear_algebra': 'content/01_linear_algebra.jl',
    '02_ode45_mass_spring': 'content/02_ode45_mass_spring.jl',
    '03_fft_spectrum': 'content/03_fft_spectrum.jl',
    '04_closed_loop_pid': 'content/04_closed_loop_pid.jl',
    '05_autodiff_optim': 'content/05_autodiff_optim.jl',
};

const REPL_DEFAULT = `using LinearAlgebra
A = [4.0 -1.0 0.0; -1.0 4.0 -1.0; 0.0 -1.0 4.0]
b = [15.0, 10.0, 10.0]
x = A \\ b
println("Solution x = ", round.(x; digits=6))`;

const tabs = Array.from(document.querySelectorAll('button.tab'));
const runBtn = document.getElementById('run-btn');
const selBackend = document.getElementById('sel-backend');
const selVersion = document.getElementById('sel-version');
const selTrim = document.getElementById('sel-trim');
const pkgServerInput = document.getElementById('pkg-server-url');
const pkgNameInput = document.getElementById('pkg-name-input');
const pkgAddBtn = document.getElementById('pkg-add-btn');
const metaBar = document.getElementById('meta-bar');
const metaStatus = document.getElementById('meta-status');
const metaSize = document.getElementById('meta-size');
const pkgStatus = document.getElementById('pkg-status');
const sourceTitle = document.getElementById('source-title');
const profileBadge = document.getElementById('profile-badge');
const codeEditor = document.getElementById('code-editor');
const outputArea = document.getElementById('output-area');
const execStatus = document.getElementById('exec-status');
const plotContainer = document.getElementById('plot-container');

const urlParams = new URLSearchParams(window.location.search);
const runner = new JuliaRunner({
    basePath: './wasm',
    workerUrl: './sdk/worker.js',
    remoteEndpoint: urlParams.get('pkg_server') || '',
});
let activeExample = '01_linear_algebra';

function fillSelect(el, values) {
    el.innerHTML = '';
    for (const v of values) {
        const opt = document.createElement('option');
        opt.value = v;
        opt.textContent = v;
        el.appendChild(opt);
    }
}

function syncVersions() {
    const b = selBackend.value;
    const byB = runner.catalog.profiles.filter((p) => p.backend === b);
    fillSelect(selVersion, [...new Set(byB.map((p) => p.juliaVersion))]);
    syncTrims();
}

function syncTrims() {
    const b = selBackend.value;
    const v = selVersion.value;
    const matches = runner.catalog.profiles.filter((p) => p.backend === b && p.juliaVersion === v);
    fillSelect(selTrim, [...new Set(matches.map((p) => p.trim))]);
}

let selection = 0;
async function activateSelected() {
    const request = ++selection;
    runBtn.disabled = true;
    execStatus.textContent = 'Loading Julia…';
    try {
        const profile = await runner.selectProfile({
            engineMode: selBackend.value,
            juliaVersion: selVersion.value,
            trim: selTrim.value,
            remoteEndpoint: pkgServerInput.value.trim(),
        });
        if (request !== selection) return;
        profileBadge.textContent = `${profile.backend} · Julia ${profile.juliaVersion} · trim=${profile.trim} · -${profile.optimize}`;
        execStatus.textContent = 'Ready';
        runBtn.disabled = false;
    } catch (error) {
        if (request !== selection) return;
        execStatus.textContent = 'Failed';
        outputArea.textContent = error.message;
    }
}

function renderSvgPlot(plot) {
    if (!plot || !plot.series?.length) {
        plotContainer.hidden = true;
        plotContainer.innerHTML = '';
        return;
    }
    const W = 560, H = 220, pad = { l: 46, r: 16, t: 28, b: 32 };
    const allPts = plot.series.flatMap((s) => s.points);
    const xs = allPts.map((p) => p[0]);
    const ys = allPts.map((p) => p[1]);
    const xmin = Math.min(...xs), xmax = Math.max(...xs) || 1;
    let ymin = Math.min(...ys), ymax = Math.max(...ys);
    if (ymin === ymax) { ymin -= 1; ymax += 1; }
    const sx = (x) => pad.l + ((x - xmin) / (xmax - xmin)) * (W - pad.l - pad.r);
    const sy = (y) => H - pad.b - ((y - ymin) / (ymax - ymin)) * (H - pad.t - pad.b);

    let body = `<rect x="0" y="0" width="${W}" height="${H}" fill="#ffffff" rx="6"/>`;
    body += `<text x="${W / 2}" y="18" text-anchor="middle" font-size="12" font-weight="600" fill="#1f2937">${plot.title}</text>`;
    body += `<line x1="${pad.l}" y1="${H - pad.b}" x2="${W - pad.r}" y2="${H - pad.b}" stroke="#9ca3af"/>`;
    body += `<line x1="${pad.l}" y1="${pad.t}" x2="${pad.l}" y2="${H - pad.b}" stroke="#9ca3af"/>`;
    for (const s of plot.series) {
        if (plot.kind === 'stem') {
            for (const [x, y] of s.points) {
                if (y <= 0) continue;
                body += `<line x1="${sx(x).toFixed(1)}" y1="${sy(0).toFixed(1)}" x2="${sx(x).toFixed(1)}" y2="${sy(y).toFixed(1)}" stroke="${s.color}" stroke-width="2"/>`;
                body += `<circle cx="${sx(x).toFixed(1)}" cy="${sy(y).toFixed(1)}" r="3.5" fill="${s.color}"/>`;
            }
        } else {
            const d = s.points.map(([x, y], i) => `${i === 0 ? 'M' : 'L'}${sx(x).toFixed(1)},${sy(y).toFixed(1)}`).join(' ');
            body += `<path d="${d}" fill="none" stroke="${s.color}" stroke-width="2"/>`;
        }
    }
    body += `<text x="${W / 2}" y="${H - 8}" text-anchor="middle" font-size="10.5" fill="#6b7280">${plot.xLabel}</text>`;
    body += `<text x="14" y="${H / 2}" text-anchor="middle" font-size="10.5" fill="#6b7280" transform="rotate(-90 14 ${H / 2})">${plot.yLabel}</text>`;
    plotContainer.innerHTML = `<svg viewBox="0 0 ${W} ${H}" width="100%" role="img" aria-label="${plot.title}">${body}</svg>`;
    plotContainer.hidden = false;
}

async function selectExample(key) {
    activeExample = key;
    codeEditor.readOnly = key !== 'repl';
    const current = runner.getProfile();
    if ((key === 'repl') !== current.supportsLiveRepl) {
        const next = runner.catalog.profiles.find(p => key === 'repl' ? p.supportsLiveRepl : p.backend === 'wasmgc');
        if (next) {
            selBackend.value = next.backend;
            syncVersions();
            selVersion.value = next.juliaVersion;
            syncTrims();
            selTrim.value = next.trim;
            await activateSelected();
            if (key !== activeExample) return;
        }
    }
    for (const btn of tabs) btn.classList.toggle('active', btn.dataset.example === key);
    plotContainer.hidden = true;
    if (key === 'repl') {
        sourceTitle.textContent = 'Live Julia REPL';
        codeEditor.value = REPL_DEFAULT;
        outputArea.textContent = 'Press Shift+Enter or click "Run Cell" to evaluate in the active Julia WASM profile.';
        return;
    }
    const rel = EXAMPLE_FILES[key];
    sourceTitle.textContent = rel;
    codeEditor.value = 'Loading Julia source...';
    const resp = await fetch(`./${rel}`, { credentials: 'same-origin' });
    const source = resp.ok ? await resp.text() : `# Could not load ${rel}`;
    if (activeExample === key) codeEditor.value = source;
}

async function runActive() {
    if (runBtn.disabled) return;
    const request = selection;
    runBtn.disabled = true;
    execStatus.textContent = 'Running...';
    try {
        const res = activeExample === 'repl'
            ? await runner.eval(codeEditor.value)
            : await runner.runExample(activeExample);
        if (request !== selection) return;
        outputArea.textContent = res.text;
        renderSvgPlot(res.plot);
        execStatus.textContent = 'Completed';
    } catch (err) {
        if (request !== selection) return;
        outputArea.textContent = `ERROR: ${err.message}`;
        execStatus.textContent = 'Failed';
    } finally {
        if (request === selection) runBtn.disabled = false;
    }
}

for (const btn of tabs) btn.addEventListener('click', () => selectExample(btn.dataset.example));
document.getElementById('nav-repl-link')?.addEventListener('click', (e) => { e.preventDefault(); selectExample('repl'); });
selBackend.addEventListener('change', () => { syncVersions(); activateSelected(); });
selVersion.addEventListener('change', () => { syncTrims(); activateSelected(); });
selTrim.addEventListener('change', () => activateSelected());
runBtn.addEventListener('click', runActive);
codeEditor.addEventListener('keydown', (e) => { if (e.key === 'Enter' && e.shiftKey) { e.preventDefault(); runActive(); } });

pkgAddBtn.addEventListener('click', async () => {
    const name = pkgNameInput.value.trim();
    if (!name) return;
    runner.setRemoteEndpoint(pkgServerInput.value.trim());
    pkgAddBtn.disabled = true;
    pkgStatus.textContent = `Resolving & verifying ${name} for ABI ${runner.getProfile().abiHash}...`;
    try {
        const res = await runner.addPackage(name);
        pkgStatus.textContent = `PKG_LOADED_OK ${res.name}@${res.version} from ${res.source} (sha256:${res.sha256.slice(0, 12)})`;
    } catch (err) {
        pkgStatus.textContent = `Package install failed: ${err.message}`;
    } finally {
        pkgAddBtn.disabled = false;
    }
});

(async () => {
    await runner.initialize(true);
    const manifest = runner.manifest;
    if (manifest) {
        const mb = ((manifest.totalBytes || 0) / (1024 * 1024)).toFixed(2);
        metaBar.classList.add('ok');
        metaStatus.textContent = `Bundled Julia ${manifest.juliaVersion || manifest.version} (${manifest.profileCount || 0} profiles) · SHA-256 manifest (${manifest.fileCount || 0} files)`;
        metaSize.textContent = `Payload: ${mb} MiB · Press Shift+Enter to run a cell`;
    }
    const effectiveServer = urlParams.get('pkg_server') || runner.catalog.defaultPackageServer || '';
    if (effectiveServer) {
        pkgServerInput.value = effectiveServer;
        pkgStatus.textContent = `Variable package server configured: ${effectiveServer}`;
    }
    fillSelect(selBackend, [...new Set(runner.catalog.profiles.map((p) => p.backend))]);
    syncVersions();
    const current = runner.getProfile();
    profileBadge.textContent = `${current.backend} · Julia ${current.juliaVersion} · trim=${current.trim} · -${current.optimize}`;
    await selectExample(urlParams.get('example') || (current.supportsLiveRepl ? 'repl' : '01_linear_algebra'));
})();
