local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local StarterGui = game:GetService("StarterGui")
local SoundService = game:GetService("SoundService")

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
    ["Auto Ult"] = true,
    ["No Cutscenes"] = true,
    ["Dungeon Treadmill"] = true,
    ["GUI"] = true,
    ["Black Screen"] = true,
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

local function setFps(fps)
    if type(setfpscap) == "function" then
        pcall(setfpscap, fps)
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

-- ===== State (bertahan setelah teleport & simpan total/rekor permanen) =====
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
    S.totalDungeons = S.totalDungeons or 0
    S.bestWave = S.bestWave or 0
    S.wave = S.wave or 0
    S.lastWaves = type(S.lastWaves) == "table" and S.lastWaves or {}
    S.status = S.status or (game.PlaceId == DUNGEON_ID and "Di Dungeon" or "Di Lobby")
end

local function save()
    if writefile then pcall(writefile, STATE_FILE, HttpService:JSONEncode(S)) end
end

local function pushLastWave(w)
    table.insert(S.lastWaves, 1, ("Wave %d"):format(w))
    while #S.lastWaves > 50 do
        table.remove(S.lastWaves)
    end
end

task.spawn(function()
    while true do
        S.lastSeen = os.time()
        save()
        task.wait(5)
    end
end)

-- ===== Webhook Item (gelap, disensor, gabung kenaikan dalam 10 detik) =====
local req = request or http_request or (syn and syn.request)
local pendingGains = {}
local flushScheduled = false

local function formatItemLines(gainMap)
    local lines = {}
    for _, n in ipairs(ORDER) do
        local amt = gainMap[n] or 0
        if amt > 0 then
            table.insert(lines, ("+%d %s"):format(amt, n))
        end
    end
    return table.concat(lines, "\n")
end

local function flushItemWebhook()
    flushScheduled = false
    if CFG["Webhook URL"] == "" or not req then
        table.clear(pendingGains)
        return
    end

    local bodyText = formatItemLines(pendingGains)
    table.clear(pendingGains)
    if bodyText == "" then return end

    local currentWave = tonumber(S.wave) or 0
    local desc = ("%s\n**Wave** : **%d**\n**Akun** : ||%s||"):format(bodyText, currentWave, player.Name)

    pcall(req, {
        Url = CFG["Webhook URL"],
        Method = "POST",
        Headers = { ["Content-Type"] = "application/json" },
        Body = HttpService:JSONEncode({
            embeds = {{
                author = { name = string.upper(CFG["Dungeon"]) .. "  |  ITEM DROP" },
                title = "ITEM DIPEROLEH",
                description = desc,
                color = 0x2B2D31,
                footer = { text = FOOTER },
                timestamp = DateTime.now():ToIsoDate(),
            }}
        }),
    })
end

local function queueItemGain(itemName, delta)
    if delta <= 0 then return end
    pendingGains[itemName] = (pendingGains[itemName] or 0) + delta
    if not flushScheduled then
        flushScheduled = true
        task.delay(10, flushItemWebhook)
    end
end

-- Pantau kenaikan item di backpack
task.delay(2, function()
    local last = items()
    player.AttributeChanged:Connect(function(a)
        local na = norm(a)
        for _, n in ipairs(ORDER) do
            if na == norm(n) .. "count" then
                local v = player:GetAttribute(a)
                if type(v) == "number" then
                    local prev = last[n] or 0
                    if v > prev then
                        local diff = v - prev
                        warn(("[IC] +%d %s"):format(diff, n))
                        queueItemGain(n, diff)
                    end
                    last[n] = v
                end
            end
        end
    end)
end)

-- Selesai run -> simpan rekor wave, total dungeon, dan riwayat wave
local function finishRun()
    if not S.pending then return end
    S.pending = false
    local wave = tonumber(S.wave) or 0
    S.totalDungeons = (S.totalDungeons or 0) + 1
    if wave > (S.bestWave or 0) then
        S.bestWave = wave
    end
    pushLastWave(wave)
    S.status = "Selesai (Wave " .. wave .. ")"
    warn(("[IC] Selesai di wave %d"):format(wave))
    save()
end

local function startRun()
    S.pending = true
    S.wave = 0
    S.status = "Wave 0"
    save()
