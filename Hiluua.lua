-- STEAL A BRAINROT: AUTO BUY + AUTO STEAL + NOCLIP
local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local lp = Players.LocalPlayer

local S = { on = false, maxPrice = 1000000, filter = "", tp = true, bought = 0,
            steal = false, stolen = 0, noclip = false, home = nil, homeRadius = 40 }
local cooldown, stealCd = {}, {}

local function parsePrice(str)
    if not str then return nil end
    str = tostring(str):lower():gsub(",", "")
    local num, suf = str:match("([%d%.]+)%s*([kmbt]?)")
    num = tonumber(num)
    if not num then return nil end
    local mult = { k = 1e3, m = 1e6, b = 1e9, t = 1e12 }
    return num * (mult[suf] or 1)
end

local function getInfo(prompt)
    local model = prompt:FindFirstAncestorOfClass("Model")
    local text = (prompt.ObjectText or "") .. " " .. (prompt.ActionText or "")
    local price = nil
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

local function promptText(p)
    return ((p.ActionText or "") .. " " .. (p.ObjectText or "")):lower()
end

local function isBuyPrompt(p)
    if not p:IsA("ProximityPrompt") or not p.Enabled then return false end
    local t = promptText(p)
    return t:find("purchase") or t:find("buy")
end

local function isStealPrompt(p)
    if not p:IsA("ProximityPrompt") or not p.Enabled then return false end
    return promptText(p):find("steal") ~= nil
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
        fireproximityprompt(p)
    else
        p:InputHoldBegin(); task.wait(0.05); p:InputHoldEnd()
    end
end

local function buy(p)
    local hrp = lp.Character and lp.Character:FindFirstChild("HumanoidRootPart")
    if not hrp then return end
    local part = promptPart(p)
    local origin = hrp.CFrame
    if S.tp and part then hrp.CFrame = part.CFrame + Vector3.new(0, 3, 0) end
    task.wait(0.08)
    fire(p)
    S.bought += 1
    task.wait(0.1)
    if S.tp then hrp.CFrame = origin end
end

local function steal(p)
    local hrp = lp.Character and lp.Character:FindFirstChild("HumanoidRootPart")
    local part = promptPart(p)
    if not hrp or not part or not S.home then return end
    hrp.CFrame = part.CFrame + Vector3.new(0, 3, 0)
    task.wait(0.15)
    fire(p)
    task.wait(0.25)
    S.stolen += 1
    hrp.CFrame = S.home
end

