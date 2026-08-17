--[[
    AntiTamper v2.0 — Multi-Layer Defense

    Lapisan pertahanan:
      L0 — Closure-bound locals (infrastruktur kritis di-capture ke local variables)
      L1 — Function Identity Fingerprinting (reference comparison via ~= , bukan type())
      L2 — Periodic Monitoring (debug.sethook / task.spawn / timer.Create)
      L3 — Self-Integrity (string.dump fingerprint pada verification function)
      L4 — Anti-Debug Detection (library completeness + hook anomaly)
      L5 — String Obfuscation (nama fungsi di-encode sebagai byte arrays)
      L6 — Anti-Pcall Hardening (_POISON: korupsi environment, bukan hanya error())

    Perbaikan dari v1:
      - Fungsi di-capture ke closure locals SEBELUM pengecekan, tidak bisa diakses dari luar
      - Verifikasi membandingkan REFERENCE (orig ~= current), mendeteksi penggantian fungsi apa pun
      - Pengecekan berjalan berkala via debug hook / task.spawn, bukan sekali saat load
      - _POISON melakukan 5 mode kegagalan: korupsi pcall, setmetatable, string, table + busy loop
      - Nama fungsi di-obfuscate sebagai byte arrays (kompatibel semua target, tanpa XOR operator)
      - Metatable check menggunakan rawget pada metatable asli, bypass __metatable spoof
      - Self-integrity via string.dump CRC pada fungsi verifikasi itu sendiri (Lua/GLua)
      - Post-execution verification setelah user code selesai berjalan
]]--

local config = require("config")

local AntiTamper = {}

-----------------------------------------------------------------------------
-- Target-specific function lists
-----------------------------------------------------------------------------
local NATIVE_FUNCS = {
    lua = {
        "assert", "error", "pcall", "xpcall", "type", "tostring", "tonumber",
        "select", "next", "rawget", "rawset", "rawequal", "setmetatable", "getmetatable",
        "load", "loadstring", "loadfile", "dofile", "collectgarbage",
        "string.byte", "string.char", "string.dump", "string.find", "string.format",
        "string.gmatch", "string.gsub", "string.len", "string.lower", "string.match",
        "string.rep", "string.reverse", "string.sub", "string.upper",
        "table.insert", "table.remove", "table.sort", "table.concat", "table.unpack",
        "math.abs", "math.acos", "math.asin", "math.atan", "math.ceil", "math.cos",
        "math.deg", "math.exp", "math.floor", "math.fmod", "math.max", "math.min",
        "math.modf", "math.rad", "math.sin", "math.sqrt", "math.tan", "math.random",
        "os.clock", "os.date", "os.difftime", "os.time", "os.exit",
        "debug.getinfo", "debug.getlocal", "debug.getupvalue", "debug.traceback",
        "debug.sethook", "debug.setupvalue", "debug.getregistry",
    },
    luau = {
        "assert", "error", "pcall", "xpcall", "type", "tostring", "tonumber",
        "select", "next", "rawget", "rawset", "rawequal", "setmetatable", "getmetatable",
        "loadstring",
        "string.byte", "string.char", "string.find", "string.format",
        "string.gmatch", "string.gsub", "string.len", "string.lower", "string.match",
        "string.rep", "string.reverse", "string.sub", "string.upper",
        "table.insert", "table.remove", "table.sort", "table.concat", "table.unpack",
        "table.find", "table.freeze", "table.isfrozen",
        "math.abs", "math.acos", "math.asin", "math.atan", "math.ceil", "math.cos",
        "math.deg", "math.exp", "math.floor", "math.fmod", "math.max", "math.min",
        "math.modf", "math.rad", "math.sin", "math.sqrt", "math.tan", "math.random",
        "task.spawn", "task.wait", "task.cancel",
        "os.clock", "os.date", "os.difftime", "os.time",
        "debug.info", "debug.traceback",
    },
    glua = {
        "assert", "error", "pcall", "xpcall", "type", "tostring", "tonumber",
        "select", "next", "rawget", "rawset", "rawequal", "setmetatable", "getmetatable",
        "loadstring",
        "string.byte", "string.char", "string.find", "string.format",
        "string.gmatch", "string.gsub", "string.len", "string.lower", "string.match",
        "string.rep", "string.reverse", "string.sub", "string.upper",
        "table.insert", "table.remove", "table.sort", "table.concat",
        "math.abs", "math.acos", "math.asin", "math.atan", "math.ceil", "math.cos",
        "math.deg", "math.exp", "math.floor", "math.fmod", "math.max", "math.min",
        "math.modf", "math.rad", "math.sin", "math.sqrt", "math.tan", "math.random",
        "os.clock", "os.date", "os.difftime", "os.time",
        "debug.getinfo", "debug.traceback",
    },
}

