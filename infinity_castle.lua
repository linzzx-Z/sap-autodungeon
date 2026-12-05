local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local player = Players.LocalPlayer

-- Cegah jalan dobel di server yang sama (tetap jalan lagi setelah teleport)
if getgenv().IC_RUNNING == game.JobId then return end
getgenv().IC_RUNNING = game.JobId

local LOBBY_ID = 133151378618377
local DUNGEON_ID = 123202665987553

local TREADMILL = {
    Position = vector.create(0, 600.1904296875, 14990),
    Look = vector.create(0, 0, -1),
}

-- ===== Config =====
local CONFIG_FILE = "IC_config.json"

local DEFAULT = {
    ["Script URL"] = "https://raw.githubusercontent.com/linzzx-Z/linzzsap-autodungeon/refs/heads/main/infinity_castle.lua",
    ["Webhook URL"] = "",
    ["Dungeon"] = "Infinity Castle",
    ["Join Delay"] = 5,
    ["Retry Delay"] = 8,
    ["Team Size"] = 4,
    ["Team Source"] = "Both",
    ["Exclude Stages"] = { "InfinityCastle", "Dungeons", "DungeonPack" },
    ["Items To Track"] = { "Essence", "Golden Seal", "Demonic Syringe" },
    ["Uptime Hours"] = 3,
    ["Auto Ult"] = true,
    ["No Cutscenes"] = true,
    ["Dungeon Treadmill"] = true,
}

-- Footer dikunci, tidak bisa diubah lewat config
local FOOTER = "Infinity Castle | Inventory Monitor  |  @Linzzx Z"

local function loadConfig()
    local cfg = getgenv().ICConfig
    if type(cfg) == "table" then
        if writefile then pcall(writefile, CONFIG_FILE, HttpService:JSONEncode(cfg)) end
    elseif isfile and isfile(CONFIG_FILE) then
        local ok, d = pcall(function() return HttpService:JSONDecode(readfile(CONFIG_FILE)) end)
        if ok and type(d) == "table" then cfg = d end
    end
    cfg = cfg or {}
    for k, v in pairs(DEFAULT) do
        if cfg[k] == nil then cfg[k] = v end
    end
    return cfg
end

local CFG = loadConfig()

-- Jalankan lagi otomatis setelah teleport
if queue_on_teleport then
    if CFG["Script URL"] ~= "" then
        queue_on_teleport(('loadstring(game:HttpGet("%s"))()'):format(CFG["Script URL"]))
    else
        queue_on_teleport('loadstring(readfile("infinity_castle.lua"))()')
    end
end

local function ser(v, d)
    d = d or 0
    if type(v) == "table" then
        if d > 3 then return "{...}" end
        local out = {}
        for k, x in pairs(v) do
            table.insert(out, tostring(k) .. "=" .. ser(x, d + 1))
        end
        return "{" .. table.concat(out, ", ") .. "}"
    end
    return tostring(v)
end

-- ===== Item (dibaca dari attribute player: <Nama>Count) =====
local ORDER = CFG["Items To Track"]

local function norm(s)
    return (tostring(s):lower():gsub("[%s_%-]", ""))
end

local function items()
    local t = {}
    local attrs = player:GetAttributes()
    for _, n in ipairs(ORDER) do
        local key = norm(n) .. "count"
        t[n] = 0
        for a, v in pairs(attrs) do
            if norm(a) == key and type(v) == "number" then
                t[n] = v
                break
            end
        end
    end
    return t
end

-- Tunggu data player siap
for _ = 1, 20 do
    if next(player:GetAttributes()) ~= nil then break end
    task.wait(0.5)
end

-- ===== State (bertahan setelah teleport) =====
local STATE_FILE = "ic_state_" .. player.Name .. ".json"
local S = {}
if isfile and isfile(STATE_FILE) then
    local ok, d = pcall(function() return HttpService:JSONDecode(readfile(STATE_FILE)) end)
    if ok and type(d) == "table" then S = d end
end

do
    local now = os.time()
    if not S.lastSeen or now - S.lastSeen > 900 then
        S.sessionStart = now
        S.lastUptime = now
        S.runs = 0
        S.best = 0
        S.baseItems = items()
    end
    S.lastSeen = now
    S.baseItems = S.baseItems or items()
    S.lastUptime = S.lastUptime or now
    S.sessionStart = S.sessionStart or now
    S.runs = S.runs or 0
    S.best = S.best or 0
end

local function save()
    if writefile then pcall(writefile, STATE_FILE, HttpService:JSONEncode(S)) end
end

task.spawn(function()
    while true do
        S.lastSeen = os.time()
        save()
        task.wait(5)
    end
end)

-- ===== Webhook =====
local req = request or http_request or (syn and syn.request)

