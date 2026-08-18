local OpaquePredicateInjector = {}

-- Render a number either as decimal or hex, to break simple decimal-literal
-- regex signatures that a deobfuscator might use against predicate text.
local function fmt_num(n)
    if math.random() < 0.3 then
        return string.format("0x%X", n)
    end
    return tostring(n)
end

-- Opaque predicates that always evaluate to true.
-- Deliberately spread across several independent proof techniques
-- (modular arithmetic, bitwise identities, math identities, type
-- identities, boolean tautologies) so no single class of check can
-- strip them all.
local TRUE_PREDICATES = {
    function()
        local n = math.random(10, 100)
        return string.format("%s %% %s == 0", fmt_num(n), fmt_num(n))
    end,
    function()
        local n = math.random(1, 100)
        return string.format("%s - %s == 0", fmt_num(n), fmt_num(n))
    end,
    function()
        local n = math.random(1, 100)
        return string.format("%s * 0 + %s == %s", fmt_num(n), fmt_num(n), fmt_num(n))
    end,
    function()
        local a = math.random(1, 50)
        local b = math.random(51, 100)
        return string.format("(not (%s >= %s)) == (%s < %s)", fmt_num(a), fmt_num(b), fmt_num(a), fmt_num(b))
    end,
    function()
        return "true"
    end,
    function()
        local n = math.random(1, 100)
        return string.format("%s >= %s", fmt_num(n), fmt_num(n))
    end,
    function()
        local n = math.random(1, 100)
        return string.format("not (%s ~= %s)", fmt_num(n), fmt_num(n))
    end,
    function()
        local a = math.random(1, 50)
        local b = a + math.random(1, 50)
        return string.format("%s + %s == %s", fmt_num(a), fmt_num(b - a), fmt_num(b))
    end,
    -- bitwise identities (Luau bit32 library)
    function()
        local n = math.random(1, 1000)
        return string.format("bit32.band(%s, %s) == %s", fmt_num(n), fmt_num(n), fmt_num(n))
    end,
    function()
        local n = math.random(1, 1000)
        return string.format("bit32.bxor(%s, %s) == 0", fmt_num(n), fmt_num(n))
    end,
    function()
        local n = math.random(1, 1000)
        return string.format("bit32.bor(%s, 0) == %s", fmt_num(n), fmt_num(n))
    end,
    function()
        local n = math.random(1, 1000)
        return string.format("bit32.bnot(bit32.bnot(%s)) == %s", fmt_num(n), fmt_num(n))
    end,
    -- math identities
    function()
        local n = math.random(1, 100)
        return string.format("math.abs(%s) >= 0", fmt_num(n))
    end,
    function()
        local n = math.random(1, 100)
        return string.format("math.abs(-%s) == math.abs(%s)", fmt_num(n), fmt_num(n))
    end,
    function()
        local n = math.random(1, 100)
        return string.format("math.floor(%s) == %s", fmt_num(n), fmt_num(n))
    end,
    function()
        local n = math.random(1, 100)
        return string.format("math.ceil(%s) == %s", fmt_num(n), fmt_num(n))
    end,
    function()
        local n = math.random(1, 100)
        return string.format("math.floor(math.sqrt(%s * %s) + 0.5) == %s", fmt_num(n), fmt_num(n), fmt_num(n))
    end,
    function()
        local n = math.random(1, 100)
        return string.format("(%s * 2) %% 2 == 0", fmt_num(n))
    end,
    function()
        local a = math.random(1, 50)
        local b = math.random(1, 50)
        return string.format("math.max(%s, %s) >= math.min(%s, %s)", fmt_num(a), fmt_num(b), fmt_num(a), fmt_num(b))
    end,
    function()
        local n = math.random(1, 100)
        return string.format("-(-%s) == %s", fmt_num(n), fmt_num(n))
    end,
    -- type / string identities
    function()
        local n = math.random(1, 100)
        return string.format("type(%s) == \"number\"", fmt_num(n))
    end,
    function()
        local n = math.random(1, 100)
        return string.format("tostring(%s) == tostring(%s)", fmt_num(n), fmt_num(n))
    end,
    function()
        local n = math.random(1, 30)
        return string.format("#string.rep(\"x\", %s) == %s", fmt_num(n), fmt_num(n))
    end,
    -- boolean tautology (law of excluded middle)
    function()
        local a = math.random(1, 50)
        local b = math.random(51, 100)
        return string.format("(%s < %s) or (%s >= %s)", fmt_num(a), fmt_num(b), fmt_num(a), fmt_num(b))
    end,
}