end

if S.pending then finishRun() end

-- ===== GUI Layar Hitam =====
local guiRefs = {}
local screenHidden = CFG["Black Screen"] == true

local function applyBlackScreen(enabled)
    screenHidden = enabled == true
    if CFG["Black Screen"] then
        pcall(function()
            RunService:Set3dRenderingEnabled(not screenHidden)
        end)
    end
    if guiRefs.overlay then
        guiRefs.overlay.Visible = screenHidden
    end
    if guiRefs.showSmallBtn then
        guiRefs.showSmallBtn.Visible = not screenHidden
    end
end

local function formatElapsed(sec)
    sec = math.max(0, math.floor(sec))
    local h = math.floor(sec / 3600)
    local m = math.floor((sec % 3600) / 60)
    local s = sec % 60
    return ("%02dj %02dm %02dd"):format(h, m, s)
end

local function refreshGui()
    if not guiRefs.root then return end

    local autoOn = player:GetAttribute("DungeonAuto") == true
    local ultOn = player:GetAttribute("DungeonAutoUlt") == true
    local afkOn = player:GetAttribute("DungeonAfk") == true

    guiRefs.statusLabel.Text = ("Status: %s  |  Wave: %d"):format(tostring(S.status or "-"), tonumber(S.wave) or 0)
    guiRefs.modeLabel.Text = ("Mode: Auto Battle [%s]  •  Auto Ult [%s]  •  AFK [%s]"):format(
        autoOn and "ON" or "OFF",
        ultOn and "ON" or "OFF",
        afkOn and "ON" or "OFF"
    )

    local curItems = items()
    local invParts = {}
    for _, n in ipairs(ORDER) do
        table.insert(invParts, ("%s: %d"):format(n, curItems[n] or 0))
    end
    guiRefs.invLabel.Text = "Backpack: " .. table.concat(invParts, "  |  ")

    guiRefs.statLabel.Text = ("Rekor Wave: %d  |  Total Dungeon: %d"):format(
        tonumber(S.bestWave) or 0,
        tonumber(S.totalDungeons) or 0
    )
    guiRefs.timeLabel.Text = "Waktu Jalan: " .. formatElapsed(os.time() - (S.sessionStart or os.time()))

    if #S.lastWaves > 0 then
        guiRefs.lastWaveBox.Text = table.concat(S.lastWaves, "\n")
    else
        guiRefs.lastWaveBox.Text = "Belum ada wave tercatat."
    end
end

