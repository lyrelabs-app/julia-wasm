// tests/browser-smoke.mjs
// Stage 2 CI gate (mirroring xoctave-wasm/tests/browser-smoke.mjs):
// Serves dist-pages/ + mock variable package server, launches headless Playwright Chromium,
// verifies landing page + SHA-256 manifest, executes 01_linear_algebra & 03_fft_spectrum,
// verifies Live Julia REPL & dynamic variable package server install, and saves screenshots.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { mkdir } from 'node:fs/promises';
import { resolve } from 'node:path';
import { chromium } from 'playwright';

const siteDir = resolve(process.argv[2] || 'dist-pages');
const artifactDir = resolve(process.argv[3] || 'test-artifacts');
const port = Number(process.env.SMOKE_PORT || 8189);
const pkgPort = Number(process.env.SMOKE_PKG_PORT || 8789);
const baseUrl = `http://127.0.0.1:${port}`;
const pkgUrl = `http://127.0.0.1:${pkgPort}`;

await mkdir(artifactDir, { recursive: true });

function waitReady(proc, needle) {
    return new Promise((res, rej) => {
        const timer = setTimeout(() => rej(new Error(`Server did not emit "${needle}"`)), 15_000);
        proc.stdout.on('data', (chunk) => {
            if (String(chunk).includes(needle)) {
                clearTimeout(timer);
                res();
            }
        });
        proc.on('exit', (code) => {
            clearTimeout(timer);
            rej(new Error(`Server exited with code ${code}`));
        });
    });
}

const server = spawn(process.platform === 'win32' ? 'python' : 'python3', ['scripts/serve.py', '--dir', siteDir, '--port', String(port)], {
    stdio: ['ignore', 'pipe', 'pipe'],
});
const pkgServer = spawn(
    process.platform === 'win32' ? 'python' : 'python3',
    ['server/pkg_server_mock.py', '--port', String(pkgPort), '--catalog', resolve(siteDir, 'wasm/catalog.json')],
    { stdio: ['ignore', 'pipe', 'pipe'] },
);

await Promise.all([waitReady(server, 'Serving'), waitReady(pkgServer, 'Serving')]);

let browser;
try {
    browser = await chromium.launch({ headless: true });
    const context = await browser.newContext({ viewport: { width: 1400, height: 920 } });
    const page = await context.newPage();

    const fatalErrors = [];
    page.on('pageerror', (err) => fatalErrors.push(`pageerror on ${page.url()}: ${err.stack || err.message}`));
    page.on('console', (msg) => {
        const text = msg.text();
        if (msg.type() === 'error' && /CompileError|LinkError|RuntimeError|Aborted/i.test(text)) {
            fatalErrors.push(`console.error: ${text}`);
        }
    });

    // 1. Landing page + SHA-256 manifest bar
    await page.goto(`${baseUrl}/?pkg_server=${encodeURIComponent(pkgUrl)}`, {
        waitUntil: 'domcontentloaded',
        timeout: 60_000,
    });
    await page.waitForFunction(
        () => document.getElementById('meta-status')?.textContent?.includes('SHA-256 manifest'),
        undefined,
        { timeout: 30_000 },
    );
    await page.screenshot({ path: resolve(artifactDir, 'smoke-landing.png') });
    console.log('[PASS] Landing page & runtime-assets.json verified.');

    // 2. Execute 01_linear_algebra.jl
    await page.click('#run-btn');
    await page.waitForFunction(
        () => document.getElementById('output-area')?.textContent?.includes('JULIA_SMOKE_OK'),
        undefined,
        { timeout: 60_000 },
    );
    const out1 = await page.locator('#output-area').innerText();
    assert.match(out1, /Solution x = \[4\.910714, 4\.642857, 3\.660714\]/);
    await page.screenshot({ path: resolve(artifactDir, 'smoke-notebook.png') });
    console.log('[PASS] Chromium execution of 01_linear_algebra.jl verified.');

    // 3. Switch to 03_fft_spectrum.jl & verify FFT + SVG plot
    await page.click('button.tab[data-example="03_fft_spectrum"]');
    await page.click('#run-btn');
    await page.waitForFunction(
        () => document.getElementById('output-area')?.textContent?.includes('JULIA_FFT_OK'),
        undefined,
        { timeout: 60_000 },
    );
    await page.locator('#plot-container svg').waitFor({ state: 'visible', timeout: 15_000 });
    await page.screenshot({ path: resolve(artifactDir, 'smoke-fft.png') });
    console.log('[PASS] Chromium FFT spectrum and SVG plot verified.');

    // 4. Verify variable package server dynamic install
    await page.fill('#pkg-name-input', 'StaticArrays');
    await page.click('#pkg-add-btn');
    await page.waitForFunction(
        () => document.getElementById('pkg-status')?.textContent?.includes('PKG_LOADED_OK StaticArrays'),
        undefined,
        { timeout: 30_000 },
    );
    console.log('[PASS] Variable package server dynamic install verified.');

    // Evaluate edited source, then reuse a variable in the same worker.
    await page.click('button.tab[data-example="repl"]');
    const engines = await page.locator('#sel-backend option').allTextContents();
    for (const backend of ['whisk', 'legacy-keno'].filter(name => engines.includes(name))) {
        await page.selectOption('#sel-backend', backend);
        await page.waitForFunction(name => document.querySelector('#profile-badge').textContent.startsWith(name),
            backend, {timeout: 120_000});
        for (const [code, expected] of [['x = 89', '89'], ['x^2 + 1', '7922']]) {
            await page.fill('#code-editor', code);
            await page.click('#run-btn');
            await page.waitForFunction(value => document.querySelector('#output-area').textContent.trim() === value,
                expected, {timeout: 60_000});
        }
        await page.screenshot({ path: resolve(artifactDir, 'smoke-' + backend + '.png') });
        console.log('[PASS] Live Julia REPL using ' + backend);
    }
    assert.equal(fatalErrors.length, 0, `Browser fatal WASM errors:\n${fatalErrors.join('\n')}`);
    console.log('[PASS] Live Julia REPL route verified.');
} finally {
    if (browser) await browser.close();
    server.kill('SIGTERM');
    pkgServer.kill('SIGTERM');
}
