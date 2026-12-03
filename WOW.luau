-- ANTICHEAT TEST HARNESS (client half)
-- Simulates common Bedwars-style cheats so you can practice detecting them server-side.
-- Modules only turn on when you click them. Right Shift hides/shows the whole GUI.
-- Click the three dots on a module for its settings. Drag any window by its header.

local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local Lighting = game:GetService("Lighting")
local StarterGui = game:GetService("StarterGui")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

-- StaffDetector config: set a group id + minimum rank, or leave 0 to treat the place owner as "staff"
local STAFF_GROUP_ID = 0
local STAFF_MIN_RANK = 200

local player = Players.LocalPlayer
local remote = ReplicatedStorage:WaitForChild("CheatTestRemote", 10)

local on, timers, cfg = {}, {}, {}
local DEFAULT_WALK, DEFAULT_JUMP = 16, 50

local function fire(...)
	if remote then remote:FireServer(...) end
end

local function parts()
	local c = player.Character
	if not c then return end
	local hum = c:FindFirstChildOfClass("Humanoid")
	local root = c:FindFirstChild("HumanoidRootPart")
	if hum and root then return c, hum, root end
end

local function every(id, interval, dt)
	timers[id] = (timers[id] or 0) + dt
	if timers[id] >= interval then
		timers[id] = 0
		return true
	end
	return false
end

-- nearest dummy or other player within maxDist; returns the target's root part and distance
local function nearestTarget(maxDist)
	local _, _, root = parts()
	if not root then return end
	local best, bestD
	local function consider(r)
		if not r then return end
		local d = (r.Position - root.Position).Magnitude
		if d <= maxDist and (not bestD or d < bestD) then best, bestD = r, d end
	end
	for _, m in CollectionService:GetTagged("TestDummy") do
		consider(m:FindFirstChild("HumanoidRootPart"))
	end
	for _, p in Players:GetPlayers() do
		if p ~= player and p.Character then consider(p.Character:FindFirstChild("HumanoidRootPart")) end
	end
	return best, bestD
end

---------------------------------------------------------------- Theme
local themes = {
	default = {
		bg = Color3.fromRGB(24, 24, 24), header = Color3.fromRGB(32, 32, 32), row = Color3.fromRGB(26, 26, 26),
		sub = Color3.fromRGB(44, 44, 44), dark = Color3.fromRGB(19, 19, 19), accent = Color3.fromRGB(230, 86, 150),
		text = Color3.fromRGB(228, 228, 228), dim = Color3.fromRGB(150, 150, 150),
	},
	lightning = {
		bg = Color3.fromRGB(14, 12, 38), header = Color3.fromRGB(24, 20, 60), row = Color3.fromRGB(18, 15, 48),
		sub = Color3.fromRGB(34, 30, 80), dark = Color3.fromRGB(10, 8, 28), accent = Color3.fromRGB(130, 100, 255),
		text = Color3.fromRGB(235, 232, 255), dim = Color3.fromRGB(150, 145, 200),
	},
}
local theme = themes.default
local themed = {}
local FONT = Enum.Font.BuilderSans

local function bind(obj, prop, key)
	table.insert(themed, { obj, prop, key })
	obj[prop] = theme[key]
	return obj
end

---------------------------------------------------------------- GUI root
local gui = Instance.new("ScreenGui")
gui.Name = "CheatPanel"
gui.ResetOnSpawn = false
gui.DisplayOrder = 999
gui.IgnoreGuiInset = true
gui.Parent = player:WaitForChild("PlayerGui")

local root = Instance.new("Frame")
root.Name = "Root"
root.Size = UDim2.fromOffset(1920, 1080)
root.BackgroundTransparency = 1
root.Parent = gui

local uiScale = Instance.new("UIScale")
uiScale.Parent = root
local function fitScale()
	local vp = workspace.CurrentCamera.ViewportSize
	uiScale.Scale = math.clamp(vp.X / 1920, 0.5, 1)
end
fitScale()
workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(fitScale)

local function notify(text)
	local l = Instance.new("TextLabel")
	l.Size = UDim2.fromOffset(380, 34)
	l.Position = UDim2.new(0.5, -190, 0, 12)
	l.BackgroundColor3 = theme.dark
	l.TextColor3 = theme.accent
	l.Font = FONT
	l.TextSize = 15
	l.Text = text
	l.Parent = gui
	Instance.new("UICorner", l).CornerRadius = UDim.new(0, 5)
	Debris:AddItem(l, 3)
end

local function makeDraggable(handle, target)
	local dragging, startMouse, startPos = false, nil, nil
	handle.InputBegan:Connect(function(i)
		if i.UserInputType == Enum.UserInputType.MouseButton1 then
			dragging = true
			startMouse = UIS:GetMouseLocation()
			startPos = target.Position
		end
	end)
	UIS.InputChanged:Connect(function(i)
		if dragging and i.UserInputType == Enum.UserInputType.MouseMovement then
			local d = (UIS:GetMouseLocation() - startMouse) / uiScale.Scale
			target.Position = UDim2.fromOffset(startPos.X.Offset + d.X, startPos.Y.Offset + d.Y)
		end
	end)
	UIS.InputEnded:Connect(function(i)
		if i.UserInputType == Enum.UserInputType.MouseButton1 then dragging = false end
	end)
end

local function label(parent, text, size, color, xAlign)
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Font = FONT
	l.TextSize = size or 14
	l.Text = text
	l.TextColor3 = color or theme.text
	l.TextXAlignment = xAlign or Enum.TextXAlignment.Left
	l.Parent = parent
	return l
end

-- generic window: header + body. Returns frame, body, header
local function makeWindow(title, icon, x, y, width)
	local win = Instance.new("Frame")
	win.Name = title
	win.Size = UDim2.fromOffset(width or 205, 0)
	win.AutomaticSize = Enum.AutomaticSize.Y
	win.Position = UDim2.fromOffset(x, y)
	win.ClipsDescendants = true
	bind(win, "BackgroundColor3", "bg")
	win.Parent = root
	Instance.new("UICorner", win).CornerRadius = UDim.new(0, 5)
	local wl = Instance.new("UIListLayout")
	wl.SortOrder = Enum.SortOrder.LayoutOrder
	wl.Parent = win

	local header = Instance.new("Frame")
	header.Size = UDim2.new(1, 0, 0, 37)
	header.LayoutOrder = 1
	bind(header, "BackgroundColor3", "header")
	header.BorderSizePixel = 0
	header.Parent = win
	local ic = label(header, icon, 14, theme.dim)
	ic.Position = UDim2.fromOffset(10, 0)
	ic.Size = UDim2.fromOffset(22, 37)
	local tl = label(header, title, 14)
	tl.Position = UDim2.fromOffset(36, 0)
	tl.Size = UDim2.new(1, -70, 1, 0)
	bind(tl, "TextColor3", "text")

	local body = Instance.new("Frame")
	body.Size = UDim2.new(1, 0, 0, 0)
	body.AutomaticSize = Enum.AutomaticSize.Y
	body.BackgroundTransparency = 1
	body.LayoutOrder = 2
	body.Parent = win
	local bl = Instance.new("UIListLayout")
	bl.SortOrder = Enum.SortOrder.LayoutOrder
	bl.Parent = body

	local chev = Instance.new("TextButton")
	chev.Size = UDim2.fromOffset(30, 37)
	chev.Position = UDim2.new(1, -32, 0, 0)
	chev.BackgroundTransparency = 1
	chev.Font = FONT
	chev.TextSize = 13
	chev.Text = "v"
	chev.TextColor3 = theme.dim
	chev.Parent = header
	chev.Activated:Connect(function()
		body.Visible = not body.Visible
		chev.Text = body.Visible and "v" or "^"
	end)

	makeDraggable(header, win)
	return win, body, header
end

---------------------------------------------------------------- Forward declarations
local cheats
local rows = {}
local refreshRow, refreshProfiles, updateActiveList, setCheat
local activeBody

---------------------------------------------------------------- Cheat state helpers
local lightningToken = 0
local staffConn
local origMaterials = {}
local noclipOrig = {}
local disabledObjects = {}
local textureToken = 0
local jumpOrig

local function applyTheme()
	for _, t in themed do t[1][t[2]] = theme[t[3]] end
	for _, c in cheats do refreshRow(c) end
	refreshProfiles()
	updateActiveList()
end

local function checkStaff(p)
	if p == player then return end
	local isStaff
	if STAFF_GROUP_ID > 0 then
		local ok, rank = pcall(function() return p:GetRankInGroup(STAFF_GROUP_ID) end)
		isStaff = ok and rank >= STAFF_MIN_RANK
	else
		isStaff = p.UserId == game.CreatorId
	end
	if isStaff then notify("STAFF DETECTED: " .. p.Name) end
end

local function applyStreamer(hide)
	for _, p in Players:GetPlayers() do
		local h = p.Character and p.Character:FindFirstChildOfClass("Humanoid")
		if h then
			h.DisplayDistanceType = hide and Enum.HumanoidDisplayDistanceType.None or Enum.HumanoidDisplayDistanceType.Viewer
		end
	end
	pcall(function() StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.PlayerList, not hide) end)
	pcall(function() StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Chat, not hide) end)
