--!nonstrict
--[[
	run.luau — Entry point for automated Phase 0 validation (`lune run tests/run`).
	Discovers all production Luau modules, mounts the Rojo DataModel via `harness.luau`,
	executes every spec in `tests/specs/`, and exits non-zero on any failure.
]]

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")

local Harness = require("./harness")

local function collectFiles(dir: string, out: { [string]: string })
	if not fs.isDir(dir) then
		return
	end
	for _, entry in fs.readDir(dir) do
		local full = dir .. "/" .. entry
		if fs.isDir(full) then
			collectFiles(full, out)
		elseif
			fs.isFile(full) and (string.sub(full, -5) == ".luau" or string.sub(full, -4) == ".lua")
		then
			out[full] = fs.readFile(full)
		end
	end
end

local files: { [string]: string } = {}
collectFiles("src", files)
collectFiles("Packages", files)

local function compileWithLune(source: string, chunkName: string, env: { [string]: any }): () -> any
	local bytecode = luau.compile(source)
	return luau.load(bytecode, {
		debugName = chunkName,
		environment = env,
		injectGlobals = true,
	})
end

local runner = Harness.createSuiteRunner()

local specFiles = fs.readDir("tests/specs")
table.sort(specFiles)

-- Each spec file gets a fresh DataModel and module cache. Production modules hold
-- singleton state (services, rate limiters, friendship caches), so sharing one
-- environment lets an earlier spec leak state into a later one.
for _, specFile in specFiles do
	if string.sub(specFile, -10) == ".spec.luau" then
		local dm = Harness.createEnvironment(files, compileWithLune)
		local specSource = fs.readFile("tests/specs/" .. specFile)
		local specBytecode = luau.compile(specSource)
		local chunk = luau.load(specBytecode, {
			debugName = "@tests/specs/" .. specFile,
		})
		local specFn = chunk()
		specFn(dm, runner.describe, runner.expect)
	end
end

local passed, failed, failures = runner.summary()
print(string.format("\nAutomated Specs Summary: %d passed, %d failed", passed, failed))

if failed > 0 then
	for _, f in failures do
		print("  FAILURE: " .. f)
	end
	process.exit(1)
end