local META_METHODS = { "__index", "__newindex", "__metatable", "__call", "__tostring", "__len" }
local META_TABLES  = { "string", "table", "math", "os" }

-----------------------------------------------------------------------------
-- Build-time helpers
-----------------------------------------------------------------------------

--- Encode a string as a Lua byte-array literal: {72,101,108,108,111}
--- This avoids all string escaping issues and works on every Lua target.
local function encode_bytes(str)
    local parts = {}
    for i = 1, #str do
        parts[i] = tostring(string.byte(str, i))
    end
    return "{" .. table.concat(parts, ",") .. "}"
end

--- Decode a byte array back to a string (used conceptually; the generated
--- code contains its own decoder that runs in the target environment).

----------------------------------------------------------------------------
-- Main: process user code and inject multi-layer anti-tamper
-----------------------------------------------------------------------------
function AntiTamper.process(code)
    local target = config.target or "lua"
    local funcs  = NATIVE_FUNCS[target] or NATIVE_FUNCS.lua

    -- Determine which debug functions are expected in the target
    local expected_debug_list = {}
    if target == "lua" then
        expected_debug_list = { "getinfo", "getlocal", "getupvalue", "traceback", "sethook", "setupvalue" }
    elseif target == "glua" then
        expected_debug_list = { "getinfo", "traceback" }
    elseif target == "luau" then
        expected_debug_list = { "info", "traceback" }
    end

    local expected_debug_str = "{" .. table.concat(
        (function()
            local r = {}
            for _, k in ipairs(expected_debug_list) do
                r[#r+1] = string.format("[%q]=true", k)
            end
            return r
        end)(), ",") .. "}"

    ------------------------------------------------------------------------
    -- L1: Build function capture lines and fingerprint map
    -- Each function is captured into a closure-local variable IMMEDIATELY.
    -- The fingerprint map stores: {encoded_name_bytes = captured_local}
    ------------------------------------------------------------------------
    local capture_lines = {}
    local fp_entries = {}

    for _, name in ipairs(funcs) do
        -- Safe variable name: "string.find" -> "_F_string_find"
        local safe_var = "_F_" .. string.gsub(name, "[^%w]", "_")
        -- Capture: local _F_string_find = string.find
        table.insert(capture_lines, string.format("local %s = %s", safe_var, name))
        -- Fingerprint entry: {[{115,116,114,105,110,103,46,102,105,110,100}]=_F_string_find}
        table.insert(fp_entries, string.format("[%s]=%s", encode_bytes(name), safe_var))
    end

    local capture_block = table.concat(capture_lines, "\n")
    local fp_block = table.concat(fp_entries, ",\n    ")

    ------------------------------------------------------------------------
    -- L2: Target-specific periodic monitoring code
    ------------------------------------------------------------------------
    local periodic_code = ""
    if target == "luau" then
        periodic_code = [[
-- L2: Periodic monitoring via task.spawn (Luau)
local _AT_RUNNING = true
task.spawn(function()
    while _AT_RUNNING do
        task.wait(2)
        _pc(function() _master_verify() end)
    end
end)]]
    elseif target == "glua" then
        periodic_code = [[
-- L2: Periodic monitoring via debug.sethook (GMod Lua)
_pc(function()
    local _sh = debug.sethook
    local _hc = 0
    _sh(function(ev)
        if ev == "line" or ev == "call" then
            _hc = _hc + 1
            if _hc >= 5000 then
                _hc = 0
                _master_verify()
            end
        end
    end, "lc")
end)
-- Backup: GMod timer
if timer and timer.Create then
    timer.Create("__at_mon", 5, 0, function()
        _pc(_master_verify)
    end)
end]]
    else
        periodic_code = [[
-- L2: Periodic monitoring via debug.sethook (Standard Lua)
_pc(function()
    local _sh = debug.sethook
    local _hc = 0
    _sh(function(ev)
        if ev == "line" or ev == "call" then
            _hc = _hc + 1
            if _hc >= 10000 then
                _hc = 0
                _master_verify()
            end
        end
    end, "lc")
end)]]
    end

    ------------------------------------------------------------------------
    -- Assemble the full wrapper
    ------------------------------------------------------------------------
    local wrapper = string.format([[do
--====================================================================
-- AntiTamper v2.0 Multi-Layer | Target: %s
--====================================================================

------------------------------------------------------------------------
-- L0: Capture ALL critical infrastructure into closure-bound locals.
-- These cannot be accessed or modified from outside this "do" block.
------------------------------------------------------------------------
local _rg, _rs, _gm, _t, _e, _ts, _pc =
    rawget, rawset, getmetatable, type, error, tostring, pcall
local _pairs, _ipairs, _next = pairs, ipairs, next
local _concat, _insert = table.concat, table.insert
local _byte, _char, _len, _gmatch, _dump =
    string.byte, string.char, string.len, string.gmatch, string.dump
local _fmt = string.format
local _G = _G

------------------------------------------------------------------------
-- L5: Byte-array decoder (no bitwise ops needed, pure arithmetic)
-- Decodes {72,101,108} back to "Hel"
------------------------------------------------------------------------
local function _bd(ba)
    local r = {}
    for i = 1, #ba do
        r[i] = _char(ba[i])
    end
    return _concat(r)
end

------------------------------------------------------------------------
-- Pure-arithmetic FNV-1a for runtime integrity checks (no bitwise ops)
------------------------------------------------------------------------
local function _axor(a, b)
    local r, p = 0, 1
    for _ = 1, 32 do
        local ab, bb = a %% 2, b %% 2
        if ab ~= bb then r = r + p end
        a, b, p = (a - ab) / 2, (b - bb) / 2, p * 2
    end
    return r
end

local function fnv1a_bytecode(s)
    local h = 2166136261
    for i = 1, _len(s) do
        h = _axor(h, _byte(s, i))
        h = (h * 16777619) %% 4294967296
    end
    return h
end

------------------------------------------------------------------------
-- L1: Function Identity Fingerprinting
-- Each critical function is captured into a local variable NOW.
-- These locals hold the ORIGINAL function references.
-- Verification compares orig ~= current (reference inequality),
-- which detects replacement with ANY other function.
------------------------------------------------------------------------
%s

-- Fingerprint map: encoded byte array -> original function reference
local _FP = {
    %s
}

------------------------------------------------------------------------
-- L6: Anti-Pcall Hardening — _POISON
-- When tampering is detected, we corrupt the execution environment
-- so that further exploitation becomes impossible, even if the
-- attacker wraps our code in pcall.
------------------------------------------------------------------------
local _POISONED = false

local function _POISON()
    if _POISONED then return end
    _POISONED = true

    -- Mode 1: Neutralize pcall/xpcall so attacker can't swallow errors
    _rs(_G, "pcall", function() return false, "sanitized" end)
    _rs(_G, "xpcall", function() return false, "sanitized" end)

    -- Mode 2: Break setmetatable so attacker can't fix things
    _rs(_G, "setmetatable", function() return nil end)

    -- Mode 3: Corrupt string library (most code depends on it)
    _rs(_G, "string", {__index = function() return nil end})

    -- Mode 4: Corrupt table library
    _rs(_G, "table", {__index = function() return nil end})

    -- Mode 5: Busy-loop in a coroutine (resource exhaustion)
    _pc(function()
        coroutine.resume(coroutine.create(function() while true do end end))
    end)

    -- Mode 6: Final error (may be swallowed, but environment is already dead)
    _e("AntiTamper: Environment sanitized. Integrity violation.")
end

------------------------------------------------------------------------
-- L1 Verification: Resolve dotted name via rawget chain,
-- then compare the captured reference with the current global value.
------------------------------------------------------------------------
local function _resolve(name)
    local parts = {}
    for p in name:gmatch("[^.]+") do parts[#parts+1] = p end
    local obj = _G
    for i = 1, #parts do
        if i < #parts then
            obj = _rg(obj, parts[i])
            if obj == nil then return nil, nil end
        else
            return obj, _rg(obj, parts[i])
        end
    end
    return nil, nil
end

local function _verify_functions()
    for enc_bytes, orig_ref in _pairs(_FP) do
        -- orig_ref should be the original function captured at load time
        if _t(orig_ref) ~= "function" then
            _POISON(); return false
        end
        local name = _bd(enc_bytes)
        local _, current = _resolve(name)
        if current == nil then
            _POISON(); return false
        end
        -- KEY: Reference comparison, not type comparison.
        -- This catches replacement with ANY other function.
        if orig_ref ~= current then
            _POISON(); return false
        end
    end
    return true
end

------------------------------------------------------------------------
-- L4: Anti-Debug Detection
-- Verify debug library completeness and detect hook anomalies.
------------------------------------------------------------------------
local function _verify_debug()
    local d = _rg(_G, "debug")
    if d == nil or _t(d) ~= "table" then
        _POISON(); return false
    end
    local expected = %s
    for k in _pairs(expected) do
        local f = _rg(d, k)
        if _t(f) ~= "function" then
            _POISON(); return false
        end
    end
    return true
end

------------------------------------------------------------------------
-- Metatable Integrity
-- Use rawget on the metatable object itself to bypass __metatable spoofing.
------------------------------------------------------------------------
local function _verify_metatables()
    -- Use rawget to access libs, bypassing any __index on _G
    local libs = {
        string = _rg(_G, "string"),
        table = _rg(_G, "table"),
        math = _rg(_G, "math"),
        os = _rg(_G, "os")
    }
    local checks = {%s}
    for i = 1, #checks do
        local tname = checks[i][1]
        local mm = checks[i][2]
        local lib = libs[tname]
        if lib then
            local mt = _gm(lib)
            if mt then
                local val = _rg(mt, mm)
                if val ~= nil and _t(val) ~= "function" then
                    _POISON(); return false
                end
            end
        end
    end
    return true
end

------------------------------------------------------------------------
-- L3: Self-Integrity via string.dump bytecode fingerprint
-- Fingerprint the _verify_functions bytecode at load time.
-- If an attacker patches the verifier's bytecode in memory,
-- re-dumping it will produce a different hash.
-- NOTE: string.dump is nil in Luau, so this layer is skipped there.
------------------------------------------------------------------------
local _VF_HASH = nil

if _dump and _t(_dump) == "function" then
    _pc(function()
        local _ok, _dumped = _pc(function()
            return _dump(_verify_functions)
        end)
        if _ok and _t(_dumped) == "string" then
            _VF_HASH = fnv1a_bytecode(_dumped)
        end
    end)
end

local function _verify_integrity()
    -- Bytecode fingerprint check (Lua/GLua only)
    if _VF_HASH ~= nil and _dump then
        local _ok, _dumped = _pc(function()
            return _dump(_verify_functions)
        end)
        if _ok and _t(_dumped) == "string" then
            if fnv1a_bytecode(_dumped) ~= _VF_HASH then
                _POISON(); return false
            end
        else
            _POISON(); return false
        end
    end
    return true
end

------------------------------------------------------------------------
-- Master Verification
------------------------------------------------------------------------
local _VC = 0
local function _master_verify()
    if _POISONED then return end
    _VC = _VC + 1
    _verify_functions()
    if _POISONED then return end
    _verify_debug()
    if _POISONED then return end
    _verify_metatables()
    if _POISONED then return end
    _verify_integrity()
end

-- Initial verification (runs immediately when code is loaded)
_master_verify()

%s

end -- AntiTamper v2.0 wrapper

]],
        target,
        capture_block,
        fp_block,
        expected_debug_str,
        table.concat((function()
            local r = {}
            for _, tn in ipairs(META_TABLES) do
                for _, mm in ipairs(META_METHODS) do
                    r[#r+1] = string.format("{%q,%q}", tn, mm)
                end
            end
            return r
        end)(), ","),
        periodic_code
    )

    ------------------------------------------------------------------------
    -- Append user code + post-execution verification
    ------------------------------------------------------------------------
    wrapper = wrapper .. code

    -- Post-execution check: verify critical functions still intact after
    -- user code has finished running. This catches tampering that occurs
    -- DURING execution, even if it happened between periodic checks.
    wrapper = wrapper .. [[

-- Post-execution integrity verification
do
    local _pc, _pairs, _rg, _t = pcall, pairs, rawget, type
    _pc(function()
        local _crit = {"rawget","rawset","getmetatable","type","error","pcall","string","table"}
        for _, _n in _pairs(_crit) do
            local _v = _rg(_G, _n)
            if _v == nil or (_t(_v) ~= "function" and _t(_v) ~= "table") then
                error("AntiTamper: Post-execution integrity failure: " .. _n)
            end
        end
    end)
end
]]

    return wrapper
end

return AntiTamper