-- Opaque predicates that always evaluate to false. Mirrors the true set
-- so a stripper that only recognizes one family will still miss the other.
local FALSE_PREDICATES = {
    function()
        local n = math.random(10, 100)
        return string.format("%s %% %s ~= 0", fmt_num(n), fmt_num(n))
    end,
    function()
        local n = math.random(1, 100)
        return string.format("%s ~= %s", fmt_num(n), fmt_num(n))
    end,
    function()
        local n = math.random(1, 100)
        return string.format("%s > %s", fmt_num(n), fmt_num(n))
    end,
    function()
        -- NOTE: (not (a < b)) == (a >= b) is a TAUTOLOGY (always true), not a
        -- contradiction -- "not(a<b)" and "a>=b" are always equal to each
        -- other, so comparing them with == is always true. That would have
        -- been a silent correctness bug: a "dead" branch guarded by this
        -- would actually always run. Using (a>=b)==(a<b) instead, which
        -- compares two values that are always *different* (total order),
        -- so == is always false.
        local a = math.random(1, 50)
        local b = a + math.random(1, 50)
        return string.format("(%s >= %s) == (%s < %s)", fmt_num(a), fmt_num(b), fmt_num(a), fmt_num(b))
    end,
    function()
        return "false"
    end,
    function()
        local n = math.random(1, 100)
        return string.format("not (%s == %s)", fmt_num(n), fmt_num(n))
    end,
    function()
        local a = math.random(1, 50)
        local b = a + math.random(1, 50)
        return string.format("%s + %s ~= %s", fmt_num(a), fmt_num(b - a), fmt_num(b))
    end,
    -- bitwise identities
    function()
        local n = math.random(1, 1000)
        return string.format("bit32.bxor(%s, %s) ~= 0", fmt_num(n), fmt_num(n))
    end,
    function()
        local n = math.random(1, 1000)
        return string.format("bit32.band(%s, %s) ~= %s", fmt_num(n), fmt_num(n), fmt_num(n))
    end,
    -- math identities
    function()
        local n = math.random(1, 100)
        return string.format("math.abs(%s) < 0", fmt_num(n))
    end,
    function()
        local n = math.random(1, 100)
        return string.format("math.floor(%s) ~= %s", fmt_num(n), fmt_num(n))
    end,
    function()
        local n = math.random(1, 100)
        return string.format("math.floor(math.sqrt(%s * %s) + 0.5) ~= %s", fmt_num(n), fmt_num(n), fmt_num(n))
    end,
    function()
        local n = math.random(1, 100)
        return string.format("-(-%s) ~= %s", fmt_num(n), fmt_num(n))
    end,
    -- type / string identities
    function()
        local n = math.random(1, 100)
        return string.format("type(%s) == \"string\"", fmt_num(n))
    end,
    function()
        local n = math.random(1, 100)
        return string.format("tostring(%s) ~= tostring(%s)", fmt_num(n), fmt_num(n))
    end,
    function()
        local n = math.random(1, 30)
        return string.format("#string.rep(\"x\", %s) ~= %s", fmt_num(n), fmt_num(n))
    end,
    -- boolean contradiction
    function()
        local a = math.random(1, 50)
        local b = math.random(51, 100)
        return string.format("(%s < %s) and (%s >= %s)", fmt_num(a), fmt_num(b), fmt_num(a), fmt_num(b))
    end,
}

-- Forward-declared so the two can recurse into each other when composing
-- nested/compound predicates (e.g. TRUE and TRUE, TRUE or FALSE, ...).
-- This multiplies the number of distinct surface forms combinatorially
-- instead of just cycling through a fixed template list, which is what
-- makes textual/regex-based signature stripping much harder.
local random_true_predicate
local random_false_predicate