local function post(title, desc)
    if CFG["Webhook URL"] == "" or not req then return end
    pcall(req, {
        Url = CFG["Webhook URL"],
        Method = "POST",
        Headers = { ["Content-Type"] = "application/json" },
        Body = HttpService:JSONEncode({
            embeds = {{
                author = { name = player.Name .. "  |  " .. string.upper(CFG["Dungeon"]) },
                title = title,
                description = desc,
                color = 0xE67E22,
                footer = { text = FOOTER },
                timestamp = DateTime.now():ToIsoDate(),
            }}
        }),
    })
end

local function gainLines(cur, base)
    local out = {}
    for _, n in ipairs(ORDER) do
        table.insert(out, ("%s : **+%d**"):format(n, math.max(0, cur[n] - ((base and base[n]) or 0))))
    end
    return table.concat(out, "\n")
end

local function totalLines(cur)
    local out = {}
    for _, n in ipairs(ORDER) do
        table.insert(out, ("%s : **%d**"):format(n, cur[n]))
    end
    return table.concat(out, "\n")
end

-- Selesai satu run (kalah) -> satu webhook berisi wave + item
local function finishRun()
    if not S.pending then return end
    S.pending = false
    local wave = S.wave or 0
    S.runs = (S.runs or 0) + 1
    if wave > (S.best or 0) then S.best = wave end
    local cur = items()
    warn(("[IC] Kalah di wave %d"):format(wave))
    save()
    post(
        ("DEFEAT  -  Wave %d"):format(wave),
        "-# Run berakhir\n\n**Item didapat**\n" .. gainLines(cur, S.runBase)
            .. "\n\n**Inventory**\n" .. totalLines(cur)
    )
end

local function startRun()
    S.pending = true
    S.wave = 0
    S.runBase = items()
end

-- Log item di console
task.delay(3, function()
    local last = items()
    player.AttributeChanged:Connect(function(a)
        local na = norm(a)
        for _, n in ipairs(ORDER) do
            if na == norm(n) .. "count" then
                local v = player:GetAttribute(a)
                if type(v) == "number" then
                    if v > (last[n] or 0) then
                        warn(("[IC] +%d %s"):format(v - (last[n] or 0), n))
                    end
                    last[n] = v
                end
            end
        end
    end)
end)

-- Webhook uptime
task.spawn(function()
    while true do
        task.wait(30)
        local iv = (tonumber(CFG["Uptime Hours"]) or 0) * 3600
        if iv > 0 and os.time() - S.lastUptime >= iv then
            S.lastUptime = os.time()
            local up = os.time() - S.sessionStart
            local cur = items()
            post(
                "UPTIME",
                ("-# Script masih aktif\n\n**Uptime** : **%dj %dm**\n**Run selesai** : **%d**\n**Best wave sesi** : **%d**")
                    :format(math.floor(up / 3600), math.floor(up % 3600 / 60), S.runs or 0, S.best or 0)
                    .. "\n\n**Item sesi ini**\n" .. gainLines(cur, S.baseItems)
                    .. "\n\n**Inventory**\n" .. totalLines(cur)
            )
            save()
        end
    end
end)

-- Run yang belum dilaporkan (misal teleport keluar dungeon)
if S.pending then finishRun() end

local Remotes = RS:WaitForChild("Remotes")

local function noCutscenes()
    if not CFG["No Cutscenes"] then return end
    pcall(function()
        Remotes:WaitForChild("Settings"):WaitForChild("Update"):InvokeServer({ Id = "DungeonNoCutscenes", Value = true })
    end)
end

