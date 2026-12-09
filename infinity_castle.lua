local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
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
    ["Script URL"] = "https://raw.githubusercontent.com/linzzx-Z/sap-autodungeon/refs/heads/main/infinity_castle.lua",
    ["Webhook URL"] = "",
    ["Dungeon"] = "Infinity Castle",
    ["Join Delay"] = 5,
    ["Retry Delay"] = 8,
    ["Team Size"] = 4,
    ["Team Source"] = "Both",
    ["Exclude Stages"] = { "InfinityCastle", "Dungeons", "DungeonPack" },
    ["Items To Track"] = { "Essence", "Golden Seal", "Demonic Syringe" },
    ["Item Webhook Delay"] = 10,
    ["Auto Ult"] = true,
    ["No Cutscenes"] = true,
    ["Dungeon Treadmill"] = true,
    ["Anti Idle"] = true,
    ["GUI"] = true,
    ["Black Screen"] = true,
    ["FPS Cap"] = 5,
    ["Lobby FPS Cap"] = 15,
}

-- Footer dikunci, tidak bisa diubah lewat config
local FOOTER = "AUTO DUNGEON  |  @Linzzx Z"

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

local function fmt(n)
    local s = tostring(math.floor(tonumber(n) or 0))
    local r = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (r:gsub("^,", ""))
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

-- ===== State (bertahan setelah teleport dan restart) =====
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
    end
    S.lastSeen = now
    S.sessionStart = S.sessionStart or now
    S.runs = S.runs or 0
    S.best = S.best or 0
    S.lastWave = S.lastWave or 0
end

local function save()
    if writefile then pcall(writefile, STATE_FILE, HttpService:JSONEncode(S)) end
end

task.spawn(function()
    while true do
        S.lastSeen = os.time()
        save()
        task.wait(10)
    end
end)

-- ===== Fase (untuk GUI) =====
local phase = "lobby" -- lobby | start | farm | retry
local autoOn = false

-- ===== Webhook (hanya saat mendapat item) =====
local req = request or http_request or (syn and syn.request)

local function post(desc)
    if CFG["Webhook URL"] == "" or not req then return end
    pcall(req, {
        Url = CFG["Webhook URL"],
        Method = "POST",
        Headers = { ["Content-Type"] = "application/json" },
        Body = HttpService:JSONEncode({
            embeds = {{
                description = desc,
                color = 0x2B2D31,
                footer = { text = FOOTER },
                timestamp = DateTime.now():ToIsoDate(),
            }}
        }),
    })
end

local pend, pendScheduled = {}, false