-- auto buy loop
task.spawn(function()
    while true do
        task.wait(0.15)
        if S.on and not S.steal then
            for _, d in ipairs(workspace:GetDescendants()) do
                if not S.on then break end
                if isBuyPrompt(d) and (not cooldown[d] or tick() - cooldown[d] > 2) then
                    local price, names = getInfo(d)
                    local okPrice = (not price) or price <= S.maxPrice
                    local okName = S.filter == "" or names:find(S.filter:lower(), 1, true)
                    if okPrice and okName then
                        cooldown[d] = tick()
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
        task.wait(0.3)
        if S.steal and S.home then
            for _, d in ipairs(workspace:GetDescendants()) do
                if not S.steal then break end
                if isStealPrompt(d) and (not stealCd[d] or tick() - stealCd[d] > 3) then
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

-- noclip
RunService.Stepped:Connect(function()
    if S.noclip and lp.Character then
        for _, v in ipairs(lp.Character:GetDescendants()) do
            if v:IsA("BasePart") and v.CanCollide then v.CanCollide = false end
        end
    end
end)

-- GUI
local parent = (gethui and gethui()) or game:GetService("CoreGui")
local old = parent:FindFirstChild("BrainrotBuyGUI")
if old then old:Destroy() end

local gui = Instance.new("ScreenGui")
gui.Name = "BrainrotBuyGUI"; gui.ResetOnSpawn = false; gui.Parent = parent

local FULL = UDim2.new(0, 230, 0, 310)
local frame = Instance.new("Frame", gui)
frame.Size = FULL
frame.Position = UDim2.new(0.5, -115, 0.25, 0)
frame.BackgroundColor3 = Color3.fromRGB(20, 20, 28)
frame.BorderSizePixel = 0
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

local body = Instance.new("Frame", frame)
body.Size = UDim2.new(1, 0, 1, -34); body.Position = UDim2.new(0, 0, 0, 34)
body.BackgroundTransparency = 1

local OFF, ON = Color3.fromRGB(40, 40, 55), Color3.fromRGB(40, 160, 90)

local function mkBtn(text, y)
    local b = Instance.new("TextButton", body)
    b.Size = UDim2.new(1, -20, 0, 30); b.Position = UDim2.new(0, 10, 0, y)
    b.Text = text; b.Font = Enum.Font.GothamBold; b.TextSize = 14
    b.BackgroundColor3 = OFF; b.TextColor3 = Color3.new(1, 1, 1)
    Instance.new("UICorner", b)
    return b
end

local function mkBox(placeholder, default, y)
    local t = Instance.new("TextBox", body)
    t.Size = UDim2.new(1, -20, 0, 30); t.Position = UDim2.new(0, 10, 0, y)
    t.PlaceholderText = placeholder; t.Text = default
    t.Font = Enum.Font.Gotham; t.TextSize = 13; t.ClearTextOnFocus = false
    t.BackgroundColor3 = Color3.fromRGB(32, 32, 44); t.TextColor3 = Color3.new(1, 1, 1)
    t.PlaceholderColor3 = Color3.fromRGB(130, 130, 150)
    Instance.new("UICorner", t)
    return t
end

local toggle = mkBtn("Auto Buy: OFF", 0)
local priceBox = mkBox("Max price (e.g. 500K, 2M)", "1M", 38)
local nameBox = mkBox("Name filter (blank = any)", "", 76)
local tpBtn = mkBtn("Teleport to buy: ON", 114)
local stealBtn = mkBtn("Auto Steal: OFF", 152)
local clipBtn = mkBtn("Noclip: OFF", 190)
local status = Instance.new("TextLabel", body)
status.Size = UDim2.new(1, -20, 0, 24); status.Position = UDim2.new(0, 10, 0, 228)
status.BackgroundTransparency = 1; status.Text = "Bought: 0 | Stolen: 0"
status.TextColor3 = Color3.fromRGB(180, 180, 200); status.Font = Enum.Font.Gotham; status.TextSize = 13

toggle.MouseButton1Click:Connect(function()
    S.on = not S.on
    toggle.Text = "Auto Buy: " .. (S.on and "ON" or "OFF")
    toggle.BackgroundColor3 = S.on and ON or OFF
end)
tpBtn.MouseButton1Click:Connect(function()
    S.tp = not S.tp
    tpBtn.Text = "Teleport to buy: " .. (S.tp and "ON" or "OFF")
end)
stealBtn.MouseButton1Click:Connect(function()
    S.steal = not S.steal
    if S.steal then
        local hrp = lp.Character and lp.Character:FindFirstChild("HumanoidRootPart")
        if hrp then S.home = hrp.CFrame else S.steal = false end
    end
    stealBtn.Text = "Auto Steal: " .. (S.steal and "ON" or "OFF")
    stealBtn.BackgroundColor3 = S.steal and ON or OFF
end)
clipBtn.MouseButton1Click:Connect(function()
    S.noclip = not S.noclip
    clipBtn.Text = "Noclip: " .. (S.noclip and "ON" or "OFF")
    clipBtn.BackgroundColor3 = S.noclip and ON or OFF
end)
priceBox.FocusLost:Connect(function() S.maxPrice = parsePrice(priceBox.Text) or S.maxPrice end)
nameBox.FocusLost:Connect(function() S.filter = nameBox.Text end)

local open = true
mini.MouseButton1Click:Connect(function()
    open = not open
    body.Visible = open
    frame.Size = open and FULL or UDim2.new(0, 230, 0, 34)
    mini.Text = open and "-" or "+"
end)

task.spawn(function()
    while gui.Parent do
        status.Text = "Bought: " .. S.bought .. " | Stolen: " .. S.stolen
        task.wait(0.5)
    end
end)

-- drag (mouse + touch)
local dragging, dragStart, startPos
frame.InputBegan:Connect(function(i)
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