end

---------------------------------------------------------------- Cheat definitions
-- cat: which window it lives in. settings: sliders shown under the three dots.
-- toggle(state): runs when switched; tick(dt, char, hum, root): runs every frame while on; action(): one-shot
cheats = {
	-- Combat
	{ id = "AimAssist", cat = "Combat",
		settings = { { key = "range", name = "Range", min = 10, max = 120, step = 1, default = 60 },
			{ key = "strength", name = "Strength", min = 0.05, max = 1, step = 0.05, default = 0.15 } } },
	{ id = "KillAura", cat = "Blatant", updated = true,
		settings = { { key = "range", name = "Range", min = 6, max = 60, step = 1, default = 30 },
			{ key = "delay", name = "Swing delay", min = 0.05, max = 0.5, step = 0.01, default = 0.15 } },
		tick = function(dt, c, hum, rt)
			if not every("KillAura", cfg.KillAura.delay, dt) then return end
			local t, d = nearestTarget(cfg.KillAura.range)
			if t then
				rt.CFrame = CFrame.lookAt(rt.Position, Vector3.new(t.Position.X, rt.Position.Y, t.Position.Z))
				fire("hit", t, d)
			end
		end },
	{ id = "ProjectileAura", cat = "Combat",
		settings = { { key = "range", name = "Range", min = 20, max = 250, step = 1, default = 120 } },
		tick = function(dt, c, hum, rt)
			if not every("ProjectileAura", 0.5, dt) then return end
			local t = nearestTarget(cfg.ProjectileAura.range)
			if t then fire("projectile", rt.Position, t.Position, t) end
		end },
	{ id = "Sprint", cat = "Combat",
		settings = { { key = "speed", name = "Sprint speed", min = 16, max = 60, step = 1, default = 24 } },
		toggle = function(s)
			local _, hum = parts()
			if hum and not on.Speed then hum.WalkSpeed = s and cfg.Sprint.speed or DEFAULT_WALK end
		end,
		tick = function(dt, c, hum)
			if not on.Speed then hum.WalkSpeed = cfg.Sprint.speed end
		end },
	{ id = "Velocity", cat = "Combat",
		tick = function(dt, c, hum, rt)
			local v = rt.AssemblyLinearVelocity
			if hum.MoveDirection.Magnitude < 0.1 then
				rt.AssemblyLinearVelocity = Vector3.new(0, v.Y, 0)
			end
		end },

	-- Blatant
	{ id = "Fly", cat = "Blatant",
		settings = { { key = "speed", name = "Speed", min = 10, max = 200, step = 1, default = 70 } },
		toggle = function(s)
			local _, _, rt = parts()
			if not s and rt then rt.AssemblyLinearVelocity = Vector3.zero end
		end,
		tick = function(dt, c, hum, rt)
			local cam = workspace.CurrentCamera.CFrame
			local dir = Vector3.zero
			if UIS:IsKeyDown(Enum.KeyCode.W) then dir += cam.LookVector end
			if UIS:IsKeyDown(Enum.KeyCode.S) then dir -= cam.LookVector end
			if UIS:IsKeyDown(Enum.KeyCode.A) then dir -= cam.RightVector end
			if UIS:IsKeyDown(Enum.KeyCode.D) then dir += cam.RightVector end
			if UIS:IsKeyDown(Enum.KeyCode.Space) then dir += Vector3.yAxis end
			if UIS:IsKeyDown(Enum.KeyCode.LeftShift) then dir -= Vector3.yAxis end
			rt.AssemblyLinearVelocity = dir * cfg.Fly.speed + Vector3.new(0, 1.9, 0)
		end },
	{ id = "GodMode", cat = "Blatant", reapply = true,
		toggle = function(s)
			local _, hum = parts()
			if hum then
				hum.MaxHealth = s and 1e9 or 100
				hum.Health = hum.MaxHealth
			end
		end },
	{ id = "HighJump", cat = "Blatant", reapply = true, live = true,
		settings = { { key = "power", name = "Jump power", min = 50, max = 400, step = 5, default = 150 } },
		toggle = function(s)
			local _, hum = parts()
			if not hum then return end
			if s then
				if not jumpOrig then
					jumpOrig = { use = hum.UseJumpPower, power = hum.JumpPower, height = hum.JumpHeight }
				end
				hum.UseJumpPower = true
				hum.JumpPower = cfg.HighJump.power
			elseif jumpOrig then
				hum.UseJumpPower = jumpOrig.use
				hum.JumpPower = jumpOrig.power
				hum.JumpHeight = jumpOrig.height
				jumpOrig = nil
			else
				hum.JumpPower = DEFAULT_JUMP
			end
		end },
	{ id = "InfiniteJump", cat = "Blatant" },
	{ id = "LongJump", cat = "Blatant",
		settings = { { key = "boost", name = "Boost", min = 30, max = 200, step = 5, default = 90 } } },
	{ id = "Noclip", cat = "Blatant",
		toggle = function(s)
			if not s then
				for p, v in noclipOrig do
					if p.Parent then p.CanCollide = v end
				end
				noclipOrig = {}
			end
		end,
		tick = function(dt, c)
			for _, p in c:GetDescendants() do
				if p:IsA("BasePart") then
					if noclipOrig[p] == nil then noclipOrig[p] = p.CanCollide end
					p.CanCollide = false
				end
			end
		end },
	{ id = "RemoteSpam", cat = "Blatant",
		settings = { { key = "calls", name = "Calls per frame", min = 1, max = 100, step = 1, default = 20 } },
		tick = function(dt)
			for _ = 1, cfg.RemoteSpam.calls do fire("spam", os.clock()) end
		end },
	{ id = "Speed", cat = "Blatant",
		settings = { { key = "speed", name = "WalkSpeed", min = 16, max = 200, step = 1, default = 80 } },
		toggle = function(s)
			local _, hum = parts()
			if hum and not s then hum.WalkSpeed = on.Sprint and cfg.Sprint.speed or DEFAULT_WALK end
		end,
		tick = function(dt, c, hum)
			hum.WalkSpeed = cfg.Speed.speed
		end },
	{ id = "SpeedCF", cat = "Blatant",
		settings = { { key = "speed", name = "Studs per second", min = 20, max = 200, step = 1, default = 60 } },
		tick = function(dt, c, hum, rt)
			if hum.MoveDirection.Magnitude > 0 then rt.CFrame += hum.MoveDirection * cfg.SpeedCF.speed * dt end
		end },
	{ id = "Spider", cat = "Blatant",
		tick = function(dt, c, hum, rt)
			local params = RaycastParams.new()
			params.FilterDescendantsInstances = { c }
			if workspace:Raycast(rt.Position, rt.CFrame.LookVector * 3, params) then
				local v = rt.AssemblyLinearVelocity
				rt.AssemblyLinearVelocity = Vector3.new(v.X, 40, v.Z)
			end
		end },
	{ id = "Teleport", cat = "Blatant",
		settings = { { key = "distance", name = "Distance", min = 10, max = 200, step = 5, default = 60 } },
		action = function()
			local _, _, rt = parts()
			if rt then rt.CFrame += rt.CFrame.LookVector * cfg.Teleport.distance end
		end },

	-- Render
	{ id = "LightningTheme", cat = "Render",
		toggle = function(s)
			theme = s and themes.lightning or themes.default
			applyTheme()
			lightningToken += 1
			local token = lightningToken
			local cc = Lighting:FindFirstChild("CheatLightningCC")
			if not s then
				if cc then cc:Destroy() end
				return
			end
			if not cc then
				cc = Instance.new("ColorCorrectionEffect")
				cc.Name = "CheatLightningCC"
				cc.Parent = Lighting
			end
			cc.TintColor = Color3.fromRGB(190, 200, 255)
			cc.Brightness = -0.1
			cc.Saturation = -0.2
			task.spawn(function()
				while lightningToken == token do
					task.wait(math.random(30, 80) / 10)
					if lightningToken ~= token then break end
					cc.Brightness = 0.7
					task.wait(0.08)
					cc.Brightness = -0.1
					task.wait(0.1)
					cc.Brightness = 0.8
					TweenService:Create(cc, TweenInfo.new(0.6), { Brightness = -0.1 }):Play()
				end
			end)
		end },
	{ id = "TexturePack", cat = "Render",
		toggle = function(s)
			textureToken += 1
			local token = textureToken
			task.spawn(function()
				if s then
					local n = 0
					for _, d in workspace:GetDescendants() do
						if d:IsA("BasePart") and not d:IsA("Terrain") and not Players:GetPlayerFromCharacter(d.Parent)
							and d.Material ~= Enum.Material.SmoothPlastic then
							origMaterials[d] = d.Material
							d.Material = Enum.Material.SmoothPlastic
							n += 1
							if n % 300 == 0 then
								task.wait()
								if token ~= textureToken then return end
							end
						end
					end
				else
					for part, mat in origMaterials do
						if part.Parent then part.Material = mat end
					end
					origMaterials = {}
				end
			end)
		end },

	-- Utility
	{ id = "Disabler", cat = "Utility",
		toggle = function(s)
			if not s then
				for d, info in disabledObjects do
					pcall(function()
						if d:IsA("LocalScript") then d.Enabled = info.enabled else d.Parent = info.parent end
					end)
				end
				disabledObjects = {}
			end
		end,
		tick = function(dt)
			if not every("Disabler", 1, dt) then return end
			local hit = 0
			local roots = { player:FindFirstChild("PlayerScripts"), player:FindFirstChild("PlayerGui"), ReplicatedStorage }
			for _, r in roots do
				if r then
					for _, d in r:GetDescendants() do
						local name = d.Name:lower()
						if name:find("anticheat") or name:find("heartbeat") then
							if not disabledObjects[d] then
								disabledObjects[d] = { parent = d.Parent, enabled = d:IsA("LocalScript") and d.Enabled }
								if d:IsA("LocalScript") then d.Enabled = false else d.Parent = nil end
								hit += 1
							end
						end
					end
				end
			end
			if hit > 0 then fire("disablerReport", hit) end
		end },
	{ id = "SetPlayerLevel", cat = "Utility",
		settings = { { key = "level", name = "Level", min = 1, max = 9999, step = 1, default = 999 } },
		action = function()
			player:SetAttribute("Level", cfg.SetPlayerLevel.level) -- local only, never replicates
			fire("setLevel", cfg.SetPlayerLevel.level)
			notify("Tried to set level to " .. cfg.SetPlayerLevel.level .. " (check server output)")
		end },
	{ id = "StaffDetector", cat = "Utility",
		toggle = function(s)
			if staffConn then staffConn:Disconnect() staffConn = nil end
			if s then
				staffConn = Players.PlayerAdded:Connect(checkStaff)
				for _, p in Players:GetPlayers() do task.spawn(checkStaff, p) end
				notify("Staff detector ON")
			end
		end },
	{ id = "StreamerMode", cat = "Utility",
		toggle = function(s) applyStreamer(s) end,
		tick = function(dt)
			if every("Streamer", 1, dt) then applyStreamer(true) end
		end },
	{ id = "TestDamage", cat = "Utility", action = function() fire("testDamage") end },
	{ id = "TestKnockback", cat = "Utility", action = function() fire("testKnockback") end },

	-- World
	{ id = "Nuker", cat = "World",
		settings = { { key = "range", name = "Range", min = 5, max = 60, step = 1, default = 25 } },
		tick = function(dt, c, hum, rt)
			if not every("Nuker", 0.1, dt) then return end
			local n = 0
			for _, b in CollectionService:GetTagged("TestBlock") do
				local d = (b.Position - rt.Position).Magnitude
				if d <= cfg.Nuker.range then
					fire("break", b, d)
					n += 1
					if n >= 3 then break end
				end
			end
		end },

	-- Inventory
	{ id = "AutoBuy", cat = "Inventory",
		tick = function(dt)
			if every("AutoBuy", 1, dt) then
				local items = { "wool", "stone_sword", "iron_armor" }
				timers.buyIndex = ((timers.buyIndex or 0) % #items) + 1
				fire("buy", items[timers.buyIndex], 1)
			end
		end },
	{ id = "AutoConsume", cat = "Inventory",
		settings = { { key = "percent", name = "Heal below %", min = 10, max = 100, step = 5, default = 60 } },
		tick = function(dt, c, hum)
			if every("AutoConsume", 0.5, dt) and hum.Health < hum.MaxHealth * (cfg.AutoConsume.percent / 100) then
				fire("consume", "healing_potion")
			end
		end },
}

for _, c in cheats do
	cfg[c.id] = {}
	for _, s in c.settings or {} do cfg[c.id][s.key] = s.default end
end

---------------------------------------------------------------- Extra modules (matched to the reference screenshot)
local mouse = player:GetMouse()
local S = { esp = {}, orig = {}, hbOrig = {}, lastPos = {}, flagged = {}, yaw = 0, pitch = 0 }

local function nearestTagged(tag, maxDist)
	local _, _, rt = parts()
	if not rt then return end
	local best, bestD
	for _, p in CollectionService:GetTagged(tag) do
		if p:IsA("BasePart") then
			local d = (p.Position - rt.Position).Magnitude
			if d <= maxDist and (not bestD or d < bestD) then best, bestD = p, d end
		end
	end
	return best, bestD
end

local function otherCharacters()
	local list = {}
	for _, m in CollectionService:GetTagged("TestDummy") do table.insert(list, m) end
	for _, p in Players:GetPlayers() do
		if p ~= player and p.Character then table.insert(list, p.Character) end
	end
	return list
end

local function taggedList(tag)
	local list = {}
	for _, p in CollectionService:GetTagged(tag) do table.insert(list, p) end
	return list
end

local function kitOf(model)
	local p = Players:GetPlayerFromCharacter(model)
	return p and tostring(p:GetAttribute("Kit") or "no kit") or "Dummy"
end

-- local-only highlights / labels (nothing here replicates)
local function espClear(id)
	local reg = S.esp[id]
	if reg then
		for _, objs in reg do
			for _, o in objs do o:Destroy() end
		end
		S.esp[id] = nil
	end
end

local function espSync(id, targets, opts)
	local reg = S.esp[id]
	if not reg then
		reg = {}
		S.esp[id] = reg
	end
	local alive = {}
	for _, t in targets do
		alive[t] = true
		if not reg[t] then
			local objs = {}
			if opts.highlight ~= false then
				local h = Instance.new("Highlight")
				h.FillColor = opts.color
				h.OutlineColor = opts.color
				h.FillTransparency = opts.fill or 0.65
				h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
				h.Parent = t
				table.insert(objs, h)
			end
			if opts.text then
				local adornee = t
				if t:IsA("Model") then adornee = t.PrimaryPart or t:FindFirstChildWhichIsA("BasePart") end
				if adornee then
					local bb = Instance.new("BillboardGui")
					bb.Size = UDim2.fromOffset(140, 18)
					bb.StudsOffset = Vector3.new(0, 3, 0)
					bb.AlwaysOnTop = true
					bb.Adornee = adornee
					local l = Instance.new("TextLabel")
					l.Size = UDim2.fromScale(1, 1)
					l.BackgroundTransparency = 1
					l.Font = FONT
					l.TextSize = 13
					l.TextColor3 = opts.color
					l.TextStrokeTransparency = 0.5
					l.Text = type(opts.text) == "function" and opts.text(t) or opts.text
					l.Parent = bb
					bb.Parent = adornee
					table.insert(objs, bb)
				end
			end
			reg[t] = objs
		end
	end
	for t, objs in reg do
		if not alive[t] or not t.Parent then
			for _, o in objs do o:Destroy() end
			reg[t] = nil
		end
	end
end

local function espCheat(id, cat, getTargets, opts)
	return { id = id, cat = cat,
		toggle = function(s) if not s then espClear(id) end end,
		tick = function(dt)
			if every(id, 0.5, dt) then espSync(id, getTargets(), opts) end
		end }
end

local function applyHitboxes()
	local sz = cfg.HitBoxes.size
	for _, m in otherCharacters() do
		local r = m:FindFirstChild("HumanoidRootPart")
		if r then
			if not S.hbOrig[r] then S.hbOrig[r] = { size = r.Size, t = r.Transparency } end
			r.Size = Vector3.new(sz, sz, sz)
			r.Transparency = 0.7
		end
	end
end

local ringOffsets = {
	Vector3.new(4, 0, 0), Vector3.new(-4, 0, 0), Vector3.new(0, 0, 4), Vector3.new(0, 0, -4), Vector3.new(0, 4, 0),
}

-- remembers the last grounded spot (AntiFall / AutoPearl teleport back to it)
RunService.Stepped:Connect(function()
	local c, hum, rt = parts()
	if c and hum.FloorMaterial ~= Enum.Material.Air and rt.Position.Y > -5 then
		S.safe = rt.CFrame + Vector3.new(0, 3, 0)
	end
end)

-- Freecam camera loop
RunService:BindToRenderStep("CheatFreecam", Enum.RenderPriority.Camera.Value + 2, function(dt)
	if not on.Freecam then return end
	local cam = workspace.CurrentCamera
	if UIS:IsMouseButtonPressed(Enum.UserInputType.MouseButton2) then
		UIS.MouseBehavior = Enum.MouseBehavior.LockCurrentPosition
		local d = UIS:GetMouseDelta()
		S.yaw -= d.X * 0.003
		S.pitch = math.clamp(S.pitch - d.Y * 0.003, -1.5, 1.5)
	else
		UIS.MouseBehavior = Enum.MouseBehavior.Default
	end
	local rot = CFrame.Angles(0, S.yaw, 0) * CFrame.Angles(S.pitch, 0, 0)
	local move = Vector3.zero
	if UIS:IsKeyDown(Enum.KeyCode.W) then move += rot.LookVector end
	if UIS:IsKeyDown(Enum.KeyCode.S) then move -= rot.LookVector end
	if UIS:IsKeyDown(Enum.KeyCode.A) then move -= rot.RightVector end
	if UIS:IsKeyDown(Enum.KeyCode.D) then move += rot.RightVector end
	if UIS:IsKeyDown(Enum.KeyCode.E) then move += Vector3.yAxis end
	if UIS:IsKeyDown(Enum.KeyCode.Q) then move -= Vector3.yAxis end
	cam.CFrame = CFrame.new(cam.CFrame.Position + move * cfg.Freecam.speed * dt) * rot
end)

local extras = {
	---------------- Combat
	{ id = "AutoClicker", cat = "Combat",
		settings = { { key = "cps", name = "Clicks per second", min = 1, max = 40, step = 1, default = 18 } },
		tick = function(dt)
			if every("AutoClicker", 1 / cfg.AutoClicker.cps, dt) then fire("click", os.clock()) end
		end },
	{ id = "HitregAdjuster", cat = "Combat", updated = true,
		settings = { { key = "offset", name = "Distance spoof", min = 0, max = 12, step = 0.5, default = 4 } },
		tick = function(dt)
			if not every("HitregAdjuster", 0.3, dt) then return end
			local t, d = nearestTarget(40)
			if t then fire("hit", t, math.max(d - cfg.HitregAdjuster.offset, 0)) end
		end },
	{ id = "Reach", cat = "Combat",
		settings = { { key = "range", name = "Range", min = 6, max = 30, step = 0.5, default = 18 } },
		tick = function(dt)
			if not UIS:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) then return end
			if not every("Reach", 0.25, dt) then return end
			local t, d = nearestTarget(cfg.Reach.range)
			if t then fire("hit", t, d) end
		end },
	{ id = "SilentAim", cat = "Combat",
		settings = { { key = "range", name = "Range", min = 20, max = 250, step = 1, default = 100 } },
		tick = function(dt, c, hum, rt)
			if not every("SilentAim", 0.5, dt) then return end
			local t = nearestTarget(cfg.SilentAim.range)
			if t then fire("silentaim", rt.Position, t.Position, t) end
		end },
	{ id = "SilentAura", cat = "Combat",
		settings = { { key = "range", name = "Range", min = 6, max = 40, step = 1, default = 18 } },
		tick = function(dt)
			if not every("SilentAura", 0.2, dt) then return end
			local t, d = nearestTarget(cfg.SilentAura.range)
			if t then fire("hit", t, d) end -- unlike KillAura it never turns your character
		end },
	{ id = "TriggerBot", cat = "Combat",
		tick = function(dt, c, hum, rt)
			if not every("TriggerBot", 0.12, dt) then return end
			local part = mouse.Target
			local m = part and part:FindFirstAncestorOfClass("Model")
			if m and (CollectionService:HasTag(m, "TestDummy") or Players:GetPlayerFromCharacter(m)) then
				local r = m:FindFirstChild("HumanoidRootPart")
				if r then fire("hit", r, (r.Position - rt.Position).Magnitude) end
			end
		end },

	---------------- Blatant
	{ id = "AntiFall", cat = "Blatant",
		tick = function(dt, c, hum, rt)
			if rt.Position.Y < -15 and S.safe then
				rt.AssemblyLinearVelocity = Vector3.zero
				rt.CFrame = S.safe
				fire("antifall", rt.Position)
			end
		end },
	{ id = "AntiVoidFlag", cat = "Blatant",
		tick = function(dt, c, hum, rt)
			if rt.Position.Y < -15 then
				rt.AssemblyLinearVelocity = Vector3.new(0, 120, 0)
				fire("antivoid", rt.Position.Y)
			end
		end },
	{ id = "CannonSpeed", cat = "Blatant",
		settings = { { key = "speed", name = "Air speed", min = 20, max = 150, step = 1, default = 70 } },
		tick = function(dt, c, hum, rt)
			if hum.FloorMaterial == Enum.Material.Air and hum.MoveDirection.Magnitude > 0 then
				local v = rt.AssemblyLinearVelocity
				local h = hum.MoveDirection * cfg.CannonSpeed.speed
				rt.AssemblyLinearVelocity = Vector3.new(h.X, v.Y, h.Z)
				if every("CannonSpeed", 1, dt) then fire("airspeed", cfg.CannonSpeed.speed) end
			end
		end },
	{ id = "FastBreak", cat = "Blatant",
		settings = { { key = "delay", name = "Break delay", min = 0.01, max = 0.5, step = 0.01, default = 0.05 } },
		tick = function(dt, c, hum, rt)
			if not UIS:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) then return end
			if not every("FastBreak", cfg.FastBreak.delay, dt) then return end
			local b = mouse.Target
			if b and (CollectionService:HasTag(b, "TestBlock") or CollectionService:HasTag(b, "TestBed")) then
				fire("break", b, (b.Position - rt.Position).Magnitude)
			end
		end },
	{ id = "HitBoxes", cat = "Blatant", live = true,
		settings = { { key = "size", name = "Hitbox size", min = 2, max = 20, step = 1, default = 8 } },
		toggle = function(s)
			if s then
				applyHitboxes()
				fire("hitbox", cfg.HitBoxes.size)
			else
				for part, o in S.hbOrig do
					if part.Parent then
						part.Size = o.size
						part.Transparency = o.t
					end
				end
				S.hbOrig = {}
			end
		end,
		tick = function(dt)
			if every("HitBoxes", 1, dt) then applyHitboxes() end
		end },
	{ id = "InfiniteFly", cat = "Blatant",
		settings = { { key = "speed", name = "Speed", min = 10, max = 200, step = 1, default = 50 } },
		toggle = function(s)
			local _, _, rt = parts()
			if not s and rt then rt.AssemblyLinearVelocity = Vector3.zero end
		end,
		tick = function(dt, c, hum, rt)
			local vy = 1.9
			if UIS:IsKeyDown(Enum.KeyCode.Space) then vy = 50 elseif UIS:IsKeyDown(Enum.KeyCode.LeftShift) then vy = -50 end
			rt.AssemblyLinearVelocity = hum.MoveDirection * cfg.InfiniteFly.speed + Vector3.new(0, vy, 0)
		end },
	{ id = "KeepSprint", cat = "Blatant",
		settings = { { key = "speed", name = "Sprint speed", min = 16, max = 60, step = 1, default = 24 } },
		toggle = function(s)
			local _, hum = parts()
			if hum and not s and not on.Speed and not on.Sprint then hum.WalkSpeed = DEFAULT_WALK end
		end,
		tick = function(dt, c, hum)
			if not on.Speed and not on.Sprint and UIS:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) then
				hum.WalkSpeed = cfg.KeepSprint.speed
			end
		end },
	{ id = "NoFall", cat = "Blatant",
		tick = function(dt, c, hum, rt)
			local v = rt.AssemblyLinearVelocity
			if v.Y < -60 then
				local params = RaycastParams.new()
				params.FilterDescendantsInstances = { c }
				if workspace:Raycast(rt.Position, Vector3.new(0, -14, 0), params) then
					rt.AssemblyLinearVelocity = Vector3.new(v.X, -8, v.Z)
					fire("nofall", v.Y)
				end
			end
		end },
	{ id = "NoSlow", cat = "Blatant",
		tick = function(dt, c, hum)
			if hum.WalkSpeed < DEFAULT_WALK then
				local was = hum.WalkSpeed
				hum.WalkSpeed = DEFAULT_WALK
				fire("noslow", was)
			end
		end },

	---------------- Render
	espCheat("BedESP", "Render", function() return taggedList("TestBed") end,
		{ color = Color3.fromRGB(255, 90, 90), text = "Bed" }),
	espCheat("BedPlates", "Render", function() return taggedList("TestBed") end,
		{ color = Color3.fromRGB(255, 200, 80), highlight = false, text = "[ BED PLATE ]" }),
	espCheat("Chams", "Render", otherCharacters, { color = Color3.fromRGB(230, 86, 150), fill = 0.15 }),
	espCheat("CropESP", "Render", function() return taggedList("TestCrop") end,
		{ color = Color3.fromRGB(110, 220, 110), text = "Crop" }),
	espCheat("ESP", "Render", otherCharacters, { color = Color3.fromRGB(255, 255, 255), text = function(t) return t.Name end }),
	{ id = "FPSBooster", cat = "Render",
		toggle = function(s)
			if s then
				S.orig.shadows = Lighting.GlobalShadows
				Lighting.GlobalShadows = false
				S.orig.fx, S.orig.particles = {}, {}
				for _, e in Lighting:GetChildren() do
					if e:IsA("PostEffect") and e.Name:sub(1, 5) ~= "Cheat" then
						S.orig.fx[e] = e.Enabled
						e.Enabled = false
					end
				end
				for _, d in workspace:GetDescendants() do
					if d:IsA("ParticleEmitter") or d:IsA("Trail") then
						S.orig.particles[d] = d.Enabled
						d.Enabled = false
					end
				end
			elseif S.orig.fx then
				Lighting.GlobalShadows = S.orig.shadows
				for e, en in S.orig.fx do if e.Parent then e.Enabled = en end end
				for d, en in S.orig.particles do if d.Parent then d.Enabled = en end end
				S.orig.fx, S.orig.particles = nil, nil
			end
		end },
	espCheat("ItemESP", "Render", function() return taggedList("TestItem") end,
		{ color = Color3.fromRGB(255, 230, 90), text = function(t) return t.Name end }),
	{ id = "KitDisplay", cat = "Render",
		toggle = function(s)
			if S.kitGui then S.kitGui:Destroy() S.kitGui = nil end
			if s then
				local l = label(root, "", 14, theme.accent)
				l.Name = "KitDisplay"
				l.Size = UDim2.fromOffset(220, 90)
				l.Position = UDim2.fromOffset(10, 900)
				l.TextYAlignment = Enum.TextYAlignment.Top
				S.kitGui = l
			end
		end,
		tick = function(dt)
			if S.kitGui and every("KitDisplay", 1, dt) then
				local lines = {}
				for _, p in Players:GetPlayers() do
					table.insert(lines, p.Name .. ": " .. tostring(p:GetAttribute("Kit") or "none"))
				end
				S.kitGui.Text = table.concat(lines, "\n")
			end
		end },
	espCheat("KitESP", "Render", otherCharacters, { color = Color3.fromRGB(120, 200, 255), text = kitOf }),
	{ id = "Shaders", cat = "Render", live = true,
		settings = { { key = "saturation", name = "Saturation", min = -1, max = 1, step = 0.05, default = 0.3 },
			{ key = "bloom", name = "Bloom", min = 0, max = 2, step = 0.05, default = 0.6 } },
		toggle = function(s)
			local cc = Lighting:FindFirstChild("CheatShadersCC")
			local bl = Lighting:FindFirstChild("CheatShadersBloom")
			if not s then
				if cc then cc:Destroy() end
				if bl then bl:Destroy() end
				return
			end
			if not cc then
				cc = Instance.new("ColorCorrectionEffect")
				cc.Name = "CheatShadersCC"
				cc.Parent = Lighting
			end
			if not bl then
				bl = Instance.new("BloomEffect")
				bl.Name = "CheatShadersBloom"
				bl.Parent = Lighting
			end
			cc.Saturation = cfg.Shaders.saturation
			cc.Contrast = 0.1
			bl.Intensity = cfg.Shaders.bloom
			bl.Size = 24
			bl.Threshold = 1.2
		end },
	{ id = "SkinChanger", cat = "Render", reapply = true,
		toggle = function(s)
			local ch = player.Character
			local bc = ch and ch:FindFirstChildOfClass("BodyColors")
			if not bc then return end
			if s then
				if not S.orig.skin then
					S.orig.skin = { bc.HeadColor3, bc.TorsoColor3, bc.LeftArmColor3, bc.RightArmColor3, bc.LeftLegColor3, bc.RightLegColor3 }
				end
				local col = Color3.fromRGB(230, 86, 150)
				bc.HeadColor3, bc.TorsoColor3, bc.LeftArmColor3 = col, col, col
				bc.RightArmColor3, bc.LeftLegColor3, bc.RightLegColor3 = col, col, col
			elseif S.orig.skin then
				local o = S.orig.skin
				bc.HeadColor3, bc.TorsoColor3, bc.LeftArmColor3 = o[1], o[2], o[3]
				bc.RightArmColor3, bc.LeftLegColor3, bc.RightLegColor3 = o[4], o[5], o[6]
				S.orig.skin = nil
			end
		end },
	espCheat("StorageESP", "Render", function() return taggedList("TestChest") end,
		{ color = Color3.fromRGB(255, 160, 60), text = "Chest" }),

	---------------- Utility
	{ id = "AntiSuffocate", cat = "Utility",
		tick = function(dt, c, hum, rt)
			if not every("AntiSuffocate", 0.25, dt) then return end
			local params = OverlapParams.new()
			params.FilterType = Enum.RaycastFilterType.Exclude
			params.FilterDescendantsInstances = { c }
			for _, p in workspace:GetPartBoundsInBox(rt.CFrame, Vector3.new(1, 2, 1), params) do
				if p.CanCollide then
					rt.CFrame += Vector3.new(0, 5, 0)
					fire("antisuffocate", p.Name)
					break
				end
			end
		end },
	{ id = "AutoMatchDodge", cat = "Utility",
		toggle = function(s)
			if S.dodgeConn then S.dodgeConn:Disconnect() S.dodgeConn = nil end
			if s then
				S.dodgeConn = Players.PlayerAdded:Connect(function(p)
					notify("AutoMatchDodge: dodging " .. p.Name)
					fire("dodge", p.UserId)
				end)
			end
		end },
	{ id = "AutoPearl", cat = "Utility",
		tick = function(dt, c, hum, rt)
			if rt.Position.Y < -10 and S.safe and os.clock() > (S.pearlCd or 0) then
				S.pearlCd = os.clock() + 3
				rt.AssemblyLinearVelocity = Vector3.zero
				rt.CFrame = S.safe
				fire("pearl", rt.Position)
			end
		end },
	{ id = "AutoQueue", cat = "Utility",
		tick = function(dt)
			if every("AutoQueue", 5, dt) then fire("queue", os.clock()) end
		end },
	{ id = "AutoShoot", cat = "Utility",
		settings = { { key = "range", name = "Range", min = 20, max = 250, step = 1, default = 100 } },
		tick = function(dt, c, hum, rt)
			if not every("AutoShoot", 0.8, dt) then return end
			local t = nearestTarget(cfg.AutoShoot.range)
			if t then fire("autoshoot", rt.Position, t.Position, t) end
		end },
	{ id = "AutoVoidDrop", cat = "Utility",
		tick = function(dt, c, hum, rt)
			if rt.Position.Y < -10 and every("AutoVoidDrop", 0.5, dt) then fire("voiddrop", rt.Position) end
		end },
	{ id = "CheatDetector", cat = "Utility",
		settings = { { key = "maxSpeed", name = "Max studs/sec", min = 20, max = 120, step = 1, default = 45 } },
		tick = function(dt)
			if not every("CheatDetector", 0.5, dt) then return end
			for _, p in Players:GetPlayers() do
				local r = p ~= player and p.Character and p.Character:FindFirstChild("HumanoidRootPart")
				if r then
					local now = os.clock()
					local last = S.lastPos[p]
					if last then
						local flat = Vector3.new(r.Position.X - last.pos.X, 0, r.Position.Z - last.pos.Z).Magnitude
						local speed = flat / math.max(now - last.t, 0.01)
						if speed > cfg.CheatDetector.maxSpeed and now - (S.flagged[p] or -10) > 10 then
							S.flagged[p] = now
							notify(("%s moving %.0f studs/s"):format(p.Name, speed))
						end
					end
					S.lastPos[p] = { pos = r.Position, t = now }
				end
			end
		end },
	{ id = "DeviceSpoofer", cat = "Utility",
		toggle = function(s) if s then fire("device", "Mobile") end end,
		tick = function(dt)
			if every("DeviceSpoofer", 5, dt) then fire("device", "Mobile") end
		end },
	{ id = "FakeLag", cat = "Utility",
		settings = { { key = "lag", name = "Freeze ms per sec", min = 50, max = 900, step = 10, default = 250 } },
		toggle = function(s)
			local _, _, rt = parts()
			if rt and not s then rt.Anchored = false end
		end,
		tick = function(dt, c, hum, rt)
			rt.Anchored = (os.clock() % 1) < cfg.FakeLag.lag / 1000
		end },
	{ id = "InfiniteKrystal", cat = "Utility",
		settings = { { key = "amount", name = "Amount", min = 1, max = 9999, step = 1, default = 999 } },
		tick = function(dt)
			if every("InfiniteKrystal", 1, dt) then fire("resource", "krystal", cfg.InfiniteKrystal.amount) end
		end },
	{ id = "KitExtender", cat = "Utility",
		settings = { { key = "mult", name = "Duration multiplier", min = 1, max = 5, step = 0.1, default = 2 } },
		tick = function(dt)
			if every("KitExtender", 1, dt) then fire("kitextend", cfg.KitExtender.mult) end
		end },
	{ id = "MatchHistoryViewer", cat = "Utility",
		action = function() notify("Match history: nothing recorded in the test place") end },
	{ id = "NickHider", cat = "Utility", reapply = true,
		toggle = function(s)
			local _, hum = parts()
			if hum then hum.DisplayName = s and "Hidden" or player.DisplayName end
		end },
	{ id = "PickUpRange", cat = "Utility",
		settings = { { key = "range", name = "Range", min = 5, max = 60, step = 1, default = 25 } },
		tick = function(dt)
			if not every("PickUpRange", 0.25, dt) then return end
			local it, d = nearestTagged("TestItem", cfg.PickUpRange.range)
			if it then fire("pickup", it, d) end
		end },
	{ id = "TestSlow", cat = "Utility", action = function() fire("testSlow") end },

	---------------- World
	{ id = "Anti-AFK", cat = "World",
		toggle = function(s)
			if S.afkConn then S.afkConn:Disconnect() S.afkConn = nil end
			if s then
				S.afkConn = player.Idled:Connect(function()
					local ok, vu = pcall(function() return game:GetService("VirtualUser") end)
					if ok and vu then
						vu:CaptureController()
						vu:ClickButton2(Vector2.zero)
					end
					fire("antiafk")
				end)
			end
		end },
	{ id = "AutoTool", cat = "World",
		tick = function(dt)
			if not every("AutoTool", 0.3, dt) then return end
			local t = mouse.Target
			if t and (CollectionService:HasTag(t, "TestBlock") or CollectionService:HasTag(t, "TestBed")) then
				fire("autotool", "pickaxe")
			end
		end },
	{ id = "BedAssist", cat = "World",
		settings = { { key = "range", name = "Range", min = 5, max = 60, step = 1, default = 20 } },
		tick = function(dt)
			if not every("BedAssist", 0.3, dt) then return end
			local bed, d = nearestTagged("TestBed", cfg.BedAssist.range)
			if bed then fire("break", bed, d) end
		end },
	{ id = "BedProtector", cat = "World",
		tick = function(dt)
			if not every("BedProtector", 0.5, dt) then return end
			local bed = nearestTagged("TestBed", 30)
			if bed then
				for _, off in ringOffsets do fire("place", bed.Position + off) end
			end
		end },
	{ id = "Block-In", cat = "World",
		tick = function(dt, c, hum, rt)
			if not every("Block-In", 0.5, dt) then return end
			for _, off in ringOffsets do fire("place", rt.Position + off * 0.75) end
		end },
	{ id = "ChestSteal", cat = "World",
		tick = function(dt)
			if not every("ChestSteal", 0.3, dt) then return end
			local chest, d = nearestTagged("TestChest", 15)
			if chest then fire("chest", chest, d, "steal") end
		end },
	{ id = "Freecam", cat = "World",
		settings = { { key = "speed", name = "Speed", min = 5, max = 150, step = 1, default = 40 } },
		toggle = function(s)
			local cam = workspace.CurrentCamera
			local _, _, rt = parts()
			if s then
				local x, y = cam.CFrame:ToOrientation()
				S.pitch, S.yaw = x, y
				cam.CameraType = Enum.CameraType.Scriptable
				if rt then rt.Anchored = true end
			else
				cam.CameraType = Enum.CameraType.Custom
				UIS.MouseBehavior = Enum.MouseBehavior.Default
				if rt then rt.Anchored = false end
			end
		end },
	espCheat("KitSpy", "World", otherCharacters, { color = Color3.fromRGB(200, 160, 255), highlight = false, text = kitOf }),
	{ id = "PhaseMine", cat = "World",
		settings = { { key = "range", name = "Range", min = 5, max = 60, step = 1, default = 20 } },
		tick = function(dt, c, hum, rt)
			if not every("PhaseMine", 0.15, dt) then return end
			local blocks = CollectionService:GetTagged("TestBlock")
			if #blocks == 0 then return end
			local cam = workspace.CurrentCamera.CFrame
			local params = RaycastParams.new()
			params.FilterType = Enum.RaycastFilterType.Include
			params.FilterDescendantsInstances = blocks -- only blocks count, so walls in between are ignored
			local hit = workspace:Raycast(cam.Position, cam.LookVector * cfg.PhaseMine.range, params)
			if hit then fire("break", hit.Instance, (hit.Instance.Position - rt.Position).Magnitude) end
		end },

	---------------- Inventory
	{ id = "ArmorSwitch", cat = "Inventory",
		tick = function(dt)
			if every("ArmorSwitch", 1, dt) and nearestTarget(20) then fire("armorswitch", "iron_armor") end
		end },
	{ id = "AutoChestSplit", cat = "Inventory",
		tick = function(dt)
			if not every("AutoChestSplit", 1, dt) then return end
			local chest, d = nearestTagged("TestChest", 15)
			if chest then fire("chest", chest, d, "split") end
		end },
	{ id = "AutoFish", cat = "Inventory",
		tick = function(dt)
			if every("AutoFish", 3, dt) then fire("fish", os.clock()) end -- perfectly even timing = bot-like
		end },
	{ id = "AutoHotbar", cat = "Inventory",
		tick = function(dt)
			if every("AutoHotbar", 2, dt) then fire("hotbar", os.clock()) end
		end },
	{ id = "AutoSteal", cat = "Inventory",
		tick = function(dt)
			if not every("AutoSteal", 1, dt) then return end
			local t, d = nearestTarget(10)
			if t then fire("steal", t, d) end
		end },
	{ id = "FastConsume", cat = "Inventory",
		tick = function(dt, c, hum)
			if hum.Health < hum.MaxHealth and every("FastConsume", 0.05, dt) then fire("consume", "apple") end
		end },
}

