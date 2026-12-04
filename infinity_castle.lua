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
    ["Item Check Interval"] = 3,
    ["Items To Track"] = { "Essence", "Golden Seal", "Demonic Syringe" },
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

-- ===== Monitor item (webhook) =====
local req = request or http_request or (syn and syn.request)
local ORDER = CFG["Items To Track"]
local ITEMS = {}

local function norm(s)
    return (tostring(s):lower():gsub("[%s_%-]", ""))
end
for _, name in ipairs(ORDER) do ITEMS[norm(name)] = name end

local function readQty(entry)
    for _, d in ipairs(entry:GetDescendants()) do
        if d:IsA("TextLabel") or d:IsA("TextButton") then
            local n = d.Text:match("[xX]%s*([%d,%.]+)") or d.Text:match("^%s*([%d,%.]+)%s*$")
            if n then return tonumber((n:gsub(",", ""))) or 1 end
        end
    end
    return 1
end

local function collect()
    local totals = {}
    for _, name in ipairs(ORDER) do totals[name] = 0 end

    local gui = player:FindFirstChild("PlayerGui")
    local bp = gui and gui:FindFirstChild("BackpackUi")
    if bp then
        for _, d in ipairs(bp:GetDescendants()) do
            if d.Name == "Grid" then
                for _, entry in ipairs(d:GetChildren()) do
                    local display = ITEMS[norm(entry.Name)]
                    if display then totals[display] += readQty(entry) end
                end
                break
            end
        end
    end

    local backpack = player:FindFirstChild("Backpack")
    if backpack then
        for _, item in ipairs(backpack:GetChildren()) do
            local display = ITEMS[norm(item.Name)]
            if display then
                totals[display] += tonumber(item:GetAttribute("Amount") or item:GetAttribute("Count")) or 1
            end
        end
    end
    return totals
end

local function sendItem(item, gained, totals)
    local lines = {}
    for _, n in ipairs(ORDER) do
        table.insert(lines, ("%s : **%d**"):format(n, totals[n]))
    end
    pcall(req, {
        Url = CFG["Webhook URL"],
        Method = "POST",
        Headers = { ["Content-Type"] = "application/json" },
        Body = HttpService:JSONEncode({
            embeds = {{
                author = { name = player.Name .. "  |  " .. string.upper(CFG["Dungeon"]) },
                title = ("+%d %s"):format(gained, item),
                description = "-# Item berhasil didapatkan\n\n**Inventory**\n"
                    .. table.concat(lines, "\n"),
                color = 0xE67E22,
                footer = { text = FOOTER },
                timestamp = DateTime.now():ToIsoDate(),
            }}
        }),
    })
end

if CFG["Webhook URL"] ~= "" and req then
    local SAVE = "ic_items_" .. player.Name .. ".json"
    local last
    if isfile and isfile(SAVE) then
        local ok, d = pcall(function() return HttpService:JSONDecode(readfile(SAVE)) end)
        if ok and type(d) == "table" then last = d end
    end

    task.spawn(function()
        while true do
            local totals = collect()
            local sum = 0
            for _, n in ipairs(ORDER) do sum += totals[n] end

            -- sum 0 = inventory belum siap, jangan dijadikan patokan
            if sum > 0 or last then
                if last then
                    for _, n in ipairs(ORDER) do
                        local diff = totals[n] - (last[n] or 0)
                        if diff > 0 then
                            sendItem(n, diff, totals)
                            task.wait(0.7)
                        end
                    end
                end
                if sum > 0 then
                    last = totals
                    if writefile then
                        pcall(writefile, SAVE, HttpService:JSONEncode(totals))
                    end
                end
            end
            task.wait(CFG["Item Check Interval"])
        end
    end)
end

-- ===== Auto dungeon =====
if game.PlaceId == LOBBY_ID then
    warn("[IC] lobby")
    task.wait(CFG["Join Delay"])

    local Party = RS:WaitForChild("Remotes"):WaitForChild("DungeonParty")
    local PlayerData = require(RS:WaitForChild("Shared"):WaitForChild("Modules")
        :WaitForChild("DataReceiver"):WaitForChild("PlayerData"))
    local TowerUtil = require(RS.Shared:WaitForChild("Utilities"):WaitForChild("TowerUtil"))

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
                        and not (TowerUtil.NeverPlayable and TowerUtil.NeverPlayable[u.CharacterName]) then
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
            warn("[IC] team", i, units[i].CharacterName, units[i]._dmg)
        end
        return ids
    end

    local function candidates()
        local d = PlayerData.Get()
        local out = {}
        if type(d) ~= "table" then return out end

        local packs = d.Inventory and d.Inventory.Packs or {}
        local all = topIds({ packs.Placed, packs.Backpack })
        if #all > 0 then table.insert(out, all) end
        local placed = topIds({ packs.Placed })
        if #placed > 0 then table.insert(out, placed) end
        return out
    end

    local function call(name, ...)
        local args = { ... }
        local ok, r = pcall(function()
            return Party[name]:InvokeServer(unpack(args))
        end)
        warn("[IC]", name, ok, ser(r))
        return ok and not (type(r) == "table" and r.Success == false)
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
    warn("[IC] dungeon")
    local Towers = RS:WaitForChild("Remotes"):WaitForChild("Towers")
    local autoOn = false

    while true do
        pcall(function()
            if not autoOn then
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
