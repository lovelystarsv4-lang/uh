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
local combatRemote = ReplicatedStorage:WaitForChild("CombatRemote", 10) -- the game's weapon-agnostic melee hit remote (CombatServer)

local on, timers, cfg = {}, {}, {}
local DEFAULT_WALK, DEFAULT_JUMP = 16, 50
local SPRINT_SPEED = 24 -- the WalkSpeed your game gives while Shift is held; change it to match your real sprint speed
local FASTBREAK_BLACKLIST = { Bedrock = true, Obsidian = true } -- block names FastBreak skips when "Use blacklist" is on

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
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling -- a window's ZIndex only orders it against other windows, never above its own text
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

-- layout bookkeeping: every window registers itself so it can be kept on screen
local rootW, rootH = 1920, 1080
local windows, heightUpdaters = {}, {}
local dock -- the Active Modules list: stays glued to the right edge until you drag it
local zTop = 1
local want = {} -- where each window WANTS to be (its clamped on-screen position is derived from this, so a tiny/late viewport never loses it)

local function clampWindow(win)
	local s = uiScale.Scale
	local w, h = win.AbsoluteSize.X / s, win.AbsoluteSize.Y / s
	local wanted = want[win] or Vector2.new(win.Position.X.Offset, win.Position.Y.Offset)
	local x = math.clamp(wanted.X, 0, math.max(rootW - w, 0))
	local y = math.clamp(wanted.Y, 0, math.max(rootH - math.min(h, rootH), 0))
	if x ~= win.Position.X.Offset or y ~= win.Position.Y.Offset then
		win.Position = UDim2.fromOffset(x, y)
	end
end

local function bringToFront(win)
	zTop += 1
	win.ZIndex = zTop
end

-- the root always fills the real screen (in UIScale units), so nothing can sit below the bottom edge
local function fitScale()
	local vp = workspace.CurrentCamera.ViewportSize
	if vp.X < 200 or vp.Y < 200 then return end -- viewport not ready yet
	uiScale.Scale = math.clamp(vp.X / 1920, 0.6, 1)
	rootW, rootH = vp.X / uiScale.Scale, vp.Y / uiScale.Scale
	root.Size = UDim2.fromOffset(rootW, rootH)
	for _, f in heightUpdaters do f() end
	for _, w in windows do
		if w == dock and not w:GetAttribute("moved") then
			w.Position = UDim2.fromOffset(math.max(rootW - w.Size.X.Offset - 10, 0), 14)
		else
			clampWindow(w)
		end
	end
end
fitScale()
workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(fitScale)

-- small on-screen progress bar (used by LongJump); returns the frame, its fill is bar.Fill
local function newBar(yOffset)
	local bar = Instance.new("Frame")
	bar.Size = UDim2.fromOffset(300, 8)
	bar.Position = UDim2.new(0.5, -150, 1, yOffset)
	bar.BackgroundColor3 = Color3.fromRGB(30, 30, 30)
	bar.BorderSizePixel = 0
	Instance.new("UICorner", bar).CornerRadius = UDim.new(1, 0)
	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.Size = UDim2.fromScale(0, 1)
	fill.BackgroundColor3 = theme.accent
	fill.BorderSizePixel = 0
	Instance.new("UICorner", fill).CornerRadius = UDim.new(1, 0)
	fill.Parent = bar
	bar.Parent = gui
	return bar
