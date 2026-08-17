local CFF = {}

pcall(function()
	math.randomseed(os.time() + (os.clock() and math.floor(os.clock() * 1000) or 0))
end)

--============================================================================
-- 1) LEXER
--============================================================================

local function isDigit(c) return c >= "0" and c <= "9" end
local function isAlpha(c) return c == "_" or (c >= "a" and c <= "z") or (c >= "A" and c <= "Z") end
local function isAlnum(c) return isAlpha(c) or isDigit(c) end

local THREE_CHAR_OPS = { ["..."] = true, ["..="] = true, ["//="] = true }
local TWO_CHAR_OPS = {
	["=="] = true, ["~="] = true, ["<="] = true, [">="] = true, ["//"] = true,
	["::"] = true, [".."] = true, ["->"] = true,
	["+="] = true, ["-="] = true, ["*="] = true, ["/="] = true, ["%="] = true, ["^="] = true,
	["<<"] = true, [">>"] = true,
}

local function lex(src)
	local toks = {}
	local i, n = 1, #src
	local function sub(a, b) return src:sub(a, b) end

	while i <= n do
		local c = sub(i, i)
		if c == "\n" or c:match("%s") then
			i = i + 1
		elseif c == "-" and sub(i + 1, i + 1) == "-" then
			i = i + 2
			if sub(i, i) == "[" then
				local j, eq = i + 1, 0
				while sub(j, j) == "=" do eq = eq + 1; j = j + 1 end
				if sub(j, j) == "[" then
					local closePat = "]" .. string.rep("=", eq) .. "]"
					local closeIdx = src:find(closePat, j + 1, true)
					i = closeIdx and (closeIdx + #closePat) or (n + 1)
				else
					while i <= n and sub(i, i) ~= "\n" do i = i + 1 end
				end
			else
				while i <= n and sub(i, i) ~= "\n" do i = i + 1 end
			end
		elseif c == "[" and (sub(i + 1, i + 1) == "[" or sub(i + 1, i + 1) == "=") then
			local j, eq = i + 1, 0
			while sub(j, j) == "=" do eq = eq + 1; j = j + 1 end
			if sub(j, j) == "[" then
				local closePat = "]" .. string.rep("=", eq) .. "]"
				local closeIdx = src:find(closePat, j + 1, true)
				local stop = closeIdx and (closeIdx + #closePat - 1) or n
				table.insert(toks, { t = "string", v = sub(i, stop) })
				i = stop + 1
			else
				table.insert(toks, { t = "op", v = "[" })
				i = i + 1
			end
		elseif c == '"' or c == "'" then
			local q, j, buf = c, i + 1, { c }
			while j <= n do
				local cc = sub(j, j)
				buf[#buf + 1] = cc
				if cc == "\\" then
					j = j + 1
					if j <= n then buf[#buf + 1] = sub(j, j) end
				elseif cc == q then
					j = j + 1
					break
				elseif cc == "\n" then
					break
				end
				j = j + 1
			end
			i = j
			table.insert(toks, { t = "string", v = table.concat(buf) })
		elseif c == "`" then
			local j, buf, depth = i + 1, { c }, 0
			while j <= n do
				local cc = sub(j, j)
				buf[#buf + 1] = cc
				if cc == "\\" then
					j = j + 1
					if j <= n then buf[#buf + 1] = sub(j, j) end
				elseif cc == "{" then
					depth = depth + 1
				elseif cc == "}" then
					depth = depth - 1
				elseif cc == "`" and depth <= 0 then
					j = j + 1
					break
				end
				j = j + 1
			end
			i = j
			table.insert(toks, { t = "string", v = table.concat(buf) })
		elseif isDigit(c) or (c == "." and isDigit(sub(i + 1, i + 1))) then
			local j = i
			if c == "0" and (sub(i + 1, i + 1) == "x" or sub(i + 1, i + 1) == "X") then
				j = i + 2
				while sub(j, j):match("[0-9a-fA-F]") do j = j + 1 end
				if sub(j, j) == "." then
					j = j + 1
					while sub(j, j):match("[0-9a-fA-F]") do j = j + 1 end
				end
				if sub(j, j) == "p" or sub(j, j) == "P" then
					j = j + 1
					if sub(j, j) == "+" or sub(j, j) == "-" then j = j + 1 end
					while isDigit(sub(j, j)) do j = j + 1 end
				end
			else
				while isDigit(sub(j, j)) do j = j + 1 end
				if sub(j, j) == "." then
					j = j + 1
					while isDigit(sub(j, j)) do j = j + 1 end
				end
				if sub(j, j) == "e" or sub(j, j) == "E" then
					j = j + 1
					if sub(j, j) == "+" or sub(j, j) == "-" then j = j + 1 end
					while isDigit(sub(j, j)) do j = j + 1 end
				end
			end
			table.insert(toks, { t = "number", v = sub(i, j - 1) })
			i = j
		elseif isAlpha(c) then
			local j = i
			while j <= n and isAlnum(sub(j, j)) do j = j + 1 end
			table.insert(toks, { t = "name", v = sub(i, j - 1) })
			i = j
		else
			local three, two = sub(i, i + 2), sub(i, i + 1)
			if THREE_CHAR_OPS[three] then
				table.insert(toks, { t = "op", v = three }); i = i + 3
			elseif TWO_CHAR_OPS[two] then
				table.insert(toks, { t = "op", v = two }); i = i + 2
			else
				table.insert(toks, { t = "op", v = c }); i = i + 1
			end
		end
	end
	table.insert(toks, { t = "eof", v = "" })
	return toks
end

--============================================================================
-- 2) UTIL: nama acak, unescape string Lua, encode string/number literal
--============================================================================

local LUA_KEYWORDS = {
	["and"] = true, ["break"] = true, ["do"] = true, ["else"] = true, ["elseif"] = true,
	["end"] = true, ["false"] = true, ["for"] = true, ["function"] = true, ["goto"] = true,
	["if"] = true, ["in"] = true, ["local"] = true, ["nil"] = true, ["not"] = true,
	["or"] = true, ["repeat"] = true, ["return"] = true, ["then"] = true, ["true"] = true,
	["until"] = true, ["while"] = true, ["continue"] = true,
}

local function randomName(usedSet)
	local pool = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
	while true do
		local len = math.random(4, 8)
		local buf = { "_" }
		for _ = 1, len do
			local idx = math.random(1, #pool)
			buf[#buf + 1] = pool:sub(idx, idx)
		end
		local name = table.concat(buf)
		if not usedSet[name] and not LUA_KEYWORDS[name] then
			usedSet[name] = true
			return name
		end
	end
end

-- Ubah token string mentah (termasuk kutip, mis. `"hi\n"`) jadi nilai aslinya.
-- Return nil kalau ada escape yang gak dikenali (biar aman, gak dipaksa).
local function luaUnescape(raw)
	local q = raw:sub(1, 1)
	if q ~= '"' and q ~= "'" then return nil end
	if raw:sub(-1) ~= q or #raw < 2 then return nil end
	local inner = raw:sub(2, #raw - 1)
	local out, i, n = {}, 1, #inner
	while i <= n do
		local c = inner:sub(i, i)
		if c == "\\" then
			local d = inner:sub(i + 1, i + 1)
			if d == "n" then out[#out + 1] = "\n"; i = i + 2
			elseif d == "t" then out[#out + 1] = "\t"; i = i + 2
			elseif d == "r" then out[#out + 1] = "\r"; i = i + 2
			elseif d == "a" then out[#out + 1] = "\a"; i = i + 2
			elseif d == "b" then out[#out + 1] = "\b"; i = i + 2
			elseif d == "f" then out[#out + 1] = "\f"; i = i + 2
			elseif d == "v" then out[#out + 1] = "\v"; i = i + 2
			elseif d == "\\" then out[#out + 1] = "\\"; i = i + 2
			elseif d == '"' then out[#out + 1] = '"'; i = i + 2
			elseif d == "'" then out[#out + 1] = "'"; i = i + 2
			elseif d == "\n" then out[#out + 1] = "\n"; i = i + 2
			elseif d == "x" then
				local hex = inner:sub(i + 2, i + 3)
				if hex:match("^%x%x$") then
					out[#out + 1] = string.char(tonumber(hex, 16))
					i = i + 4
				else
					return nil
				end
			elseif d == "z" then
				i = i + 2
				while inner:sub(i, i):match("%s") do i = i + 1 end
			elseif d:match("%d") then
				local j, digits = i + 1, ""
				while j <= n and #digits < 3 and inner:sub(j, j):match("%d") do
					digits = digits .. inner:sub(j, j)
					j = j + 1
				end
				local code = tonumber(digits)
				if not code or code > 255 then return nil end
				out[#out + 1] = string.char(code)
				i = j
			else
				return nil
			end
		else
			out[#out + 1] = c
			i = i + 1
		end
	end
	return table.concat(out)
end

local function encodeStringLiteral(value, key)
	local parts = {}
	for i = 1, #value do
		local b = value:byte(i)
		parts[#parts + 1] = tostring((b ~ key) % 256)
	end
	return table.concat(parts, ",")
end

-- Cuma untuk integer non-negatif polos (tanpa titik/eksponen/hex).
local function encodeNumberLiteral(raw)
	if not raw:match("^%d+$") then return nil end
	local n = tonumber(raw)
	if not n or n ~= math.floor(n) then return nil end
	local a = math.random(0, n)
	local b = n - a
	return "(" .. a .. "+" .. b .. ")"
end

--============================================================================
-- 3) PARSER
--    Ekspresi/pernyataan "mentah" cuma ditandai batas tokennya (ta,tb) —
--    dirender belakangan lewat renderSpan() supaya rename/opaque/encode
--    bisa diterapkan presisi per-token, bukan tebak-tebak teks.
--============================================================================

local ASSIGN_OPS = { ["="] = true, ["+="] = true, ["-="] = true, ["*="] = true, ["/="] = true, ["//="] = true, ["%="] = true, ["^="] = true, ["..="] = true }
local BLOCK_TERM = { ["end"] = true, ["else"] = true, ["elseif"] = true, ["until"] = true }
local BINOP_PREC = {
	["or"] = 1, ["and"] = 2,
	["<"] = 3, [">"] = 3, ["<="] = 3, [">="] = 3, ["~="] = 3, ["=="] = 3,
	["|"] = 4, ["~"] = 5, ["&"] = 6, ["<<"] = 7, [">>"] = 7,
	[".."] = 8,
	["+"] = 9, ["-"] = 9,
	["*"] = 10, ["/"] = 10, ["//"] = 10, ["%"] = 10,
	["^"] = 12,
}

-- return: topStats, excludedPositions, parenWrapPositions
local function parseProgram(toks)
	local pos = 1
	local function cur() return toks[pos] end
	local function peek(o) return toks[pos + o] or toks[#toks] end
	local function advance() local t = toks[pos]; pos = pos + 1; return t end
	local function atEnd() return cur().t == "eof" end
	local function expect(v)
		if cur().v ~= v then
			error("CFF parse error: mengharapkan '" .. v .. "' tapi ketemu '" .. cur().v .. "'")
		end
		advance()
	end

	local excluded = {}
	local parenWrap = {}
	local function markExcluded(a, b) for k = a, b do excluded[k] = true end end

	local parseType, parseTypeAtom
	local parseExpr, parsePrimary, parseSuffixChain, parseArgs, parseTableCtor
	local skipFuncBody
	local parseBlock, parseStatement, parseIf, parseWhile, parseRepeat, parseDo, parseReturn

	function parseTypeAtom()
		local v = cur().v
		if v == "(" then
			advance()
			if cur().v ~= ")" then
				parseType()
				while cur().v == "," do advance(); parseType() end
			end
			expect(")")
			if cur().v == "->" then advance(); parseType() end
		elseif v == "{" then
			advance()
			local depth = 1
			while depth > 0 and not atEnd() do
				if cur().v == "{" then depth = depth + 1
				elseif cur().v == "}" then depth = depth - 1 end
				advance()
			end
		elseif v == "typeof" then
			advance(); expect("("); parseExpr(0); expect(")")
		elseif cur().t == "name" then
			advance()
			while cur().v == "." do advance(); if cur().t == "name" then advance() end end
			if cur().v == "<" then
				advance()
				parseType()
				while cur().v == "," do advance(); parseType() end
				if cur().v == ">" then advance() end
			end
		end
		if cur().v == "?" then advance() end
	end

	function parseType()
		parseTypeAtom()
		while cur().v == "|" or cur().v == "&" do advance(); parseTypeAtom() end
	end

	function skipFuncBody()
		if cur().v == "<" then
			advance()
			while cur().v ~= ">" and not atEnd() do advance() end
			if cur().v == ">" then advance() end
		end
		expect("(")
		while cur().v ~= ")" and not atEnd() do
			advance()
			if cur().v == ":" then advance(); parseType() end
			if cur().v == "," then advance() else break end
		end
		expect(")")
		if cur().v == ":" then advance(); parseType() end
		parseBlock({ ["end"] = true })
		expect("end")
	end

	function parsePrimary()
		local v, t = cur().v, cur().t
		if v == "nil" or v == "true" or v == "false" or v == "..." then
			advance()
		elseif t == "number" or t == "string" then
			advance()
		elseif v == "function" then
			local fnStart = pos
			advance()
			skipFuncBody()
			markExcluded(fnStart, pos - 1)
		elseif v == "if" then -- Luau if-expression: if c then a else b
			advance(); parseExpr(0); expect("then"); parseExpr(0)
			while cur().v == "elseif" do advance(); parseExpr(0); expect("then"); parseExpr(0) end
			expect("else"); parseExpr(0)
		elseif v == "{" then
			parseTableCtor()
		elseif v == "(" then
			advance(); parseExpr(0); expect(")")
			parseSuffixChain()
		elseif t == "name" then
			advance()
			parseSuffixChain()
		else
			error("CFF parse error: token tak terduga '" .. v .. "'")
		end
	end

	function parseSuffixChain()
		while true do
			local v = cur().v
			if v == "." then
				advance()
				if cur().t == "name" then markExcluded(pos, pos); advance() else error("CFF parse error: nama field diharapkan setelah '.'") end
			elseif v == "[" then
				advance(); parseExpr(0); expect("]")
			elseif v == ":" then
				advance()
				if cur().t == "name" then markExcluded(pos, pos); advance() else error("CFF parse error: nama method diharapkan setelah ':'") end
				parseArgs()
			elseif v == "(" or v == "{" or cur().t == "string" then
				parseArgs()
			else
				break
			end
		end
	end

	function parseArgs()
		local v = cur().v
		if v == "(" then
			advance()
			if cur().v ~= ")" then
				parseExpr(0)
				while cur().v == "," do advance(); parseExpr(0) end
			end
			expect(")")
		elseif v == "{" then
			parseTableCtor()
		elseif cur().t == "string" then
			-- gula sintaks `foo "str"` == `foo("str")`; ditandai supaya saat
			-- dirender dibungkus kurung, biar tetap valid walau stringnya
			-- diganti jadi pemanggilan fungsi decoder.
			parenWrap[pos] = true
			advance()
		else
			error("CFF parse error: argumen fungsi diharapkan")
		end
	end

	function parseTableCtor()
		expect("{")
		while cur().v ~= "}" and not atEnd() do
			if cur().v == "[" then
				advance(); parseExpr(0); expect("]"); expect("="); parseExpr(0)
			elseif cur().t == "name" and peek(1).v == "=" then
				markExcluded(pos, pos)
				advance(); advance(); parseExpr(0)
			else
				parseExpr(0)
			end
			if cur().v == "," or cur().v == ";" then advance() else break end
		end
		expect("}")
	end

	function parseExpr(minPrec)
		local v = cur().v
		if v == "not" or v == "#" or v == "-" or v == "~" then
			advance()
			parseExpr(12)
		else
			parsePrimary()
		end
		while true do
			local op = cur().v
			local prec = BINOP_PREC[op]
			if not prec or prec < minPrec then break end
			advance()
			parseExpr(prec + 1)
		end
	end

	local function captureSpan()
		local a = pos
		parseExpr(0)
		return a, pos - 1
	end

	local function isContinueStmt()
		local nx = peek(1).v
		if nx == "(" or nx == "," or nx == "." or nx == ":" or nx == "[" or ASSIGN_OPS[nx] then
			return false
		end
		return true
	end

	function parseIf()
		advance() -- 'if'
		local clauses = {}
		local a1, b1e = captureSpan()
		expect("then")
		local body1 = parseBlock({ ["elseif"] = true, ["else"] = true, ["end"] = true })
		clauses[#clauses + 1] = { condA = a1, condB = b1e, body = body1 }
		while cur().v == "elseif" do
			advance()
			local ai, bi = captureSpan()
			expect("then")
			local bodyi = parseBlock({ ["elseif"] = true, ["else"] = true, ["end"] = true })
			clauses[#clauses + 1] = { condA = ai, condB = bi, body = bodyi }
		end
		local elseBody = nil
		if cur().v == "else" then
			advance()
			elseBody = parseBlock({ ["end"] = true })
		end
		expect("end")
		return { kind = "If", clauses = clauses, elseBody = elseBody }
	end

	function parseWhile()
		advance() -- 'while'
		local a, b = captureSpan()
		expect("do")
		local body = parseBlock({ ["end"] = true })
		expect("end")
		return { kind = "While", condA = a, condB = b, body = body }
	end

	function parseRepeat()
		advance() -- 'repeat'
		local body = parseBlock({ ["until"] = true })
		expect("until")
		local a, b = captureSpan()
		return { kind = "Repeat", body = body, condA = a, condB = b }
	end

	function parseDo()
		advance() -- 'do'
		local body = parseBlock({ ["end"] = true })
		expect("end")
		return { kind = "Do", body = body }
	end

	function parseReturn()
		advance() -- 'return'
		local exA, exB = nil, nil
		if not (atEnd() or BLOCK_TERM[cur().v] or cur().v == ";") then
			local a = pos
			parseExpr(0)
			while cur().v == "," do advance(); parseExpr(0) end
			exA, exB = a, pos - 1
		end
		if cur().v == ";" then advance() end
		return { kind = "Return", exA = exA, exB = exB }
	end

	function parseStatement()
		local v = cur().v
		if v == "if" then return parseIf()
		elseif v == "while" then return parseWhile()
		elseif v == "repeat" then return parseRepeat()
		elseif v == "do" then return parseDo()
		elseif v == "break" then advance(); return { kind = "Break" }
		elseif v == "continue" and isContinueStmt() then advance(); return { kind = "Continue" }
		elseif v == "return" then return parseReturn()
		elseif v == "local" and peek(1).v == "function" then
			advance() -- 'local'
			advance() -- 'function'
			local fname = nil
			if cur().t == "name" then fname = cur().v; advance() end
			local sigStart = pos -- nama TIDAK ikut disalin ke span (function literal anonim gak boleh punya nama)
			skipFuncBody()
			markExcluded(sigStart, pos - 1)
			return { kind = "Local", names = fname and { fname } or {}, rhsA = sigStart, rhsB = pos - 1, rhsPrefix = "function " }
		elseif v == "local" then
			advance() -- 'local'
			local names = {}
			while true do
				if cur().t == "name" then names[#names + 1] = cur().v; advance() else break end
				if cur().v == "<" then
					advance()
					while cur().v ~= ">" and not atEnd() do advance() end
					if cur().v == ">" then advance() end
				end
				if cur().v == ":" then advance(); parseType() end
				if cur().v == "," then advance() else break end
			end
			local rhsA, rhsB = nil, nil
			if ASSIGN_OPS[cur().v] then
				advance()
				local a = pos
				parseExpr(0)
				while cur().v == "," do advance(); parseExpr(0) end
				rhsA, rhsB = a, pos - 1
			end
			return { kind = "Local", names = names, rhsA = rhsA, rhsB = rhsB }
		else
			local start = pos
			if v == "for" then
				advance()
				while true do
					if cur().t == "name" then advance() else break end
					if cur().v == ":" then advance(); parseType() end
					if cur().v == "," then advance() else break end
				end
				if cur().v == "=" then
					advance(); parseExpr(0)
					while cur().v == "," do advance(); parseExpr(0) end
				elseif cur().v == "in" then
					advance(); parseExpr(0)
					while cur().v == "," do advance(); parseExpr(0) end
				end
				expect("do")
				parseBlock({ ["end"] = true })
				expect("end")
				markExcluded(start, pos - 1)
			elseif v == "function" then
				advance()
				if cur().t == "name" then advance() end
				while cur().v == "." do advance(); if cur().t == "name" then advance() end end
				if cur().v == ":" then advance(); if cur().t == "name" then advance() end end
				skipFuncBody()
				markExcluded(start, pos - 1)
			elseif v == "::" then
				advance()
				if cur().t == "name" then markExcluded(pos, pos); advance() end
				expect("::")
			elseif v == "goto" then
				advance()
				if cur().t == "name" then markExcluded(pos, pos); advance() end
			else
				parseExpr(0)
				while cur().v == "," do advance(); parseExpr(0) end
				if ASSIGN_OPS[cur().v] then
					advance()
					parseExpr(0)
					while cur().v == "," do advance(); parseExpr(0) end
				end
			end
			return { kind = "Raw", ta = start, tb = pos - 1 }
		end
	end

	function parseBlock(terms)
		local stats = {}
		while not atEnd() and not terms[cur().v] do
			if cur().v == ";" then
				advance()
			else
				stats[#stats + 1] = parseStatement()
			end
		end
		return stats
	end

	local topStats = parseBlock({})
	return topStats, excluded, parenWrap
end

--============================================================================
-- 4) FLATTENER + CODEGEN
--============================================================================

local function uniqueStateNumbers(n)
	local used, out, i = {}, {}, 1
	while i <= n do
		local candidate = math.random(1000, 999999)
		if not used[candidate] then
			used[candidate] = true
			out[i] = candidate
			i = i + 1
		end
	end
	return out
end

function CFF.flatten(source, opts)
	opts = opts or {}
	local shuffle = if opts.shuffle == nil then true else opts.shuffle
	local renameVars = if opts.renameVars == nil then true else opts.renameVars
	local opaquePredicate = if opts.opaquePredicate == nil then true else opts.opaquePredicate
	local stringObfuscation = if opts.stringObfuscation == nil then true else opts.stringObfuscation

	local toks = lex(source)
	local topStats, excluded, parenWrap = parseProgram(toks)

	local usedNames = {}
	local stateVar = opts.stateVar or (renameVars and randomName(usedNames)) or "_CFF_S"
	usedNames[stateVar] = true

	-- ===== pass 1: kumpulin nama local yang perlu di-hoist =====
	local hoisted, hoistedSet = {}, {}
	local function hoist(name)
		if name ~= nil and name ~= "" and not hoistedSet[name] then
			hoistedSet[name] = true
			hoisted[#hoisted + 1] = name
		end
	end
	local function collectHoisted(stats)
		for _, s in ipairs(stats) do
			local k = s.kind
			if k == "Local" then
				for _, nm in ipairs(s.names) do hoist(nm) end
			elseif k == "If" then
				for _, cl in ipairs(s.clauses) do collectHoisted(cl.body) end
				if s.elseBody then collectHoisted(s.elseBody) end
			elseif k == "While" or k == "Repeat" or k == "Do" then
				collectHoisted(s.body)
			end
		end
	end
	collectHoisted(topStats)

	-- nama yang "gak aman" di-rename: muncul di posisi yang ditandai excluded
	-- (field/method name, key tabel, goto/label, ATAU di dalam body function/for
	-- yang gak diflatten & gak disentuh sama sekali)
	local unsafeNames = {}
	for k = 1, #toks do
		if excluded[k] and toks[k].t == "name" then
			unsafeNames[toks[k].v] = true
		end
	end

	local renameMap = {}
	if renameVars then
		for _, nm in ipairs(hoisted) do
			if not unsafeNames[nm] then
				renameMap[nm] = randomName(usedNames)
			end
		end
	end

	-- ===== string & integer literal obfuscation =====
	local constReplacements = {}
	local decoderName = nil
	local decoderUsed = false
	if stringObfuscation then
		decoderName = randomName(usedNames)
		for k = 1, #toks do
			local tok = toks[k]
			if tok.t == "string" then
				local q = tok.v:sub(1, 1)
				if q == '"' or q == "'" then
					local val = luaUnescape(tok.v)
					if val then
						local key = math.random(1, 250)
						constReplacements[k] = decoderName .. "(\"" .. encodeStringLiteral(val, key) .. "\"," .. key .. ")"
						decoderUsed = true
					end
				end
			elseif tok.t == "number" then
				local enc = encodeNumberLiteral(tok.v)
				if enc then constReplacements[k] = enc end
			end
		end
	end

	local function renderSpan(a, b)
		if a == nil then return nil end
		local parts = {}
		for k = a, b do
			local tok = toks[k]
			local piece = constReplacements[k]
			if piece == nil then
				if tok.t == "name" and not excluded[k] and renameMap[tok.v] then
					piece = renameMap[tok.v]
				else
					piece = tok.v
				end
			end
			if parenWrap[k] then piece = "(" .. piece .. ")" end
			parts[#parts + 1] = piece
		end
		return table.concat(parts, " ")
	end

	-- ===== pass 2: compile AST -> blok state =====
	local blocks = {}
	local nextId = 0
	local function newBlock()
		nextId = nextId + 1
		local b = { id = nextId, lines = {} }
		blocks[#blocks + 1] = b
		return b
	end
	local function emit(b, line) table.insert(b.lines, line) end

	local compileList, compileStat

	function compileStat(s, nxt, brk, cont)
		local kind = s.kind
		if kind == "Raw" then
			local b = newBlock()
			local txt = renderSpan(s.ta, s.tb)
			if txt and #txt > 0 then emit(b, txt) end
			emit(b, stateVar .. " = " .. nxt)
			return b.id
		elseif kind == "Local" then
			local b = newBlock()
			if s.rhsA and #s.names > 0 then
				local outNames = {}
				for i, nm in ipairs(s.names) do outNames[i] = renameMap[nm] or nm end
				local rendered = renderSpan(s.rhsA, s.rhsB)
				if s.rhsPrefix then rendered = s.rhsPrefix .. rendered end
				emit(b, table.concat(outNames, ", ") .. " = " .. rendered)
			end
			emit(b, stateVar .. " = " .. nxt)
			return b.id
		elseif kind == "Return" then
			local b = newBlock()
			if s.exA then emit(b, "return " .. renderSpan(s.exA, s.exB)) else emit(b, "return") end
			return b.id
		elseif kind == "Break" then
			if not brk then error("CFF: 'break' dipakai di luar loop") end
			local b = newBlock()
			emit(b, stateVar .. " = " .. brk)
			return b.id
		elseif kind == "Continue" then
			if not cont then error("CFF: 'continue' dipakai di luar loop") end
			local b = newBlock()
			emit(b, stateVar .. " = " .. cont)
			return b.id
		elseif kind == "Do" then
			return compileList(s.body, nxt, brk, cont)
		elseif kind == "If" then
			local elseEntry = nxt
			if s.elseBody then elseEntry = compileList(s.elseBody, nxt, brk, cont) end
			for i = #s.clauses, 1, -1 do
				local cl = s.clauses[i]
				local thenEntry = compileList(cl.body, nxt, brk, cont)
				local b = newBlock()
				emit(b, "if " .. renderSpan(cl.condA, cl.condB) .. " then " .. stateVar .. " = " .. thenEntry .. " else " .. stateVar .. " = " .. elseEntry .. " end")
				elseEntry = b.id
			end
			return elseEntry
		elseif kind == "While" then
			local header = newBlock()
			local bodyEntry = compileList(s.body, header.id, nxt, header.id)
			emit(header, "if " .. renderSpan(s.condA, s.condB) .. " then " .. stateVar .. " = " .. bodyEntry .. " else " .. stateVar .. " = " .. nxt .. " end")
			return header.id
		elseif kind == "Repeat" then
			local check = newBlock()
			local bodyEntry = compileList(s.body, check.id, nxt, check.id)
			emit(check, "if " .. renderSpan(s.condA, s.condB) .. " then " .. stateVar .. " = " .. nxt .. " else " .. stateVar .. " = " .. bodyEntry .. " end")
			return bodyEntry
		end
		error("CFF: kind statement tak dikenal: " .. tostring(kind))
	end

	function compileList(stats, nxt, brk, cont)
		local c = nxt
		for i = #stats, 1, -1 do
			c = compileStat(stats[i], c, brk, cont)
		end
		return c
	end

	local exitBlock = newBlock()
	emit(exitBlock, "break")
	local entry = compileList(topStats, exitBlock.id, nil, nil)

	local idMap = {}
	if shuffle then
		local nums = uniqueStateNumbers(#blocks)
		for i, b in ipairs(blocks) do idMap[b.id] = nums[i] end
	else
		for _, b in ipairs(blocks) do idMap[b.id] = b.id end
	end
	local function mapId(x)
		if type(x) == "number" then return idMap[x] or x end
		return x
	end

	-- ===== codegen akhir =====
	local out = {}
	if decoderUsed then
		table.insert(out, "local function " .. decoderName .. "(data, key)")
		table.insert(out, "local parts = {}")
		table.insert(out, "local idx = 0")
		table.insert(out, "for numStr in string.gmatch(data, \"%d+\") do")
		table.insert(out, "idx = idx + 1")
		table.insert(out, "parts[idx] = string.char(tonumber(numStr) ~ key)")
		table.insert(out, "end")
		table.insert(out, "return table.concat(parts)")
		table.insert(out, "end")
	end
	if #hoisted > 0 then
		local outHoisted = {}
		for i, nm in ipairs(hoisted) do outHoisted[i] = renameMap[nm] or nm end
		table.insert(out, "local " .. table.concat(outHoisted, ", "))
	end
	table.insert(out, "local " .. stateVar .. " = " .. mapId(entry))
	table.insert(out, "while true do")
	for idx, b in ipairs(blocks) do
		local kw = (idx == 1) and "if" or "elseif"
		local sid = mapId(b.id)
		local condText
		if opaquePredicate then
			condText = "(" .. stateVar .. " - " .. sid .. ") * (" .. stateVar .. " - " .. sid .. ") == 0"
		else
			condText = stateVar .. " == " .. sid
		end
		table.insert(out, kw .. " " .. condText .. " then")
		for _, ln in ipairs(b.lines) do
			local replaced = ln:gsub(stateVar .. " = (%d+)", function(numStr)
				return stateVar .. " = " .. mapId(tonumber(numStr))
			end)
			table.insert(out, replaced)
		end
	end
	table.insert(out, "end")
	table.insert(out, "end")
	return table.concat(out, "\n")
end

return CFF
