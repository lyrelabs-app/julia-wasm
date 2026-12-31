#!/usr/bin/env node
// scripts/download-assets.mjs
// npm run download-assets -- [destination]
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { createReadStream, createWriteStream, existsSync, mkdirSync, readFileSync, unlinkSync } from 'node:fs';
import { basename, join, resolve } from 'node:path';
import { pipeline } from 'node:stream/promises';

const REPO = process.env.JULIA_WASM_RELEASE_REPO || 'lyrelabs-app/julia-wasm';
const RELEASE_TAG = process.env.JULIA_WASM_RELEASE_TAG || 'latest';
const args = process.argv.slice(2);
const cmd = args[0] === 'download-assets' ? args.slice(1) : args;
const destRoot = resolve(cmd[0] || './public/core');
const targetDir = join(destRoot, 'julia');

const baseUrl =
    RELEASE_TAG === 'latest'
        ? `https://github.com/${REPO}/releases/latest/download`
        : `https://github.com/${REPO}/releases/download/${RELEASE_TAG}`;

async function downloadFile(url, outPath) {
    const resp = await fetch(url, { redirect: 'follow' });
    if (resp.status === 404 && /^[\w.-]+\/[\w.-]+$/.test(REPO)) {
        // Private releases require authenticated API access. Let gh handle credentials.
        const tags = RELEASE_TAG === 'latest' ? [] : [RELEASE_TAG];
        const result = spawnSync('gh', [
            'release', 'download', '--repo', REPO, '--pattern', basename(outPath),
            '--output', outPath, '--clobber', '--', ...tags,
        ], { stdio: 'inherit' });
        if (result.status === 0) return;
        throw Error('Release unavailable. Check the tag and GitHub CLI access to ' + REPO);
    }
    if (!resp.ok) throw new Error(`Failed to download ${url}: HTTP ${resp.status}`);
    await pipeline(resp.body, createWriteStream(outPath));
}

mkdirSync(targetDir, { recursive: true });
const archivePath = join(targetDir, 'julia-wasm-assets.tar.gz');
const sumsPath = join(targetDir, 'SHA256SUMS');

console.log(`Downloading julia-wasm assets (${RELEASE_TAG}) from ${REPO} -> ${targetDir}`);
await downloadFile(`${baseUrl}/julia-wasm-assets.tar.gz`, archivePath);
await downloadFile(`${baseUrl}/SHA256SUMS`, sumsPath);

const filename = archivePath.split(/[\\/]/).pop();
const expected = readFileSync(sumsPath, 'utf8').split(/\r?\n/)
    .map(line => line.trim().split(/\s+/))
    .find(([,name]) => name === filename || name === '*' + filename)?.[0];
if (!expected || !/^[a-f0-9]{64}$/i.test(expected)) throw Error('Missing archive checksum');
const hash = createHash('sha256');
for await (const chunk of createReadStream(archivePath)) hash.update(chunk);
const actual = hash.digest('hex');
if (actual !== expected.toLowerCase()) {
    throw new Error(`SHA-256 verification failed: expected ${expected}, got ${actual}`);
}
console.log(`[PASS] SHA-256 verified (${actual.slice(0, 16)}...)`);

const tar = spawnSync('tar', ['-xzf', archivePath, '-C', targetDir], { stdio: 'inherit' });
if (tar.status !== 0) throw new Error(`tar extraction failed with code ${tar.status}`);
if (existsSync(archivePath)) unlinkSync(archivePath);
console.log(`Ready: ${targetDir}`);
