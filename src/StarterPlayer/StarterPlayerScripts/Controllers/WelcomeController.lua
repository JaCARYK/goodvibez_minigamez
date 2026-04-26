--!strict
-- WelcomeController — first-impression overlay shown once per session.
--
-- The hub spawn drops new players right into a busy plaza. Without an
-- explainer, demo players don't know what the game is, what the three
-- minigames are about, or how to start one. This screen pauses everything
-- for ~10 seconds (or until they tap PLAY) and gives them:
--   - A one-line elevator pitch for GOOD VIBEZ MINIGAMEZ
--   - The three minigames + their themes
--   - "How to start" — walk to a portal arch, press [E], invite friends
--
-- Closes on PLAY button or auto-fades at the timeout. Persists across
-- death/respawn (ScreenGui.ResetOnSpawn = false) but only shows once per
-- client session — re-running /skip-style commands does not bring it back.

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local WelcomeController = {}
WelcomeController.__index = WelcomeController

local localPlayer = Players.LocalPlayer

local AUTO_DISMISS_SECONDS = 25
local TITLE_ACCENT = Color3.fromRGB(255, 220, 80)
local PANEL_BG = Color3.fromRGB(15, 12, 25)
local CARD_BG = Color3.fromRGB(28, 24, 44)

-- Minigame copy is duplicated here (vs. read from Maps.META) on purpose:
-- META.blurb is one line meant for the in-arch plaque; the welcome screen
-- benefits from a longer, hyped-up description that doesn't have to fit
-- the plaque text box.
local MINIGAMES = {
	{
		title = "DOOMSCROLL TOWER",
		theme = "DIGITAL WELLBEING",
		color = Color3.fromRGB(120, 200, 90),
		blurb = "Climb past the algorithm. Dodge SHORTS, banners, and bait. Hold the TOUCH GRASS pad at the top to win.",
	},
	{
		title = "BLOCK PARTY",
		theme = "CYBERBULLYING",
		color = Color3.fromRGB(255, 130, 200),
		blurb = "A friend is getting piled on online. Vote on how to handle each pile-on. Reassure the friend, wave away the trolls.",
	},
	{
		title = "THE FEED",
		theme = "MISINFORMATION",
		color = Color3.fromRGB(80, 200, 255),
		blurb = "Splatoon-style team paint. TRUTH paints stick; HYPE rumors fade in 25s. Whichever side holds more tiles at time wins.",
	},
}

function WelcomeController.new()
	local self = setmetatable({}, WelcomeController)
	self._dismissed = false
	return self
end

local function makeStroke(parent: Instance, color: Color3, thickness: number): UIStroke
	local stroke = Instance.new("UIStroke")
	stroke.Color = color
	stroke.Thickness = thickness
	stroke.Parent = parent
	return stroke
end

