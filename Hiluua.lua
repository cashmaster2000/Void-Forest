-- STEAL A BRAINROT HUB: BUY / STEAL / NOCLIP / GOD / LOCK / CODES
local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local RepS = game:GetService("ReplicatedStorage")
local lp = Players.LocalPlayer

local S = {
    buy = false, maxPrice = 1000000, filter = "", tp = true, bought = 0,
    steal = false, stolen = 0, noclip = false, god = false, lock = false,
    instant = false, home = nil, homeRadius = 40, codes = {}
}
local buyCd, stealCd, lockCd = {}, {}, {}

-- helpers
local function getHRP()
    local c = lp.Character
    return c and (c:FindFirstChild("HumanoidRootPart") or c:FindFirstChild("Torso"))
end

local function parsePrice(str)
    if not str then return nil end
    str = tostring(str):lower():gsub(",", "")
    local num, suf = str:match("([%d%.]+)%s*([kmbt]?)")
    num = tonumber(num)
    if not num then return nil end
    return num * ({ k = 1e3, m = 1e6, b = 1e9, t = 1e12 })[suf or ""] or num
end

local function getInfo(prompt)
    local model = prompt:FindFirstAncestorOfClass("Model")
    local text = (prompt.ObjectText or "") .. " " .. (prompt.ActionText or "")
    local price
    if text:find("%$") then price = parsePrice(text:match("%$[%d%.,]+%s*[KkMmBbTt]?")) end
    local names = (model and model.Name or "") .. " " .. (prompt.ObjectText or "")
    if model then
        for _, d in ipairs(model:GetDescendants()) do
            if d:IsA("TextLabel") and d.Text ~= "" then
                if not price and d.Text:find("%$") then
                    price = parsePrice(d.Text:match("%$[%d%.,]+%s*[KkMmBbTt]?"))
                end
                names = names .. " " .. d.Text
            end
        end
    end
    return price, names:lower()
end

local function promptText(p) return ((p.ActionText or "") .. " " .. (p.ObjectText or "")):lower() end

local function isBuyPrompt(p)
    if not p:IsA("ProximityPrompt") or not p.Enabled then return false end
    local t = promptText(p)
    return t:find("purchase") or t:find("buy")
end

local function isStealPrompt(p)
    if not p:IsA("ProximityPrompt") then return false end
    local t = promptText(p)
    return t:find("steal") or t:find("grab") or t:find("take")
end

local function promptPart(p)
    local par = p.Parent
    if par:IsA("BasePart") then return par end
    if par:IsA("Attachment") then return par.Parent end
    local m = p:FindFirstAncestorOfClass("Model")
    return m and (m.PrimaryPart or m:FindFirstChildWhichIsA("BasePart", true))
end

local function fire(p)
    p.HoldDuration = 0
    if fireproximityprompt then
        pcall(fireproximityprompt, p, 1)
    else
        p:InputHoldBegin(); task.wait(0.05); p:InputHoldEnd()
    end
end

-- buy
local function buy(p)
    local hrp = getHRP()
    if not hrp then return end
    local part = promptPart(p)
    local origin = hrp.CFrame
    p.RequiresLineOfSight = false
    p.MaxActivationDistance = 60
    if S.tp and part then hrp.CFrame = part.CFrame + Vector3.new(0, 3, 0) end
    task.wait(S.instant and 0.02 or 0.08)
    fire(p)
    S.bought += 1
    task.wait(S.instant and 0.03 or 0.1)
    if S.tp then hrp.CFrame = origin end
end

-- steal
local function steal(p)
    local hrp = getHRP()
    local part = promptPart(p)
    if not hrp or not part then return end
    p.RequiresLineOfSight = false
    p.MaxActivationDistance = 60
    p.HoldDuration = 0
    hrp.CFrame = part.CFrame + Vector3.new(0, 3, 0)
    task.wait(S.instant and 0.05 or 0.25)
    local t0 = tick()
    while not p.Enabled and tick() - t0 < 1.5 do task.wait() end
    if p.Enabled then
        fire(p)
        if not S.instant then task.wait(0.1); fire(p) end
        task.wait(S.instant and 0.1 or 0.4)
        S.stolen += 1
    end
    if S.home then hrp.CFrame = S.home end
end

-- auto buy loop
task.spawn(function()
    while true do
        task.wait(S.instant and 0.03 or 0.15)
        if S.buy and not S.steal then
            for _, d in ipairs(workspace:GetDescendants()) do
                if not S.buy then break end
                if isBuyPrompt(d) and (not buyCd[d] or tick() - buyCd[d] > 2) then
                    local price, names = getInfo(d)
                    local okPrice = (not price) or price <= S.maxPrice
                    local okName = S.filter == "" or names:find(S.filter:lower(), 1, true)
                    if okPrice and okName then
                        buyCd[d] = tick()
                        pcall(buy, d)
                    end
                end
            end
        end
    end
end)