random_true_predicate = function(depth)
    depth = depth or 0
    if depth >= 2 or math.random() < 0.55 then
        local expr = TRUE_PREDICATES[math.random(#TRUE_PREDICATES)]()
        if math.random() < 0.15 then
            -- occasionally hide the raw expression behind an IIFE so a
            -- naive "if <literal predicate> then" text scan misses it
            expr = "(function() return " .. expr .. " end)()"
        end
        return expr
    end
    local choice = math.random(3)
    if choice == 1 then
        return "(" .. random_true_predicate(depth + 1) .. ") and (" .. random_true_predicate(depth + 1) .. ")"
    elseif choice == 2 then
        return "(" .. random_true_predicate(depth + 1) .. ") or (" .. random_false_predicate(depth + 1) .. ")"
    else
        return "(" .. random_false_predicate(depth + 1) .. ") or (" .. random_true_predicate(depth + 1) .. ")"
    end
end

random_false_predicate = function(depth)
    depth = depth or 0
    if depth >= 2 or math.random() < 0.55 then
        local expr = FALSE_PREDICATES[math.random(#FALSE_PREDICATES)]()
        if math.random() < 0.15 then
            expr = "(function() return " .. expr .. " end)()"
        end
        return expr
    end
    local choice = math.random(2)
    if choice == 1 then
        return "(" .. random_false_predicate(depth + 1) .. ") and (" .. random_true_predicate(depth + 1) .. ")"
    else
        return "(" .. random_true_predicate(depth + 1) .. ") and (" .. random_false_predicate(depth + 1) .. ")"
    end
end

local function countChar(s, ch)
    local count = 0
    for _ in s:gmatch(ch) do count = count + 1 end
    return count
end

local function isBalanced(stmt)
    local stripped = stmt:gsub('"[^"]*"', ""):gsub("'[^']*'", ""):gsub("%-%-[^\n]*", "")
    local open_paren = countChar(stripped, "%(")
    local close_paren = countChar(stripped, "%)")
    local open_brace = countChar(stripped, "%{")
    local close_brace = countChar(stripped, "%}")
    local open_bracket = countChar(stripped, "%[")
    local close_bracket = countChar(stripped, "%]")
    return open_paren == close_paren and open_brace == close_brace and open_bracket == close_bracket
end

-- Decoy statements dropped into dead branches. Real (if inert) Lua
-- statements rather than a bare "-- dead" comment, so a human or tool
-- skimming the diff can't instantly flag the branch as filler.
local DECOY_TEMPLATES = {
    function()
        local name = "_ox" .. math.random(1000, 9999)
        local a, b = math.random(1, 100), math.random(1, 100)
        return string.format("local %s = %s + %s", name, fmt_num(a), fmt_num(b))
    end,
    function()
        local name = "_dz" .. math.random(1000, 9999)
        return string.format("local %s = tostring(%s)", name, fmt_num(math.random(1, 1000)))
    end,
    function()
        local name = "_qv" .. math.random(1000, 9999)
        return string.format("local %s = string.rep(\"a\", %s)", name, fmt_num(math.random(1, 20)))
    end,
    function()
        local name = "_kr" .. math.random(1000, 9999)
        return string.format("local %s = bit32.band(%s, %s)", name, fmt_num(math.random(1, 1000)), fmt_num(math.random(1, 1000)))
    end,
}

local function random_decoy_line(ws)
    return ws .. "    " .. DECOY_TEMPLATES[math.random(#DECOY_TEMPLATES)]()
end

local function emit_decoy_lines(output, ws)
    local n = math.random(1, 2)
    for _ = 1, n do
        table.insert(output, random_decoy_line(ws))
    end
end

local function emit_real_block(output, ws, block_lines)
    for _, bl in ipairs(block_lines) do
        table.insert(output, ws .. "    " .. bl:gsub("^%s*", ""))
    end
end

-- Several distinct wrapping shapes, chosen at random (weighted) per
-- injection instead of a fixed "every 3rd one" pattern. A deterministic
-- cadence is itself a fingerprint; randomizing it removes that tell and
-- means a deobfuscator can't rely on structural position alone.
local WRAP_STYLES = {
    { style = "true_only",  weight = 40 },
    { style = "true_false", weight = 25 },
    { style = "false_else", weight = 20 },
    { style = "false_true", weight = 15 },
}

local function pick_wrap_style()
    local total = 0
    for _, w in ipairs(WRAP_STYLES) do total = total + w.weight end
    local r = math.random(total)
    local acc = 0
    for _, w in ipairs(WRAP_STYLES) do
        acc = acc + w.weight
        if r <= acc then return w.style end
    end
    return WRAP_STYLES[1].style
end

local function emit_wrapped_block(output, ws, block_lines)
    local style = pick_wrap_style()

    if style == "true_only" then
        table.insert(output, ws .. "if " .. random_true_predicate() .. " then")
        emit_real_block(output, ws, block_lines)
        table.insert(output, ws .. "end")

    elseif style == "true_false" then
        table.insert(output, ws .. "if " .. random_true_predicate() .. " then")
        emit_real_block(output, ws, block_lines)
        table.insert(output, ws .. "elseif " .. random_false_predicate() .. " then")
        emit_decoy_lines(output, ws)
        table.insert(output, ws .. "end")

    elseif style == "false_else" then
        -- real code lives in the "else" of a provably-false guard
        table.insert(output, ws .. "if " .. random_false_predicate() .. " then")
        emit_decoy_lines(output, ws)
        table.insert(output, ws .. "else")
        emit_real_block(output, ws, block_lines)
        table.insert(output, ws .. "end")

    else -- "false_true"
        table.insert(output, ws .. "if " .. random_false_predicate() .. " then")
        emit_decoy_lines(output, ws)
        table.insert(output, ws .. "elseif " .. random_true_predicate() .. " then")
        emit_real_block(output, ws, block_lines)
        table.insert(output, ws .. "end")
    end
end

-- Keywords that should NOT be wrapped (they start blocks or are part of control flow)
local SKIP_PATTERNS = {
    "^%s*$",
    "^%s*%-%-",
    "^%s*if%s",
    "^%s*then%s*$",
    "^%s*else[^%w_]",
    "^%s*else%s*$",
    "^%s*elseif%s",
    "^%s*end[^%w_]",
    "^%s*end%s*$",
    "^%s*for%s",
    "^%s*while%s",
    "^%s*do%s*$",
    "^%s*repeat%s*$",
    "^%s*until%s",
    "^%s*function%s",
    "^%s*local%s+function%s",
    "^%s*local%s+.-%s*=%s*function%s",
    "^%s*module%s",
    "^%s*break[^%w_]",
    "^%s*break%s*$",
    "^%s*return%s",
    "^%s*[%)}%]]",

    -- LUAU SPECIFIC PATTERNS
    "^%s*type%s+%w+%s*=",           -- type alias
    "^%s*export%s+type%s",           -- export type
    "^%s*%w+%s*:%s*%w+%s*=",        -- typed variable: local x: number = 5
    "^%s*local%s+%w+%s*:%s*%w+",    -- typed local
    "^%s*function%s+%w+%s*:%s*%w+", -- typed function
    "^%s*function%s+%w+%s*%(.-%)%s*:%s*%w+", -- function with return type
    "^%s*%w+%s*:%s*%w+%s*%(",      -- method with type annotation
    "^%s*interface%s+%w+",          -- interface
    "^%s*class%s+%w+",              -- class (if Luau ever adds this)
    "^%s*%w+%s*%?=",               -- ?? operator
    "^%s*%w+%s*%?%.",
    "^%s*%w+%s*%?%[",
    "^%s*%w+%s*%?%(",
}

local function should_skip(line)
    for _, pat in ipairs(SKIP_PATTERNS) do
        if line:match(pat) then
            return true
        end
    end
    return false
end

-- Skip strings in code, returns position after the string
-- Enhanced for Luau multi-line strings
local function skip_string(code, pos)
    local char = code:sub(pos, pos)
    if char == '"' or char == "'" then
        local quote = char
        pos = pos + 1
        while pos <= #code do
            local c = code:sub(pos, pos)
            if c == "\\" then
                pos = pos + 2
            elseif c == quote then
                return pos + 1
            else
                pos = pos + 1
            end
        end
    elseif code:sub(pos, pos + 2) == "[[" then
        local _, end_pos = code:find("]]", pos, true)
        return end_pos and end_pos + 1 or pos
    elseif code:sub(pos, pos + 3) == "[==[" then
        local _, end_pos = code:find("]==]", pos, true)
        return end_pos and end_pos + 1 or pos
    elseif code:sub(pos, pos + 4) == "[===[[" then
        local _, end_pos = code:find("]===]", pos, true)
        return end_pos and end_pos + 1 or pos
    elseif code:sub(pos, pos + 5) == "[====[[" then
        local _, end_pos = code:find("]====]", pos, true)
        return end_pos and end_pos + 1 or pos
    -- Luau supports even more equals signs
    elseif code:sub(pos, pos + 6) == "[=====[[" then
        local _, end_pos = code:find("]=====]", pos, true)
        return end_pos and end_pos + 1 or pos
    end
    return pos
end

-- Check if a line contains the keyword "local" (for variable declarations)
-- This is needed because local vars must stay at the same scope level
local function is_local_declaration(line)
    return line:match("^%s*local%s+%w") ~= nil
end

-- Check if line is a Luau type annotation
local function is_type_annotation(line)
    return line:match("^%s*type%s+%w+") ~= nil or
           line:match("^%s*export%s+type%s") ~= nil or
           line:match("^%s*interface%s+%w+") ~= nil
end

local function block_delta(line)
    local stripped = line:gsub('"[^"\\]*(\\.[^"\\]*)*"', "")
                         :gsub("'[^'\\]*(\\.[^'\\]*)*'", "")
                         :gsub("%-%-[^\n]*", "")
    local delta = 0
    if stripped:match("^%s*if%s") and stripped:match("%sthen%s*$") then delta = delta + 1 end
    if stripped:match("^%s*for%s") and stripped:match("%sdo%s*$") then delta = delta + 1 end
    if stripped:match("^%s*while%s") and stripped:match("%sdo%s*$") then delta = delta + 1 end
    if stripped:match("^%s*function%s") or stripped:match("^%s*local%s+function%s") or
        stripped:match("^%s*local%s+.-%s*=%s*function%s") then delta = delta + 1 end
    if stripped:match("^%s*do%s*$") then delta = delta + 1 end
    if stripped:match("^%s*repeat%s*$") then delta = delta + 1 end
    if stripped:match("^%s*end[^%w_]") or stripped:match("^%s*end%s*$") then delta = delta - 1 end
    if stripped:match("^%s*until%s") then delta = delta - 1 end
    return delta
end

local function starts_control_block(line)
    return block_delta(line) > 0
end

local function copy_control_block(lines, start_index, output)
    local depth = 0
    local i = start_index
    while i <= #lines do
        table.insert(output, lines[i])
        depth = depth + block_delta(lines[i])
        i = i + 1
        if depth <= 0 then break end
    end
    return i
end

-- Check if line contains Luau null coalescing operator (??)
local function contains_null_coalescing(line)
    return line:match("%?%?") ~= nil
end

-- Check if line contains Luau optional chaining (?.)
local function contains_optional_chaining(line)
    return line:match("%?%.") ~= nil or
           line:match("%?%[") ~= nil or
           line:match("%?%(") ~= nil
end

function OpaquePredicateInjector.process(code)
    local lines = {}
    for line in code:gmatch("[^\n]*") do
        table.insert(lines, line)
    end

    local output = {}
    local inject_count = 0

    local i = 1
    while i <= #lines do
        local line = lines[i]
        local trimmed = line:gsub("^%s*", ""):gsub("%s+$", "")

        -- Skip Luau type declarations entirely
        if is_type_annotation(line) then
            table.insert(output, line)
            i = i + 1
            -- Skip any continuation lines for type declarations
            while i <= #lines do
                local next_line = lines[i]
                local next_trimmed = next_line:gsub("^%s*", ""):gsub("%s+$", "")
                if next_trimmed == "" or next_trimmed:match("^type") or next_trimmed:match("^export") then
                    break
                end
                table.insert(output, next_line)
                i = i + 1
            end
        elseif starts_control_block(line) then
            i = copy_control_block(lines, i, output)
        elseif should_skip(line) or not line:match("%S") then
            table.insert(output, line)
            i = i + 1
            while i <= #lines do
                local next_trimmed = lines[i]:gsub("^%s*", ""):gsub("%s+$", "")
                if next_trimmed == "" then break end
                local last = output[#output]:gsub("^%s*", ""):gsub("%s+$", "")
                if next_trimmed:match("^:") or last:match("=%s*$") or last:match("{%s*$") or last:match(",%s*$") then
                    table.insert(output, lines[i])
                    i = i + 1
                else
                    break
                end
            end
        else
            local ws = line:match("^(%s*)") or ""
            local stmt = trimmed

            if is_local_declaration(line) then
                local skip_block = {line}
                i = i + 1
                local brace_depth = 0
                local bracket_depth = 0
                local paren_depth = 0
                -- Calculate initial depth from first line
                for ch in line:gmatch(".") do
                    if ch == "{" then brace_depth = brace_depth + 1
                    elseif ch == "}" then brace_depth = brace_depth - 1
                    elseif ch == "[" then bracket_depth = bracket_depth + 1
                    elseif ch == "]" then bracket_depth = bracket_depth - 1
                    elseif ch == "(" then paren_depth = paren_depth + 1
                    elseif ch == ")" then paren_depth = paren_depth - 1 end
                end
                while i <= #lines and (brace_depth > 0 or bracket_depth > 0 or paren_depth > 0) do
                    local next_trimmed = lines[i]:gsub("^%s*", ""):gsub("%s+$", "")
                    if next_trimmed == "" and brace_depth <= 0 and bracket_depth <= 0 and paren_depth <= 0 then break end
                    table.insert(skip_block, lines[i])
                    for ch in lines[i]:gmatch(".") do
                        if ch == "{" then brace_depth = brace_depth + 1
                        elseif ch == "}" then brace_depth = brace_depth - 1
                        elseif ch == "[" then bracket_depth = bracket_depth + 1
                        elseif ch == "]" then bracket_depth = bracket_depth - 1
                        elseif ch == "(" then paren_depth = paren_depth + 1
                        elseif ch == ")" then paren_depth = paren_depth - 1 end
                    end
                    i = i + 1
                end
                for _, sl in ipairs(skip_block) do
                    table.insert(output, sl)
                end
            else
                local block_lines = {line}
                local j = i + 1
                local brace_depth = 0
                local bracket_depth = 0
                local paren_depth = 0
                for ch in line:gmatch(".") do
                    if ch == "{" then brace_depth = brace_depth + 1
                    elseif ch == "}" then brace_depth = brace_depth - 1
                    elseif ch == "[" then bracket_depth = bracket_depth + 1
                    elseif ch == "]" then bracket_depth = bracket_depth - 1
                    elseif ch == "(" then paren_depth = paren_depth + 1
                    elseif ch == ")" then paren_depth = paren_depth - 1 end
                end
                while j <= #lines do
                    local next_line = lines[j]
                    local next_trimmed = next_line:gsub("^%s*", ""):gsub("%s+$", "")
                    if next_trimmed == "" and brace_depth <= 0 and bracket_depth <= 0 and paren_depth <= 0 then break end
                    if (next_trimmed == "end" or next_trimmed == "else" or next_trimmed:match("^then") or next_trimmed:match("^elseif")) and brace_depth <= 0 and bracket_depth <= 0 and paren_depth <= 0 then break end
                    if next_trimmed:match("^local%s") and brace_depth <= 0 and bracket_depth <= 0 and paren_depth <= 0 then break end
                    -- Luau type annotations break
                    if next_trimmed:match("^type%s") and brace_depth <= 0 and bracket_depth <= 0 and paren_depth <= 0 then break end
                    local last = block_lines[#block_lines]:gsub("^%s*", ""):gsub("%s+$", "")
                    local needs_continuation = next_trimmed:match("^:") or last:match("=%s*$") or last:match("{%s*$") or last:match(",%s*$")
                    local combined = table.concat(block_lines, " ") .. " " .. next_trimmed
                    table.insert(block_lines, next_line)
                    for ch in next_line:gmatch(".") do
                        if ch == "{" then brace_depth = brace_depth + 1
                        elseif ch == "}" then brace_depth = brace_depth - 1
                        elseif ch == "[" then bracket_depth = bracket_depth + 1
                        elseif ch == "]" then bracket_depth = bracket_depth - 1
                        elseif ch == "(" then paren_depth = paren_depth + 1
                        elseif ch == ")" then paren_depth = paren_depth - 1 end
                    end
                    j = j + 1
                    if isBalanced(combined) and not needs_continuation and brace_depth <= 0 and bracket_depth <= 0 and paren_depth <= 0 then break end
                end

                -- A break/return inside the block must keep passing through to
                -- whatever loop/function actually encloses it. Only "if" wraps
                -- are used anywhere in emit_wrapped_block (never while/repeat),
                -- so that control-flow semantics are always preserved here.
                inject_count = inject_count + 1
                emit_wrapped_block(output, ws, block_lines)

                i = j
            end
        end
    end

    return table.concat(output, "\n")
end

return OpaquePredicateInjector
