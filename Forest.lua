--[[
================================================================================
 VOID FOREST - FOREST CLIENT  (v1.1.0)
 Single-file Roblox Luau LocalScript for "99 Nights in the Forest"-style games.

 SETUP (LocalScript version)
   1. Open a place you own / can edit in Roblox Studio.
   2. Insert a LocalScript into StarterPlayer > StarterPlayerScripts.
   3. Paste this entire file into it and press Play.
   4. Toggle the window with RightShift, or tap the round "VF" button.
   5. Verify object names in the game and edit the keyword lists in
      makeDefaults() below (Resource.Types, Kid.Keywords, Hunger.FoodKeywords).

 WHAT WORKS PURELY CLIENT-SIDE
   - Kid ESP, Resource ESP, GUI, hunger *display* (if a value can be found).

 WHAT REQUIRES SERVER SUPPORT / VERIFIED GAME INTERNALS
   - Hunger is server-authoritative. Nothing here changes it. Auto-eat only calls
     Tool:Activate() on a food Tool you hold; the server decides the result.
   - Collection uses ProximityPrompt:InputHoldBegin/End (documented, client-side).
     The server still validates distance/ownership. ClickDetector- or
     RemoteEvent-based pickups need a verified integration point: set
       _G.__VOID_FOREST_INSTANCE.Integration.CollectResource = function(inst, category) ... return true/false end
       _G.__VOID_FOREST_INSTANCE.Integration.EatFood = function(tool) ... end
     No remotes are guessed or fabricated by this script.
   - Object/attribute/tag names used for detection are configurable guesses,
     not verified game facts.

 NOTE: Configuration is not persisted between sessions (no file APIs used).
================================================================================
]]

--------------------------------------------------------------------------------
-- SECTION 2: SERVICES (declared first so duplicate-init protection can run)
--------------------------------------------------------------------------------
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local CollectionService = game:GetService("CollectionService")
local Workspace = game:GetService("Workspace")

local LocalPlayer = Players.LocalPlayer
if not LocalPlayer then
	warn("[VOID FOREST] This script must run as a LocalScript.")
	return
end

local VERSION = "1.1.0"
local GLOBAL_KEY = "__VOID_FOREST_INSTANCE"

-- Duplicate initialization prevention: unload any previous instance first.
do
	local previous = _G[GLOBAL_KEY]
	if type(previous) == "table" and type(previous.Unload) == "function" then
		pcall(previous.Unload)
	end
end

local unloaded = false
local connections = {} -- every long-lived connection is tracked here