end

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
			startPos = want[target] or Vector2.new(target.Position.X.Offset, target.Position.Y.Offset)
			target:SetAttribute("moved", true)
			bringToFront(target)
		end
	end)
	UIS.InputChanged:Connect(function(i)
		if dragging and i.UserInputType == Enum.UserInputType.MouseMovement then
			local d = (UIS:GetMouseLocation() - startMouse) / uiScale.Scale
			want[target] = Vector2.new(startPos.X + d.X, startPos.Y + d.Y)
			clampWindow(target) -- a window can never be dragged off the screen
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
local function makeWindow(title, icon, x, y, width, flat)
	local win = Instance.new("Frame")
	win.Name = title
	win.Size = UDim2.fromOffset(width or 205, 0)
	win.AutomaticSize = Enum.AutomaticSize.Y
	win.Position = UDim2.fromOffset(x, y)
	win.ClipsDescendants = true
	bind(win, "BackgroundColor3", "bg")
	win.Parent = root
	Instance.new("UICorner", win).CornerRadius = UDim.new(0, 6)
	if not flat then
		local st = Instance.new("UIStroke")
		st.Thickness = 1
		st.Transparency = 0.35
		bind(st, "Color", "sub")
		st.Parent = win
	end
	table.insert(windows, win)
	want[win] = Vector2.new(x, y)
	win:GetPropertyChangedSignal("AbsoluteSize"):Connect(function() clampWindow(win) end)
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

	-- the body scrolls: the window is never taller than the screen, the mouse wheel scrolls it
	local scroller = Instance.new("ScrollingFrame")
	scroller.Size = UDim2.new(1, 0, 0, 0)
	scroller.BackgroundTransparency = 1
	scroller.BorderSizePixel = 0
	scroller.LayoutOrder = 2
	scroller.ScrollBarThickness = 3
	scroller.ScrollBarImageTransparency = 1
	scroller.ScrollingDirection = Enum.ScrollingDirection.Y
	scroller.CanvasSize = UDim2.new()
	scroller.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scroller.ElasticBehavior = Enum.ElasticBehavior.Never
	bind(scroller, "ScrollBarImageColor3", "dim")
	scroller.Parent = win

	local body = Instance.new("Frame")
	body.Size = UDim2.new(1, 0, 0, 0)
	body.AutomaticSize = Enum.AutomaticSize.Y
	body.BackgroundTransparency = 1
	body.Parent = scroller
	local bl = Instance.new("UIListLayout")
	bl.SortOrder = Enum.SortOrder.LayoutOrder
	bl.Parent = body

	local function updateHeight()
		local content = body.Visible and body.AbsoluteSize.Y / uiScale.Scale or 0
		local maxH = math.max(rootH - 37 - 28, 100)
		scroller.Size = UDim2.new(1, 0, 0, math.min(content, maxH))
		scroller.ScrollBarImageTransparency = content > maxH + 1 and 0.35 or 1
	end
	body:GetPropertyChangedSignal("AbsoluteSize"):Connect(updateHeight)
	body:GetPropertyChangedSignal("Visible"):Connect(updateHeight)
	table.insert(heightUpdaters, updateHeight)
	updateHeight()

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

-- KillAura state (kept here so the module definition below can reach it)
local ka = { wait = 0, lastHit = 0, contUntil = 0, idle = {}, c0 = {}, hl = nil, emitter = nil }

local function fmtNum(v)
	return tostring(tonumber(string.format("%.3f", v)))
end

local function kaClear()
	if ka.hl then ka.hl:Destroy() ka.hl = nil end
	if ka.emitter then ka.emitter:Destroy() ka.emitter = nil end
end

-- Custom Animation: a quick procedural arm swing on the shoulder joint (R15 or R6)
local function kaSwingAnim(c)
	local joint = c:FindFirstChild("RightShoulder", true) or c:FindFirstChild("Right Shoulder", true)
	if not joint or not joint:IsA("Motor6D") then return end
	local orig = ka.c0[joint] or joint.C0
	ka.c0[joint] = orig
	local t1 = TweenService:Create(joint, TweenInfo.new(0.05), { C0 = orig * CFrame.Angles(math.rad(-80), 0, 0) })
	t1:Play()
	t1.Completed:Once(function()
		TweenService:Create(joint, TweenInfo.new(0.06), { C0 = orig }):Play()
	end)
end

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
	-- Swing range = when it starts swinging. Attack range = how far a hit is claimed to the server (the server measures the real distance).
	{ id = "KillAura", cat = "Blatant", updated = true,
		settings = {
			{ type = "cycle", key = "target", name = "Target", options = { "Players, NPCs", "Players", "NPCs" }, default = "Players, NPCs", sub = "Ignore none" },
			{ key = "swingRange", name = "Swing range", min = 6, max = 40, step = 1, default = 40, suffix = " studs" },
			{ key = "attackRange", name = "Attack range", min = 3, max = 40, step = 1, default = 19, suffix = " studs" },
			-- "legit" = the CombatServer defaults (Reach 14)
			{ type = "button", key = "sync", name = "Sync to legit ranges", onClick = function()
				local k = cfg.KillAura
				k.swingRange, k.attackRange = 14, 14
				k.swingMin, k.swingMax = 0.3, 0.3 -- one swing every 0.30s, like the PvP footage
				k.airMin, k.airMax = 100, 100
			end },
			{ key = "maxAngle", name = "Max angle", min = 1, max = 360, step = 1, default = 360 },
			{ type = "range", key = "airMin", key2 = "airMax", name = "Air hit chance", min = 0, max = 100, step = 1, default = 100, default2 = 100 },
			{ type = "range", key = "swingMin", key2 = "swingMax", name = "Swing time", min = 0.05, max = 0.5, step = 0.01, default = 0.11, default2 = 0.11 },
			{ key = "attackSpeed", name = "Attack speed", min = 0, max = 1, step = 0.01, default = 0, suffix = " seconds" },
			{ type = "dropdown", key = "targetMode", name = "Target Mode", options = { "Damage", "Health", "Distance", "Angle" }, default = "Damage" },
			{ type = "toggle", key = "fastHits", name = "Fast Hits", default = false },
			{ type = "range", key = "contMin", key2 = "contMax", name = "Continue swing", min = 0, max = 2, step = 0.05, default = 0, default2 = 0 },
			{ type = "toggle", key = "reqMouse", name = "Require mouse down", default = false },
			{ type = "toggle", key = "afk", name = "AFK check", default = false },
			{ type = "toggle", key = "attackable", name = "Attackable check", default = false },
			{ type = "toggle", key = "noSwing", name = "No Swing", default = false },
			{ type = "toggle", key = "guiCheck", name = "GUI check", default = false },
			{ type = "toggle", key = "showTarget", name = "Show target", default = false },
			{ type = "toggle", key = "particles", name = "Target particles", default = false },
			{ type = "toggle", key = "faceTarget", name = "Face target", default = false },
			{ type = "toggle", key = "customAnim", name = "Custom Animation", default = false },
			{ type = "toggle", key = "limitItems", name = "Limit to items", default = false },
			{ type = "toggle", key = "swingOnly", name = "Swing only", default = false },
		},
		toggle = function(s)
			ka.wait, ka.contUntil = 0, 0
			if not s then kaClear() end
		end,
		tick = function(dt, c, hum, rt)
			local a = cfg.KillAura
			local now = os.clock()

			-- candidate models (players and/or dummies)
			local list = {}
			if a.target ~= "NPCs" then
				for _, p in Players:GetPlayers() do
					if p ~= player and p.Character then table.insert(list, p.Character) end
				end
			end
			if a.target ~= "Players" then
				for _, m in CollectionService:GetTagged("TestDummy") do table.insert(list, m) end
			end

			-- remember when each target last moved (for AFK check)
			for _, m in list do
				local r = m:FindFirstChild("HumanoidRootPart")
				if r and (r.AssemblyLinearVelocity.Magnitude > 0.5 or not ka.idle[m]) then ka.idle[m] = now end
			end

			-- things that stop the aura entirely
			local blocked = false
			if a.reqMouse and not UIS:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) then blocked = true end
			if a.limitItems and not c:FindFirstChildOfClass("Tool") then blocked = true end
			if a.guiCheck and (UIS:GetFocusedTextBox() or game:GetService("GuiService").MenuIsOpen) then blocked = true end

			-- pick targets inside swing range / angle, sorted by Target Mode
			local look = rt.CFrame.LookVector
			local inRange = {}
			if not blocked then
				for _, m in list do
					local r = m:FindFirstChild("HumanoidRootPart")
					local h = m:FindFirstChildOfClass("Humanoid")
					if r and (not h or h.Health > 0) then
						local dir = r.Position - rt.Position
						local d = dir.Magnitude
						local ok = d <= a.swingRange and d > 0.01
						local angle = 0
						if ok then
							angle = math.deg(math.acos(math.clamp(look:Dot(dir.Unit), -1, 1)))
							-- Max angle is the full field: 360 = all around you, 180 = half circle in front
							if angle > a.maxAngle / 2 then ok = false end
						end
						if ok and a.attackable and (m:FindFirstChildOfClass("ForceField") or m:GetAttribute("Protected")) then ok = false end
						if ok and a.afk and now - (ka.idle[m] or now) > 5 then ok = false end
						if ok then
							local score = d
							if a.targetMode == "Damage" then
								-- most damaged first (lowest health fraction), distance breaks ties
								score = (h and h.Health / math.max(h.MaxHealth, 1) or 1) * 1000 + d
							elseif a.targetMode == "Health" then
								score = h and h.Health or 100
							elseif a.targetMode == "Angle" then
								score = angle
							end
							table.insert(inRange, { m = m, r = r, d = d, score = score })
						end
					end
				end
				table.sort(inRange, function(x, y) return x.score < y.score end)
			end
			local best = inRange[1]

			-- Continue swing: keep swinging (no hits) for a random time after the target leaves range
			if best then
				ka.contUntil = now + a.contMin + (a.contMax - a.contMin) * math.random()
			end
			local continuing = not best and not blocked and now < ka.contUntil

			-- visuals
			if a.showTarget and best then
				if not ka.hl then
					local hl = Instance.new("Highlight")
					hl.FillTransparency = 0.6
					hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
					ka.hl = hl
				end
				ka.hl.FillColor = theme.accent
				ka.hl.OutlineColor = theme.accent
				ka.hl.Parent = best.m
			elseif ka.hl then
				ka.hl.Parent = nil
			end
			if a.particles and best then
				if not ka.emitter then
					local pe = Instance.new("ParticleEmitter")
					pe.Rate = 25
					pe.Lifetime = NumberRange.new(0.5, 0.9)
					pe.Speed = NumberRange.new(3, 6)
					pe.SpreadAngle = Vector2.new(180, 180)
					pe.LightEmission = 1
					pe.Size = NumberSequence.new(0.5, 0)
					pe.Color = ColorSequence.new(theme.accent)
					ka.emitter = pe
				end
				ka.emitter.Parent = best.r
			elseif ka.emitter then
				ka.emitter.Parent = nil
			end

			-- Face target: the character actually turns toward the target
			if a.faceTarget and best then
				rt.CFrame = CFrame.lookAt(rt.Position, Vector3.new(best.r.Position.X, rt.Position.Y, best.r.Position.Z))
			end

			-- swing cadence (Swing time = random value inside min..max)
			ka.wait -= dt
			if ka.wait > 0 or not (best or continuing) then return end
			ka.wait = a.swingMin + (a.swingMax - a.swingMin) * math.random()

			-- Air hit chance: while airborne, some swings are skipped
			if hum.FloorMaterial == Enum.Material.Air then
				local chance = a.airMin + (a.airMax - a.airMin) * math.random()
				if math.random() * 100 > chance then return end
			end

			-- the swing itself
			if not a.noSwing then
				fire("click", now)
				if a.customAnim then kaSwingAnim(c) end
			end
			if a.swingOnly or not best then return end

			-- the hit: first target in Attack range (the server still measures the real distance)
			local victim
			for _, t in inRange do
				if t.d <= a.attackRange then victim = t break end
			end
			if not victim then return end
			local function sendHit()
				fire("hit", victim.r, victim.d) -- test traffic for the anticheat log
				if combatRemote then combatRemote:FireServer(victim.m) end -- the game's real hit request, the server checks the reach
			end
			if a.fastHits then
				-- Fast Hits: ignores Attack speed and sends 3 hits in the same frame
				for _ = 1, 3 do sendHit() end
				ka.lastHit = now
			elseif now - ka.lastHit >= a.attackSpeed then
				sendHit()
				ka.lastHit = now
			end
		end },
	{ id = "ProjectileAura", cat = "Combat",
		settings = { { key = "range", name = "Range", min = 20, max = 250, step = 1, default = 120 } },
		tick = function(dt, c, hum, rt)
			if not every("ProjectileAura", 0.5, dt) then return end
			local t = nearestTarget(cfg.ProjectileAura.range)
			if t then fire("projectile", rt.Position, t.Position, t) end
		end },
	-- Sprint does exactly one thing: behave as if Shift is permanently held (no speed slider, nothing else touched)
	{ id = "Sprint", cat = "Combat",
		toggle = function(s)
			local _, hum = parts()
			if hum and not on.Speed then hum.WalkSpeed = s and SPRINT_SPEED or DEFAULT_WALK end
		end,
		tick = function(dt, c, hum)
			if not on.Speed then hum.WalkSpeed = SPRINT_SPEED end
		end },
	-- Velocity scales the knockback the server sends (see the OnClientEvent handler near the bottom of this script)
	{ id = "Velocity", cat = "Combat",
		settings = {
			{ key = "horizontal", name = "Horizontal", min = 0, max = 100, step = 1, default = 0, suffix = " %" },
			{ key = "vertical", name = "Vertical", min = 0, max = 100, step = 1, default = 0, suffix = " %" },
			{ type = "range", key = "chanceMin", key2 = "chanceMax", name = "Chance", min = 0, max = 100, step = 1, default = 100, default2 = 100 },
			{ type = "toggle", key = "onlyTargeting", name = "Only when targeting", default = false },
			{ type = "cycle", key = "target", name = "Target", options = { "Players", "NPCs", "Players, NPCs" }, default = "Players", sub = "Ignore none" },
			{ type = "toggle", key = "afk", name = "AFK check", default = false },
		},
	},

	-- Blatant
	{ id = "Fly", cat = "Blatant",
		settings = {
			{ key = "speed", name = "Speed", min = 5, max = 24, step = 1, default = 23, suffix = " studs" },
			{ key = "vspeed", name = "Vertical Speed", min = 0, max = 200, step = 1, default = 50, suffix = " studs" },
			{ type = "toggle", key = "wallCheck", name = "Wall Check", default = true },
			{ type = "toggle", key = "balloons", name = "Pop Balloons", default = true },
			{ type = "toggle", key = "tpDown", name = "TP Down", default = true },
			{ type = "toggle", key = "progress", name = "Show Progressbar", default = true },
		},
		toggle = function(s)
			local _, _, rt = parts()
			if s then
				timers.flyStart = os.clock()
				if cfg.Fly.balloons then fire("balloon", "pop") end
			else
				if timers.flyBar then timers.flyBar:Destroy() timers.flyBar = nil end
				if rt then
					rt.AssemblyLinearVelocity = Vector3.zero
					-- TP Down: land instantly on whatever is below instead of falling
					if cfg.Fly.tpDown then
						local rp = RaycastParams.new()
						rp.FilterDescendantsInstances = { rt.Parent }
						local res = workspace:Raycast(rt.Position, Vector3.new(0, -1000, 0), rp)
						if res then
							rt.CFrame = CFrame.new(res.Position + Vector3.new(0, 3, 0)) * rt.CFrame.Rotation
							fire("tpdown", rt.Position.Y)
						end
					end
				end
			end
		end,
		tick = function(dt, c, hum, rt)
			local a = cfg.Fly
			local move = hum.MoveDirection * a.speed
			if a.wallCheck and hum.MoveDirection.Magnitude > 0 then
				local rp = RaycastParams.new()
				rp.FilterDescendantsInstances = { c }
				if workspace:Raycast(rt.Position, hum.MoveDirection * 3, rp) then move = Vector3.zero end
			end
			local vy = 1.9 -- cancels gravity so you hover
			if UIS:IsKeyDown(Enum.KeyCode.Space) then vy = a.vspeed
			elseif UIS:IsKeyDown(Enum.KeyCode.LeftShift) then vy = -a.vspeed end
			rt.AssemblyLinearVelocity = Vector3.new(move.X, vy, move.Z)

			-- progress bar: purely visual, fills over 10s of flight time
			if a.progress then
				if not timers.flyBar then
					local bar = Instance.new("Frame")
					bar.Size = UDim2.fromOffset(300, 8)
					bar.Position = UDim2.new(0.5, -150, 1, -110)
					bar.BackgroundColor3 = Color3.fromRGB(30, 30, 30)
					bar.BorderSizePixel = 0
					Instance.new("UICorner", bar).CornerRadius = UDim.new(1, 0)
					local fill = Instance.new("Frame")
					fill.Name = "Fill"
					fill.BackgroundColor3 = theme.accent
					fill.BorderSizePixel = 0
					Instance.new("UICorner", fill).CornerRadius = UDim.new(1, 0)
					fill.Parent = bar
					bar.Parent = gui
					timers.flyBar = bar
				end
				timers.flyBar.Fill.Size = UDim2.fromScale(math.clamp((os.clock() - (timers.flyStart or os.clock())) / 10, 0, 1), 1)
			elseif timers.flyBar then
				timers.flyBar:Destroy()
				timers.flyBar = nil
			end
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
		settings = {
			{ type = "dropdown", key = "mode", name = "Mode", options = { "Impulse", "Velocity", "JumpPower" }, default = "Impulse" },
			{ key = "velocity", name = "Velocity", min = 10, max = 150, step = 1, default = 50, suffix = " studs" },
			{ type = "toggle", key = "autoDisable", name = "Auto disable", default = true },
		},
		toggle = function(s)
			local _, hum = parts()
			if not hum then return end
			if s and cfg.HighJump.mode == "JumpPower" then
				if not jumpOrig then
					jumpOrig = { use = hum.UseJumpPower, power = hum.JumpPower, height = hum.JumpHeight }
				end
				hum.UseJumpPower = true
				hum.JumpPower = cfg.HighJump.velocity
			elseif jumpOrig then
				hum.UseJumpPower = jumpOrig.use
				hum.JumpPower = jumpOrig.power
				hum.JumpHeight = jumpOrig.height
				jumpOrig = nil
			else
				hum.JumpPower = DEFAULT_JUMP
			end
		end,
		-- Auto disable: once a boosted jump has been taken and you land again, switch the module off
		tick = function(dt, c, hum)
			if timers.hjArmed then
				if hum.FloorMaterial == Enum.Material.Air then
					timers.hjAir = true
				elseif timers.hjAir then
					timers.hjArmed, timers.hjAir = false, false
					for _, ch in cheats do
						if ch.id == "HighJump" then setCheat(ch, false) end
					end
				end
			end
		end },
	{ id = "InfiniteJump", cat = "Blatant",
		settings = {
			{ type = "dropdown", key = "mode", name = "Mode", options = { "Jump", "Velocity", "Impulse" }, default = "Jump" },
			{ type = "toggle", key = "tpDown", name = "TP down", default = false },
		},
		-- TP down: switching the module off while high in the air drops you onto the ground below
		toggle = function(s)
			if s then return end
			local _, _, rt = parts()
			if rt and cfg.InfiniteJump.tpDown then
				local rp = RaycastParams.new()
				rp.FilterDescendantsInstances = { rt.Parent }
				local res = workspace:Raycast(rt.Position, Vector3.new(0, -1000, 0), rp)
				if res and rt.Position.Y - res.Position.Y > 6 then
					rt.AssemblyLinearVelocity = Vector3.zero
					rt.CFrame = CFrame.new(res.Position + Vector3.new(0, 3, 0)) * rt.CFrame.Rotation
					fire("tpdown", rt.Position.Y)
				end
			end
		end },
	{ id = "LongJump", cat = "Blatant",
		settings = {
			{ key = "speed", name = "Speed", min = 5, max = 38, step = 1, default = 37, suffix = " studs" },
			{ type = "toggle", key = "cameraDir", name = "Camera Direction", default = false },
			{ type = "toggle", key = "progress", name = "Show Progressbar", default = true },
		},
		toggle = function(s)
			if not s and timers.ljBar then timers.ljBar:Destroy() timers.ljBar = nil end
		end,
		-- the progress bar fills over 1.5s after each long jump (visual only)
		tick = function(dt)
			local t = timers.ljStart and (os.clock() - timers.ljStart)
			if cfg.LongJump.progress and t and t < 1.5 then
				if not timers.ljBar then timers.ljBar = newBar(-130) end
				timers.ljBar.Fill.Size = UDim2.fromScale(t / 1.5, 1)
			elseif timers.ljBar then
				timers.ljBar:Destroy()
				timers.ljBar = nil
			end
		end },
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
			if hum and not s then hum.WalkSpeed = on.Sprint and SPRINT_SPEED or DEFAULT_WALK end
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
	for _, s in c.settings or {} do
		cfg[c.id][s.key] = s.default
		if s.type == "range" then cfg[c.id][s.key2] = s.default2 end
	end
