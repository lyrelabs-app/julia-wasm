// src/engines.js
// Engine wrappers aligned with TeXlyre BusyTexRunner + XeLatex / PdfLatex / LuaLatex pattern.

export class WasmGCJulia {
    constructor(runner) {
        this.runner = runner;
    }
    async activate(opts = {}) {
        return this.runner.selectProfile({ engineMode: 'wasmgc', trim: opts.trim || 'safe', ...opts });
    }
    async runExample(exampleId, args = []) {
        return this.runner.runExample(exampleId, args);
    }
}

export class WhiskJulia {
    constructor(runner) {
        this.runner = runner;
    }
    async activate(opts = {}) {
        return this.runner.selectProfile({ engineMode: 'whisk', trim: opts.trim || 'full-compiler', ...opts });
    }
    async eval(code) {
        return this.runner.eval(code);
    }
    async addPackage(name, opts = {}) {
        return this.runner.addPackage(name, opts);
    }
}

export class LegacyJulia {
    constructor(runner) {
        this.runner = runner;
    }
    async activate(opts = {}) {
        return this.runner.selectProfile({ engineMode: 'legacy-keno', trim: 'no', ...opts });
    }
    async eval(code) {
        return this.runner.eval(code);
    }
}