local function buildGui()
    if not CFG["GUI"] then return end
    local pg = player:WaitForChild("PlayerGui", 10)
    if not pg then return end

    local old = pg:FindFirstChild("IC_BlackScreenGui")
    if old then old:Destroy() end

    local sg = Instance.new("ScreenGui")
    sg.Name = "IC_BlackScreenGui"
    sg.ResetOnSpawn = false
    sg.IgnoreGuiInset = true
    sg.DisplayOrder = 999999
    sg.Parent = pg

    -- Layar hitam penuh saat aktif
    local overlay = Instance.new("Frame")
    overlay.Name = "BlackOverlay"
    overlay.Size = UDim2.fromScale(1, 1)
    overlay.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
    overlay.BorderSizePixel = 0
    overlay.Visible = screenHidden
    overlay.Parent = sg
    guiRefs.overlay = overlay

    local card = Instance.new("Frame")
    card.Size = UDim2.new(0.56, 0, 0.72, 0)
    card.Position = UDim2.fromScale(0.22, 0.14)
    card.BackgroundColor3 = Color3.fromRGB(16, 16, 18)
    card.BorderSizePixel = 0
    card.Parent = overlay

    local cardCorner = Instance.new("UICorner")
    cardCorner.CornerRadius = UDim.new(0, 10)
    cardCorner.Parent = card

    local cardStroke = Instance.new("UIStroke")
    cardStroke.Color = Color3.fromRGB(45, 45, 50)
    cardStroke.Thickness = 1
    cardStroke.Parent = card

    local title = Instance.new("TextLabel")
    title.Size = UDim2.new(1, -150, 0, 42)
    title.Position = UDim2.new(0, 18, 0, 12)
    title.BackgroundTransparency = 1
    title.TextXAlignment = Enum.TextXAlignment.Left
    title.Font = Enum.Font.GothamBold
    title.TextSize = 18
    title.TextColor3 = Color3.fromRGB(240, 240, 245)
    title.Text = tostring(CFG["Dungeon"]) .. "  |  AUTO DUNGEON"
    title.Parent = card

    local showBtn = Instance.new("TextButton")
    showBtn.Size = UDim2.new(0, 120, 0, 34)
    showBtn.Position = UDim2.new(1, -138, 0, 16)
    showBtn.BackgroundColor3 = Color3.fromRGB(38, 38, 44)
    showBtn.BorderSizePixel = 0
    showBtn.Font = Enum.Font.GothamBold
    showBtn.TextSize = 12
    showBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
    showBtn.Text = "SHOW GAME"
    showBtn.Parent = card

    local btnCorner = Instance.new("UICorner")
    btnCorner.CornerRadius = UDim.new(0, 6)
    btnCorner.Parent = showBtn

    local function makeInfoLabel(yPos, sizeY)
        local lbl = Instance.new("TextLabel")
        lbl.Size = UDim2.new(1, -36, 0, sizeY or 26)
        lbl.Position = UDim2.new(0, 18, 0, yPos)
        lbl.BackgroundTransparency = 1
        lbl.TextXAlignment = Enum.TextXAlignment.Left
        lbl.TextWrapped = true
        lbl.Font = Enum.Font.Gotham
        lbl.TextSize = 14
        lbl.TextColor3 = Color3.fromRGB(215, 215, 222)
        lbl.Parent = card
        return lbl
    end

    guiRefs.statusLabel = makeInfoLabel(62, 26)
    guiRefs.modeLabel = makeInfoLabel(90, 26)
    guiRefs.invLabel = makeInfoLabel(118, 28)
    guiRefs.statLabel = makeInfoLabel(148, 26)
    guiRefs.timeLabel = makeInfoLabel(176, 26)

    local waveTitle = makeInfoLabel(210, 22)
    waveTitle.Font = Enum.Font.GothamBold
    waveTitle.TextColor3 = Color3.fromRGB(180, 180, 190)
    waveTitle.Text = "Last Wave"

    local waveFrame = Instance.new("ScrollingFrame")
    waveFrame.Size = UDim2.new(1, -36, 1, -285)
    waveFrame.Position = UDim2.new(0, 18, 0, 236)
    waveFrame.BackgroundColor3 = Color3.fromRGB(10, 10, 12)
    waveFrame.BorderSizePixel = 0
    waveFrame.ScrollBarThickness = 4
    waveFrame.CanvasSize = UDim2.new(0, 0, 0, 0)
    waveFrame.AutomaticCanvasSize = Enum.AutomaticSize.Y
    waveFrame.Parent = card

    local waveCorner = Instance.new("UICorner")
    waveCorner.CornerRadius = UDim.new(0, 6)
    waveCorner.Parent = waveFrame

    local wavePad = Instance.new("UIPadding")
    wavePad.PaddingTop = UDim.new(0, 8)
    wavePad.PaddingLeft = UDim.new(0, 10)
    wavePad.PaddingRight = UDim.new(0, 10)
    wavePad.PaddingBottom = UDim.new(0, 8)
    wavePad.Parent = waveFrame

    local lastWaveBox = Instance.new("TextLabel")
    lastWaveBox.Size = UDim2.new(1, 0, 0, 0)
    lastWaveBox.AutomaticSize = Enum.AutomaticSize.Y
    lastWaveBox.BackgroundTransparency = 1
    lastWaveBox.TextXAlignment = Enum.TextXAlignment.Left
    lastWaveBox.TextYAlignment = Enum.TextYAlignment.Top
    lastWaveBox.TextWrapped = true
    lastWaveBox.Font = Enum.Font.Code
    lastWaveBox.TextSize = 13
    lastWaveBox.TextColor3 = Color3.fromRGB(190, 195, 205)
    lastWaveBox.Parent = waveFrame
    guiRefs.lastWaveBox = lastWaveBox

    -- Kredit pojok kiri bawah
    local credit = Instance.new("TextLabel")
    credit.Size = UDim2.new(0, 220, 0, 24)
    credit.Position = UDim2.new(0, 18, 1, -32)
    credit.BackgroundTransparency = 1
    credit.TextXAlignment = Enum.TextXAlignment.Left
    credit.Font = Enum.Font.GothamMedium
    credit.TextSize = 12
    credit.TextColor3 = Color3.fromRGB(140, 140, 150)
    credit.Text = "@Linzzx Z"
    credit.Parent = card

    -- Tombol kecil saat layar game sedang dibuka kembali
    local hideBtn = Instance.new("TextButton")
    hideBtn.Name = "HideGameBtn"
    hideBtn.Size = UDim2.new(0, 125, 0, 32)
    hideBtn.Position = UDim2.new(0, 14, 0, 14)
    hideBtn.BackgroundColor3 = Color3.fromRGB(20, 20, 24)
    hideBtn.BorderSizePixel = 0
    hideBtn.Font = Enum.Font.GothamBold
    hideBtn.TextSize = 12
    hideBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
    hideBtn.Text = "BLACK SCREEN"
    hideBtn.Visible = not screenHidden
    hideBtn.Parent = sg
    guiRefs.showSmallBtn = hideBtn

    local hideCorner = Instance.new("UICorner")
    hideCorner.CornerRadius = UDim.new(0, 6)
    hideCorner.Parent = hideBtn

    showBtn.MouseButton1Click:Connect(function()
        setFps(30)
        applyBlackScreen(false)
        refreshGui()
    end)

    hideBtn.MouseButton1Click:Connect(function()
        applyBlackScreen(true)
        if game.PlaceId == DUNGEON_ID then
            setFps(5)
        end
        refreshGui()
    end)

    guiRefs.root = sg
    applyBlackScreen(screenHidden)
    refreshGui()

    task.spawn(function()
        while sg.Parent do
            refreshGui()
            task.wait(1)
        end
    end)