local function flush()
    pendScheduled = false
    local lines = {}
    for _, n in ipairs(ORDER) do
        local v = pend[n]
        if v and v > 0 then lines[#lines + 1] = ("+%d %s"):format(v, n) end
    end
    pend = {}
    if #lines == 0 then return end
    local where
    if phase == "farm" and (S.wave or 0) > 0 then
        where = "Wave " .. S.wave
    elseif game.PlaceId == LOBBY_ID then
        where = "Lobby"
    else
        where = "Dungeon"
    end
    post("-# " .. CFG["Dungeon"] .. "  |  " .. where
        .. "\n\nAccount : ||" .. player.Name .. "||\n\n" .. table.concat(lines, "\n"))
end

-- Selesai satu run (kalah): catat rekor, tanpa webhook
local function finishRun()
    if not S.pending then return end
    S.pending = false
    local wave = S.wave or 0
    S.runs = (S.runs or 0) + 1
    if wave > (S.best or 0) then S.best = wave end
    S.lastWave = wave
    phase = "retry"
    warn(("[IC] Kalah di wave %d"):format(wave))
    save()
end

local function startRun()
    S.pending = true
    S.wave = 0
    phase = "start"
end

-- Deteksi item bertambah (console + webhook)
do
    local last = items()
    local ready = false
    task.delay(8, function() ready = true end)

    player.AttributeChanged:Connect(function(a)
        local na = norm(a)
        for _, n in ipairs(ORDER) do
            if na == norm(n) .. "count" then
                local v = player:GetAttribute(a)
                if type(v) == "number" then
                    local gain = v - (last[n] or 0)
                    last[n] = v
                    if ready and gain > 0 then
                        warn(("[IC] +%d %s"):format(gain, n))
                        pend[n] = (pend[n] or 0) + gain
                        if not pendScheduled then
                            pendScheduled = true
                            task.delay(tonumber(CFG["Item Webhook Delay"]) or 10, flush)
                        end
                    end
                end
            end
        end
    end)
end

-- Run yang belum dilaporkan (misal teleport keluar dungeon)
if S.pending then finishRun() end

-- ===== FPS =====
local baseFps = (game.PlaceId ~= LOBBY_ID) and CFG["FPS Cap"] or CFG["Lobby FPS Cap"]
local gameVisible = false

local function applyFps()
    if not setfpscap then return end
    local cap = gameVisible and 30 or baseFps
    pcall(setfpscap, tonumber(cap) or 15)
end

-- ===== GUI layar hitam =====
local gui = {}

local function buildGui()
    local function mk(class, props, parent)
        local o = Instance.new(class)
        for k, v in pairs(props) do o[k] = v end
        o.Parent = parent
        return o
    end

    local parent = (gethui and gethui()) or game:GetService("CoreGui")
    local sg = mk("ScreenGui", {
        Name = "IC_AutoDungeon", ResetOnSpawn = false, IgnoreGuiInset = true,
        DisplayOrder = 1000, ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
    }, parent)

    local overlay = mk("Frame", {
        Size = UDim2.new(1, 0, 1, 0), BackgroundColor3 = Color3.new(0, 0, 0),
        BorderSizePixel = 0, Active = true,
    }, sg)

    local content = mk("Frame", {
        Size = UDim2.new(0, 700, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
        AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.5, 0),
        BackgroundTransparency = 1,
    }, overlay)
    mk("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 0), HorizontalAlignment = Enum.HorizontalAlignment.Center }, content)
    local scale = mk("UIScale", {}, content)

    local order = 0
    local function nextOrder() order += 1 return order end

    mk("TextLabel", {
        Size = UDim2.new(1, 0, 0, 56), BackgroundTransparency = 1, LayoutOrder = nextOrder(),
        Text = CFG["Dungeon"] .. "  |  AUTO DUNGEON", TextColor3 = Color3.new(1, 1, 1),
        Font = Enum.Font.GothamBold, TextSize = 24,
    }, content)

    local function row(size)
        local f = mk("Frame", { Size = UDim2.new(1, 0, 0, 48), BackgroundTransparency = 1, LayoutOrder = nextOrder() }, content)
        mk("Frame", { Size = UDim2.new(1, 0, 0, 1), BackgroundColor3 = Color3.fromRGB(44, 44, 44), BorderSizePixel = 0 }, f)
        return mk("TextLabel", {
            Size = UDim2.new(1, 0, 1, 0), BackgroundTransparency = 1, Text = "",
            TextColor3 = Color3.new(1, 1, 1), Font = Enum.Font.GothamBold, TextSize = size,
        }, f)
    end

    gui.status = row(19)
    gui.mode = row(16)
    gui.items = row(16)
    gui.record = row(16)
    gui.time = row(19)

    mk("Frame", { Size = UDim2.new(1, 0, 0, 18), BackgroundTransparency = 1, LayoutOrder = nextOrder() }, content)

    local box = mk("Frame", {
        Size = UDim2.new(1, 0, 0, 38), BackgroundColor3 = Color3.fromRGB(11, 11, 11),
        BorderSizePixel = 0, LayoutOrder = nextOrder(),
    }, content)
    mk("UICorner", { CornerRadius = UDim.new(0, 8) }, box)
    gui.last = mk("TextLabel", {
        Size = UDim2.new(1, 0, 1, 0), BackgroundTransparency = 1, Text = "Last Wave -",
        TextColor3 = Color3.fromRGB(221, 221, 221), Font = Enum.Font.Code, TextSize = 14,
    }, box)

    mk("Frame", { Size = UDim2.new(1, 0, 0, 18), BackgroundTransparency = 1, LayoutOrder = nextOrder() }, content)

    local btn = mk("TextButton", {
        Size = UDim2.new(0, 260, 0, 42), BackgroundColor3 = Color3.fromRGB(88, 101, 242),
        Text = "SHOW GAME", TextColor3 = Color3.new(1, 1, 1), Font = Enum.Font.GothamBold,
        TextSize = 13, AutoButtonColor = true, LayoutOrder = nextOrder(),
    }, content)
    mk("UICorner", { CornerRadius = UDim.new(0, 8) }, btn)

    mk("TextLabel", {
        Size = UDim2.new(0, 200, 0, 24), Position = UDim2.new(0, 14, 1, -34), BackgroundTransparency = 1,
        Text = "@Linzzx Z", TextColor3 = Color3.new(1, 1, 1), Font = Enum.Font.GothamBold,
        TextSize = 15, TextXAlignment = Enum.TextXAlignment.Left,
    }, overlay)

    local mini = mk("TextButton", {
        Size = UDim2.new(0, 96, 0, 28), Position = UDim2.new(0, 8, 0, 8),
        BackgroundColor3 = Color3.fromRGB(88, 101, 242), Text = "HIDE GAME",
        TextColor3 = Color3.new(1, 1, 1), Font = Enum.Font.GothamBold, TextSize = 11,
        Visible = false,
    }, sg)
    mk("UICorner", { CornerRadius = UDim.new(0, 8) }, mini)

    local function setBlack(on)
        gui.black = on
        overlay.Visible = on
        mini.Visible = not on
        gameVisible = not on
        pcall(function() RunService:Set3dRenderingEnabled(not on) end)
        applyFps()
    end
    gui.setBlack = setBlack

    btn.Activated:Connect(function() setBlack(false) end)
    mini.Activated:Connect(function() setBlack(true) end)

    local function fit()
        local cam = workspace.CurrentCamera
        if not cam then return end
        local vp = cam.ViewportSize
        scale.Scale = math.min(1, vp.X / 740, vp.Y / 440)
    end
    fit()
    if workspace.CurrentCamera then
        workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(fit)
    end

    setBlack(CFG["Black Screen"] == true)
end

local function onOff(b) return b and "ON" or "OFF" end

local function render()
    if not gui.status or not gui.black then return end

    local st
    if phase == "farm" and (S.wave or 0) > 0 then
        st = "Farming  |  Wave " .. S.wave
    elseif phase == "start" then
        st = "Starting Run"
    elseif phase == "retry" then
        st = "Waiting Retry"
    else
        st = "Joining Dungeon"
    end
    gui.status.Text = st

    if game.PlaceId ~= LOBBY_ID then
        local ult = CFG["Auto Ult"] and player:GetAttribute("DungeonAutoUlt") == true
        gui.mode.Text = ("Auto Battle %s  |  Auto Ult %s  |  AFK %s"):format(
            onOff(autoOn), onOff(ult), onOff(player:GetAttribute("DungeonAfk") == true))
    else
        gui.mode.Text = "Auto Battle -  |  Auto Ult -  |  AFK -"
    end

    local it = items()
    local parts = {}
    for _, n in ipairs(ORDER) do parts[#parts + 1] = n .. " " .. fmt(it[n]) end
    gui.items.Text = table.concat(parts, "  |  ")

    gui.record.Text = ("Best Wave %s  |  Total Dungeon %sx"):format(fmt(S.best or 0), fmt(S.runs or 0))

    local up = os.time() - (S.sessionStart or os.time())
    gui.time.Text = ("%02dh %02dm %02ds"):format(math.floor(up / 3600), math.floor(up % 3600 / 60), up % 60)

    gui.last.Text = "Last Wave " .. ((S.lastWave or 0) > 0 and fmt(S.lastWave) or "-")
end

if CFG["GUI"] then
    local ok, err = pcall(buildGui)
    if not ok then warn("[IC] GUI gagal:", tostring(err)) end
    task.spawn(function()
        while true do
            if gui.black then pcall(render) end
            task.wait(1)
        end
    end)
end

applyFps()

-- Anti idle: cegah disconnect "idle 20 minutes" (error 278)
if CFG["Anti Idle"] then
    local okVU, VU = pcall(function() return game:GetService("VirtualUser") end)
    if okVU and VU then
        local function nudge()
            pcall(function()
                VU:CaptureController()
                VU:ClickButton2(Vector2.new())
            end)
        end
        player.Idled:Connect(nudge)
        task.spawn(function()
            while true do
                task.wait(240)
                nudge()
            end
        end)
    end
end

local Remotes = RS:WaitForChild("Remotes")

local function noCutscenes()
    if not CFG["No Cutscenes"] then return end
    pcall(function()
        Remotes:WaitForChild("Settings"):WaitForChild("Update"):InvokeServer({ Id = "DungeonNoCutscenes", Value = true })
    end)
end

-- ===== Auto dungeon =====
if game.PlaceId == LOBBY_ID then
    phase = "lobby"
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

    -- Nama dungeon: coba apa adanya, lalu variasi huruf besar-kecil
    local function dungeonNames()
        local base = tostring(CFG["Dungeon"])
        local list, seen = {}, {}
        local function add(x)
            if x ~= "" and not seen[x] then seen[x] = true list[#list + 1] = x end
        end
        add(base)
        local title = base:lower():gsub("(%a)([%w']*)", function(a, b) return a:upper() .. b end)
        add(title)
        add((title:gsub(" Of ", " of "):gsub(" The ", " the ")))
        return list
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
            local opened = false
            for _, nm in ipairs(dungeonNames()) do
                if call("Open", nm) then opened = true break end
            end
            if opened then
                task.wait(0.5)
                call("Start")
            end
        else
            warn("[IC] tidak ada unit yang bisa dipasang ke team")
        end
        task.wait(CFG["Retry Delay"])
    end

else
    -- semua place selain lobby dianggap dungeon (Infinity Castle, Valley Of The End, dll)
    local Towers = Remotes:WaitForChild("Towers")
    phase = "start"

    local DEFEAT = {
        Defeat = true, Lose = true, Lost = true, GameOver = true, Over = true,
        End = true, Ended = true, Result = true, Results = true, Finish = true,
        Finished = true, Failed = true, Fail = true, Wipe = true, TeamDead = true,
        Died = true,
    }

    -- Nyalakan Auto battle, Auto ulti, AFK (game sendiri yang auto retry)
    local function assertOn()
        pcall(function() Towers.SetAuto:FireServer(true) end)
        autoOn = true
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
            phase = "farm"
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
        task.wait(3)
    end
end