for _, c in extras do
	table.insert(cheats, c)
	cfg[c.id] = {}
	for _, s in c.settings or {} do cfg[c.id][s.key] = s.default end
end

---------------------------------------------------------------- Windows
local columns = {}
local categories = {
	{ "Combat", "⚔", 219 }, { "Blatant", "☠", 433 }, { "Render", "👁", 647 }, { "Utility", "🛠", 861 },
	{ "World", "🌐", 1074 }, { "Inventory", "🎒", 1288 },
}
local bodies = {}
for _, cat in categories do
	local win, body = makeWindow(cat[1], cat[2], cat[3], 14)
	columns[cat[1]] = win
	bodies[cat[1]] = body
end

-- module rows (alphabetical inside each window, like the reference)
local sorted = table.clone(cheats)
table.sort(sorted, function(a, b) return a.id:lower() < b.id:lower() end)

local function makeSlider(parent, c, s, order)
	local holder = Instance.new("Frame")
	holder.Size = UDim2.new(1, 0, 0, 40)
	holder.LayoutOrder = order
	holder.BorderSizePixel = 0
	bind(holder, "BackgroundColor3", "dark")
	holder.Parent = parent
	local nm = label(holder, s.name, 13, theme.dim)
	nm.Position = UDim2.fromOffset(12, 4)
	nm.Size = UDim2.new(0.6, 0, 0, 16)
	local val = label(holder, "", 13, theme.text, Enum.TextXAlignment.Right)
	val.Position = UDim2.new(0.5, 0, 0, 4)
	val.Size = UDim2.new(0.5, -12, 0, 16)
	local track = Instance.new("Frame")
	track.Position = UDim2.new(0, 12, 0, 27)
	track.Size = UDim2.new(1, -24, 0, 4)
	track.BackgroundColor3 = Color3.fromRGB(60, 60, 60)
	track.BorderSizePixel = 0
	track.Parent = holder
	Instance.new("UICorner", track).CornerRadius = UDim.new(1, 0)
	local fill = Instance.new("Frame")
	fill.BorderSizePixel = 0
	bind(fill, "BackgroundColor3", "accent")
	fill.Parent = track
	Instance.new("UICorner", fill).CornerRadius = UDim.new(1, 0)

	local function render()
		local v = cfg[c.id][s.key]
		fill.Size = UDim2.fromScale((v - s.min) / (s.max - s.min), 1)
		val.Text = s.step < 1 and string.format("%.2f", v) or tostring(v)
	end
	render()

	local function setFromX(x)
		local rel = math.clamp((x - track.AbsolutePosition.X) / track.AbsoluteSize.X, 0, 1)
		local v = s.min + (s.max - s.min) * rel
		v = math.floor(v / s.step + 0.5) * s.step
		cfg[c.id][s.key] = tonumber(string.format("%.3f", math.clamp(v, s.min, s.max)))
		render()
		if c.live and on[c.id] and c.toggle then c.toggle(true) end
	end

	local hit = Instance.new("TextButton")
	hit.Text = ""
	hit.BackgroundTransparency = 1
	hit.Position = UDim2.new(0, 6, 0, 20)
	hit.Size = UDim2.new(1, -12, 0, 18)
	hit.Parent = holder
	local dragging = false
	hit.InputBegan:Connect(function(i)
		if i.UserInputType == Enum.UserInputType.MouseButton1 then
			dragging = true
			setFromX(i.Position.X)
		end
	end)
	UIS.InputChanged:Connect(function(i)
		if dragging and i.UserInputType == Enum.UserInputType.MouseMovement then setFromX(i.Position.X) end
	end)
	UIS.InputEnded:Connect(function(i)
		if i.UserInputType == Enum.UserInputType.MouseButton1 then dragging = false end
	end)