end

task.spawn(buildGui)

-- ===== Optimasi Visual & Script Dungeon =====
local SAFE_SCRIPT_KEYWORDS = {
    "data", "playerdata", "inventory", "shop", "quest", "party", "dungeon", "tower", "remote", "network"
}
local TRIM_SCRIPT_KEYWORDS = {
    "camera", "camshake", "shake", "cinematic", "cutscene", "leader", "board", "perf", "report", "fps"
}

local function shouldDisableLocalScript(ls)
    local n = string.lower(ls.Name)
    for _, kw in ipairs(SAFE_SCRIPT_KEYWORDS) do
        if string.find(n, kw, 1, true) then
            return false
        end
    end
    for _, kw in ipairs(TRIM_SCRIPT_KEYWORDS) do
        if string.find(n, kw, 1, true) then
            return true
        end
    end
    return false
end

local function optimizeDungeonEnvironment()
    pcall(function()
        SoundService.AmbientReverb = Enum.ReverbType.NoReverb
        for _, s in ipairs(SoundService:GetDescendants()) do
            if s:IsA("Sound") then
                s.Volume = 0
                s.Playing = false
            end
        end
    end)

    pcall(function()
        StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Chat, false)
    end)

    task.spawn(function()
        local pg = player:FindFirstChild("PlayerGui")
        if pg then
            for _, g in ipairs(pg:GetChildren()) do
                if g:IsA("ScreenGui") and g.Name ~= "IC_BlackScreenGui" then
                    local ln = string.lower(g.Name)
                    if not (string.find(ln, "wave", 1, true) or string.find(ln, "data", 1, true)) then
                        pcall(function() g.Enabled = false end)
                    end
                end
            end
        end
    end)

    task.spawn(function()
        local targetRoot = player:FindFirstChild("PlayerScripts")
        if targetRoot then
            for _, obj in ipairs(targetRoot:GetDescendants()) do
                if obj:IsA("LocalScript") and shouldDisableLocalScript(obj) then
                    pcall(function() obj.Disabled = true end)
                end
            end
        end
    end)

    local function cleanVisual(inst)
        if inst:IsA("Sound") then
            pcall(function()
                inst.Volume = 0
                inst.Playing = false
            end)
        elseif inst:IsA("ParticleEmitter") or inst:IsA("Trail") or inst:IsA("Beam") or inst:IsA("Fire") or inst:IsA("Smoke") or inst:IsA("Sparkles") then
            pcall(function() inst.Enabled = false end)
        elseif inst:IsA("Decal") or inst:IsA("Texture") then
            pcall(function() inst.Transparency = 1 end)
        end
    end

    for _, inst in ipairs(workspace:GetDescendants()) do
        cleanVisual(inst)
    end
    workspace.DescendantAdded:Connect(cleanVisual)