-- auto steal loop
task.spawn(function()
    while true do
        task.wait(S.instant and 0.05 or 0.3)
        if S.steal and S.home then
            for _, d in ipairs(workspace:GetDescendants()) do
                if not S.steal then break end
                if d:IsA("ProximityPrompt") and isStealPrompt(d)
                    and (not stealCd[d] or tick() - stealCd[d] > 3) then
                    local part = promptPart(d)
                    if part and (part.Position - S.home.Position).Magnitude > S.homeRadius then
                        local _, names = getInfo(d)
                        if S.filter == "" or names:find(S.filter:lower(), 1, true) then
                            stealCd[d] = tick()
                            pcall(steal, d)
                        end
                    end
                end
            end
        end
    end
end)

-- auto lock base
task.spawn(function()
    while true do
        task.wait(1)
        local hrp = getHRP()
        if S.lock and S.home and hrp and (hrp.Position - S.home.Position).Magnitude < S.homeRadius + 20 then
            for _, d in ipairs(workspace:GetDescendants()) do
                local isPrompt = d:IsA("ProximityPrompt")
                local isClick = d:IsA("ClickDetector")
                if (isPrompt or isClick) and (not lockCd[d] or tick() - lockCd[d] > 5) then
                    local part = isPrompt and promptPart(d) or d.Parent
                    local txt = isPrompt and promptText(d) or (d.Parent and d.Parent.Name:lower() or "")
                    if part and part:IsA("BasePart") and txt:find("lock")
                        and (part.Position - S.home.Position).Magnitude < S.homeRadius + 20 then
                        if not isPrompt or d.Enabled then
                            lockCd[d] = tick()
                            if isPrompt then fire(d)
                            elseif fireclickdetector then pcall(fireclickdetector, d) end
                        end
                    end
                end
            end
        end
    end
end)

-- noclip + godmode
RunService.Stepped:Connect(function()
    local c = lp.Character
    if not c then return end
    if S.noclip then
        for _, v in ipairs(c:GetDescendants()) do
            if v:IsA("BasePart") and v.CanCollide then v.CanCollide = false end
        end
    end
    if S.god then
        local h = c:FindFirstChildOfClass("Humanoid")
        if h then
            pcall(function() h:SetStateEnabled(Enum.HumanoidStateType.Dead, false) end)
            h.MaxHealth = math.huge
            h.Health = math.huge
        end
    end
end)

-- code redeemer
local function redeem(code)
    local hit = 0
    for _, d in ipairs(RepS:GetDescendants()) do
        if d:IsA("RemoteEvent") or d:IsA("RemoteFunction") then
            local n = d.Name:lower()
            if n:find("redeem") or n:find("code") then
                hit += 1
                pcall(function()
                    if d:IsA("RemoteEvent") then d:FireServer(code) else d:InvokeServer(code) end
                end)
            end
        end
    end
    return hit
end

-- GUI
local parent = (gethui and gethui()) or game:GetService("CoreGui")
local old = parent:FindFirstChild("BrainrotBuyGUI")
if old then old:Destroy() end

local gui = Instance.new("ScreenGui")
gui.Name = "BrainrotBuyGUI"; gui.ResetOnSpawn = false; gui.Parent = parent

local FULL = UDim2.new(0, 240, 0, 360)
local frame = Instance.new("Frame", gui)
frame.Size = FULL; frame.Position = UDim2.new(0.5, -120, 0.15, 0)
frame.BackgroundColor3 = Color3.fromRGB(20, 20, 28); frame.BorderSizePixel = 0
Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 10)

local title = Instance.new("TextLabel", frame)
title.Size = UDim2.new(1, -40, 0, 32); title.Position = UDim2.new(0, 10, 0, 0)
title.BackgroundTransparency = 1; title.Text = "Brainrot Hub"
title.TextColor3 = Color3.fromRGB(255, 80, 200)
title.Font = Enum.Font.GothamBold; title.TextSize = 16
title.TextXAlignment = Enum.TextXAlignment.Left

local mini = Instance.new("TextButton", frame)
mini.Size = UDim2.new(0, 28, 0, 24); mini.Position = UDim2.new(1, -34, 0, 4)
mini.Text = "-"; mini.Font = Enum.Font.GothamBold; mini.TextSize = 18
mini.BackgroundColor3 = Color3.fromRGB(40, 40, 55); mini.TextColor3 = Color3.new(1, 1, 1)
Instance.new("UICorner", mini)

local body = Instance.new("ScrollingFrame", frame)
body.Size = UDim2.new(1, 0, 1, -62); body.Position = UDim2.new(0, 0, 0, 34)
body.BackgroundTransparency = 1; body.BorderSizePixel = 0
body.ScrollBarThickness = 4; body.AutomaticCanvasSize = Enum.AutomaticSize.Y
body.CanvasSize = UDim2.new(0, 0, 0, 0)
local layout = Instance.new("UIListLayout", body)
layout.Padding = UDim.new(0, 6); layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
local pad = Instance.new("UIPadding", body); pad.PaddingTop = UDim.new(0, 2); pad.PaddingBottom = UDim.new(0, 6)