local function makeCorner(parent: Instance, radius: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = parent
end

function WelcomeController:_buildUI()
	local gui = Instance.new("ScreenGui")
	gui.Name = "WelcomeOverlay"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 100
	gui.Parent = localPlayer:WaitForChild("PlayerGui")
	self._gui = gui

	-- Backdrop. Slightly translucent so the lobby reads behind it.
	local backdrop = Instance.new("Frame")
	backdrop.Size = UDim2.fromScale(1, 1)
	backdrop.BackgroundColor3 = PANEL_BG
	backdrop.BackgroundTransparency = 0.18
	backdrop.BorderSizePixel = 0
	backdrop.ZIndex = 100
	backdrop.Parent = gui
	self._backdrop = backdrop

	-- Center card.
	local card = Instance.new("Frame")
	card.AnchorPoint = Vector2.new(0.5, 0.5)
	card.Position = UDim2.fromScale(0.5, 0.5)
	card.Size = UDim2.fromScale(0.78, 0.84)
	card.BackgroundColor3 = CARD_BG
	card.BorderSizePixel = 0
	card.ZIndex = 101
	card.Parent = backdrop
	makeCorner(card, 18)
	makeStroke(card, TITLE_ACCENT, 3)

	-- Brand banner across top.
	local brand = Instance.new("TextLabel")
	brand.BackgroundTransparency = 1
	brand.Position = UDim2.fromScale(0.05, 0.04)
	brand.Size = UDim2.fromScale(0.9, 0.1)
	brand.Text = "GOOD VIBEZ MINIGAMEZ"
	brand.TextColor3 = TITLE_ACCENT
	brand.TextScaled = true
	brand.Font = Enum.Font.LuckiestGuy
	brand.TextStrokeTransparency = 0.3
	brand.ZIndex = 102
	brand.Parent = card

	local subtitle = Instance.new("TextLabel")
	subtitle.BackgroundTransparency = 1
	subtitle.Position = UDim2.fromScale(0.05, 0.14)
	subtitle.Size = UDim2.fromScale(0.9, 0.045)
	subtitle.Text = "TECH FOR GOOD HACKATHON · 3 MINIGAMES · 1 LESSON EACH"
	subtitle.TextColor3 = Color3.fromRGB(200, 200, 220)
	subtitle.TextScaled = true
	subtitle.Font = Enum.Font.GothamBold
	subtitle.ZIndex = 102
	subtitle.Parent = card

	-- Pitch paragraph.
	local pitch = Instance.new("TextLabel")
	pitch.BackgroundTransparency = 1
	pitch.Position = UDim2.fromScale(0.06, 0.2)
	pitch.Size = UDim2.fromScale(0.88, 0.1)
	pitch.Text =
		"Three quick co-op + competitive minigames built around real digital-civility issues. Phone addiction, online piling-on, and misinformation. Play, learn, screenshot the certificate."
	pitch.TextColor3 = Color3.fromRGB(220, 220, 235)
	pitch.TextScaled = true
	pitch.TextWrapped = true
	pitch.Font = Enum.Font.Gotham
	pitch.ZIndex = 102
	pitch.Parent = card

	-- Three game cards arranged horizontally. Slightly shorter than before
	-- so the "HOW TO START" block can sit higher and clear room below the
	-- copy for the LET'S GO button without overlapping.
	local row = Instance.new("Frame")
	row.BackgroundTransparency = 1
	row.Position = UDim2.fromScale(0.04, 0.31)
	row.Size = UDim2.fromScale(0.92, 0.32)
	row.ZIndex = 102
	row.Parent = card

	local rowLayout = Instance.new("UIListLayout")
	rowLayout.FillDirection = Enum.FillDirection.Horizontal
	rowLayout.Padding = UDim.new(0, 14)
	rowLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	rowLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	rowLayout.Parent = row

	for _, game in MINIGAMES do
		local cell = Instance.new("Frame")
		cell.Size = UDim2.fromScale(0.32, 1)
		cell.BackgroundColor3 = Color3.fromRGB(20, 16, 32)
		cell.BorderSizePixel = 0
		cell.ZIndex = 103
		cell.Parent = row
		makeCorner(cell, 12)
		local stroke = makeStroke(cell, game.color, 2)
		stroke.Transparency = 0.2

		local title = Instance.new("TextLabel")
		title.BackgroundTransparency = 1
		title.Position = UDim2.fromScale(0.05, 0.06)
		title.Size = UDim2.fromScale(0.9, 0.18)
		title.Text = game.title
		title.TextColor3 = game.color
		title.TextScaled = true
		title.Font = Enum.Font.LuckiestGuy
		title.TextStrokeTransparency = 0.4
		title.ZIndex = 104
		title.Parent = cell

		local theme = Instance.new("TextLabel")
		theme.BackgroundTransparency = 1
		theme.Position = UDim2.fromScale(0.05, 0.26)
		theme.Size = UDim2.fromScale(0.9, 0.08)
		theme.Text = game.theme
		theme.TextColor3 = Color3.fromRGB(180, 180, 200)
		theme.TextScaled = true
		theme.Font = Enum.Font.GothamBold
		theme.ZIndex = 104
		theme.Parent = cell

		local blurb = Instance.new("TextLabel")
		blurb.BackgroundTransparency = 1
		blurb.Position = UDim2.fromScale(0.06, 0.4)
		blurb.Size = UDim2.fromScale(0.88, 0.55)
		blurb.Text = game.blurb
		blurb.TextColor3 = Color3.fromRGB(220, 220, 235)
		blurb.TextScaled = true
		blurb.TextWrapped = true
		blurb.Font = Enum.Font.Gotham
		blurb.TextXAlignment = Enum.TextXAlignment.Left
		blurb.TextYAlignment = Enum.TextYAlignment.Top
		blurb.ZIndex = 104
		blurb.Parent = cell
	end

	-- "How to start" block. Lifted higher than before so the LET'S GO button
	-- has clear room below the body copy on every screen size — previously
	-- the button used a fixed 56px offset that ended up overlapping howBody
	-- on shorter cards (mobile).
	local howTitle = Instance.new("TextLabel")
	howTitle.BackgroundTransparency = 1
	howTitle.Position = UDim2.fromScale(0.06, 0.65)
	howTitle.Size = UDim2.fromScale(0.88, 0.05)
	howTitle.Text = "HOW TO START"
	howTitle.TextColor3 = TITLE_ACCENT
	howTitle.TextScaled = true
	howTitle.Font = Enum.Font.LuckiestGuy
	howTitle.TextXAlignment = Enum.TextXAlignment.Left
	howTitle.ZIndex = 102
	howTitle.Parent = card

	local howBody = Instance.new("TextLabel")
	howBody.BackgroundTransparency = 1
	howBody.Position = UDim2.fromScale(0.06, 0.71)
	howBody.Size = UDim2.fromScale(0.88, 0.12)
	howBody.Text =
		"Walk up to any portal arch and press [E] to queue. Bring friends. Open the chat, /invite their name, or just have them stand on the same arch. Once everyone's in, a 5s tutorial plays and the match begins."
	howBody.TextColor3 = Color3.fromRGB(220, 220, 235)
	howBody.TextScaled = true
	howBody.TextWrapped = true
	howBody.Font = Enum.Font.Gotham
	howBody.TextXAlignment = Enum.TextXAlignment.Left
	howBody.TextYAlignment = Enum.TextYAlignment.Top
	howBody.ZIndex = 102
	howBody.Parent = card

	-- Big PLAY button. Anchored from the TOP of the button at scale-Y 0.85
	-- with scale-Y height so it grows with the card instead of clobbering
	-- copy on shorter screens. Width stays fixed in offset for a snappy CTA.
	local playBtn = Instance.new("TextButton")
	playBtn.AnchorPoint = Vector2.new(0.5, 0)
	playBtn.Position = UDim2.fromScale(0.5, 0.85)
	playBtn.Size = UDim2.new(0, 220, 0.075, 0)
	playBtn.Text = "LET'S GO"
	playBtn.TextColor3 = Color3.fromRGB(20, 18, 30)
	playBtn.BackgroundColor3 = TITLE_ACCENT
	playBtn.BorderSizePixel = 0
	playBtn.Font = Enum.Font.LuckiestGuy
	playBtn.TextScaled = true
	playBtn.AutoButtonColor = true
	playBtn.ZIndex = 103
	playBtn.Parent = card
	makeCorner(playBtn, 12)
	makeStroke(playBtn, Color3.fromRGB(255, 255, 255), 2)
	self._playBtn = playBtn

	-- Auto-dismiss countdown label (small, subtle, bottom-left of card).
	local autoLabel = Instance.new("TextLabel")
	autoLabel.AnchorPoint = Vector2.new(0, 1)
	autoLabel.Position = UDim2.fromScale(0.05, 0.97)
	autoLabel.Size = UDim2.fromScale(0.4, 0.03)
	autoLabel.BackgroundTransparency = 1
	autoLabel.Text = ""
	autoLabel.TextColor3 = Color3.fromRGB(150, 150, 170)
	autoLabel.TextScaled = true
	autoLabel.Font = Enum.Font.Gotham
	autoLabel.TextXAlignment = Enum.TextXAlignment.Left
	autoLabel.ZIndex = 102
	autoLabel.Parent = card
	self._autoLabel = autoLabel
end

function WelcomeController:_dismiss()
	if self._dismissed then
		return
	end
	self._dismissed = true
	if not self._gui then
		return
	end
	-- Quick fade then destroy so the lobby reveals smoothly.
	if self._backdrop then
		TweenService:Create(self._backdrop, TweenInfo.new(0.4), { BackgroundTransparency = 1 }):Play()
	end
	task.delay(0.45, function()
		if self._gui then
			self._gui:Destroy()
			self._gui = nil
		end
	end)
end

function WelcomeController:start()
	self:_buildUI()

	if self._playBtn then
		self._playBtn.Activated:Connect(function()
			self:_dismiss()
		end)
	end

	-- Allow E (or Return) to dismiss too — players who have seen the screen
	-- before don't have to chase the button.
	UserInputService.InputBegan:Connect(function(input, processed)
		if processed or self._dismissed then
			return
		end
		if
			input.KeyCode == Enum.KeyCode.E
			or input.KeyCode == Enum.KeyCode.Return
			or input.KeyCode == Enum.KeyCode.Space
		then
			self:_dismiss()
		end
	end)

	-- Auto-dismiss timer with a visible countdown so the player knows it's
	-- not blocking them forever.
	task.spawn(function()
		local remaining = AUTO_DISMISS_SECONDS
		while remaining > 0 and not self._dismissed do
			if self._autoLabel then
				self._autoLabel.Text = string.format("auto-skip in %ds  ·  press [E] or LET'S GO", remaining)
			end
			task.wait(1)
			remaining -= 1
		end
		self:_dismiss()
	end)
end

return WelcomeController