end

---------------------------------------------------------------- Extra modules (matched to the reference screenshot)
local mouse = player:GetMouse()
local S = { esp = {}, orig = {}, hbOrig = {}, lastPos = {}, flagged = {}, yaw = 0, pitch = 0 }

-- colour pickers store a hue 0..1; a negative value means plain white (AntiFall's default)
local function hueColor(h)
	if h < 0 then return Color3.new(1, 1, 1) end
	return Color3.fromHSV(h, 1, 1)
end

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
	local e = cfg.HitBoxes.expand
	local mode = cfg.HitBoxes.mode
	for _, m in otherCharacters() do
		local r = m:FindFirstChild("HumanoidRootPart")
		if r then
			if not S.hbOrig[r] then S.hbOrig[r] = { size = r.Size, t = r.Transparency } end
			-- Sword: widen only (keeps the original height). Projectile: grow on every axis
			r.Size = mode == "Sword" and Vector3.new(e, S.hbOrig[r].size.Y, e) or Vector3.new(e, e, e)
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
		settings = {
			{ type = "toggle", key = "swingSword", name = "Swing Sword", default = true },
			{ type = "range", key = "cpsMin", key2 = "cpsMax", name = "Swing CPS", min = 1, max = 20, step = 1, default = 20, default2 = 20 },
			{ type = "toggle", key = "shopClicker", name = "Shop Clicker", default = false },
			{ type = "toggle", key = "placeBlocks", name = "Place Blocks", default = false },
		},
		toggle = function(s) S.acWait = 0 end,
		tick = function(dt, c, hum, rt)
			local a = cfg.AutoClicker
			S.acWait = (S.acWait or 0) - dt
			local fired = 0
			while S.acWait <= 0 and fired < 3 do
				-- each click picks a CPS inside the min..max range, like the reference slider
				local cps = a.cpsMin + (a.cpsMax - a.cpsMin) * math.random()
				S.acWait += 1 / math.max(cps, 1)
				fired += 1
				if a.swingSword then fire("click", os.clock()) end
				if a.shopClicker then fire("buy", "wool", 1) end
				if a.placeBlocks then fire("place", rt.Position + rt.CFrame.LookVector * 4 - Vector3.new(0, 3, 0)) end
			end
			if S.acWait < -0.1 then S.acWait = 0 end
		end },
	{ id = "HitregAdjuster", cat = "Combat", updated = true,
		settings = { { key = "hits", name = "Hitreg", min = 1, max = 36, step = 1, default = 36, suffix = " hits/10s" } },
		toggle = function(s) S.hrWait = 0 end,
		tick = function(dt)
			-- N hits per 10 seconds => one hit every 10/N seconds while a target is in range
			S.hrWait = (S.hrWait or 0) - dt
			if S.hrWait > 0 then return end
			local t, d = nearestTarget(18)
			if t then
				S.hrWait = 10 / cfg.HitregAdjuster.hits
				fire("hit", t, d)
			else
				S.hrWait = 0
			end
		end },
	{ id = "Reach", cat = "Combat",
		settings = {
			{ type = "toggle", key = "sword", name = "Sword Reach", default = true },
			{ key = "attack", name = "Attack Range", min = 3, max = 18, step = 1, default = 18, suffix = " studs" },
			{ type = "range", key = "airMin", key2 = "airMax", name = "Air reach hit chance", min = 0, max = 100, step = 1, default = 100, default2 = 100 },
			{ type = "toggle", key = "brk", name = "Break Reach", default = true },
			{ key = "breakRange", name = "Break Range", min = 6, max = 30, step = 1, default = 18, suffix = " studs" },
			{ type = "toggle", key = "place", name = "Placement Reach", default = true },
			{ key = "placeRange", name = "Place Range", min = 12, max = 60, step = 1, default = 24, suffix = " studs" },
			-- "legit" = the limits the test server enforces (sword reach 14, BREAK_REACH 12, place 12)
			{ type = "button", key = "sync", name = "Sync to legit range", onClick = function()
				local r = cfg.Reach
				r.attack, r.breakRange, r.placeRange = 14, 12, 12
				r.airMin, r.airMax = 100, 100
			end },
		},
		tick = function(dt, c, hum, rt)
			local r = cfg.Reach
			local lmb = UIS:IsMouseButtonPressed(Enum.UserInputType.MouseButton1)
			local rmb = UIS:IsMouseButtonPressed(Enum.UserInputType.MouseButton2)
			if r.sword and lmb and every("ReachSword", 0.25, dt) then
				local t, d = nearestTarget(r.attack)
				if t then
					local airborne = hum.FloorMaterial == Enum.Material.Air
					local chance = r.airMin + (r.airMax - r.airMin) * math.random()
					if not airborne or math.random() * 100 <= chance then fire("hit", t, d) end
				end
			end
			if r.brk and lmb and every("ReachBreak", 0.15, dt) then
				local b = mouse.Target
				if b and (CollectionService:HasTag(b, "TestBlock") or CollectionService:HasTag(b, "TestBed")) then
					local d = (b.Position - rt.Position).Magnitude
					if d <= r.breakRange then fire("break", b, d) end
				end
			end
			if r.place and rmb and every("ReachPlace", 0.2, dt) then
				local p = mouse.Hit.Position
				local d = (p - rt.Position).Magnitude
				if d <= r.placeRange then fire("place", p, d) end
			end
		end },
	{ id = "SilentAim", cat = "Combat",
		settings = {
			{ type = "cycle", key = "target", name = "Target", options = { "Players", "Dummies", "All" }, default = "Players", sub = "Ignore behind walls" },
			{ type = "dropdown", key = "mode", name = "Target Mode", options = { "Distance", "Angle" }, default = "Distance" },
			{ type = "dropdown", key = "part", name = "Target Part", options = { "Root", "Head", "Feet" }, default = "Root" },
			{ key = "fov", name = "FOV", min = 50, max = 1000, step = 10, default = 1000, suffix = " px" },
			{ type = "toggle", key = "showFov", name = "Show FOV", default = false },
			{ key = "range", name = "Range", min = 10, max = 1000, step = 10, default = 1000, suffix = " studs" },
			{ type = "range", key = "hitMin", key2 = "hitMax", name = "Hit Chance", min = 0, max = 100, step = 1, default = 100, default2 = 100 },
			{ type = "range", key = "headMin", key2 = "headMax", name = "Headshot Chance", min = 0, max = 100, step = 1, default = 0, default2 = 0 },
			{ key = "hPred", name = "Horizontal prediction", min = 0, max = 2, step = 0.05, default = 1 },
			{ key = "vPred", name = "Vertical prediction", min = 0, max = 2, step = 0.05, default = 1 },
			{ type = "toggle", key = "kitItems", name = "Use Kit Items", default = true },
			{ type = "toggle", key = "otherProj", name = "Other Projectiles", default = true },
			{ type = "toggle", key = "pots", name = "Shoot pots", default = true },
			{ type = "list", key = "blacklist", name = "Blacklist", options = { "telepearl", "fireball", "arrow" }, default = { telepearl = true } },
			{ type = "toggle", key = "milo", name = "Milo check", default = true },
		},
		toggle = function(s)
			if not s and S.fovGui then
				S.fovGui:Destroy()
				S.fovGui = nil
			end
		end,
		tick = function(dt, c, hum, rt)
			local a = cfg.SilentAim
			local cam = workspace.CurrentCamera
			local center = cam.ViewportSize / 2

			-- FOV circle (visual only)
			if a.showFov then
				if not S.fovGui then
					local f = Instance.new("Frame")
					f.AnchorPoint = Vector2.new(0.5, 0.5)
					f.BackgroundTransparency = 1
					f.ZIndex = 5
					Instance.new("UICorner", f).CornerRadius = UDim.new(1, 0)
					local st = Instance.new("UIStroke")
					st.Thickness = 1.5
					st.Color = theme.accent
					st.Parent = f
					f.Parent = gui
					S.fovGui = f
				end
				S.fovGui.Size = UDim2.fromOffset(a.fov * 2, a.fov * 2)
				S.fovGui.Position = UDim2.fromOffset(center.X, center.Y)
				S.fovGui.Visible = true
			elseif S.fovGui then
				S.fovGui.Visible = false
			end

			if not every("SilentAim", 0.5, dt) then return end

			-- which projectile would be fired (kit items / other projectiles / pots, minus the blacklist)
			local pool = { "arrow" }
			if a.otherProj then table.insert(pool, "fireball") table.insert(pool, "telepearl") end
			if a.pots then table.insert(pool, "splash_potion") end
			if a.kitItems then table.insert(pool, "kit_item") end
			local items = {}
			for _, it in pool do
				if not a.blacklist[it] then table.insert(items, it) end
			end
			if #items == 0 then return end

			-- candidate targets
			local list = {}
			if a.target ~= "Dummies" then
				for _, p in Players:GetPlayers() do
					if p ~= player and p.Character then table.insert(list, p.Character) end
				end
			end
			if a.target ~= "Players" then
				for _, m in CollectionService:GetTagged("TestDummy") do table.insert(list, m) end
			end
			local rp = RaycastParams.new()
			rp.FilterType = Enum.RaycastFilterType.Exclude
			local best, bestScore
			for _, m in list do
				local r = m:FindFirstChild("HumanoidRootPart")
				if r and not (a.milo and m:GetAttribute("Disguised")) then
					local d = (r.Position - rt.Position).Magnitude
					local inFov = true
					if a.fov < 1000 then
						local v, vis = cam:WorldToViewportPoint(r.Position)
						inFov = vis and (Vector2.new(v.X, v.Y) - center).Magnitude <= a.fov
					end
					if d <= a.range and inFov then
						rp.FilterDescendantsInstances = { c, m }
						if not workspace:Raycast(rt.Position, r.Position - rt.Position, rp) then -- ignore behind walls
							local score = d
							if a.mode == "Angle" then
								score = math.deg(math.acos(math.clamp(cam.CFrame.LookVector:Dot((r.Position - cam.CFrame.Position).Unit), -1, 1)))
							end
							if not bestScore or score < bestScore then best, bestScore = m, score end
						end
					end
				end
			end
			if not best then return end

			-- hit chance / headshot chance are rolled inside their min..max ranges
			local hitChance = a.hitMin + (a.hitMax - a.hitMin) * math.random()
			if math.random() * 100 > hitChance then return end
			local headChance = a.headMin + (a.headMax - a.headMin) * math.random()
			local part = a.part
			if math.random() * 100 <= headChance then part = "Head" end

			local root = best:FindFirstChild("HumanoidRootPart")
			local aimPos = root.Position
			if part == "Head" then
				local h = best:FindFirstChild("Head")
				if h then aimPos = h.Position end
			elseif part == "Feet" then
				aimPos = root.Position - Vector3.new(0, 2.5, 0)
			end
			local vel = root.AssemblyLinearVelocity
			aimPos += Vector3.new(vel.X * a.hPred, vel.Y * a.vPred, vel.Z * a.hPred) * 0.12

			fire("silentaim", rt.Position, aimPos, root, items[math.random(#items)])
		end },
	{ id = "SilentAura", cat = "Combat",
		settings = {
			{ type = "cycle", key = "target", name = "Target", options = { "Players, NPCs", "Players", "NPCs" }, default = "Players, NPCs", sub = "Ignore none" },
			{ key = "aimSpeed", name = "Aim speed", min = 1, max = 12, step = 1, default = 6 },
			{ key = "extra", name = "Extra swing distance", min = 0, max = 6, step = 1, default = 3, suffix = " studs" },
			{ key = "maxAngle", name = "Max angle", min = 1, max = 360, step = 1, default = 180 },
			{ type = "range", key = "airMin", key2 = "airMax", name = "Air hit chance", min = 0, max = 100, step = 1, default = 100, default2 = 100 },
			{ type = "dropdown", key = "mode", name = "Target mode", options = { "Health", "Distance", "Angle" }, default = "Health" },
			{ type = "toggle", key = "perfect", name = "Perfect Swing", default = true },
			{ type = "toggle", key = "reqMouse", name = "Require mouse down", default = false },
			{ type = "toggle", key = "dynamic", name = "Dynamic hits", default = true },
			{ type = "toggle", key = "swingOnly", name = "Swing only", default = false },
			{ type = "toggle", key = "silent", name = "Silent Aim", default = true },
			{ type = "toggle", key = "showDir", name = "Show aim direction", default = false },
			{ type = "toggle", key = "showTarget", name = "Show target", default = true },
			{ type = "color", key = "targetHue", name = "Target color", default = 0 },
			{ type = "color", key = "attackHue", name = "Attack color", default = 0.44 },
			{ type = "toggle", key = "limitItems", name = "Limit to items", default = false },
		},
		toggle = function(s)
			if not s then
				if S.auraHL then S.auraHL:Destroy() S.auraHL = nil end
				if S.auraDot then S.auraDot:Destroy() S.auraDot = nil end
			end
			S.auraWait = 0
		end,
		tick = function(dt, c, hum, rt)
			local a = cfg.SilentAura
			local cam = workspace.CurrentCamera
			local SWING_BASE = 8 -- normal swing range; Extra swing distance is added on top
			local reach = SWING_BASE + a.extra

			-- candidates
			local list = {}
			if a.target ~= "NPCs" then
				for _, p in Players:GetPlayers() do
					if p ~= player and p.Character then table.insert(list, p.Character) end
				end
			end
			if a.target ~= "Players" then
				for _, m in CollectionService:GetTagged("TestDummy") do table.insert(list, m) end
			end
			-- angle is measured from where you face: camera when silent, character otherwise
			local look = a.silent and cam.CFrame.LookVector or rt.CFrame.LookVector
			local inRange = {}
			for _, m in list do
				local r = m:FindFirstChild("HumanoidRootPart")
				local h = m:FindFirstChildOfClass("Humanoid")
				if r and (not h or h.Health > 0) then
					local dir = r.Position - rt.Position
					local d = dir.Magnitude
					if d <= reach and d > 0.01 then
						local angle = math.deg(math.acos(math.clamp(look:Dot(dir.Unit), -1, 1)))
						if angle <= a.maxAngle then
							local score = d
							if a.mode == "Health" then score = h and h.Health or 100
							elseif a.mode == "Angle" then score = angle end
							table.insert(inRange, { m = m, r = r, d = d, score = score })
						end
					end
				end
			end
			table.sort(inRange, function(x, y) return x.score < y.score end)
			local best = inRange[1]

			-- visuals
			local tcol = Color3.fromHSV(a.targetHue, 1, 1)
			local acol = Color3.fromHSV(a.attackHue, 1, 1)
			if a.showTarget and best then
				if not S.auraHL then
					local hl = Instance.new("Highlight")
					hl.FillTransparency = 0.6
					hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
					S.auraHL = hl
				end
				S.auraHL.Parent = best.m
				S.auraHL.FillColor = tcol
				if os.clock() > (S.auraFlash or 0) then S.auraHL.OutlineColor = tcol end
			elseif S.auraHL then
				S.auraHL.Parent = nil
			end
			if a.showDir and best then
				local v, vis = cam:WorldToViewportPoint(best.r.Position)
				if not S.auraDot then
					local f = Instance.new("Frame")
					f.Size = UDim2.fromOffset(10, 10)
					f.AnchorPoint = Vector2.new(0.5, 0.5)
					f.BorderSizePixel = 0
					f.ZIndex = 5
					Instance.new("UICorner", f).CornerRadius = UDim.new(1, 0)
					f.Parent = gui
					S.auraDot = f
				end
				S.auraDot.BackgroundColor3 = acol
				S.auraDot.Position = UDim2.fromOffset(v.X, v.Y)
				S.auraDot.Visible = vis
			elseif S.auraDot then
				S.auraDot.Visible = false
			end

			-- Silent Aim off = the character actually turns toward the target
			if best and not a.silent then
				local goal = CFrame.lookAt(rt.Position, Vector3.new(best.r.Position.X, rt.Position.Y, best.r.Position.Z))
				rt.CFrame = rt.CFrame:Lerp(goal, math.clamp(a.aimSpeed * dt, 0, 1))
			end

			-- swing
			S.auraWait = (S.auraWait or 0) - dt
			if S.auraWait > 0 or not best then return end
			if a.reqMouse and not UIS:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) then return end
			if a.limitItems and not c:FindFirstChildOfClass("Tool") then return end
			-- Perfect Swing = exactly on the cooldown every time (no human jitter)
			S.auraWait = a.perfect and 0.2 or (0.2 + (math.random() - 0.5) * 0.12)
			if hum.FloorMaterial == Enum.Material.Air then
				local chance = a.airMin + (a.airMax - a.airMin) * math.random()
				if math.random() * 100 > chance then return end
			end
			S.auraFlash = os.clock() + 0.15
			if S.auraHL then S.auraHL.OutlineColor = acol end
			fire("click", os.clock()) -- the swing itself
			if a.swingOnly then return end
			-- Dynamic hits = every target in range gets hit per swing, otherwise only the best one
			if a.dynamic then
				for _, t in inRange do fire("hit", t.r, t.d) end
			else
				fire("hit", best.r, best.d)
			end
		end },
	{ id = "TriggerBot", cat = "Combat",
		settings = {
			{ type = "cycle", key = "target", name = "Target", options = { "Players, NPCs", "Players", "NPCs" }, default = "Players, NPCs", sub = "Ignore behind walls" },
			{ key = "range", name = "Range", min = 3, max = 18, step = 1, default = 18, suffix = " studs" },
			{ key = "angle", name = "Angle", min = 0, max = 90, step = 1, default = 0, suffix = " degrees" },
			{ type = "range", key = "cpsMin", key2 = "cpsMax", name = "CPS", min = 1, max = 10, step = 1, default = 7, default2 = 7 },
			{ type = "toggle", key = "limitItems", name = "Limit to items", default = true },
			{ type = "toggle", key = "region", name = "Region check", default = true },
			{ type = "toggle", key = "cont", name = "Continue after kill", default = false },
			{ type = "toggle", key = "reqMouse", name = "Require mouse down", default = false },
			{ type = "toggle", key = "firstHit", name = "Select first hit", default = false },
			{ type = "toggle", key = "afk", name = "AFK check", default = false },
			{ type = "toggle", key = "guiCheck", name = "GUI check", default = false },
			{ type = "toggle", key = "showTarget", name = "Show target", default = false },
		},
		toggle = function(s)
			S.tbWait, S.tbLock, S.tbLast, S.tbPause = 0, nil, nil, 0
			if not s and S.tbHL then S.tbHL:Destroy() S.tbHL = nil end
		end,
		tick = function(dt, c, hum, rt)
			local a = cfg.TriggerBot
			local cam = workspace.CurrentCamera
			local now = os.clock()
			S.tbIdle = S.tbIdle or {}

			-- candidates
			local list = {}
			if a.target ~= "NPCs" then
				for _, p in Players:GetPlayers() do
					if p ~= player and p.Character then table.insert(list, p.Character) end
				end
			end
			if a.target ~= "Players" then
				for _, m in CollectionService:GetTagged("TestDummy") do table.insert(list, m) end
			end
			for _, m in list do -- remember when each target last moved (for AFK check)
				local r = m:FindFirstChild("HumanoidRootPart")
				if r and (r.AssemblyLinearVelocity.Magnitude > 0.5 or not S.tbIdle[m]) then S.tbIdle[m] = now end
			end

			local function usable(m)
				local r = m:FindFirstChild("HumanoidRootPart")
				local h = m:FindFirstChildOfClass("Humanoid")
				if not r or (h and h.Health <= 0) then return end
				if (r.Position - rt.Position).Magnitude > a.range then return end
				if a.region and r.Position.Y < -10 then return end -- outside the arena / in the void
				if a.afk and now - (S.tbIdle[m] or now) > 5 then return end -- idle for 5s+
				return r
			end

			-- Continue after kill: off = pause for a second once the last target dies
			if S.tbLast then
				local h = S.tbLast:FindFirstChildOfClass("Humanoid")
				if not S.tbLast.Parent or (h and h.Health <= 0) then
					if not a.cont then S.tbPause = now + 1 end
					S.tbLast = nil
				end
			end

			-- pick the target under the cursor (Angle 0 = exact ray, otherwise a cone around it)
			local loc = UIS:GetMouseLocation()
			local ray = cam:ViewportPointToRay(loc.X, loc.Y)
			local target, targetRoot
			if a.firstHit and S.tbLock and S.tbLock.Parent then
				local r = usable(S.tbLock)
				if r then target, targetRoot = S.tbLock, r else S.tbLock = nil end
			end
			if not target then
				if a.angle <= 0 then
					local rp = RaycastParams.new()
					rp.FilterType = Enum.RaycastFilterType.Exclude
					rp.FilterDescendantsInstances = { c }
					local res = workspace:Raycast(ray.Origin, ray.Direction * 1000, rp)
					local m = res and res.Instance:FindFirstAncestorOfClass("Model")
					if m and table.find(list, m) then
						local r = usable(m)
						if r then target, targetRoot = m, r end
					end
				else
					local bestAngle
					for _, m in list do
						local r = usable(m)
						if r then
							local dir = r.Position - ray.Origin
							local ang = math.deg(math.acos(math.clamp(ray.Direction:Dot(dir.Unit), -1, 1)))
							if ang <= a.angle and (not bestAngle or ang < bestAngle) then
								local rp = RaycastParams.new()
								rp.FilterType = Enum.RaycastFilterType.Exclude
								rp.FilterDescendantsInstances = { c, m }
								if not workspace:Raycast(ray.Origin, dir, rp) then -- ignore behind walls
									target, targetRoot, bestAngle = m, r, ang
								end
							end
						end
					end
				end
			end
			if now < S.tbPause then target = nil end
			if target and a.firstHit and not S.tbLock then S.tbLock = target end

			-- Show target
			if a.showTarget and target then
				if not S.tbHL then
					local hl = Instance.new("Highlight")
					hl.FillTransparency = 0.6
					hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
					S.tbHL = hl
				end
				S.tbHL.FillColor = theme.accent
				S.tbHL.OutlineColor = theme.accent
				S.tbHL.Parent = target
			elseif S.tbHL then
				S.tbHL.Parent = nil
			end

			-- click at a CPS picked inside the min..max range
			S.tbWait = (S.tbWait or 0) - dt
			if not target or S.tbWait > 0 then return end
			if a.reqMouse and not UIS:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) then return end
			if a.limitItems and not c:FindFirstChildOfClass("Tool") then return end
			if a.guiCheck and (UIS:GetFocusedTextBox() or game:GetService("GuiService").MenuIsOpen) then return end
			local cps = a.cpsMin + (a.cpsMax - a.cpsMin) * math.random()
			S.tbWait = 1 / math.max(cps, 1)
			S.tbLast = target
			fire("click", now)
			fire("hit", targetRoot, (targetRoot.Position - rt.Position).Magnitude)
		end },

	---------------- Blatant
	{ id = "AntiFall", cat = "Blatant",
		settings = {
			{ type = "dropdown", key = "mode", name = "Mode", options = { "Desync", "Teleport" }, default = "Desync" },
			{ type = "toggle", key = "workOnFlag", name = "Work on flag", default = false },
			{ type = "toggle", key = "showDesync", name = "Show your desync position", default = true },
			{ type = "color", key = "color", name = "Visual Color", default = -1 },
		},
		toggle = function(s)
			if not s then
				S.afDesyncUntil = 0
				if S.afGhost then S.afGhost:Destroy() S.afGhost = nil end
			end
		end,
		tick = function(dt, c, hum, rt)
			local a = cfg.AntiFall
			local now = os.clock()
			-- a sudden jump we did not cause = the server rubberbanded us ("flag"); pause for 2s unless Work on flag is on
			if S.afLast and not S.afMoved and (rt.Position - S.afLast).Magnitude > 40 then S.afPause = now + 2 end
			S.afMoved = false
			local paused = not a.workOnFlag and now < (S.afPause or 0)

			if not paused and S.safe and rt.Position.Y < -15 and now >= (S.afDesyncUntil or 0) then
				if a.mode == "Teleport" then
					rt.AssemblyLinearVelocity = Vector3.zero
					rt.CFrame = S.safe
					S.afMoved = true
					fire("antifall", rt.Position, "teleport")
				else
					-- Desync: the character is held at the last safe spot while the "real" fall keeps going (the ghost)
					S.afDesyncUntil = now + 2
					S.afGhostPos, S.afGhostVel = rt.Position, rt.AssemblyLinearVelocity
				end
			end

			if now < (S.afDesyncUntil or 0) then
				S.afGhostVel += Vector3.new(0, -workspace.Gravity * dt, 0)
				S.afGhostPos += S.afGhostVel * dt
				rt.AssemblyLinearVelocity = Vector3.zero
				rt.CFrame = S.safe
				S.afMoved = true
				if every("AntiFallReport", 0.5, dt) then fire("antifall", S.afGhostPos, "desync") end
				if a.showDesync then
					if not S.afGhost then
						local g = Instance.new("Part")
						g.Name = "DesyncGhost"
						g.Size = Vector3.new(2, 5, 2)
						g.Anchored = true
						g.CanCollide = false
						g.CanQuery = false
						g.CanTouch = false
						g.Material = Enum.Material.Neon
						g.Transparency = 0.5
						g.Parent = workspace
						S.afGhost = g
					end
					S.afGhost.Color = hueColor(a.color)
					S.afGhost.CFrame = CFrame.new(S.afGhostPos)
				elseif S.afGhost then
					S.afGhost:Destroy()
					S.afGhost = nil
				end
			elseif S.afGhost then
				S.afGhost:Destroy()
				S.afGhost = nil
			end
			S.afLast = rt.Position
		end },
	{ id = "AntiVoidFlag", cat = "Blatant",
		tick = function(dt, c, hum, rt)
			if rt.Position.Y < -15 then
				rt.AssemblyLinearVelocity = Vector3.new(0, 120, 0)
				fire("antivoid", rt.Position.Y)
			end
		end },
	{ id = "CannonSpeed", cat = "Blatant",
		settings = {
			{ key = "speed", name = "Speed", min = 20, max = 400, step = 5, default = 200, suffix = " studs" },
			{ type = "button", key = "sync", name = "Sync to legit speed", onClick = function() cfg.CannonSpeed.speed = 70 end },
		},
		tick = function(dt, c, hum, rt)
			if hum.FloorMaterial == Enum.Material.Air and hum.MoveDirection.Magnitude > 0 then
				local v = rt.AssemblyLinearVelocity
				local h = hum.MoveDirection * cfg.CannonSpeed.speed
				rt.AssemblyLinearVelocity = Vector3.new(h.X, v.Y, h.Z)
				if every("CannonSpeed", 1, dt) then fire("airspeed", cfg.CannonSpeed.speed) end
			end
		end },
	{ id = "FastBreak", cat = "Blatant",
		settings = {
			{ key = "speed", name = "Break speed", min = 0.01, max = 0.3, step = 0.01, default = 0.25, suffix = " seconds" },
			{ type = "button", key = "sync", name = "Sync to legit speed", onClick = function() cfg.FastBreak.speed = 0.3 end },
			{ type = "toggle", key = "bedCheck", name = "Bed Check", default = false },
			{ type = "toggle", key = "noBeehive", name = "Blacklist Beehive", default = false },
			{ type = "toggle", key = "useBlacklist", name = "Use blacklist", default = false },
		},
		tick = function(dt, c, hum, rt)
			local a = cfg.FastBreak
			if not UIS:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) then return end
			if not every("FastBreak", a.speed, dt) then return end
			local b = mouse.Target
			if not (b and (CollectionService:HasTag(b, "TestBlock") or CollectionService:HasTag(b, "TestBed"))) then return end
			if a.noBeehive and b.Name == "Beehive" then return end
			if a.useBlacklist and FASTBREAK_BLACKLIST[b.Name] then return end
			if a.bedCheck and not nearestTagged("TestBed", 30) then return end -- only active while a bed is within 30 studs
			fire("break", b, (b.Position - rt.Position).Magnitude)
		end },
	{ id = "HitBoxes", cat = "Blatant", live = true,
		settings = {
			{ type = "dropdown", key = "mode", name = "Mode", options = { "Sword", "Projectile" }, default = "Sword" },
			{ key = "expand", name = "Expand", min = 0, max = 15, step = 0.1, default = 14.4, suffix = " studs" },
		},
		toggle = function(s)
			if s then
				applyHitboxes()
				fire("hitbox", cfg.HitBoxes.expand, cfg.HitBoxes.mode)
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
		settings = {
			{ key = "vspeed", name = "Vertical Speed", min = 0, max = 150, step = 1, default = 50, suffix = " studs" },
			{ type = "toggle", key = "showDistance", name = "Show distance", default = true },
		},
		toggle = function(s)
			local _, _, rt = parts()
			if s then
				S.ifStart = rt and rt.Position
			else
				if S.ifLabel then S.ifLabel:Destroy() S.ifLabel = nil end
				if rt then rt.AssemblyLinearVelocity = Vector3.zero end
			end
		end,
		tick = function(dt, c, hum, rt)
			local a = cfg.InfiniteFly
			local vy = 1.9 -- hover
			if UIS:IsKeyDown(Enum.KeyCode.Space) then vy = a.vspeed elseif UIS:IsKeyDown(Enum.KeyCode.LeftShift) then vy = -a.vspeed end
			rt.AssemblyLinearVelocity = hum.MoveDirection * 50 + Vector3.new(0, vy, 0) -- 50 studs/s horizontally
			if a.showDistance then
				if not S.ifLabel then
					local l = label(gui, "", 16, theme.accent, Enum.TextXAlignment.Center)
					l.Size = UDim2.fromOffset(200, 24)
					l.Position = UDim2.new(0.5, -100, 1, -150)
					l.TextStrokeTransparency = 0.5
					S.ifLabel = l
				end
				S.ifStart = S.ifStart or rt.Position
				S.ifLabel.Text = ("%d studs"):format((rt.Position - S.ifStart).Magnitude)
			elseif S.ifLabel then
				S.ifLabel:Destroy()
				S.ifLabel = nil
			end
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
	for _, s in c.settings or {} do
		cfg[c.id][s.key] = s.default
		if s.type == "range" then cfg[c.id][s.key2] = s.default2 end
	end
end

---------------------------------------------------------------- AimAssist (full settings panel, matches the reference)
local AIM_SETTINGS = {
	{ type = "dropdown", key = "perspective", name = "Aim perspective", options = { "Dynamic", "First person", "Third person" }, default = "Dynamic" },
	{ type = "dropdown", key = "mode", name = "Mode", options = { "Simple", "Snap" }, default = "Simple" },
	{ type = "cycle", key = "target", name = "Target", options = { "Players", "Dummies", "All" }, default = "All", sub = "Ignore behind walls" },
	{ type = "toggle", key = "clickAim", name = "Click aim", default = true },
	{ type = "toggle", key = "requireMouse", name = "Require mouse down", default = false },
	{ type = "toggle", key = "strafe", name = "Strafe increase", default = false },
	{ type = "toggle", key = "blockBreak", name = "Check block break", default = false },
	{ type = "range", key = "speedMin", key2 = "speedMax", name = "Aim speed", min = 1, max = 20, step = 1, default = 6, default2 = 6 },
	{ key = "smooth", name = "Smoothness", min = 1, max = 10, step = 1, default = 1 },
	{ key = "distance", name = "Distance", min = 6, max = 30, step = 1, default = 30, suffix = " studs" },
	{ key = "shake", name = "Shake", min = 0, max = 10, step = 1, default = 0 },
	{ key = "maxAngle", name = "Max angle", min = 1, max = 180, step = 1, default = 70 },
	{ type = "toggle", key = "limitItems", name = "Limit to items", default = false },
	{ type = "toggle", key = "projectiles", name = "Projectiles", default = false },
	{ type = "toggle", key = "milo", name = "Milo check", default = true },
	{ type = "dropdown", key = "targetMode", name = "Target mode", options = { "Angle", "Distance" }, default = "Angle" },
	{ type = "dropdown", key = "targetArea", name = "Target area", options = { "Center", "Head", "Feet" }, default = "Center" },
	{ type = "toggle", key = "showDir", name = "Show aim direction", default = false },
}
for _, c in cheats do
	if c.id == "AimAssist" then
		c.settings = AIM_SETTINGS
		cfg.AimAssist = {}
		for _, s in AIM_SETTINGS do
			cfg.AimAssist[s.key] = s.default
			if s.type == "range" then cfg.AimAssist[s.key2] = s.default2 end
		end
	end
end

local function aimTargets()
	local mode = cfg.AimAssist.target
	local list = {}
	if mode ~= "Dummies" then
		for _, p in Players:GetPlayers() do
			if p ~= player and p.Character then table.insert(list, p.Character) end
		end
	end
	if mode ~= "Players" then
		for _, m in CollectionService:GetTagged("TestDummy") do table.insert(list, m) end
	end
	return list
end

local function aimPoint(model)
	local root = model:FindFirstChild("HumanoidRootPart")
	if not root then return end
	local area = cfg.AimAssist.targetArea
	local pos = root.Position
	if area == "Head" then
		local h = model:FindFirstChild("Head")
		if h then pos = h.Position end
	elseif area == "Feet" then
		pos = root.Position - Vector3.new(0, 2.5, 0)
	end
	if cfg.AimAssist.projectiles then pos += root.AssemblyLinearVelocity * 0.12 end
	return pos
end

local aimDot
local function setAimDot(sp)
	if not sp then
		if aimDot then aimDot.Visible = false end
		return
	end
	if not aimDot then
		aimDot = Instance.new("Frame")
		aimDot.Size = UDim2.fromOffset(10, 10)
		aimDot.AnchorPoint = Vector2.new(0.5, 0.5)
		aimDot.BorderSizePixel = 0
		aimDot.ZIndex = 5
		aimDot.Parent = gui
		Instance.new("UICorner", aimDot).CornerRadius = UDim.new(1, 0)
	end
	aimDot.BackgroundColor3 = theme.accent
	aimDot.Position = UDim2.fromOffset(sp.X, sp.Y)
	aimDot.Visible = true
end

local function aimStep(dt)
	local a = cfg.AimAssist
	local char, hum, rt = parts()
	if not char then return end
	local cam = workspace.CurrentCamera
	local head = char:FindFirstChild("Head")
	local firstPerson = head and (cam.CFrame.Position - head.Position).Magnitude < 1.5
	if a.perspective == "First person" and not firstPerson then return end
	if a.perspective == "Third person" and firstPerson then return end
	local lmb = UIS:IsMouseButtonPressed(Enum.UserInputType.MouseButton1)
	local rmb = UIS:IsMouseButtonPressed(Enum.UserInputType.MouseButton2)
	if a.clickAim and not lmb then return end
	if a.requireMouse and not (lmb or rmb) then return end
	if a.limitItems and not char:FindFirstChildOfClass("Tool") then return end
	if a.blockBreak then
		local mt = mouse.Target
		if mt and (CollectionService:HasTag(mt, "TestBlock") or CollectionService:HasTag(mt, "TestBed")) then return end
	end

	local look = cam.CFrame.LookVector
	local best, bestScore, bestPos
	local rp = RaycastParams.new()
	rp.FilterType = Enum.RaycastFilterType.Exclude
	for _, m in aimTargets() do
		local pos = aimPoint(m)
		if pos and not (a.milo and m:GetAttribute("Disguised")) then
			local d = (pos - rt.Position).Magnitude
			if d <= a.distance then
				local dir = pos - cam.CFrame.Position
				local angle = math.deg(math.acos(math.clamp(look:Dot(dir.Unit), -1, 1)))
				if angle <= a.maxAngle then
					rp.FilterDescendantsInstances = { char, m }
					if not workspace:Raycast(cam.CFrame.Position, dir, rp) then -- ignore behind walls
						local score = a.targetMode == "Distance" and d or angle
						if not bestScore or score < bestScore then best, bestScore, bestPos = m, score, pos end
					end
				end
			end
		end
	end
	if not best then return end

	local speed = a.speedMin + (a.speedMax - a.speedMin) * math.random()
	if a.strafe and (UIS:IsKeyDown(Enum.KeyCode.A) or UIS:IsKeyDown(Enum.KeyCode.D)) then speed *= 1.6 end
	local goal = CFrame.lookAt(cam.CFrame.Position, bestPos)
	if a.shake > 0 then
		local j = a.shake * 0.6
		goal *= CFrame.Angles(math.rad((math.random() - 0.5) * j), math.rad((math.random() - 0.5) * j), 0)
	end
	local alpha = a.mode == "Snap" and 1 or math.clamp(speed * dt / a.smooth, 0, 1)
	cam.CFrame = cam.CFrame:Lerp(goal, alpha)
	return bestPos
end

RunService:BindToRenderStep("CheatAimAssist2", Enum.RenderPriority.Camera.Value + 1, function(dt)
	local pos
	if on.AimAssist then pos = aimStep(dt) end
	local sp
	if pos and cfg.AimAssist.showDir then
		local v, vis = workspace.CurrentCamera:WorldToViewportPoint(pos)
		if vis then sp = Vector2.new(v.X, v.Y) end
	end
	setAimDot(sp)
end)

---------------------------------------------------------------- Windows
local columns = {}
local categories = {
	{ "Combat", "⚔", 219 }, { "Blatant", "☠", 433 }, { "Render", "👁", 647 }, { "Utility", "🛠", 861 },
	{ "World", "🌐", 1074 }, { "Inventory", "🎒", 1288 },
}
local bodies = {}
for _, cat in categories do
	local win, body = makeWindow(cat[1], cat[2], cat[3], 14)
	win.Visible = false -- closed until you open it from the main panel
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
	local sknob = Instance.new("Frame")
	sknob.Size = UDim2.fromOffset(12, 12)
	sknob.AnchorPoint = Vector2.new(0.5, 0.5)
	sknob.BorderSizePixel = 0
	bind(sknob, "BackgroundColor3", "accent")
	sknob.Parent = track
	Instance.new("UICorner", sknob).CornerRadius = UDim.new(1, 0)

	local function render()
		local v = cfg[c.id][s.key]
		fill.Size = UDim2.fromScale((v - s.min) / (s.max - s.min), 1)
		sknob.Position = UDim2.new((v - s.min) / (s.max - s.min), 0, 0.5, 0)
		val.Text = (s.step < 1 and tostring(tonumber(string.format("%.2f", v))) or tostring(v)) .. (s.suffix or "")
	end
	render()
	S.renders = S.renders or {}
	table.insert(S.renders, render)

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

---------------------------------------------------------------- Setting widgets: toggle / dropdown / range / target box
local settingRenders = {}
local binding = { map = {}, buttons = {}, favorites = {} }

local function notifyLive(c)
	if c.live and on[c.id] and c.toggle then c.toggle(true) end
end

local function makeToggle(parent, c, s, order)
	local holder = Instance.new("Frame")
	holder.Size = UDim2.new(1, 0, 0, 34)
	holder.LayoutOrder = order
	holder.BorderSizePixel = 0
	bind(holder, "BackgroundColor3", "dark")
	holder.Parent = parent
	local nm = label(holder, s.name, 13, theme.text)
	nm.Position = UDim2.fromOffset(12, 0)
	nm.Size = UDim2.new(1, -60, 1, 0)
	bind(nm, "TextColor3", "text")
	local sw = Instance.new("Frame")
	sw.Size = UDim2.fromOffset(32, 16)
	sw.Position = UDim2.new(1, -44, 0.5, -8)
	sw.BorderSizePixel = 0
	sw.Parent = holder
	Instance.new("UICorner", sw).CornerRadius = UDim.new(1, 0)
	local knob = Instance.new("Frame")
	knob.Size = UDim2.fromOffset(12, 12)
	knob.BorderSizePixel = 0
	knob.BackgroundColor3 = Color3.new(1, 1, 1)
	knob.Parent = sw
	Instance.new("UICorner", knob).CornerRadius = UDim.new(1, 0)
	local function render()
		local v = cfg[c.id][s.key] == true
		sw.BackgroundColor3 = v and theme.accent or Color3.fromRGB(60, 60, 60)
		knob.Position = v and UDim2.fromOffset(18, 2) or UDim2.fromOffset(2, 2)
	end
	render()
	table.insert(settingRenders, render)
	local hit = Instance.new("TextButton")
	hit.Text = ""
	hit.BackgroundTransparency = 1
	hit.Size = UDim2.fromScale(1, 1)
	hit.Parent = holder
	hit.Activated:Connect(function()
		cfg[c.id][s.key] = not cfg[c.id][s.key]
		render()
		notifyLive(c)
	end)
end

local function makeDropdown(parent, c, s, order)
	local holder = Instance.new("Frame")
	holder.Size = UDim2.new(1, 0, 0, 0)
	holder.AutomaticSize = Enum.AutomaticSize.Y
	holder.LayoutOrder = order
	holder.BorderSizePixel = 0
	bind(holder, "BackgroundColor3", "dark")
	holder.Parent = parent
	local lay = Instance.new("UIListLayout")
	lay.SortOrder = Enum.SortOrder.LayoutOrder
	lay.Padding = UDim.new(0, 2)
	lay.Parent = holder
	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, 4)
	pad.PaddingBottom = UDim.new(0, 4)
	pad.PaddingLeft = UDim.new(0, 8)
	pad.PaddingRight = UDim.new(0, 8)
	pad.Parent = holder

	local box = Instance.new("TextButton")
	box.Size = UDim2.new(1, 0, 0, 30)
	box.LayoutOrder = 1
	box.BorderSizePixel = 0
	box.AutoButtonColor = false
	box.Font = FONT
	box.TextSize = 13
	box.TextXAlignment = Enum.TextXAlignment.Left
	bind(box, "BackgroundColor3", "sub")
	bind(box, "TextColor3", "text")
	box.Parent = holder
	Instance.new("UICorner", box).CornerRadius = UDim.new(0, 4)
	Instance.new("UIPadding", box).PaddingLeft = UDim.new(0, 10)
	local chev = label(box, "v", 12, theme.dim, Enum.TextXAlignment.Right)
	chev.Size = UDim2.new(1, -8, 1, 0)
	bind(chev, "TextColor3", "dim")

	local list = Instance.new("Frame")
	list.Size = UDim2.new(1, 0, 0, 0)
	list.AutomaticSize = Enum.AutomaticSize.Y
	list.BackgroundTransparency = 1
	list.LayoutOrder = 2
	list.Visible = false
	list.Parent = holder
	local ll = Instance.new("UIListLayout")
	ll.SortOrder = Enum.SortOrder.LayoutOrder
	ll.Parent = list

	local function render()
		box.Text = s.name .. " - " .. tostring(cfg[c.id][s.key])
	end
	render()
	for i, opt in s.options do
		local ob = Instance.new("TextButton")
		ob.Size = UDim2.new(1, 0, 0, 26)
		ob.LayoutOrder = i
		ob.BorderSizePixel = 0
		ob.AutoButtonColor = false
		ob.BackgroundTransparency = 1
		ob.Font = FONT
		ob.TextSize = 13
		ob.Text = opt
		ob.TextXAlignment = Enum.TextXAlignment.Left
		bind(ob, "TextColor3", "dim")
		ob.Parent = list
		Instance.new("UIPadding", ob).PaddingLeft = UDim.new(0, 10)
		ob.Activated:Connect(function()
			cfg[c.id][s.key] = opt
			render()
			list.Visible = false
			notifyLive(c)
		end)
	end
	box.Activated:Connect(function() list.Visible = not list.Visible end)