-- ===== Auto dungeon =====
if game.PlaceId == LOBBY_ID then
    task.spawn(noCutscenes)
    task.wait(CFG["Join Delay"])

    local Party = Remotes:WaitForChild("DungeonParty")
    local PlayerData = require(RS:WaitForChild("Shared"):WaitForChild("Modules")
        :WaitForChild("DataReceiver"):WaitForChild("PlayerData"))
    local TowerUtil = require(RS.Shared:WaitForChild("Utilities"):WaitForChild("TowerUtil"))
    local CharConfig = require(RS.Shared:WaitForChild("Configs"):WaitForChild("CharacterConfig"))

    -- Unit dari stage tertentu tidak bisa dipakai di team dungeon
    local EXCLUDE = {}
    for _, st in ipairs(CFG["Exclude Stages"]) do EXCLUDE[st] = true end

    local function blocked(u)
        local ok, cfg = pcall(CharConfig.Get, u.CharacterName)
        if not ok or type(cfg) ~= "table" then return false end
        return EXCLUDE[tostring(cfg.Stage)] or EXCLUDE[tostring(cfg.AssetStage)] or false
    end

    for _ = 1, 40 do
        local ok, d = pcall(PlayerData.Get)
        if ok and type(d) == "table" and d.Inventory then break end
        task.wait(0.5)
    end

    local function topIds(lists)
        local units = {}
        for _, list in ipairs(lists) do
            if type(list) == "table" then
                for _, u in pairs(list) do
                    if type(u) == "table" and type(u.Id) == "string"
                        and not (TowerUtil.NeverPlayable and TowerUtil.NeverPlayable[u.CharacterName])
                        and not blocked(u) then
                        local ok, stats = pcall(TowerUtil.GetStats, u)
                        u._dmg = ok and stats and stats.Damage or tonumber(u.Weight) or 0
                        table.insert(units, u)
                    end
                end
            end
        end
        table.sort(units, function(a, b) return a._dmg > b._dmg end)
        local ids = {}
        for i = 1, math.min(CFG["Team Size"], #units) do
            ids[i] = units[i].Id
        end
        return ids
    end

    local function candidates()
        local d = PlayerData.Get()
        local out = {}
        if type(d) ~= "table" then return out end

        local packs = d.Inventory and d.Inventory.Packs or {}
        local src = string.lower(CFG["Team Source"])

        if src == "backpack" then
            local a = topIds({ packs.Backpack })
            if #a > 0 then table.insert(out, a) end
        elseif src == "placed" then
            local a = topIds({ packs.Placed })
            if #a > 0 then table.insert(out, a) end
        else
            local all = topIds({ packs.Placed, packs.Backpack })
            if #all > 0 then table.insert(out, all) end
            local placed = topIds({ packs.Placed })
            if #placed > 0 then table.insert(out, placed) end
        end
        return out
    end

    local function call(name, ...)
        local args = { ... }
        local ok, r = pcall(function()
            return Party[name]:InvokeServer(unpack(args))
        end)
        local good = ok and not (type(r) == "table" and r.Success == false)
        if not good then warn("[IC]", name, "gagal:", ser(r)) end
        return good
    end

    while true do
        local teamOk = false
        for _, team in ipairs(candidates()) do
            if call("SetTeam", team) then
                teamOk = true
                break
            end
        end

        if teamOk then
            task.wait(0.5)
            if call("Open", CFG["Dungeon"]) then
                task.wait(0.5)
                call("Start")
            end
        else
            warn("[IC] tidak ada unit yang bisa dipasang ke team")
        end
        task.wait(CFG["Retry Delay"])
    end

elseif game.PlaceId == DUNGEON_ID then
    local Towers = Remotes:WaitForChild("Towers")

    local DEFEAT = {
        Defeat = true, Lose = true, Lost = true, GameOver = true, Over = true,
        End = true, Ended = true, Result = true, Results = true, Finish = true,
        Finished = true, Failed = true, Fail = true, Wipe = true, TeamDead = true,
        Died = true,
    }

    -- Nyalakan Auto battle, Auto ulti, AFK (game sendiri yang auto retry)
    local function assertOn()
        pcall(function() Towers.SetAuto:FireServer(true) end)
        if CFG["Auto Ult"] then
            pcall(function() Towers.SetAutoUlt:FireServer(true) end)
        end
        pcall(function() Towers.SetAfk:FireServer(true) end)
    end

    task.spawn(noCutscenes)

    Towers:WaitForChild("Event").OnClientEvent:Connect(function(d)
        if type(d) ~= "table" then return end
        local k = d.Kind
        if k == "Lobby" then
            if S.pending and (S.wave or 0) > 0 then finishRun() end
            startRun()
            task.delay(1, assertOn)
        elseif k == "WaveStart" then
            local w = tonumber(d.Wave) or 0
            if not S.pending then startRun() end
            if w < (S.wave or 0) then
                finishRun()
                startRun()
                task.delay(1, assertOn)
            end
            S.wave = w
        elseif DEFEAT[k] then
            finishRun()
        end
    end)

    task.wait(3)
    assertOn()

    -- Diam di dungeon sampai kalah, tidak rejoin
    while true do
        pcall(function()
            if player:GetAttribute("DungeonAfk") ~= true then
                Towers.SetAfk:FireServer(true)
            end
            if CFG["Auto Ult"] and player:GetAttribute("DungeonAutoUlt") ~= true then
                Towers.SetAutoUlt:FireServer(true)
            end
            if CFG["Dungeon Treadmill"] then
                Towers.Treadmill:FireServer(TREADMILL)
            end
        end)
        task.wait(1)
    end
end
On then
                Towers.SetAuto:FireServer(true)
                autoOn = true
            end
            Towers.Treadmill:FireServer(TREADMILL)
        end)
        task.wait(1)
    end

else
    warn("[IC] PlaceId tidak dikenal:", game.PlaceId)
end