end

refreshRow = function(c)
	local r = rows[c.id]
	if not r then return end
	local isOn = on[c.id] == true
	r.btn.BackgroundColor3 = isOn and theme.accent or theme.row
	r.btn.TextColor3 = isOn and Color3.new(1, 1, 1) or theme.text
	for _, d in r.dots do d.BackgroundColor3 = isOn and Color3.new(1, 1, 1) or theme.dim end
end

setCheat = function(c, state)
	if c.action then return end
	if (on[c.id] == true) == state then return end
	on[c.id] = state
	if c.toggle then c.toggle(state) end
	refreshRow(c)
	updateActiveList()
end

local function activate(c)
	if c.action then
		c.action()
		local r = rows[c.id]
		if r then
			r.btn.BackgroundColor3 = theme.accent
			task.delay(0.15, function() refreshRow(c) end)
		end
		return
	end
	setCheat(c, not on[c.id])
end

for i, c in sorted do
	local body = bodies[c.cat]
	local holder = Instance.new("Frame")
	holder.Size = UDim2.new(1, 0, 0, 0)
	holder.AutomaticSize = Enum.AutomaticSize.Y
	holder.BackgroundTransparency = 1
	holder.LayoutOrder = i
	holder.Parent = body
	local hl = Instance.new("UIListLayout")
	hl.SortOrder = Enum.SortOrder.LayoutOrder
	hl.Parent = holder

	local btn = Instance.new("TextButton")
	btn.Size = UDim2.new(1, 0, 0, 37)
	btn.LayoutOrder = 1
	btn.BorderSizePixel = 0
	btn.AutoButtonColor = false
	btn.Font = FONT
	btn.TextSize = 14
	btn.Text = c.id
	btn.TextXAlignment = Enum.TextXAlignment.Left
	btn.Parent = holder
	Instance.new("UIPadding", btn).PaddingLeft = UDim.new(0, 14)

	if c.updated then
		local tag = Instance.new("TextLabel")
		tag.Size = UDim2.fromOffset(62, 16)
		tag.Position = UDim2.new(1, -100, 0.5, -8)
		tag.Font = FONT
		tag.TextSize = 11
		tag.Text = "UPDATED"
		tag.TextColor3 = Color3.new(1, 1, 1)
		tag.BorderSizePixel = 0
		bind(tag, "BackgroundColor3", "accent")
		tag.Parent = btn
		Instance.new("UICorner", tag).CornerRadius = UDim.new(0, 4)
	end

	local dotsBtn = Instance.new("TextButton")
	dotsBtn.Text = ""
	dotsBtn.BackgroundTransparency = 1
	dotsBtn.Size = UDim2.fromOffset(30, 37)
	dotsBtn.Position = UDim2.new(1, -30, 0, 0)
	dotsBtn.ZIndex = 2
	dotsBtn.Parent = btn
	local dots = {}
	for k = 0, 2 do
		local d = Instance.new("Frame")
		d.Size = UDim2.fromOffset(4, 4)
		d.Position = UDim2.new(0.5, -2, 0, 11 + k * 7)
		d.BorderSizePixel = 0
		d.ZIndex = 2
		d.Parent = dotsBtn
		Instance.new("UICorner", d).CornerRadius = UDim.new(1, 0)
		table.insert(dots, d)
	end

	local settingsFrame = Instance.new("Frame")
	settingsFrame.Size = UDim2.new(1, 0, 0, 0)
	settingsFrame.AutomaticSize = Enum.AutomaticSize.Y
	settingsFrame.BackgroundTransparency = 1
	settingsFrame.LayoutOrder = 2
	settingsFrame.Visible = false
	settingsFrame.Parent = holder
	local sl = Instance.new("UIListLayout")
	sl.SortOrder = Enum.SortOrder.LayoutOrder
	sl.Parent = settingsFrame

	if c.settings then
		for n, s in c.settings do makeSlider(settingsFrame, c, s, n) end
	else
		local none = Instance.new("Frame")
		none.Size = UDim2.new(1, 0, 0, 28)
		none.BorderSizePixel = 0
		bind(none, "BackgroundColor3", "dark")
		none.Parent = settingsFrame
		local nl = label(none, "No settings", 13, theme.dim)
		nl.Position = UDim2.fromOffset(12, 0)
		nl.Size = UDim2.new(1, -12, 1, 0)
	end

	rows[c.id] = { btn = btn, dots = dots }
	btn.Activated:Connect(function() activate(c) end)
	dotsBtn.Activated:Connect(function() settingsFrame.Visible = not settingsFrame.Visible end)