end

-- two-handle slider (Aim speed 6 <-> 6)
local function makeRange(parent, c, s, order)
	local holder = Instance.new("Frame")
	holder.Size = UDim2.new(1, 0, 0, 40)
	holder.LayoutOrder = order
	holder.BorderSizePixel = 0
	bind(holder, "BackgroundColor3", "dark")
	holder.Parent = parent
	local nm = label(holder, s.name, 13, theme.dim)
	nm.Position = UDim2.fromOffset(12, 4)
	nm.Size = UDim2.new(0.5, 0, 0, 16)
	local val = label(holder, "", 13, theme.text, Enum.TextXAlignment.Right)
	val.Position = UDim2.new(0.4, 0, 0, 4)
	val.Size = UDim2.new(0.6, -12, 0, 16)
	local track = Instance.new("Frame")
	track.Position = UDim2.new(0, 12, 0, 27)
	track.Size = UDim2.new(1, -24, 0, 4)
	track.BackgroundColor3 = Color3.fromRGB(60, 60, 60)
	track.BorderSizePixel = 0
	track.Parent = holder
	Instance.new("UICorner", track).CornerRadius = UDim.new(1, 0)
	local band = Instance.new("Frame")
	band.BorderSizePixel = 0
	bind(band, "BackgroundColor3", "accent")
	band.Parent = track
	local function mkKnob()
		local k = Instance.new("Frame")
		k.Size = UDim2.fromOffset(12, 12)
		k.AnchorPoint = Vector2.new(0.5, 0.5)
		k.BorderSizePixel = 0
		bind(k, "BackgroundColor3", "accent")
		k.Parent = track
		Instance.new("UICorner", k).CornerRadius = UDim.new(1, 0)
		return k
	end
	local k1, k2 = mkKnob(), mkKnob()
	local function frac(v) return (v - s.min) / (s.max - s.min) end
	local function render()
		local lo, hi = cfg[c.id][s.key], cfg[c.id][s.key2]
		band.Position = UDim2.fromScale(frac(lo), 0)
		band.Size = UDim2.fromScale(frac(hi) - frac(lo), 1)
		k1.Position = UDim2.new(frac(lo), 0, 0.5, 0)
		k2.Position = UDim2.new(frac(hi), 0, 0.5, 0)
		val.Text = fmtNum(lo) .. " ↔ " .. fmtNum(hi)
	end
	render()
	S.renders = S.renders or {}
	table.insert(S.renders, render)
	local function valueFromX(x)
		local rel = math.clamp((x - track.AbsolutePosition.X) / track.AbsoluteSize.X, 0, 1)
		local v = s.min + (s.max - s.min) * rel
		return tonumber(string.format("%.3f", math.clamp(math.floor(v / s.step + 0.5) * s.step, s.min, s.max)))
	end
	local which
	local function drag(x)
		local v = valueFromX(x)
		local cf = cfg[c.id]
		if which == 1 then cf[s.key] = math.min(v, cf[s.key2]) else cf[s.key2] = math.max(v, cf[s.key]) end
		render()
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
			local v = valueFromX(i.Position.X)
			local cf = cfg[c.id]
			which = v <= (cf[s.key] + cf[s.key2]) / 2 and 1 or 2
			dragging = true
			drag(i.Position.X)
		end
	end)
	UIS.InputChanged:Connect(function(i)
		if dragging and i.UserInputType == Enum.UserInputType.MouseMovement then drag(i.Position.X) end
	end)
	UIS.InputEnded:Connect(function(i)
		if i.UserInputType == Enum.UserInputType.MouseButton1 then dragging = false end
	end)