local function track(conn)
	connections[#connections + 1] = conn
	return conn
end

-- Forward declarations (defined in later sections)
local Unload, ResetConfig

--------------------------------------------------------------------------------
-- SECTION 1: CONFIGURATION
--------------------------------------------------------------------------------
local function makeDefaults()
	return {
		Kid = {
			Enabled = true,
			ShowNames = true,
			ShowDistance = true,
			ThroughWalls = true,
			Color = Color3.fromHex("#FF35B8"),
			FillTransparency = 0.55,
			OutlineTransparency = 0,
			MaxDistance = 1000,
			MatchNames = true, -- name matching can false-positive on usernames containing "kid"
			Keywords = { "kid" },
		},
		Resource = {
			Enabled = true,
			ShowNames = true,
			ShowDistance = true,
			MaxDistance = 400,
			FillTransparency = 0.6,
			MaxVisible = 20,      -- Roblox renders max ~31 Highlights at once
			MaxVisiblePerf = 10,
			AttributeKeys = { "ItemName", "ItemType", "ResourceType", "Type" },
			Order = { "Logs", "Scrap", "Metal", "Chests" }, -- add more type names here (and in Types)
			Types = {
				Logs = { Show = true, Keywords = { "log" }, Color = Color3.fromHex("#FF8A1F") },
				Scrap = { Show = true, Keywords = { "scrap" }, Color = Color3.fromHex("#9B30FF") },
				Metal = { Show = true, Keywords = { "metal" }, Color = Color3.fromHex("#22E5FF") },
				Chests = { Show = true, Keywords = { "chest" }, Color = Color3.fromHex("#FFE23B") },
			},
		},
		Tracers = {
			Enabled = true,
			Kid = true,
			Resources = true,
			Thickness = 1.5,
			Transparency = 0.15,
			FromCenter = false, -- false = from bottom-center of the screen
		},
		Collect = {
			Enabled = false,
			Radius = 8,
			Cooldown = 0.6,
			Filters = { Logs = true, Scrap = true, Metal = true, Chests = true },
		},
		Hunger = {
			WarnThreshold = 30,
			AutoEat = false,
			EatCooldown = 6,
			AssumedMax = 100,
			Keywords = { "hunger" },
			FoodKeywords = { "apple", "carrot", "berry", "meat", "steak", "cooked", "food" },
		},
		Settings = {
			PerformanceMode = false,
			GuiScale = 1,
			ToggleKey = Enum.KeyCode.RightShift,
		},
	}
end

local Config = makeDefaults()

-- Optional, user-supplied integration points (verified game-specific logic only).
local Integration = {
	CollectResource = nil, -- function(instance, categoryName) -> boolean
	EatFood = nil,         -- function(tool)
}

--------------------------------------------------------------------------------
-- SECTION 3: UTILITY FUNCTIONS
--------------------------------------------------------------------------------
local clamp = math.clamp

local function lower(s)
	return string.lower(tostring(s))
end

local function containsPlain(haystack, needle)
	return string.find(lower(haystack), lower(needle), 1, true) ~= nil
end

local function escapePattern(s)
	return (string.gsub(s, "[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0"))
end

-- Keyword must start at a word boundary ("log" matches "Log", "Logs", not "Catalog").
local function matchesKeyword(name, keyword)
	return string.find(lower(name), "%f[%a]" .. escapePattern(lower(keyword))) ~= nil
end

local function destroy(inst)
	if typeof(inst) == "Instance" then
		pcall(inst.Destroy, inst)
	end
end

local function setProp(inst, prop, value)
	if inst[prop] ~= value then
		inst[prop] = value
	end
end

local function colorsEqual(a, b)
	return math.abs(a.R - b.R) < 0.01 and math.abs(a.G - b.G) < 0.01 and math.abs(a.B - b.B) < 0.01
end

local function tween(inst, duration, props)
	local ok, tw = pcall(function()
		return TweenService:Create(inst, TweenInfo.new(duration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), props)
	end)
	if ok and tw then
		tw:Play()
		return tw
	end
	return nil
end

-- Best part to anchor visuals/distance to; safe for missing PrimaryPart.
local function getAnchorPart(inst)
	if typeof(inst) ~= "Instance" then return nil end
	if inst:IsA("BasePart") then return inst end
	if inst:IsA("Model") then
		local primary = inst.PrimaryPart
		if primary and primary.Parent then return primary end
		return inst:FindFirstChild("HumanoidRootPart") or inst:FindFirstChildWhichIsA("BasePart", true)
	end
	return nil
end

local function getHead(character)
	return character:FindFirstChild("Head") or getAnchorPart(character)
end

local function getLocalRoot()
	local character = LocalPlayer.Character
	if not character then return nil end
	local root = character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then return root end
	return nil
end

local function isInWorld(inst)
	return typeof(inst) == "Instance" and inst.Parent ~= nil and inst:IsDescendantOf(Workspace)
end

local errCounts = {}
local function guard(name, fn, ...)
	local ok, err = pcall(fn, ...)
	if not ok then
		local n = (errCounts[name] or 0) + 1
		errCounts[name] = n
		if n <= 3 then
			warn("[VOID FOREST] " .. name .. " error: " .. tostring(err))
		end
	end
end

-- Palette --------------------------------------------------------------------
local C = {
	Bg = Color3.fromHex("#08060D"),
	Bg2 = Color3.fromHex("#120B1C"),
	Panel = Color3.fromHex("#1B1028"),
	Accent = Color3.fromHex("#8B35FF"),
	Accent2 = Color3.fromHex("#B44AFF"),
	Pink = Color3.fromHex("#FF35B8"),
	PinkHover = Color3.fromHex("#FF65CC"),
	Text = Color3.fromHex("#F5EEFF"),
	TextDim = Color3.fromHex("#A99BB8"),
	Border = Color3.fromHex("#38204D"),
	Muted = Color3.fromHex("#7C5A9C"),
}
local WHITE = Color3.new(1, 1, 1)

-- Instance builder helpers ----------------------------------------------------
local function new(className, props, children)
	local inst = Instance.new(className)
	local parent
	if props then
		for k, v in pairs(props) do
			if k == "Parent" then parent = v else inst[k] = v end
		end
	end
	if children then
		for _, child in ipairs(children) do child.Parent = inst end
	end
	if parent then inst.Parent = parent end
	return inst
end

local function corner(inst, radius)
	return new("UICorner", { CornerRadius = UDim.new(0, radius), Parent = inst })
end

local function stroke(inst, color, thickness, transparency)
	return new("UIStroke", {
		Color = color,
		Thickness = thickness or 1,
		Transparency = transparency or 0,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = inst,
	})
end

local function addGradient(inst, c1, c2, rotation)
	return new("UIGradient", {
		Color = ColorSequence.new(c1, c2),
		Rotation = rotation or 0,
		Parent = inst,
	})
end

local function makeLabel(parent, text, size, color, font, props)
	local l = new("TextLabel", {
		BackgroundTransparency = 1,
		Text = text,
		TextSize = size,
		TextColor3 = color,
		Font = font or Enum.Font.Gotham,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Center,
		Parent = parent,
	})
	if props then
		for k, v in pairs(props) do l[k] = v end
	end
	return l
end

--------------------------------------------------------------------------------
-- SHARED STATE (tracking tables; cleaned in Section 13)
--------------------------------------------------------------------------------
local espFolder = nil
local kidEntries = {}   -- [Player] = entry
local resEntries = {}   -- [Instance] = entry
local resCount = 0
local kidCount = 0
local kidDirty = true
local playerConns = {}  -- [Player] = { connections }
local tracerGui = nil      -- ScreenGui holding the pooled tracer line Frames
local tracerPool = {}
local tracerUsed = 0
local wantedList = {}      -- resource entries currently shown (tracer targets)
local ui = {}           -- live GUI widget references
local refreshers = {}   -- functions that re-sync GUI controls to Config
local activeDrag = nil  -- function(inputPosition) while a slider/window drag is active

--------------------------------------------------------------------------------
-- SECTION 4: GUI INITIALIZATION
--------------------------------------------------------------------------------
local orders = setmetatable({}, { __mode = "k" })
local function nextOrder(parent)
	local n = (orders[parent] or 0) + 1
	orders[parent] = n
	return n
end

local function notify(text)
	if not ui.footer then return end
	ui.footer.Text = text
	ui.footer.TextTransparency = 0
	local stamp = os.clock()
	ui.footerStamp = stamp
	task.delay(3, function()
		if ui.footer and ui.footerStamp == stamp then
			tween(ui.footer, 0.4, { TextTransparency = 1 })
		end
	end)
end

local function makeRow(parent, height)
	local row = new("Frame", {
		Size = UDim2.new(1, -8, 0, height),
		BackgroundColor3 = C.Panel,
		BorderSizePixel = 0,
		LayoutOrder = nextOrder(parent),
		Parent = parent,
	})
	corner(row, 8)
	local s = stroke(row, C.Border, 1)
	row.MouseEnter:Connect(function() tween(s, 0.15, { Color = C.Accent }) end)
	row.MouseLeave:Connect(function() tween(s, 0.15, { Color = C.Border }) end)
	return row, s
end

local function createSection(parent, text)
	makeLabel(parent, string.upper(text), 11, C.Accent2, Enum.Font.GothamBold, {
		Size = UDim2.new(1, -8, 0, 20),
		LayoutOrder = nextOrder(parent),
	})
end

local function createToggle(parent, text, getter, setter)
	local row = makeRow(parent, 34)
	makeLabel(row, text, 13, C.Text, Enum.Font.Gotham, {
		Size = UDim2.new(1, -70, 1, 0),
		Position = UDim2.fromOffset(12, 0),
	})
	local sw = new("TextButton", {
		Size = UDim2.fromOffset(42, 20),
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -10, 0.5, 0),
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = C.Bg,
		BorderSizePixel = 0,
		Parent = row,
	})
	corner(sw, 10)
	local swStroke = stroke(sw, C.Border, 1)
	local grad = addGradient(sw, C.Accent, C.Pink, 0)
	grad.Enabled = false
	local knob = new("Frame", {
		Size = UDim2.fromOffset(14, 14),
		Position = UDim2.fromOffset(3, 3),
		BackgroundColor3 = C.TextDim,
		BorderSizePixel = 0,
		Parent = sw,
	})
	corner(knob, 7)

	local function render()
		local on = getter() and true or false
		grad.Enabled = on
		tween(sw, 0.15, { BackgroundColor3 = on and WHITE or C.Bg })
		tween(knob, 0.15, {
			Position = on and UDim2.fromOffset(25, 3) or UDim2.fromOffset(3, 3),
			BackgroundColor3 = on and C.Text or C.TextDim,
		})
		tween(swStroke, 0.15, { Color = on and C.PinkHover or C.Border })
	end
	sw.MouseButton1Click:Connect(function()
		setter(not getter())
		render()
	end)
	render()
	refreshers[#refreshers + 1] = render
end

local function createSlider(parent, text, min, max, step, getter, setter, fmt)
	fmt = fmt or function(v) return tostring(v) end
	local row = makeRow(parent, 50)
	makeLabel(row, text, 13, C.Text, Enum.Font.Gotham, {
		Position = UDim2.fromOffset(12, 4),
		Size = UDim2.new(0.6, 0, 0, 18),
	})
	local valueLabel = makeLabel(row, "", 13, C.Accent2, Enum.Font.GothamBold, {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -12, 0, 4),
		Size = UDim2.fromOffset(110, 18),
		TextXAlignment = Enum.TextXAlignment.Right,
	})
	local track = new("Frame", {
		Position = UDim2.new(0, 12, 1, -18),
		Size = UDim2.new(1, -24, 0, 6),
		BackgroundColor3 = C.Bg,
		BorderSizePixel = 0,
		Parent = row,
	})
	corner(track, 3)
	local fill = new("Frame", {
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = WHITE,
		BorderSizePixel = 0,
		Parent = track,
	})
	corner(fill, 3)
	addGradient(fill, C.Accent, C.Pink, 0)
	local knob = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(14, 14),
		Position = UDim2.fromScale(0, 0.5),
		BackgroundColor3 = C.Text,
		BorderSizePixel = 0,
		ZIndex = 2,
		Parent = track,
	})
	corner(knob, 7)
	stroke(knob, C.Pink, 2)
	local hit = new("TextButton", {
		Position = UDim2.new(0, 12, 1, -28),
		Size = UDim2.new(1, -24, 0, 26),
		BackgroundTransparency = 1,
		Text = "",
		ZIndex = 3,
		Parent = row,
	})

	local function render()
		local v = getter()
		local rel = clamp((v - min) / (max - min), 0, 1)
		fill.Size = UDim2.fromScale(rel, 1)
		knob.Position = UDim2.fromScale(rel, 0.5)
		valueLabel.Text = fmt(v)
	end
	local function setFromX(x)
		local width = track.AbsoluteSize.X
		if width <= 0 then return end
		local rel = clamp((x - track.AbsolutePosition.X) / width, 0, 1)
		local v = min + rel * (max - min)
		v = math.floor(v / step + 0.5) * step
		v = tonumber(string.format("%.3f", clamp(v, min, max)))
		setter(v)
		render()
	end
	hit.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			setFromX(input.Position.X)
			activeDrag = function(pos) setFromX(pos.X) end
		end
	end)
	render()
	refreshers[#refreshers + 1] = render
end

local SWATCHES = {
	{ "Pink", "#FF35B8" }, { "Violet", "#B44AFF" }, { "Purple", "#9B30FF" },
	{ "Orange", "#FF8A1F" }, { "Cyan", "#22E5FF" }, { "White", "#F5EEFF" },
	{ "Red", "#FF3B3B" }, { "Yellow", "#FFE23B" },
}

local function createColorRow(parent, text, getter, setter)
	local row = makeRow(parent, 54)
	makeLabel(row, text, 13, C.Text, Enum.Font.Gotham, {
		Position = UDim2.fromOffset(12, 4),
		Size = UDim2.new(1, -24, 0, 18),
	})
	local holder = new("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(12, 28),
		Size = UDim2.new(1, -24, 0, 22),
		Parent = row,
	})
	new("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 8),
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Parent = holder,
	})
	local swatches = {}
	local function render()
		local current = getter()
		for _, sw in ipairs(swatches) do
			sw.stroke.Transparency = colorsEqual(current, sw.color) and 0 or 1
		end
	end
	for _, p in ipairs(SWATCHES) do
		local col = Color3.fromHex(p[2])
		local b = new("TextButton", {
			Size = UDim2.fromOffset(20, 20),
			BackgroundColor3 = col,
			Text = "",
			AutoButtonColor = false,
			BorderSizePixel = 0,
			Parent = holder,
		})
		corner(b, 10)
		local s = stroke(b, C.Text, 2, 1)
		b.MouseButton1Click:Connect(function()
			setter(col)
			render()
		end)
		swatches[#swatches + 1] = { btn = b, stroke = s, color = col }
	end
	render()
	refreshers[#refreshers + 1] = render
end

local function createInfoRow(parent, title)
	local row = makeRow(parent, 30)
	makeLabel(row, title, 13, C.TextDim, Enum.Font.Gotham, {
		Position = UDim2.fromOffset(12, 0),
		Size = UDim2.new(0.45, 0, 1, 0),
	})
	return makeLabel(row, "-", 13, C.Accent2, Enum.Font.GothamBold, {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -12, 0, 0),
		Size = UDim2.new(0.55, -12, 1, 0),
		TextXAlignment = Enum.TextXAlignment.Right,
		TextTruncate = Enum.TextTruncate.AtEnd,
	})
end

local function createButton(parent, text, callback)
	local btn = new("TextButton", {
		Size = UDim2.new(1, -8, 0, 34),
		BackgroundColor3 = WHITE,
		Text = text,
		TextColor3 = C.Text,
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		AutoButtonColor = false,
		BorderSizePixel = 0,
		LayoutOrder = nextOrder(parent),
		Parent = parent,
	})
	corner(btn, 8)
	addGradient(btn, C.Accent, C.Pink, 0)
	local s = stroke(btn, C.PinkHover, 1, 1)
	btn.MouseEnter:Connect(function() tween(s, 0.15, { Transparency = 0 }) end)
	btn.MouseLeave:Connect(function() tween(s, 0.15, { Transparency = 1 }) end)
	btn.MouseButton1Click:Connect(function()
		tween(btn, 0.08, { Size = UDim2.new(1, -14, 0, 31) })
		task.delay(0.09, function()
			if btn.Parent then tween(btn, 0.12, { Size = UDim2.new(1, -8, 0, 34) }) end
		end)
		callback()
	end)
	return btn
end

local function buildGui()
	local playerGui = LocalPlayer:WaitForChild("PlayerGui", 10)
	if not playerGui then
		warn("[VOID FOREST] PlayerGui unavailable; running without GUI.")
		return false
	end
	-- GUI recreation protection
	local old = playerGui:FindFirstChild("VoidForestGui")
	if old then old:Destroy() end

	local gui = new("ScreenGui", {
		Name = "VoidForestGui",
		ResetOnSpawn = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = 1000,
		IgnoreGuiInset = true,
		Parent = playerGui,
	})
	ui.gui = gui

	local window = new("Frame", {
		Name = "Window",
		Size = UDim2.fromOffset(600, 400),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		BackgroundColor3 = C.Bg,
		BorderSizePixel = 0,
		Parent = gui,
	})
	corner(window, 14)
	addGradient(stroke(window, WHITE, 1.5), C.Accent, C.Pink, 45)
	ui.window = window
	ui.scale = new("UIScale", { Scale = Config.Settings.GuiScale, Parent = window })

	-- Header -------------------------------------------------------------------
	local header = new("Frame", {
		Size = UDim2.new(1, 0, 0, 46),
		BackgroundTransparency = 1,
		Parent = window,
	})
	local logo = makeLabel(header, "VOID", 24, WHITE, Enum.Font.GothamBlack, {
		Position = UDim2.fromOffset(16, 0),
		Size = UDim2.fromOffset(62, 46),
	})
	addGradient(logo, C.Accent2, C.Pink, 0)
	makeLabel(header, "FOREST CLIENT", 10, C.Accent2, Enum.Font.GothamBold, {
		Position = UDim2.fromOffset(82, 4),
		Size = UDim2.fromOffset(120, 46),
	})
	makeLabel(header, "v" .. VERSION, 11, C.Muted, Enum.Font.GothamMedium, {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -52, 0, 0),
		Size = UDim2.fromOffset(60, 46),
		TextXAlignment = Enum.TextXAlignment.Right,
	})
	local hideBtn = new("TextButton", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -12, 0.5, 0),
		Size = UDim2.fromOffset(28, 28),
		BackgroundColor3 = C.Panel,
		Text = "-",
		TextColor3 = C.Text,
		Font = Enum.Font.GothamBold,
		TextSize = 18,
		AutoButtonColor = false,
		BorderSizePixel = 0,
		Parent = header,
	})
	corner(hideBtn, 8)
	local hideStroke = stroke(hideBtn, C.Border, 1)
	hideBtn.MouseEnter:Connect(function() tween(hideStroke, 0.15, { Color = C.PinkHover }) end)
	hideBtn.MouseLeave:Connect(function() tween(hideStroke, 0.15, { Color = C.Border }) end)
	new("Frame", {
		Position = UDim2.fromOffset(0, 46),
		Size = UDim2.new(1, 0, 0, 1),
		BackgroundColor3 = C.Border,
		BorderSizePixel = 0,
		Parent = window,
	})

	-- Window dragging (scale-based so it is independent of GUI scale)
	header.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			local startMouse = input.Position
			local startPos = window.Position
			activeDrag = function(pos)
				local viewport = gui.AbsoluteSize
				if viewport.X <= 0 or viewport.Y <= 0 then return end
				local d = pos - startMouse
				window.Position = UDim2.fromScale(
					clamp(startPos.X.Scale + d.X / viewport.X, 0.05, 0.95),
					clamp(startPos.Y.Scale + d.Y / viewport.Y, 0.05, 0.95)
				)
			end
		end
	end)

	-- Launcher (also works on touch devices)
	local launcher = new("TextButton", {
		Name = "Launcher",
		Position = UDim2.fromOffset(14, 14),
		Size = UDim2.fromOffset(40, 40),
		BackgroundColor3 = C.Bg,
		Text = "VF",
		TextColor3 = C.Text,
		Font = Enum.Font.GothamBlack,
		TextSize = 14,
		AutoButtonColor = false,
		BorderSizePixel = 0,
		Parent = gui,
	})
	corner(launcher, 20)
	addGradient(stroke(launcher, WHITE, 2), C.Accent2, C.Pink, 45)

	function ui.setVisible(v)
		window.Visible = v
	end
	function ui.toggleVisible()
		window.Visible = not window.Visible
	end
	hideBtn.MouseButton1Click:Connect(function() ui.setVisible(false) end)
	launcher.MouseButton1Click:Connect(ui.toggleVisible)

	-- Sidebar ------------------------------------------------------------------
	local sidebar = new("Frame", {
		Position = UDim2.fromOffset(10, 56),
		Size = UDim2.new(0, 150, 1, -66),
		BackgroundTransparency = 1,
		Parent = window,
	})
	local tabHolder = new("Frame", {
		Size = UDim2.new(1, 0, 1, -96),
		BackgroundTransparency = 1,
		Parent = sidebar,
	})
	new("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder, Parent = tabHolder })

	-- Player card (player info + hunger status)
	local card = new("Frame", {
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.new(1, 0, 0, 90),
		BackgroundColor3 = C.Panel,
		BorderSizePixel = 0,
		Parent = sidebar,
	})
	corner(card, 10)
	stroke(card, C.Border, 1)
	makeLabel(card, LocalPlayer.DisplayName, 13, C.Text, Enum.Font.GothamBold, {
		Position = UDim2.fromOffset(10, 6), Size = UDim2.new(1, -20, 0, 16), TextTruncate = Enum.TextTruncate.AtEnd,
	})
	makeLabel(card, "@" .. LocalPlayer.Name, 11, C.TextDim, Enum.Font.Gotham, {
		Position = UDim2.fromOffset(10, 22), Size = UDim2.new(1, -20, 0, 14), TextTruncate = Enum.TextTruncate.AtEnd,
	})
	makeLabel(card, "HUNGER", 10, C.Accent2, Enum.Font.GothamBold, {
		Position = UDim2.fromOffset(10, 40), Size = UDim2.fromOffset(60, 14),
	})
	ui.hungerText = makeLabel(card, "N/A", 11, C.Text, Enum.Font.GothamBold, {
		AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -10, 0, 40), Size = UDim2.fromOffset(70, 14),
		TextXAlignment = Enum.TextXAlignment.Right,
	})
	local barBg = new("Frame", {
		Position = UDim2.fromOffset(10, 58), Size = UDim2.new(1, -20, 0, 6),
		BackgroundColor3 = C.Bg, BorderSizePixel = 0, Parent = card,
	})
	corner(barBg, 3)
	ui.hungerFill = new("Frame", {
		Size = UDim2.fromScale(0, 1), BackgroundColor3 = C.Accent, BorderSizePixel = 0, Parent = barBg,
	})
	corner(ui.hungerFill, 3)
	ui.hungerSource = makeLabel(card, "Not detected", 10, C.Muted, Enum.Font.Gotham, {
		Position = UDim2.fromOffset(10, 68), Size = UDim2.new(1, -20, 0, 14), TextTruncate = Enum.TextTruncate.AtEnd,
	})

	-- Content ------------------------------------------------------------------
	local content = new("Frame", {
		Position = UDim2.fromOffset(170, 56),
		Size = UDim2.new(1, -180, 1, -88),
		BackgroundTransparency = 1,
		ClipsDescendants = true,
		Parent = window,
	})
	ui.footer = makeLabel(window, "", 11, C.Accent2, Enum.Font.GothamMedium, {
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 172, 1, -8),
		Size = UDim2.new(1, -184, 0, 16),
		TextTransparency = 1,
	})

	local tabs = {}
	local function selectTab(name)
		for n, t in pairs(tabs) do
			local active = (n == name)
			t.page.Visible = active
			t.indicator.Visible = active
			tween(t.button, 0.15, {
				BackgroundTransparency = active and 0 or 1,
				TextColor3 = active and C.Text or C.TextDim,
			})
		end
	end
	local function createTab(name, order)
		local page = new("ScrollingFrame", {
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ScrollBarThickness = 3,
			ScrollBarImageColor3 = C.Accent,
			CanvasSize = UDim2.new(),
			AutomaticCanvasSize = Enum.AutomaticSize.Y,
			Visible = false,
			Parent = content,
		})
		new("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder, Parent = page })
		new("UIPadding", { PaddingRight = UDim.new(0, 6), Parent = page })
		local btn = new("TextButton", {
			Size = UDim2.new(1, 0, 0, 34),
			BackgroundColor3 = C.Panel,
			BackgroundTransparency = 1,
			Text = "   " .. name,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = C.TextDim,
			Font = Enum.Font.GothamBold,
			TextSize = 13,
			AutoButtonColor = false,
			BorderSizePixel = 0,
			LayoutOrder = order,
			Parent = tabHolder,
		})
		corner(btn, 8)
		local indicator = new("Frame", {
			Size = UDim2.fromOffset(3, 18),
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.new(0, 0, 0.5, 0),
			BackgroundColor3 = C.Accent2,
			BorderSizePixel = 0,
			Visible = false,
			Parent = btn,
		})
		corner(indicator, 2)
		btn.MouseEnter:Connect(function()
			if not page.Visible then tween(btn, 0.12, { TextColor3 = C.PinkHover }) end
		end)
		btn.MouseLeave:Connect(function()
			if not page.Visible then tween(btn, 0.12, { TextColor3 = C.TextDim }) end
		end)
		btn.MouseButton1Click:Connect(function() selectTab(name) end)
		tabs[name] = { page = page, button = btn, indicator = indicator }
		return page
	end

	-- PLAYER ESP TAB -----------------------------------------------------------
	do
		local page = createTab("Player ESP", 1)
		createSection(page, "Kid ESP")
		createToggle(page, "Kid ESP", function() return Config.Kid.Enabled end, function(v) Config.Kid.Enabled = v; kidDirty = true end)
		createToggle(page, "Show usernames", function() return Config.Kid.ShowNames end, function(v) Config.Kid.ShowNames = v end)
		createToggle(page, "Show distance", function() return Config.Kid.ShowDistance end, function(v) Config.Kid.ShowDistance = v end)
		createToggle(page, "Through-wall visibility", function() return Config.Kid.ThroughWalls end, function(v) Config.Kid.ThroughWalls = v end)
		createColorRow(page, "ESP color", function() return Config.Kid.Color end, function(c) Config.Kid.Color = c end)
		createToggle(page, "Kid tracer line", function() return Config.Tracers.Kid end, function(v) Config.Tracers.Kid = v end)
		createSlider(page, "Highlight transparency", 0, 1, 0.05,
			function() return Config.Kid.FillTransparency end,
			function(v) Config.Kid.FillTransparency = v end,
			function(v) return string.format("%.2f", v) end)
		createSlider(page, "Max ESP distance", 50, 3000, 50,
			function() return Config.Kid.MaxDistance end,
			function(v) Config.Kid.MaxDistance = v end,
			function(v) return string.format("%d studs", math.floor(v)) end)
		createSection(page, "Status")
		ui.kidInfo = createInfoRow(page, "Kids detected")
	end

	-- RESOURCES TAB ------------------------------------------------------------
	do
		local page = createTab("Resources", 2)
		createSection(page, "Resource ESP")
		createToggle(page, "Resource ESP", function() return Config.Resource.Enabled end, function(v) Config.Resource.Enabled = v end)
		for _, cat in ipairs(Config.Resource.Order) do
			createToggle(page, cat, function()
				local def = Config.Resource.Types[cat]
				return def and def.Show
			end, function(v)
				if Config.Resource.Types[cat] then Config.Resource.Types[cat].Show = v end
			end)
		end
		createToggle(page, "Resource labels", function() return Config.Resource.ShowNames end, function(v) Config.Resource.ShowNames = v end)
		createToggle(page, "Resource distance", function() return Config.Resource.ShowDistance end, function(v) Config.Resource.ShowDistance = v end)
		createToggle(page, "Resource tracer lines", function() return Config.Tracers.Resources end, function(v) Config.Tracers.Resources = v end)
		createSlider(page, "Max ESP distance", 50, 2000, 50,
			function() return Config.Resource.MaxDistance end,
			function(v) Config.Resource.MaxDistance = v end,
			function(v) return string.format("%d studs", math.floor(v)) end)
		createSection(page, "ESP colors")
		for _, cat in ipairs(Config.Resource.Order) do
			createColorRow(page, cat .. " color", function()
				local def = Config.Resource.Types[cat]
				return def and def.Color or WHITE
			end, function(c)
				if Config.Resource.Types[cat] then Config.Resource.Types[cat].Color = c end
			end)
		end
		createSection(page, "Status")
		ui.resInfo = createInfoRow(page, "Resources tracked")
	end

	-- COLLECTION TAB -----------------------------------------------------------
	do
		local page = createTab("Collection", 3)
		createSection(page, "Collection Assist")
		createToggle(page, "Collection Assist", function() return Config.Collect.Enabled end, function(v) Config.Collect.Enabled = v end)
		createSlider(page, "Collection radius", 2, 30, 1,
			function() return Config.Collect.Radius end,
			function(v) Config.Collect.Radius = v end,
			function(v) return string.format("%d studs", math.floor(v)) end)
		createSlider(page, "Collection cooldown", 0.2, 3, 0.1,
			function() return Config.Collect.Cooldown end,
			function(v) Config.Collect.Cooldown = v end,
			function(v) return string.format("%.1fs", v) end)
		createSection(page, "Resource selection")
		for _, cat in ipairs(Config.Resource.Order) do
			createToggle(page, "Collect " .. cat, function()
				return Config.Collect.Filters[cat] ~= false
			end, function(v) Config.Collect.Filters[cat] = v end)
		end
		ui.collectInfo = createInfoRow(page, "Collection status")
		ui.collectCounts = createInfoRow(page, "Success / failed")
		createSection(page, "Hunger Assist")
		createSlider(page, "Hunger warning threshold", 5, 90, 5,
			function() return Config.Hunger.WarnThreshold end,
			function(v) Config.Hunger.WarnThreshold = v end,
			function(v) return string.format("%d%%", math.floor(v)) end)
		createToggle(page, "Auto-eat food Tool when low", function() return Config.Hunger.AutoEat end, function(v) Config.Hunger.AutoEat = v end)
		ui.eatInfo = createInfoRow(page, "Eat status")
	end

	-- SETTINGS TAB -------------------------------------------------------------
	do
		local page = createTab("Settings", 4)
		createSection(page, "Performance")
		createToggle(page, "Performance mode", function() return Config.Settings.PerformanceMode end, function(v) Config.Settings.PerformanceMode = v end)
		createSection(page, "Tracer lines")
		createToggle(page, "Tracer lines (master)", function() return Config.Tracers.Enabled end, function(v) Config.Tracers.Enabled = v end)
		createToggle(page, "Start from screen center", function() return Config.Tracers.FromCenter end, function(v) Config.Tracers.FromCenter = v end)
		createSlider(page, "Line thickness", 1, 4, 0.5,
			function() return Config.Tracers.Thickness end,
			function(v) Config.Tracers.Thickness = v end,
			function(v) return string.format("%.1f px", v) end)
		createSection(page, "Interface")
		createSlider(page, "GUI scale", 0.7, 1.3, 0.05,
			function() return Config.Settings.GuiScale end,
			function(v)
				Config.Settings.GuiScale = v
				if ui.scale then ui.scale.Scale = v end
			end,
			function(v) return string.format("%.2fx", v) end)
		createSection(page, "Maintenance")
		createButton(page, "Reset configuration", function()
			ResetConfig()
			notify("Configuration reset to defaults")
		end)
		createButton(page, "Unload script", function()
			task.defer(function() Unload() end)
		end)
		makeLabel(page, "Toggle window: RightShift", 11, C.Muted, Enum.Font.Gotham, {
			Size = UDim2.new(1, -8, 0, 18), LayoutOrder = nextOrder(page),
		})
	end

	selectTab("Player ESP")
	return true
end

--------------------------------------------------------------------------------
-- SECTION 5: PLAYER DETECTION
--------------------------------------------------------------------------------
local function isKidPlayer(player, character)
	local cfg = Config.Kid
	local function hasKeyword(s)
		for _, kw in ipairs(cfg.Keywords) do
			if containsPlain(s, kw) then return true end
		end
		return false
	end

	-- Method 1: character / player / display names
	if cfg.MatchNames then
		if hasKeyword(character.Name) or hasKeyword(player.Name) or hasKeyword(player.DisplayName) then
			return true, "name"
		end
	end
	-- Method 2: attributes on character and player
	for _, holder in ipairs({ character, player }) do
		for key, value in pairs(holder:GetAttributes()) do
			if hasKeyword(key) then
				if value == true
					or (type(value) == "string" and value ~= "" and lower(value) ~= "false")
					or (type(value) == "number" and value ~= 0) then
					return true, "attribute"
				end
			elseif type(value) == "string" and hasKeyword(value) then
				return true, "attribute"
			end
		end
	end
	-- Method 3: team name
	local team = player.Team
	if team and hasKeyword(team.Name) then
		return true, "team"
	end
	-- Method 4: CollectionService tags
	for _, holder in ipairs({ character, player }) do
		for _, tag in ipairs(CollectionService:GetTags(holder)) do
			if hasKeyword(tag) then return true, "tag" end
		end
	end
	return false, nil
end

--------------------------------------------------------------------------------
-- SECTION 6: KID ESP
--------------------------------------------------------------------------------
local function destroyKidEntry(player)
	local e = kidEntries[player]
	if not e then return end
	kidEntries[player] = nil
	kidCount = math.max(0, kidCount - 1)
	destroy(e.highlight)
	destroy(e.gui)
end

local function createKidEntry(player, character)
	local highlight = new("Highlight", {
		Name = "VF_Kid",
		Adornee = character,
		FillColor = Config.Kid.Color,
		OutlineColor = Config.Kid.Color,
		FillTransparency = Config.Kid.FillTransparency,
		OutlineTransparency = Config.Kid.OutlineTransparency,
		DepthMode = Config.Kid.ThroughWalls and Enum.HighlightDepthMode.AlwaysOnTop or Enum.HighlightDepthMode.Occluded,
		Parent = espFolder,
	})
	local anchor = getHead(character)
	local gui = new("BillboardGui", {
		Name = "VF_KidTag",
		Adornee = anchor,
		Size = UDim2.fromOffset(200, 40),
		StudsOffset = Vector3.new(0, 2.6, 0),
		AlwaysOnTop = Config.Kid.ThroughWalls,
		LightInfluence = 0,
		Parent = espFolder,
	})
	local label = makeLabel(gui, "", 13, Config.Kid.Color, Enum.Font.GothamBold, {
		Size = UDim2.fromScale(1, 1),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextStrokeTransparency = 0.3,
		TextStrokeColor3 = C.Bg,
	})
	kidCount += 1
	return { player = player, char = character, highlight = highlight, gui = gui, label = label, anchor = anchor, lastText = "" }
end

-- Entity discovery (throttled): decides who gets visuals.
local function discoverKids()
	local seen = {}
	if Config.Kid.Enabled and espFolder then
		for _, player in ipairs(Players:GetPlayers()) do
			if player ~= LocalPlayer then
				local character = player.Character
				if character and character.Parent and getAnchorPart(character) then
					local ok, isKid = pcall(isKidPlayer, player, character)
					if ok and isKid then
						seen[player] = true
						local e = kidEntries[player]
						if e and e.char ~= character then
							destroyKidEntry(player)
							e = nil
						end
						if not e then
							kidEntries[player] = createKidEntry(player, character)
						end
					end
				end
			end
		end
	end
	for player in pairs(kidEntries) do
		if not seen[player] then destroyKidEntry(player) end
	end
end

-- Rendering (per frame, no instance creation): only updates existing visuals.
local function renderKids()
	local cfg = Config.Kid
	local root = getLocalRoot()
	local rpos = root and root.Position
	for player, e in pairs(kidEntries) do
		local character = e.char
		local part = character and character.Parent and getAnchorPart(character)
		if not part then
			destroyKidEntry(player)
		else
			local dist = rpos and (part.Position - rpos).Magnitude or 0
			local inRange = dist <= cfg.MaxDistance
			setProp(e.highlight, "Enabled", inRange)
			setProp(e.highlight, "FillColor", cfg.Color)
			setProp(e.highlight, "OutlineColor", cfg.Color)
			setProp(e.highlight, "FillTransparency", cfg.FillTransparency)
			setProp(e.highlight, "OutlineTransparency", cfg.OutlineTransparency)
			setProp(e.highlight, "DepthMode", cfg.ThroughWalls and Enum.HighlightDepthMode.AlwaysOnTop or Enum.HighlightDepthMode.Occluded)

			if not (e.anchor and e.anchor.Parent) then
				e.anchor = getHead(character)
				e.gui.Adornee = e.anchor
			end
			setProp(e.gui, "AlwaysOnTop", cfg.ThroughWalls)
			local showTag = inRange and (cfg.ShowNames or cfg.ShowDistance)
			setProp(e.gui, "Enabled", showTag and true or false)
			if showTag then
				local text = ""
				if cfg.ShowNames then text = player.DisplayName end
				if cfg.ShowDistance then
					local d = string.format("%d studs", math.floor(dist))
					text = (text ~= "") and (text .. "\n" .. d) or d
				end
				if text ~= e.lastText then
					e.label.Text = text
					e.lastText = text
				end
				setProp(e.label, "TextColor3", cfg.Color)
			end
		end
	end
end

--------------------------------------------------------------------------------
-- SECTION 7: RESOURCE DETECTION
--------------------------------------------------------------------------------
local pending, pHead, pTail = {}, 1, 0

local function enqueue(inst)
	pTail += 1
	pending[pTail] = inst
end

-- Returns the category name for an instance (by name, then attributes) or nil.
local function classify(inst)
	local name = inst.Name
	local res = Config.Resource
	for _, cat in ipairs(res.Order) do
		local def = res.Types[cat]
		if def then
			for _, kw in ipairs(def.Keywords) do
				if matchesKeyword(name, kw) then return cat end
			end
			for _, attrName in ipairs(res.AttributeKeys) do
				local v = inst:GetAttribute(attrName)
				if type(v) == "string" then
					for _, kw in ipairs(def.Keywords) do
						if matchesKeyword(v, kw) then return cat end
					end
				end
			end
		end
	end
	return nil
end

local function removeResource(inst)
	local e = resEntries[inst]
	if not e then return end
	resEntries[inst] = nil
	resCount = math.max(0, resCount - 1)
	destroy(e.highlight)
	destroy(e.gui)
end

local function tryRegisterResource(inst)
	if resEntries[inst] or not inst.Parent then return end
	if not (inst:IsA("Model") or inst:IsA("BasePart")) then return end
	if inst:IsA("Terrain") then return end
	local category = classify(inst)
	if not category then return end
	if inst:IsA("Model") then
		if inst:FindFirstChildOfClass("Humanoid") then return end
		-- Container model whose children are the actual resources: let children register.
		for _, child in ipairs(inst:GetChildren()) do
			if (child:IsA("Model") or child:IsA("BasePart")) and classify(child) then return end
		end
	end
	-- Skip nested parts of tracked models, and anything belonging to a character.
	local anc, depth = inst.Parent, 0
	while anc and anc ~= Workspace and depth < 40 do
		if resEntries[anc] then return end
		if anc:IsA("Model") and anc:FindFirstChildOfClass("Humanoid") then return end
		anc = anc.Parent
		depth += 1
	end
	if not anc then return end
	resEntries[inst] = {
		inst = inst,
		category = category,
		part = getAnchorPart(inst),
		dist = math.huge,
		want = false,
		lastShown = 0,
		nextPartCheck = 0,
	}
	resCount += 1
end

-- Time-budgeted queue processing: spreads the initial scan and new spawns across frames.
local function processQueue(budget)
	local t0 = os.clock()
	local n = 0
	while pHead <= pTail do
		local inst = pending[pHead]
		pending[pHead] = nil
		pHead += 1
		if inst and inst.Parent then
			pcall(tryRegisterResource, inst)
		end
		n += 1
		if n % 64 == 0 and os.clock() - t0 > budget then break end
	end
	if pHead > pTail then pHead, pTail = 1, 0 end
end

-- Stale sweep (throttled): remove resources that vanished without a removal event.
local function sweepResources()
	local now = os.clock()
	for inst, e in pairs(resEntries) do
		if not isInWorld(inst) then
			removeResource(inst)
		elseif e.highlight and not e.want and now - e.lastShown > 20 then
			-- Free visuals that have been hidden for a long time.
			destroy(e.highlight)
			destroy(e.gui)
			e.highlight, e.gui, e.label = nil, nil, nil
		end
	end
end

--------------------------------------------------------------------------------
-- SECTION 8: RESOURCE ESP
--------------------------------------------------------------------------------
local function ensureResourceVisuals(e)
	if e.highlight and e.highlight.Parent and e.gui and e.gui.Parent then return end
	destroy(e.highlight)
	destroy(e.gui)
	e.highlight = new("Highlight", {
		Name = "VF_Res",
		Adornee = e.inst,
		FillTransparency = Config.Resource.FillTransparency,
		OutlineTransparency = 0,
		DepthMode = Enum.HighlightDepthMode.AlwaysOnTop,
		Enabled = false,
		Parent = espFolder,
	})
	e.gui = new("BillboardGui", {
		Name = "VF_ResTag",
		Adornee = e.part,
		Size = UDim2.fromOffset(170, 30),
		StudsOffset = Vector3.new(0, 2, 0),
		AlwaysOnTop = true,
		LightInfluence = 0,
		Enabled = false,
		Parent = espFolder,
	})
	e.label = makeLabel(e.gui, "", 12, WHITE, Enum.Font.GothamBold, {
		Size = UDim2.fromScale(1, 1),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextStrokeTransparency = 0.3,
		TextStrokeColor3 = C.Bg,
	})
	e.lastText = ""
end

local visibleList = {}
local function renderResources()
	local cfg = Config.Resource
	local root = getLocalRoot()
	table.clear(visibleList)
	table.clear(wantedList)
	for _, e in pairs(resEntries) do e.want = false end

	if cfg.Enabled and root then
		local pos = root.Position
		local now = os.clock()
		for inst, e in pairs(resEntries) do
			local def = cfg.Types[e.category]
			if def and def.Show then
				local part = e.part
				if not (part and part.Parent) then
					part = nil
					if now >= e.nextPartCheck then
						part = getAnchorPart(inst) -- handles missing PrimaryPart
						e.part = part
						e.nextPartCheck = now + 2
						if e.gui then e.gui.Adornee = part end
					end
				end
				if part then
					local d = (part.Position - pos).Magnitude
					e.dist = d
					if d <= cfg.MaxDistance then visibleList[#visibleList + 1] = e end
				end
			end
		end
		table.sort(visibleList, function(a, b) return a.dist < b.dist end)
		local cap = Config.Settings.PerformanceMode and cfg.MaxVisiblePerf or cfg.MaxVisible
		for i = 1, math.min(cap, #visibleList) do
			visibleList[i].want = true
			wantedList[#wantedList + 1] = visibleList[i]
		end
	end

	local now = os.clock()
	for _, e in pairs(resEntries) do
		if e.want then
			local def = cfg.Types[e.category]
			ensureResourceVisuals(e)
			if e.highlight then
				e.lastShown = now
				local color = def.Color
				setProp(e.highlight, "Adornee", e.inst)
				setProp(e.highlight, "FillColor", color)
				setProp(e.highlight, "OutlineColor", color)
				setProp(e.highlight, "FillTransparency", cfg.FillTransparency)
				setProp(e.highlight, "Enabled", true)
				if e.gui.Adornee ~= e.part then e.gui.Adornee = e.part end
				local text = ""
				if cfg.ShowNames then text = e.inst.Name end
				if cfg.ShowDistance then
					local d = string.format("%d studs", math.floor(e.dist))
					text = (text ~= "") and (text .. " - " .. d) or d
				end
				setProp(e.gui, "Enabled", text ~= "")
				if text ~= e.lastText then
					e.label.Text = text
					e.lastText = text
				end
				setProp(e.label, "TextColor3", color)
			end
		else
			if e.highlight then setProp(e.highlight, "Enabled", false) end
			if e.gui then setProp(e.gui, "Enabled", false) end
		end
	end
end

--------------------------------------------------------------------------------
-- SECTION 9: HUNGER MONITORING
--------------------------------------------------------------------------------
local Hunger = {
	value = nil, max = nil, percent = nil, delta = 0,
	source = "Not detected", ref = nil, low = false,
	nextSearch = 0, lastEat = 0, eating = false, eatStatus = "Idle",
}

local function hungerKeyword(s)
	for _, kw in ipairs(Config.Hunger.Keywords) do
		if containsPlain(s, kw) then return true end
	end
	return false
end

local function parseNumbers(text)
	local a, b = string.match(text, "(%d+%.?%d*)%s*/%s*(%d+%.?%d*)")
	if a then return tonumber(a), tonumber(b) end
	local n = string.match(text, "(%d+%.?%d*)")
	if n then return tonumber(n), nil end
	return nil, nil
end

-- Best-effort search of attributes, Value objects, then hunger UI.
local function findHungerSource()
	local character = LocalPlayer.Character
	local holders = { LocalPlayer }
	if character then
		holders[#holders + 1] = character
		local hum = character:FindFirstChildOfClass("Humanoid")
		if hum then holders[#holders + 1] = hum end
	end
	for _, holder in ipairs(holders) do
		for name, v in pairs(holder:GetAttributes()) do
			if type(v) == "number" and hungerKeyword(name) and not containsPlain(name, "max") then
				return { kind = "attr", inst = holder, name = name }
			end
		end
	end
	for _, root in ipairs({ LocalPlayer, character }) do
		if root then
			for _, d in ipairs(root:GetDescendants()) do
				if (d:IsA("NumberValue") or d:IsA("IntValue")) and hungerKeyword(d.Name) and not containsPlain(d.Name, "max") then
					return { kind = "value", inst = d }
				end
			end
		end
	end
	local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	if pg then
		for _, d in ipairs(pg:GetDescendants()) do
			if not (ui.gui and d:IsDescendantOf(ui.gui)) then
				if d:IsA("TextLabel") and (hungerKeyword(d.Name) or (d.Parent and hungerKeyword(d.Parent.Name))) and parseNumbers(d.Text) then
					return { kind = "text", inst = d }
				elseif d:IsA("GuiObject") and not d:IsA("TextLabel") and hungerKeyword(d.Name) then
					for _, ch in ipairs(d:GetChildren()) do
						if ch:IsA("GuiObject") then
							local n = lower(ch.Name)
							if string.find(n, "fill", 1, true) or string.find(n, "bar", 1, true) or string.find(n, "progress", 1, true) then
								return { kind = "bar", inst = ch }
							end
						end
					end
				end
			end
		end
	end
	return nil
end

local function readHunger(now)
	local ref = Hunger.ref
	if ref and not (ref.inst and ref.inst.Parent) then
		ref = nil
		Hunger.ref = nil
	end
	if not ref and now >= Hunger.nextSearch then
		Hunger.ref = findHungerSource()
		Hunger.nextSearch = now + 8 -- throttled: avoid repeated descendant scans
		ref = Hunger.ref
	end
	if not ref then
		Hunger.value, Hunger.max, Hunger.percent = nil, nil, nil
		Hunger.source = "Not detected"
		Hunger.low = false
		return
	end

	local value, maxv, label
	if ref.kind == "attr" then
		value = ref.inst:GetAttribute(ref.name)
		for name, v in pairs(ref.inst:GetAttributes()) do
			if type(v) == "number" and hungerKeyword(name) and containsPlain(name, "max") then maxv = v end
		end
		label = "Attribute '" .. ref.name .. "'"
	elseif ref.kind == "value" then
		value = ref.inst.Value
		label = "Value '" .. ref.inst.Name .. "'"
	elseif ref.kind == "text" then
		value, maxv = parseNumbers(ref.inst.Text)
		label = "UI text '" .. ref.inst.Name .. "'"
	elseif ref.kind == "bar" then
		value = ref.inst.Size.X.Scale
		label = "UI bar '" .. ref.inst.Name .. "'"
	end
	if type(value) ~= "number" then
		Hunger.percent = nil
		Hunger.source = "Unreadable"
		return
	end

	local percent
	if ref.kind == "bar" then
		percent = value * 100
	else
		percent = value / (maxv or Config.Hunger.AssumedMax) * 100
	end
	percent = clamp(percent, 0, 100)
	if Hunger.percent then
		Hunger.delta = math.floor(percent + 0.5) - math.floor(Hunger.percent + 0.5)
	end
	Hunger.value, Hunger.max, Hunger.percent = value, maxv, percent
	Hunger.source = label
end

local function findFoodTool()
	local containers = { LocalPlayer:FindFirstChildOfClass("Backpack"), LocalPlayer.Character }
	for _, container in ipairs(containers) do
		if container then
			for _, child in ipairs(container:GetChildren()) do
				if child:IsA("Tool") then
					for _, kw in ipairs(Config.Hunger.FoodKeywords) do
						if containsPlain(child.Name, kw) then return child end
					end
				end
			end
		end
	end
	return nil
end

-- Legitimate interaction only: equip + Tool:Activate (same as clicking with the tool).
local function tryEat(now)
	if Hunger.eating or now - Hunger.lastEat < Config.Hunger.EatCooldown then return end
	Hunger.lastEat = now
	local tool = findFoodTool()
	if not tool then
		Hunger.eatStatus = "No food Tool found"
		return
	end
	Hunger.eating = true
	Hunger.eatStatus = "Using " .. tool.Name
	task.spawn(function()
		pcall(function()
			if type(Integration.EatFood) == "function" then
				Integration.EatFood(tool)
				return
			end
			local character = LocalPlayer.Character
			local hum = character and character:FindFirstChildOfClass("Humanoid")
			if not hum or hum.Health <= 0 then return end
			local wasEquipped = (tool.Parent == character)
			if not wasEquipped then
				hum:EquipTool(tool)
				task.wait(0.25)
			end
			if tool.Parent == character then tool:Activate() end
			task.wait(0.4)
			if not wasEquipped then hum:UnequipTools() end
		end)
		Hunger.eating = false
	end)
end

local function monitorHunger()
	local now = os.clock()
	local wasLow = Hunger.low
	readHunger(now)
	if Hunger.percent then
		Hunger.low = Hunger.percent <= Config.Hunger.WarnThreshold
		if Hunger.low and not wasLow then
			notify(string.format("Hunger low: %d%%", math.floor(Hunger.percent + 0.5)))
		end
		if Hunger.low and Config.Hunger.AutoEat then
			tryEat(now)
		elseif not Config.Hunger.AutoEat then
			Hunger.eatStatus = "Auto-eat off"
		else
			Hunger.eatStatus = "Waiting (hunger OK)"
		end
	else
		Hunger.low = false
		Hunger.eatStatus = "Hunger not detected"
	end
end

--------------------------------------------------------------------------------
-- SECTION 10: COLLECTION ASSIST
--------------------------------------------------------------------------------
local Collect = {
	state = "Disabled", collected = 0, failed = 0,
	busy = false, lastAttempt = 0, lockout = {}, -- lockout[inst] = os.clock() deadline
}

local function findPrompt(inst)
	if inst:IsA("ProximityPrompt") then return inst end
	return inst:FindFirstChildWhichIsA("ProximityPrompt", true)
end

local function attemptCollect(e)
	Collect.busy = true
	Collect.lastAttempt = os.clock()
	Collect.state = "Collecting " .. e.inst.Name
	local inst = e.inst

	task.spawn(function()
		local ok, started, prompt = pcall(function()
			if type(Integration.CollectResource) == "function" then
				return Integration.CollectResource(inst, e.category) == true, nil
			end
			local p = findPrompt(inst)
			if p and p.Enabled then
				p:InputHoldBegin()
				task.wait((p.HoldDuration or 0) + 0.05)
				p:InputHoldEnd()
				return true, p
			end
			return false, nil
		end)

		if unloaded then return end
		if not ok or not started then
			Collect.state = "No usable prompt (needs integration)"
			Collect.lockout[inst] = os.clock() + 10
			Collect.busy = false
			return
		end

		-- Success detection: resource (or its prompt) should disappear shortly after.
		local success = false
		for _ = 1, 10 do
			task.wait(0.15)
			if unloaded then return end
			if not isInWorld(inst) or (prompt and not prompt:IsDescendantOf(Workspace)) then
				success = true
				break
			end
		end
		if success then
			Collect.collected += 1
			Collect.state = "Collected " .. inst.Name
		else
			Collect.failed += 1
			Collect.state = "Unsuccessful (server denied?)"
			Collect.lockout[inst] = os.clock() + 5
		end
		Collect.busy = false
	end)
end

local function collectionStep()
	local cfg = Config.Collect
	if not cfg.Enabled then
		Collect.state = "Disabled"
		return
	end
	if Collect.busy then return end
	local now = os.clock()
	if now - Collect.lastAttempt < cfg.Cooldown then return end
	local root = getLocalRoot()
	if not root then
		Collect.state = "Waiting for character"
		return
	end

	local pos = root.Position
	local best, bestDist
	for inst, e in pairs(resEntries) do
		if cfg.Filters[e.category] ~= false and (Collect.lockout[inst] or 0) <= now then
			local part = e.part
			if part and part.Parent and isInWorld(inst) then
				local d = (part.Position - pos).Magnitude
				if d <= cfg.Radius and (not bestDist or d < bestDist) then
					best, bestDist = e, d
				end
			end
		end
	end
	-- Drop expired lockouts for removed resources
	for inst, deadline in pairs(Collect.lockout) do
		if deadline <= now or not resEntries[inst] then Collect.lockout[inst] = nil end
	end
	if best then
		attemptCollect(best)
	else
		Collect.state = "Idle (nothing in range)"
	end
end

--------------------------------------------------------------------------------
-- SECTION 12: PERFORMANCE MANAGEMENT (single throttled update loop)
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- SECTION 8b: TRACER LINES (2D lines drawn with pooled Frames + WorldToViewportPoint)
--------------------------------------------------------------------------------
local function buildTracerLayer()
	local playerGui = LocalPlayer:WaitForChild("PlayerGui", 10)
	if not playerGui then return end
	local old = playerGui:FindFirstChild("VoidForestTracers")
	if old then old:Destroy() end
	tracerGui = new("ScreenGui", {
		Name = "VoidForestTracers",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = 999, -- below the main window (1000)
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Parent = playerGui,
	})
end

local function acquireLine()
	tracerUsed += 1
	local line = tracerPool[tracerUsed]
	if not line or not line.Parent then
		line = new("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			BorderSizePixel = 0,
			Visible = false,
			Parent = tracerGui,
		})
		tracerPool[tracerUsed] = line
	end
	return line
end

local function renderTracers()
	tracerUsed = 0
	local cfg = Config.Tracers
	local camera = Workspace.CurrentCamera
	if tracerGui and tracerGui.Parent and camera and cfg.Enabled then
		local viewport = camera.ViewportSize
		local origin = cfg.FromCenter and (viewport / 2) or Vector2.new(viewport.X / 2, viewport.Y)

		local function addLine(worldPos, color)
			local v = camera:WorldToViewportPoint(worldPos)
			local p = Vector2.new(v.X, v.Y)
			if v.Z < 0 then
				p = viewport - p -- target behind camera: mirror so the line points the right way
			end
			p = Vector2.new(clamp(p.X, -10000, 10000), clamp(p.Y, -10000, 10000))
			local delta = p - origin
			local length = delta.Magnitude
			if length < 1 then return end
			local line = acquireLine()
			line.Position = UDim2.fromOffset((origin.X + p.X) / 2, (origin.Y + p.Y) / 2)
			line.Size = UDim2.fromOffset(length, cfg.Thickness)
			line.Rotation = math.deg(math.atan2(delta.Y, delta.X))
			line.BackgroundColor3 = color
			line.BackgroundTransparency = cfg.Transparency
			line.Visible = true
		end

		-- Kid targets
		if cfg.Kid and Config.Kid.Enabled then
			local root = getLocalRoot()
			for _, e in pairs(kidEntries) do
				local part = e.char and e.char.Parent and getAnchorPart(e.char)
				if part then
					local inRange = not root or (part.Position - root.Position).Magnitude <= Config.Kid.MaxDistance
					if inRange then addLine(part.Position, Config.Kid.Color) end
				end
			end
		end
		-- Resource targets (same set the resource ESP is currently showing)
		if cfg.Resources and Config.Resource.Enabled then
			for _, e in ipairs(wantedList) do
				local part = e.part
				local def = Config.Resource.Types[e.category]
				if def and part and part.Parent then
					addLine(part.Position, def.Color)
				end
			end
		end
	end
	for i = tracerUsed + 1, #tracerPool do
		local line = tracerPool[i]
		if line and line.Visible then line.Visible = false end
	end
end

local function refreshStatusUi()
	if not ui.gui or not ui.gui.Parent then return end
	local h = Hunger
	if h.percent then
		local pct = math.floor(h.percent + 0.5)
		local text = string.format("%d%%", pct)
		if h.delta ~= 0 then text = text .. string.format(" (%+d)", h.delta) end
		ui.hungerText.Text = text
		ui.hungerFill.Size = UDim2.fromScale(h.percent / 100, 1)
		ui.hungerFill.BackgroundColor3 = h.low and C.Pink or C.Accent
		ui.hungerText.TextColor3 = h.low and C.Pink or C.Text
	else
		ui.hungerText.Text = "N/A"
		ui.hungerFill.Size = UDim2.fromScale(0, 1)
		ui.hungerText.TextColor3 = C.TextDim
	end
	ui.hungerSource.Text = h.source
	if ui.kidInfo then ui.kidInfo.Text = tostring(kidCount) end
	if ui.resInfo then ui.resInfo.Text = tostring(resCount) end
	if ui.collectInfo then ui.collectInfo.Text = Collect.state end
	if ui.collectCounts then ui.collectCounts.Text = Collect.collected .. " / " .. Collect.failed end
	if ui.eatInfo then ui.eatInfo.Text = h.eatStatus end
end

local timers = { kid = 0, res = 0, hunger = 0, collect = 0, ui = 0, kidRender = 0, resRender = 0, tracer = 0 }

local function step(dt)
	if unloaded then return end
	local perf = Config.Settings.PerformanceMode

	-- Resource discovery: event-fed queue processed with a per-frame time budget.
	if pHead <= pTail then
		guard("ResourceQueue", processQueue, perf and 0.001 or 0.002)
	end

	-- Entity discovery (separated from rendering)
	timers.kid += dt
	if kidDirty or timers.kid >= (perf and 1.0 or 0.75) then
		timers.kid = 0
		kidDirty = false
		guard("KidDiscovery", discoverKids)
	end

	timers.res += dt
	if timers.res >= 0.5 then
		timers.res = 0
		guard("ResourceSweep", sweepResources)
	end

	timers.hunger += dt
	if timers.hunger >= (perf and 1.0 or 0.75) then
		timers.hunger = 0
		guard("Hunger", monitorHunger)
	end

	timers.collect += dt
	if timers.collect >= 0.2 then
		timers.collect = 0
		guard("Collection", collectionStep)
	end

	-- Rendering: Kid ESP frame-based (10 Hz in performance mode); resources at 10/5 Hz.
	timers.kidRender += dt
	if not perf or timers.kidRender >= 0.1 then
		timers.kidRender = 0
		guard("KidRender", renderKids)
	end
	timers.resRender += dt
	if timers.resRender >= (perf and 0.2 or 0.1) then
		timers.resRender = 0
		guard("ResourceRender", renderResources)
	end

	timers.tracer += dt
	if not perf or timers.tracer >= 0.05 then
		timers.tracer = 0
		guard("Tracers", renderTracers)
	end

	timers.ui += dt
	if timers.ui >= 0.25 then
		timers.ui = 0
		guard("StatusUI", refreshStatusUi)
	end
end

--------------------------------------------------------------------------------
-- SECTION 11: EVENT CONNECTIONS
--------------------------------------------------------------------------------
local function hookPlayer(player)
	if player == LocalPlayer or playerConns[player] then return end
	local list = {}
	list[#list + 1] = player.CharacterAdded:Connect(function() kidDirty = true end)
	list[#list + 1] = player.CharacterRemoving:Connect(function() destroyKidEntry(player) end)
	list[#list + 1] = player.AttributeChanged:Connect(function() kidDirty = true end)
	playerConns[player] = list
end

local function unhookPlayer(player)
	local list = playerConns[player]
	if list then
		for _, c in ipairs(list) do pcall(function() c:Disconnect() end) end
		playerConns[player] = nil
	end
	destroyKidEntry(player)
end

local function connectEvents()
	track(Players.PlayerAdded:Connect(hookPlayer))
	track(Players.PlayerRemoving:Connect(unhookPlayer))
	for _, p in ipairs(Players:GetPlayers()) do hookPlayer(p) end

	-- Respawn handling for the local player
	track(LocalPlayer.CharacterAdded:Connect(function()
		Hunger.ref = nil
		Hunger.nextSearch = 0
		Collect.busy = false
		kidDirty = true
	end))

	-- Event-driven resource discovery
	track(Workspace.DescendantAdded:Connect(function(inst)
		if inst:IsA("Model") or inst:IsA("BasePart") then enqueue(inst) end
	end))
	track(Workspace.DescendantRemoving:Connect(function(inst)
		if resEntries[inst] then removeResource(inst) end
	end))

	-- Input: GUI toggle + shared drag handling
	track(UserInputService.InputBegan:Connect(function(input, processed)
		if processed or not ui.gui then return end
		if input.KeyCode == Config.Settings.ToggleKey then ui.toggleVisible() end
	end))
	track(UserInputService.InputChanged:Connect(function(input)
		if activeDrag and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			activeDrag(input.Position)
		end
	end))
	track(UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			activeDrag = nil
		end
	end))

	track(RunService.Heartbeat:Connect(step))
end

--------------------------------------------------------------------------------
-- SECTION 13: CLEANUP AND UNLOAD
--------------------------------------------------------------------------------
ResetConfig = function()
	local fresh = makeDefaults()
	for k in pairs(Config) do Config[k] = nil end
	for k, v in pairs(fresh) do Config[k] = v end
	for _, r in ipairs(refreshers) do pcall(r) end
	if ui.scale then ui.scale.Scale = Config.Settings.GuiScale end
	kidDirty = true
end

local API = {
	Version = VERSION,
	Config = Config,
	Integration = Integration,
}

Unload = function()
	if unloaded then return end
	unloaded = true

	for _, c in ipairs(connections) do
		pcall(function() c:Disconnect() end)
	end
	table.clear(connections)

	for player, list in pairs(playerConns) do
		for _, c in ipairs(list) do pcall(function() c:Disconnect() end) end
		playerConns[player] = nil
	end
	for player in pairs(kidEntries) do destroyKidEntry(player) end
	for inst in pairs(resEntries) do removeResource(inst) end
	table.clear(pending)
	pHead, pTail = 1, 0
	table.clear(Collect.lockout)
	table.clear(refreshers)
	activeDrag = nil

	destroy(espFolder)
	espFolder = nil
	destroy(tracerGui)
	tracerGui = nil
	table.clear(tracerPool)
	table.clear(wantedList)
	destroy(ui.gui)
	table.clear(ui)

	if _G[GLOBAL_KEY] == API then
		_G[GLOBAL_KEY] = nil
	end
	print("[VOID FOREST] Unloaded.")
end
API.Unload = function() Unload() end

--------------------------------------------------------------------------------
-- INITIALIZATION
--------------------------------------------------------------------------------
do
	-- Remove any leftover ESP folder from a previous run.
	local leftover = Workspace:FindFirstChild("VoidForestESP")
	if leftover then leftover:Destroy() end
	espFolder = new("Folder", { Name = "VoidForestESP", Parent = Workspace })
	pcall(buildTracerLayer)

	_G[GLOBAL_KEY] = API

	local okGui, err = pcall(buildGui)
	if not okGui then
		warn("[VOID FOREST] GUI failed to build (visual systems still active): " .. tostring(err))
	end

	connectEvents()

	-- One-time initial resource scan, spread across frames by the budgeted queue.
	local okScan, scanErr = pcall(function()
		for _, inst in ipairs(Workspace:GetDescendants()) do
			if inst:IsA("Model") or inst:IsA("BasePart") then enqueue(inst) end
		end
	end)
	if not okScan then warn("[VOID FOREST] Initial scan failed: " .. tostring(scanErr)) end

	print(string.format("[VOID FOREST] v%s loaded. Press %s to toggle the window.", VERSION, Config.Settings.ToggleKey.Name))
end