end

---------------------------------------------------------------- Profiles window
local profWin, profBody = makeWindow("Profiles", "≡", 1502, 14)
columns.Profiles = profWin

local profiles = {
	default = {},
	legit = { "Sprint", "AutoConsume" },
	blatant = { "Speed", "Fly", "KillAura", "Nuker" },
	panic = {},
}
local profileOrder = { "default", "legit", "blatant", "panic" }
local currentProfile = "default"
local pill

local inputRow = Instance.new("Frame")
inputRow.Size = UDim2.new(1, 0, 0, 44)
inputRow.LayoutOrder = 1
inputRow.BackgroundTransparency = 1
inputRow.Parent = profBody
local box = Instance.new("TextBox")
box.Size = UDim2.new(1, -16, 0, 30)
box.Position = UDim2.fromOffset(8, 7)
box.BorderSizePixel = 0
box.Font = FONT
box.TextSize = 14
box.PlaceholderText = "Type name"
box.PlaceholderColor3 = theme.dim
box.Text = ""
box.ClearTextOnFocus = false
box.TextXAlignment = Enum.TextXAlignment.Left
bind(box, "BackgroundColor3", "dark")
bind(box, "TextColor3", "text")
box.Parent = inputRow
Instance.new("UIPadding", box).PaddingLeft = UDim.new(0, 8)
Instance.new("UICorner", box).CornerRadius = UDim.new(0, 4)
local plus = Instance.new("TextButton")
plus.Size = UDim2.fromOffset(22, 22)
plus.Position = UDim2.new(1, -34, 0, 11)
plus.Text = "+"
plus.Font = Enum.Font.GothamBold
plus.TextSize = 16
plus.TextColor3 = Color3.new(1, 1, 1)
plus.BorderSizePixel = 0
bind(plus, "BackgroundColor3", "accent")
plus.Parent = inputRow
Instance.new("UICorner", plus).CornerRadius = UDim.new(1, 0)