end

-- "Target: Players / Ignore behind walls" box, click to cycle
local function makeCycle(parent, c, s, order)
	local holder = Instance.new("Frame")
	holder.Size = UDim2.new(1, 0, 0, 52)
	holder.LayoutOrder = order
	holder.BorderSizePixel = 0
	bind(holder, "BackgroundColor3", "dark")
	holder.Parent = parent
	local b = Instance.new("TextButton")
	b.Size = UDim2.new(1, -16, 0, 40)
	b.Position = UDim2.fromOffset(8, 6)
	b.Text = ""
	b.AutoButtonColor = false
	b.BorderSizePixel = 0
	bind(b, "BackgroundColor3", "sub")
	b.Parent = holder
	Instance.new("UICorner", b).CornerRadius = UDim.new(0, 4)
	local l1 = label(b, "", 14, theme.text)
	l1.Position = UDim2.fromOffset(10, 4)
	l1.Size = UDim2.new(1, -20, 0, 17)
	bind(l1, "TextColor3", "text")
	local l2 = label(b, s.sub or "", 12, theme.dim)
	l2.Position = UDim2.fromOffset(10, 21)
	l2.Size = UDim2.new(1, -20, 0, 14)
	bind(l2, "TextColor3", "dim")
	local function render()
		l1.Text = s.name .. ": " .. tostring(cfg[c.id][s.key])
	end
	render()
	b.Activated:Connect(function()
		local idx = table.find(s.options, cfg[c.id][s.key]) or 0
		cfg[c.id][s.key] = s.options[idx % #s.options + 1]
		render()
		notifyLive(c)
	end)
end

local function makeButton(parent, c, s, order)
	local holder = Instance.new("Frame")
	holder.Size = UDim2.new(1, 0, 0, 46)
	holder.LayoutOrder = order
	holder.BorderSizePixel = 0
	bind(holder, "BackgroundColor3", "dark")
	holder.Parent = parent
	local b = Instance.new("TextButton")
	b.Size = UDim2.new(1, -24, 0, 30)
	b.Position = UDim2.fromOffset(12, 8)
	b.AutoButtonColor = false
	b.BorderSizePixel = 0
	b.Font = FONT
	b.TextSize = 13
	b.Text = s.name
	bind(b, "BackgroundColor3", "sub")
	bind(b, "TextColor3", "text")
	b.Parent = holder
	Instance.new("UICorner", b).CornerRadius = UDim.new(0, 4)
	b.Activated:Connect(function()
		if s.onClick then s.onClick() end
		for _, f in S.renders or {} do f() end
		for _, f in settingRenders do f() end
	end)
end

-- colour picker: hue slider with a hex readout and swatch (Target color / Attack color)
local function makeColor(parent, c, s, order)
	local holder = Instance.new("Frame")
	holder.Size = UDim2.new(1, 0, 0, 52)
	holder.LayoutOrder = order
	holder.BorderSizePixel = 0
	bind(holder, "BackgroundColor3", "dark")
	holder.Parent = parent
	local nm = label(holder, s.name, 13, theme.dim)
	nm.Position = UDim2.fromOffset(12, 4)
	nm.Size = UDim2.new(0.5, 0, 0, 16)
	local swatch = Instance.new("Frame")
	swatch.Size = UDim2.fromOffset(14, 14)
	swatch.Position = UDim2.new(1, -26, 0, 5)
	swatch.BorderSizePixel = 0
	swatch.Parent = holder
	Instance.new("UICorner", swatch).CornerRadius = UDim.new(0, 3)
	local hex = label(holder, "", 12, theme.dim, Enum.TextXAlignment.Right)
	hex.Position = UDim2.new(0.4, 0, 0, 4)
	hex.Size = UDim2.new(0.6, -36, 0, 16)
	local track = Instance.new("Frame")
	track.Position = UDim2.new(0, 12, 0, 34)
	track.Size = UDim2.new(1, -24, 0, 6)
	track.BackgroundColor3 = Color3.new(1, 1, 1)
	track.BorderSizePixel = 0
	track.Parent = holder
	Instance.new("UICorner", track).CornerRadius = UDim.new(1, 0)
	local keys = {}
	for i = 0, 6 do table.insert(keys, ColorSequenceKeypoint.new(i / 6, Color3.fromHSV(i / 6, 1, 1))) end
	local grad = Instance.new("UIGradient")
	grad.Color = ColorSequence.new(keys)
	grad.Parent = track
	local knob = Instance.new("Frame")
	knob.Size = UDim2.fromOffset(14, 14)
	knob.AnchorPoint = Vector2.new(0.5, 0.5)
	knob.BackgroundColor3 = Color3.fromRGB(235, 235, 235)
	knob.BorderSizePixel = 0
	knob.Parent = track
	Instance.new("UICorner", knob).CornerRadius = UDim.new(1, 0)
	local function render()
		local h = cfg[c.id][s.key]
		local col = hueColor(h)
		swatch.BackgroundColor3 = col
		hex.Text = "#" .. col:ToHex():upper()
		knob.Position = UDim2.new(h < 0 and 0.5 or h, 0, 0.5, 0)
	end
	render()
	S.renders = S.renders or {}
	table.insert(S.renders, render)
	local function setFromX(x)
		cfg[c.id][s.key] = math.clamp((x - track.AbsolutePosition.X) / track.AbsoluteSize.X, 0, 1)
		render()
	end
	local hit = Instance.new("TextButton")
	hit.Text = ""
	hit.BackgroundTransparency = 1
	hit.Position = UDim2.new(0, 6, 0, 26)
	hit.Size = UDim2.new(1, -12, 0, 22)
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

-- multi-select list (Blacklist): click the row to expand, click an entry to toggle it
local function makeList(parent, c, s, order)
	local holder = Instance.new("Frame")
	holder.Size = UDim2.new(1, 0, 0, 0)
	holder.AutomaticSize = Enum.AutomaticSize.Y
	holder.LayoutOrder = order
	holder.BorderSizePixel = 0
	bind(holder, "BackgroundColor3", "dark")
	holder.Parent = parent
	local lay = Instance.new("UIListLayout")
	lay.SortOrder = Enum.SortOrder.LayoutOrder
	lay.Padding = UDim.new(0, 2)
	lay.Parent = holder
	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, 6)
	pad.PaddingBottom = UDim.new(0, 6)
	pad.PaddingLeft = UDim.new(0, 8)
	pad.PaddingRight = UDim.new(0, 8)
	pad.Parent = holder

	local box = Instance.new("TextButton")
	box.Size = UDim2.new(1, 0, 0, 44)
	box.LayoutOrder = 1
	box.Text = ""
	box.AutoButtonColor = false
	box.BorderSizePixel = 0
	bind(box, "BackgroundColor3", "sub")
	box.Parent = holder
	Instance.new("UICorner", box).CornerRadius = UDim.new(0, 4)
	local ic = label(box, "≡", 14, theme.dim)
	ic.Position = UDim2.fromOffset(10, 0)
	ic.Size = UDim2.fromOffset(22, 44)
	local l1 = label(box, s.name, 14, theme.text)
	l1.Position = UDim2.fromOffset(36, 5)
	l1.Size = UDim2.new(1, -80, 0, 17)
	bind(l1, "TextColor3", "text")
	local l2 = label(box, "", 12, theme.dim)
	l2.Position = UDim2.fromOffset(36, 23)
	l2.Size = UDim2.new(1, -80, 0, 14)
	bind(l2, "TextColor3", "dim")
	local cnt = label(box, "", 13, theme.text, Enum.TextXAlignment.Right)
	cnt.Position = UDim2.new(1, -40, 0, 0)
	cnt.Size = UDim2.fromOffset(30, 44)
	bind(cnt, "TextColor3", "text")

	local list = Instance.new("Frame")
	list.Size = UDim2.new(1, 0, 0, 0)
	list.AutomaticSize = Enum.AutomaticSize.Y
	list.BackgroundTransparency = 1
	list.LayoutOrder = 2
	list.Visible = false
	list.Parent = holder
	local ll = Instance.new("UIListLayout")
	ll.SortOrder = Enum.SortOrder.LayoutOrder
	ll.Parent = list

	local optBtns = {}
	local function render()
		local set = cfg[c.id][s.key]
		local names = {}
		for _, opt in s.options do
			if set[opt] then table.insert(names, opt) end
			optBtns[opt].TextColor3 = set[opt] and theme.accent or theme.dim
		end
		l2.Text = #names > 0 and table.concat(names, ", ") or "none"
		cnt.Text = tostring(#names)
	end
	for i, opt in s.options do
		local ob = Instance.new("TextButton")
		ob.Size = UDim2.new(1, 0, 0, 26)
		ob.LayoutOrder = i
		ob.BorderSizePixel = 0
		ob.AutoButtonColor = false
		ob.BackgroundTransparency = 1
		ob.Font = FONT
		ob.TextSize = 13
		ob.Text = opt
		ob.TextXAlignment = Enum.TextXAlignment.Left
		ob.Parent = list
		Instance.new("UIPadding", ob).PaddingLeft = UDim.new(0, 10)
		optBtns[opt] = ob
		ob.Activated:Connect(function()
			local set = cfg[c.id][s.key]
			set[opt] = not set[opt] or nil
			render()
		end)
	end
	render()
	box.Activated:Connect(function() list.Visible = not list.Visible end)
end

local function makeSetting(parent, c, s, order)
	local t = s.type
	if t == "color" then makeColor(parent, c, s, order)
	elseif t == "list" then makeList(parent, c, s, order)
	elseif t == "button" then makeButton(parent, c, s, order)
	elseif t == "toggle" then makeToggle(parent, c, s, order)
	elseif t == "dropdown" then makeDropdown(parent, c, s, order)
	elseif t == "range" then makeRange(parent, c, s, order)
	elseif t == "cycle" then makeCycle(parent, c, s, order)
	else makeSlider(parent, c, s, order) end
end

refreshRow = function(c)
	local r = rows[c.id]
	if not r then return end
	local isOn = on[c.id] == true
	r.btn.BackgroundColor3 = isOn and theme.accent or (r.hover and theme.header or theme.row)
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
		tag.Name = "UpdatedTag"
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
		for n, s in c.settings do makeSetting(settingsFrame, c, s, n) end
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

	-- star (favourite) + keybind box, only visible while the module's settings are open
	local starBtn = Instance.new("TextButton")
	starBtn.Text = "★"
	starBtn.Font = FONT
	starBtn.TextSize = 15
	starBtn.BackgroundTransparency = 1
	starBtn.Size = UDim2.fromOffset(24, 37)
	starBtn.Position = UDim2.new(1, -90, 0, 0)
	starBtn.ZIndex = 2
	starBtn.Visible = false
	starBtn.TextColor3 = theme.dim
	starBtn.Parent = btn
	local bindBtn = Instance.new("TextButton")
	bindBtn.Text = "⌨"
	bindBtn.Font = FONT
	bindBtn.TextSize = 12
	bindBtn.AutoButtonColor = false
	bindBtn.Size = UDim2.fromOffset(28, 22)
	bindBtn.Position = UDim2.new(1, -60, 0.5, -11)
	bindBtn.ZIndex = 2
	bindBtn.Visible = false
	bindBtn.BorderSizePixel = 0
	bindBtn.TextColor3 = theme.dim
	bind(bindBtn, "BackgroundColor3", "sub")
	bindBtn.Parent = btn
	Instance.new("UICorner", bindBtn).CornerRadius = UDim.new(0, 4)
	binding.buttons[c.id] = bindBtn
	starBtn.Activated:Connect(function()
		binding.favorites[c.id] = not binding.favorites[c.id] or nil
		starBtn.TextColor3 = binding.favorites[c.id] and Color3.fromRGB(255, 210, 80) or theme.dim
	end)
	bindBtn.Activated:Connect(function()
		binding.listening = c
		bindBtn.Text = "..."
	end)

	rows[c.id] = { btn = btn, dots = dots }
	btn.MouseEnter:Connect(function() rows[c.id].hover = true refreshRow(c) end)
	btn.MouseLeave:Connect(function() rows[c.id].hover = false refreshRow(c) end)
	btn.Activated:Connect(function() activate(c) end)
	dotsBtn.Activated:Connect(function()
		settingsFrame.Visible = not settingsFrame.Visible
		starBtn.Visible = settingsFrame.Visible
		bindBtn.Visible = settingsFrame.Visible
		local tg = btn:FindFirstChild("UpdatedTag")
		if tg then tg.Visible = not settingsFrame.Visible end
	end)
end

---------------------------------------------------------------- Keybinds (only keys you bind yourself; Esc/Backspace clears)
UIS.InputBegan:Connect(function(input, typing)
	if input.UserInputType ~= Enum.UserInputType.Keyboard then return end
	local l = binding.listening
	if l then
		binding.listening = nil
		for k, cc in binding.map do
			if cc == l then binding.map[k] = nil end
		end
		local b = binding.buttons[l.id]
		local kc = input.KeyCode
		if kc == Enum.KeyCode.Escape or kc == Enum.KeyCode.Backspace or kc == Enum.KeyCode.RightShift then
			b.Text = "⌨"
		else
			binding.map[kc] = l
			b.Text = kc.Name:sub(1, 4)
		end
		return
	end
	if typing then return end
	local cc = binding.map[input.KeyCode]
	if cc then activate(cc) end
end)

---------------------------------------------------------------- Profiles window
local profWin, profBody = makeWindow("Profiles", "≡", 1502, 14)
profWin.Visible = false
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
Instance.new("UICorner", mainWin).CornerRadius = UDim.new(0, 6)
do
	local st = Instance.new("UIStroke")
	st.Thickness = 1
	st.Transparency = 0.35
	bind(st, "Color", "sub")
	st.Parent = mainWin
end
table.insert(windows, mainWin)
want[mainWin] = Vector2.new(mainWin.Position.X.Offset, mainWin.Position.Y.Offset)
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
	b.Text = "        " .. cat[1]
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
		arrow.Text = w.Visible and "v" or ">"
		if w.Visible then bringToFront(w) end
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
profRow.Activated:Connect(function()
	profWin.Visible = not profWin.Visible
	profArrow.Text = profWin.Visible and "v" or ">"
	if profWin.Visible then bringToFront(profWin) end
end)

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
local listWin, listBody = makeWindow("Active Modules", "≡", 1710, 14, 200, true)
columns.Active = listWin
dock = listWin
fitScale() -- parks the Active Modules list on the right edge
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
	for _, f in settingRenders do f() end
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
	if on.HighJump and hum.FloorMaterial ~= Enum.Material.Air then
		local hj = cfg.HighJump
		if hj.mode == "Impulse" then
			rt:ApplyImpulse(Vector3.new(0, rt.AssemblyMass * hj.velocity, 0))
		elseif hj.mode == "Velocity" then
			local v = rt.AssemblyLinearVelocity
			rt.AssemblyLinearVelocity = Vector3.new(v.X, hj.velocity, v.Z)
		end -- JumpPower mode is handled by the Humanoid itself (see the module's toggle)
		fire("highjump", hj.mode, hj.velocity)
		if hj.autoDisable then timers.hjArmed = true end
	end
	if on.InfiniteJump then
		local mode = cfg.InfiniteJump.mode
		if mode == "Velocity" then
			local v = rt.AssemblyLinearVelocity
			rt.AssemblyLinearVelocity = Vector3.new(v.X, hum.JumpPower, v.Z)
		elseif mode == "Impulse" then
			rt:ApplyImpulse(Vector3.new(0, rt.AssemblyMass * hum.JumpPower, 0))
		else
			hum:ChangeState(Enum.HumanoidStateType.Jumping)
		end
		if hum.FloorMaterial == Enum.Material.Air then fire("airjump", mode) end
	end
	if on.LongJump and hum.FloorMaterial ~= Enum.Material.Air then
		local lj = cfg.LongJump
		local dir = lj.cameraDir and workspace.CurrentCamera.CFrame.LookVector or rt.CFrame.LookVector
		local flat = Vector3.new(dir.X, 0, dir.Z)
		if flat.Magnitude < 0.05 then flat = rt.CFrame.LookVector * Vector3.new(1, 0, 1) end
		rt.AssemblyLinearVelocity = flat.Unit * lj.speed + Vector3.new(0, 60, 0)
		timers.ljStart = os.clock()
		fire("longjump", lj.speed)
	end
end)

-- "targeting" for Velocity's Only-when-targeting: a valid target (per its Target setting) within 18 studs.
-- AFK check skips targets that are standing still right now.
local function velocityTargeting()
	local a = cfg.Velocity
	local _, _, rt = parts()
	if not rt then return false end
	local list = {}
	if a.target ~= "NPCs" then
		for _, p in Players:GetPlayers() do
			if p ~= player and p.Character then table.insert(list, p.Character) end
		end
	end
	if a.target ~= "Players" then
		for _, m in CollectionService:GetTagged("TestDummy") do table.insert(list, m) end
	end
	for _, m in list do
		local r = m:FindFirstChild("HumanoidRootPart")
		if r and (r.Position - rt.Position).Magnitude <= 18 then
			if not a.afk or r.AssemblyLinearVelocity.Magnitude > 0.5 then return true end
		end
	end
	return false
end

-- Server-triggered knockback. Velocity scales it by Horizontal / Vertical % (0% = ignore it completely)
if remote then
	remote.OnClientEvent:Connect(function(kind)
		if kind ~= "knockback" then return end
		local _, _, rt = parts()
		if not rt then return end
		local kb = -rt.CFrame.LookVector * 60 + Vector3.new(0, 25, 0)
		local h, v = 1, 1
		if on.Velocity then
			local a = cfg.Velocity
			local chance = a.chanceMin + (a.chanceMax - a.chanceMin) * math.random()
			if math.random() * 100 <= chance and (not a.onlyTargeting or velocityTargeting()) then
				h, v = a.horizontal / 100, a.vertical / 100
				fire("velocity", a.horizontal, a.vertical)
			end
		end
		if h == 0 and v == 0 then return end
		rt.AssemblyLinearVelocity = Vector3.new(kb.X * h, kb.Y * v, kb.Z * h)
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
	do return end -- old behaviour, replaced by the full AimAssist above
	local t = nearestTarget(cfg.AimAssist.range)
	if not t then return end
	local cam = workspace.CurrentCamera
	cam.CFrame = cam.CFrame:Lerp(CFrame.lookAt(cam.CFrame.Position, t.Position), cfg.AimAssist.strength)
end)
