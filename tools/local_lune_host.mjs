// Local verification host for `tests/run.luau`.
//
// Developer convenience only: NOT part of the shipped experience, and not required by
// CI. It runs the real checked-in spec suite (`tests/run.luau`, unchanged) on a real
// Luau VM (@luau-rs/luau — Luau v739 via WebAssembly, MIT) by supplying the small
// subset of the Lune host API the harness uses. CI keeps using the pinned Lune
// toolchain declared in rokit.toml.
//
// Usage:
//   npm install @luau-rs/luau
//   node tools/local_lune_host.mjs
import fs from 'node:fs';
import path from 'node:path';
import process from 'node:process';

let Lua;
try {
  ({ Lua } = await import('@luau-rs/luau'));
} catch {
  console.error('@luau-rs/luau is not installed. Run: npm install @luau-rs/luau');
  process.exit(2);
}

const ROOT = path.resolve(import.meta.dirname, '..');
const resolvePath = (p) => path.resolve(ROOT, p);
const EXTENSIONS = ['', '.luau', '.lua'];
const posix = path.posix;

const findModule = (candidate) => {
  for (const ext of EXTENSIONS) {
    const full = candidate + ext;
    if (fs.existsSync(full) && fs.statSync(full).isFile()) {
      const key = posix.relative(ROOT, full);
      return { name: key, source: fs.readFileSync(full, 'utf8') };
    }
  }
  return null;
};

let exitCode = 0;

// Known limitation in this host's vendored Luau parser: a type assertion written
// directly on a table field initializer (`{ x = fn end :: T }`) fails to parse.
// Wrapping the initializer in parentheses is semantically identical, so patch only
// that shape. The real, unmodified sources are what ship; this transform never
// touches the checked-in files on disk.
const TYPE_ASSERT_FIELD = /(=\s*)(function\b[\s\S]*?\bend)(\s*::\s*[^,\n}]+)(?=\s*[,}])/g;
const transformSource = (source) =>
  TYPE_ASSERT_FIELD.test(source)
    ? source.replace(TYPE_ASSERT_FIELD, (_match, eq, fn, assertion) => `${eq}(${fn})${assertion}`)
    : source;

const lua = await Lua.create({
  resolveModule(specifier, context) {
    if (process.env.MCT_HOST_DEBUG) console.error('[resolve]', JSON.stringify(specifier), 'from', JSON.stringify(context?.from));
    const spec = String(specifier);
    if (spec.startsWith('@lune/')) {
      // Host modules are Luau shims over bound JavaScript functions; returning a raw
      // JS object is not supported by this runtime.
      const shims = {
        '@lune/fs': 'return __host.fs',
        '@lune/process': 'return __host.process',
        '@lune/luau': 'return __host.luau',
      };
      const source = shims[spec];
      return source === undefined ? null : { name: spec, source };
    }
    const from = String(context?.from ?? 'tests/run.luau').replace(/^@/, '').replace(/\\/g, '/');
    const base = from.includes('/') ? posix.dirname(from) : '.';
    // Windows drive paths make `name` ambiguous; keep returned names POSIX-relative.
    if (process.env.MCT_HOST_DEBUG) console.error('[base]', base);
    const joined = spec.startsWith('/') ? spec : posix.join(base, spec);
    const resolved = findModule(resolvePath(posix.normalize(joined).replace(/^\.\//, '')));
    if (process.env.MCT_HOST_DEBUG) console.error('[resolve] ->', resolved && resolved.name);
    return resolved;
  },
});

lua.addEventListener('print', (event) => {
  console.log(event.text);
});

// Bind host facilities as real functions, then expose them through a Luau table.
const bind = (implementation) => lua.createFunction(implementation);

lua.globals.set('__js', {
  isDir: bind((p) => fs.existsSync(resolvePath(String(p))) && fs.statSync(resolvePath(String(p))).isDirectory()),
  isFile: bind((p) => fs.existsSync(resolvePath(String(p))) && fs.statSync(resolvePath(String(p))).isFile()),
  readDir: bind((p) => fs.readdirSync(resolvePath(String(p)))),
  readFile: bind((p) => fs.readFileSync(resolvePath(String(p)), 'utf8')),
  exit: bind((code) => {
    exitCode = Number(code) || 0;
    return null;
  }),
  compile: bind((source) => transformSource(String(source))),
  // `environment` is forwarded so modules load with the sandboxed env the harness
  // builds (game, script, require, ...), matching Lune's `luau.load` semantics.
  load: bind((source, name, environment) => {
    const options = { name: String(name ?? 'chunk') };
    if (environment !== null && environment !== undefined) options.environment = environment;
    return lua.load(transformSource(String(source)), options);
  }),
});

await lua.executeAsync(
  `
local js = __js
_G.__host = {
  fs = {
    isDir = function(p) return js.isDir(p) end,
    isFile = function(p) return js.isFile(p) end,
    -- The bridge presents JavaScript arrays 1-indexed, matching Luau tables.
    readDir = function(p) return js.readDir(p) end,
    readFile = function(p) return js.readFile(p) end,
  },
  process = {
    exit = function(code) js.exit(code) end,
    args = {},
  },
  luau = {
    compile = function(source) return js.compile(source) end,
    load = function(source, options)
      local name = "chunk"
      local environment = nil
      if type(options) == "table" then
        if type(options.debugName) == "string" then
          name = options.debugName
        end
        if type(options.environment) == "table" then
          environment = options.environment
        end
      end
      return js.load(source, name, environment)
    end,
  },
}
return true
`,
  { name: '@host-shim' },
);

// MCT_ONLY_SPEC allows isolating one spec file while debugging; CI runs everything.
const onlySpec = process.env.MCT_ONLY_SPEC;
const isolatedRunner = (spec) => `
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local Harness = require("./harness")
local files = {}
local function collect(dir, out)
  for _, entry in fs.readDir(dir) do
    local full = dir .. "/" .. entry
    if fs.isDir(full) then collect(full, out) else out[full] = fs.readFile(full) end
  end
end
collect("src", files)
collect("Packages", files)
local dm = Harness.createEnvironment(files, function(source, chunkName, env)
  return luau.load(source, { debugName = chunkName, environment = env, injectGlobals = true })
end)
local runner = Harness.createSuiteRunner()
local specSource = fs.readFile("${spec}")
local chunk = luau.load(specSource, { debugName = "@${spec}" })
chunk()(dm, runner.describe, runner.expect)
local passed, failed, failures = runner.summary()
print(string.format("\\nAutomated Specs Summary: %d passed, %d failed", passed, failed))
for _, f in failures do print("  FAILURE: " .. f) end
`;
const runSource = onlySpec
  ? isolatedRunner(onlySpec)
  : fs.readFileSync(path.join(ROOT, 'tests/run.luau'), 'utf8');
try {
  await lua.executeAsync(runSource, { name: 'tests/run.luau' });
} catch (error) {
  console.error('\nHost failure while running tests/run.luau:\n', error?.message ?? error);
  exitCode = 1;
}
process.exit(exitCode);