local profileList = Instance.new("Frame")
profileList.Size = UDim2.new(1, 0, 0, 0)
profileList.AutomaticSize = Enum.AutomaticSize.Y
profileList.BackgroundTransparency = 1
profileList.LayoutOrder = 2
profileList.Parent = profBody
local pll = Instance.new("UIListLayout")
pll.SortOrder = Enum.SortOrder.LayoutOrder
pll.Padding = UDim.new(0, 4)
pll.Parent = profileList
local plp = Instance.new("UIPadding")
plp.PaddingLeft = UDim.new(0, 8)
plp.PaddingRight = UDim.new(0, 8)
plp.PaddingBottom = UDim.new(0, 8)
plp.Parent = profileList

local function loadProfile(name)
	local set = {}
	for _, id in profiles[name] do set[id] = true end
	for _, c in cheats do
		if not c.action then setCheat(c, set[c.id] == true) end
	end
	currentProfile = name
	refreshProfiles()
end

refreshProfiles = function()
	for _, ch in profileList:GetChildren() do
		if ch:IsA("TextButton") then ch:Destroy() end
	end
	for i, name in profileOrder do
		local selected = name == currentProfile
		local b = Instance.new("TextButton")
		b.Size = UDim2.new(1, 0, 0, 33)
		b.LayoutOrder = i
		b.BorderSizePixel = 0
		b.AutoButtonColor = false
		b.Font = FONT
		b.TextSize = 14
		b.Text = name
		b.TextXAlignment = Enum.TextXAlignment.Left
		b.BackgroundColor3 = selected and theme.accent or theme.sub
		b.TextColor3 = selected and Color3.new(1, 1, 1) or theme.dim
		b.Parent = profileList
		Instance.new("UIPadding", b).PaddingLeft = UDim.new(0, 10)
		Instance.new("UICorner", b).CornerRadius = UDim.new(0, 4)
		b.Activated:Connect(function() loadProfile(name) end)

		local del = Instance.new("TextButton")
		del.Text = ""
		del.BackgroundTransparency = 1
		del.Size = UDim2.fromOffset(28, 33)
		del.Position = UDim2.new(1, -28, 0, 0)
		del.Parent = b
		for k = 0, 2 do
			local d = Instance.new("Frame")
			d.Size = UDim2.fromOffset(4, 4)
			d.Position = UDim2.new(0.5, -2, 0, 9 + k * 6)
			d.BorderSizePixel = 0
			d.BackgroundColor3 = selected and Color3.new(1, 1, 1) or theme.dim
			d.Parent = del
			Instance.new("UICorner", d).CornerRadius = UDim.new(1, 0)
		end
		-- the dots delete a profile (default can't be deleted)
		del.Activated:Connect(function()
			if name == "default" then return end
			profiles[name] = nil
			table.remove(profileOrder, table.find(profileOrder, name))
			if currentProfile == name then currentProfile = "default" end
			refreshProfiles()
		end)
	end
	if pill then pill.Text = string.upper(currentProfile) end
end

plus.Activated:Connect(function()
	local name = box.Text:gsub("^%s+", ""):gsub("%s+$", "")
	if name == "" or profiles[name] then
		notify(name == "" and "Type a profile name first" or "That profile already exists")
		return
	end
	local set = {}
	for _, c in cheats do
		if on[c.id] then table.insert(set, c.id) end
	end
	profiles[name] = set
	table.insert(profileOrder, name)
	currentProfile = name
	box.Text = ""
	refreshProfiles()
	notify("Saved profile: " .. name)
end)

---------------------------------------------------------------- Main panel (left)
local mainWin = Instance.new("Frame")
mainWin.Name = "Main"
mainWin.Size = UDim2.fromOffset(204, 0)
mainWin.AutomaticSize = Enum.AutomaticSize.Y
mainWin.Position = UDim2.fromOffset(6, 14)
mainWin.ClipsDescendants = true
bind(mainWin, "BackgroundColor3", "bg")
mainWin.Parent = root
Instance.new("UICorner", mainWin).CornerRadius = UDim.new(0, 5)
local ml = Instance.new("UIListLayout")
ml.SortOrder = Enum.SortOrder.LayoutOrder
ml.Parent = mainWin

local mainHeader = Instance.new("Frame")
mainHeader.Size = UDim2.new(1, 0, 0, 48)
mainHeader.LayoutOrder = 1
mainHeader.BorderSizePixel = 0
bind(mainHeader, "BackgroundColor3", "header")
mainHeader.Parent = mainWin
local logo = label(mainHeader, "AC TEST", 22, theme.text)
logo.Font = Enum.Font.GothamBlack
logo.Position = UDim2.fromOffset(14, 0)
logo.Size = UDim2.new(1, -60, 1, 0)
bind(logo, "TextColor3", "accent")
local gear = Instance.new("TextButton")
gear.Size = UDim2.fromOffset(30, 48)
gear.Position = UDim2.new(1, -34, 0, 0)
gear.BackgroundTransparency = 1
gear.Text = "⚙"
gear.TextSize = 17
gear.Font = FONT
bind(gear, "TextColor3", "dim")
gear.Parent = mainHeader
-- gear = panic button: turns every module off
gear.Activated:Connect(function()
	for _, c in cheats do
		if not c.action then setCheat(c, false) end
	end
	notify("All modules disabled")
end)
makeDraggable(mainHeader, mainWin)

local catRows = {}
for i, cat in categories do
	local b = Instance.new("TextButton")
	b.Size = UDim2.new(1, 0, 0, 37)
	b.LayoutOrder = 1 + i
	b.BackgroundTransparency = 1
	b.Font = FONT
	b.TextSize = 14
	b.Text = "      " .. cat[1]
	b.TextXAlignment = Enum.TextXAlignment.Left
	b.Parent = mainWin
	local ic = label(b, cat[2], 14, theme.accent)
	ic.Position = UDim2.fromOffset(12, 0)
	ic.Size = UDim2.fromOffset(22, 37)
	local arrow = label(b, ">", 13, theme.dim, Enum.TextXAlignment.Right)
	arrow.Position = UDim2.new(1, -24, 0, 0)
	arrow.Size = UDim2.fromOffset(16, 37)
	catRows[cat[1]] = { btn = b, icon = ic }
	b.Activated:Connect(function()
		local w = columns[cat[1]]
		w.Visible = not w.Visible
	end)
end

local misc = label(mainWin, "MISC", 10, theme.dim)
misc.LayoutOrder = 20
misc.Size = UDim2.new(1, 0, 0, 26)
misc.TextYAlignment = Enum.TextYAlignment.Bottom
Instance.new("UIPadding", misc).PaddingLeft = UDim.new(0, 14)

local profRow = Instance.new("TextButton")
profRow.Size = UDim2.new(1, 0, 0, 40)
profRow.LayoutOrder = 21
profRow.BackgroundTransparency = 1
profRow.Font = FONT
profRow.TextSize = 14
profRow.Text = "Profiles"
profRow.TextXAlignment = Enum.TextXAlignment.Left
profRow.Parent = mainWin
Instance.new("UIPadding", profRow).PaddingLeft = UDim.new(0, 14)
local profArrow = label(profRow, ">", 13, theme.dim, Enum.TextXAlignment.Right)
profArrow.Position = UDim2.new(1, -24, 0, 0)
profArrow.Size = UDim2.fromOffset(16, 40)
pill = Instance.new("TextLabel")
pill.Size = UDim2.fromOffset(78, 22)
pill.Position = UDim2.new(1, -112, 0.5, -11)
pill.Font = FONT
pill.TextSize = 11
pill.Text = "DEFAULT"
pill.BorderSizePixel = 0
bind(pill, "BackgroundColor3", "sub")
bind(pill, "TextColor3", "dim")
pill.Parent = profRow
Instance.new("UICorner", pill).CornerRadius = UDim.new(0, 4)
profRow.Activated:Connect(function() profWin.Visible = not profWin.Visible end)

local footer = Instance.new("Frame")
footer.Size = UDim2.new(1, 0, 0, 32)
footer.LayoutOrder = 22
footer.BorderSizePixel = 0
bind(footer, "BackgroundColor3", "header")
footer.Parent = mainWin
local pinBtn = Instance.new("TextButton")
pinBtn.Size = UDim2.fromOffset(28, 32)
pinBtn.Position = UDim2.new(1, -62, 0, 0)
pinBtn.BackgroundTransparency = 1
pinBtn.Text = "📌"
pinBtn.TextSize = 13
pinBtn.Font = FONT
pinBtn.Parent = footer
local barsBtn = Instance.new("TextButton")
barsBtn.Size = UDim2.fromOffset(28, 32)
barsBtn.Position = UDim2.new(1, -34, 0, 0)
barsBtn.BackgroundTransparency = 1
barsBtn.Text = "▮▮"
barsBtn.TextSize = 11
barsBtn.Font = FONT
bind(barsBtn, "TextColor3", "dim")
barsBtn.Parent = footer

---------------------------------------------------------------- Active modules list (right)
local listWin, listBody = makeWindow("Active Modules", "≡", 1710, 14, 200)
columns.Active = listWin
listWin.BackgroundTransparency = 1
activeBody = listBody
local alayout = listBody:FindFirstChildOfClass("UIListLayout")
alayout.HorizontalAlignment = Enum.HorizontalAlignment.Right
alayout.Padding = UDim.new(0, 2)
pinBtn.Activated:Connect(function() listBody.Visible = not listBody.Visible end)

updateActiveList = function()
	for _, ch in activeBody:GetChildren() do
		if ch:IsA("TextLabel") then ch:Destroy() end
	end
	local names = {}
	for _, c in cheats do
		if on[c.id] and not c.action then table.insert(names, c.id) end
	end
	table.sort(names, function(a, b) return #a > #b end)
	for i, n in names do
		local l = Instance.new("TextLabel")
		l.AutomaticSize = Enum.AutomaticSize.X
		l.Size = UDim2.fromOffset(0, 22)
		l.LayoutOrder = i
		l.Font = FONT
		l.TextSize = 15
		l.Text = n
		l.BackgroundColor3 = theme.dark
		l.BackgroundTransparency = 0.35
		l.TextColor3 = theme.accent
		l.BorderSizePixel = 0
		l.Parent = activeBody
		local pad = Instance.new("UIPadding")
		pad.PaddingLeft = UDim.new(0, 6)
		pad.PaddingRight = UDim.new(0, 6)
		pad.Parent = l
	end
end

---------------------------------------------------------------- Final theme pass / category row colours
local origApply = applyTheme
applyTheme = function()
	origApply()
	for _, r in catRows do
		r.btn.TextColor3 = theme.accent
		r.icon.TextColor3 = theme.accent
	end
	profRow.TextColor3 = theme.accent
	box.PlaceholderColor3 = theme.dim
end
applyTheme()

---------------------------------------------------------------- Input (Right Shift hides the whole GUI; no cheat hotkeys)
UIS.InputBegan:Connect(function(input, typing)
	if typing then return end
	if input.KeyCode == Enum.KeyCode.RightShift then
		root.Visible = not root.Visible
	end
end)

UIS.JumpRequest:Connect(function()
	local _, hum, rt = parts()
	if not hum then return end
	if on.InfiniteJump then
		hum:ChangeState(Enum.HumanoidStateType.Jumping)
	end
	if on.LongJump then
		rt.AssemblyLinearVelocity = rt.CFrame.LookVector * cfg.LongJump.boost + Vector3.new(0, 60, 0)
	end
end)

-- Server-triggered knockback (Velocity cheat ignores it)
if remote then
	remote.OnClientEvent:Connect(function(kind)
		if kind == "knockback" then
			local _, _, rt = parts()
			if rt and not on.Velocity then
				rt.AssemblyLinearVelocity = -rt.CFrame.LookVector * 60 + Vector3.new(0, 25, 0)
			end
		end
	end)
end

-- reapply stateful cheats after respawn
player.CharacterAdded:Connect(function()
	task.wait(0.5)
	for _, c in cheats do
		if c.reapply and on[c.id] then c.toggle(true) end
	end
end)

---------------------------------------------------------------- Per-frame
RunService.Stepped:Connect(function(_, dt)
	local c, hum, rt = parts()
	if not c then return end
	for _, ch in cheats do
		if ch.tick and on[ch.id] then ch.tick(dt, c, hum, rt) end
	end
end)

-- AimAssist: nudges the camera toward the nearest target while right mouse is held
RunService:BindToRenderStep("CheatAimAssist", Enum.RenderPriority.Camera.Value + 1, function()
	if not on.AimAssist or not UIS:IsMouseButtonPressed(Enum.UserInputType.MouseButton2) then return end
	local t = nearestTarget(cfg.AimAssist.range)
	if not t then return end
	local cam = workspace.CurrentCamera
	cam.CFrame = cam.CFrame:Lerp(CFrame.lookAt(cam.CFrame.Position, t.Position), cfg.AimAssist.strength)
end)