local status = Instance.new("TextLabel", frame)
status.Size = UDim2.new(1, -20, 0, 24); status.Position = UDim2.new(0, 10, 1, -26)
status.BackgroundTransparency = 1; status.Text = "Bought: 0 | Stolen: 0"
status.TextColor3 = Color3.fromRGB(180, 180, 200); status.Font = Enum.Font.Gotham; status.TextSize = 13

local OFF, ON = Color3.fromRGB(40, 40, 55), Color3.fromRGB(40, 160, 90)

local function mkBtn(text)
    local b = Instance.new("TextButton", body)
    b.Size = UDim2.new(1, -20, 0, 30); b.Text = text
    b.Font = Enum.Font.GothamBold; b.TextSize = 14
    b.BackgroundColor3 = OFF; b.TextColor3 = Color3.new(1, 1, 1)
    Instance.new("UICorner", b)
    return b
end

local function mkBox(placeholder, default)
    local t = Instance.new("TextBox", body)
    t.Size = UDim2.new(1, -20, 0, 30); t.PlaceholderText = placeholder; t.Text = default
    t.Font = Enum.Font.Gotham; t.TextSize = 13; t.ClearTextOnFocus = false
    t.BackgroundColor3 = Color3.fromRGB(32, 32, 44); t.TextColor3 = Color3.new(1, 1, 1)
    t.PlaceholderColor3 = Color3.fromRGB(130, 130, 150)
    Instance.new("UICorner", t)
    return t
end

local function mkToggle(label, key, onChange)
    local b = mkBtn(label .. ": OFF")
    b.Activated:Connect(function()
        S[key] = not S[key]
        b.Text = label .. ": " .. (S[key] and "ON" or "OFF")
        b.BackgroundColor3 = S[key] and ON or OFF
        if onChange then onChange(S[key]) end
    end)
    return b
end

local function setHome()
    local hrp = getHRP()
    if hrp then S.home = hrp.CFrame end
end

mkToggle("Auto Buy", "buy")
local priceBox = mkBox("Max price (e.g. 500K, 2M)", "1M")
local nameBox = mkBox("Name filter (blank = any)", "")
mkToggle("Teleport to buy", "tp").Text = "Teleport to buy: OFF"
mkToggle("Instant Mode", "instant")
mkToggle("Auto Steal", "steal", function(on) if on then setHome() end end)
local homeBtn = mkBtn("Set Home Here")
mkToggle("Auto Lock Base", "lock", function(on) if on and not S.home then setHome() end end)
mkToggle("Noclip", "noclip")
mkToggle("Godmode", "god")
local codeBox = mkBox("Codes, comma separated", "")
local redeemBtn = mkBtn("Redeem Codes")

-- teleport toggle should start ON
S.tp = true
for _, c in ipairs(body:GetChildren()) do
    if c:IsA("TextButton") and c.Text == "Teleport to buy: OFF" then
        c.Text = "Teleport to buy: ON"; c.BackgroundColor3 = ON
    end
end

homeBtn.Activated:Connect(function()
    setHome()
    homeBtn.Text = S.home and "Home Set!" or "No character"
    task.delay(1.5, function() homeBtn.Text = "Set Home Here" end)
end)

redeemBtn.Activated:Connect(function()
    local n = 0
    for code in codeBox.Text:gmatch("[^,%s]+") do
        n += 1
        local hits = redeem(code)
        if hits == 0 then
            redeemBtn.Text = "No code remote found"
            task.delay(2, function() redeemBtn.Text = "Redeem Codes" end)
            return
        end
        task.wait(0.6)
    end
    redeemBtn.Text = "Sent " .. n .. " code(s)"
    task.delay(2, function() redeemBtn.Text = "Redeem Codes" end)
end)

priceBox.FocusLost:Connect(function() S.maxPrice = parsePrice(priceBox.Text) or S.maxPrice end)
nameBox.FocusLost:Connect(function() S.filter = nameBox.Text end)

lp.CharacterAdded:Connect(function(char)
    local hrp = char:WaitForChild("HumanoidRootPart", 5)
    if hrp and (S.steal or S.lock) and not S.home then S.home = hrp.CFrame end
end)

local open = true
mini.Activated:Connect(function()
    open = not open
    body.Visible = open; status.Visible = open
    frame.Size = open and FULL or UDim2.new(0, 240, 0, 34)
    mini.Text = open and "-" or "+"
end)

task.spawn(function()
    while gui.Parent do
        status.Text = "Bought: " .. S.bought .. " | Stolen: " .. S.stolen
        task.wait(0.5)
    end
end)

-- drag (mouse + touch), by title bar so scrolling still works
local dragging, dragStart, startPos
title.InputBegan:Connect(function(i)
    if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
        dragging, dragStart, startPos = true, i.Position, frame.Position
        i.Changed:Connect(function()
            if i.UserInputState == Enum.UserInputState.End then dragging = false end
        end)
    end
end)
UIS.InputChanged:Connect(function(i)
    if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
        local d = i.Position - dragStart
        frame.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
    end
end)
