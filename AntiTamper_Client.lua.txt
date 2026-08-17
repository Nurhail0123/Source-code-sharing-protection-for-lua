--!strict
-- ANTI-TAMPER — CLIENT
-- Letakkan di: StarterPlayerScripts (sebagai LocalScript)
-- CATATAN PENTING: kode di client tetap bisa dibaca/dimodifikasi oleh exploiter.
-- Layer ini hanya memperlambat & mendeteksi — keputusan final (kick, reward, damage)
-- WAJIB divalidasi ulang di server (lihat AntiTamper_Server.lua).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local remotesFolder = ReplicatedStorage:WaitForChild("_atr")
local heartbeatEvent = remotesFolder:WaitForChild("hb") :: RemoteEvent
local reportEvent = remotesFolder:WaitForChild("rp") :: RemoteEvent
local actionEvent = remotesFolder:WaitForChild("ac") :: RemoteEvent

----------------------------------------------------------------
-- 2) OBFUSCATION SEDERHANA (string encoding saat runtime)
-- Ini contoh manual untuk string sensitif. Untuk obfuscation penuh
-- (nama variabel acak, control-flow flattening, minifikasi) pakai tool
-- khusus (mis. Luraph, Moonsec) pada tahap build sebelum publish.
----------------------------------------------------------------
local function xorDecode(encoded: { number }, key: number): string
	local chars = {}
	for i, b in encoded do
		chars[i] = string.char((b ~ key) % 256)
	end
	return table.concat(chars)
end

local KEY = 42
-- contoh: string "Anomaly" ter-encode, baru didekode saat dipakai
local encodedLabel = { 15, 60, 66, 68, 60, 74, 79 }
local ANOMALY_LABEL = xorDecode(encodedLabel, KEY)

----------------------------------------------------------------
-- 3) INTEGRITY CHECK
-- Simpan referensi fungsi asli, lalu cek berkala apakah exploiter
-- mengganti (hook) fungsi tsb — pola umum untuk spy/replace payload.
----------------------------------------------------------------
local originalFireServer = actionEvent.FireServer

local function checkFunctionIntegrity(): boolean
	return actionEvent.FireServer == originalFireServer
end

----------------------------------------------------------------
-- 4) DETEKSI LINGKUNGAN EXPLOIT
-- Fungsi/global berikut TIDAK ADA di client Roblox resmi; kemunculannya
-- mengindikasikan game dijalankan lewat exploit executor.
-- (Best-effort — executor baru bisa menyamarkan sebagian nama ini.)
----------------------------------------------------------------
local SUSPICIOUS_GLOBALS = {
	"getgenv", "hookfunction", "hookmetamethod", "getrawmetatable",
	"identifyexecutor", "is_sirhurt_closure", "syn", "KRNL_LOADED",
	"WRD", "getconnections", "getcallingscript", "checkcaller",
}

local function detectExploitEnvironment(): string?
	local env = getfenv(0) :: { [string]: any }
	for _, name in SUSPICIOUS_GLOBALS do
		if env[name] ~= nil or (_G :: any)[name] ~= nil then
			return name
		end
	end
	return nil
end

----------------------------------------------------------------
-- LOOP UTAMA: heartbeat integrity + deteksi periodik
----------------------------------------------------------------
local versionTag = "v1-" .. tostring(game.PlaceVersion)

task.spawn(function()
	while true do
		heartbeatEvent:FireServer(versionTag)

		if not checkFunctionIntegrity() then
			reportEvent:FireServer("function_hooked:" .. ANOMALY_LABEL)
		end

		local hit = detectExploitEnvironment()
		if hit then
			reportEvent:FireServer("exploit_env:" .. hit)
		end

		-- interval acak agar pola timing tidak mudah diprediksi/dipatch
		task.wait(5 + math.random() * 3)
	end
end)
