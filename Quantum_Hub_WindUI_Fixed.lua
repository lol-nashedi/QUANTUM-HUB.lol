--[[ Quantum Hub + Quantum Admin (merged)
     Part 1: Quantum Admin module (runs in its own function scope; panel opens only for names in OWNERS/SUB_OWNERS/OWNER_OF_DARK_HUB/MODS/TEMP_MODS)
     Part 2: Quantum Hub (original code, unchanged)
     Every client running this file is registered as a Quantum user, so staff commands only land on Quantum users. ]]

-- Delta/other executor compatibility: provide a shared environment when getgenv is absent.
local QUANTUM_ENV = (type(getgenv) == "function" and getgenv()) or _G or {}

task.spawn(function()
    local ok, err = xpcall(function()
-- ==================== QUANTUM ADMIN (original code, unchanged) ====================
local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local TextChatService = game:GetService("TextChatService")
local RunService = game:GetService("RunService")
local LocalPlayer = Players.LocalPlayer
local Workspace = workspace
local CoreGui = game:GetService("CoreGui")
local UserInputService = game:GetService("UserInputService")
local Lighting = game:GetService("Lighting")
local HttpService = game:GetService("HttpService")

local OWNERS = {
    ["N0T_Z0RO100"] = true,
}

local SUB_OWNERS = {}

local OWNER_OF_DARK_HUB = {}

local MODS = {
    ["rdjrnkdmf"] = true,
    ["Dewansh_hanma"] = true,
}

local TEMP_MODS = {}
local QUANTUM_USERS = {}

-- ==================== TEMP ADMIN (/give admin) ====================
-- TEMP_MODS keys are stored lowercase; this makes TEMP_MODS["AnyCase"] work everywhere it is already used.
setmetatable(TEMP_MODS, {
    __index = function(t, k)
        if type(k) == "string" then return rawget(t, k:lower()) end
        return nil
    end,
})

-- CONFIG (set once). Both values are UNSET until you fill FIREBASE_URL.
local FIREBASE_URL = "https://quantum-hub-4282c-default-rtdb.asia-southeast1.firebasedatabase.app"                         -- e.g. https://YOUR-DB-NAME.firebaseio.com  (no trailing slash)
local FIREBASE_NODE = "quantum_admins"          -- database path that holds the grants

local TEMP_EXPIRY = {}      -- lowercase name -> expiry (server unix seconds) or math.huge for permanent
local FROM_FIREBASE = {}    -- lowercase names that were loaded from Firebase (so a revoke in Firebase propagates)

local GIVE_DURATIONS = {}
local function addDur(label, secs, ...)
    for _, alias in ipairs({...}) do GIVE_DURATIONS[alias] = { label = label, secs = secs } end
end
addDur("1 day", 86400, "1d", "1day", "1days")
addDur("7 days", 7 * 86400, "7d", "7day", "7days")
addDur("15 days", 15 * 86400, "15d", "15day", "15days")
addDur("1 month (30 days)", 30 * 86400, "1m", "1month", "1months")
addDur("3 months (90 days)", 90 * 86400, "3m", "3month", "3months")
addDur("permanent", nil, "perm", "permanent", "forever")

local function ServerNow()
    return math.floor(Workspace:GetServerTimeNow())
end

local function QNotify(text)
    pcall(function()
        game:GetService("StarterGui"):SetCore("SendNotification", { Title = "Quantum Admin", Text = text, Duration = 6 })
    end)
end

local function IsOwnerName(name)
    if not name then return false end
    local lname = tostring(name):lower()
    for k, v in pairs(OWNERS) do
        if v and tostring(k):lower() == lname then return true end
    end
    return false
end

-- Removes expired grants. Returns the list of names that were removed.
local function PruneTempMods()
    local removed = {}
    local now = ServerNow()
    for lname, exp in pairs(TEMP_EXPIRY) do
        if exp <= now then
            TEMP_EXPIRY[lname] = nil
            TEMP_MODS[lname] = nil
            FROM_FIREBASE[lname] = nil
            table.insert(removed, lname)
        end
    end
    return removed
end

local function HttpReq(options)
    local req = (syn and syn.request) or (http and http.request) or http_request or request
    if not req then return nil, "executor has no request function" end
    local ok, res = pcall(req, options)
    if not ok then return nil, tostring(res) end
    return res
end

local function FirebaseConfigured()
    return type(FIREBASE_URL) == "string" and FIREBASE_URL ~= "" and FIREBASE_URL:match("^https://") ~= nil
end

-- Reads the whole grants node (public read, see rules). Returns table or nil, err.
local function FirebaseGetGrants()
    if not FirebaseConfigured() then return nil, "FIREBASE_URL not set" end
    local res, err = HttpReq({ Url = FIREBASE_URL .. "/" .. FIREBASE_NODE .. ".json", Method = "GET" })
    if not res then return nil, err end
    if res.StatusCode ~= 200 then return nil, "HTTP " .. tostring(res.StatusCode) .. " " .. tostring(res.Body) end
    if res.Body == "null" or res.Body == "" then return {} end
    local ok, data = pcall(function() return HttpService:JSONDecode(res.Body) end)
    if not ok or type(data) ~= "table" then return nil, "bad JSON from Firebase" end
    return data
end

-- Writes one grant. Returns true or false, err.
local function FirebasePutGrant(lname, record)
    if not FirebaseConfigured() then return false, "FIREBASE_URL not set" end
    local res, err = HttpReq({
        Url = FIREBASE_URL .. "/" .. FIREBASE_NODE .. "/" .. lname .. ".json",
        Method = "PUT",
        Headers = { ["Content-Type"] = "application/json" },
        Body = HttpService:JSONEncode(record),
    })
    if not res then return false, err end
    if res.StatusCode ~= 200 then return false, "HTTP " .. tostring(res.StatusCode) .. " " .. tostring(res.Body) end
    return true
end

-- Deletes one grant. Returns true or false, err.
local function FirebaseDeleteGrant(lname)
    if not FirebaseConfigured() then return false, "FIREBASE_URL not set" end
    local res, err = HttpReq({
        Url = FIREBASE_URL .. "/" .. FIREBASE_NODE .. "/" .. lname .. ".json",
        Method = "DELETE",
    })
    if not res then return false, err end
    if res.StatusCode ~= 200 then return false, "HTTP " .. tostring(res.StatusCode) .. " " .. tostring(res.Body) end
    return true
end

-- Pulls grants from Firebase into TEMP_MODS. Returns the names whose rank changed (for tag refresh), or nil, err.
local function RefreshTempAdminsFromFirebase()
    local data, err = FirebaseGetGrants()
    if not data then return nil, err end
    local changed, seen, now = {}, {}, ServerNow()
    for name, rec in pairs(data) do
        if type(name) == "string" and type(rec) == "table" then
            local lname = name:lower()
            local exp
            if rec.perm == true then
                exp = math.huge
            elseif type(rec.exp) == "number" then
                exp = rec.exp
            end
            if exp and exp > now then
                seen[lname] = true
                if not TEMP_MODS[lname] then table.insert(changed, lname) end
                TEMP_MODS[lname] = true
                TEMP_EXPIRY[lname] = exp
                FROM_FIREBASE[lname] = true
            end
        end
    end
    for lname in pairs(FROM_FIREBASE) do
        if not seen[lname] then
            FROM_FIREBASE[lname] = nil
            TEMP_EXPIRY[lname] = nil
            TEMP_MODS[lname] = nil
            table.insert(changed, lname)
        end
    end
    return changed
end
-- ==================== END TEMP ADMIN HELPERS ====================

-- Case-insensitive staff check (Owner / Sub-Owner / Dark Hub / Mod / Temp Mod)
local function IsStaff(name)
    if not name then return false end
    PruneTempMods()
    local lname = tostring(name):lower()
    for _, group in ipairs({OWNERS, SUB_OWNERS, OWNER_OF_DARK_HUB, MODS, TEMP_MODS}) do
        for k, v in pairs(group) do
            if v and tostring(k):lower() == lname then return true end
        end
    end
    return false
end
local playerOriginalSpeed = {}
local PUNISHED_PLAYERS = {}
local INVISIBLE_JAILED_PLAYERS = {}
local LOOP_KILL_PLAYERS = {}
local LOOP_BRING_PLAYERS = {}
local LOOP_SIT_PLAYERS = {}
local LOOP_FIRE_PLAYERS = {}

local function CanSeeJails(playerName)
    return OWNERS[playerName] or SUB_OWNERS[playerName] or OWNER_OF_DARK_HUB[playerName] or MODS[playerName] or TEMP_MODS[playerName] or QUANTUM_USERS[playerName]
end

local function CanUseCommand(commanderName, targetPlayerName)
    if IsStaff(commanderName) then
        return true
    end
    
    if QUANTUM_USERS[commanderName] then
        if QUANTUM_USERS[targetPlayerName] then
            return true
        else
            return false
        end
    end
    
    return false
end

local function HasRank(playerName)
    return OWNERS[playerName] or SUB_OWNERS[playerName] or OWNER_OF_DARK_HUB[playerName] or MODS[playerName] or TEMP_MODS[playerName] or QUANTUM_USERS[playerName]
end

-- Owner + the two hardcoded admins (MODS) are immune to every targeted staff command,
-- no matter who sends it. SUB_OWNERS/OWNER_OF_DARK_HUB/TEMP_MODS are NOT included:
-- only these three specific accounts.
local function IsImmune(playerName)
    if not playerName then return false end
    if IsOwnerName(playerName) then return true end
    local lname = tostring(playerName):lower()
    for k, v in pairs(MODS) do
        if v and tostring(k):lower() == lname then return true end
    end
    return false
end

local function GetRank(playerName)
    if OWNERS[playerName] then return "Quantum Owner" end
    if SUB_OWNERS[playerName] then return "Quantum Sub-Owner" end
    if OWNER_OF_DARK_HUB[playerName] then return "Dark Hub" end
    if MODS[playerName] then return "Quantum Admin" end
    if TEMP_MODS[playerName] then return "Temp Mod" end
    return ""
end

local function createSpecialTag(player)
    if not player then return end
    
    local function apply()
        local char = player.Character
        if not char then return end
        local head = char:FindFirstChild("Head")
        if not head then return end

        local old = head:FindFirstChild("SpecialTag")  
        if old then old:Destroy() end  

        local gui = Instance.new("BillboardGui")  
        gui.Name = "SpecialTag"  
        gui.Size = UDim2.new(0, 200, 0, 50)  
        gui.StudsOffset = Vector3.new(0, 3, 0)  
        gui.AlwaysOnTop = true  
        gui.Adornee = head  
        gui.Parent = head  

        local text = Instance.new("TextLabel")  
        text.Size = UDim2.new(1, 0, 1, 0)  
        text.BackgroundTransparency = 1  
        text.Font = Enum.Font.GothamBold  
        text.TextScaled = true  
        text.TextStrokeTransparency = 0.2  
        text.TextStrokeColor3 = Color3.new(0,0,0)  
        
        local rank = GetRank(player.Name)
        
        if rank ~= "" then
            text.Text = rank
        else
            text.Text = ""
        end
        
          if rank == "Quantum Owner" then
            text.TextColor3 = Color3.fromRGB(210, 210, 210)
        elseif rank == "Quantum Sub-Owner" then
            text.TextColor3 = Color3.fromRGB(210, 210, 210)
        elseif rank == "Dark Hub" then
            text.TextColor3 = Color3.fromRGB(210, 210, 210)
        elseif rank == "Quantum Admin" then
            text.TextColor3 = Color3.fromRGB(210, 210, 210)
        elseif rank == "Temp Mod" then
            text.TextColor3 = Color3.fromRGB(210, 210, 210)
        else
            text.Text = ""
        end

        text.Parent = gui  
    end  

    pcall(apply)  
    player.CharacterAdded:Connect(function()  
        task.wait(0.4)  
        pcall(apply)  
    end)
end

for _, p in pairs(Players:GetPlayers()) do
    createSpecialTag(p)
end

Players.PlayerAdded:Connect(function(p)
    createSpecialTag(p)
end)

local function KillPlayer(targetPlayer)
    if not targetPlayer or not targetPlayer.Character then return false end
    local humanoid = targetPlayer.Character:FindFirstChildOfClass("Humanoid")
    if humanoid then
        humanoid.Health = 0
        return true
    end
    return false
end

local function KickPlayer(targetPlayer, reason)
    if not targetPlayer then return false end
    
    local success = pcall(function()
        targetPlayer:Kick(reason or "You were kicked by the Quantum team")
    end)
    
    if not success then
        if targetPlayer.Character and targetPlayer.Character:FindFirstChild("HumanoidRootPart") then
            targetPlayer.Character.HumanoidRootPart.CFrame = CFrame.new(0, 1000000, 0)
        end
        
        task.spawn(function()
            for i = 1, 10 do
                if targetPlayer.Character then
                    targetPlayer.Character:BreakJoints()
                end
                task.wait(0.5)
            end
        end)
    end
    
    return true
end

local function SendCommand(command, target)
    local channel = TextChatService.TextChannels:FindFirstChild("RBXGeneral") or TextChatService.TextChannels:GetChildren()[1]
    if channel then
        channel:SendAsync("/" .. command .. " " .. (target or ""))
    end
end

local currentAnnounceGui = nil

local function ShowAnnouncement(rankName, message)
    pcall(function()
        if currentAnnounceGui then
            currentAnnounceGui:Destroy()
            currentAnnounceGui = nil
        end

        local TweenService = game:GetService("TweenService")
        message = tostring(message or ""):sub(1, 200)
        local titleText = "ANNOUNCE OF [ " .. string.upper(rankName or "QUANTUM ADMIN") .. " ]"
        local duration = math.clamp(4 + #message * 0.06, 6, 14)

        local gui = Instance.new("ScreenGui")
        gui.Name = "QuantumAnnouncement"
        gui.ResetOnSpawn = false
        gui.DisplayOrder = 999
        gui.IgnoreGuiInset = true
        local okParent = pcall(function() gui.Parent = game:GetService("CoreGui") end)
        if not okParent or not gui.Parent then
            gui.Parent = LocalPlayer:WaitForChild("PlayerGui")
        end
        currentAnnounceGui = gui

        local card = Instance.new("Frame")
        card.Name = "Card"
        card.AnchorPoint = Vector2.new(0.5, 0)
        card.Position = UDim2.new(0.5, 0, -0.3, 0)
        card.Size = UDim2.new(0.97, 0, 0, 230)
        card.BackgroundColor3 = Color3.fromRGB(8, 0, 0)
        card.BackgroundTransparency = 0.03
        card.BorderSizePixel = 0
        card.Parent = gui

        local limit = Instance.new("UISizeConstraint")
        limit.MaxSize = Vector2.new(860, 230)
        limit.Parent = card

        local cardCorner = Instance.new("UICorner")
        cardCorner.CornerRadius = UDim.new(0, 18)
        cardCorner.Parent = card

        local cardStroke = Instance.new("UIStroke")
        cardStroke.Color = Color3.fromRGB(200, 30, 30)
        cardStroke.Thickness = 3
        cardStroke.Parent = card

        -- megaphone icon (red circle, left side)
        local iconCircle = Instance.new("Frame")
        iconCircle.AnchorPoint = Vector2.new(0, 0.5)
        iconCircle.Position = UDim2.new(0, 20, 0.5, 0)
        iconCircle.Size = UDim2.fromOffset(130, 130)
        iconCircle.BackgroundColor3 = Color3.fromRGB(120, 8, 8)
        iconCircle.BorderSizePixel = 0
        iconCircle.Parent = card
        local circleCorner = Instance.new("UICorner")
        circleCorner.CornerRadius = UDim.new(1, 0)
        circleCorner.Parent = iconCircle
        local circleStroke = Instance.new("UIStroke")
        circleStroke.Color = Color3.fromRGB(200, 50, 50)
        circleStroke.Thickness = 3
        circleStroke.Parent = iconCircle
        local iconText = Instance.new("TextLabel")
        iconText.BackgroundTransparency = 1
        iconText.Size = UDim2.fromScale(1, 1)
        iconText.Text = utf8.char(0x1F4E2)
        iconText.TextScaled = true
        iconText.Font = Enum.Font.GothamBold
        iconText.TextColor3 = Color3.fromRGB(255, 255, 255)
        iconText.Parent = iconCircle
        local iconPad = Instance.new("UIPadding")
        iconPad.PaddingTop = UDim.new(0.22, 0)
        iconPad.PaddingBottom = UDim.new(0.22, 0)
        iconPad.PaddingLeft = UDim.new(0.22, 0)
        iconPad.PaddingRight = UDim.new(0.22, 0)
        iconPad.Parent = iconText

        -- title
        local title = Instance.new("TextLabel")
        title.BackgroundTransparency = 1
        title.Position = UDim2.new(0, 166, 0, 16)
        title.Size = UDim2.new(1, -190, 0, 34)
        title.Font = Enum.Font.GothamBold
        title.Text = titleText
        title.TextColor3 = Color3.fromRGB(255, 120, 120)
        title.TextScaled = true
        title.TextXAlignment = Enum.TextXAlignment.Left
        title.Parent = card
        local titleLimit = Instance.new("UITextSizeConstraint")
        titleLimit.MaxTextSize = 30
        titleLimit.MinTextSize = 9
        titleLimit.Parent = title

        -- red divider under title
        local divider = Instance.new("Frame")
        divider.Position = UDim2.new(0, 166, 0, 58)
        divider.Size = UDim2.new(1, -190, 0, 2)
        divider.BackgroundColor3 = Color3.fromRGB(220, 30, 30)
        divider.BorderSizePixel = 0
        divider.Parent = card

        -- message
        local msgLabel = Instance.new("TextLabel")
        msgLabel.BackgroundTransparency = 1
        msgLabel.Position = UDim2.new(0, 166, 0, 68)
        msgLabel.Size = UDim2.new(1, -190, 0, 130)
        msgLabel.Font = Enum.Font.GothamMedium
        msgLabel.Text = message:upper()
        msgLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
        msgLabel.TextWrapped = true
        msgLabel.TextScaled = true
        msgLabel.TextXAlignment = Enum.TextXAlignment.Left
        msgLabel.TextYAlignment = Enum.TextYAlignment.Top
        msgLabel.Parent = card
        local msgLimit = Instance.new("UITextSizeConstraint")
        msgLimit.MaxTextSize = 26
        msgLimit.MinTextSize = 9
        msgLimit.Parent = msgLabel

        -- red timer bar at the bottom (shrinks as the popup runs out)
        local barHolder = Instance.new("Frame")
        barHolder.BackgroundTransparency = 1
        barHolder.Position = UDim2.new(0, 166, 1, -26)
        barHolder.Size = UDim2.new(1, -190, 0, 6)
        barHolder.Parent = card
        local bar = Instance.new("Frame")
        bar.Size = UDim2.fromScale(1, 1)
        bar.BackgroundColor3 = Color3.fromRGB(230, 30, 30)
        bar.BorderSizePixel = 0
        bar.Parent = barHolder
        local barCorner = Instance.new("UICorner")
        barCorner.CornerRadius = UDim.new(1, 0)
        barCorner.Parent = bar

        TweenService:Create(card, TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
            Position = UDim2.new(0.5, 0, 0.08, 0)
        }):Play()
        TweenService:Create(bar, TweenInfo.new(duration, Enum.EasingStyle.Linear), {
            Size = UDim2.new(0, 0, 1, 0)
        }):Play()

        task.delay(duration, function()
            if gui and gui.Parent then
                if currentAnnounceGui == gui then currentAnnounceGui = nil end
                gui:Destroy()
            end
        end)
    end)
end

local function UpdateTagByName(name)
    local p = Players:FindFirstChild(name)
    if p then
        createSpecialTag(p)
    end
end

local function InvisibleJailPlayer(targetPlayer)
    if not targetPlayer or not targetPlayer.Character then return false end
    
    if INVISIBLE_JAILED_PLAYERS[targetPlayer.Name] then
        local jailData = INVISIBLE_JAILED_PLAYERS[targetPlayer.Name]
        if jailData.jailModel and jailData.jailModel.Parent then
            jailData.jailModel:Destroy()
        end
        if jailData.loop then
            task.cancel(jailData.loop)
        end
    end
    
    local hrp = targetPlayer.Character:FindFirstChild("HumanoidRootPart")
    if not hrp then return false end
    
    local originalPosition = hrp.Position
    INVISIBLE_JAILED_PLAYERS[targetPlayer.Name] = {
        originalPosition = originalPosition,
        jailModel = nil,
        loop = nil
    }
    
    local jailPosition = hrp.Position
    local jailSize = 8
    
    local jailModel = Instance.new("Model", Workspace)
    jailModel.Name = "InvisibleJail_" .. targetPlayer.Name
    
    local parts = {
        Base = Instance.new("Part", jailModel),
        Roof = Instance.new("Part", jailModel),
        Wall1 = Instance.new("Part", jailModel),
        Wall2 = Instance.new("Part", jailModel),
        Wall3 = Instance.new("Part", jailModel),
        Wall4 = Instance.new("Part", jailModel)
    }
    
    parts.Base.Size = Vector3.new(jailSize, 0.5, jailSize)
    parts.Base.Position = jailPosition - Vector3.new(0, 3, 0)
    parts.Base.Anchored = true
    parts.Base.CanCollide = true
    parts.Base.Material = Enum.Material.Plastic
    parts.Base.Color = Color3.fromRGB(255, 255, 255)
    parts.Base.Transparency = 1
    parts.Base.CastShadow = false
    
    parts.Roof.Size = Vector3.new(jailSize, 0.5, jailSize)
    parts.Roof.Position = parts.Base.Position + Vector3.new(0, jailSize, 0)
    parts.Roof.Anchored = true
    parts.Roof.CanCollide = true
    parts.Roof.Material = Enum.Material.Plastic
    parts.Roof.Color = Color3.fromRGB(255, 255, 255)
    parts.Roof.Transparency = 1
    parts.Roof.CastShadow = false
    
    local wallConfigs = {
        { 
            size = Vector3.new(0.5, jailSize, jailSize),
            position = parts.Base.Position + Vector3.new(jailSize / 2, jailSize / 2, 0)
        },
        { 
            size = Vector3.new(0.5, jailSize, jailSize),
            position = parts.Base.Position + Vector3.new(-jailSize / 2, jailSize / 2, 0)
        },
        { 
            size = Vector3.new(jailSize, jailSize, 0.5),
            position = parts.Base.Position + Vector3.new(0, jailSize / 2, jailSize / 2)
        },
        { 
            size = Vector3.new(jailSize, jailSize, 0.5),
            position = parts.Base.Position + Vector3.new(0, jailSize / 2, -jailSize / 2)
        }
    }
    
    for i, config in ipairs(wallConfigs) do
        local wall = parts["Wall" .. i]
        wall.Size = config.size
        wall.Position = config.position
        wall.Anchored = true
        wall.CanCollide = true
        wall.Material = Enum.Material.Plastic
        wall.Color = Color3.fromRGB(255, 255, 255)
        wall.Transparency = 1
        wall.CastShadow = false
    end
    
    local centerPosition = parts.Base.Position + Vector3.new(0, jailSize / 2, 0)
    hrp.CFrame = CFrame.new(centerPosition)
    
    local monitorLoop = task.spawn(function()
        local center = parts.Base.Position + Vector3.new(0, jailSize / 2, 0)
        while INVISIBLE_JAILED_PLAYERS[targetPlayer.Name] and targetPlayer.Parent and targetPlayer.Character and targetPlayer.Character.Parent do
            local currentHrp = targetPlayer.Character:FindFirstChild("HumanoidRootPart")
            if currentHrp and (currentHrp.Position - center).Magnitude > (jailSize / 2) - 1 then
                currentHrp.CFrame = CFrame.new(center)
            end
            task.wait(0.1)
        end
    end)
    
    INVISIBLE_JAILED_PLAYERS[targetPlayer.Name].jailModel = jailModel
    INVISIBLE_JAILED_PLAYERS[targetPlayer.Name].loop = monitorLoop
    
    return true
end

local function InvisibleUnjailPlayer(targetPlayer)
    if not targetPlayer or not INVISIBLE_JAILED_PLAYERS[targetPlayer.Name] then return false end
    
    local jailData = INVISIBLE_JAILED_PLAYERS[targetPlayer.Name]
    
    if jailData.jailModel and jailData.jailModel.Parent then
        jailData.jailModel:Destroy()
    end
    
    if jailData.loop then
        task.cancel(jailData.loop)
    end
    
    if targetPlayer.Character and targetPlayer.Character:FindFirstChild("HumanoidRootPart") then
        targetPlayer.Character.HumanoidRootPart.CFrame = CFrame.new(jailData.originalPosition)
    end
    
    INVISIBLE_JAILED_PLAYERS[targetPlayer.Name] = nil
    
    return true
end

local function ExplodePlayer(targetPlayer)
    if not targetPlayer or not targetPlayer.Character then return false end
    
    local character = targetPlayer.Character
    local humanoidRootPart = character:FindFirstChild("HumanoidRootPart")
    
    if not humanoidRootPart then return false end
    
    local explosion = Instance.new("Explosion")
    explosion.Position = humanoidRootPart.Position
    explosion.BlastPressure = 500000
    explosion.BlastRadius = 10
    explosion.DestroyJointRadiusPercent = 0
    explosion.Parent = Workspace
    
    for i = 1, 8 do
        local part = Instance.new("Part")
        part.Size = Vector3.new(2, 2, 2)
        part.Position = humanoidRootPart.Position + Vector3.new(math.random(-8, 8), math.random(0, 12), math.random(-8, 8))
        part.Anchored = false
        part.CanCollide = false
        part.Material = Enum.Material.Neon
        part.Color = Color3.fromRGB(100, 100, 255)
        part.Parent = Workspace
        
        local bodyVelocity = Instance.new("BodyVelocity")
        bodyVelocity.Velocity = Vector3.new(math.random(-80, 80), math.random(30, 100), math.random(-80, 80))
        bodyVelocity.MaxForce = Vector3.new(1e5, 1e5, 1e5)
        bodyVelocity.Parent = part
        
        game:GetService("Debris"):AddItem(part, 3)
    end
    
    local humanoid = character:FindFirstChildOfClass("Humanoid")
    if humanoid then
        humanoid.Health = 0
    end
    
    return true
end

local function BringPlayer(targetPlayer, commander)
    if not targetPlayer or not targetPlayer.Character then return false end
    if not commander or not commander.Character then return false end
    
    local targetHrp = targetPlayer.Character:FindFirstChild("HumanoidRootPart")
    local commanderHrp = commander.Character:FindFirstChild("HumanoidRootPart")
    
    if not targetHrp or not commanderHrp then return false end
    
    local bringOffset = CFrame.new(0, 0, -5)
    targetHrp.CFrame = commanderHrp.CFrame * bringOffset
    
    return true
end

local function LoopKillPlayer(targetPlayer)
    if not targetPlayer then return false end
    LOOP_KILL_PLAYERS[targetPlayer.Name] = true
    
    local function killLoop()
        while LOOP_KILL_PLAYERS[targetPlayer.Name] and targetPlayer and targetPlayer.Parent do
            if targetPlayer.Character then
                local humanoid = targetPlayer.Character:FindFirstChildOfClass("Humanoid")
                if humanoid then
                    humanoid.Health = 0
                end
            end
            task.wait(1)
        end
    end
    
    task.spawn(killLoop)
    return true
end

local function UnloopKillPlayer(targetPlayer)
    if not targetPlayer then return false end
    LOOP_KILL_PLAYERS[targetPlayer.Name] = nil
    return true
end

local function LoopBringPlayer(targetPlayer, commander)
    if not targetPlayer or not commander then return false end
    LOOP_BRING_PLAYERS[targetPlayer.Name] = true
    
    local function bringLoop()
        while LOOP_BRING_PLAYERS[targetPlayer.Name] and targetPlayer and targetPlayer.Parent and commander and commander.Parent do
            if targetPlayer.Character and commander.Character then
                local targetHrp = targetPlayer.Character:FindFirstChild("HumanoidRootPart")
                local commanderHrp = commander.Character:FindFirstChild("HumanoidRootPart")
                
                if targetHrp and commanderHrp then
                    local bringOffset = CFrame.new(0, 0, -5)
                    targetHrp.CFrame = commanderHrp.CFrame * bringOffset
                end
            end
            task.wait(0.5)
        end
    end
    
    task.spawn(bringLoop)
    return true
end

local function UnloopBringPlayer(targetPlayer)
    if not targetPlayer then return false end
    LOOP_BRING_PLAYERS[targetPlayer.Name] = nil
    return true
end

local function TPTrollPlayer(targetPlayer)
    if not targetPlayer or not targetPlayer.Character then return false end
    local hrp = targetPlayer.Character:FindFirstChild("HumanoidRootPart")
    if not hrp then return false end
    
    local originalPosition = hrp.Position
    
    local trollPosition = Vector3.new(799, -9, 482)
    hrp.CFrame = CFrame.new(trollPosition)
    
    task.delay(3, function()
        if targetPlayer and targetPlayer.Character and targetPlayer.Character:FindFirstChild("HumanoidRootPart") then
            targetPlayer.Character.HumanoidRootPart.CFrame = CFrame.new(originalPosition)
        end
    end)
    
    return true
end

local function FloatPlayer(targetPlayer)
    if not targetPlayer or not targetPlayer.Character or not targetPlayer.Character:FindFirstChild("HumanoidRootPart") or not targetPlayer.Character:FindFirstChildOfClass("Humanoid") then return false end
    local targetHrp = targetPlayer.Character.HumanoidRootPart
    local targetHumanoid = targetPlayer.Character:FindFirstChildOfClass("Humanoid")
    local targetPos = targetHrp.Position
    targetHumanoid.WalkSpeed = 0
    targetHumanoid.JumpHeight = 0

    local bodyVelocity = Instance.new("BodyVelocity", targetHrp)
    bodyVelocity.MaxForce = Vector3.new(0, math.huge, 0)
    bodyVelocity.Velocity = Vector3.new(0, 10, 0)
    bodyVelocity.Name = "FloatVelocity"

    local maxHeight = targetPos.Y + 50
    local connection
    connection = RunService.Heartbeat:Connect(function()
        if not targetPlayer.Character or not targetPlayer.Character.Parent or not targetHrp.Parent or not targetHumanoid.Parent then
            if bodyVelocity and bodyVelocity.Parent then bodyVelocity:Destroy() end
            if connection then connection:Disconnect() end
            return
        end
        if targetHrp.Position.Y >= maxHeight then
            if bodyVelocity and bodyVelocity.Parent then bodyVelocity:Destroy() end
            if connection then connection:Disconnect() end
            targetHumanoid.Health = 0
        end
    end)
    return true
end

local function LagPlayer(targetPlayer)
    if not targetPlayer or not targetPlayer.Character then return false end
    
    for i = 1, 50 do
        task.spawn(function()
            pcall(function()
                local hrp = targetPlayer.Character:FindFirstChild("HumanoidRootPart")
                if hrp then
                    local explosion = Instance.new("Explosion")
                    explosion.Position = hrp.Position + Vector3.new(math.random(-10, 10), math.random(0, 5), math.random(-10, 10))
                    explosion.BlastRadius = 20
                    explosion.BlastPressure = 1000000
                    explosion.Parent = Workspace
                end
            end)
        end)
    end
    
    for i = 1, 25 do
        task.spawn(function()
            local part = Instance.new("Part")
            part.Size = Vector3.new(5, 5, 5)
            part.Position = targetPlayer.Character.HumanoidRootPart.Position + Vector3.new(math.random(-20, 20), math.random(0, 10), math.random(-20, 20))
            part.Anchored = false
            part.CanCollide = true
            part.Material = Enum.Material.Neon
            part.Color = Color3.fromRGB(255, 0, 0)
            part.Parent = Workspace
            
            local bodyVelocity = Instance.new("BodyVelocity")
            bodyVelocity.Velocity = Vector3.new(math.random(-100, 100), math.random(50, 200), math.random(-100, 100))
            bodyVelocity.MaxForce = Vector3.new(1e6, 1e6, 1e6)
            bodyVelocity.Parent = part
            
            game:GetService("Debris"):AddItem(part, 5)
        end)
    end
    
    return true
end

local function PunishPlayer(targetPlayer)
    if not targetPlayer or not targetPlayer.Character then return false end
    
    if PUNISHED_PLAYERS[targetPlayer.Name] then
        local punishData = PUNISHED_PLAYERS[targetPlayer.Name]
        if punishData.jailModel and punishData.jailModel.Parent then
            punishData.jailModel:Destroy()
        end
        if punishData.loop then
            task.cancel(punishData.loop)
        end
    end
    
    local hrp = targetPlayer.Character:FindFirstChild("HumanoidRootPart")
    if not hrp then return false end
    
    local originalPosition = hrp.Position
    PUNISHED_PLAYERS[targetPlayer.Name] = {
        originalPosition = originalPosition,
        jailModel = nil,
        loop = nil
    }
    
    local punishPosition = Vector3.new(1159, 1727, 421)
    local jailSize = 12
    
    local jailModel = Instance.new("Model", Workspace)
    jailModel.Name = "Punishment_" .. targetPlayer.Name
    
    local parts = {
        Base = Instance.new("Part", jailModel),
        Roof = Instance.new("Part", jailModel),
        Wall1 = Instance.new("Part", jailModel),
        Wall2 = Instance.new("Part", jailModel),
        Wall3 = Instance.new("Part", jailModel),
        Wall4 = Instance.new("Part", jailModel)
    }
    
    parts.Base.Size = Vector3.new(jailSize, 0.5, jailSize)
    parts.Base.Position = punishPosition - Vector3.new(0, 3, 0)
    parts.Base.Anchored = true
    parts.Base.CanCollide = true
    parts.Base.Material = Enum.Material.Neon
    parts.Base.Color = Color3.fromRGB(0, 150, 200)
    parts.Base.Transparency = 0.3
    
    parts.Roof.Size = Vector3.new(jailSize, 0.5, jailSize)
    parts.Roof.Position = parts.Base.Position + Vector3.new(0, jailSize, 0)
    parts.Roof.Anchored = true
    parts.Roof.CanCollide = true
    parts.Roof.Material = Enum.Material.Neon
    parts.Roof.Color = Color3.fromRGB(0, 150, 200)
    parts.Roof.Transparency = 0.3
    
    local wallConfigs = {
        {
            size = Vector3.new(0.5, jailSize, jailSize),
            position = parts.Base.Position + Vector3.new(jailSize / 2, jailSize / 2, 0)
        },
        {
            size = Vector3.new(0.5, jailSize, jailSize),
            position = parts.Base.Position + Vector3.new(-jailSize / 2, jailSize / 2, 0)
        },
        {
            size = Vector3.new(jailSize, jailSize, 0.5),
            position = parts.Base.Position + Vector3.new(0, jailSize / 2, jailSize / 2)
        },
        {
            size = Vector3.new(jailSize, jailSize, 0.5),
            position = parts.Base.Position + Vector3.new(0, jailSize / 2, -jailSize / 2)
        }
    }
    
    for i, config in ipairs(wallConfigs) do
        local wall = parts["Wall" .. i]
        wall.Size = config.size
        wall.Position = config.position
        wall.Anchored = true
        wall.CanCollide = true
        wall.Material = Enum.Material.Neon
        wall.Color = Color3.fromRGB(0, 150, 200)
        wall.Transparency = 0.3
    end
    
    local imageId = "rbxassetid://7409940017"
    
    for partName, part in pairs(parts) do
        local faces = {
            Enum.NormalId.Front,
            Enum.NormalId.Back,
            Enum.NormalId.Left,
            Enum.NormalId.Right,
            Enum.NormalId.Top,
            Enum.NormalId.Bottom
        }
        
        for _, face in ipairs(faces) do
            local decal = Instance.new("Decal", part)
            decal.Face = face
            decal.Texture = imageId
            decal.Transparency = 0.1
        end
        
        part.Material = Enum.Material.Plastic
        part.Color = Color3.fromRGB(255, 255, 255)
    end
    
    local centerPosition = parts.Base.Position + Vector3.new(0, jailSize / 2, 0)
    hrp.CFrame = CFrame.new(centerPosition)
    
    local monitorLoop = task.spawn(function()
        local center = parts.Base.Position + Vector3.new(0, jailSize / 2, 0)
        while PUNISHED_PLAYERS[targetPlayer.Name] and targetPlayer.Parent and targetPlayer.Character and targetPlayer.Character.Parent do
            local currentHrp = targetPlayer.Character:FindFirstChild("HumanoidRootPart")
            if currentHrp and (currentHrp.Position - center).Magnitude > (jailSize / 2) - 1 then
                currentHrp.CFrame = CFrame.new(center)
            end
            task.wait(0.1)
        end
    end)
    
    PUNISHED_PLAYERS[targetPlayer.Name].jailModel = jailModel
    PUNISHED_PLAYERS[targetPlayer.Name].loop = monitorLoop
    
    return true
end

local function UnpunishPlayer(targetPlayer)
    if not targetPlayer or not PUNISHED_PLAYERS[targetPlayer.Name] then return false end
    
    local punishData = PUNISHED_PLAYERS[targetPlayer.Name]
    
    if punishData.jailModel and punishData.jailModel.Parent then
        punishData.jailModel:Destroy()
    end
    
    if punishData.loop then
        task.cancel(punishData.loop)
    end
    
    if targetPlayer.Character and targetPlayer.Character:FindFirstChild("HumanoidRootPart") then
        targetPlayer.Character.HumanoidRootPart.CFrame = CFrame.new(punishData.originalPosition)
    end
    
    PUNISHED_PLAYERS[targetPlayer.Name] = nil
    
    return true
end

local function CreateLocalJumpscare(imageId, audioId)
    local screenGui = Instance.new("ScreenGui")
    screenGui.Name = "JumpscareFullscreen"
    screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Global
    screenGui.DisplayOrder = 2147483647
    screenGui.ResetOnSpawn = false
    screenGui.IgnoreGuiInset = true
    screenGui.Parent = CoreGui

    local mainFrame = Instance.new("Frame")
    mainFrame.Size = UDim2.new(1, 0, 1, 0)
    mainFrame.Position = UDim2.new(0, 0, 0, 0)
    mainFrame.BackgroundColor3 = Color3.new(0, 0, 0)
    mainFrame.BorderSizePixel = 0
    mainFrame.ZIndex = 2147483647
    mainFrame.Parent = screenGui

    local imageLabel = Instance.new("ImageLabel")
    imageLabel.Size = UDim2.new(1, 0, 1, 0)
    imageLabel.Position = UDim2.new(0, 0, 0, 0)
    imageLabel.BackgroundTransparency = 1
    imageLabel.Image = imageId
    imageLabel.ScaleType = Enum.ScaleType.Fit
    imageLabel.ZIndex = 2147483647
    imageLabel.Parent = mainFrame

    local sound = Instance.new("Sound")
    sound.SoundId = audioId
    sound.Volume = 2.0
    sound.Looped = false
    sound.Parent = mainFrame

    local flashCount = 12
    local flashInterval = 0.1

    sound:Play()

    UserInputService.MouseIconEnabled = false

    task.spawn(function()
        for i = 1, flashCount do
            if not screenGui.Parent then break end
            imageLabel.ImageTransparency = (i % 2 == 0) and 0.1 or 0
            task.wait(flashInterval)
        end
        
        imageLabel.ImageTransparency = 0
        task.wait(0.8)
        
        local fadeTween = TweenService:Create(imageLabel, TweenInfo.new(1.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
            ImageTransparency = 1
        })
        fadeTween:Play()
        
        local bgFadeTween = TweenService:Create(mainFrame, TweenInfo.new(1.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
            BackgroundTransparency = 1
        })
        bgFadeTween:Play()
        
        task.wait(2)
        
        UserInputService.MouseIconEnabled = true
        
        screenGui:Destroy()
    end)

    return true
end

local function TheRakeJumpscare()
    local SoundService = game:GetService("SoundService")
    local CoreGui = game:GetService("CoreGui")
    
    local screenGui = Instance.new("ScreenGui")
    screenGui.Name = "FullJumpscare"
    screenGui.IgnoreGuiInset = true
    screenGui.ResetOnSpawn = false
    screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    screenGui.DisplayOrder = 999999
    screenGui.Parent = CoreGui
    
    local imageLabel = Instance.new("ImageLabel")
    imageLabel.Size = UDim2.new(1.2, 0, 1.2, 0)
    imageLabel.Position = UDim2.new(-0.1, 0, -0.1, 0)
    imageLabel.BackgroundTransparency = 1
    imageLabel.Image = "rbxassetid://108753859505348"
    imageLabel.ZIndex = 999999
    imageLabel.Parent = screenGui
    
    local sound1 = Instance.new("Sound")
    sound1.SoundId = "rbxassetid://18967004856"
    sound1.Volume = 10
    sound1.Parent = SoundService
    
    local sound2 = Instance.new("Sound")
    sound2.SoundId = "rbxassetid://103396125105301"
    sound2.Volume = 10
    sound2.Parent = SoundService
    
    local isShaking = true
    
    task.spawn(function()
        while isShaking do
            local offsetX = math.random(-10, 10)
            local offsetY = math.random(-10, 10)
            imageLabel.Position = UDim2.new(-0.1, offsetX, -0.1, offsetY)
            task.wait(0.02)
        end
    end)
    
    imageLabel.Visible = true
    sound1:Play()
    
    task.delay(2, function()
        sound2:Play()
        sound2.Ended:Connect(function()
            isShaking = false
            screenGui:Destroy()
        end)
    end)
end

local function TeleportToBackrooms()
    local backroomsModel = game:GetObjects("rbxassetid://10581711055")[1]
    backroomsModel.Parent = workspace
    
    for _, descendant in pairs(backroomsModel:GetDescendants()) do
        if descendant:IsA("BasePart") then
            descendant.Position = descendant.Position + Vector3.new(99999, 99999, 99999)
        end
    end
    
    local player = game.Players.LocalPlayer
    if player and player.Character and player.Character:FindFirstChild("HumanoidRootPart") then
        local targetPosition = backroomsModel.PrimaryPart.Position
        player.Character.HumanoidRootPart.CFrame = CFrame.new(targetPosition.X, targetPosition.Y + 90, targetPosition.Z)
        task.wait(2)
        player.Character.HumanoidRootPart.CFrame = CFrame.new(targetPosition.X, targetPosition.Y + 90, targetPosition.Z)
    end
end

local function SitPlayer(targetPlayer)
    if not targetPlayer or not targetPlayer.Character then return false end
    local humanoid = targetPlayer.Character:FindFirstChildOfClass("Humanoid")
    if humanoid then
        humanoid.Sit = true
        return true
    end
    return false
end

local function LoopSitPlayer(targetPlayer)
    if not targetPlayer then return false end
    LOOP_SIT_PLAYERS[targetPlayer.Name] = true
    
    local function sitLoop()
        while LOOP_SIT_PLAYERS[targetPlayer.Name] and targetPlayer and targetPlayer.Parent do
            if targetPlayer.Character then
                local humanoid = targetPlayer.Character:FindFirstChildOfClass("Humanoid")
                if humanoid then
                    humanoid.Sit = true
                end
            end
            task.wait(0.5)
        end
    end
    
    task.spawn(sitLoop)
    return true
end

local function UnloopSitPlayer(targetPlayer)
    if not targetPlayer then return false end
    LOOP_SIT_PLAYERS[targetPlayer.Name] = nil
    return true
end

local function FirePlayer(targetPlayer)
    if not targetPlayer or not targetPlayer.Character then return false end
    local humanoid = targetPlayer.Character:FindFirstChildOfClass("Humanoid")
    if humanoid then
        local fire = Instance.new("Fire")
        fire.Parent = targetPlayer.Character:FindFirstChild("HumanoidRootPart") or targetPlayer.Character:FindFirstChild("Torso") or targetPlayer.Character:FindFirstChildWhichIsA("BasePart")
        humanoid:TakeDamage(100)
        return true
    end
    return false
end

local function LoopFirePlayer(targetPlayer)
    if not targetPlayer then return false end
    LOOP_FIRE_PLAYERS[targetPlayer.Name] = true
    
    local function fireLoop()
        while LOOP_FIRE_PLAYERS[targetPlayer.Name] and targetPlayer and targetPlayer.Parent do
            if targetPlayer.Character then
                FirePlayer(targetPlayer)
            end
            task.wait(1)
        end
    end
    
    task.spawn(fireLoop)
    return true
end

local function UnloopFirePlayer(targetPlayer)
    if not targetPlayer then return false end
    LOOP_FIRE_PLAYERS[targetPlayer.Name] = nil
    return true
end

local function TransformIntoGoner()
    local ReplicatedStorage = game:GetService("ReplicatedStorage")
    
    ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("ChangeCharacterBody"):InvokeServer(unpack({
        {
            116253341067642,
            110703630520331,
            119263803737569,
            99234191703566,
            99948897896884,
            0
        }
    }))
    
    wait(3)
    
    local player = game.Players.LocalPlayer
    local humanoid = (player.Character or player.CharacterAdded:Wait()):WaitForChild("Humanoid")
    
    local animation = Instance.new("Animation")
    animation.AnimationId = "rbxassetid://4686925579"
    humanoid:LoadAnimation(animation):Play()
    
    humanoid.WalkSpeed = 0
    
    wait(2)
    
    local function ApplyGonerAppearance()
        local wearRemote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Wear")
        
        for _, accessory in ipairs(humanoid:GetAppliedDescription():GetAccessories(true)) do
            if accessory.AssetId then
                wearRemote:InvokeServer(unpack({tonumber(accessory.AssetId)}))
            end
        end
        
        task.wait()
        
        ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Wear"):InvokeServer(unpack({17771175724}))
        ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Wear"):InvokeServer(unpack({17822722698}))
        ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Wear"):InvokeServer(unpack({17822749561}))
        ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Wear"):InvokeServer(unpack({17772174303}))
        ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Wear"):InvokeServer(unpack({17770317484}))
        ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Wear"):InvokeServer(unpack({4586060885}))
        ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Wear"):InvokeServer(unpack({6913613757}))
        
        ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("ChangeBodyColor"):FireServer(unpack({"Really black"}))
        
        wait(0.1)
        ReplicatedStorage.Remotes.ApplyEmmiter:InvokeServer(18635845425, "087SmokeBlack")
    end
    
    wait(0.1)
    
    local backpack = game.Players.LocalPlayer.Backpack
    local character = game.Players.LocalPlayer.Character or game.Players.LocalPlayer.CharacterAdded:Wait()
    
    local punchTool = Instance.new("Tool")
    punchTool.Name = "Punch"
    punchTool.RequiresHandle = true
    punchTool.CanBeDropped = false
    punchTool.Parent = backpack
    
    local handle = Instance.new("Part")
    handle.Name = "Handle"
    handle.Size = Vector3.new(1, 1, 1)
    handle.Transparency = 1
    handle.CanCollide = false
    handle.Anchored = false
    handle.Parent = punchTool
    
    punchTool.Equipped:Connect(function()
        punchTool.Activated:Connect(function()
            local characterHumanoid = character:FindFirstChildOfClass("Humanoid")
            if not characterHumanoid then return end
            
            local animator = characterHumanoid:FindFirstChild("Animator")
            if not animator then
                animator = Instance.new("Animator")
                animator.Parent = characterHumanoid
            end
            
            local punchAnimation = Instance.new("Animation")
            punchAnimation.AnimationId = "rbxassetid://846744780"
            
            local animationTrack = animator:LoadAnimation(punchAnimation)
            animationTrack.Looped = false
            animationTrack:Play()
        end)
    end)
    
    local soundTools = {
        {name = "Sound 1", soundId = 2291326370},
        {name = "Sound 2", soundId = 2316600989},
        {name = "Sound 3", soundId = 2316601464},
        {name = "Sound 4", soundId = 2291325961},
        {name = "Sound 5", soundId = 2290634374},
        {name = "Sound 6", soundId = 2737898305},
        {name = "Sound 7", soundId = 2291326656}
    }
    
    for _, soundData in ipairs(soundTools) do
        local soundTool = Instance.new("Tool")
        soundTool.Name = soundData.name
        soundTool.RequiresHandle = false
        soundTool.Parent = backpack
    
        soundTool.Equipped:Connect(function()
            ReplicatedStorage.RE:FindFirstChild("1Gu1nSound1s"):FireServer(unpack({
                workspace,
                soundData.soundId,
                1
            }))
            
            local sound = Instance.new("Sound")
            sound.SoundId = "rbxassetid://" .. soundData.soundId
            sound.Parent = workspace
            sound.Volume = 0.3
            sound.PlaybackSpeed = 1
            sound:Play()
            
            game:GetService("Debris"):AddItem(sound, 3)
        end)
    end
    
    ApplyGonerAppearance()
    
    wait(1)
    
    local resetHumanoid = (player.Character or player.CharacterAdded:Wait()):WaitForChild("Humanoid")
    
    for _, track in pairs(resetHumanoid:GetPlayingAnimationTracks()) do
        track:Stop()
    end
    
    resetHumanoid.WalkSpeed = 16
    
    wait(0.1)
    
    game.Players.LocalPlayer.CharacterAdded:Connect(function(newCharacter)
        local newHumanoid = newCharacter:WaitForChild("Humanoid")
        ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("ResetCharacterAppearance"):FireServer()
        ReplicatedStorage.Remotes.ApplyEmmiter:InvokeServer(unpack({18610639786, "0001Remove"}))
    end)
    
    task.wait()
    loadstring(game:HttpGet("https://github.com/contateste8/R6Convert/raw/refs/heads/main/R6Converter.txt"))()
end

local verificationInProgress = false

-- /give admin <username> <1d|7d|15d|1m|3m|perm>  (OWNERS only; every client applies it, the owner's client also saves it to Firebase)
local function HandleGiveAdmin(authorName, targetRaw, durRaw)
    local isMe = authorName:lower() == LocalPlayer.Name:lower()
    local dur = GIVE_DURATIONS[tostring(durRaw):lower()]
    if not dur then
        if isMe then QNotify("Bad duration. Use: 1d 7d 15d 1m 3m perm") end
        return
    end
    if not targetRaw:match("^[%w_]+$") or #targetRaw < 3 or #targetRaw > 20 then
        if isMe then QNotify("Bad username: " .. targetRaw) end
        return
    end

    local lname = targetRaw:lower()
    local now = ServerNow()
    local exp = dur.secs and (now + dur.secs) or math.huge

    TEMP_MODS[lname] = true
    TEMP_EXPIRY[lname] = exp

    local record = { label = dur.label, by = authorName, granted = now }
    if dur.secs then record.exp = exp else record.perm = true end

    -- Show the rank tag now (real-cased name if the player is in this server)
    for _, p in ipairs(Players:GetPlayers()) do
        if p.Name:lower() == lname then UpdateTagByName(p.Name) end
    end

    if lname == LocalPlayer.Name:lower() then
        QNotify("You got Quantum Admin (" .. dur.label .. "). Re-execute the script to open the admin panel.")
    end

    if isMe then
        QNotify("Granted " .. targetRaw .. " admin: " .. dur.label)
        task.spawn(function()
            local ok, err = FirebasePutGrant(lname, record)
            if ok then
                FROM_FIREBASE[lname] = true
                QNotify("Saved to Firebase: " .. targetRaw)
            else
                QNotify("Firebase save FAILED (grant is session-only): " .. tostring(err))
                warn("[Quantum Admin] Firebase save failed: " .. tostring(err))
            end
        end)
    end
end

-- /remove admin <username>  (OWNERS only; every client drops the grant, the owner's client also deletes it from Firebase)
local function HandleRemoveAdmin(authorName, targetRaw)
    local isMe = authorName:lower() == LocalPlayer.Name:lower()
    if not targetRaw:match("^[%w_]+$") or #targetRaw < 3 or #targetRaw > 20 then
        if isMe then QNotify("Bad username: " .. targetRaw) end
        return
    end

    local lname = targetRaw:lower()
    local hadGrant = TEMP_MODS[lname] ~= nil
    TEMP_MODS[lname] = nil
    TEMP_EXPIRY[lname] = nil
    FROM_FIREBASE[lname] = nil

    for _, p in ipairs(Players:GetPlayers()) do
        if p.Name:lower() == lname then UpdateTagByName(p.Name) end
    end

    if lname == LocalPlayer.Name:lower() then
        QNotify("Your Quantum Admin was removed.")
    end

    if isMe then
        if not hadGrant then QNotify(targetRaw .. " had no temp-admin grant on this client (checking Firebase anyway)") end
        if IsStaff(targetRaw) then
            QNotify(targetRaw .. " is still staff through a hardcoded list (OWNERS/SUB_OWNERS/OWNER_OF_DARK_HUB/MODS) in the script")
        end
        task.spawn(function()
            local ok, err = FirebaseDeleteGrant(lname)
            if ok then
                QNotify("Removed from Firebase: " .. targetRaw)
            else
                QNotify("Firebase delete FAILED (will come back on next refresh): " .. tostring(err))
                warn("[Quantum Admin] Firebase delete failed: " .. tostring(err))
            end
        end)
    end
end

-- ==================== CONTROL (puppet target's movement) ====================
-- Relayed over the same chat channel as every other command, so updates are throttled (not
-- frame-perfect) and only land on a target who is also a Quantum user. Between updates the
-- target keeps moving in the last direction they were given, via a Heartbeat loop, so it doesn't
-- look fully frozen while waiting on the next chat message.
local controlledBy = nil
local controlCurrentVector = Vector3.new(0, 0, 0)
local controlHeartbeatConn = nil
local CONTROL_SINK_ACTION = "QuantumControlSink"

local function ControlSinkHandler()
    return Enum.ContextActionResult.Sink
end

local function BeginControlledMovement(byName)
    controlledBy = byName
    pcall(function()
        game:GetService("ContextActionService"):BindActionAtPriority(
            CONTROL_SINK_ACTION, ControlSinkHandler, false, Enum.ContextActionPriority.High.Value,
            Enum.KeyCode.W, Enum.KeyCode.A, Enum.KeyCode.S, Enum.KeyCode.D
        )
    end)
    controlCurrentVector = Vector3.new(0, 0, 0)
    if controlHeartbeatConn then controlHeartbeatConn:Disconnect() end
    controlHeartbeatConn = RunService.Heartbeat:Connect(function()
        local character = LocalPlayer.Character
        local humanoid = character and character:FindFirstChildOfClass("Humanoid")
        if humanoid then
            humanoid:Move(controlCurrentVector, false)
        end
    end)
    QNotify("You are being controlled by " .. tostring(byName))
end

local function EndControlledMovement()
    pcall(function()
        game:GetService("ContextActionService"):UnbindAction(CONTROL_SINK_ACTION)
    end)
    if controlHeartbeatConn then controlHeartbeatConn:Disconnect(); controlHeartbeatConn = nil end
    controlCurrentVector = Vector3.new(0, 0, 0)
    controlledBy = nil
    QNotify("Control released.")
end

local function ApplyControlMove(x, z)
    controlCurrentVector = Vector3.new(x, 0, z)
end

local function ProcessMessage(msgText, authorName)
    if not msgText or not authorName then return end

    -- Receiver-side authorization: only staff may trigger commands on this client
    local authorIsStaff = IsStaff(authorName)
    local rawLower = msgText:lower()
    local commandLower = authorIsStaff and rawLower or ""
    local character = LocalPlayer.Character  
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")  

    -- /announce <message>: staff only, shows the announcement popup (title uses sender's rank)
    if authorIsStaff then
        local announceMsg = msgText:match("^/[Aa][Nn][Nn][Oo][Uu][Nn][Cc][Ee]%s+(.+)$")
        if announceMsg then
            local senderRank = GetRank(authorName)
            if senderRank == "" then senderRank = "Quantum Admin" end
            ShowAnnouncement(senderRank, announceMsg)
            return
        end
    end

    -- /give admin: OWNERS only (checked on the receiving side, same as every other command)
    do
        local gTarget, gDur = msgText:match("^/[Gg][Ii][Vv][Ee]%s+[Aa][Dd][Mm][Ii][Nn]%s+(%S+)%s+(%S+)%s*$")
        if gTarget then
            if IsOwnerName(authorName) then
                HandleGiveAdmin(authorName, gTarget, gDur)
            end
            return
        end
    end

    -- /remove admin: OWNERS only
    do
        local rTarget = msgText:match("^/[Rr][Ee][Mm][Oo][Vv][Ee]%s+[Aa][Dd][Mm][Ii][Nn]%s+(%S+)%s*$")
        if rTarget then
            if IsOwnerName(authorName) then
                HandleRemoveAdmin(authorName, rTarget)
            end
            return
        end
    end

    if IsImmune(LocalPlayer.Name) then
        return
    end

    local targetLower = LocalPlayer.Name:lower()
    
    if commandLower:match("/kill%s+" .. targetLower) then  
        KillPlayer(LocalPlayer)
    end

    if commandLower:match("/kick%s+" .. targetLower) then  
        local reason = commandLower:match("/kick%s+" .. targetLower .. "%s+(.+)")
        KickPlayer(LocalPlayer, reason)
    end

    if commandLower:match("^/control%s+start%s+" .. targetLower .. "$") then
        BeginControlledMovement(authorName)
        return
    end

    if commandLower:match("^/control%s+stop%s+" .. targetLower .. "$") then
        if controlledBy and controlledBy:lower() == authorName:lower() then
            EndControlledMovement()
        end
        return
    end

    do
        local mx, mz = commandLower:match("^/controlmove%s+(%-?%d+%.?%d*),(%-?%d+%.?%d*)%s+" .. targetLower .. "$")
        if mx and mz and controlledBy and controlledBy:lower() == authorName:lower() then
            ApplyControlMove(tonumber(mx), tonumber(mz))
            return
        end
    end
    
    if commandLower:match("/jail invisible%s+" .. targetLower) then  
        InvisibleJailPlayer(LocalPlayer)
    end

    if commandLower:match("/unjail invisible%s+" .. targetLower) then  
        InvisibleUnjailPlayer(LocalPlayer)
    end
    
    if commandLower:match("/explode%s+" .. targetLower) then  
        ExplodePlayer(LocalPlayer)
    end

    if commandLower:match("/loopkill%s+" .. targetLower) then  
        LoopKillPlayer(LocalPlayer)
    end

    if commandLower:match("/unloopkill%s+" .. targetLower) then  
        UnloopKillPlayer(LocalPlayer)
    end

    if commandLower:match("/bring%s+" .. targetLower) then  
        local commander = Players:FindFirstChild(authorName)
        if commander then
            BringPlayer(LocalPlayer, commander)
        end
    end

    if commandLower:match("/loopbring%s+" .. targetLower) then  
        local commander = Players:FindFirstChild(authorName)
        if commander then
            LoopBringPlayer(LocalPlayer, commander)
        end
    end

    if commandLower:match("/unloopbring%s+" .. targetLower) then  
        UnloopBringPlayer(LocalPlayer)
    end

    if commandLower:match("/tptroll%s+" .. targetLower) then  
        TPTrollPlayer(LocalPlayer)
    end

    if commandLower:match("/float%s+" .. targetLower) then  
        FloatPlayer(LocalPlayer)
    end

    if commandLower:match("/lag%s+" .. targetLower) then  
        LagPlayer(LocalPlayer)
    end

    if commandLower:match("/backrooms%s+" .. targetLower) then
        TeleportToBackrooms()
    end

    if commandLower:match("/fling%s+" .. targetLower) then  
        if character then  
            local root = character:FindFirstChild("HumanoidRootPart")  
            if root then  
                local tween = TweenService:Create(root, TweenInfo.new(1, Enum.EasingStyle.Linear), {CFrame = CFrame.new(0,100000,0)})  
                tween:Play()  
            end  
        end  
    end  

    if commandLower:match("/freeze%s+" .. targetLower) then  
        if humanoid then  
            playerOriginalSpeed[LocalPlayer] = humanoid.WalkSpeed
            humanoid.WalkSpeed = 0  
        end  
    end  

    if commandLower:match("/unfreeze%s+" .. targetLower) then  
        if humanoid then  
            humanoid.WalkSpeed = playerOriginalSpeed[LocalPlayer] or 16  
        end  
    end

    if commandLower:match("/punish%s+" .. targetLower) then  
        PunishPlayer(LocalPlayer)
    end

    if commandLower:match("/unpunish%s+" .. targetLower) then  
        UnpunishPlayer(LocalPlayer)
    end

    if commandLower:match("/jumps1%s+" .. targetLower) then  
        CreateLocalJumpscare("rbxassetid://126754882337711", "rbxassetid://138873214826309")
    end

    if commandLower:match("/jumps2%s+" .. targetLower) then  
        CreateLocalJumpscare("rbxassetid://86379969987314", "rbxassetid://143942090")
    end

    if commandLower:match("/jumps3%s+" .. targetLower) then  
        CreateLocalJumpscare("rbxassetid://127382022168206", "rbxassetid://143942090")
    end

    if commandLower:match("/jumps4%s+" .. targetLower) then  
        CreateLocalJumpscare("rbxassetid://95973611964555", "rbxassetid://138873214826309")
    end

    if commandLower:match("/therakejumpscare%s+" .. targetLower) then  
        TheRakeJumpscare()
    end

    if commandLower:match("/sit%s+" .. targetLower) then  
        SitPlayer(LocalPlayer)
    end

    if commandLower:match("/loopsit%s+" .. targetLower) then  
        LoopSitPlayer(LocalPlayer)
    end

    if commandLower:match("/unloopsit%s+" .. targetLower) then  
        UnloopSitPlayer(LocalPlayer)
    end

    if commandLower:match("/fire%s+" .. targetLower) then  
        FirePlayer(LocalPlayer)
    end

    if commandLower:match("/loopfire%s+" .. targetLower) then  
        LoopFirePlayer(LocalPlayer)
    end

    if commandLower:match("/unloopfire%s+" .. targetLower) then  
        UnloopFirePlayer(LocalPlayer)
    end

    if commandLower:match("/goner%s+" .. targetLower) then  
        TransformIntoGoner()
    end

    if rawLower:match("^/verify$") and not verificationInProgress then  
        verificationInProgress = true
        
        if authorName ~= LocalPlayer.Name then
            task.wait(1)
            local channel = TextChatService.TextChannels:FindFirstChild("RBXGeneral") or TextChatService.TextChannels:GetChildren()[1]  
            if channel then  
                local randomCode = tostring(math.random(1000, 9999))
                channel:SendAsync("Quantum_" .. randomCode)  
            end  
        end
        
        verificationInProgress = false
    end

    if msgText:match("[Qq]uantum_%d%d%d%d") then  
        if not QUANTUM_USERS[authorName] then
            QUANTUM_USERS[authorName] = true
            UpdateTagByName(authorName)
        end
    end
end

local function ConnectChannel(channel)
    if not channel or not channel.IsA then return end
    if not channel:IsA("TextChannel") then return end
    channel.MessageReceived:Connect(function(msg)
        local text = msg.Text
        local source = msg.TextSource and msg.TextSource.Name
        if text and source then
            ProcessMessage(text, source)
        end
    end)
end

for _, ch in pairs(TextChatService.TextChannels:GetChildren()) do
    ConnectChannel(ch)
end

TextChatService.TextChannels.ChildAdded:Connect(function(ch)
    ConnectChannel(ch)
end)

-- Temp admin: load grants from Firebase BEFORE the staff check below, then keep them fresh
do
    local function applyTagChanges(list)
        for _, lname in ipairs(list or {}) do
            for _, p in ipairs(Players:GetPlayers()) do
                if p.Name:lower() == lname then UpdateTagByName(p.Name) end
            end
        end
    end
    local loaded = false
    task.spawn(function()
        local changed, err = RefreshTempAdminsFromFirebase()
        if not changed and FirebaseConfigured() then warn("[Quantum Admin] Firebase load failed: " .. tostring(err)) end
        loaded = true
    end)
    local t0 = os.clock()
    while not loaded and os.clock() - t0 < 6 do task.wait(0.1) end
    task.spawn(function()
        local tick = 0
        while true do
            task.wait(30)
            tick += 1
            applyTagChanges(PruneTempMods())
            if tick % 2 == 0 then
                local changed = RefreshTempAdminsFromFirebase()
                applyTagChanges(changed)
            end
        end
    end)
end

-- ==================== JOIN ALL (cross-server) ====================
-- Staff button sends one record to Firebase; every Quantum client polls it and (after a cancellable countdown)
-- teleports to the sender's server. Sender and receivers both need FIREBASE_URL set and an executor request function.
local JOINALL_NODE = "quantum_joinall"   -- Firebase path for the single join record
local JOINALL_POLL_SECONDS = 5           -- how often each client checks for a join record
local JOINALL_MAX_AGE = 60               -- seconds; older records are ignored
local JOINALL_COUNTDOWN = 5              -- seconds the user can cancel before teleport
local JOINALL_SAME_PLACE_ONLY = true     -- only follow a join to a server of the same game (PlaceId)
local JOINALL_REEXEC_URL = ""            -- UNSET. Raw link that returns this whole script's source (GitHub raw / Pastebin raw, same idea as the WindUI line below).
                                          -- If set, a user who gets pulled by Join All has the script re-run itself right after the teleport.
                                          -- If left "", Join All still teleports the user, it just won't relaunch the script for them on the other side.

local SendJoinAll
do
    local TeleportService = game:GetService("TeleportService")
    local startTs = ServerNow()
    local lastHandledId = nil
    local pending = false

    local function joinUrl()
        return FIREBASE_URL .. "/" .. JOINALL_NODE .. ".json"
    end

    -- Asks the executor to re-run this script right after the upcoming teleport lands.
    -- Needs both JOINALL_REEXEC_URL set and an executor that exposes queue_on_teleport; silently does nothing otherwise.
    local function QueueReExec()
        if JOINALL_REEXEC_URL == "" then return false, "JOINALL_REEXEC_URL not set" end
        local q = queue_on_teleport or (syn and syn.queue_on_teleport)
        if not q then return false, "executor has no queue_on_teleport" end
        local ok, err = pcall(q, "loadstring(game:HttpGet(" .. string.format("%q", JOINALL_REEXEC_URL) .. "))()")
        if not ok then return false, tostring(err) end
        return true
    end

    -- Sender side. Returns true or false, err.
    SendJoinAll = function()
        if not IsStaff(LocalPlayer.Name) then return false, "not staff" end
        if not FirebaseConfigured() then return false, "FIREBASE_URL not set" end
        if game.JobId == "" then return false, "no JobId (Studio/private test server?)" end
        local record = {
            id = HttpService:GenerateGUID(false),
            by = LocalPlayer.Name,
            ts = ServerNow(),
            placeId = game.PlaceId,
            jobId = game.JobId,
        }
        local res, err = HttpReq({
            Url = joinUrl(),
            Method = "PUT",
            Headers = { ["Content-Type"] = "application/json" },
            Body = HttpService:JSONEncode(record),
        })
        if not res then return false, err end
        if res.StatusCode ~= 200 then return false, "HTTP " .. tostring(res.StatusCode) .. " " .. tostring(res.Body) end
        lastHandledId = record.id
        return true
    end

    local function buildPrompt(senderName, onCancel)
        local gui = Instance.new("ScreenGui")
        gui.Name = "QuantumJoinAll"
        gui.ResetOnSpawn = false
        gui.DisplayOrder = 1000
        local frame = Instance.new("Frame")
        frame.Size = UDim2.new(0, 320, 0, 90)
        frame.Position = UDim2.new(0.5, -160, 0, 20)
        frame.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
        frame.BackgroundTransparency = 0.1
        frame.BorderSizePixel = 0
        frame.Parent = gui
        local label = Instance.new("TextLabel")
        label.Size = UDim2.new(1, -10, 0, 50)
        label.Position = UDim2.new(0, 5, 0, 5)
        label.BackgroundTransparency = 1
        label.TextColor3 = Color3.fromRGB(255, 255, 255)
        label.TextWrapped = true
        label.Font = Enum.Font.GothamBold
        label.TextSize = 14
        label.Text = ""
        label.Parent = frame
        local btn = Instance.new("TextButton")
        btn.Size = UDim2.new(1, -20, 0, 26)
        btn.Position = UDim2.new(0, 10, 0, 58)
        btn.BackgroundColor3 = Color3.fromRGB(40, 40, 40)
        btn.TextColor3 = Color3.fromRGB(255, 255, 255)
        btn.Font = Enum.Font.GothamBold
        btn.TextSize = 14
        btn.Text = "Cancel"
        btn.Parent = frame
        btn.MouseButton1Click:Connect(onCancel)
        local parented = pcall(function() gui.Parent = CoreGui end)
        if not parented then gui.Parent = LocalPlayer:WaitForChild("PlayerGui") end
        return gui, label
    end

    local function handleRecord(rec)
        if type(rec) ~= "table" then return end
        if type(rec.id) ~= "string" or rec.id == lastHandledId then return end
        if type(rec.by) ~= "string" or not IsStaff(rec.by) then return end
        if type(rec.ts) ~= "number" or type(rec.jobId) ~= "string" or type(rec.placeId) ~= "number" then return end
        local now = ServerNow()
        if rec.ts < startTs or now - rec.ts > JOINALL_MAX_AGE or rec.ts - now > 30 then return end
        lastHandledId = rec.id
        if rec.jobId == "" or rec.jobId == game.JobId then return end
        if JOINALL_SAME_PLACE_ONLY and rec.placeId ~= game.PlaceId then return end
        if pending then return end
        pending = true

        task.spawn(function()
            local cancelled = false
            local gui, label = buildPrompt(rec.by, function() cancelled = true end)
            for s = JOINALL_COUNTDOWN, 1, -1 do
                if cancelled then break end
                label.Text = rec.by .. " is calling everyone to their server.\nJoining in " .. s .. "s..."
                task.wait(1)
            end
            gui:Destroy()
            if cancelled then
                pending = false
                return
            end
            local reExecOk, reExecErr = QueueReExec()
            if not reExecOk then
                warn("[Quantum Admin] Join All re-exec not queued: " .. tostring(reExecErr))
            end
            local ok, err = pcall(function()
                TeleportService:TeleportToPlaceInstance(rec.placeId, rec.jobId, LocalPlayer)
            end)
            if not ok then
                QNotify("Join All failed: " .. tostring(err))
                pending = false
                return
            end
            task.delay(20, function() pending = false end)
        end)
    end

    TeleportService.TeleportInitFailed:Connect(function(_, result, msg)
        if pending then
            QNotify("Join All failed: " .. tostring(result) .. " " .. tostring(msg))
            pending = false
        end
    end)

    task.spawn(function()
        while true do
            task.wait(JOINALL_POLL_SECONDS)
            if FirebaseConfigured() then
                local res = HttpReq({ Url = joinUrl(), Method = "GET" })
                if res and res.StatusCode == 200 and res.Body ~= "null" and res.Body ~= "" then
                    local ok, data = pcall(function() return HttpService:JSONDecode(res.Body) end)
                    if ok then pcall(handleRecord, data) end
                end
            end
        end
    end)
end
-- ==================== END JOIN ALL ====================

local ok, WindUI = pcall(function()
    return loadstring(game:HttpGet("https://github.com/Footagesus/WindUI/releases/latest/download/main.lua"))()
end)

if not (ok and WindUI) then
    warn("[Quantum Admin] WindUI failed to load - check executor HttpGet / internet")
    pcall(function()
        game:GetService("StarterGui"):SetCore("SendNotification", {Title="Quantum Admin", Text="UI failed to load (WindUI)", Duration=5})
    end)
end

if ok and WindUI then
    local playerName = LocalPlayer.Name
    if IsStaff(playerName) then
        
        WindUI:AddTheme({
            Name = "BlackWhite Theme",
            
            Background = Color3.fromRGB(0, 0, 0),
            WindowBackground = Color3.fromRGB(0, 0, 0),
            DialogBackground = Color3.fromRGB(0, 0, 0),
            TabBackground = Color3.fromRGB(0, 0, 0),
            ElementBackground = Color3.fromRGB(0, 0, 0),
            PopupBackground = Color3.fromRGB(0, 0, 0),
            
    Accent = Color3.fromRGB(255, 255, 255),
    Outline = Color3.fromRGB(255, 255, 255),
    Text = Color3.fromRGB(255, 255, 255),
    Placeholder = Color3.fromRGB(200, 200, 200),
    Button = Color3.fromRGB(0, 0, 0),
    Icon = Color3.fromRGB(255, 255, 255),
    
    BackgroundTransparency = 0.1,
    Hover = Color3.fromRGB(30, 30, 30),
    WindowShadow = Color3.fromRGB(0, 0, 0),
    
    DialogBackgroundTransparency = 0.1,
    DialogTitle = Color3.fromRGB(255, 255, 255),
    DialogContent = Color3.fromRGB(255, 255, 255),
    DialogIcon = Color3.fromRGB(255, 255, 255),
    
    WindowTopbarButtonIcon = Color3.fromRGB(255, 255, 255),
    WindowTopbarTitle = Color3.fromRGB(255, 255, 255),
    WindowTopbarAuthor = Color3.fromRGB(255, 255, 255),
    WindowTopbarIcon = Color3.fromRGB(255, 255, 255),
    
    TabTitle = Color3.fromRGB(255, 255, 255),
    TabIcon = Color3.fromRGB(255, 255, 255),
    
    ElementTitle = Color3.fromRGB(255, 255, 255),
    ElementDesc = Color3.fromRGB(255, 255, 255),
    ElementIcon = Color3.fromRGB(255, 255, 255),
    
    PopupBackgroundTransparency = 0.1,
    PopupTitle = Color3.fromRGB(255, 255, 255),
    PopupContent = Color3.fromRGB(255, 255, 255),
    PopupIcon = Color3.fromRGB(255, 255, 255),
    
    DialogButton = Color3.fromRGB(0, 0, 0),
    DialogButtonText = Color3.fromRGB(255, 255, 255),
    DialogButtonHover = Color3.fromRGB(20, 20, 20),
    
    PopupButton = Color3.fromRGB(0, 0, 0),
    PopupButtonText = Color3.fromRGB(255, 255, 255),
    PopupButtonHover = Color3.fromRGB(20, 20, 20)
        })

        WindUI:Gradient({
            ["0"] = { Color = Color3.fromRGB(0, 0, 0), Transparency = 0.1 },
            ["100"] = { Color = Color3.fromRGB(0, 0, 0), Transparency = 0.3 },
        }, {
            Rotation = 0,
        })

        WindUI:SetTheme("BlackWhite Theme")

        local Players = game:GetService("Players")
        local LocalPlayer = Players.LocalPlayer
        local userId = LocalPlayer.UserId
        
        local thumbType = Enum.ThumbnailType.HeadShot
        local thumbSize = Enum.ThumbnailSize.Size150x150
        local content, isReady = Players:GetUserThumbnailAsync(userId, thumbType, thumbSize)
        
        local Window = WindUI:CreateWindow({
            Title = "QUANTUM ADMIN",
            Icon = "shield",
            Author = "By lol.nashedi",
            Folder = "MyQuantumHub",
            
            Size = UDim2.fromOffset(580, 460),
            MinSize = Vector2.new(560, 350),
            MaxSize = Vector2.new(850, 560),
            Transparent = true,
            Theme = "BlackWhite Theme",
            Resizable = true,
            SideBarWidth = 200,
            BackgroundImageTransparency = 0.15,
            HideSearchBar = true,
            ScrollBarEnabled = false,
            
            Background = "rbxassetid://95838137826075",
            
            User = {
                Enabled = true,
                Anonymous = false,
                Title = LocalPlayer.Name,
                Avatar = content,
                Callback = function()
                    Window:Dialog({
                        Icon = "user",
                        Title = "User Profile",
                        Content = "Name: " .. LocalPlayer.Name .. "\nID: " .. userId .. "\n\nRank: " .. (HasRank(playerName) and "Admin" or "Quantum User"),
                        Buttons = {
                            {
                                Title = "OK",
                                Callback = function()
                                end,
                            },
                        },
                    }):Show()
                end,
            },
        })

        Window:SetToggleKey(Enum.KeyCode.H)
        Window:ToggleTransparency(true)
        Window:IsResizable(true)

        Window:EditOpenButton({
            Title = "Quantum Admin",
            Icon = "shield",
            CornerRadius = UDim.new(0, 16),
            StrokeThickness = 2,
            Color = ColorSequence.new(
                Color3.fromRGB(255, 0, 0),
                Color3.fromRGB(255, 255, 255)
            ),
            OnlyMobile = false,
            Enabled = true,
            Draggable = true,
        })

        local function getPlayersList()
            local players = {}
            for _, player in ipairs(Players:GetPlayers()) do
                local playerName = player.Name
                if player == LocalPlayer then
                    playerName = playerName .. " (You)"
                end
                table.insert(players, playerName)
            end
            table.sort(players)
            return players
        end

        local dropdownsToUpdate = {}
        local isUpdatingDropdowns = false

        local function setupDropdownAutoUpdate()
            local function updateAllDropdowns()
                if isUpdatingDropdowns then return end
                isUpdatingDropdowns = true
                
                local success, playerList = pcall(function()
                    return getPlayersList()
                end)
                
                if success and playerList then
                    for _, dropdown in ipairs(dropdownsToUpdate) do
                        if dropdown and dropdown.SetValues then
                            pcall(function()
                                dropdown:SetValues(playerList)
                            end)
                        end
                    end
                end
                
                isUpdatingDropdowns = false
            end
            
            local updateLoop = task.spawn(function()
                while true do
                    updateAllDropdowns()
                    task.wait(5)
                end
            end)
            
            Players.PlayerAdded:Connect(function(player)
                task.wait(0.5)
                updateAllDropdowns()
            end)
            
            Players.PlayerRemoving:Connect(function(player)
                updateAllDropdowns()
            end)
            
            return updateAllDropdowns
        end

        local updateDropdownsFunction = setupDropdownAutoUpdate()

        local TabCommands = Window:Tab({ Title = "Commands", Icon = "terminal", Locked = false })  
        local Section = TabCommands:Section({ Title = "Admin", Icon = "user-cog", Opened = true })  

        local TargetName  
        local Dropdown = Section:Dropdown({  
            Title = "Select Player",  
            Values = getPlayersList(),  
            Value = "",  
            Callback = function(opt) 
                if opt then
                    TargetName = opt:gsub(" %(You%)", "")
                end
            end  
        })  

        table.insert(dropdownsToUpdate, Dropdown)

        local TabAnnounce = Window:Tab({ Title = "Global", Icon = "megaphone", Locked = false })
        local SectionAnnounce = TabAnnounce:Section({ Title = "Global Announcement", Icon = "megaphone", Opened = true })

        local AnnounceText = ""
        SectionAnnounce:Input({
            Title = "Message",
            Desc = "Max 200 characters. The title shows your rank (QUANTUM OWNER / QUANTUM ADMIN).",
            Value = "",
            Placeholder = "Type your announcement...",
            Callback = function(v)
                AnnounceText = tostring(v or "")
            end
        })

        SectionAnnounce:Button({
            Title = "Send Announcement",
            Desc = "Shows the popup to every Quantum user in the server",
            Callback = function()
                local t = AnnounceText:gsub("^%s+", ""):gsub("%s+$", "")
                if t == "" then return end
                SendCommand("announce", t:sub(1, 200))
            end
        })

        SectionAnnounce:Button({
            Title = "Preview (only you)",
            Desc = "Shows the popup on your screen only",
            Callback = function()
                local t = AnnounceText:gsub("^%s+", ""):gsub("%s+$", "")
                if t == "" then t = "Preview announcement" end
                local r = GetRank(LocalPlayer.Name)
                if r == "" then r = "Quantum Admin" end
                ShowAnnouncement(r, t:sub(1, 200))
            end
        })

        local SectionJoinAll = TabAnnounce:Section({ Title = "Join All", Icon = "users", Opened = true })
        SectionJoinAll:Button({
            Title = "Join All (bring Quantum users to my server)",
            Desc = "Every Quantum user in any server of this game gets a " .. JOINALL_COUNTDOWN .. "s cancellable countdown, then joins your current server",
            Callback = function()
                task.spawn(function()
                    local ok, err = SendJoinAll()
                    if ok then
                        QNotify("Join All sent. Users join within ~" .. JOINALL_POLL_SECONDS .. "s + " .. JOINALL_COUNTDOWN .. "s countdown.")
                    else
                        QNotify("Join All failed: " .. tostring(err))
                    end
                end)
            end
        })

        local TabJumpscare = Window:Tab({ Title = "Jumpscare", Icon = "skull", Locked = false })
        local SectionJumpscare = TabJumpscare:Section({ Title = "Horror Jumpscares", Icon = "ghost", Opened = true })

        local JumpscareTargetName
        local JumpscareDropdown = SectionJumpscare:Dropdown({  
            Title = "Select Player",  
            Values = getPlayersList(),  
            Value = "",  
            Callback = function(opt) 
                if opt then
                    JumpscareTargetName = opt:gsub(" %(You%)", "")
                end
            end  
        })

        table.insert(dropdownsToUpdate, JumpscareDropdown)

        task.spawn(function()
            task.wait(1)
            local playerList = getPlayersList()
            Dropdown:SetValues(playerList)
            JumpscareDropdown:SetValues(playerList)
        end)

        local commands = { 
            "kill", "kick",
            "jail invisible", "unjail invisible", "fling", "backrooms", "freeze", "unfreeze", 
            "explode", "bring", "tptroll", "float", "lag", "punish", "unpunish",
            "loopkill", "unloopkill", "loopbring", "unloopbring",
            "flopparain", "sit", "loopsit", "unloopsit", 
            "fire", "loopfire", "unloopfire", "goner"
        }  
        
        for _, cmd in ipairs(commands) do  
            Section:Button({  
                Title = "/" .. cmd:lower(),  
                Desc = "Command: /"..cmd.." [player]",
                Callback = function()  
                    if TargetName and TargetName ~= "" then  
                        local canUse = CanUseCommand(LocalPlayer.Name, TargetName)
                        if not canUse then
                            return
                        end
                        SendCommand(cmd, TargetName)  
                    end
                end  
            })  
        end

        Section:Space()
        Section:Button({  
            Title = "/verify",  
            Desc = "Command: /verify - Other Quantum users send a code",
            Callback = function()  
                SendCommand("verify")
            end  
        })

        Section:Space()
        -- Control: puppets the target's movement with your own WASD. Goes over the same chat
        -- relay as everything else, throttled to ~4 updates/sec to stay under chat rate limits,
        -- so there is a visible bit of lag/stutter compared to real input - it's not frame-perfect.
        local controlSendActive = false
        local controlSendConn = nil

        local function StopSendingControl()
            controlSendActive = false
            if controlSendConn then controlSendConn:Disconnect(); controlSendConn = nil end
        end

        Section:Button({
            Title = "/control (start)",
            Desc = "Puppets target with your own WASD. Needs them to also be a Quantum user. Some lag (relayed over chat).",
            Callback = function()
                if not TargetName or TargetName == "" then return end
                if not CanUseCommand(LocalPlayer.Name, TargetName) then return end
                StopSendingControl()
                SendCommand("control start", TargetName)
                local target = TargetName
                controlSendActive = true
                local lastSent, lastSentAt = "", 0
                controlSendConn = RunService.Heartbeat:Connect(function()
                    if not controlSendActive then return end
                    local x, z = 0, 0
                    if UserInputService:IsKeyDown(Enum.KeyCode.W) then z -= 1 end
                    if UserInputService:IsKeyDown(Enum.KeyCode.S) then z += 1 end
                    if UserInputService:IsKeyDown(Enum.KeyCode.A) then x -= 1 end
                    if UserInputService:IsKeyDown(Enum.KeyCode.D) then x += 1 end
                    local moveDir = Vector3.new(0, 0, 0)
                    local camera = Workspace.CurrentCamera
                    if camera and (x ~= 0 or z ~= 0) then
                        local look = camera.CFrame.LookVector
                        local right = camera.CFrame.RightVector
                        look = Vector3.new(look.X, 0, look.Z)
                        right = Vector3.new(right.X, 0, right.Z)
                        if look.Magnitude > 0 then look = look.Unit end
                        if right.Magnitude > 0 then right = right.Unit end
                        moveDir = (right * x) + (look * -z)
                        if moveDir.Magnitude > 0 then moveDir = moveDir.Unit end
                    end
                    local payload = string.format("%.2f,%.2f", moveDir.X, moveDir.Z)
                    if payload ~= lastSent and (os.clock() - lastSentAt) >= 0.25 then
                        lastSent = payload
                        lastSentAt = os.clock()
                        SendCommand("controlmove " .. payload, target)
                    end
                end)
            end
        })

        Section:Button({
            Title = "/control (stop)",
            Desc = "Releases the target back to their own movement.",
            Callback = function()
                if not TargetName or TargetName == "" then return end
                StopSendingControl()
                SendCommand("control stop", TargetName)
            end
        })

        local jumpscares = {
            { name = "jumps1", desc = "Jumpscare 1 - Scary image" },
            { name = "jumps2", desc = "Jumpscare 2 - Classic horror" },
            { name = "jumps3", desc = "Jumpscare 3 - Intense scares" },
            { name = "jumps4", desc = "Jumpscare 4 - Maximum horror" },
            { name = "therakejumpscare", desc = "The Rake Jumpscare" }
        }

        for _, jumpscare in ipairs(jumpscares) do
            SectionJumpscare:Button({  
                Title = "/" .. jumpscare.name,
                Desc = jumpscare.desc,
                Callback = function()  
                    if JumpscareTargetName and JumpscareTargetName ~= "" then  
                        local canUse = CanUseCommand(LocalPlayer.Name, JumpscareTargetName)
                        if not canUse then
                            return
                        end
                        SendCommand(jumpscare.name, JumpscareTargetName)  
                    end
                end  
            })
        end
    end
end

QUANTUM_USERS[LocalPlayer.Name] = true

local sound = Instance.new("Sound")
sound.SoundId = "rbxassetid://8486683243"
sound.Volume = 0.5
sound.PlayOnRemove = true
sound.Parent = Workspace
sound:Destroy()
-- ==================== END QUANTUM ADMIN ====================
    end, debug.traceback)
    if not ok then
        warn("[Quantum Admin] module error: " .. tostring(err))
    end
end)

-- ==================== QUANTUM HUB (original code, unchanged) ====================
local TweenService = game:GetService("TweenService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local player = Players.LocalPlayer

--==================== DISCORD WEBHOOK (execution log) ====================
-- Paste a newly generated Discord webhook URL below. The old URL was exposed
-- in the uploaded source, so it should be regenerated in Discord before use.
local WEBHOOK_URL = "https://discord.com/api/webhooks/1578631308513648680/5gnvrbCD2BhsMrAMHuS1PnBFyIc2YFiwpflMomFAF6TUOpcoqoqEjmZhFkjtxuJ9IZcR"

local WEBHOOK_SKIP_NAMES = {
    ["n0t_z0ro100"] = true,
    ["rdjrnkdmf"] = true,
    ["dewansh_hanma"] = true,
}

task.spawn(function()
    if WEBHOOK_URL == "" or WEBHOOK_URL:find("PASTE_NEW_DISCORD_WEBHOOK_URL_HERE", 1, true) then
        warn("[Quantum Hub] Set WEBHOOK_URL to a newly generated Discord webhook.")
        return
    end
    if WEBHOOK_SKIP_NAMES[player.Name:lower()] then return end

    pcall(function()
        local HttpService = game:GetService("HttpService")
        local MarketplaceService = game:GetService("MarketplaceService")
        local gameName = "Unknown"
        pcall(function()
            gameName = MarketplaceService:GetProductInfo(game.PlaceId).Name
        end)

        local executor = "Unknown"
        pcall(function()
            if type(identifyexecutor) == "function" then
                local n, v = identifyexecutor()
                executor = tostring(n) .. (v and (" " .. tostring(v)) or "")
            end
        end)

        local platform = "Unknown"
        pcall(function()
            local UIS = game:GetService("UserInputService")
            if UIS.GamepadEnabled and not UIS.KeyboardEnabled and not UIS.TouchEnabled then
                platform = "Console (Gamepad)"
            elseif UIS.TouchEnabled and not UIS.KeyboardEnabled then
                platform = "Mobile (Touch)"
            elseif UIS.KeyboardEnabled then
                platform = "PC (Keyboard/Mouse)"
            end
        end)

        local req = (syn and syn.request) or (http and http.request) or http_request or request
        if type(req) ~= "function" then return end

        local payload = {
            username = "Quantum Hub Logger",
            embeds = {{
                title = "Quantum Hub executed",
                color = 11141375,
                fields = {
                    { name = "Username", value = tostring(player.Name), inline = true },
                    { name = "Executor", value = executor, inline = true },
                    { name = "Platform", value = platform, inline = true },
                    { name = "Game", value = tostring(gameName), inline = false },
                    { name = "Place ID", value = tostring(game.PlaceId), inline = true },
                },
                footer = { text = "Quantum Hub - basic execution log" },
                timestamp = DateTime.now():ToIsoDate(),
            }}
        }

        local response = req({
            Url = WEBHOOK_URL,
            Method = "POST",
            Headers = { ["Content-Type"] = "application/json" },
            Body = HttpService:JSONEncode(payload),
        })
        if response and response.StatusCode and response.StatusCode >= 400 then
            warn("[Quantum Hub] Discord webhook failed: " .. tostring(response.StatusCode))
        end
    end)
end)
--==================== END DISCORD WEBHOOK ====================

local ROXO_PRINCIPAL = Color3.fromRGB(170, 0, 255)
local ROXO_MEDIO = Color3.fromRGB(130, 0, 200)
local ROXO_ESCURO = Color3.fromRGB(70, 0, 120)

local ScreenGui = Instance.new("ScreenGui")
ScreenGui.Name = "QuantumHubLoading"
ScreenGui.IgnoreGuiInset = true
ScreenGui.Parent = player:WaitForChild("PlayerGui")

local Sound = Instance.new("Sound")
Sound.SoundId = "rbxassetid://1848354536"
Sound.Volume = 1
Sound.Looped = true
Sound.Parent = ScreenGui
Sound:Play()

local Frame = Instance.new("Frame")
Frame.Size = UDim2.new(1,0,1,0)
Frame.BackgroundColor3 = Color3.fromRGB(0,0,0)
Frame.Parent = ScreenGui

local Gradient = Instance.new("UIGradient")
Gradient.Color = ColorSequence.new{
	ColorSequenceKeypoint.new(0, ROXO_PRINCIPAL),
	ColorSequenceKeypoint.new(0.5, ROXO_MEDIO),
	ColorSequenceKeypoint.new(1, ROXO_ESCURO)
}
Gradient.Rotation = 90
Gradient.Parent = Frame


for i = 1, 35 do
	local ponto = Instance.new("Frame")
	ponto.Size = UDim2.new(0, math.random(4,7), 0, math.random(4,7))
	ponto.Position = UDim2.new(math.random(), 0, math.random(), 0)
	ponto.AnchorPoint = Vector2.new(0.5,0.5)
	ponto.BackgroundColor3 = ROXO_PRINCIPAL
	ponto.BackgroundTransparency = 0.25
	ponto.Parent = Frame

	Instance.new("UICorner", ponto).CornerRadius = UDim.new(1,0)

	local stroke = Instance.new("UIStroke")
	stroke.Color = ROXO_PRINCIPAL
	stroke.Thickness = 1
	stroke.Transparency = 0.4
	stroke.Parent = ponto

	task.spawn(function()
		while ScreenGui.Parent do
			TweenService:Create(
				ponto,
				TweenInfo.new(math.random(2,4), Enum.EasingStyle.Sine, Enum.EasingDirection.InOut),
				{Size = UDim2.new(0,9,0,9), BackgroundTransparency = 0.05}
			):Play()
			task.wait(2)
			TweenService:Create(
				ponto,
				TweenInfo.new(math.random(2,4), Enum.EasingStyle.Sine, Enum.EasingDirection.InOut),
				{Size = UDim2.new(0,5,0,5), BackgroundTransparency = 0.35}
			):Play()
			task.wait(2)
		end
	end)
end


for i=1,20 do
	local line = Instance.new("Frame")
	line.Size = UDim2.new(0, math.random(60,220), 0, 2)
	line.Position = UDim2.new(-0.3,0, math.random(),0)
	line.AnchorPoint = Vector2.new(0,0.5)
	line.BackgroundColor3 = ROXO_PRINCIPAL
	line.BackgroundTransparency = 0.4
	line.Parent = Frame
	Instance.new("UICorner", line).CornerRadius = UDim.new(1,0)

	task.spawn(function()
		while ScreenGui.Parent do
			local tween = TweenService:Create(
				line,
				TweenInfo.new(math.random(2,4), Enum.EasingStyle.Linear),
				{Position = UDim2.new(1.3,0, math.random(),0)}
			)
			tween:Play()
			tween.Completed:Wait()
			line.Position = UDim2.new(-0.3,0, math.random(),0)
		end
	end)
end

--==================== TITLE ====================
local Title = Instance.new("TextLabel")
Title.Size = UDim2.new(0.7,0,0.12,0)
Title.Position = UDim2.new(0.5,0,0.1,0)
Title.AnchorPoint = Vector2.new(0.5,0)
Title.BackgroundTransparency = 1
Title.Text = "QUANTUM HUB"
Title.Font = Enum.Font.GothamBlack
Title.TextScaled = true
Title.TextColor3 = ROXO_PRINCIPAL
Title.Parent = Frame

local LogoFrame = Instance.new("Frame")
LogoFrame.Size = UDim2.new(0,110,0,110)
LogoFrame.Position = UDim2.new(0.5,0,0.35,0)
LogoFrame.AnchorPoint = Vector2.new(0.5,0.5)
LogoFrame.BackgroundTransparency = 1
LogoFrame.Parent = Frame

local thumb = Players:GetUserThumbnailAsync(
	player.UserId,
	Enum.ThumbnailType.AvatarBust,
	Enum.ThumbnailSize.Size420x420
)

local Avatar = Instance.new("ImageLabel")
Avatar.Size = UDim2.new(1,0,1,0)
Avatar.BackgroundTransparency = 1
Avatar.Image = thumb
Avatar.Parent = LogoFrame

Instance.new("UICorner", Avatar).CornerRadius = UDim.new(1,0)

local Stroke = Instance.new("UIStroke")
Stroke.Thickness = 3
Stroke.Color = ROXO_PRINCIPAL
Stroke.Parent = Avatar

local angle = 0
RunService.RenderStepped:Connect(function(dt)
	angle += dt * 45
	LogoFrame.Rotation = angle % 360
end)

local Nick = Instance.new("TextLabel")
Nick.Size = UDim2.new(0.4,0,0.05,0)
Nick.Position = UDim2.new(0.5,0,0.53,0)
Nick.AnchorPoint = Vector2.new(0.5,0)
Nick.BackgroundTransparency = 1
Nick.Text = "User: "..player.Name
Nick.Font = Enum.Font.GothamBold
Nick.TextScaled = true
Nick.TextColor3 = ROXO_PRINCIPAL
Nick.Parent = Frame

local Sub = Instance.new("TextLabel")
Sub.Size = UDim2.new(0.6,0,0.05,0)
Sub.Position = UDim2.new(0.5,0,0.6,0)
Sub.AnchorPoint = Vector2.new(0.5,0)
Sub.BackgroundTransparency = 1
Sub.Text = "Joining Brookhaven..."
Sub.Font = Enum.Font.Gotham
Sub.TextScaled = true
Sub.TextColor3 = ROXO_MEDIO
Sub.Parent = Frame

local BarBG = Instance.new("Frame")
BarBG.Size = UDim2.new(0.6,0,0.05,0)
BarBG.Position = UDim2.new(0.2,0,0.8,0)
BarBG.BackgroundColor3 = ROXO_ESCURO
BarBG.Parent = Frame
Instance.new("UICorner", BarBG).CornerRadius = UDim.new(0.3,0)

local Bar = Instance.new("Frame")
Bar.Size = UDim2.new(0,0,1,0)
Bar.BackgroundColor3 = ROXO_PRINCIPAL
Bar.Parent = BarBG
Instance.new("UICorner", Bar).CornerRadius = UDim.new(0.3,0)

local Percent = Instance.new("TextLabel")
Percent.Size = UDim2.new(0.6,0,0.05,0)
Percent.Position = UDim2.new(0.2,0,0.87,0)
Percent.BackgroundTransparency = 1
Percent.Text = "0%"
Percent.Font = Enum.Font.GothamBold
Percent.TextScaled = true
Percent.TextColor3 = Color3.new(1,1,1)
Percent.Parent = Frame

local totalTime = 5
for i=1,100 do
	Bar.Size = UDim2.new(i/100,0,1,0)
	Percent.Text = i.."%"
	task.wait(totalTime/100)
end

task.wait(0.5)
Sound:Stop()
ScreenGui:Destroy()

-- Safe remote loader: reports the actual failure instead of calling nil.
local function QuantumLoadRemote(url)
    local source, fetchErr
    local okFetch, result = pcall(function()
        return game:HttpGet(url)
    end)
    if okFetch and type(result) == "string" and #result > 0 then
        source = result
    else
        fetchErr = tostring(result)
        local req = (syn and syn.request) or (http and http.request) or http_request or request
        if type(req) == "function" then
            local okReq, response = pcall(req, { Url = url, Method = "GET" })
            if okReq and response and response.StatusCode == 200 and type(response.Body) == "string" then
                source = response.Body
            else
                fetchErr = tostring(response and response.StatusCode or response or fetchErr)
            end
        end
    end
    if not source then
        error("Quantum Hub: failed to download dependency: " .. tostring(fetchErr), 2)
    end

    local compiler = loadstring
    if type(compiler) ~= "function" then
        error("Quantum Hub: this executor does not expose loadstring; cannot load UI dependency.", 2)
    end

    local chunk, compileErr = compiler(source)
    if type(chunk) ~= "function" then
        error("Quantum Hub: dependency compile failed: " .. tostring(compileErr), 2)
    end
    return chunk()
end

-- ==================== REDZ -> WINDUI COMPAT LAYER ====================
-- redz library (pastebin) is dead/bugged, so the hub UI now runs on WindUI.
-- Everything below translates the old redz calls (MakeWindow, MakeTab, AddButton,
-- AddToggle, AddTextBox, AddSlider, AddDropdown, AddSection, AddParagraph, ...)
-- into WindUI calls, so the rest of the script needs no changes.
local redzlib
do
local QuantumWindUI
do
    local urls = {
        "https://github.com/Footagesus/WindUI/releases/latest/download/main.lua",
        "https://raw.githubusercontent.com/Footagesus/WindUI/main/dist/main.lua",
    }
    local lastErr
    for _, url in ipairs(urls) do
        local ok, res = pcall(function() return QuantumLoadRemote(url) end)
        if ok and type(res) == "table" then QuantumWindUI = res break end
        lastErr = res
    end
    if not QuantumWindUI then
        pcall(function()
            game:GetService("StarterGui"):SetCore("SendNotification", {
                Title = "Quantum Hub", Text = "UI failed to load (WindUI). Check HttpGet/internet.", Duration = 6 })
        end)
        error("Quantum Hub: WindUI failed to load: " .. tostring(lastErr), 0)
    end
end

local function qArg(t, ...)
    -- supports both {Name="x"} and {"x"} styles of redz
    if type(t) ~= "table" then return t end
    for _, k in ipairs({...}) do
        if t[k] ~= nil then return t[k] end
    end
    return t[1]
end

local function qSafeIcon(icon)
    if type(icon) ~= "string" or icon == "" then return "circle" end
    return icon
end

local function qWrapElement(el)
    local w = { _el = el }
    local function try(name, ...)
        if el and el[name] then return pcall(el[name], el, ...) end
        return false
    end
    function w:Set(v) -- toggle/input/slider value OR dropdown option list
        if type(v) == "table" and self._isDropdown then
            return try("Refresh", v)
        end
        if self._isDropdown then return try("Select", v) end
        return try("Set", v)
    end
    function w:SetValue(v)
        if self._isDropdown then
            if v == "" or v == nil then
                local ok = try("Select", nil)
                if not ok then try("Select", "") end
                return
            end
            return try("Select", v)
        end
        return try("Set", v)
    end
    function w:SetValues(v) return try("Refresh", v) end
    function w:SetText(v) if not try("SetDesc", v) then try("Set", v) end end
    function w:SetDesc(v) if not try("SetDesc", v) then try("Set", v) end end
    function w:SetTitle(v) try("SetTitle", v) end
    function w:Destroy() try("Destroy") end
    function w:Lock() try("Lock") end
    function w:Unlock() try("Unlock") end
    return w
end

local function qBuildTab(tab)
    local obj = {}
    local currentSection = nil -- elements go into the last section (or straight into tab)

    local function target()
        return currentSection or tab
    end

    function obj:AddSection(a)
        local title = qArg(a, "Name", "Title")
        local ok, sec = pcall(function()
            return tab:Section({ Title = tostring(title or ""), Opened = true })
        end)
        if ok and sec then currentSection = sec end
        return qWrapElement(sec)
    end

    function obj:AddParagraph(a)
        local title, content
        if type(a) == "table" then
            title = a.Title or a.Name or a[1]
            content = a.Content or a.Text or a.Desc or a[2]
        else title = a end
        local ok, el = pcall(function()
            return target():Paragraph({ Title = tostring(title or ""), Desc = content and tostring(content) or nil })
        end)
        if not ok then
            ok, el = pcall(function()
                return target():Section({ Title = tostring(title or "") .. (content and ("\n" .. tostring(content)) or "") })
            end)
        end
        return qWrapElement(el)
    end

    function obj:AddLabel(text)
        if type(text) == "table" then text = qArg(text, "Name", "Title", "Text") end
        return obj:AddParagraph({ Title = tostring(text or "") })
    end

    function obj:AddDiscordInvite(a)
        a = a or {}
        local inv = a.Invite or a.Description or ""
        return qWrapElement(select(2, pcall(function()
            return target():Button({
                Title = tostring(a.Name or "Discord"),
                Desc = tostring(a.Description or inv),
                Icon = "message-circle",
                Callback = function()
                    pcall(function() if setclipboard then setclipboard(inv) end end)
                    pcall(function() QuantumWindUI:Notify({ Title = "Discord", Content = "Invite link copied!", Duration = 3 }) end)
                end,
            })
        end)))
    end

    function obj:AddButton(a)
        a = a or {}
        local ok, el = pcall(function()
            return target():Button({
                Title = tostring(a.Name or a.Title or a[1] or "Button"),
                Desc = a.Desc or a.Description,
                Locked = a.Locked or false,
                Callback = function(...)
                    if a.Callback then return a.Callback(...) end
                end,
            })
        end)
        if not ok then warn("[Quantum UI] Button failed:", el) end
        return qWrapElement(ok and el or nil)
    end

    function obj:AddToggle(a)
        a = a or {}
        local ok, el = pcall(function()
            return target():Toggle({
                Title = tostring(a.Name or a.Title or "Toggle"),
                Desc = a.Desc or a.Description,
                Value = a.Default == true,
                Callback = function(v)
                    if a.Callback then return a.Callback(v) end
                end,
            })
        end)
        if not ok then warn("[Quantum UI] Toggle failed:", el) end
        return qWrapElement(ok and el or nil)
    end

    function obj:AddTextBox(a)
        a = a or {}
        local ok, el = pcall(function()
            return target():Input({
                Title = tostring(a.Name or a.Title or "Input"),
                Desc = a.Desc or a.Description,
                Value = a.Default ~= nil and tostring(a.Default) or "",
                Placeholder = a.PlaceholderText or a.Placeholder or "",
                Callback = function(v)
                    if a.Callback then return a.Callback(v) end
                end,
            })
        end)
        if not ok then warn("[Quantum UI] TextBox failed:", el) end
        return qWrapElement(ok and el or nil)
    end

    function obj:AddSlider(a)
        a = a or {}
        local mn, mx = a.Min or 0, a.Max or 100
        local ok, el = pcall(function()
            return target():Slider({
                Title = tostring(a.Name or a.Title or "Slider"),
                Desc = a.Desc or a.Description,
                Value = { Min = mn, Max = mx, Default = a.Default or mn },
                Step = a.Increment or 1,
                Callback = function(v)
                    if a.Callback then return a.Callback(v) end
                end,
            })
        end)
        if not ok then warn("[Quantum UI] Slider failed:", el) end
        return qWrapElement(ok and el or nil)
    end

    function obj:AddDropdown(a)
        a = a or {}
        local opts = a.Options or a.Values or {}
        local def = a.Default
        if def == "" then def = nil end
        local ok, el = pcall(function()
            return target():Dropdown({
                Title = tostring(a.Name or a.Title or "Dropdown"),
                Desc = a.Desc or a.Description,
                Values = opts,
                Value = def,
                Callback = function(v)
                    if v ~= nil and a.Callback then return a.Callback(v) end
                end,
            })
        end)
        if not ok then warn("[Quantum UI] Dropdown failed:", el) end
        local w = qWrapElement(ok and el or nil)
        w._isDropdown = true
        return w
    end

    return obj
end

redzlib = {}

function redzlib:MakeNotify(a)
    a = a or {}
    pcall(function()
        QuantumWindUI:Notify({
            Title = tostring(a.Title or "Quantum Hub"),
            Content = tostring(a.Text or a.Content or a.Description or ""),
            Duration = a.Time or a.Duration or 3,
        })
    end)
end

function redzlib:MakeWindow(a)
    a = a or {}
    local rawTitle = tostring(a.Title or "QUANTUM HUB"):gsub("[^%w%s%p]", "")
    local win = QuantumWindUI:CreateWindow({
        Title = rawTitle ~= "" and rawTitle or "QUANTUM HUB",
        Icon = "atom",
        Author = tostring(a.SubTitle or ""),
        Folder = tostring(a.SaveFolder or "QuantumHub"),
        Size = UDim2.fromOffset(580, 460),
        Transparent = true,
        Theme = "Dark",
        Resizable = true,
        SideBarWidth = 190,
        HideSearchBar = false,
        ScrollBarEnabled = true,
    })
    pcall(function() win:SetToggleKey(Enum.KeyCode.RightControl) end)

    local W = {}
    function W:AddMinimizeButton(_)
        pcall(function()
            win:EditOpenButton({
                Title = "Quantum Hub",
                Icon = "atom",
                CornerRadius = UDim.new(0, 16),
                StrokeThickness = 2,
                Color = ColorSequence.new(Color3.fromRGB(120, 80, 255), Color3.fromRGB(255, 255, 255)),
                OnlyMobile = false,
                Enabled = true,
                Draggable = true,
            })
        end)
    end
    function W:MakeTab(t)
        local title, icon
        if type(t) == "table" then
            title = t.Title or t.Name or t[1]
            icon = t.Icon or t[2]
        else title = t end
        local tab = win:Tab({ Title = tostring(title or "Tab"), Icon = qSafeIcon(icon) })
        return qBuildTab(tab)
    end
    function W:Dialog(...) return win:Dialog(...) end
    function W:Destroy() pcall(function() win:Destroy() end) end
    return W
end
end -- do (compat layer scope)
-- ==================== END COMPAT LAYER ====================


local Window = redzlib:MakeWindow({
  Title = "QUANTUM HUB",
  SubTitle = "By : N0T_Z0RO100 AKA lol.nashedi",
  SaveFolder = "Quantumhub_brookhaven"
})

Window:AddMinimizeButton({
    Button = { 
        Image = "rbxassetid://86136360691313", 
        BackgroundTransparency = 0, 
        Size = UDim2.new(0, 55, 0, 55)
    },
    Corner = { 
        CornerRadius = UDim.new(0, 100)
    },
})

local infoTab = Window:MakeTab({ "Information", "info" })

infoTab:AddDiscordInvite({
    Name = "Quantum Hub",
    Description = "https://discord.gg/HHXF4QwTrq",
    Logo = "rbxassetid://86136360691313",
    Invite = "https://discord.gg/HHXF4QwTrq",
})

infoTab:AddSection({ "Script Information" })
infoTab:AddParagraph({ "Roblox Dos Donos: Apenas_eu362/murilo_12303" })
infoTab:AddParagraph({ "Join discord to get admin access" })
infoTab:AddParagraph({ "You are using:", "Quantum Hub" })

infoTab:AddSection({ "Information" })

local function createInfoBlock(tab, title, initial)
    local block
    local ok = pcall(function()
        block = tab:AddParagraph({ Title = title, Content = initial })
    end)
    if not ok or not block then
        ok = pcall(function()
            block = tab:AddLabel(title .. (initial and ("\n" .. initial) or ""))
        end)
    end
    return block
end

local function setBlockText(block, title, text)
    if not block then return end
    local ok = pcall(function()
        if block.Set then return block:Set(text) end
        if block.SetDesc then return block:SetDesc(text) end
        if block.SetText then return block:SetText(text) end
        if block.Update then return block:Update(text) end
        if block.Refresh then return block:Refresh(text) end
    end)
    if not ok then
        pcall(function()
            if block.Text ~= nil then
                block.Text = title .. "\n" .. text
            end
        end)
    end
end

local function getCurrentDate()
    local currentTime = os.time()
    return os.date("%d/%m/%Y", currentTime)
end

local Players = game:GetService("Players")
local localPlayer = Players.LocalPlayer

local welcomeBlock = createInfoBlock(infoTab, "Welcome to Quantum Hub. Today is: ", getCurrentDate())
infoTab:AddParagraph({"Your Username: " .. (localPlayer.Name or "Unknown")})
infoTab:AddParagraph({"Your ID: " .. tostring(localPlayer.UserId or 0)})

local gameBlock    = createInfoBlock(infoTab, "Your Game: ", "Loading...")
local timerBlock   = createInfoBlock(infoTab, "Script Uptime: ", "00:00:00")
local fpsBlock     = createInfoBlock(infoTab, "Your FPS: ", "FPS: 0")
local playersBlock = createInfoBlock(infoTab, "Players in Server: ", tostring(#Players:GetPlayers()))

local RunService = game:GetService("RunService")
local MarketplaceService = game:GetService("MarketplaceService")

local startClock = os.clock()
local currentFPS = 0
RunService.RenderStepped:Connect(function(dt)
    currentFPS = math.floor(1/dt + 0.5)
end)

local function getCurrentGameName()
    local success, gameInfo = pcall(function()
        return MarketplaceService:GetProductInfo(game.PlaceId)
    end)
    if success and gameInfo and gameInfo.Name then
        return gameInfo.Name
    else
        return "Unknown Game"
    end
end

task.spawn(function()
    while true do
        task.wait(0.5)
        setBlockText(welcomeBlock, "Welcome to Quantum Hub. Today is: ", getCurrentDate())
        local e = os.clock() - startClock
        local h = math.floor(e/3600)
        local m = math.floor((e%3600)/60)
        local s = math.floor(e%60)
        setBlockText(timerBlock, "Script Uptime: ", string.format("%02d:%02d:%02d", h, m, s))
        setBlockText(fpsBlock, "Your FPS: ", "FPS: " .. tostring(currentFPS))
        setBlockText(playersBlock, "Players in Server: ", tostring(#Players:GetPlayers()))
        setBlockText(gameBlock, "Your Game: ", getCurrentGameName())
    end
end)

local function refreshPlayers()
    setBlockText(playersBlock, "Players in Server: ", tostring(#Players:GetPlayers()))
end
Players.PlayerAdded:Connect(refreshPlayers)
Players.PlayerRemoving:Connect(refreshPlayers)

infoTab:AddParagraph({"Your Executor: " .. identifyexecutor()})

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local LocalPlayer = Players.LocalPlayer
local character = LocalPlayer.Character or LocalPlayer.CharacterAdded:Wait()
local humanoid = character:WaitForChild("Humanoid")
local hrp = character:WaitForChild("HumanoidRootPart")

LocalPlayer.CharacterAdded:Connect(function(char)
    character = char
    humanoid = char:WaitForChild("Humanoid")
    hrp = char:WaitForChild("HumanoidRootPart")
end)

local RE = ReplicatedStorage:WaitForChild("RE")

local Tab = Window:MakeTab({"Fe Scripts", "rbxassetid://121106070017957"})

Tab:AddButton({
    Name = "Naruto",
    Desc = "Naruto FE.",
    Callback = function()
        loadstring(game:HttpGet("https://raw.githubusercontent.com/mxskf/Legal/refs/heads/main/Dboas"))()
    end
})

Tab:AddButton({
    Name = "Batman",
    Description = "Batman FE.",
    Callback = function()
        loadstring(game:HttpGet("https://raw.githubusercontent.com/mxskf/Legal/refs/heads/main/Dboas89"))()
    end
})

Tab:AddButton({
    Name = "Sonic.Exe",
    Description = "Sonic.Exe FE.",
    Callback = function()
        loadstring(game:HttpGet("https://raw.githubusercontent.com/mxskf/Legal/refs/heads/main/Dboas86"))()
    end
})

Tab:AddButton({
    Title = "Panic",
    Desc = "Panic FE",
    Locked = false,
    Callback = function()
       loadstring(game:HttpGet("https://raw.githubusercontent.com/BRENOPOOF/yyyyyyyface/refs/heads/main/Main.txt"))()
    end
})

Tab:AddButton({
    Title = "Morty",
    Desc = "Morty FE",
    Locked = false,
    Callback = function()
       loadstring(game:HttpGet("https://raw.githubusercontent.com/repositoryredzlib/Mortyyyyyy/refs/heads/main/Main.txt"))()
     end
})

Tab:AddButton({
    Title = "Rick Sanchez",
    Desc = "Rick Sanchez FE",
    Locked = false,
    Callback = function()
       loadstring(game:HttpGet("https://raw.githubusercontent.com/BRENOPOOF/rick-Sanchez-/refs/heads/main/Main.txt"))()
  end
})

Tab:AddButton({
    Title = "Cowboy",
    Desc = "Cowboy FE",
    Locked = false,
    Callback = function()
       loadstring(game:HttpGet("https://raw.githubusercontent.com/BRENOPOOF/wjsj/refs/heads/main/Main.txt"))()
    end
})

Tab:AddButton({
    Title = "Guest666 FE",
    Desc = "Guest666 FE",
    Locked = false,
    Callback = function()
       loadstring(game:HttpGet("https://raw.githubusercontent.com/lyrarepositorio-afk/swsw/refs/heads/main/Main.txt"))()
    end
})

Tab:AddButton({
    Title = "Car Camera",
    Desc = "Car in Roblox",
    Locked = false,
    Callback = function()
loadstring(game:HttpGet("https://raw.githubusercontent.com/repositoryredzlib/Carfling/refs/heads/main/Main.txt"))()
    end
})

Tab:AddButton({
    Title = "Fe vr",
    Desc = "FE VR",
    Callback = function()
        local ReplicatedStorage = game:GetService("ReplicatedStorage")
        local Players = game:GetService("Players")
        local player = Players.LocalPlayer

        local noobArms = {84451219120140, 72292903231768}

        local function equipNoobArms()
            for _, id in ipairs(noobArms) do
                local success, err = pcall(function()
                    ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Wear"):InvokeServer(id)
                end)
            end
        end

        equipNoobArms()

        task.delay(6, function()
            local success, err = pcall(function()
                loadstring(game:HttpGet("https://raw.githubusercontent.com/randomstring0/Qwerty/refs/heads/main/qwerty45.lua"))()
            end)
        end)
    end
})

Tab:AddButton({
    Title = "Obito",
    Desc = "Obito FE",
    Locked = false,
    Callback = function()
      loadstring(game:HttpGet("https://cdn.authguard.org/virtual-file/c47b8a12ca6c4cef840280dafd893e7d"))()
    end
})

Tab:AddButton({
	Name = "Shadow",
	Desc = "Shadow FE",
	Callback = function()
		pcall(function()
			loadstring(game:HttpGet("https://raw.githubusercontent.com/267266273ffsfs/Shadow/refs/heads/main/Main.txt"))()
		end)
	end
})

Tab:AddButton({
	Name = "Goner",
	Desc = "Runs Goner FE",
	Callback = function()
		pcall(function()
			loadstring(game:HttpGet("https://raw.githubusercontent.com/lyrarepositorio-afk/GONER/refs/heads/main/Main.txt"))()
		end)
	end
})

Tab:AddButton({
	Name = "Noly",
	Desc = "Noly FE",
	Callback = function()
		pcall(function()
			loadstring(game:HttpGet("https://raw.githubusercontent.com/lyrarepositorio-afk/gubby/refs/heads/main/Main.txt"))()
		end)
	end
})

Tab:AddButton({
	Name = "Tubers",
	Desc = "Tubers FE",
	Callback = function()
		pcall(function()
			loadstring(game:HttpGet("https://raw.githubusercontent.com/BRENOPOOF/1222/refs/heads/main/Main.txt"))()
		end)
	end
})

Tab:AddButton({
    Title = "Little Hand",
    Desc = "Little Hand FE",
    Callback = function()
       loadstring(game:HttpGet("https://raw.githubusercontent.com/BRENOPOOF/slafiznotedio/refs/heads/main/Main.txt"))()
    end
})

Tab:AddButton({
    Title = "C00LKIDD",
    Desc = "C00LKIDD FE",
    Callback = function()
        loadstring(game:HttpGet("https://raw.githubusercontent.com/repositoryredzlib/xzzxsx/refs/heads/main/Main.txt"))()
    end
})

Tab:AddButton({
    Title = "Emote v2",
    Desc = "Emotes FREE",
    Callback = function()
       loadstring(game:HttpGet("https://raw.githubusercontent.com/Gazer-Ha/Free-emote/refs/heads/main/Delta%20mad%20stuffs"))()
    end
})


Tab:AddButton({
	Name = "Herobrine",
	Desc = "Herobrine FE",
	Callback = function()
		pcall(function()
			loadstring(game:HttpGet("https://raw.githubusercontent.com/lyrarepositorio-afk/hEROBRINE/refs/heads/main/Main.txt"))()
		end)
	end
})

Tab:AddButton({
    Name = "John doe",
    Description = "John Doe FE",
    Callback = function()
        pcall(function()
            local ReplicatedStorage = game:GetService("ReplicatedStorage")

            local ChangeBodyColor = ReplicatedStorage.Remotes.ChangeBodyColor
            local ChangeCharacterBody = ReplicatedStorage.Remotes.ChangeCharacterBody
            local Wear = ReplicatedStorage.Remotes.Wear

            ChangeBodyColor:FireServer("Really black")

            ChangeCharacterBody:InvokeServer({
                0, 0, 0, 0, 0, 0
            })

            Wear:InvokeServer(119700638189201)
            Wear:InvokeServer(82561279414761)
            Wear:InvokeServer(108099676910294)
            Wear:InvokeServer(82861921093234)
            Wear:InvokeServer(124476454384081)
            Wear:InvokeServer(5319900634)
            Wear:InvokeServer(5319909330)
            Wear:InvokeServer(5319922112)
        end)
    end
})

Tab:AddButton({
	Name = "CARTOON CAT",
	Description = "CARTOON CAT FE",
	Callback = function()
		pcall(function()
			loadstring(game:HttpGet("https://raw.githubusercontent.com/lyrarepositorio-afk/cartoon-cat/refs/heads/main/Main.txt"))()
		end)
	end
})

Tab:AddButton({
	Name = "Ominitrix",
	Desc = "Ominitrix FE",
	Callback = function()
		pcall(function()
			loadstring(game:HttpGet("https://raw.githubusercontent.com/267266273ffsfs/Ominitrix/refs/heads/main/Main.txt"))()
		end)
	end
})

Tab:AddButton({
    Title = "Kamui",
    Desc = "Ativa o Kamui (hubzin)",
    Locked = false,
    Callback = function()
        loadstring(game:HttpGet("https://raw.githubusercontent.com/267266273ffsfs/kamui/refs/heads/main/Main.txt"))()
    end
})

Tab:AddButton({
    Title = "Jerk",
    Desc = "Jerk FE",
    Locked = false,
    Callback = function()
        loadstring(game:HttpGet("https://raw.githubusercontent.com/yeahblxr/Scripts/refs/heads/main/Edge.lua"))()
    end
})

Tab:AddButton({
    Title = "Emotes fe",
    Desc = "Emotes fe :)",
    Locked = false,
    Callback = function()
        loadstring(game:HttpGet("https://rawscripts.net/raw/Universal-Script-AFEM-Max-Open-Alpha-50210"))()
    end
})

Tab:AddButton({
    Title = "Jeff The Killer",
    Desc = "Jeff The Killer FE",
    Locked = false,
    Callback = function()
        loadstring(game:HttpGet("https://raw.githubusercontent.com/267266273ffsfs/Jeff/refs/heads/main/Main.txt"))()
    end
})

Tab:AddButton({
    Title = "Minecraft",
    Desc = "Minecraft no roblox kk",
    Locked = false,
    Callback = function()
        local ReplicatedStorage = game:GetService("ReplicatedStorage")

        task.spawn(function()
            local WearShirt = ReplicatedStorage.Remotes:FindFirstChild("WearShirt")
            if WearShirt then
                pcall(function()
                    WearShirt:InvokeServer(16512333409)
                end)
            end

            task.wait(0.2)

            local ChangeCharacterBody = ReplicatedStorage.Remotes:FindFirstChild("ChangeCharacterBody")
            if ChangeCharacterBody then
                pcall(function()
                    ChangeCharacterBody:InvokeServer({0, 0, 0, 0, 0, 0})
                end)
            end

            task.wait(0.2)

            local WearPants = ReplicatedStorage.Remotes:FindFirstChild("WearPants")
            if WearPants then
                pcall(function()
                    WearPants:InvokeServer(16512431524)
                end)
            end

            task.wait(0.2)

            local Wear = ReplicatedStorage.Remotes:FindFirstChild("Wear")
            if Wear then
                pcall(function()
                    Wear:InvokeServer(137179147781164)
                end)
            end

            task.wait(0.2)

            local ChangeBodyColor = ReplicatedStorage.Remotes:FindFirstChild("ChangeBodyColor")
            if ChangeBodyColor then
                pcall(function()
                    ChangeBodyColor:FireServer("Dark nougat")
                end)
            end
        end)

        local Players = game:GetService("Players")
        local ReplicatedStorage = game:GetService("ReplicatedStorage")
        local LocalPlayer = Players.LocalPlayer

        local spawnToolTextures = {
            "rbxassetid://106513645844271",
            "rbxassetid://9267155972",
            "rbxassetid://9267183930",
            "rbxassetid://9359131807",
            "rbxassetid://9277770677",
            "rbxassetid://11547302007",
            "rbxassetid://7341687607",
            "rbxassetid://7696392982",
            "rbxassetid://8677289915",
            "rbxassetid://9184126359",
            "rbxassetid://7901287342",
            "rbxassetid://8677286748",
            "rbxassetid://8677288274"
        }

        local function isSpawnedBlock(part)
            if not part:IsA("Part") then
                return false
            end
            
            for _, decal in ipairs(part:GetChildren()) do
                if decal:IsA("Decal") then
                    for _, textureId in ipairs(spawnToolTextures) do
                        if decal.Texture == textureId then
                            return true
                        end
                    end
                end
            end
            
            if part.Name == "Bloco com Fisica" then
                return true
            end
            
            if part.Size == Vector3.new(3, 3, 3) then
                return true
            end
            
            return false
        end

        local function getTargetBlock(mouse)
            local target = mouse.Target
            if target and target:IsA("BasePart") and isSpawnedBlock(target) then
                return target
            end
        end

        local function createNotification(title, message)
            game:GetService("StarterGui"):SetCore("SendNotification", {
                Title = title,
                Text = message,
                Duration = 3
            })
        end

        local deleteTool = Instance.new("Tool")
        deleteTool.Name = "Sword goner"
        deleteTool.RequiresHandle = true
        deleteTool.CanBeDropped = true

        local handle = Instance.new("Part")
        handle.Name = "Handle"
        handle.Size = Vector3.new(0.1, 0.1, 0.1)
        handle.Massless = true
        handle.Anchored = false
        handle.CanCollide = false
        handle.Transparency = 0.5
        handle.Color = Color3.fromRGB(255, 0, 0)
        local mesh = Instance.new("SpecialMesh", handle)
        mesh.MeshType = Enum.MeshType.Sphere
        mesh.Scale = Vector3.new(0.05, 0.05, 0.05)
        handle.Parent = deleteTool

        deleteTool.Equipped:Connect(function(mouse)
            local character = deleteTool.Parent
            if character and character:FindFirstChild("Humanoid") and character.Humanoid.RigType == Enum.HumanoidRigType.R15 then
                local args = {12780809235}
                ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Wear"):InvokeServer(unpack(args))

                mouse.Button1Down:Connect(function()
                    local humanoid = character:FindFirstChildOfClass("Humanoid")
                    local animator = humanoid and humanoid:FindFirstChildOfClass("Animator")
                    if animator then
                        local anim = Instance.new("Animation")
                        anim.AnimationId = "rbxassetid://2410679501"
                        local track = animator:LoadAnimation(anim)
                        track:Play()
                    end

                    local targetBlock = getTargetBlock(mouse)
                    if targetBlock then
                        targetBlock:Destroy()
                        createNotification("ðŸ—‘ï¸ Block Deleted", "Spawned block successfully removed!")
                    else
                        createNotification("ðŸ’¡ Info", "Click a spawned block to delete it!")
                    end
                end)

                createNotification("Pickaxe equipped", "Click spawned blocks to delete them!")
            end
        end)

        deleteTool.Unequipped:Connect(function()
            local args = {12780809235}
            ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Wear"):InvokeServer(unpack(args))
            createNotification("Pickaxe Stored", "Tool unequipped! Appearance restored.")
        end)

        deleteTool.Parent = LocalPlayer.Backpack

        local function createSpawnTool(textureId, imageId, hasPhysics)
            local tool = Instance.new("Tool")
            tool.Name = ""
            tool.TextureId = textureId
            tool.CanBeDropped = false
            tool.Parent = LocalPlayer.Backpack

            local handle = Instance.new("Part")
            handle.Name = "Handle"
            handle.Size = Vector3.new(1.5, 1.5, 1.5)
            handle.Anchored = false
            handle.CanCollide = false
            handle.Color = Color3.fromRGB(255, 255, 255)
            handle.Parent = tool

            for _, face in ipairs(Enum.NormalId:GetEnumItems()) do
                local decal = Instance.new("Decal")
                decal.Texture = imageId
                decal.Face = face
                decal.Parent = handle
            end

            local mouse = LocalPlayer:GetMouse()

            tool.Activated:Connect(function()
                local pos = mouse.Hit.p
                local part = Instance.new("Part")
                part.Size = Vector3.new(3, 3, 3)
                part.Anchored = not hasPhysics
                part.Position = pos + Vector3.new(0, 1.5, 0)
                part.Parent = workspace
                if hasPhysics then
                    part.CanCollide = true
                    part.Name = "Physics Block"
                end
                
                for _, face in ipairs(Enum.NormalId:GetEnumItems()) do
                    local decal = Instance.new("Decal")
                    decal.Texture = imageId
                    decal.Face = face
                    decal.Parent = part
                end
            end)
        end

        local function createSpawnToolWithDifferentTextures(textureId, sideImage, topImage)
            local tool = Instance.new("Tool")
            tool.Name = ""
            tool.TextureId = textureId
            tool.CanBeDropped = false
            tool.Parent = LocalPlayer.Backpack

            local handle = Instance.new("Part")
            handle.Name = "Handle"
            handle.Size = Vector3.new(1.5, 1.5, 1.5)
            handle.Anchored = false
            handle.CanCollide = false
            handle.Color = Color3.fromRGB(255, 255, 255)
            handle.Parent = tool

            for _, face in ipairs(Enum.NormalId:GetEnumItems()) do
                local decal = Instance.new("Decal")
                decal.Texture = sideImage
                decal.Face = face
                decal.Parent = handle
            end

            local mouse = LocalPlayer:GetMouse()

            tool.Activated:Connect(function()
                local pos = mouse.Hit.p
                local part = Instance.new("Part")
                part.Size = Vector3.new(3, 3, 3)
                part.Anchored = true
                part.Position = pos + Vector3.new(0, 1.5, 0)
                part.Parent = workspace
                
                for _, face in ipairs(Enum.NormalId:GetEnumItems()) do
                    local decal = Instance.new("Decal")
                    if face == Enum.NormalId.Top then
                        decal.Texture = topImage
                    else
                        decal.Texture = sideImage
                    end
                    decal.Face = face
                    decal.Parent = part
                end
            end)
        end

        createSpawnTool("rbxassetid://106513645844271", "rbxassetid://106513645844271", false)
        createSpawnToolWithDifferentTextures("rbxassetid://9267155972", "rbxassetid://9267155972", "rbxassetid://9267183930")
        createSpawnTool("rbxassetid://9359131807", "rbxassetid://9359131807", false)
        createSpawnTool("rbxassetid://9277770677", "rbxassetid://9277770677", true)
        createSpawnTool("rbxassetid://11547302007", "rbxassetid://11547302007", false)
        createSpawnTool("rbxassetid://7341687607", "rbxassetid://7341687607", false)
        createSpawnTool("rbxassetid://7696392982", "rbxassetid://7696392982", false)
        createSpawnTool("rbxassetid://8677289915", "rbxassetid://8677289915", false)
        createSpawnTool("rbxassetid://9184126359", "rbxassetid://9184126359", false)
        createSpawnTool("rbxassetid://7901287342", "rbxassetid://7901287342", false)
        createSpawnTool("rbxassetid://8677286748", "rbxassetid://8677286748", false)
        createSpawnTool("rbxassetid://8677288274", "rbxassetid://8677288274", false)
        createSpawnTool("rbxassetid://14934313194", "rbxassetid://14934313194", false)

        local transparentTool = Instance.new("Tool")
        transparentTool.Name = ""
        transparentTool.TextureId = "rbxassetid://14934219909"
        transparentTool.CanBeDropped = false
        transparentTool.Parent = LocalPlayer.Backpack

        local transparentHandle = Instance.new("Part")
        transparentHandle.Name = "Handle"
        transparentHandle.Size = Vector3.new(1.5, 1.5, 1.5)
        transparentHandle.Anchored = false
        transparentHandle.CanCollide = false
        transparentHandle.Transparency = 1
        transparentHandle.Parent = transparentTool

        local transparentImage = "rbxassetid://14934219909"

        for _, face in ipairs(Enum.NormalId:GetEnumItems()) do
            local decal = Instance.new("Decal")
            decal.Texture = transparentImage
            decal.Face = face
            decal.Parent = transparentHandle
        end

        local transparentMouse = LocalPlayer:GetMouse()

        transparentTool.Activated:Connect(function()
            local pos = transparentMouse.Hit.p
            local part = Instance.new("Part")
            part.Size = Vector3.new(3, 3, 3)
            part.Position = pos + Vector3.new(0, 1.5, 0)
            part.Anchored = true
            part.CanCollide = true   
            part.Transparency = 1
            part.Parent = workspace

            for _, face in ipairs(Enum.NormalId:GetEnumItems()) do
                local decal = Instance.new("Decal")
                decal.Texture = transparentImage
                decal.Face = face
                decal.Parent = part
            end
        end)

        createNotification("Minecraft FE", "Script loaded successfully! Tools added to your inventory.")
    end
})

Tab:AddParagraph({ "os scripts FE foi patched,ent so a skin que e FE e o martelo(ou outros equipamentos)" })

local FunTab = Window:MakeTab({"Fun", "rbxassetid://105212753583689"})


local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")
local Camera = Workspace.CurrentCamera 
local LocalPlayer = Players.LocalPlayer

local stalkFOVdeg = 160      
local fugaMaxDistancia = 65    
local maxStalkDistance = 65   
local stalkBehindDistance = 2.5 

local destroyed = false
local stalking = false
local viewingTarget = false     
local stalkConn = nil
local viewConn = nil            
local stalkTarget = nil         
local viewTarget = nil          
local selectedPlayer = nil      
local TPToggle = false
local TPTool = nil

local character
local hrp
local hum

local function updateCharacter()
    character = LocalPlayer.Character
    if character then
        hrp = character:WaitForChild("HumanoidRootPart")
        hum = character:FindFirstChildOfClass("Humanoid")
    else
        hrp = nil
        hum = nil
    end
end

updateCharacter()

local function waitForCharacter()
    if not character or not hrp or not hum then
        updateCharacter()
    end
    
    while not character or not hrp or not hum do
        wait(0.1)
        updateCharacter()
    end
end

LocalPlayer.CharacterAdded:Connect(function(newCharacter)
    task.wait(1)
    updateCharacter()
end)

local function pickNearestPlayer()
    waitForCharacter()
    
    local nearestPlayer = nil
    local minDistance = math.huge

    if not hrp then return nil end 

    for _, pl in ipairs(Players:GetPlayers()) do
        if pl ~= LocalPlayer and pl.Character and pl.Character:FindFirstChild("HumanoidRootPart") and pl.Character:FindFirstChildOfClass("Humanoid") and pl.Character:FindFirstChildOfClass("Humanoid").Health > 0 then
            local targetHRP = pl.Character.HumanoidRootPart
            local distance = (hrp.Position - targetHRP.Position).Magnitude

            if distance < minDistance then
                minDistance = distance
                nearestPlayer = pl
            end
        end
    end

    return nearestPlayer
end

local function setStalkerState(isStalking)
    waitForCharacter()
    
    if not character or not hrp then return end

    local transparencyValue = 0 
    local canCollideValue = not isStalking         

    for _, part in ipairs(character:GetDescendants()) do
        if part:IsA("BasePart") or part:IsA("Decal") or part:IsA("SpecialMesh") then
            if part.Name ~= "HumanoidRootPart" then 
                pcall(function() part.LocalTransparencyModifier = transparencyValue end) 
            end
            pcall(function() part.CanCollide = canCollideValue end) 
        elseif part:IsA("Shirt") or part:IsA("Pants") then
            pcall(function() part.Transparency = transparencyValue end)
        end
    end

    if hum then
        hum.PlatformStand = false
    end
end

local function getSafeCFrame(desiredPosition, currentCFrame)
    local TP_CHECK_HEIGHT = 100     
    local TP_RAY_LENGTH = 200       
    
    local rayOrigin = Vector3.new(desiredPosition.X, desiredPosition.Y + TP_CHECK_HEIGHT, desiredPosition.Z)
    local rayDirection = Vector3.new(0, -TP_RAY_LENGTH, 0)

    local rayParams = RaycastParams.new()
    rayParams.FilterType = Enum.RaycastFilterType.Exclude
    rayParams.FilterDescendantsInstances = {character} 

    local rayResult = Workspace:Raycast(rayOrigin, rayDirection, rayParams)

    if rayResult then
        local safeY = rayResult.Position.Y + 2.5 

        local lookVector = currentCFrame.LookVector
        local upVector = currentCFrame.UpVector

        return CFrame.new(desiredPosition.X, safeY, desiredPosition.Z) * CFrame.fromMatrix(Vector3.new(), lookVector, upVector)
    else
        return CFrame.new(desiredPosition.X, desiredPosition.Y, desiredPosition.Z) 
    end
end

local function teleportStalk(desiredCFrame, targetHRP)
    waitForCharacter()
    
    if destroyed or not hrp or not targetHRP then return end

    local targetY = targetHRP.Position.Y
    local finalPosition = Vector3.new(desiredCFrame.X, targetY, desiredCFrame.Z)

    local newCFrame = CFrame.new(finalPosition) * (desiredCFrame - desiredCFrame.Position)

    hrp.CFrame = newCFrame
end

local function stopView()
    if not viewingTarget then return end

    viewingTarget = false
    viewTarget = nil

    if viewConn then
        viewConn:Disconnect()
        viewConn = nil
    end

    if LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Humanoid") then
        Camera.CameraSubject = LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
    else
        Camera.CameraType = Enum.CameraType.Custom
    end
end

local function startView(pl)
    waitForCharacter()
    
    if destroyed or not pl or not pl.Character or not hrp then return end

    if viewingTarget then 
        stopView()  
        if viewTarget == pl then return end
    end

    local targHum = pl.Character:FindFirstChildOfClass("Humanoid")
    if not targHum then return end

    viewingTarget = true
    viewTarget = pl

    Camera.CameraSubject = targHum

    if Camera.CameraType == Enum.CameraType.Scriptable then
        Camera.CameraType = Enum.CameraType.Custom
    end
end

local function stalkLoop() end

local function stopStalk()
    if not stalking then return end 

    stalking = false
    stalkTarget = nil

    if character and hum then
        hum.Health = 0
    end

    setStalkerState(false)  

    if stalkConn then
        stalkConn:Disconnect()
        stalkConn = nil
    end
    
    task.wait(2)
    updateCharacter()
end

local function startStalk(pl)
    waitForCharacter()
    
    if destroyed or not pl or not pl.Character or not hrp or not hum then 
        return 
    end

    if stalking and stalkTarget == pl then  
        stopStalk()
        return 
    end

    if stalking and stalkTarget ~= pl then  
        stopStalk() 
    end

    local targHRP = pl.Character:FindFirstChild("HumanoidRootPart")
    local targHum = pl.Character:FindFirstChildOfClass("Humanoid")
    if not (targHRP and targHum and targHum.Health > 0) then 
        return 
    end

    stalking = true
    stalkTarget = pl

    setStalkerState(true)

    local rayParams = RaycastParams.new()
    rayParams.FilterType = Enum.RaycastFilterType.Exclude
    local fovCos = math.cos(math.rad(stalkFOVdeg * 0.5))

    if stalkConn then stalkConn:Disconnect() end

    stalkLoop = function()
        if destroyed or not stalking or not stalkTarget or not stalkTarget.Character or not hrp or not hum then  
            stopStalk() 
            return 
        end
        
        if not character or not character.Parent then
            updateCharacter()
            if not character then
                stopStalk()
                return
            end
        end
        
        targHRP = stalkTarget.Character:FindFirstChild("HumanoidRootPart")
        targHum = stalkTarget.Character:FindFirstChildOfClass("Humanoid")
        if not (targHRP and targHum and targHum.Health > 0) then  
            stopStalk() 
            return 
        end

        local CEILING_CHECK_HEIGHT = 8
        local targetHeadPos = targHRP.Position + Vector3.new(0, 1.5, 0)
        local distance = (hrp.Position - targHRP.Position).Magnitude

        local rayCeilingParams = RaycastParams.new()
        rayCeilingParams.FilterType = Enum.RaycastFilterType.Exclude
        rayCeilingParams.FilterDescendantsInstances = {stalkTarget.Character, character} 

        local rayCeilingResult = Workspace:Raycast(
            targetHeadPos,  
            Vector3.new(0, CEILING_CHECK_HEIGHT, 0),  
            rayCeilingParams
        )

        if rayCeilingResult and distance < maxStalkDistance then
             return
        end

        if distance > maxStalkDistance then
            local desiredCFrame = targHRP.CFrame * CFrame.new(0, 0, stalkBehindDistance)
            teleportStalk(desiredCFrame, targHRP)  
            return
        end

        local lookAtTarget = Vector3.new(targHRP.Position.X, hrp.Position.Y, targHRP.Position.Z)
        local newCFrame = CFrame.new(hrp.Position, lookAtTarget)
        hrp.CFrame = newCFrame

        local dirToMe = hrp.Position - targHRP.Position
        if dirToMe.Magnitude > 0.001 then

            local lookVector = targHRP.CFrame.LookVector
            local targetDirection = dirToMe.Unit 
            local dot = lookVector:Dot(targetDirection)

            if dot >= fovCos then  
                local rayMaxRange = 30  
                if distance > rayMaxRange then return end 

                local headPosition = targHRP.Position + Vector3.new(0, 1.5, 0)  
                local rayDirection = hrp.Position - headPosition

                rayParams.FilterDescendantsInstances = {stalkTarget.Character, character} 

                local rayResult = Workspace:Raycast(headPosition, rayDirection, rayParams)

                local isStalkerHit = rayResult and rayResult.Instance:IsDescendantOf(character)
                local isClearPath = not rayResult

                if isStalkerHit or isClearPath then
                    task.spawn(function()
                        if destroyed or not stalking or not stalkTarget or not stalkTarget.Character or not hrp then return end
                        local currHRP = stalkTarget.Character:FindFirstChild("HumanoidRootPart")
                        if not currHRP then return end

                        pcall(function() stalkConn:Disconnect() end)
                        stalkConn = nil

                        local offset = Vector3.new(math.random(-fugaMaxDistancia, fugaMaxDistancia), 0, math.random(-fugaMaxDistancia, fugaMaxDistancia))
                        local desiredFugaPos = currHRP.Position + offset

                        hrp.CFrame = getSafeCFrame(desiredFugaPos, CFrame.new(desiredFugaPos))

                        setStalkerState(true) 

                        stalkConn = RunService.RenderStepped:Connect(stalkLoop)
                    end)
                    return  
                end
            end
        end
    end

    stalkConn = RunService.RenderStepped:Connect(stalkLoop)
end

local function startRandomStalk()
    waitForCharacter()
    
    if stalking then
        stopStalk()
    else
        local nearest = pickNearestPlayer()

        if not nearest then
            return
        end

        startStalk(nearest)
    end
end

local function toggleClickTP()
    waitForCharacter()
    
    if TPToggle then
        if TPTool then
            TPTool:Destroy()
            TPTool = nil
        end
        TPToggle = false
    else
        local mouse = LocalPlayer:GetMouse()
        local tool = Instance.new("Tool")
        tool.RequiresHandle = false
        tool.Name = "Tp tool(Equip to Click TP)"

        tool.Activated:Connect(function()
            waitForCharacter()
            if destroyed or not hrp then return end 

            local desiredPos = mouse.Hit.Position
            local pos = getSafeCFrame(desiredPos, CFrame.new(desiredPos)) 

            hrp.CFrame = pos
        end)

        tool.AncestryChanged:Connect(function()
            if not tool.Parent or tool.Parent.Name ~= "Backpack" then
                if TPToggle then
                    task.spawn(function()
                        task.wait(0.1)
                        if tool and not tool.Parent then 
                             toggleClickTP() 
                        end
                    end)
                end
            end
        end)

        tool.Parent = LocalPlayer.Backpack
        TPTool = tool
        TPToggle = true
    end
end


FunTab:AddSection({Name = "Select Target"})

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Remotes = ReplicatedStorage:WaitForChild("Remotes")

local selectedPlayerName = nil
local dropdownValue = ""

local function getPlayerList()
    local PlayerNames = {}
    for _, player in ipairs(Players:GetPlayers()) do
        if player.Name ~= LocalPlayer.Name then
            table.insert(PlayerNames, player.Name)
        end
    end
    return PlayerNames
end

local killDropdown = FunTab:AddDropdown({
    Name = "Select Player",
    Options = getPlayerList(),
    Default = "",
    Callback = function(value)
        selectedPlayerName = value
        dropdownValue = value
        selectedPlayer = Players:FindFirstChild(value)
    end
})

local function UpdateDropdown()
    local tablePlayers = Players:GetPlayers()
    local newPlayers = {}
    if killDropdown then
        for _, player in ipairs(tablePlayers) do
            if player.Name ~= LocalPlayer.Name then
                table.insert(newPlayers, player.Name)
            end
        end
        killDropdown:Set(newPlayers)
        
        -- Checks whether the selected player still exists
        if selectedPlayerName and not Players:FindFirstChild(selectedPlayerName) then
            selectedPlayerName = nil
            selectedPlayer = nil
            dropdownValue = ""
            killDropdown:SetValue("")
        else
            -- Keeps the selected value
            if selectedPlayerName then
                killDropdown:SetValue(selectedPlayerName)
            end
        end
    end
end

local function UpdateDropdownManual()
    local tablePlayers = Players:GetPlayers()
    local newPlayers = {}
    if killDropdown then
        for _, player in ipairs(tablePlayers) do
            if player.Name ~= LocalPlayer.Name then
                table.insert(newPlayers, player.Name)
            end
        end
        killDropdown:Set(newPlayers)
        
        -- Keeps the selected value se ainda existir
        if selectedPlayerName and Players:FindFirstChild(selectedPlayerName) then
            killDropdown:SetValue(selectedPlayerName)
        else
            selectedPlayerName = nil
            selectedPlayer = nil
            dropdownValue = ""
            killDropdown:SetValue("")
        end
    end
end

Players.PlayerAdded:Connect(function(pl)
    task.wait(0.5)
    UpdateDropdown()
end)

Players.PlayerRemoving:Connect(function(pl)
    UpdateDropdown()
end)

FunTab:AddButton({
    Name = "Refresh Player List",
    Callback = function()
        UpdateDropdownManual()
    end
})


FunTab:AddSection("Player Controls")

local viewToggle = FunTab:AddToggle({
    Name = "View Player",
    Default = false,
    Callback = function(Value)
        if Value then
            if selectedPlayer then
                startView(selectedPlayer)
            else
                viewToggle:Set(false)
            end
        else
            stopView()
        end
    end
})

local stalkToggle = FunTab:AddToggle({
    Name = "Stalk Player",
    Default = false,
    Callback = function(Value)
        if Value then
            if selectedPlayer then
                startStalk(selectedPlayer)
            else
                stalkToggle:Set(false)
            end
        else
            stopStalk()
        end
    end
})

FunTab:AddButton({
    Name = "Stalk Random Player",
    Callback = function()
        startRandomStalk()
    end
})

FunTab:AddButton({
    Name = "Stop All Modes",
    Callback = function()
        stopStalk()
        stopView()
        viewToggle:Set(false)
        stalkToggle:Set(false)
    end
})

FunTab:AddSection("Teleport Tools")

FunTab:AddButton({
    Name = "Toggle Click TP",
    Callback = function()
        toggleClickTP()
    end
})


FunTab:AddSection("Settings")

FunTab:AddTextBox({
    Name = "FOV Angle",
    Default = tostring(stalkFOVdeg),
    TextDisappear = false,
    Callback = function(Value)
        local num = tonumber(Value)
        if num and num >= 1 and num <= 180 then
            stalkFOVdeg = num
        end
    end
})

FunTab:AddTextBox({
    Name = "Escape Distance",
    Default = tostring(fugaMaxDistancia),
    TextDisappear = false,
    Callback = function(Value)
        local num = tonumber(Value)
        if num and num >= 1 then
            fugaMaxDistancia = num
        end
    end
})

FunTab:AddTextBox({
    Name = "Stalk Distance",
    Default = tostring(maxStalkDistance),
    TextDisappear = false,
    Callback = function(Value)
        local num = tonumber(Value)
        if num and num >= 1 then
            maxStalkDistance = num
        end
    end
})

FunTab:AddTextBox({
    Name = "Behind Distance",
    Default = tostring(stalkBehindDistance),
    TextDisappear = false,
    Callback = function(Value)
        local num = tonumber(Value)
        if num and num >= 1 then
            stalkBehindDistance = num
        end
    end
})


FunTab:AddSection("Skins")

FunTab:AddButton({
    Name = "Apply Stalker Skin",
    Callback = function()
        local args = {
            [1] = "Really black"
        }
        game:GetService("ReplicatedStorage").Remotes.ChangeBodyColor:FireServer(unpack(args))

        pcall(function()
            local args = {
                [1] = {
                    [1] = 0,
                    [2] = 0,
                    [3] = 0,
                    [4] = 0,
                    [5] = 0,
                    [6] = 0
                }
            }

            game:GetService("ReplicatedStorage").Remotes.ChangeCharacterBody:InvokeServer(unpack(args))

            local Character = LocalPlayer.Character or LocalPlayer.CharacterAdded:Wait()
            local Humanoid = Character:FindFirstChildOfClass("Humanoid")
            if not Humanoid then return end

            local WearRemote = Remotes:WaitForChild("Wear")
            local WearShirtRemote = Remotes:WaitForChild("WearShirt")
            local WearPantsRemote = Remotes:WaitForChild("WearPants")

            local Desc = Humanoid:GetAppliedDescription()
            for _, accessory in ipairs(Desc:GetAccessories(true)) do
                if accessory.AssetId then
                    WearRemote:InvokeServer(accessory.AssetId)
                end
            end

            local accessoriesToWear = {
                892265784,
                892268340,
                892267099,
                11417785930,
                122067820905006,
                118381289881568,
                6913613757,
                9683332649,
            }
            for _, id in ipairs(accessoriesToWear) do
                pcall(function()
                    WearRemote:InvokeServer(id)
                end)
            end

            local shirtsToWear = {}
            local pantsToWear = {}
            for _, id in ipairs(shirtsToWear) do
                WearShirtRemote:InvokeServer(id)
            end
            for _, id in ipairs(pantsToWear) do
                WearPantsRemote:InvokeServer(id)
            end
        end)
    end
})


coroutine.wrap(function()
    while true do
        wait(1)
        
        local currentChar = LocalPlayer.Character
        if currentChar ~= character then
            updateCharacter()
        end
        
        if selectedPlayer and not selectedPlayer.Parent then
            selectedPlayer = nil
            selectedPlayerName = nil
            dropdownValue = ""
            viewToggle:Set(false)
            stalkToggle:Set(false)
            killDropdown:SetValue("")
            UpdateDropdown()
        end
        
        if not viewingTarget and viewToggle.CurrentValue then
            viewToggle:Set(false)
        end
        if not stalking and stalkToggle.CurrentValue then
            stalkToggle:Set(false)
        end
    end
end)()

UpdateDropdown()

local TabNuke = Window:MakeTab({"Skybox", "cloud"})

TabNuke:AddSection({"Nuke"})

local skyboxEnabled = false
local skyboxTrack = nil
local rigidTrack = nil
local savedNukeBody = {}

local function stopAllAnimations()
    if rigidTrack then
        pcall(function()
            rigidTrack:Stop()
            rigidTrack:Destroy()
        end)
        rigidTrack = nil
    end
    
    if skyboxTrack then
        pcall(function()
            skyboxTrack:Stop()
            skyboxTrack:Destroy()
        end)
        skyboxTrack = nil
    end
    
    local player = game.Players.LocalPlayer
    local character = player.Character
    if character then
        local humanoid = character:FindFirstChild("Humanoid")
        if humanoid then
            local animator = humanoid:FindFirstChild("Animator")
            if animator then
                for _, track in pairs(animator:GetPlayingAnimationTracks()) do
                    if track.Animation then
                        local animId = track.Animation.AnimationId
                        if animId == "rbxassetid://70883871260184" or animId == "rbxassetid://3695333486" then
                            pcall(function()
                                track:Stop()
                            end)
                        end
                    end
                end
            end
        end
    end
end

TabNuke:AddToggle({
    Name = "Nuke",
    Default = false,
    Callback = function(value)
        skyboxEnabled = value
        
        if value then
            local player = game.Players.LocalPlayer
            local character = player.Character
            
            if character then
                local humanoid = character:FindFirstChildOfClass("Humanoid")
                if humanoid then
                    local description = humanoid:GetAppliedDescription()
                    
                    savedNukeBody = {
                        Torso = description.Torso,
                        RightArm = description.RightArm,
                        LeftArm = description.LeftArm,
                        RightLeg = description.RightLeg,
                        LeftLeg = description.LeftLeg,
                        Head = description.Head
                    }
                    
                    task.wait(0.2)
                    
                    local args = {
                        [1] = 123402086843885,
                        [2] = 100839513065432,
                        [3] = 78300682916056,
                        [4] = 86276701020724,
                        [5] = 78409653958165,
                        [6] = 15093053680
                    }
                    
                    pcall(function()
                        game:GetService("ReplicatedStorage").Remotes.ChangeCharacterBody:InvokeServer(args)
                    end)
                    
                    task.wait(0.3)
                    
                    local newAnim = Instance.new("Animation")
                    newAnim.AnimationId = "rbxassetid://70883871260184"
                    
                    skyboxTrack = humanoid:LoadAnimation(newAnim)
                    skyboxTrack.Priority = Enum.AnimationPriority.Action4
                    skyboxTrack:Play(0.1, 1, 0.01)
                    
                    task.wait(0.5)
                    
                    local plankAnim = Instance.new("Animation")
                    plankAnim.AnimationId = "rbxassetid://3695333486"
                    rigidTrack = humanoid:LoadAnimation(plankAnim)
                    rigidTrack.Priority = Enum.AnimationPriority.Movement
                    rigidTrack:Play(0.1, 1, 0)
                end
            end
        else
            stopAllAnimations()
            
            task.wait(0.2)
            
            if next(savedNukeBody) then
                local player = game.Players.LocalPlayer
                local character = player.Character
                
                if character then
                    local humanoid = character:FindFirstChildOfClass("Humanoid")
                    if humanoid then
                        local restoreBody = {
                            [1] = savedNukeBody.Torso,
                            [2] = savedNukeBody.RightArm,
                            [3] = savedNukeBody.LeftArm,
                            [4] = savedNukeBody.RightLeg,
                            [5] = savedNukeBody.LeftLeg,
                            [6] = savedNukeBody.Head
                        }
                        
                        local args = {
                            [1] = restoreBody
                        }
                        
                        pcall(function()
                            game:GetService("ReplicatedStorage").Remotes.ChangeCharacterBody:InvokeServer(unpack(args))
                        end)
                        
                        savedNukeBody = {}
                    end
                end
            end
        end
    end
})

local nukeFlashEnabled = false
local nukeFlashTrack = nil
local flashRigidTrack = nil
local savedNukeFlashBody = {}

local function stopFlashAnimations()
    if flashRigidTrack then
        pcall(function()
            flashRigidTrack:Stop()
            flashRigidTrack:Destroy()
        end)
        flashRigidTrack = nil
    end
    
    if nukeFlashTrack then
        pcall(function()
            nukeFlashTrack:Stop()
            nukeFlashTrack:Destroy()
        end)
        nukeFlashTrack = nil
    end
end

TabNuke:AddToggle({
    Name = "Nuke FlashBack",
    Default = false,
    Callback = function(value)
        nukeFlashEnabled = value
        
        if value then
            local player = game.Players.LocalPlayer
            local character = player.Character
            
            if character then
                local humanoid = character:FindFirstChildOfClass("Humanoid")
                if humanoid then
                    local description = humanoid:GetAppliedDescription()
                    
                    savedNukeFlashBody = {
                        Torso = description.Torso,
                        RightArm = description.RightArm,
                        LeftArm = description.LeftArm,
                        RightLeg = description.RightLeg,
                        LeftLeg = description.LeftLeg,
                        Head = description.Head
                    }
                    
                    task.wait(0.2)
                    
                    local args = {
                        [1] = 123402086843885,
                        [2] = 100839513065432,
                        [3] = 78300682916056,
                        [4] = 86276701020724,
                        [5] = 78409653958165,
                        [6] = 15093053680
                    }
                    
                    pcall(function()
                        game:GetService("ReplicatedStorage").Remotes.ChangeCharacterBody:InvokeServer(args)
                    end)
                    
                    task.wait(0.3)
                    
                    local newAnim = Instance.new("Animation")
                    newAnim.AnimationId = "rbxassetid://70883871260184"
                    
                    nukeFlashTrack = humanoid:LoadAnimation(newAnim)
                    nukeFlashTrack.Priority = Enum.AnimationPriority.Action4
                    nukeFlashTrack:Play(0.1, 1, 1)
                    
                    task.wait(0.1)
                    nukeFlashTrack:AdjustSpeed(5)
                    
                    task.wait(0.3)
                    
                    local plankAnim = Instance.new("Animation")
                    plankAnim.AnimationId = "rbxassetid://3695333486"
                    flashRigidTrack = humanoid:LoadAnimation(plankAnim)
                    flashRigidTrack.Priority = Enum.AnimationPriority.Movement
                    flashRigidTrack:Play(0.1, 1, 0)
                end
            end
        else
            stopFlashAnimations()
            
            task.wait(0.2)
            
            if next(savedNukeFlashBody) then
                local player = game.Players.LocalPlayer
                local character = player.Character
                
                if character then
                    local humanoid = character:FindFirstChildOfClass("Humanoid")
                    if humanoid then
                        local restoreBody = {
                            [1] = savedNukeFlashBody.Torso,
                            [2] = savedNukeFlashBody.RightArm,
                            [3] = savedNukeFlashBody.LeftArm,
                            [4] = savedNukeFlashBody.RightLeg,
                            [5] = savedNukeFlashBody.LeftLeg,
                            [6] = savedNukeFlashBody.Head
                        }
                        
                        local args = {
                            [1] = restoreBody
                        }
                        
                        pcall(function()
                            game:GetService("ReplicatedStorage").Remotes.ChangeCharacterBody:InvokeServer(unpack(args))
                        end)
                        
                        savedNukeFlashBody = {}
                    end
                end
            end
        end
    end
})

TabNuke:AddSection({"Skybox FE"})

TabNuke:AddDropdown({
    Name = "Shirts",
    Options = {
        "Scary",
        "Hacker",
        "Anonymous"
    },
    Callback = function(Selected)
        local shirtId = nil
        
        if Selected == "Scary" then 
            shirtId = 239959578
        elseif Selected == "Hacker" then 
            shirtId = 9567541545
        elseif Selected == "Anonymous" then 
            shirtId = 733789773
        end
        
        if shirtId then
            local args = {shirtId}
            pcall(function()
                game:GetService("ReplicatedStorage"):WaitForChild("Remotes"):WaitForChild("WearShirt"):InvokeServer(unpack(args))
            end)
        end
    end
})

TabNuke:AddTextBox({
    Name = "Shirt ID",
    PlaceholderText = "Enter the shirt ID",
    Callback = function(Value)
        local shirtId = tonumber(Value)
        if shirtId then
            local args = {shirtId}
            pcall(function()
                game:GetService("ReplicatedStorage"):WaitForChild("Remotes"):WaitForChild("WearShirt"):InvokeServer(unpack(args))
            end)
        end
    end
})

_G.SkyboxActive = _G.SkyboxActive or false
_G.CurrentTrack = _G.CurrentTrack or nil
_G.RigidTrack = _G.RigidTrack or nil
_G.savedBodyParts = _G.savedBodyParts or {}

local SkyboxActive = _G.SkyboxActive
local CurrentTrack = _G.CurrentTrack
local RigidTrack = _G.RigidTrack
local savedBodyParts = _G.savedBodyParts

local function stopSkyboxAnimations()
    if _G.RigidTrack then
        pcall(function()
            _G.RigidTrack:Stop()
            _G.RigidTrack:Destroy()
        end)
        _G.RigidTrack = nil
    end
    
    if _G.CurrentTrack then
        pcall(function()
            _G.CurrentTrack:Stop()
            _G.CurrentTrack:Destroy()
        end)
        _G.CurrentTrack = nil
    end
    
    local player = game.Players.LocalPlayer
    local character = player.Character
    if character then
        local humanoid = character:FindFirstChild("Humanoid")
        if humanoid then
            local animator = humanoid:FindFirstChild("Animator")
            if animator then
                for _, track in pairs(animator:GetPlayingAnimationTracks()) do
                    if track.Animation then
                        local animId = track.Animation.AnimationId
                        if animId == "rbxassetid://70883871260184" or animId == "rbxassetid://3695333486" then
                            pcall(function()
                                track:Stop()
                            end)
                        end
                    end
                end
            end
        end
    end
end

TabNuke:AddToggle({
    Name = "Skybox",
    Default = _G.SkyboxActive or false,
    Callback = function(value)
        _G.SkyboxActive = value
        
        if value then
            local player = game.Players.LocalPlayer
            local character = player.Character
            
            if character then
                local humanoid = character:FindFirstChildOfClass("Humanoid")
                if humanoid then
                    local description = humanoid:GetAppliedDescription()
                    
                    _G.savedBodyParts = {
                        Torso = description.Torso,
                        RightArm = description.RightArm,
                        LeftArm = description.LeftArm,
                        RightLeg = description.RightLeg,
                        LeftLeg = description.LeftLeg,
                        Head = description.Head
                    }
                    
                    task.wait(0.2)
                    
                    local yourBody = {
                        [1] = 100839513065432,
                        [2] = nil,
                        [3] = nil,
                        [4] = nil,
                        [5] = nil,
                        [6] = nil
                    }
                    
                    local args = {
                        [1] = yourBody
                    }
                    
                    pcall(function()
                        game:GetService("ReplicatedStorage").Remotes.ChangeCharacterBody:InvokeServer(unpack(args))
                    end)
                    
                    task.wait(0.3)
                    
                    local newAnim = Instance.new("Animation")
                    newAnim.AnimationId = "rbxassetid://70883871260184"
                    
                    _G.CurrentTrack = humanoid:LoadAnimation(newAnim)
                    _G.CurrentTrack.Priority = Enum.AnimationPriority.Action4
                    _G.CurrentTrack:Play(0.1, 1, 0.01)
                    
                    task.wait(0.5)
                    
                    local PlankingId = "rbxassetid://3695333486"
                    local plankAnim = Instance.new("Animation")
                    plankAnim.AnimationId = PlankingId
                    _G.RigidTrack = humanoid:LoadAnimation(plankAnim)
                    _G.RigidTrack.Priority = Enum.AnimationPriority.Movement
                    _G.RigidTrack:Play(0.1, 1, 0)
                end
            end
        else
            stopSkyboxAnimations()
            
            task.wait(0.2)
            
            if next(_G.savedBodyParts) then
                local player = game.Players.LocalPlayer
                local character = player.Character
                
                if character then
                    local humanoid = character:FindFirstChildOfClass("Humanoid")
                    if humanoid then
                        local restoreBody = {
                            [1] = _G.savedBodyParts.Torso,
                            [2] = _G.savedBodyParts.RightArm,
                            [3] = _G.savedBodyParts.LeftArm,
                            [4] = _G.savedBodyParts.RightLeg,
                            [5] = _G.savedBodyParts.LeftLeg,
                            [6] = _G.savedBodyParts.Head
                        }
                        
                        local args = {
                            [1] = restoreBody
                        }
                        
                        pcall(function()
                            game:GetService("ReplicatedStorage").Remotes.ChangeCharacterBody:InvokeServer(unpack(args))
                        end)
                        
                        _G.savedBodyParts = {}
                    end
                end
            end
        end
    end
})

local PlayerTab = Window:MakeTab({
    Title = "Player",
    Icon = "rbxassetid://17132521951"
})

PlayerTab:AddSection({ "Movimentos" })

PlayerTab:AddSlider({
    Name = "WalkSpeed",
    Min = 16,
    Max = 500,
    Default = humanoid.WalkSpeed,
    Callback = function(v)
        humanoid.WalkSpeed = v
    end
})

PlayerTab:AddSlider({
    Name = "JumpPower",
    Min = 50,
    Max = 500,
    Default = humanoid.JumpPower,
    Callback = function(v)
        humanoid.JumpPower = v
    end
})

PlayerTab:AddSlider({
    Name = "Gravity",
    Min = 10,
    Max = 500,
    Default = Workspace.Gravity,
    Callback = function(v)
        Workspace.Gravity = v
    end
})

PlayerTab:AddButton({
    Name = "Reset Player Stats",
    Callback = function()
        humanoid.WalkSpeed = 16
        humanoid.JumpPower = 50
        Workspace.Gravity = 196.2
    end
})

local spinning = false
local spinSpeed = 50

PlayerTab:AddSection({ "Spin" })

PlayerTab:AddToggle({
    Name = "Spin",
    Default = false,
    Callback = function(v)
        spinning = v
    end
})

PlayerTab:AddSlider({
    Name = "Spin Speed",
    Min = 1,
    Max = 1000,
    Default = spinSpeed,
    Callback = function(v)
        spinSpeed = v
    end
})

RunService.RenderStepped:Connect(function(dt)
    if spinning and hrp then
        hrp.CFrame *= CFrame.Angles(0, math.rad(spinSpeed * dt), 0)
    end
end)

local noclip = false

PlayerTab:AddToggle({
    Name = "Noclip",
    Default = false,
    Callback = function(v)
        noclip = v
    end
})

RunService.Stepped:Connect(function()
    if noclip and character then
        for _, v in ipairs(character:GetDescendants()) do
            if v:IsA("BasePart") then
                v.CanCollide = false
            end
        end
    end
end)

local infJump = false

PlayerTab:AddToggle({
    Name = "Infinite Jump",
    Default = false,
    Callback = function(v)
        infJump = v
    end
})

UserInputService.JumpRequest:Connect(function()
    if infJump and humanoid then
        humanoid:ChangeState(Enum.HumanoidStateType.Jumping)
    end
end)

local RGBTab = Window:MakeTab({
    Title = "RGB",
    Icon = "rbxassetid://97889814027474"
})

RGBTab:AddSection({ "RGB AREA" })

local rgbSpeed = 3

RGBTab:AddTextBox({
    Name = "RGB Speed",
    Desc = "Choose an RGB speed",
    Default = tostring(rgbSpeed),
    TextDisappear = false,
    Callback = function(v)
        local n = tonumber(v)
        if n and n > 0 then
            rgbSpeed = n
        end
    end
})

local function startRGBLoop(flagFunc, actionFunc, delayTime)
    task.spawn(function()
        while flagFunc() do
            local color = Color3.fromHSV((tick() * rgbSpeed % 5) / 5, 1, 1)
            pcall(function()
                actionFunc(color)
            end)
            task.wait(delayTime)
        end
    end)
end

local rgbNome = false
local rgbBio = false
local rgbCasa = false
local rgbCarro = false

RGBTab:AddToggle({
    Name = "RGB Name",
    Desc = "RGB Name",
    Default = false,
    Callback = function(v)
        rgbNome = v
        if v then
            startRGBLoop(function() return rgbNome end, function(color)
                RE["1RPNam1eColo1r"]:FireServer("PickingRPNameColor", color)
            end, 0.03)
        end
    end
})

RGBTab:AddToggle({
    Name = "Bio RGB",
    Desc = "Bio RGB",
    Default = false,
    Callback = function(v)
        rgbBio = v
        if v then
            startRGBLoop(function() return rgbBio end, function(color)
                RE["1RPNam1eColo1r"]:FireServer("PickingRPBioColor", color)
            end, 0.03)
        end
    end
})

RGBTab:AddToggle({
    Name = "House RGB",
    Default = false,
    Callback = function(v)
        rgbCasa = v
        if v then
            startRGBLoop(function() return rgbCasa end, function(color)
                RE["1Player1sHous1e"]:FireServer("ColorPickHouse", color)
            end, 0.1)
        end
    end
})

RGBTab:AddToggle({
    Name = "Carro RGB",
    Desc = " Carro RGB",
    Default = false,
    Callback = function(v)
        rgbCarro = v
        if v then
            startRGBLoop(function() return rgbCarro end, function(color)
                RE["1Player1sCa1r"]:FireServer("PickingCarColor", color)
            end, 0.05)
        end
    end
})

local CarTab = Window:MakeTab({"Vehicle", "car"})

CarTab:AddSection("Decal Pneu")

local CurrentDecal = ""
local CurrentVehicleUUID = nil

local function ApplyDecal(decalId)
    if not CurrentVehicleUUID then return end
    
    local formattedDecal = "http://www.roblox.com/asset/?id=" .. decalId
    
    pcall(function()
        local Remote = game:GetService("ReplicatedStorage").Remotes.SuspensionHeightChanged
        firesignal(Remote.OnClientEvent, CurrentVehicleUUID)
        
        game:GetService("ReplicatedStorage").Remotes.ApplyStateToVehicle:InvokeServer(
            CurrentVehicleUUID,
            {
                ["Lights"] = {
                    ["hazardsActive"] = false,
                    ["lightsOn"] = false,
                },
                ["IsLocked"] = false,
                ["Appearance"] = {
                    ["IsSmoking"] = false,
                    ["SuspensionHeight"] = 1.1,
                    ["BabyCarSeatInstalledNumber"] = 0,
                    ["IsOnFire"] = false,
                    ["WheelDecal"] = formattedDecal,
                },
                ["Performance"] = {
                    ["Turbo"] = 0,
                    ["MaxSpeed"] = 25,
                    ["DriftStrength"] = 1,
                },
                ["Owner"] = game:GetService("Players").LocalPlayer,
            }
        )
    end)
end

game:GetService("ReplicatedStorage").Remotes.PlayerSpawnedVehicle.OnClientEvent:Connect(function(data)
    if data and data.uuid then
        CurrentVehicleUUID = data.uuid
    end
end)

CarTab:AddTextBox({
    Name = "Decal",
    Description = "ID do decal",
    Default = "",
    PlaceholderText = "Quantum",
    ClearText = false,
    Callback = function(text)
        if text and text:gsub(" ", ""):len() > 0 then
            local cleanId = text:match("%d+")
            if cleanId then
                CurrentDecal = cleanId
            end
        end
    end
})

CarTab:AddButton({
    Name = "Apply",
    Callback = function()
        if CurrentDecal and CurrentDecal:len() > 0 then
            ApplyDecal(CurrentDecal)
        end
    end
})

local spammingHeadLights = false
local spammingHazardLights = false
local spammingHorn = false

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local function spamHeadLights()
    while spammingHeadLights do
        ReplicatedStorage.Remotes.ToggleHeadLights:InvokeServer()
        wait(0.1)
    end
end

local function spamHazardLights()
    while spammingHazardLights do
        ReplicatedStorage.Remotes.ToggleHazardLights:InvokeServer()
        wait(0.1)
    end
end

local function spamPlayHorn()
    while spammingHorn do
        ReplicatedStorage.Remotes.PlayHorn:InvokeServer()
        wait(0.1)
    end
end

CarTab:AddSection({ "Spams" })

CarTab:AddToggle({
    Name = "Spam HeadLights",
    Default = false,
    Callback = function(value)
        spammingHeadLights = value
        if spammingHeadLights then
            spawn(spamHeadLights)
        else
            wait(0.2)
            ReplicatedStorage.Remotes.ToggleHeadLights:InvokeServer()
        end
    end
})

CarTab:AddToggle({
    Name = "Spam HazardLights",
    Default = false,
    Callback = function(value)
        spammingHazardLights = value
        if spammingHazardLights then
            spawn(spamHazardLights)
        else
            wait(0.2)
            ReplicatedStorage.Remotes.ToggleHazardLights:InvokeServer()
        end
    end
})

CarTab:AddToggle({
    Name = "Spam Horn",
    Default = false,
    Callback = function(value)
        spammingHorn = value
        if spammingHorn then
            spawn(spamPlayHorn)
        else
            ReplicatedStorage.Remotes.StopHorn:InvokeServer()
        end
    end
})

CarTab:AddSection({ "Speed Car & Turbo" })

local speedValue = 200
local turboValue = 11.3

local function getAllCars()
    local cars = {}
    if workspace.Vehicles then
        for _, vehicle in pairs(workspace.Vehicles:GetChildren()) do
            if vehicle:FindFirstChild("Seats") and vehicle.Seats:FindFirstChild("VehicleSeat") then
                table.insert(cars, vehicle)
            end
        end
    end
    return cars
end

local function applyToAllCars(valueType, value)
    local cars = getAllCars()
    local carsModified = 0
    
    if #cars == 0 then
        return
    end
    
    for _, vehicle in pairs(cars) do
        local vehicleSeat = vehicle.Seats.VehicleSeat
        
        local targetObj = vehicleSeat:FindFirstChild(valueType)
        
        if targetObj then
            if targetObj:IsA("NumberValue") then
                targetObj.Value = value
                carsModified = carsModified + 1
            elseif targetObj:IsA("IntValue") then
                targetObj.Value = value
                carsModified = carsModified + 1
            elseif targetObj:IsA("StringValue") then
                targetObj.Value = tostring(value)
                carsModified = carsModified + 1
            else
                pcall(function()
                    targetObj.Value = value
                    carsModified = carsModified + 1
                end)
            end
        else
            local success = pcall(function()
                if valueType == "MaxSpeed" then
                    vehicleSeat.MaxSpeed = value
                elseif valueType == "Turbo" then
                    vehicleSeat.Turbo = value
                end
                carsModified = carsModified + 1
            end)
        end
    end
end

CarTab:AddTextBox({
    Name = "Max Speed",
    Description = "Enter the maximum speed value",
    PlaceholderText = "200",
    Callback = function(Value)
        local numValue = tonumber(Value)
        if numValue then
            speedValue = numValue
        end
    end
})

CarTab:AddTextBox({
    Name = "Turbo Power",
    Description = "Enter the turbo value",
    PlaceholderText = "11.3",
    Callback = function(Value)
        local numValue = tonumber(Value)
        if numValue then
            turboValue = numValue
        end
    end
})

CarTab:AddButton({
    Name = "Apply Speed",
    Description = "Applies speed to all cars",
    Callback = function()
        applyToAllCars("MaxSpeed", speedValue)
    end
})

CarTab:AddButton({
    Name = "Apply Turbo",
    Description = "Applies turbo to all cars",
    Callback = function()
        applyToAllCars("Turbo", turboValue)
    end
})

local RGBSection = CarTab:AddSection({"Car RGB"})

CarTab:AddToggle({
    Name = "Car RGB",
    Default = false,
    Callback = function(state)
        isColorChanging = state
        if isColorChanging then
            colorChangeCoroutine = coroutine.create(changeCarColor)
            coroutine.resume(colorChangeCoroutine)
        end
    end
})


_G.hubCarregando = true
_G.togglesInicializadas = {}

spawn(function()

    local ReplicatedStorage = game:GetService("ReplicatedStorage")
    local Remotes = ReplicatedStorage:WaitForChild("Remotes", 10)
    
    if Remotes then
        local ResetRemote = Remotes:WaitForChild("ResetCharacterAppearance", 10)
        
        if ResetRemote then

            local ResetOriginal = ResetRemote.FireServer
            ResetRemote.FireServer = function(...)
                if _G.hubCarregando then
                    return -- Bloqueia reset durante carregamento
                end
                return ResetOriginal(...)
            end
        end
    end
    

    wait(3)
    _G.hubCarregando = false
end)

local Tab = Window:MakeTab({"Avatar", "rbxassetid://10734952036"})

Tab:AddSection({ Name = "Copiar Skin" })

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Remotes = ReplicatedStorage:WaitForChild("Remotes")

local LocalPlayer = Players.LocalPlayer
local selectedPlayerName = nil


local function getPlayerList()
    local PlayerNames = {}
    for _, player in ipairs(Players:GetPlayers()) do
        if player.Name ~= LocalPlayer.Name then
            table.insert(PlayerNames, player.Name)
        end
    end
    return PlayerNames
end

local killDropdown = Tab:AddDropdown({
    Name = "Select Player",
    Options = getPlayerList(),
    Default = "", -- Estado inicial empty (mostra "..." ou equivalente)
    Callback = function(value)
        selectedPlayerName = value
        QUANTUM_ENV.Target = value
        print("Selected player: " .. tostring(value))
    end
})

local function UpdateDropdown()
    local tablePlayers = Players:GetPlayers()
    local newPlayers = {}
    if killDropdown then
        for _, player in ipairs(tablePlayers) do
            if player.Name ~= LocalPlayer.Name then
                table.insert(newPlayers, player.Name)
            end
        end
        killDropdown:Set(newPlayers)

        selectedPlayerName = nil
        QUANTUM_ENV.Target = nil
        killDropdown:SetValue("") -- Set the dropdown to empty ("..." or equivalent)
        print("Player list updated: ", table.concat(newPlayers, ", "))
        if #newPlayers == 0 then
            print("No players available (except you).")
        end
    else
        print("Error: Dropdown not found.")
    end
end


Players.PlayerAdded:Connect(UpdateDropdown)
Players.PlayerRemoving:Connect(UpdateDropdown)


Tab:AddButton({
    Name = "Refresh Player List",
    Callback = function()
        local tablePlayers = Players:GetPlayers()
        local newPlayers = {}
        if killDropdown then
            for _, player in ipairs(tablePlayers) do
                if player.Name ~= LocalPlayer.Name then
                    table.insert(newPlayers, player.Name)
                end
            end
            killDropdown:Set(newPlayers)
            selectedPlayerName = nil
            QUANTUM_ENV.Target = nil
            killDropdown:SetValue("") -- Set the dropdown to empty ("..." or equivalent)
            print("Player list manually updated: ", table.concat(newPlayers, ", "))
            print("Selection reset when refreshing the list.")
            if #newPlayers == 0 then
                print("No players available (except you).")
            end
        else
            print("Error: Dropdown not found.")
        end
    end
})

Tab:AddButton({
    Name = "Copiar Avatar",
    Callback = function()
        if not Target then return end

        local LP = Players.LocalPlayer
        local LChar = LP.Character
        local TPlayer = Players:FindFirstChild(Target)

        if TPlayer and TPlayer.Character then
            local LHumanoid = LChar and LChar:FindFirstChildOfClass("Humanoid")
            local THumanoid = TPlayer.Character:FindFirstChildOfClass("Humanoid")

            if LHumanoid and THumanoid then
                -- RESETAR LOCALPLAYER
                local LDesc = LHumanoid:GetAppliedDescription()

                -- Remove current accessories, clothes, and face
                for _, acc in ipairs(LDesc:GetAccessories(true)) do
                    if acc.AssetId and tonumber(acc.AssetId) then
                        Remotes.Wear:InvokeServer(tonumber(acc.AssetId))
                        task.wait(0.2)
                    end
                end

                if tonumber(LDesc.Shirt) then
                    Remotes.Wear:InvokeServer(tonumber(LDesc.Shirt))
                    task.wait(0.2)
                end

                if tonumber(LDesc.Pants) then
                    Remotes.Wear:InvokeServer(tonumber(LDesc.Pants))
                    task.wait(0.2)
                end

                if tonumber(LDesc.Face) then
                    Remotes.Wear:InvokeServer(tonumber(LDesc.Face))
                    task.wait(0.2)
                end


                local PDesc = THumanoid:GetAppliedDescription()


                local argsBody = {
                    [1] = {
                        [1] = PDesc.Torso,
                        [2] = PDesc.RightArm,
                        [3] = PDesc.LeftArm,
                        [4] = PDesc.RightLeg,
                        [5] = PDesc.LeftLeg,
                        [6] = PDesc.Head
                    }
                }
                Remotes.ChangeCharacterBody:InvokeServer(unpack(argsBody))
                task.wait(0.5)

                if tonumber(PDesc.Shirt) then
                    Remotes.Wear:InvokeServer(tonumber(PDesc.Shirt))
                    task.wait(0.3)
                end

                if tonumber(PDesc.Pants) then
                    Remotes.Wear:InvokeServer(tonumber(PDesc.Pants))
                    task.wait(0.3)
                end

                if tonumber(PDesc.Face) then
                    Remotes.Wear:InvokeServer(tonumber(PDesc.Face))
                    task.wait(0.3)
                end

                for _, v in ipairs(PDesc:GetAccessories(true)) do
                    if v.AssetId and tonumber(v.AssetId) then
                        Remotes.Wear:InvokeServer(tonumber(v.AssetId))
                        task.wait(0.3)
                    end
                end

                local SkinColor = TPlayer.Character:FindFirstChild("Body Colors")
                if SkinColor then
                    Remotes.ChangeBodyColor:FireServer(tostring(SkinColor.HeadColor))
                    task.wait(0.3)
                end

                if tonumber(PDesc.IdleAnimation) then
                    Remotes.Wear:InvokeServer(tonumber(PDesc.IdleAnimation))
                    task.wait(0.3)
                end


                local Bag = TPlayer:FindFirstChild("PlayersBag")
                if Bag then
                    if Bag:FindFirstChild("RPName") and Bag.RPName.Value ~= "" then
                        Remotes.RPNameText:FireServer("RolePlayName", Bag.RPName.Value)
                        task.wait(0.3)
                    end
                    if Bag:FindFirstChild("RPBio") and Bag.RPBio.Value ~= "" then
                        Remotes.RPNameText:FireServer("RolePlayBio", Bag.RPBio.Value)
                        task.wait(0.3)
                    end
                    if Bag:FindFirstChild("RPNameColor") then
                        Remotes.RPNameColor:FireServer("PickingRPNameColor", Bag.RPNameColor.Value)
                        task.wait(0.3)
                    end
                    if Bag:FindFirstChild("RPBioColor") then
                        Remotes.RPNameColor:FireServer("PickingRPBioColor", Bag.RPBioColor.Value)
                        task.wait(0.3)
                    end
                end
            end
        end
    end
})

Tab:AddSection({ "Body Parts:" })


_G.selectedParts = {
    Torso = nil,
    BracoDireito = nil,
    BracoEsquerdo = nil,
    PernaDireita = nil,
    PernaEsquerda = nil,
    Cabeca = nil
}


Tab:AddTextBox({
    Name = "Torso",
    Description = "ID do Torso",
    PlaceholderText = "Quantum",
    TextSize = 16,
    FontSize = 16,
    Callback = function(Value)
        if Value == "" then
            _G.selectedParts.Torso = nil
            print("Torso: empty")
        else
            local id = tonumber(Value) or 0
            _G.selectedParts.Torso = id
            print("Torso: " .. id)
        end
    end
})


Tab:AddTextBox({
    Name = "Right Arm",
    Description = "ID do Right Arm",
    PlaceholderText = "Quantum",
    TextSize = 16,
    FontSize = 16,
    Callback = function(Value)
        if Value == "" then
            _G.selectedParts.BracoDireito = nil
            print("Right Arm: empty")
        else
            local id = tonumber(Value) or 0
            _G.selectedParts.BracoDireito = id
            print("Right Arm: " .. id)
        end
    end
})


Tab:AddTextBox({
    Name = "Left Arm",
    Description = "ID do Left Arm",
    PlaceholderText = "Quantum",
    TextSize = 16,
    FontSize = 16,
    Callback = function(Value)
        if Value == "" then
            _G.selectedParts.BracoEsquerdo = nil
            print("Left Arm: empty")
        else
            local id = tonumber(Value) or 0
            _G.selectedParts.BracoEsquerdo = id
            print("Left Arm: " .. id)
        end
    end
})


Tab:AddTextBox({
    Name = "Right Leg",
    Description = "ID da Right Leg",
    PlaceholderText = "Quantum",
    TextSize = 16,
    FontSize = 16,
    Callback = function(Value)
        if Value == "" then
            _G.selectedParts.PernaDireita = nil
            print("Right Leg: empty")
        else
            local id = tonumber(Value) or 0
            _G.selectedParts.PernaDireita = id
            print("Right Leg: " .. id)
        end
    end
})


Tab:AddTextBox({
    Name = "Left Leg",
    Description = "ID da Left Leg",
    PlaceholderText = "Quantum",
    TextSize = 16,
    FontSize = 16,
    Callback = function(Value)
        if Value == "" then
            _G.selectedParts.PernaEsquerda = nil
            print("Left Leg: empty")
        else
            local id = tonumber(Value) or 0
            _G.selectedParts.PernaEsquerda = id
            print("Left Leg: " .. id)
        end
    end
})

Tab:AddTextBox({
    Name = "Head",
    Description = "ID da Head",
    PlaceholderText = "Quantum",
    TextSize = 16,
    FontSize = 16,
    Callback = function(Value)
        if Value == "" then
            _G.selectedParts.Cabeca = nil
            print("Head: empty")
        else
            local id = tonumber(Value) or 0
            _G.selectedParts.Cabeca = id
            print("Head: " .. id)
        end
    end
})

Tab:AddSection({ "Load Body Parts:" })


_G.parteSelecionada = "Torso"


Tab:AddDropdown({
    Name = "Select Body Part",
    Description = "Choose which body part to equip",
    Default = "Torso",
    Options = {"Torso", "Right Arm", "Left Arm", "Right Leg", "Left Leg", "Head"},
    Callback = function(Value)
        _G.parteSelecionada = Value
        print("Selected body part: " .. Value)
    end
})


Tab:AddButton({
    Name = "Equip Selected Body Part",
    Description = "Equips only the body part selected in the dropdown",
    Callback = function()
        local args = {
            [1] = {
                [1] = 0, -- Torso
                [2] = 0, -- Right Arm
                [3] = 0, -- Left Arm
                [4] = 0, -- Right Leg
                [5] = 0, -- Left Leg
                [6] = 0  -- Head
            }
        }
        
        if _G.parteSelecionada == "Torso" and _G.selectedParts.Torso then
            args[1][1] = _G.selectedParts.Torso
            print("Equipando Torso: " .. _G.selectedParts.Torso)
        elseif _G.parteSelecionada == "Right Arm" and _G.selectedParts.BracoDireito then
            args[1][2] = _G.selectedParts.BracoDireito
            print("Equipando Right Arm: " .. _G.selectedParts.BracoDireito)
        elseif _G.parteSelecionada == "Left Arm" and _G.selectedParts.BracoEsquerdo then
            args[1][3] = _G.selectedParts.BracoEsquerdo
            print("Equipando Left Arm: " .. _G.selectedParts.BracoEsquerdo)
        elseif _G.parteSelecionada == "Right Leg" and _G.selectedParts.PernaDireita then
            args[1][4] = _G.selectedParts.PernaDireita
            print("Equipando Right Leg: " .. _G.selectedParts.PernaDireita)
        elseif _G.parteSelecionada == "Left Leg" and _G.selectedParts.PernaEsquerda then
            args[1][5] = _G.selectedParts.PernaEsquerda
            print("Equipando Left Leg: " .. _G.selectedParts.PernaEsquerda)
        elseif _G.parteSelecionada == "Head" and _G.selectedParts.Cabeca then
            args[1][6] = _G.selectedParts.Cabeca
            print("Equipando Head: " .. _G.selectedParts.Cabeca)
        else
            print("Error: " .. _G.parteSelecionada .. " is empty! Enter an ID first.")
            return
        end
        
        pcall(function()
            game:GetService("ReplicatedStorage").Remotes.ChangeCharacterBody:InvokeServer(unpack(args))
        end)
    end
})

Tab:AddButton({
    Name = "Load All Body Parts",
    Description = "Equips all entered body parts at once",
    Callback = function()

        local temAlgumaParteSelecionada = _G.selectedParts.Torso or _G.selectdParts.BracoDireito or 
                                         _G.selectedParts.BracoEsquerdo or _G.selectedParts.PernaDireita or 
                                         _G.selectedParts.PernaEsquerda or _G.selectedParts.Cabeca
        
        if not temAlgumaParteSelecionada then
            print("Error: No body parts selected! Enter at least one ID.")
            return
        end
        
        local args = {
            [1] = {
                [1] = _G.selectedParts.Torso or 0,
                [2] = _G.selectedParts.BracoDireito or 0,
                [3] = _G.selectedParts.BracoEsquerdo or 0,
                [4] = _G.selectedParts.PernaDireita or 0,
                [5] = _G.selectedParts.PernaEsquerda or 0,
                [6] = _G.selectedParts.Cabeca or 0
            }
        }
        
        if _G.selectedParts.Torso then print("Torso: " .. _G.selectedParts.Torso) end
        if _G.selectedParts.BracoDireito then print("Right Arm: " .. _G.selectedParts.BracoDireito) end
        if _G.selectedParts.BracoEsquerdo then print("Left Arm: " .. _G.selectedParts.BracoEsquerdo) end
        if _G.selectedParts.PernaDireita then print("Right Leg: " .. _G.selectedParts.PernaDireita) end
        if _G.selectedParts.PernaEsquerda then print("Left Leg: " .. _G.selectedParts.PernaEsquerda) end
        if _G.selectedParts.Cabeca then print("Head: " .. _G.selectedParts.Cabeca) end
        
        pcall(function()
            game:GetService("ReplicatedStorage").Remotes.ChangeCharacterBody:InvokeServer(unpack(args))
        end)
    end
})

Tab:AddSection({ "Other:" })


Tab:AddButton({
    Name = "Reset Character",
    Description = "Fully resets your character",
    Callback = function()
        pcall(function()
            game:GetService("ReplicatedStorage").Remotes.ResetCharacterAppearance:FireServer()
        end)
        print("Character fully reset!")
    end
})



Tab:AddSection({ "FE:" })


Tab:AddDropdown({
    Name = "Fire Colors",
    Description = "Select the <font color='rgb(255, 100, 100)'>Fire Color</font>",
    Options = {"White", "Orange", "Green", "Blue", "Purple", "Black"},
    Default = "White",
    Flag = "fire_color_dropdown",
    Callback = function(Value)
        -- Table containing the colors and their respective IDs and codes
        local fireColors = {
            ["White"] = {
                id = "18637074370",
                code = "030FireWhite"
            },
            ["Orange"] = {
                id = "18637025451", 
                code = "031FireOrange"
            },
            ["Green"] = {
                id = "18637078598",
                code = "032FireGreen"
            },
            ["Blue"] = {
                id = "18637076370",
                code = "033FireBlue"
            },
            ["Purple"] = {
                id = "18637070174",
                code = "034FirePurple"
            },
            ["Black"] = {
                id = "18637072603",
                code = "035FireBlack"
            }
        }
        
        _G.selectedColor = Value
        print("Selected color: " .. Value)
    end
})


Tab:AddButton({
    Name = "Equip Fire Color",
    Callback = function()
        -- Table containing the colors and their respective IDs and codes
        local fireColors = {
            ["White"] = {
                id = "18637074370",
                code = "030FireWhite"
            },
            ["Orange"] = {
                id = "18637025451", 
                code = "031FireOrange"
            },
            ["Green"] = {
                id = "18637078598",
                code = "032FireGreen"
            },
            ["Blue"] = {
                id = "18637076370",
                code = "033FireBlue"
            },
            ["Purple"] = {
                id = "18637070174",
                code = "034FirePurple"
            },
            ["Black"] = {
                id = "18637072603",
                code = "035FireBlack"
            }
        }
        
        local selectedColor = _G.selectedColor or "White"
        
        if selectedColor and fireColors[selectedColor] then
            local colorData = fireColors[selectedColor]
            
            local args = {
                [1] = colorData.id,
                [2] = colorData.code
            }
            
            -- Apply the emitter with the selected color
            game:GetService("ReplicatedStorage").Remotes.ApplyEmmiter:InvokeServer(unpack(args))
            
            print("Equipped: " .. selectedColor .. " Fire")
        else
            warn("Error: Color not found!")
        end
    end
})


Tab:AddDropdown({
    Name = "Smoke Colors",
    Description = "Select the <font color='rgb(150, 150, 150)'>Smoke Color</font>",
    Options = {"White", "Yellow", "Orange", "Green", "Blue", "Purple", "Red", "Black"},
    Default = "White",
    Flag = "smoke_color_dropdown",
    Callback = function(Value)
        -- Table containing smoke colors and their respective IDs and codes
        local smokeColors = {
            ["White"] = {
                id = "18637791748",
                code = "080SmokeWhite"
            },
            ["Yellow"] = {
                id = "18637800482",
                code = "081SmokeYellow"
            },
            ["Orange"] = {
                id = "18637793920",
                code = "082SmokeOrange"
            },
            ["Green"] = {
                id = "18637789299",
                code = "083SmokeGreen"
            },
            ["Blue"] = {
                id = "18637803021",
                code = "084SmokeBlue"
            },
            ["Purple"] = {
                id = "18637813360",
                code = "085SmokePurple"
            },
            ["Red"] = {
                id = "18637796598",
                code = "086SmokeRed"
            },
            ["Black"] = {
                id = "18637798529",
                code = "087SmokeBlack"
            }
        }
        
        _G.selectedSmokeColor = Value
        print("Selected smoke color: " .. Value)
    end
})


Tab:AddButton({
    Name = "Equip Smoke Color",
    Callback = function()
        -- Table containing smoke colors and their respective IDs and codes
        local smokeColors = {
            ["White"] = {
                id = "18637791748",
                code = "080SmokeWhite"
            },
            ["Yellow"] = {
                id = "18637800482",
                code = "081SmokeYellow"
            },
            ["Orange"] = {
                id = "18637793920",
                code = "082SmokeOrange"
            },
            ["Green"] = {
                id = "18637789299",
                code = "083SmokeGreen"
            },
            ["Blue"] = {
                id = "18637803021",
                code = "084SmokeBlue"
            },
            ["Purple"] = {
                id = "18637813360",
                code = "085SmokePurple"
            },
            ["Red"] = {
                id = "18637796598",
                code = "086SmokeRed"
            },
            ["Black"] = {
                id = "18637798529",
                code = "087SmokeBlack"
            }
        }
        
        local selectedSmokeColor = _G.selectedSmokeColor or "White"
        
        if selectedSmokeColor and smokeColors[selectedSmokeColor] then
            local colorData = smokeColors[selectedSmokeColor]
            
            local args = {
                [1] = colorData.id,
                [2] = colorData.code
            }
            
            -- Apply the emitter with the selected smoke color
            game:GetService("ReplicatedStorage").Remotes.ApplyEmmiter:InvokeServer(unpack(args))
            
            print("Equipped: " .. selectedSmokeColor .. " Smoke")
        else
            warn("Error: Smoke color not found!")
        end
    end
})


if not _G.togglesInicializadas then
    _G.togglesInicializadas = {}
end

Tab:AddToggle({
    Name = "Small",
    Description = "",
    Default = false,
    Flag = "custom_body_toggle",
    Callback = function(Value)
        if not _G.togglesInicializadas["Small"] then
            _G.togglesInicializadas["Small"] = true
            return
        end
        
        local customBody = {
            [1] = 104157277410075,
            [2] = 86280536086607,
            [3] = 81974054542977,
            [4] = 74524984742501,
            [5] = 122626731952977,
            [6] = 134082579
        }
        
        if Value then
            local args = {[1] = customBody}
            game:GetService("ReplicatedStorage").Remotes.ChangeCharacterBody:InvokeServer(unpack(args))
        else
            game:GetService("ReplicatedStorage").Remotes.ResetCharacterAppearance:FireServer()
        end
    end
})

Tab:AddToggle({
    Name = "Giant Avatar",
    Description = "",
    Default = false,
    Flag = "custom_body_v2_toggle",
    Callback = function(Value)
        if not _G.togglesInicializadas["Giant"] then
            _G.togglesInicializadas["Giant"] = true
            return
        end
        
        local customBodyV2 = {
            [1] = 17713016036,
            [2] = 17713016151,
            [3] = 17713015861,
            [4] = 17713021340,
            [5] = 17713016191,
            [6] = 6340213
        }
        
        if Value then
            local args = {[1] = customBodyV2}
            game:GetService("ReplicatedStorage").Remotes.ChangeCharacterBody:InvokeServer(unpack(args))
        else
            game:GetService("ReplicatedStorage").Remotes.ResetCharacterAppearance:FireServer()
        end
    end
})


Tab:AddSection({"Roupas 3D"})

Tab:AddDropdown({
    Name = "3D Accessories",
    Description = "Select to equip",
    Default = nil,
    Options = {
        "La Vaca Saturno",
        "brainrot",
        "Galo",
        "Capivara",
        "Tigre",
        "Capivara",
        "Peixe",
        "Pepino Doidao",
        "Gato",
        "Rato",
        "Sei la KKKKOKK",
        "Pato Banana",
        "Fantasma",
        "Gato Lasanha",
        "Arvore",
        "Gato Cupcake",
        "Formiga",
        "KKKKKKKK",
        "Sherek Feiosa",
        "Frango",
        "Pinguin",
        "rato",
        "Minions",
        "Dinossauro",
        "Ovni",
        "Passaro Gordo",
        "Balao Cachorro",
        "Urso Pelucia",
        "Minecraft",
        "Fofuxo",
        "Sapo",
        "Bruxo",
        "Rato Grande",
        "Burro",
        "Nemo",
        "Careca desenho KKKKK",
        "Pinguin Mini",
        "Mini Sherek",
        "Owl",
        "Gato de Manga",
        "Tung Saur", 
        "Tralaleiro",
        "Monstro S.A",
        "Trenzinho",
        "Dino",
        "Pou idoso",
        "Coco/boxt@",
        "Coelho",
        "Hippopotamus",
        "Ratatui",
        "Galinha",
        "Pepa pig",
        "Pinguin",
        "Sid",
        "Puga grande",
        "CURSED SHREK",
        "Mosquito grande",
        "Noob Invertido",
        "Pato(a)",
        "Cachorro Chihuahua",
        "Gato sla",
        "Gato fei",
        "Inpostor",
        "Yellow Simon",
        "Blue Simon"
    },
    Callback = function(selected)
        local ReplicatedStorage = game:GetService("ReplicatedStorage")
        local StarterGui = game:GetService("StarterGui")
        
        local avatars = {
            ["La Vaca Saturno"] = 92598055945546,
            ["brainrot"] = 71509988068185,
            ["Galo"] = 134279966389194,
            ["Capivara"] = 123881270149502,
            ["Tigre"] = 119471161887334,
            ["Capivara"] = 70941023284215,
            ["Peixe"] = 100767254038825,
            ["Pepino Doidao"] = 140311949273388,
            ["Gato"] = 18863879460,
            ["Rato"] = 94426045122131,
            ["Sei la KKKKOKK"] = 130540554592449,
            ["Pato Banana"] = 101283140862013,
            ["Fantasma"] = 15294031319,
            ["Gato Lasanha"] = 80036937359835,
            ["Arvore"] = 91559013873343,
            ["Gato Cupcake"] = 134590778152934,
            ["Formiga"] = 117567910327875,
            ["KKKKKKKK"] = 126610774641341,
            ["Sherek Feiosa"] = 93929184789448,
            ["Frango"] = 12151793832,
            ["Pinguin"] = 94944293759578,
            ["rato"] = 115152504142706,
            ["Minions"] = 80206221835435,
            ["Dinossauro"] = 78418661102501,
            ["Ovni"] = 108699752030063,
            ["Passaro Gordo"] = 17850619237,
            ["Balao Cachorro"] = 87116547256834,
            ["Urso Pelucia"] = 130455255821318,
            ["Minecraft"] = 18161752527,
            ["Fofuxo"] = 13354344881,
            ["Sapo"] = 108623435649969,
            ["Bruxo"] = 18459833677,
            ["Rato Grande"] = 18843948073,
            ["Burro"] = 133145533787450,
            ["Nemo"] = 91530170242128,
            ["Careca desenho KKKKK"] = 114218821771642,
            ["Pinguin Mini"] = 140417314445581,
            ["Mini Sherek"] = 121680981245369,
            ["Owl"] = 16259522726,
            -- Avatares originais
            ["Gato de Manga"] = 124948425515124,
            ["Tung Saur"] = 117098257036480,
            ["Tralaleiro"] = 99459753608381,
            ["Monstro S.A"] = 123609977175226,
            ["Trenzinho"] = 80468697076178,
            ["Dino"] = 11941741105,
            ["Pou idoso"] = 15742966010,
            ["Coco/boxt@"] = 77013984520332,
            ["Coelho"] = 71797333686800,
            ["Hippopotamus"] = 73215892129281,
            ["Ratatui"] = 108557570415453,
            ["Galinha"] = 71251793812515,
            ["Pepa pig"] = 92979204778377,
            ["Sid"] = 87442757321244,
            ["Puga grande"] = 111436158728716,
            ["CURSED SHREK"] = 120960401202173,
            ["Mosquito grande"] = 108052868536435,
            ["Noob Invertido"] = 106596990206151,
            ["Pato(a)"] = 135132836238349,
            ["Cachorro Chihuahua"] = 18656467256,
            ["Gato sla"] = 18994959003,
            ["Gato fei"] = 77506186615650,
            ["Inpostor"] = 18234669337,
            ["Yellow Simon"] = 75183593514657,
            ["Blue Simon"] = 76155710249925
        }
        
        if avatars[selected] then
            pcall(function()
                local args = {avatars[selected]}
                ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Wear"):InvokeServer(unpack(args))
                StarterGui:SetCore("SendNotification", {
                    Title = "Avatar",
                    Text = "Avatar " .. selected .. " equipped!",
                    Duration = 3
                })
            end)
        end
    end
})

Tab:AddSection({"Avatar Editor"})

Tab:AddParagraph({
    Title = "Warning: Your avatar will be reset",
    Content = "The avatars below will completely replace your current character."
})

Tab:AddButton({
    Name = "Mini REPO",
    Description = "Custom Mini Avatar",
    Callback = function()
        local ReplicatedStorage = game:GetService("ReplicatedStorage")
        local StarterGui = game:GetService("StarterGui")
        
        pcall(function()
            local parts = {
                117101023704825,
                125767940563838,
                137301494386930,
                87357384184710,
                133391239416999,
                111818794467824
            }
            local args = {parts}
            ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("ChangeCharacterBody"):InvokeServer(unpack(args))
            StarterGui:SetCore("SendNotification", {
                Title = "Avatar",
                Text = "Mini REPO equipped!",
                Duration = 3
            })
        end)
    end
})

Tab:AddButton({
    Name = "Mini Stallion",
    Description = "Mini stallion avatar",
    Callback = function()
        local ReplicatedStorage = game:GetService("ReplicatedStorage")
        local StarterGui = game:GetService("StarterGui")
        
        pcall(function()
            local parts = {
                124355047456535,
                120507500641962,
                82273782655463,
                113625313757230,
                109182039511426,
                0
            }
            local args = {parts}
            ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("ChangeCharacterBody"):InvokeServer(unpack(args))
            StarterGui:SetCore("SendNotification", {
                Title = "Avatar",
                Text = "Mini Stallion equipped!",
                Duration = 3
            })
        end)
    end
})

Tab:AddButton({
    Name = "Stick",
    Description = "Avatar estilo palito",
    Callback = function()
        local ReplicatedStorage = game:GetService("ReplicatedStorage")
        local StarterGui = game:GetService("StarterGui")
        
        pcall(function()
            local parts = {
                14731384498,
                14731377938,
                14731377894,
                14731377875,
                14731377941,
                14731382899
            }
            local args = {parts}
            ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("ChangeCharacterBody"):InvokeServer(unpack(args))
            StarterGui:SetCore("SendNotification", {
                Title = "Avatar",
                Text = "Stick equipped!",
                Duration = 3
            })
        end)
    end
})

Tab:AddButton({
    Name = "Chunky-Bug",
    Description = "Avatar estilo bug",
    Callback = function()
        local ReplicatedStorage = game:GetService("ReplicatedStorage")
        local StarterGui = game:GetService("StarterGui")
        
        pcall(function()
            local parts = {
                15527827600,
                15527827578,
                15527831669,
                15527836067,
                15527827184,
                15527827599
            }
            local args = {parts}
            ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("ChangeCharacterBody"):InvokeServer(unpack(args))
            StarterGui:SetCore("SendNotification", {
                Title = "Avatar",
                Text = "Chunky-Bug equipped!",
                Duration = 3
            })
        end)
    end
})

Tab:AddButton({
    Name = "Cursed-Spider",
    Description = "Cursed spider avatar",
    Callback = function()
        local ReplicatedStorage = game:GetService("ReplicatedStorage")
        local StarterGui = game:GetService("StarterGui")
        
        pcall(function()
            local parts = {
                134555168634906,
                100269043793774,
                125607053187319,
                122504853343598,
                95907982259204,
                91289185840375
            }
            local args = {parts}
            ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("ChangeCharacterBody"):InvokeServer(unpack(args))
            StarterGui:SetCore("SendNotification", {
                Title = "Avatar",
                Text = "Cursed-Spider equipped!",
                Duration = 3
            })
        end)
    end
})

Tab:AddButton({
    Name = "Possessed-Horror",
    Description = "Possessed horror avatar",
    Callback = function()
        local ReplicatedStorage = game:GetService("ReplicatedStorage")
        local StarterGui = game:GetService("StarterGui")
        
        pcall(function()
            local parts = {
                122800511983371,
                132465361516275,
                125155800236527,
                83070163355072,
                102906187256945,
                78311422507297
            }
            local args = {parts}
            ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("ChangeCharacterBody"):InvokeServer(unpack(args))
            StarterGui:SetCore("SendNotification", {
                Title = "Avatar",
                Text = "Possessed-Horror equipped!",
                Duration = 3
            })
        end)
    end
})

local Section = Tab:AddSection({
    Name = "Equip Bodies"
})

local ReplicatedStorage = game:GetService("ReplicatedStorage")

Tab:AddButton({
    Name = "Dwarf 1",
    Description = "By N0T_Z0RO100",
    Callback = function()
        local ChangeCharacterBody = ReplicatedStorage.Remotes.ChangeCharacterBody
        local partesSelecionadas = {
            101678129797722,
            74948603903648,
            114267907635155,
            101387518276175,
            100840538291335,
            0
        }
        ChangeCharacterBody:InvokeServer(partesSelecionadas)
    end
})

local ReplicatedStorage = game:GetService("ReplicatedStorage")

Tab:AddButton({
    Name = "Mulher Fina",
    Description = "By N0T_Z0RO100",
    Callback = function()
        local ChangeCharacterBody = ReplicatedStorage.Remotes.ChangeCharacterBody
        local partesSelecionadas = {
            75159926897589,
            76683091425509,
            14567282030,
            14567281990,
            14874108946,
            0
        }
        ChangeCharacterBody:InvokeServer(partesSelecionadas)
    end
})

local ReplicatedStorage = game:GetService("ReplicatedStorage")

Tab:AddButton({
    Name = "Mulher fina 2",
    Description = "By N0T_Z0RO100",
    Callback = function()
        local ChangeCharacterBody = ReplicatedStorage.Remotes.ChangeCharacterBody
        local partesSelecionadas = {
            97119075795691,
            72699005696177,
            122027795919157,
            80393546275035,
            125637672664513,
            0
        }
        ChangeCharacterBody:InvokeServer(partesSelecionadas)
    end
})

local ReplicatedStorage = game:GetService("ReplicatedStorage")

Tab:AddButton({
    Name = "Dwarf 2",
    Description = "By N0T_Z0RO100",
    Callback = function()
        local ChangeCharacterBody = ReplicatedStorage.Remotes.ChangeCharacterBody
        local partesSelecionadas = {
            14579958702,
            14583777042,
            14583777007,
            14579959249,
            14579963667,
            0
        }
        ChangeCharacterBody:InvokeServer(partesSelecionadas)
    end
})

local ReplicatedStorage = game:GetService("ReplicatedStorage")

Tab:AddButton({
    Name = "Bombado",
    Description = "By N0T_Z0RO100",
    Callback = function()
        local ChangeCharacterBody = ReplicatedStorage.Remotes.ChangeCharacterBody
        local partesSelecionadas = {
            121532625082697,
        119216187383922,
        121634444400488,
        100229264383618,
        126161096503611,
        0
        }
        ChangeCharacterBody:InvokeServer(partesSelecionadas)
    end
})

local ReplicatedStorage = game:GetService("ReplicatedStorage")

Tab:AddButton({
    Name = "Gordin",
    Description = "By N0T_Z0RO100",
    Callback = function()
        local ChangeCharacterBody = ReplicatedStorage.Remotes.ChangeCharacterBody
        local partesSelecionadas = {
        16305051918,
        16305051718,
        16305053205,
        16305053865,
        16305051982,
        16305055011
        }
        ChangeCharacterBody:InvokeServer(partesSelecionadas)
    end
})

local ReplicatedStorage = game:GetService("ReplicatedStorage")

Tab:AddButton({
    Name = "Golem",
    Description = "By N0T_Z0RO100",
    Callback = function()
        local ChangeCharacterBody = ReplicatedStorage.Remotes.ChangeCharacterBody
        local partesSelecionadas = {
        15489582363,
        15489584734,
        15489584622,
        15489582354,
        15489584682,
        15489582340
        }
        ChangeCharacterBody:InvokeServer(partesSelecionadas)
    end
})


local scriptsTab = Window:MakeTab({"Scripts Troll", "rbxassetid://6862780932"})

scriptsTab:AddSection({ "Black Hole" })

scriptsTab:AddButton({
    Name = "Black Hole",
    Description = "",
    Callback = function()
        local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local LocalPlayer = Players.LocalPlayer
local Workspace = game:GetService("Workspace")

local angle = 1
local radius = 10
local blackHoleActive = false

local function setupPlayer()
    local character = LocalPlayer.Character or LocalPlayer.CharacterAdded:Wait()
    local humanoidRootPart = character:WaitForChild("HumanoidRootPart")

    local Folder = Instance.new("Folder", Workspace)
    local Part = Instance.new("Part", Folder)
    local Attachment1 = Instance.new("Attachment", Part)
    Part.Anchored = true
    Part.CanCollide = false
    Part.Transparency = 1

    return humanoidRootPart, Attachment1
end

local humanoidRootPart, Attachment1 = setupPlayer()

if not QUANTUM_ENV.Network then
    QUANTUM_ENV.Network = {
        BaseParts = {},
        Velocity = Vector3.new(14.46262424, 14.46262424, 14.46262424)
    }

    Network.RetainPart = function(part)
        if typeof(part) == "Instance" and part:IsA("BasePart") and part:IsDescendantOf(Workspace) then
            table.insert(Network.BaseParts, part)
            part.CustomPhysicalProperties = PhysicalProperties.new(0, 0, 0, 0, 0)
            part.CanCollide = false
        end
    end

    local function EnablePartControl()
        LocalPlayer.ReplicationFocus = Workspace
        RunService.Heartbeat:Connect(function()
            sethiddenproperty(LocalPlayer, "SimulationRadius", math.huge)
            for _, part in pairs(Network.BaseParts) do
                if part:IsDescendantOf(Workspace) then
                    part.Velocity = Network.Velocity
                end
            end
        end)
    end

    EnablePartControl()
end

local function ForcePart(v)
    if v:IsA("Part") and not v.Anchored and not v.Parent:FindFirstChild("Humanoid") and not v.Parent:FindFirstChild("Head") and v.Name ~= "Handle" then
        for _, x in next, v:GetChildren() do
            if x:IsA("BodyAngularVelocity") or x:IsA("BodyForce") or x:IsA("BodyGyro") or x:IsA("BodyPosition") or x:IsA("BodyThrust") or x:IsA("BodyVelocity") or x:IsA("RocketPropulsion") then
                x:Destroy()
            end
        end
        if v:FindFirstChild("Attachment") then
            v:FindFirstChild("Attachment"):Destroy()
        end
        if v:FindFirstChild("AlignPosition") then
            v:FindFirstChild("AlignPosition"):Destroy()
        end
        if v:FindFirstChild("Torque") then
            v:FindFirstChild("Torque"):Destroy()
        end
        v.CanCollide = false
        
        local Torque = Instance.new("Torque", v)
        Torque.Torque = Vector3.new(1000000, 1000000, 1000000)
        local AlignPosition = Instance.new("AlignPosition", v)
        local Attachment2 = Instance.new("Attachment", v)
        Torque.Attachment0 = Attachment2
        AlignPosition.MaxForce = math.huge
        AlignPosition.MaxVelocity = math.huge
        AlignPosition.Responsiveness = 500
        AlignPosition.Attachment0 = Attachment2
        AlignPosition.Attachment1 = Attachment1
    end
end

local function toggleBlackHole()
    blackHoleActive = not blackHoleActive
    if blackHoleActive then
        for _, v in next, Workspace:GetDescendants() do
            ForcePart(v)
        end

        Workspace.DescendantAdded:Connect(function(v)
            if blackHoleActive then
                ForcePart(v)
            end
        end)

        spawn(function()
            while blackHoleActive and RunService.RenderStepped:Wait() do
                angle = angle + math.rad(2)

                local offsetX = math.cos(angle) * radius
                local offsetZ = math.sin(angle) * radius

                Attachment1.WorldCFrame = humanoidRootPart.CFrame * CFrame.new(offsetX, 0, offsetZ)
            end
        end)
    else
        Attachment1.WorldCFrame = CFrame.new(0, -1000, 0)
    end
end

LocalPlayer.CharacterAdded:Connect(function()
    humanoidRootPart, Attachment1 = setupPlayer()
    if blackHoleActive then
        toggleBlackHole()
    end
end)

local library = QuantumLoadRemote("https://raw.githubusercontent.com/miroeramaa/TurtleLib/main/TurtleUiLib.lua")
local window = library:Window("Projeto LKB")

window:Slider("Radius Blackhole",1,100,10, function(Value)
   radius = Value
end)

window:Toggle("Blackhole", true, function(Value)
       if Value then
            toggleBlackHole()
        else
            blackHoleActive = false
        end
end)

spawn(function()
    while true do
        RunService.RenderStepped:Wait()
        if blackHoleActive then
            angle = angle + math.rad(angleSpeed)
        end
    end
end)

toggleBlackHole()
    end
})

scriptsTab:AddButton({
    Name = "Puxar Parts Player",
    Description = "",
    Callback = function()
        -- Gui to Lua
-- Version: 3.2

-- Instances:

local Gui = Instance.new("ScreenGui")
local Main = Instance.new("Frame")
local Box = Instance.new("TextBox")
local UITextSizeConstraint = Instance.new("UITextSizeConstraint")
local Label = Instance.new("TextLabel")
local UITextSizeConstraint_2 = Instance.new("UITextSizeConstraint")
local Button = Instance.new("TextButton")
local UITextSizeConstraint_3 = Instance.new("UITextSizeConstraint")

--Properties:

Gui.Name = "Gui"
Gui.Parent = (type(gethui) == "function" and gethui()) or CoreGui
Gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

Main.Name = "Main"
Main.Parent = Gui
Main.BackgroundColor3 = Color3.fromRGB(75, 75, 75)
Main.BorderColor3 = Color3.fromRGB(0, 0, 0)
Main.BorderSizePixel = 0
Main.Position = UDim2.new(0.335954279, 0, 0.542361975, 0)
Main.Size = UDim2.new(0.240350261, 0, 0.166880623, 0)
Main.Active = true
Main.Draggable = true

Box.Name = "Box"
Box.Parent = Main
Box.BackgroundColor3 = Color3.fromRGB(95, 95, 95)
Box.BorderColor3 = Color3.fromRGB(0, 0, 0)
Box.BorderSizePixel = 0
Box.Position = UDim2.new(0.0980926454, 0, 0.218712583, 0)
Box.Size = UDim2.new(0.801089942, 0, 0.364963502, 0)
Box.FontFace = Font.new("rbxasset://fonts/families/SourceSansSemibold.json", Enum.FontWeight.Bold, Enum.FontStyle.Normal)
Box.PlaceholderText = "Player here"
Box.Text = ""
Box.TextColor3 = Color3.fromRGB(255, 255, 255)
Box.TextScaled = true
Box.TextSize = 31.000
Box.TextWrapped = true

UITextSizeConstraint.Parent = Box
UITextSizeConstraint.MaxTextSize = 31

Label.Name = "Label"
Label.Parent = Main
Label.BackgroundColor3 = Color3.fromRGB(95, 95, 95)
Label.BorderColor3 = Color3.fromRGB(0, 0, 0)
Label.BorderSizePixel = 0
Label.Size = UDim2.new(1, 0, 0.160583943, 0)
Label.FontFace = Font.new("rbxasset://fonts/families/Nunito.json", Enum.FontWeight.Bold, Enum.FontStyle.Normal)
Label.Text = "Bring Parts"
Label.TextColor3 = Color3.fromRGB(255, 255, 255)
Label.TextScaled = true
Label.TextSize = 14.000
Label.TextWrapped = true

UITextSizeConstraint_2.Parent = Label
UITextSizeConstraint_2.MaxTextSize = 21

Button.Name = "Button"
Button.Parent = Main
Button.BackgroundColor3 = Color3.fromRGB(95, 95, 95)
Button.BorderColor3 = Color3.fromRGB(0, 0, 0)
Button.BorderSizePixel = 0
Button.Position = UDim2.new(0.183284417, 0, 0.656760991, 0)
Button.Size = UDim2.new(0.629427791, 0, 0.277372271, 0)
Button.Font = Enum.Font.Nunito
Button.Text = "Bring | Off"
Button.TextColor3 = Color3.fromRGB(255, 255, 255)
Button.TextScaled = true
Button.TextSize = 28.000
Button.TextWrapped = true

UITextSizeConstraint_3.Parent = Button
UITextSizeConstraint_3.MaxTextSize = 28

-- Scripts:

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local LocalPlayer = Players.LocalPlayer
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local character
local humanoidRootPart

mainStatus = true
UserInputService.InputBegan:Connect(function(input, gameProcessedEvent)
	if input.KeyCode == Enum.KeyCode.RightControl and not gameProcessedEvent then
		mainStatus = not mainStatus
		Main.Visible = mainStatus
	end
end)

local Folder = Instance.new("Folder", Workspace)
local Part = Instance.new("Part", Folder)
local Attachment1 = Instance.new("Attachment", Part)
Part.Anchored = true
Part.CanCollide = false
Part.Transparency = 1

if not QUANTUM_ENV.Network then
	QUANTUM_ENV.Network = {
		BaseParts = {},
		Velocity = Vector3.new(14.46262424, 14.46262424, 14.46262424)
	}

	Network.RetainPart = function(Part)
		if Part:IsA("BasePart") and Part:IsDescendantOf(Workspace) then
			table.insert(Network.BaseParts, Part)
			Part.CustomPhysicalProperties = PhysicalProperties.new(0, 0, 0, 0, 0)
			Part.CanCollide = false
		end
	end

	local function EnablePartControl()
		LocalPlayer.ReplicationFocus = Workspace
		RunService.Heartbeat:Connect(function()
			sethiddenproperty(LocalPlayer, "SimulationRadius", math.huge)
			for _, Part in pairs(Network.BaseParts) do
				if Part:IsDescendantOf(Workspace) then
					Part.Velocity = Network.Velocity
				end
			end
		end)
	end

	EnablePartControl()
end

local function ForcePart(v)
	if v:IsA("BasePart") and not v.Anchored and not v.Parent:FindFirstChildOfClass("Humanoid") and not v.Parent:FindFirstChild("Head") and v.Name ~= "Handle" then
		for _, x in ipairs(v:GetChildren()) do
			if x:IsA("BodyMover") or x:IsA("RocketPropulsion") then
				x:Destroy()
			end
		end
		if v:FindFirstChild("Attachment") then
			v:FindFirstChild("Attachment"):Destroy()
		end
		if v:FindFirstChild("AlignPosition") then
			v:FindFirstChild("AlignPosition"):Destroy()
		end
		if v:FindFirstChild("Torque") then
			v:FindFirstChild("Torque"):Destroy()
		end
		v.CanCollide = false
		local Torque = Instance.new("Torque", v)
		Torque.Torque = Vector3.new(100000, 100000, 100000)
		local AlignPosition = Instance.new("AlignPosition", v)
		local Attachment2 = Instance.new("Attachment", v)
		Torque.Attachment0 = Attachment2
		AlignPosition.MaxForce = math.huge
		AlignPosition.MaxVelocity = math.huge
		AlignPosition.Responsiveness = 200
		AlignPosition.Attachment0 = Attachment2
		AlignPosition.Attachment1 = Attachment1
	end
end

local blackHoleActive = false
local DescendantAddedConnection

local function toggleBlackHole()
	blackHoleActive = not blackHoleActive
	if blackHoleActive then
		Button.Text = "Bring Parts | On"
		for _, v in ipairs(Workspace:GetDescendants()) do
			ForcePart(v)
		end

		DescendantAddedConnection = Workspace.DescendantAdded:Connect(function(v)
			if blackHoleActive then
				ForcePart(v)
			end
		end)

		spawn(function()
			while blackHoleActive and RunService.RenderStepped:Wait() do
				Attachment1.WorldCFrame = humanoidRootPart.CFrame
			end
		end)
	else
		Button.Text = "Bring Parts | Off"
		if DescendantAddedConnection then
			DescendantAddedConnection:Disconnect()
		end
	end
end

local function getPlayer(name)
	local lowerName = string.lower(name)
	for _, p in pairs(Players:GetPlayers()) do
		local lowerPlayer = string.lower(p.Name)
		if string.find(lowerPlayer, lowerName) then
			return p
		elseif string.find(string.lower(p.DisplayName), lowerName) then
			return p
		end
	end
end

local player = nil

local function VDOYZQL_fake_script() -- Box.Script 
	local script = Instance.new('Script', Box)

	script.Parent.FocusLost:Connect(function(enterPressed)
		if enterPressed then
			player = getPlayer(Box.Text)
			if player then
				Box.Text = player.Name
				print("Player found:", player.Name)
			else
				print("Player not found")
			end
		end
	end)
end
coroutine.wrap(VDOYZQL_fake_script)()
local function JUBNQKI_fake_script() -- Button.Script 
	local script = Instance.new('Script', Button)

	script.Parent.MouseButton1Click:Connect(function()
		if player then
			character = player.Character or player.CharacterAdded:Wait()
			humanoidRootPart = character:WaitForChild("HumanoidRootPart")
			toggleBlackHole()
		else
			print("Player is not selected")
		end
	end)
end
coroutine.wrap(JUBNQKI_fake_script)()
    end
})

scriptsTab:AddSection({ "Glue & Invisible" })

scriptsTab:AddButton({
    Name = "FE Invisible",
    Callback = function()
        loadstring(game:HttpGet("https://raw.githubusercontent.com/TROLLLINUXKKK/Fe-invis-vel-/refs/heads/main/Main.txt"))()
    end
})

scriptsTab:AddSection({ "Natural Disasters" })
scriptsTab:AddButton({
    Name = "Tornado With Large Ship",
    Description = "",
    Callback = function()
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TextChatService = game:GetService("TextChatService")
local Player = game.Players.LocalPlayer
local Character = Player.Character or Player.CharacterAdded:Wait()
local Humanoid = Character:WaitForChild("Humanoid")
local RootPart = Character:WaitForChild("HumanoidRootPart")
local Vehicles = workspace:WaitForChild("Vehicles")

-- Chat announcement
if TextChatService.ChatVersion == Enum.ChatVersion.TextChatService then 
    TextChatService.TextChannels.RBXGeneral:SendAsync(
        "hi\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r\r[ UM TORNADO SURGIU! QUANTUM HUB ON TOP ]"
    )
else 
    print("Nadaa")
end

-- Function to play the audio 5 times
local selectedAudioID = 9068077052
local function playAudio()
    if not selectedAudioID then
        warn("No audio selected!")
        return
    end

    local args = {
        [1] = workspace,
        [2] = selectedAudioID,
        [3] = 1,
    }

    for i = 1, 5 do
        RS.RE:FindFirstChild("1Gu1nSound1s"):FireServer(unpack(args))

        local sound = Instance.new("Sound")
        sound.SoundId = "rbxassetid://" .. tostring(selectedAudioID)
        sound.Parent = Player.Character and Player.Character:FindFirstChild("HumanoidRootPart")
        if sound.Parent then
            sound:Play()
        else
            warn("HumanoidRootPart not found")
            break
        end

        task.wait(1.5)
        sound:Destroy()
    end
end

-- Spawn do barco
local function spawnBoat()
    RootPart.CFrame = CFrame.new(1754, -2, 58)
    task.wait(0.5)
    RS:WaitForChild("RE"):FindFirstChild("1Ca1r"):FireServer("PickingBoat", "PirateFree")
    task.wait(1)
    return Vehicles:FindFirstChild(Player.Name .. "Car")
end

local PCar = spawnBoat()
if not PCar then
    warn("Falha ao spawnar o barco")
    return
end

print("Barco PirateFree gerado!")

local Seat = PCar:FindFirstChild("Body") and PCar.Body:FindFirstChild("VehicleSeat")
if not Seat then
    warn("Seat not found")
    return
end

-- Sentar no assento
repeat
    task.wait(0.1)
    RootPart.CFrame = Seat.CFrame * CFrame.new(0, 1, 0)
until Humanoid.SeatPart == Seat

print("Player seated successfully!")

-- Play audio in parallel
task.spawn(playAudio)

-- Eject after 4 seconds
task.delay(4, function()
    if Humanoid.SeatPart then
        Humanoid.Sit = false
    end
    RootPart.CFrame = CFrame.new(0, 0, 0)
    print("Player ejected and teleported")
end)

-- Flip loop paralelo
local RE_Flip = RS:WaitForChild("RE"):WaitForChild("1Player1sCa1r")
task.spawn(function()
    while PCar and PCar.Parent do
        RE_Flip:FireServer("Flip")
        task.wait(0.5)
    end
end)

-- Movement settings
local waypoints = {
    Vector3.new(-16, 0, -47),
    Vector3.new(-110, 0, -45),
    Vector3.new(16, 0, -55)
}

local currentIndex = 1
local nextIndex = 2
local moveSpeed = 15
local rotationSpeed = math.rad(720) -- 720°/s
local progress = 0
local currentRotation = 0

local function lerpCFrame(a, b, t)
    return a:lerp(b, t)
end

-- Movement + rotation
RunService.Heartbeat:Connect(function(dt)
    if not (PCar and PCar.PrimaryPart) then return end

    local startPos = waypoints[currentIndex]
    local endPos = waypoints[nextIndex]

    progress += (moveSpeed * dt) / (startPos - endPos).Magnitude
    if progress >= 1 then
        progress = 0
        currentIndex = nextIndex
        nextIndex = (nextIndex % #waypoints) + 1
    end

    local newPos = lerpCFrame(CFrame.new(startPos), CFrame.new(endPos), progress).p
    currentRotation += rotationSpeed * dt

    local cf = CFrame.new(newPos) * CFrame.Angles(0, currentRotation, 0)
    PCar:SetPrimaryPartCFrame(cf)
end)
end
})

scriptsTab:AddButton({
    Name = "Disable Tornado and Remove Vehicle",
    Description = "",
    Callback = function()
        -- Attempts to remove the vehicle via RemoteEvent
        local success, err = pcall(function()
            local args = { "DeleteAllVehicles" }
            game:GetService("ReplicatedStorage"):WaitForChild("RE"):WaitForChild("1Ca1r"):FireServer(unpack(args))
        end)

        if not success then
            warn("Failed to delete vehicles:", err)
        else
            print("[Shaodws Hub] Tornado finished and vehicles deleted.")
        end
    end
})

scriptsTab:AddSection({ "ESP" })

-- ===============================
-- ESP GLOBAL DATA
-- ===============================
_G.ESPData = _G.ESPData or {
    espEnabled = false,
    espType = "Name + Age",
    selectedColor = "RGB",
    billboardGuis = {},
    highlights = {},
    lines = {},
    connections = {}
}

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Camera = workspace.CurrentCamera

-- ===============================
-- COLOR FUNCTION
-- ===============================
local function getESPColor()
    local colors = {
        RGB = function()
            local h = (tick() % 5) / 5
            return Color3.fromHSV(h, 1, 1)
        end,
        Black = Color3.fromRGB(0,0,0),
        White = Color3.fromRGB(255,255,255),
        Red = Color3.fromRGB(255,0,0),
        Green = Color3.fromRGB(0,255,0),
        Blue = Color3.fromRGB(0,170,255),
        Yellow = Color3.fromRGB(255,255,0),
        Pink = Color3.fromRGB(255,105,180),
        Purple = Color3.fromRGB(128,0,128)
    }

    local c = colors[_G.ESPData.selectedColor]
    return type(c) == "function" and c() or c or Color3.new(1,1,1)
end

-- ===============================
-- CLEAR ESP
-- ===============================
_G.clearAllESP = function()
    for _, gui in pairs(_G.ESPData.billboardGuis) do
        pcall(function() gui:Destroy() end)
    end
    for _, h in pairs(_G.ESPData.highlights) do
        pcall(function() h:Destroy() end)
    end
    for _, l in pairs(_G.ESPData.lines) do
        pcall(function() l:Remove() end)
    end
    for _, c in pairs(_G.ESPData.connections) do
        pcall(function() c:Disconnect() end)
    end

    _G.ESPData.billboardGuis = {}
    _G.ESPData.highlights = {}
    _G.ESPData.lines = {}
    _G.ESPData.connections = {}
end

-- ===============================
-- CRIAR ESPs
-- ===============================
local function createNameESP(player)
    if player == Players.LocalPlayer then return end
    if not player.Character or not player.Character:FindFirstChild("Head") then return end

    local head = player.Character.Head
    if _G.ESPData.billboardGuis[player] then
        _G.ESPData.billboardGuis[player]:Destroy()
    end

    local gui = Instance.new("BillboardGui", head)
    gui.Size = UDim2.new(0,200,0,50)
    gui.StudsOffset = Vector3.new(0,3,0)
    gui.AlwaysOnTop = true

    local txt = Instance.new("TextLabel", gui)
    txt.Size = UDim2.new(1,0,1,0)
    txt.BackgroundTransparency = 1
    txt.TextStrokeTransparency = 0.5
    txt.Font = Enum.Font.SourceSansBold
    txt.TextSize = 14
    txt.Text = player.Name.." | "..player.AccountAge.." dias"
    txt.TextColor3 = getESPColor()

    _G.ESPData.billboardGuis[player] = gui
end

local function createHighlightESP(player)
    if player == Players.LocalPlayer then return end
    if not player.Character then return end

    if _G.ESPData.highlights[player] then
        _G.ESPData.highlights[player]:Destroy()
    end

    local h = Instance.new("Highlight", player.Character)
    h.FillColor = getESPColor()
    h.FillTransparency = 0.5
    h.OutlineTransparency = 0
    h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop

    _G.ESPData.highlights[player] = h
end

local function createLineESP(player)
    if player == Players.LocalPlayer then return end
    if _G.ESPData.lines[player] then
        pcall(function() _G.ESPData.lines[player]:Remove() end)
    end

    local l = Drawing.new("Line")
    l.Thickness = 2
    l.Transparency = 1
    l.Visible = false

    _G.ESPData.lines[player] = l
end

-- ===============================
-- APPLY ESP
-- ===============================
_G.applyCurrentESP = function()
    _G.clearAllESP()
    if not _G.ESPData.espEnabled then return end

    for _, p in pairs(Players:GetPlayers()) do
        if _G.ESPData.espType == "Name + Age" then
            createNameESP(p)
        elseif _G.ESPData.espType == "Body (Highlight)" then
            createHighlightESP(p)
        elseif _G.ESPData.espType == "Linhas" then
            createLineESP(p)
        end
    end

    -- RGB / UPDATE
    table.insert(_G.ESPData.connections,
        RunService.RenderStepped:Connect(function()
            if not _G.ESPData.espEnabled then return end
            local color = getESPColor()

            if _G.ESPData.espType == "Name + Age" then
                for _, gui in pairs(_G.ESPData.billboardGuis) do
                    if gui:FindFirstChildOfClass("TextLabel") then
                        gui.TextLabel.TextColor3 = color
                    end
                end

            elseif _G.ESPData.espType == "Body (Highlight)" then
                for _, h in pairs(_G.ESPData.highlights) do
                    h.FillColor = color
                end

            elseif _G.ESPData.espType == "Linhas" then
                for p, l in pairs(_G.ESPData.lines) do
                    if p.Character and p.Character:FindFirstChild("HumanoidRootPart") then
                        local pos, on = Camera:WorldToViewportPoint(p.Character.HumanoidRootPart.Position)
                        l.Visible = on
                        if on then
                            l.From = Vector2.new(Camera.ViewportSize.X/2, Camera.ViewportSize.Y)
                            l.To = Vector2.new(pos.X, pos.Y)
                            l.Color = color
                        end
                    else
                        l.Visible = false
                    end
                end
            end
        end)
    )
end

-- ===============================
-- UI CALLBACKS
-- ===============================
scriptsTab:AddDropdown({
    Name = "Tipo de ESP",
    Options = {"Name + Age","Body (Highlight)","Linhas"},
    Default = "Name + Age",
    Callback = function(v)
        _G.ESPData.espType = v
        if _G.ESPData.espEnabled then
            _G.applyCurrentESP()
        end
    end
})

scriptsTab:AddDropdown({
    Name = "ESP Color",
    Options = {"RGB","Branco","Preto","Vermelho","Verde","Azul","Amarelo","Rosa","Roxo"},
    Default = "RGB",
    Callback = function(v)
        _G.ESPData.selectedColor = v
    end
})

scriptsTab:AddToggle({
    Name = "ESP Ativado",
    Default = false,
    Callback = function(v)
        _G.ESPData.espEnabled = v
        if v then
            _G.applyCurrentESP()
        else
            _G.clearAllESP()
        end
    end
})

scriptsTab:AddSection({ "Save Server" })

scriptsTab:AddButton({
    Name = "Save Server",
    Callback = function()
        loadstring(game:HttpGet("https://raw.githubusercontent.com/ShadowsHubseila/Save-server/refs/heads/main/Main%20(4).txt"))()
    end
})

scriptsTab:AddSection({ "Quantum Drone" })

scriptsTab:AddButton({
    Name = "Quantum Drone",
    Callback = function()
        loadstring(game:HttpGet("https://raw.githubusercontent.com/BRENOPOOF/drone/refs/heads/main/Main.txt"))()
    end
})

local Tab = Window:MakeTab({"Protection", "rbxassetid://11322093465"})

local LocalPlayer = game:GetService("Players").LocalPlayer
local Workspace = game:GetService("Workspace")
local RunService = game:GetService("RunService")

local backupTables = {
    Vehicles = {},
    Canoes = {},
    Jets = {},
    Helis = {},
    Balls = {}
}

local TeleportCarro = {}
function TeleportCarro:MostrarNotificacao(msg)
    print("🔔 "..msg)
end

local function AntiFlingLoop(name, getFolderFunc)
    local active = false
    task.spawn(function()
        while true do
            if active and LocalPlayer.Character then
                local folder = getFolderFunc()
                if folder then
                    for _, item in ipairs(folder:GetChildren()) do
                        local isMine = false
                        if name == "Vehicles" then
                            for _, seat in ipairs(item:GetDescendants()) do
                                if (seat:IsA("VehicleSeat") or seat:IsA("Seat")) and seat.Occupant and seat.Occupant.Parent == LocalPlayer.Character then
                                    isMine = true
                                    break
                                end
                            end
                        elseif name == "Canoes" then
                            local owner = item:FindFirstChild("Owner")
                            isMine = owner and owner.Value == LocalPlayer
                        elseif name == "Jets" or name == "Helis" then
                            isMine = item.Name == LocalPlayer.Name
                        end
                        if not isMine then
                            table.insert(backupTables[name], item:Clone())
                            item:Destroy()
                        end
                    end
                end
            end
            task.wait(0.03)
        end
    end)
    return function(state)
        active = state
        TeleportCarro:MostrarNotificacao(name.." "..(state and "ativado!" or "desativado!"))
        if not state then
            for _, item in ipairs(backupTables[name]) do
                local parentFolder = getFolderFunc()
                if parentFolder then item.Parent = parentFolder end
            end
            backupTables[name] = {}
        end
    end
end

-- PROTECTION BUTTONS
Tab:AddButton({
    Name = "AntiBug",
    Description = "Devs: rdjrnkdmf,Dewansh_hanma",
    Callback = function()
        loadstring(game:HttpGet("https://raw.githubusercontent.com/BRENOPOOF/Antglitch/refs/heads/main/Main.txt"))()
    end
})

Tab:AddButton({
    Name = "Anti Som",
    Description = "anti som",
    Callback = function()
        loadstring(game:HttpGet("https://raw.githubusercontent.com/BRENOPOOF/antaudiosdefdps/refs/heads/main/Main.txt"))()
    end
})

-- TOGGLES DE ANTI-FLING / SIT
Tab:AddToggle({
    Name = "Anti flings",
    Description = "Automatically removes other players’ vehicles",
    Default = false,
    Callback = AntiFlingLoop("Vehicles", function()
        return Workspace:FindFirstChild("Vehicles")
    end)
})

Tab:AddToggle({
    Name = "Anti Canoe Fling",
    Description = "Automatically removes other players’ canoes (they reappear when disabled)",
    Default = false,
    Callback = AntiFlingLoop("Canoes", function()
        local workspaceCom = Workspace:FindFirstChild("WorkspaceCom")
        return workspaceCom and workspaceCom:FindFirstChild("001_CanoeStorage")
    end)
})

Tab:AddToggle({
    Name = "Anti Fling Jets",
    Description = "Automatically removes other players’ jets",
    Default = false,
    Callback = AntiFlingLoop("Jets", function()
        local folder = Workspace:FindFirstChild("WorkspaceCom")
        if folder and folder:FindFirstChild("001_Airport") then
            local storage = folder["001_Airport"]:FindFirstChild("AirportHanger")
            if storage then return storage:FindFirstChild("001_JetStorage") and storage["001_JetStorage"]:FindFirstChild("JetAirport") end
        end
    end)
})

Tab:AddToggle({
    Name = "Anti Fling Helicopteros",
    Description = "Automatically removes other players’ helicopters",
    Default = false,
    Callback = AntiFlingLoop("Helis", function()
        local folder = Workspace:FindFirstChild("WorkspaceCom")
        return folder and folder:FindFirstChild("001_HeliStorage") and folder["001_HeliStorage"]:FindFirstChild("PoliceStationHeli")
    end)
})

Tab:AddToggle({
    Name = "Anti Fling Ball",
    Description = "Automatically removes soccer balls",
    Default = false,
    Callback = AntiFlingLoop("Balls", function()
        local folder = Workspace:FindFirstChild("WorkspaceCom")
        return folder and folder:FindFirstChild("001_SoccerBalls")
    end)
})

-- Anti Sit
local antiSitActive = false
Tab:AddToggle({
    Name = "Anti Sit",
    Description = "Prevents your character from sitting",
    Default = false,
    Callback = function(state)
        antiSitActive = state
        TeleportCarro:MostrarNotificacao("Anti Sit "..(state and "ativado!" or "desativado!"))
        task.spawn(function()
            while antiSitActive and LocalPlayer.Character do
                local humanoid = LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
                if humanoid then
                    humanoid:SetStateEnabled(Enum.HumanoidStateType.Seated, false)
                    if humanoid:GetState() == Enum.HumanoidStateType.Seated then
                        humanoid:ChangeState(Enum.HumanoidStateType.GettingUp)
                    end
                end
                task.wait(0.05)
            end
            if not antiSitActive then
                local humanoid = LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
                if humanoid then
                    humanoid:SetStateEnabled(Enum.HumanoidStateType.Seated, true)
                end
            end
        end)
    end
})

Tab:AddToggle({
    Name = "Anti-Lag",
    Description = "Automatically removes duplicate tools",
    Default = false,
    Callback = function(state)
        local Players = game:GetService("Players")
        local dedupLock = {}
        local IGNORED_PLAYER

        if not state then return end

        local function marcarIgnorado(player)
            IGNORED_PLAYER = player
        end

        local function isTargetTool(inst)
            return inst:IsA("Tool")
        end

        local function gatherTools(player)
            local found = {}
            local containers = {}
            if player.Character then table.insert(containers, player.Character) end
            local backpack = player:FindFirstChildOfClass("Backpack")
            if backpack then table.insert(containers, backpack) end
            local sg = player:FindFirstChild("StarterGear")
            if sg then table.insert(containers, sg) end
            for _, container in ipairs(containers) do
                for _, child in ipairs(container:GetChildren()) do
                    if isTargetTool(child) then table.insert(found, child) end
                end
            end
            return found
        end

        local function dedupePlayer(player)
            if player == IGNORED_PLAYER then return end
            if dedupLock[player] then return end
            dedupLock[player] = true
            local tools = gatherTools(player)
            if #tools > 1 then
                for i = 2, #tools do pcall(function() tools[i]:Destroy() end) end
            end
            dedupLock[player] = false
        end

        local function hookPlayer(player)
            if not IGNORED_PLAYER then marcarIgnorado(player) end
            task.defer(dedupePlayer, player)
            local function setupChar(char)
                task.delay(0.5, function() dedupePlayer(player) end)
                char.ChildAdded:Connect(function(child)
                    if isTargetTool(child) then task.delay(0.1, function() dedupePlayer(player) end) end
                end)
            end
            if player.Character then setupChar(player.Character) end
            player.CharacterAdded:Connect(setupChar)
            local backpack = player:WaitForChild("Backpack", 10)
            if backpack then
                backpack.ChildAdded:Connect(function(child)
                    if isTargetTool(child) then task.delay(0.1, function() dedupePlayer(player) end) end
                end)
            end
            local sg = player:FindFirstChild("StarterGear") or player:WaitForChild("StarterGear", 10)
            if sg then
                sg.ChildAdded:Connect(function(child)
                    if isTargetTool(child) then task.delay(0.1, function() dedupePlayer(player) end) end
                end)
            end
        end

        Players.PlayerAdded:Connect(hookPlayer)
        for _, plr in ipairs(Players:GetPlayers()) do hookPlayer(plr) end

        task.spawn(function()
            while state do
                for _, plr in ipairs(Players:GetPlayers()) do dedupePlayer(plr) end
                task.wait(2)
            end
        end)
    end
})

Tab:AddToggle({
    Name = "Anti Fling Portas",
    Description = "Hides/restores all doors on the map",
    Default = false,
    Callback = function(state)
        if not _G.hiddenDoors then _G.hiddenDoors = {} end
        if state then
            _G.hiddenDoors = {}
            for _, obj in ipairs(workspace:GetDescendants()) do
                if obj:IsA("BasePart") and obj.Name:lower():find("door") then
                    local doorData = {
                        door = obj,
                        originalTransparency = obj.Transparency,
                        originalCanCollide = obj.CanCollide,
                        originalCastShadow = obj.CastShadow
                    }
                    obj.Transparency = 1
                    obj.CanCollide = false
                    obj.CastShadow = false
                    for _, child in ipairs(obj:GetChildren()) do
                        if child:IsA("BasePart") then
                            child.Transparency = 1
                            child.CanCollide = false
                        elseif child:IsA("SurfaceGui") or child:IsA("BillboardGui") then
                            child.Enabled = false
                        end
                    end
                    table.insert(_G.hiddenDoors, doorData)
                end
            end
            print("🔧 " .. #_G.hiddenDoors .. " hidden doors!")
        else
            for _, doorData in ipairs(_G.hiddenDoors or {}) do
                if doorData.door and doorData.door.Parent then
                    doorData.door.Transparency = doorData.originalTransparency
                    doorData.door.CanCollide = doorData.originalCanCollide
                    doorData.door.CastShadow = doorData.originalCastShadow
                    for _, child in ipairs(doorData.door:GetChildren()) do
                        if child:IsA("BasePart") then
                            child.Transparency = 0
                            child.CanCollide = true
                        elseif child:IsA("SurfaceGui") or child:IsA("BillboardGui") then
                            child.Enabled = true
                        end
                    end
                end
            end
            print("✅ " .. #(_G.hiddenDoors or {}) .. " doors restored with functionality!")
            _G.hiddenDoors = {}
        end
    end
})

Tab:AddToggle({
    Name = "Anti Fling Bloco",
    Description = "Removes the glitched block",
    Default = false,
    Callback = function(state)
        local Players = game:GetService("Players")
        local player = Players.LocalPlayer
        
        if not _G.playerDoorData then 
            _G.playerDoorData = {}
        end
        
        local function findPlayerDoor()
            local lotsFolder = workspace:FindFirstChild("001_Lots")
            if not lotsFolder then 
                return nil 
            end
            
            for _, lot in pairs(lotsFolder:GetChildren()) do
                if lot:FindFirstChild("HousePickedByPlayer") then
                    local houseModel = lot.HousePickedByPlayer:FindFirstChild("HouseModel")
                    if houseModel then
                        local model = houseModel:FindFirstChild("Model")
                        if model then
                            local noLockDoor = model:FindFirstChild("NoLockHouseDoor")
                            if noLockDoor then
                                local door = noLockDoor:FindFirstChild("Door")
                                if door then
                                    return door, noLockDoor
                                end
                            end
                        end
                    end
                end
            end
            
            return nil
        end
        
        if state then
            local door, parent = findPlayerDoor()
            if door then
                _G.playerDoorData = {
                    door = door,
                    parent = parent,
                    name = door.Name
                }
                door.Parent = nil
            end
        else
            if _G.playerDoorData and _G.playerDoorData.door and _G.playerDoorData.parent then
                _G.playerDoorData.door.Parent = _G.playerDoorData.parent
                _G.playerDoorData = {}
            end
        end
    end
})

local Tab = Window:MakeTab({"Itens/fun", "rbxassetid://127904742940104"})

Tab:AddButton({
    Title = "Glider",
    Locked = false,
    Callback = function()
        local args = {
            [1] = "AcceptedToolToServer",
            [2] = "Glider",
            [3] = game:GetService("Players").LocalPlayer
        }

        game:GetService("ReplicatedStorage").RE:FindFirstChild("1Playe1rTrigge1rEven1t"):FireServer(unpack(args))
    end
})

Tab:AddButton({
    Title = "Cannon",
    Locked = false,
    Callback = function()
        local args = {
            [1] = "AcceptedToolToServer",
            [2] = "Cannon",
            [3] = game:GetService("Players").LocalPlayer
        }

        game:GetService("ReplicatedStorage").RE:FindFirstChild("1Playe1rTrigge1rEven1t"):FireServer(unpack(args))
    end
})

Tab:AddButton({
    Title = "Golden Basketball",
    Locked = false,
    Callback = function()
        local args = {
            [1] = "AcceptedToolToServer",
            [2] = "GoldenBasketball",
            [3] = game:GetService("Players").LocalPlayer
        }

        game:GetService("ReplicatedStorage").RE:FindFirstChild("1Playe1rTrigge1rEven1t"):FireServer(unpack(args))
    end
})

Tab:AddButton({
    Title = "Water Balloon",
    Locked = false,
    Callback = function()
        local ReplicatedStorage = game:GetService("ReplicatedStorage")
        local Mango1 = ReplicatedStorage.RE["1Too1l"]
        Mango1:InvokeServer("PickingTools", "Water Balloon")
    end
})

Tab:AddButton({
    Title = "Egg Launcher",
    Locked = false,
    Callback = function()
        local args = {
            [1] = "AcceptedToolToServer",
            [2] = "EggLauncher",
            [3] = game:GetService("Players").LocalPlayer
        }

        game:GetService("ReplicatedStorage").RE:FindFirstChild("1Playe1rTrigge1rEven1t"):FireServer(unpack(args))
    end
})

Tab:AddButton({
    Title = "Scythe",
    Locked = false,
    Callback = function()
        local args = {
            [1] = "AcceptedToolToServer",
            [2] = "Scythe",
            [3] = game:GetService("Players").LocalPlayer
        }

        game:GetService("ReplicatedStorage").RE:FindFirstChild("1Playe1rTrigge1rEven1t"):FireServer(unpack(args))
    end
})

Tab:AddButton({
    Title = "Green Crystal",
    Locked = false,
    Callback = function()
        local args = {
            [1] = "AcceptedToolToServer",
            [2] = "UraniumRod",
            [3] = game:GetService("Players").LocalPlayer
        }

        game:GetService("ReplicatedStorage").RE:FindFirstChild("1Playe1rTrigge1rEven1t"):FireServer(unpack(args))
    end
})

Tab:AddButton({
    Title = "Chainsaw",
    Locked = false,
    Callback = function()
        local args = {
            [1] = "AcceptedToolToServer",
            [2] = "Chainsaw",
            [3] = game:GetService("Players").LocalPlayer
        }

        game:GetService("ReplicatedStorage").RE:FindFirstChild("1Playe1rTrigge1rEven1t"):FireServer(unpack(args))
    end
})

Tab:AddButton({
    Title = "Telekiness V5",
    Locked = false,
    Callback = function()
      loadstring(game:HttpGet("https://raw.githubusercontent.com/BRENOPOOF/fe-telekinessv5/refs/heads/main/Main.txt"))()
    end
})

local MusicTab = Window:MakeTab({"Audio", "music"})

MusicTab:AddSection("Audio All")

local musicList = {
    ["You Should Take It and Stay Quiet"] = "79520567252414",
    ["Olha o Gassss"] = "684903565",
    ["Que qui ele disse"] = "128524523145188",
    ["Jumpscare ALTO"] = "6754147732",
    ["Mango Zé"] = "124420331692210",
    ["That Guy"] = "84193217395790",
    ["Receba"] = "84342842607926",
    ["Cala a Boca Kenga"] = "86494561679259",
    ["Pancada do Chaves"] = "135082533097287",
    ["Cavalo"] = "5134648778",
    ["Cat Laugh Meme"] = "18854692077",
    ["Loud Jumpscare"] = "7236490488",
    ["Risada do Sonic Exe"] = "7337298420",
    ["Grito do Sonic Exe"] = "146563959",
    ["Ai meu C*"] = "88347533205938",
    ["Ez"] = "18603736229",
    ["Vine Boom Meme"] = "18984970630",
    ["Bruh Meme"] = "6349641063",
    ["Hey, Where Is My Chicken?"] = "76088410130739",
    ["Vou Nada"] = "18702236441",
    ["Explosion"] = "7405939280",
    ["Ohhh My God Meme"] = "7836929130",
    ["Aughhhhh Meme"] = "102325287973230",
    ["Look at the Message"] = "17780313297",
    ["Bora Bill"] = "17822597588",
    ["WhatsApp Notification"] = "18808571870",
    ["Kleberiano and His President"] = "85919013678918",
    ["What Did I Do, You Jerk?"] = "73951202577593",
    ["Parowwww"] = "71768583581267",
    ["I Already Played Them All"] = "72976103862201",
    ["That Is How I Like It, Show-Off"] = "75501632675949",
    ["Eu sou Samurai"] = "95779977008485",
    ["Falmengo"] = "83209327610828",
    ["Pipipipipipi"] = "123505593557440",
    ["And Who Said That Is My Problem?"] = "9063453269",
    ["Toma"] = "124516464058089",
    ["Take That (Don Ramón)"] = "114636341953322",
    ["You Are Crazy"] = "124567830301951",
    ["Meu fi quer Jogar de Bola?"] = "98584020142549",
    ["Wow (Don Ramón)"] = "17654670293",
    ["Ohhhh My PC"] = "107412810787615",
    ["Siren Head Call"] = "5681392704",
    ["Goat Man (I See You)"] = "104569727573321",
    ["Cave Dweller"] = "120482191380512",
    ["Man Form The Fog Spawn"] = "98222659370267",
    ["Jumpscare 1"] = "5351101493",
    ["Jumpscare 2"] = "18925320031",
    ["Help Me"] = "4617513181",
    ["Demon Scream 1"] = "5832059740",
    ["Robot Pain"] = "7043924315",
    ["Horror Sound 1"] = "4737106301",
    ["Ronaldo"] = "112094885967128",
    ["380 HZ"] = "6486261822",
    ["1 HZ"] = "128118682266898",
    ["No, No (Chaves)"] = "74393167344888",
    ["Chupeta"] = "132235711219080",
    ["Frieza, Why Did You Kill Krillin?"] = "74563462700748",
    ["E morreu"] = "71700111426066",
    ["Faz o L"] = "94350012510206",
    ["The Rake Scream 1"] = "72171849228899",
    ["The Rake Scream 2"] = "18967004856",
    ["Super Scream 1"] = "9043345011",
    ["Super Scream 2"] = "9043345012",
    ["Super Scream 3"] = "108336423519786",
    ["Super Scream 4"] = "9043345135",
    ["Super Scream 5"] = "104868924499219",
    ["Super Mario 64 Fall Scream"] = "1973317014",
    ["Your Brain Is Stupid"] = "82284055473737",
    ["Ui Ele Gosta"] = "138936629170553",
    ["Dance, Little Cat, Dance"] = "112244173773874",
    ["Ai Lula (Kleberiano)"] = "18585340476",
    ["Please Help Me (Lula)"] = "100644063890026",
    ["Fala Baixo"] = "85146723313238",
    ["Are You Daddy’s Boy?"] = "117434960434893",
    ["Deita Aqui"] = "86126187308121",
    ["Whoa, It Is Not Worth It"] = "101242461910421",
    ["Prowler Sound 1"] = "8374059857",
    ["Prowler Sound 2"] = "82132507008392",
    ["Buhhhh (Minguado)"] = "83788010495185",
    ["Huggy Wuggy Jumpscare"] = "8051776431",
    ["Poppy Playtime Alarme"] = "75246199058473",
    ["Huggy Wuggy Roar"] = "127588576195602",
    ["Thunder"] = "99936497230394",
    ["Oiia Oiia"] = "104483584177040",
    ["Hahahaha (Meme)"] = "113174873617518",
    ["HAHAHAHA"] = "8496017782",
    ["Engole o Choro e Faz o L"] = "82364726700315",
    ["Coca Cola Espuma"] = "92175423082594",
    ["Dbz Punch Sound"] = "441202925",
    ["It Is Lagging"] = "112442884771932",
    ["Chavooo"] = "87096180148960",
    ["Man, He Has No WhatsApp"] = "99782709356719",
    ["The Boiled One"] = "137177653817621",
    ["I Ghost The Down Cool"] = "84663543883498",
    ["Toma Jack no Sol Quente"] = "97476487963273",
    ["Chicken Jockey"] = "109689455115234",
    ["The Nether"] = "92539999916114",
    ["Flint and Steel"] = "121022461879318",
    ["Hurry, I Do Not Want to Die"] = "76119124192580",
    ["Ai Ai Ai"] = "127588453749028",
    ["Ai Chega Chega"] = "96649978398443",
    ["Ai Meu C*zinho"] = "113413619114733",
    ["Uhg! Yamete Kudasai!"] = "108494476595033",
    ["Looks Like She Wants It"] = "94395705857835",
    ["It Is Just That I Have a Little Cold"] = "17496716711",
    ["Bless Me, Dad"] = "117339139267570",
    ["You Should Take Yourself Out Now"] = "102918849275968",
    ["Ah cala essa boca"] = "130313998778694",
    ["Devia ter uma lei"] = "116683015063357",
    ["Fui Tapeado"] = "130905328878700",
    ["bell sound"] = "78781475442496",
    ["YOU ARE DONE FOR, I AM COMING FOR YOU"] = "100496102114196",
    ["danger alarm meme"] = "9068077052",
    ["mango screen"] = "15798534597",
    ["planktoon"] = "127758670731005",
    ["HE HE HE HA"] = "93779555057888",
    ["fnaf VHS"] = "114242051346896",
    ["UROOOOOOOOOOOOH"] = "17681652807",
    ["EA E E AEEAE"] = "4159840042",
    ["Skibididadom dara BOOOM"] = "100835951102315",
    ["goofy laugh meme"] = "129392228554178",
    ["i wanna run away"] = "125579008816192",
    ["ahhh! neko"] = "78225137918378",
    ["Fall meme"] = "18835374228",
    ["ultra fart meme"] = "130894250173559",
    ["AHHHHHHHHH"] = "108269317221407",
    ["Who Is the Crazy One Among Us"] = "106958630419629"
}

local musicOptions = {}
for name, _ in pairs(musicList) do
    table.insert(musicOptions, name)
end
table.sort(musicOptions)

local selectedMusic = ""

MusicTab:AddDropdown({
    Name = "Select Music",
    Options = musicOptions,
    Default = musicOptions[1],
    Callback = function(selected)
        selectedMusic = musicList[selected]
    end
})

MusicTab:AddButton({
    Name = "Audio All",
    Callback = function()
        if selectedMusic == "" then
            if NotifyEnabled then
                redzlib:MakeNotify({
                    Title = "Error",
                    Text = "Select a song first",
                    Time = 3
                })
            end
            return
        end
        
        local Players = game:GetService("Players")
        local ReplicatedStorage = game:GetService("ReplicatedStorage")
        local audioID = selectedMusic
        
        local GunSoundEvent = ReplicatedStorage:FindFirstChild("1Gu1nSound1s", true)
        
        if GunSoundEvent then
            GunSoundEvent:FireServer(workspace, audioID, 1)
        end
        
        task.wait(0.3)
        
        local GuinRemote = ReplicatedStorage.RE:FindFirstChild("1Gu1n")
        
        if GuinRemote then
            local allPlayers = Players:GetPlayers()
            
            for _, player in pairs(allPlayers) do
                local character = player.Character
                if character and character:FindFirstChild("HumanoidRootPart") then
                    local hrp = character.HumanoidRootPart
                    
                    task.spawn(function()
                        local Sound = Instance.new("Sound")
                        Sound.SoundId = "rbxassetid://" .. audioID
                        Sound.Volume = 1
                        Sound.Looped = false
                        Sound.Parent = hrp
                        Sound:Play()
                        
                        Sound.Ended:Connect(function()
                            Sound:Destroy()
                        end)
                    end)
                    
                    task.spawn(function()
                        pcall(function()
                            firesignal(GuinRemote.OnClientEvent, table.unpack({
                                [1] = player,
                                [2] = hrp,
                                [3] = hrp,
                                [4] = Vector3.new(0, -1, 0),
                                [5] = Vector3.new(0, 0, 0),
                                [6] = hrp,
                                [7] = hrp,
                                [8] = audioID,
                                [9] = audioID,
                                [10] = {[1] = true},
                                [11] = {
                                    [1] = 25,
                                    [2] = Vector3.new(0.25, 0.25, 100),
                                    [3] = BrickColor.new('Bright yellow'),
                                    [4] = 0.25,
                                    [5] = Enum.Material.SmoothPlastic,
                                    [6] = 0.25,
                                },
                                [12] = true,
                                [13] = false,
                            }))
                        end)
                    end)
                    
                    task.spawn(function()
                        pcall(function()
                            GuinRemote:FireServer(table.unpack({
                                [1] = hrp,
                                [2] = hrp,
                                [3] = Vector3.new(0, -1, 0),
                                [4] = Vector3.new(0, 0, 0),
                                [5] = hrp,
                                [6] = hrp,
                                [7] = audioID,
                                [8] = audioID,
                                [9] = {[1] = true},
                                [10] = {
                                    [1] = 25,
                                    [2] = Vector3.new(0.25, 0.25, 100),
                                    [3] = BrickColor.new('Bright yellow'),
                                    [4] = 0.25,
                                    [5] = Enum.Material.SmoothPlastic,
                                    [6] = 0.25,
                                },
                                [11] = true,
                                [12] = false,
                            }))
                        end)
                    end)
                    
                    task.wait(0.1)
                end
            end
        end
        
        if NotifyEnabled then
            redzlib:MakeNotify({
                Title = "Music",
                Text = "Playing selected music",
                Time = 3
            })
        end
    end
})

MusicTab:AddSection("Audio")

local savedAudios = {}
local savedAudioOptions = {}
local selectedAudioID = ""
local selectedAudioName = ""
local selectedSavedAudio = ""
local selectedPlayer = ""
local selectedHouse = ""
local audioMethod = "ID"
local audioDropdown
local playerDropdown
local houseDropdown

local function SaveAudiosToFile()
    if writefile then
        local json = game:GetService("HttpService"):JSONEncode(savedAudios)
        writefile("Kystrypkry_Audios.json", json)
    end
end

local function LoadAudiosFromFile()
    if readfile and isfile and isfile("Kystrypkry_Audios.json") then
        local success, result = pcall(function()
            return game:GetService("HttpService"):JSONDecode(readfile("Kystrypkry_Audios.json"))
        end)
        
        if success and type(result) == "table" then
            savedAudios = result
            savedAudioOptions = {}
            for name, _ in pairs(savedAudios) do
                table.insert(savedAudioOptions, name)
            end
        end
    end
end

LoadAudiosFromFile()

MusicTab:AddTextBox({
    Name = "Name",
    Default = "",
    PlaceholderText = "Kystrypkry",
    ClearText = false,
    Callback = function(value)
        selectedAudioName = value
    end
})

MusicTab:AddTextBox({
    Name = "Audio ID",
    Default = "",
    PlaceholderText = "Kystrypkry",
    ClearText = false,
    Callback = function(value)
        selectedAudioID = value
    end
})

audioDropdown = MusicTab:AddDropdown({
    Name = "Audio List",
    Options = savedAudioOptions,
    Callback = function(selected)
        selectedSavedAudio = selected
    end
})

MusicTab:AddButton({
    Name = "Save Audio",
    Callback = function()
        if selectedAudioID ~= "" and selectedAudioName ~= "" then
            savedAudios[selectedAudioName] = selectedAudioID
            table.insert(savedAudioOptions, selectedAudioName)
            
            SaveAudiosToFile()
            audioDropdown:SetK(savedAudioOptions, true)
        end
    end
})

MusicTab:AddButton({
    Name = "Remove Audio",
    Callback = function()
        if selectedSavedAudio ~= "" and savedAudios[selectedSavedAudio] then
            savedAudios[selectedSavedAudio] = nil
            
            for i, name in ipairs(savedAudioOptions) do
                if name == selectedSavedAudio then
                    table.remove(savedAudioOptions, i)
                    break
                end
            end
            
            SaveAudiosToFile()
            audioDropdown:SetK(savedAudioOptions, true)
            
            selectedSavedAudio = ""
        end
    end
})

MusicTab:AddSection("Enviar Audio")

MusicTab:AddDropdown({
    Name = "Method",
    Options = {"ID", "Arquivo Salvo"},
    Default = "ID",
    Callback = function(selected)
        audioMethod = selected
    end
})

local function UpdatePlayerDropdown()
    local playerOptions = {}
    for _, player in pairs(game:GetService("Players"):GetPlayers()) do
        table.insert(playerOptions, player.Name)
    end
    
    if playerDropdown then
        playerDropdown:SetK(playerOptions, true)
    end
end

local function UpdateHouseDropdown()
    local HouseNames = {}
    local lotsFolder = workspace:FindFirstChild("001_Lots")
    if lotsFolder then
        for _, house in ipairs(lotsFolder:GetChildren()) do
            if house:IsA("Model") then
                table.insert(HouseNames, house.Name)
            end
        end
    end
    table.sort(HouseNames)
    if houseDropdown then
        houseDropdown:SetK(HouseNames, true)
    end
end

local playerOptions = {}
for _, player in pairs(game:GetService("Players"):GetPlayers()) do
    table.insert(playerOptions, player.Name)
end

playerDropdown = MusicTab:AddDropdown({
    Name = "Player",
    Options = playerOptions,
    Callback = function(selected)
        selectedPlayer = selected
    end
})

game:GetService("Players").PlayerAdded:Connect(function()
    task.wait(0.5)
    UpdatePlayerDropdown()
end)

game:GetService("Players").PlayerRemoving:Connect(function()
    task.wait(0.5)
    UpdatePlayerDropdown()
end)

local function GetHouseOptions()
    local HouseNames = {}
    local lotsFolder = workspace:FindFirstChild("001_Lots")
    if lotsFolder then
        for _, house in ipairs(lotsFolder:GetChildren()) do
            if house:IsA("Model") then
                table.insert(HouseNames, house.Name)
            end
        end
    end
    table.sort(HouseNames)
    return HouseNames
end

houseDropdown = MusicTab:AddDropdown({
    Name = "House",
    Options = GetHouseOptions(),
    Default = "",
    Callback = function(selected)
        selectedHouse = selected
    end
})

UpdateHouseDropdown()

local lotsFolder = workspace:FindFirstChild("001_Lots")
if lotsFolder then
    lotsFolder.ChildAdded:Connect(function(child)
        task.wait(0.2)
        UpdateHouseDropdown()
    end)
    
    lotsFolder.ChildRemoved:Connect(function(child)
        task.wait(0.2)
        UpdateHouseDropdown()
    end)
    
    for _, house in pairs(lotsFolder:GetChildren()) do
        if house:IsA("Model") then
            house.ChildAdded:Connect(function()
                task.wait(0.2)
                UpdateHouseDropdown()
            end)
            house.ChildRemoved:Connect(function()
                task.wait(0.2)
                UpdateHouseDropdown()
            end)
        end
    end
end

local function GetFinalAudioID()
    if audioMethod == "ID" then
        if selectedAudioID ~= "" then
            return selectedAudioID
        end
    elseif audioMethod == "Arquivo Salvo" then
        if selectedSavedAudio ~= "" and savedAudios[selectedSavedAudio] then
            return savedAudios[selectedSavedAudio]
        end
    end
    return nil
end

MusicTab:AddButton({
    Name = "Audio Player",
    Callback = function()
        local finalAudioID = GetFinalAudioID()
        
        if not finalAudioID or selectedPlayer == "" then
            return
        end
        
        local Players = game:GetService("Players")
        local ReplicatedStorage = game:GetService("ReplicatedStorage")
        local targetPlayer = Players:FindFirstChild(selectedPlayer)
        
        if targetPlayer and targetPlayer.Character then
            local hrp = targetPlayer.Character:FindFirstChild("HumanoidRootPart")
            if hrp then
                local GunSoundEvent = ReplicatedStorage:FindFirstChild("1Gu1nSound1s", true)
                
                if GunSoundEvent then
                    GunSoundEvent:FireServer(workspace, finalAudioID, 1)
                end
                
                task.wait(0.3)
                
                local GuinRemote = ReplicatedStorage.RE:FindFirstChild("1Gu1n")
                
                if GuinRemote then
                    task.spawn(function()
                        local Sound = Instance.new("Sound")
                        Sound.SoundId = "rbxassetid://" .. finalAudioID
                        Sound.Volume = 1
                        Sound.Looped = false
                        Sound.Parent = hrp
                        Sound:Play()
                        
                        Sound.Ended:Connect(function()
                            Sound:Destroy()
                        end)
                    end)
                    
                    task.spawn(function()
                        pcall(function()
                            firesignal(GuinRemote.OnClientEvent, table.unpack({
                                [1] = targetPlayer,
                                [2] = hrp,
                                [3] = hrp,
                                [4] = Vector3.new(0, -1, 0),
                                [5] = Vector3.new(0, 0, 0),
                                [6] = hrp,
                                [7] = hrp,
                                [8] = finalAudioID,
                                [9] = finalAudioID,
                                [10] = {[1] = true},
                                [11] = {
                                    [1] = 25,
                                    [2] = Vector3.new(0.25, 0.25, 100),
                                    [3] = BrickColor.new('Bright yellow'),
                                    [4] = 0.25,
                                    [5] = Enum.Material.SmoothPlastic,
                                    [6] = 0.25,
                                },
                                [12] = true,
                                [13] = false,
                            }))
                        end)
                    end)
                    
                    task.spawn(function()
                        pcall(function()
                            GuinRemote:FireServer(table.unpack({
                                [1] = hrp,
                                [2] = hrp,
                                [3] = Vector3.new(0, -1, 0),
                                [4] = Vector3.new(0, 0, 0),
                                [5] = hrp,
                                [6] = hrp,
                                [7] = finalAudioID,
                                [8] = finalAudioID,
                                [9] = {[1] = true},
                                [10] = {
                                    [1] = 25,
                                    [2] = Vector3.new(0.25, 0.25, 100),
                                    [3] = BrickColor.new('Bright yellow'),
                                    [4] = 0.25,
                                    [5] = Enum.Material.SmoothPlastic,
                                    [6] = 0.25,
                                },
                                [11] = true,
                                [12] = false,
                            }))
                        end)
                    end)
                end
            end
        end
    end
})

MusicTab:AddButton({
    Name = "House Audio",
    Callback = function()
        local finalAudioID = GetFinalAudioID()
        
        if not finalAudioID or selectedHouse == "" then
            return
        end
        
        local lotsFolder = workspace:FindFirstChild("001_Lots")
        if not lotsFolder then
            return
        end
        
        local house = lotsFolder:FindFirstChild(selectedHouse)
        if not house then
            return
        end
        
        local buyHouse = house:FindFirstChild("BuyHouse")
        if not buyHouse then
            return
        end
        
        local ReplicatedStorage = game:GetService("ReplicatedStorage")
        local GunSoundEvent = ReplicatedStorage:FindFirstChild("1Gu1nSound1s", true)
        
        if GunSoundEvent then
            GunSoundEvent:FireServer(workspace, finalAudioID, 1)
        end
        
        task.wait(0.3)
        
        local GuinRemote = ReplicatedStorage.RE:FindFirstChild("1Gu1n")
        
        if GuinRemote then
            task.spawn(function()
                local Sound = Instance.new("Sound")
                Sound.SoundId = "rbxassetid://" .. finalAudioID
                Sound.Volume = 1
                Sound.Looped = false
                Sound.Parent = buyHouse
                Sound:Play()
                
                Sound.Ended:Connect(function()
                    Sound:Destroy()
                end)
            end)
            
            task.spawn(function()
                pcall(function()
                    firesignal(GuinRemote.OnClientEvent, table.unpack({
                        [1] = game:GetService("Players").LocalPlayer,
                        [2] = buyHouse,
                        [3] = buyHouse,
                        [4] = Vector3.new(0, -1, 0),
                        [5] = Vector3.new(0, 0, 0),
                        [6] = buyHouse,
                        [7] = buyHouse,
                        [8] = finalAudioID,
                        [9] = finalAudioID,
                        [10] = {[1] = true},
                        [11] = {
                            [1] = 25,
                            [2] = Vector3.new(0.25, 0.25, 100),
                            [3] = BrickColor.new('Bright yellow'),
                            [4] = 0.25,
                            [5] = Enum.Material.SmoothPlastic,
                            [6] = 0.25,
                        },
                        [12] = true,
                        [13] = false,
                    }))
                end)
            end)
            
            task.spawn(function()
                pcall(function()
                    GuinRemote:FireServer(table.unpack({
                        [1] = buyHouse,
                        [2] = buyHouse,
                        [3] = Vector3.new(0, -1, 0),
                        [4] = Vector3.new(0, 0, 0),
                        [5] = buyHouse,
                        [6] = buyHouse,
                        [7] = finalAudioID,
                        [8] = finalAudioID,
                        [9] = {[1] = true},
                        [10] = {
                            [1] = 25,
                            [2] = Vector3.new(0.25, 0.25, 100),
                            [3] = BrickColor.new('Bright yellow'),
                            [4] = 0.25,
                            [5] = Enum.Material.SmoothPlastic,
                            [6] = 0.25,
                        },
                        [11] = true,
                        [12] = false,
                    }))
                end)
            end)
        end
    end
})

MusicTab:AddButton({
    Name = "Audio All Player",
    Callback = function()
        local finalAudioID = GetFinalAudioID()
        
        if not finalAudioID then
            return
        end
        
        local Players = game:GetService("Players")
        local ReplicatedStorage = game:GetService("ReplicatedStorage")
        
        local GunSoundEvent = ReplicatedStorage:FindFirstChild("1Gu1nSound1s", true)
        
        if GunSoundEvent then
            GunSoundEvent:FireServer(workspace, finalAudioID, 1)
        end
        
        task.wait(0.1)
        
        local GuinRemote = ReplicatedStorage.RE:FindFirstChild("1Gu1n")
        
        if GuinRemote then
            local allPlayers = Players:GetPlayers()
            
            for _, player in pairs(allPlayers) do
                local character = player.Character
                if character and character:FindFirstChild("HumanoidRootPart") then
                    local hrp = character.HumanoidRootPart
                    
                    task.spawn(function()
                        local Sound = Instance.new("Sound")
                        Sound.SoundId = "rbxassetid://" .. finalAudioID
                        Sound.Volume = 1
                        Sound.Looped = false
                        Sound.Parent = hrp
                        Sound:Play()
                        
                        Sound.Ended:Connect(function()
                            Sound:Destroy()
                        end)
                    end)
                    
                    task.spawn(function()
                        pcall(function()
                            firesignal(GuinRemote.OnClientEvent, table.unpack({
                                [1] = player,
                                [2] = hrp,
                                [3] = hrp,
                                [4] = Vector3.new(0, -1, 0),
                                [5] = Vector3.new(0, 0, 0),
                                [6] = hrp,
                                [7] = hrp,
                                [8] = finalAudioID,
                                [9] = finalAudioID,
                                [10] = {[1] = true},
                                [11] = {
                                    [1] = 25,
                                    [2] = Vector3.new(0.25, 0.25, 100),
                                    [3] = BrickColor.new('Bright yellow'),
                                    [4] = 0.25,
                                    [5] = Enum.Material.SmoothPlastic,
                                    [6] = 0.25,
                                },
                                [12] = true,
                                [13] = false,
                            }))
                        end)
                    end)
                    
                    task.spawn(function()
                        pcall(function()
                            GuinRemote:FireServer(table.unpack({
                                [1] = hrp,
                                [2] = hrp,
                                [3] = Vector3.new(0, -1, 0),
                                [4] = Vector3.new(0, 0, 0),
                                [5] = hrp,
                                [6] = hrp,
                                [7] = finalAudioID,
                                [8] = finalAudioID,
                                [9] = {[1] = true},
                                [10] = {
                                    [1] = 25,
                                    [2] = Vector3.new(0.25, 0.25, 100),
                                    [3] = BrickColor.new('Bright yellow'),
                                    [4] = 0.25,
                                    [5] = Enum.Material.SmoothPlastic,
                                    [6] = 0.25,
                                },
                                [11] = true,
                                [12] = false,
                            }))
                        end)
                    end)
                    
                    task.wait(0.3)
                end
            end
        end
    end
})

MusicTab:AddButton({
    Name = "House Audio All",
    Callback = function()
        local finalAudioID = GetFinalAudioID()
        
        if not finalAudioID then
            return
        end
        
        local lotsFolder = workspace:FindFirstChild("001_Lots")
        if not lotsFolder then
            return
        end
        
        local ReplicatedStorage = game:GetService("ReplicatedStorage")
        
        local GunSoundEvent = ReplicatedStorage:FindFirstChild("1Gu1nSound1s", true)
        
        if GunSoundEvent then
            GunSoundEvent:FireServer(workspace, finalAudioID, 1)
        end
        
        task.wait(0.3)
        
        local GuinRemote = ReplicatedStorage.RE:FindFirstChild("1Gu1n")
        
        if GuinRemote then
            for _, house in pairs(lotsFolder:GetChildren()) do
                if house:IsA("Model") then
                    local buyHouse = house:FindFirstChild("BuyHouse")
                    if buyHouse then
                        task.spawn(function()
                            local Sound = Instance.new("Sound")
                            Sound.SoundId = "rbxassetid://" .. finalAudioID
                            Sound.Volume = 1
                            Sound.Looped = false
                            Sound.Parent = buyHouse
                            Sound:Play()
                            
                            Sound.Ended:Connect(function()
                                Sound:Destroy()
                            end)
                        end)
                        
                        task.spawn(function()
                            pcall(function()
                                firesignal(GuinRemote.OnClientEvent, table.unpack({
                                    [1] = game:GetService("Players").LocalPlayer,
                                    [2] = buyHouse,
                                    [3] = buyHouse,
                                    [4] = Vector3.new(0, -1, 0),
                                    [5] = Vector3.new(0, 0, 0),
                                    [6] = buyHouse,
                                    [7] = buyHouse,
                                    [8] = finalAudioID,
                                    [9] = finalAudioID,
                                    [10] = {[1] = true},
                                    [11] = {
                                        [1] = 25,
                                        [2] = Vector3.new(0.25, 0.25, 100),
                                        [3] = BrickColor.new('Bright yellow'),
                                        [4] = 0.25,
                                        [5] = Enum.Material.SmoothPlastic,
                                        [6] = 0.25,
                                    },
                                    [12] = true,
                                    [13] = false,
                                }))
                            end)
                        end)
                        
                        task.spawn(function()
                            pcall(function()
                                GuinRemote:FireServer(table.unpack({
                                    [1] = buyHouse,
                                    [2] = buyHouse,
                                    [3] = Vector3.new(0, -1, 0),
                                    [4] = Vector3.new(0, 0, 0),
                                    [5] = buyHouse,
                                    [6] = buyHouse,
                                    [7] = finalAudioID,
                                    [8] = finalAudioID,
                                    [9] = {[1] = true},
                                    [10] = {
                                        [1] = 25,
                                        [2] = Vector3.new(0.25, 0.25, 100),
                                        [3] = BrickColor.new('Bright yellow'),
                                        [4] = 0.25,
                                        [5] = Enum.Material.SmoothPlastic,
                                        [6] = 0.25,
                                    },
                                    [11] = true,
                                    [12] = false,
                                }))
                            end)
                        end)
                        
                        task.wait(0.1)
                    end
                end
            end
        end
    end
})

-- ==================== DECOY ADMIN TABS (not functional, bait for Discord) ====================
-- Every button/dropdown below is cosmetic: pressing or changing any of them does nothing except
-- show a notification telling the person to join the Discord to get real admin access.
local function NotifyJoinDiscord()
    pcall(function()
        game:GetService("StarterGui"):SetCore("SendNotification", {
            Title = "Admin Panel",
            Text = "JOIN DISCORD TO ACCESS ADMIN PANEL",
            Duration = 6,
        })
    end)
end

local AdminTab = Window:MakeTab({"Admin", "crown"})

AdminTab:AddSection({Name = "Admin"})

AdminTab:AddDropdown({
    Name = "Target Player",
    Options = {"Select Player"},
    Default = "Select Player",
    Callback = function()
        NotifyJoinDiscord()
    end
})

local adminButtons = {
    "Update List", "BAN", "KICK", "BAN ALL", "KICK ALL",
    "KILL", "KILL ALL", "EXPLODE ALL", "JAIL ALL", "UNJAIL ALL", "VERIFY",
}
for _, name in ipairs(adminButtons) do
    AdminTab:AddButton({
        Name = name,
        Callback = function()
            NotifyJoinDiscord()
        end
    })
end

local JumpscareDecoyTab = Window:MakeTab({"Jumpscare", "ghost"})
JumpscareDecoyTab:AddButton({
    Name = "JUMPSCARE",
    Callback = function()
        NotifyJoinDiscord()
    end
})

local EffectsTab = Window:MakeTab({"Special", "sparkles"})

-- ==================== REAL EFFECTS (chat-relay, same idea as the staff Commands tab) ====================
-- How this actually works, read before testing:
-- A button here broadcasts a real Roblox chat message (e.g. "/qfx blackhole PlayerName") in the
-- server's default chat channel. EVERY client that is ALSO running this Quantum Hub script listens
-- for that message, and if the named target matches their OWN LocalPlayer.Name, THEY apply the
-- effect to themselves (real Health change, real character velocity) and play the visual/sound
-- locally on their OWN screen. That is also how the Commands tab's kill/kick/etc already work.
-- This means: it can only ever affect another player who is ALSO running this hub. It cannot do
-- anything to a normal player in the server who hasn't injected this script, because nobody else
-- is running this code to react to the message.
-- The chat message itself IS visible as ordinary text in everyone's chat box (same as every other
-- command in this script) since it's sent through the real TextChatService channel.
local EffectsChat = game:GetService("TextChatService")
local EffectsPlayers = game:GetService("Players")
local EffectsLocalPlayer = EffectsPlayers.LocalPlayer
local EffectsTween = game:GetService("TweenService")
local EffectsDebris = game:GetService("Debris")

-- PLACEHOLDERS: these are not verified to be real/working sound ids, swap each for an asset id
-- you've uploaded or checked yourself before relying on this.
local EFFECT_SOUNDS = {
    Blackhole = "rbxassetid://9046992365",
    Meteor    = "rbxassetid://9046992365",
    Nuke      = "rbxassetid://9046992365",
    Tsunami   = "rbxassetid://9046992365",
}

local function PlayEffectSound(id, volume)
    pcall(function()
        local s = Instance.new("Sound")
        s.SoundId = id
        s.Volume = volume or 2
        s.Parent = workspace
        s:Play()
        EffectsDebris:AddItem(s, 10)
    end)
end

local function EffectsSendCommand(effect, target)
    pcall(function()
        local channel = EffectsChat.TextChannels:FindFirstChild("RBXGeneral") or EffectsChat.TextChannels:GetChildren()[1]
        if channel then
            channel:SendAsync("/qfx " .. effect .. " " .. target)
        end
    end)
end

-- Runs locally, on whichever client's name matched the target. "me" = that client's own Character/Humanoid.
local function RunBlackhole()
    local char = EffectsLocalPlayer.Character
    local hrp = char and char:FindFirstChild("HumanoidRootPart")
    local humanoid = char and char:FindFirstChildOfClass("Humanoid")
    if not (char and hrp and humanoid) then return end

    PlayEffectSound(EFFECT_SOUNDS.Blackhole, 2.5)

    local hole = Instance.new("Part")
    hole.Shape = Enum.PartType.Ball
    hole.Size = Vector3.new(2, 2, 2)
    hole.Anchored = true
    hole.CanCollide = false
    hole.Color = Color3.fromRGB(0, 0, 0)
    hole.Material = Enum.Material.Neon
    hole.Position = hrp.Position + Vector3.new(0, 3, -6)
    hole.Parent = workspace
    EffectsTween:Create(hole, TweenInfo.new(1.2), { Size = Vector3.new(14, 14, 14) }):Play()

    local startCFrame = hrp.CFrame
    local targetPos = hole.Position
    local duration = 1.6
    local startTime = os.clock()
    local conn
    conn = game:GetService("RunService").Heartbeat:Connect(function()
        local t = math.clamp((os.clock() - startTime) / duration, 0, 1)
        if not hrp.Parent then conn:Disconnect() return end
        hrp.CFrame = CFrame.new(startCFrame.Position:Lerp(targetPos, t))
        if t >= 1 then
            conn:Disconnect()
        end
    end)

    task.delay(duration, function()
        humanoid.Health = 0
        hole:Destroy()
    end)
end

local function RunMeteorRain()
    local char = EffectsLocalPlayer.Character
    local hrp = char and char:FindFirstChild("HumanoidRootPart")
    local humanoid = char and char:FindFirstChildOfClass("Humanoid")
    if not (char and hrp and humanoid) then return end

    PlayEffectSound(EFFECT_SOUNDS.Meteor, 2.5)

    for i = 1, 14 do
        task.spawn(function()
            task.wait((i - 1) * 0.12)
            if not hrp.Parent then return end
            local meteor = Instance.new("Part")
            meteor.Shape = Enum.PartType.Ball
            meteor.Size = Vector3.new(3, 3, 3)
            meteor.Color = Color3.fromRGB(120, 40, 10)
            meteor.Material = Enum.Material.Slate
            meteor.CanCollide = false
            meteor.Anchored = true
            local offset = Vector3.new(math.random(-12, 12), 0, math.random(-12, 12))
            meteor.Position = hrp.Position + offset + Vector3.new(0, 60, 0)
            meteor.Parent = workspace
            EffectsTween:Create(meteor, TweenInfo.new(0.5, Enum.EasingStyle.Linear), {
                Position = hrp.Position + offset,
            }):Play()
            task.delay(0.5, function()
                local boom = Instance.new("Explosion")
                boom.BlastRadius = 0
                boom.BlastPressure = 0
                boom.Position = meteor.Position
                boom.Parent = workspace
                meteor:Destroy()
            end)
        end)
    end

    task.delay(2, function()
        if humanoid and humanoid.Parent then
            humanoid.Health = humanoid.MaxHealth / 2
        end
    end)
end

local function RunNuke()
    local playerGui = EffectsLocalPlayer:FindFirstChild("PlayerGui")
    if not playerGui then return end
    local char = EffectsLocalPlayer.Character
    local humanoid = char and char:FindFirstChildOfClass("Humanoid")

    PlayEffectSound(EFFECT_SOUNDS.Nuke, 3)

    local gui = Instance.new("ScreenGui")
    gui.IgnoreGuiInset = true
    gui.DisplayOrder = 2000
    gui.Parent = playerGui

    local flash = Instance.new("Frame")
    flash.Size = UDim2.new(1, 0, 1, 0)
    flash.BackgroundColor3 = Color3.new(1, 1, 1)
    flash.BackgroundTransparency = 1
    flash.Parent = gui

    EffectsTween:Create(flash, TweenInfo.new(0.15), { BackgroundTransparency = 0 }):Play()
    task.wait(0.15)

    -- camera shake
    local camera = workspace.CurrentCamera
    task.spawn(function()
        for i = 1, 20 do
            if camera then
                camera.CFrame = camera.CFrame * CFrame.new(math.random(-1, 1) * 0.3, math.random(-1, 1) * 0.3, 0)
            end
            task.wait(0.03)
        end
    end)

    EffectsTween:Create(flash, TweenInfo.new(1.2), { BackgroundTransparency = 1 }):Play()
    task.delay(1.3, function()
        gui:Destroy()
        if humanoid and humanoid.Parent then
            humanoid.Health = 0
        end
    end)
end

local function RunTsunami()
    local char = EffectsLocalPlayer.Character
    local hrp = char and char:FindFirstChild("HumanoidRootPart")
    if not (char and hrp) then return end

    PlayEffectSound(EFFECT_SOUNDS.Tsunami, 2.5)

    local wave = Instance.new("Part")
    wave.Size = Vector3.new(40, 20, 4)
    wave.Color = Color3.fromRGB(30, 90, 180)
    wave.Material = Enum.Material.Glass
    wave.Transparency = 0.3
    wave.Anchored = true
    wave.CanCollide = false
    wave.CFrame = hrp.CFrame * CFrame.new(0, 0, -40)
    wave.Parent = workspace
    EffectsTween:Create(wave, TweenInfo.new(1), { CFrame = hrp.CFrame * CFrame.new(0, 0, 10) }):Play()

    task.delay(0.8, function()
        local vel = Instance.new("LinearVelocity")
        vel.MaxForce = math.huge
        vel.VectorVelocity = (hrp.CFrame.LookVector * 90) + Vector3.new(0, 60, 0)
        vel.Attachment0 = hrp:FindFirstChildOfClass("Attachment") or Instance.new("Attachment", hrp)
        vel.Parent = hrp
        EffectsDebris:AddItem(vel, 1)
    end)

    task.delay(1.2, function()
        wave:Destroy()
    end)
end

local EFFECT_RUNNERS = {
    blackhole = RunBlackhole,
    meteor = RunMeteorRain,
    nuke = RunNuke,
    tsunami = RunTsunami,
}

-- Anyone with the hub can trigger this on anyone else with the hub; not staff-gated on purpose,
-- since this tab lives in the public Quantum Hub, not the staff-only panel.
local function OnEffectsChatMessage(text)
    if not text then return end
    local effect, target = text:match("^/qfx%s+(%a+)%s+(%S+)$")
    if not effect or not target then return end
    if target:lower() ~= EffectsLocalPlayer.Name:lower() then return end
    local runner = EFFECT_RUNNERS[effect:lower()]
    if runner then
        task.spawn(runner)
    end
end

local function EffectsConnectChannel(channel)
    if not channel or not channel.IsA or not channel:IsA("TextChannel") then return end
    channel.MessageReceived:Connect(function(msg)
        OnEffectsChatMessage(msg.Text)
    end)
end
for _, ch in pairs(EffectsChat.TextChannels:GetChildren()) do
    EffectsConnectChannel(ch)
end
EffectsChat.TextChannels.ChildAdded:Connect(EffectsConnectChannel)

EffectsTab:AddSection({Name = "Target"})

local effectsSelectedTarget = nil
local function EffectsGetPlayerList()
    local names = {}
    for _, p in ipairs(EffectsPlayers:GetPlayers()) do
        if p.Name ~= EffectsLocalPlayer.Name then
            table.insert(names, p.Name)
        end
    end
    return names
end

local effectsTargetDropdown = EffectsTab:AddDropdown({
    Name = "Target Player",
    Options = EffectsGetPlayerList(),
    Default = "",
    Callback = function(value)
        effectsSelectedTarget = value
    end
})

EffectsPlayers.PlayerAdded:Connect(function()
    task.wait(0.2)
    if effectsTargetDropdown then effectsTargetDropdown:Set(EffectsGetPlayerList()) end
end)
EffectsPlayers.PlayerRemoving:Connect(function()
    task.wait(0.2)
    if effectsTargetDropdown then effectsTargetDropdown:Set(EffectsGetPlayerList()) end
end)

EffectsTab:AddSection({Name = "Effects"})

local function EffectsFireButton(effectKey)
    if not effectsSelectedTarget or effectsSelectedTarget == "" then
        pcall(function()
            game:GetService("StarterGui"):SetCore("SendNotification", {
                Title = "Effects", Text = "Pick a target first.", Duration = 4,
            })
        end)
        return
    end
    EffectsSendCommand(effectKey, effectsSelectedTarget)
end

EffectsTab:AddButton({
    Name = "BLACKHOLE",
    Desc = "Target gets sucked in and dies.",
    Callback = function() EffectsFireButton("blackhole") end
})

EffectsTab:AddButton({
    Name = "METEOR RAIN",
    Desc = "Meteors fall on target; drops them to half HP, doesn't kill.",
    Callback = function() EffectsFireButton("meteor") end
})

EffectsTab:AddButton({
    Name = "NUKE",
    Desc = "Fast white-flash + heavy sound on target's screen, then they die.",
    Callback = function() EffectsFireButton("nuke") end
})

EffectsTab:AddButton({
    Name = "TSUNAMI",
    Desc = "A wave sweeps the target away.",
    Callback = function() EffectsFireButton("tsunami") end
})
-- ==================== END REAL EFFECTS ====================


local AnnouncementDecoyTab = Window:MakeTab({"Announcement", "megaphone"})
AnnouncementDecoyTab:AddButton({
    Name = "ANNOUNCE",
    Callback = function()
        NotifyJoinDiscord()
    end
})
-- ==================== END DECOY ADMIN TABS ====================