end

-- Pembersihan memori berkala
task.spawn(function()
    while true do
        task.wait(45)
        pcall(function()
            collectgarbage("step", 200)
        end)
    end
end)

local Remotes = RS:WaitForChild("Remotes")

local function noCutscenes()
    if not CFG["No Cutscenes"] then return end
    pcall(function()
        Remotes:WaitForChild("Settings"):WaitForChild("Update"):InvokeServer({ Id = "DungeonNoCutscenes", Value = true })
    end)
end

-- ===== Auto Dungeon =====
if game.PlaceId == LOBBY_ID then
    setFps(15)
    S.status = "Di Lobby"
    save()
    task.spawn(noCutscenes)
    task.wait(CFG["Join Delay"])

    local Party = Remotes:WaitForChild("DungeonParty")
    local PlayerData = require(RS:WaitForChild("Shared"):WaitForChild("Modules")
        :WaitForChild("DataReceiver"):WaitForChild("PlayerData"))
    local TowerUtil = require(RS.Shared:WaitForChild("Utilities"):WaitForChild("TowerUtil"))
    local CharConfig = require(RS.Shared:WaitForChild("Configs"):WaitForChild("CharacterConfig"))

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
        setFps(15)
        S.status = "Menyiapkan Tim"
        refreshGui()

        local teamOk = false
        for _, team in ipairs(candidates()) do
            if call("SetTeam", team) then
                teamOk = true
                break
            end
        end

        if teamOk then
            task.wait(0.5)
            S.status = "Membuka Dungeon"
            refreshGui()
            if call("Open", CFG["Dungeon"]) then
                task.wait(0.5)
                S.status = "Memulai Dungeon"
                refreshGui()
                call("Start")
            end
        else
            S.status = "Tim Kosong"
            refreshGui()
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

    local function syncModes(force)
        pcall(function()
            if force or player:GetAttribute("DungeonAuto") ~= true then
                Towers.SetAuto:FireServer(true)
            end
            if CFG["Auto Ult"] and (force or player:GetAttribute("DungeonAutoUlt") ~= true) then
                Towers.SetAutoUlt:FireServer(true)
            end
            if force or player:GetAttribute("DungeonAfk") ~= true then
                Towers.SetAfk:FireServer(true)
            end
        end)
    end

    task.spawn(noCutscenes)
    task.spawn(optimizeDungeonEnvironment)

    Towers:WaitForChild("Event").OnClientEvent:Connect(function(d)
        if type(d) ~= "table" then return end
        local k = d.Kind
        if k == "Lobby" then
            if S.pending and (S.wave or 0) > 0 then finishRun() end
            startRun()
            task.delay(1, function() syncModes(true) end)
            refreshGui()
        elseif k == "WaveStart" then
            local w = tonumber(d.Wave) or 0
            if not S.pending then startRun() end
            if w < (S.wave or 0) then
                finishRun()
                startRun()
                task.delay(1, function() syncModes(true) end)
            end
            S.wave = w
            S.status = "Wave " .. w
            save()
            refreshGui()
        elseif DEFEAT[k] then
            finishRun()
            refreshGui()
        end
    end)

    task.wait(3)
    syncModes(true)
    if screenHidden then
        setFps(5)
    end
    refreshGui()

    -- Loop utama tiap 4 detik; remote hanya dikirim bila status berubah
    while true do
        syncModes(false)
        if CFG["Dungeon Treadmill"] then
            pcall(function()
                Towers.Treadmill:FireServer(TREADMILL)
            end)
        end
        if screenHidden then
            setFps(5)
        end
        refreshGui()
        task.wait(4)
    end
end
