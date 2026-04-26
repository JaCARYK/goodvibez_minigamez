--!strict
-- PartyController — hub-side party widget.
--
-- Renders a top-left member list with leader crown + per-member kick buttons,
-- an "INVITE" button that fetches nearby players from the server and lists
-- them as clickable rows, and a "LEAVE" button. Inbound invites and other
-- party toasts surface as a stacked notification column on the right side.
--
-- The widget hides during a match so it doesn't compete with the match HUD.

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))
local Maps = require(Shared:WaitForChild("Constants"):WaitForChild("Maps"))

local PartyController = {}
PartyController.__index = PartyController

local localPlayer = Players.LocalPlayer

local PANEL_BG = Color3.fromRGB(20, 18, 32)
local ACCENT = Color3.fromRGB(255, 220, 80)
local LEADER_GOLD = Color3.fromRGB(255, 200, 60)
local TEXT_DIM = Color3.fromRGB(180, 180, 200)

function PartyController.new()
	local self = setmetatable({}, PartyController)
	self._snapshot = nil :: any -- { leaderId, members } from server, nil = solo
	self._inMatch = false
	self._toasts = {} :: { Frame }
	self:_buildUI()
	return self
end

local function styleButton(btn: TextButton, accent: Color3)
	btn.BackgroundColor3 = PANEL_BG
	btn.BorderSizePixel = 0
	btn.AutoButtonColor = false
	btn.TextColor3 = accent
	btn.Font = Enum.Font.LuckiestGuy
	btn.TextScaled = true
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = btn
	local stroke = Instance.new("UIStroke")
	stroke.Color = accent
	stroke.Thickness = 2
	stroke.Parent = btn
	btn.MouseEnter:Connect(function()
		btn.BackgroundColor3 = Color3.fromRGB(36, 32, 50)
	end)
	btn.MouseLeave:Connect(function()
		btn.BackgroundColor3 = PANEL_BG
	end)
end

function PartyController:_buildUI()
	local gui = Instance.new("ScreenGui")
	gui.Name = "TouchgrassParty"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 7
	gui.Parent = localPlayer:WaitForChild("PlayerGui")
	self._gui = gui

	-- ── Party panel (top-left) ─────────────────────────────────────────────
	local panel = Instance.new("Frame")
	panel.Name = "PartyPanel"
	panel.AnchorPoint = Vector2.new(0, 0)
	panel.Position = UDim2.fromScale(0.012, 0.13)
	panel.Size = UDim2.fromScale(0.18, 0.24)
	panel.BackgroundColor3 = PANEL_BG
	panel.BackgroundTransparency = 0.18
	panel.BorderSizePixel = 0
	panel.ZIndex = 5
	panel.Parent = gui
	local pCorner = Instance.new("UICorner")
	pCorner.CornerRadius = UDim.new(0, 10)
	pCorner.Parent = panel
	local pStroke = Instance.new("UIStroke")
	pStroke.Color = ACCENT
	pStroke.Thickness = 2
	pStroke.Parent = panel
	self._panel = panel

	local header = Instance.new("TextLabel")
	header.BackgroundTransparency = 1
	header.Position = UDim2.fromScale(0, 0)
	header.Size = UDim2.fromScale(1, 0.16)
	header.Text = "PARTY"
	header.TextColor3 = ACCENT
	header.TextScaled = true
	header.Font = Enum.Font.LuckiestGuy
	header.ZIndex = 6
	header.Parent = panel

	local memberList = Instance.new("Frame")
	memberList.BackgroundTransparency = 1
	memberList.Position = UDim2.fromScale(0.04, 0.18)
	memberList.Size = UDim2.fromScale(0.92, 0.6)
	memberList.ZIndex = 6
	memberList.Parent = panel
	local mlLayout = Instance.new("UIListLayout")
	mlLayout.FillDirection = Enum.FillDirection.Vertical
	mlLayout.SortOrder = Enum.SortOrder.LayoutOrder
	mlLayout.Padding = UDim.new(0, 4)
	mlLayout.Parent = memberList
	self._memberList = memberList

	local btnRow = Instance.new("Frame")
	btnRow.BackgroundTransparency = 1
	btnRow.Position = UDim2.fromScale(0.04, 0.8)
	btnRow.Size = UDim2.fromScale(0.92, 0.16)
	btnRow.ZIndex = 6
	btnRow.Parent = panel

	local inviteBtn = Instance.new("TextButton")
	inviteBtn.AnchorPoint = Vector2.new(0, 0.5)
	inviteBtn.Position = UDim2.fromScale(0, 0.5)
	inviteBtn.Size = UDim2.fromScale(0.62, 1)
	inviteBtn.Text = "INVITE"
	inviteBtn.ZIndex = 7
	inviteBtn.Parent = btnRow
	styleButton(inviteBtn, ACCENT)
	inviteBtn.Activated:Connect(function()
		self:_openInvitePicker()
	end)
	self._inviteBtn = inviteBtn

	local leaveBtn = Instance.new("TextButton")
	leaveBtn.AnchorPoint = Vector2.new(1, 0.5)
	leaveBtn.Position = UDim2.fromScale(1, 0.5)
	leaveBtn.Size = UDim2.fromScale(0.34, 1)
	leaveBtn.Text = "LEAVE"
	leaveBtn.ZIndex = 7
	leaveBtn.Parent = btnRow
	styleButton(leaveBtn, Color3.fromRGB(255, 120, 120))
	leaveBtn.Activated:Connect(function()
		Remotes.event("PartyLeave"):FireServer()
	end)
	self._leaveBtn = leaveBtn

	-- ── Toast column (top-right) ───────────────────────────────────────────
	local toastCol = Instance.new("Frame")
	toastCol.Name = "ToastColumn"
	toastCol.AnchorPoint = Vector2.new(1, 0)
	toastCol.Position = UDim2.fromScale(0.988, 0.13)
	toastCol.Size = UDim2.fromScale(0.22, 0.5)
	toastCol.BackgroundTransparency = 1
	toastCol.ZIndex = 5
	toastCol.Parent = gui
	local tcLayout = Instance.new("UIListLayout")
	tcLayout.FillDirection = Enum.FillDirection.Vertical
	tcLayout.SortOrder = Enum.SortOrder.LayoutOrder
	tcLayout.Padding = UDim.new(0, 8)
	tcLayout.HorizontalAlignment = Enum.HorizontalAlignment.Right
	tcLayout.Parent = toastCol
	self._toastCol = toastCol

	-- ── Invite picker (modal, hidden until INVITE is clicked) ──────────────
	local picker = Instance.new("Frame")
	picker.Name = "InvitePicker"
	picker.AnchorPoint = Vector2.new(0.5, 0.5)
	picker.Position = UDim2.fromScale(0.5, 0.5)
	picker.Size = UDim2.fromScale(0.32, 0.46)
	picker.BackgroundColor3 = PANEL_BG
	picker.BackgroundTransparency = 0.05
	picker.BorderSizePixel = 0
	picker.Visible = false
	picker.ZIndex = 30
	picker.Parent = gui
	local pkCorner = Instance.new("UICorner")
	pkCorner.CornerRadius = UDim.new(0, 12)
	pkCorner.Parent = picker
	local pkStroke = Instance.new("UIStroke")
	pkStroke.Color = ACCENT
	pkStroke.Thickness = 2
	pkStroke.Parent = picker

	local pkHeader = Instance.new("TextLabel")
	pkHeader.BackgroundTransparency = 1
	pkHeader.Position = UDim2.fromScale(0.05, 0.04)
	pkHeader.Size = UDim2.fromScale(0.9, 0.12)
	pkHeader.Text = "INVITE A FRIEND"
	pkHeader.TextColor3 = ACCENT
	pkHeader.TextScaled = true
	pkHeader.Font = Enum.Font.LuckiestGuy
	pkHeader.ZIndex = 31
	pkHeader.Parent = picker

	local pkSub = Instance.new("TextLabel")
	pkSub.BackgroundTransparency = 1
	pkSub.Position = UDim2.fromScale(0.05, 0.16)
	pkSub.Size = UDim2.fromScale(0.9, 0.06)
	pkSub.Text = "Players nearby in the hub"
	pkSub.TextColor3 = TEXT_DIM
	pkSub.TextScaled = true
	pkSub.Font = Enum.Font.GothamBold
	pkSub.ZIndex = 31
	pkSub.Parent = picker

	local pkScroll = Instance.new("ScrollingFrame")
	pkScroll.Position = UDim2.fromScale(0.05, 0.24)
	pkScroll.Size = UDim2.fromScale(0.9, 0.62)
	pkScroll.BackgroundTransparency = 1
	pkScroll.BorderSizePixel = 0
	pkScroll.CanvasSize = UDim2.new()
	pkScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	pkScroll.ScrollBarThickness = 4
	pkScroll.ScrollBarImageColor3 = ACCENT
	pkScroll.ZIndex = 31
	pkScroll.Parent = picker
	local pkLayout = Instance.new("UIListLayout")
	pkLayout.FillDirection = Enum.FillDirection.Vertical
	pkLayout.SortOrder = Enum.SortOrder.LayoutOrder
	pkLayout.Padding = UDim.new(0, 6)
	pkLayout.Parent = pkScroll
	self._pickerScroll = pkScroll

	local pkClose = Instance.new("TextButton")
	pkClose.AnchorPoint = Vector2.new(0.5, 1)
	pkClose.Position = UDim2.fromScale(0.5, 0.96)
	pkClose.Size = UDim2.fromScale(0.4, 0.08)
	pkClose.Text = "CLOSE"
	pkClose.ZIndex = 31
	pkClose.Parent = picker
	styleButton(pkClose, TEXT_DIM)
	pkClose.Activated:Connect(function()
		picker.Visible = false
	end)
	self._picker = picker

	-- ── Suggestion modal (active when a party member proposes a map) ───────
	local suggestion = Instance.new("Frame")
	suggestion.Name = "SuggestionModal"
	suggestion.AnchorPoint = Vector2.new(0.5, 1)
	suggestion.Position = UDim2.fromScale(0.5, 0.92)
	suggestion.Size = UDim2.fromScale(0.42, 0.22)
	suggestion.BackgroundColor3 = PANEL_BG
	suggestion.BackgroundTransparency = 0.05
	suggestion.BorderSizePixel = 0
	suggestion.Visible = false
	suggestion.ZIndex = 25
	suggestion.Parent = gui
	local sCorner = Instance.new("UICorner")
	sCorner.CornerRadius = UDim.new(0, 14)
	sCorner.Parent = suggestion
	local sStroke = Instance.new("UIStroke")
	sStroke.Color = ACCENT
	sStroke.Thickness = 3
	sStroke.Parent = suggestion

	local sHeader = Instance.new("TextLabel")
	sHeader.BackgroundTransparency = 1
	sHeader.Position = UDim2.fromScale(0.04, 0.06)
	sHeader.Size = UDim2.fromScale(0.92, 0.22)
	sHeader.Text = ""
	sHeader.TextColor3 = ACCENT
	sHeader.TextScaled = true
	sHeader.Font = Enum.Font.LuckiestGuy
	sHeader.TextWrapped = true
	sHeader.ZIndex = 26
	sHeader.Parent = suggestion

	local sMembers = Instance.new("Frame")
	sMembers.BackgroundTransparency = 1
	sMembers.Position = UDim2.fromScale(0.04, 0.32)
	sMembers.Size = UDim2.fromScale(0.92, 0.4)
	sMembers.ZIndex = 26
	sMembers.Parent = suggestion
	local smLayout = Instance.new("UIListLayout")
	smLayout.FillDirection = Enum.FillDirection.Horizontal
	smLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	smLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	smLayout.Padding = UDim.new(0, 12)
	smLayout.Parent = sMembers

	local sButtonRow = Instance.new("Frame")
	sButtonRow.BackgroundTransparency = 1
	sButtonRow.AnchorPoint = Vector2.new(0.5, 1)
	sButtonRow.Position = UDim2.fromScale(0.5, 0.96)
	sButtonRow.Size = UDim2.fromScale(0.92, 0.22)
	sButtonRow.ZIndex = 26
	sButtonRow.Parent = suggestion

	local sReady = Instance.new("TextButton")
	sReady.AnchorPoint = Vector2.new(0, 0.5)
	sReady.Position = UDim2.fromScale(0, 0.5)
	sReady.Size = UDim2.fromScale(0.48, 1)
	sReady.Text = "READY"
	sReady.ZIndex = 27
	styleButton(sReady, Color3.fromRGB(120, 230, 130))
	sReady.Parent = sButtonRow
	sReady.Activated:Connect(function()
		Remotes.event("SuggestionRespond"):FireServer(true)
	end)

	local sDecline = Instance.new("TextButton")
	sDecline.AnchorPoint = Vector2.new(1, 0.5)
	sDecline.Position = UDim2.fromScale(1, 0.5)
	sDecline.Size = UDim2.fromScale(0.48, 1)
	sDecline.Text = "DECLINE"
	sDecline.ZIndex = 27
	styleButton(sDecline, Color3.fromRGB(230, 130, 130))
	sDecline.Parent = sButtonRow
	sDecline.Activated:Connect(function()
		Remotes.event("SuggestionRespond"):FireServer(false)
	end)

	self._suggestion = suggestion
	self._sHeader = sHeader
	self._sMembers = sMembers
	self._sReady = sReady
	self._sDecline = sDecline
end

function PartyController:start()
	Remotes.event("PartyUpdated").OnClientEvent:Connect(function(snapshot)
		self._snapshot = snapshot
		self:_renderMembers()
	end)
	Remotes.event("PartyToast").OnClientEvent:Connect(function(payload)
		self:_pushToast(payload)
	end)
	Remotes.event("PartySuggestion").OnClientEvent:Connect(function(payload)
		self:_onSuggestion(payload)
	end)
	Remotes.event("MatchStart").OnClientEvent:Connect(function()
		self._inMatch = true
		self:_setHubVisibility(false)
		self._suggestion.Visible = false
	end)
	Remotes.event("MatchEnd").OnClientEvent:Connect(function()
		self._inMatch = false
		self:_setHubVisibility(true)
	end)
	-- Render the solo state right away so the panel isn't empty at boot.
	self:_renderMembers()
end

function PartyController:_onSuggestion(payload)
	if payload.cancelled then
		self._suggestion.Visible = false
		return
	end
	-- Find the suggester's display name from the members list.
	local suggesterName = "?"
	local localReady = false
	for _, m in payload.members or {} do
		if m.userId == payload.suggesterId then
			suggesterName = m.displayName
		end
		if m.userId == localPlayer.UserId then
			localReady = m.ready == true
		end
	end
	local meta = Maps.META[payload.mapId]
	local mapTitle = meta and meta.title or tostring(payload.mapId)
	self._sHeader.Text = string.format("%s WANTS TO PLAY  ·  %s", string.upper(suggesterName), mapTitle)

	-- Render member ready dots.
	for _, child in self._sMembers:GetChildren() do
		if child:IsA("Frame") or child:IsA("TextLabel") then
			child:Destroy()
		end
	end
	for i, m in payload.members or {} do
		local cell = Instance.new("Frame")
		cell.Size = UDim2.fromOffset(110, 30)
		cell.BackgroundTransparency = 1
		cell.LayoutOrder = i
		cell.ZIndex = 27
		cell.Parent = self._sMembers

		local dot = Instance.new("TextLabel")
		dot.BackgroundTransparency = 1
		dot.Position = UDim2.new(0, 0, 0, 0)
		dot.Size = UDim2.new(0, 24, 1, 0)
		dot.Text = m.ready and "●" or "○"
		dot.TextColor3 = m.ready and Color3.fromRGB(120, 230, 130) or Color3.fromRGB(140, 140, 160)
		dot.TextScaled = true
		dot.Font = Enum.Font.LuckiestGuy
		dot.ZIndex = 28
		dot.Parent = cell

		local nameLbl = Instance.new("TextLabel")
		nameLbl.BackgroundTransparency = 1
		nameLbl.Position = UDim2.new(0, 28, 0, 0)
		nameLbl.Size = UDim2.new(1, -28, 1, 0)
		nameLbl.TextXAlignment = Enum.TextXAlignment.Left
		nameLbl.Text = m.displayName
		nameLbl.TextColor3 = m.userId == localPlayer.UserId and ACCENT or Color3.fromRGB(220, 220, 235)
		nameLbl.TextScaled = true
		nameLbl.Font = Enum.Font.GothamBold
		nameLbl.ZIndex = 28
		nameLbl.Parent = cell
	end

	-- Disable READY if local player is already ready (visual only).
	self._sReady.Text = localReady and "READY ✓" or "READY"
	self._sReady.AutoButtonColor = not localReady
	self._suggestion.Visible = true
end

function PartyController:_setHubVisibility(visible: boolean)
	self._panel.Visible = visible
	self._toastCol.Visible = visible
	if not visible then
		self._picker.Visible = false
	end
end

function PartyController:_renderMembers()
	for _, child in self._memberList:GetChildren() do
		if child:IsA("Frame") or child:IsA("TextLabel") then
			child:Destroy()
		end
	end

	local snap = self._snapshot
	local members = snap and snap.members
		or {
			{
				userId = localPlayer.UserId,
				name = localPlayer.Name,
				displayName = localPlayer.DisplayName,
			},
		}
	local leaderId = snap and snap.leaderId or localPlayer.UserId
	local localIsLeader = leaderId == localPlayer.UserId
	local inActualParty = #members > 1

	for i, m in members do
		local row = Instance.new("Frame")
		row.BackgroundTransparency = 1
		row.Size = UDim2.new(1, 0, 0, 24)
		row.LayoutOrder = i
		row.ZIndex = 6
		row.Parent = self._memberList

		local crown = Instance.new("TextLabel")
		crown.BackgroundTransparency = 1
		crown.Size = UDim2.new(0, 22, 1, 0)
		crown.Text = m.userId == leaderId and "★" or "·"
		crown.TextColor3 = m.userId == leaderId and LEADER_GOLD or TEXT_DIM
		crown.TextScaled = true
		crown.Font = Enum.Font.LuckiestGuy
		crown.ZIndex = 7
		crown.Parent = row

		local nameLbl = Instance.new("TextLabel")
		nameLbl.BackgroundTransparency = 1
		nameLbl.Position = UDim2.new(0, 26, 0, 0)
		nameLbl.Size = UDim2.new(1, -52, 1, 0)
		nameLbl.TextXAlignment = Enum.TextXAlignment.Left
		nameLbl.Text = m.displayName
		nameLbl.TextColor3 = m.userId == localPlayer.UserId and ACCENT or Color3.fromRGB(230, 230, 240)
		nameLbl.TextScaled = true
		nameLbl.Font = Enum.Font.GothamBold
		nameLbl.ZIndex = 7
		nameLbl.Parent = row

		-- Kick X — only the leader sees these, only on non-self entries.
		if localIsLeader and inActualParty and m.userId ~= localPlayer.UserId then
			local kick = Instance.new("TextButton")
			kick.AnchorPoint = Vector2.new(1, 0.5)
			kick.Position = UDim2.new(1, 0, 0.5, 0)
			kick.Size = UDim2.new(0, 22, 0, 22)
			kick.Text = "X"
			kick.BackgroundColor3 = Color3.fromRGB(60, 30, 40)
			kick.BorderSizePixel = 0
			kick.AutoButtonColor = true
			kick.TextColor3 = Color3.fromRGB(255, 130, 130)
			kick.Font = Enum.Font.LuckiestGuy
			kick.TextScaled = true
			kick.ZIndex = 8
			local kc = Instance.new("UICorner")
			kc.CornerRadius = UDim.new(0, 6)
			kc.Parent = kick
			kick.Parent = row
			kick.Activated:Connect(function()
				Remotes.event("PartyKick"):FireServer(m.userId)
			end)
		end
	end

	-- Buttons: hide LEAVE when solo (nothing to leave); hide INVITE if you're not leader.
	self._leaveBtn.Visible = inActualParty
	self._inviteBtn.Visible = localIsLeader
	if inActualParty then
		self._inviteBtn.Size = UDim2.fromScale(0.62, 1)
	else
		-- Solo: invite button takes the full row.
		self._inviteBtn.Size = UDim2.fromScale(1, 1)
		self._inviteBtn.Position = UDim2.fromScale(0, 0.5)
	end
end

function PartyController:_openInvitePicker()
	self._picker.Visible = true
	for _, child in self._pickerScroll:GetChildren() do
		if child:IsA("TextButton") or child:IsA("TextLabel") then
			child:Destroy()
		end
	end

	local loading = Instance.new("TextLabel")
	loading.BackgroundTransparency = 1
	loading.Size = UDim2.new(1, 0, 0, 32)
	loading.Text = "Searching..."
	loading.TextColor3 = TEXT_DIM
	loading.TextScaled = true
	loading.Font = Enum.Font.GothamBold
	loading.ZIndex = 31
	loading.Parent = self._pickerScroll

	task.spawn(function()
		local ok, result = pcall(function()
			return Remotes.func("GetNearbyPlayers"):InvokeServer()
		end)
		loading:Destroy()
		if not ok or typeof(result) ~= "table" or #result == 0 then
			local empty = Instance.new("TextLabel")
			empty.BackgroundTransparency = 1
			empty.Size = UDim2.new(1, 0, 0, 60)
			empty.Text = "Nobody nearby. Walk closer to a friend."
			empty.TextColor3 = TEXT_DIM
			empty.TextScaled = true
			empty.Font = Enum.Font.GothamBold
			empty.TextWrapped = true
			empty.ZIndex = 31
			empty.Parent = self._pickerScroll
			return
		end
		for _, entry in result do
			local row = Instance.new("TextButton")
			row.Size = UDim2.new(1, 0, 0, 36)
			row.Text = entry.displayName .. "  ·  invite"
			row.TextXAlignment = Enum.TextXAlignment.Left
			row.AutoButtonColor = false
			row.BackgroundColor3 = Color3.fromRGB(36, 32, 50)
			row.BorderSizePixel = 0
			row.TextColor3 = Color3.fromRGB(230, 230, 240)
			row.Font = Enum.Font.GothamBold
			row.TextScaled = true
			row.ZIndex = 31
			local rc = Instance.new("UICorner")
			rc.CornerRadius = UDim.new(0, 6)
			rc.Parent = row
			local rPad = Instance.new("UIPadding")
			rPad.PaddingLeft = UDim.new(0, 10)
			rPad.PaddingRight = UDim.new(0, 10)
			rPad.Parent = row
			row.Parent = self._pickerScroll
			row.Activated:Connect(function()
				Remotes.event("PartyInvite"):FireServer(entry.userId)
				self._picker.Visible = false
			end)
		end
	end)
end

local function buildToastFrame(): Frame
	local f = Instance.new("Frame")
	f.Size = UDim2.new(1, 0, 0, 70)
	f.BackgroundColor3 = PANEL_BG
	f.BackgroundTransparency = 0.1
	f.BorderSizePixel = 0
	f.ZIndex = 6
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, 8)
	c.Parent = f
	local s = Instance.new("UIStroke")
	s.Color = ACCENT
	s.Thickness = 2
	s.Parent = f
	return f
end

function PartyController:_pushToast(payload)
	local kind = payload.kind
	if kind == "INVITE" then
		self:_pushInviteToast(payload)
	elseif kind == "INVITE_SENT" then
		self:_pushTextToast(string.format("Invite sent to %s", tostring(payload.toName)), 4)
	elseif kind == "INVITE_DECLINED" then
		self:_pushTextToast(string.format("%s declined", tostring(payload.fromName)), 4)
	elseif kind == "TARGET_BUSY" then
		self:_pushTextToast(string.format("%s is already in a party", tostring(payload.toName)), 4)
	elseif kind == "PARTY_FULL" then
		self:_pushTextToast("Party is full", 4)
	elseif kind == "NOT_LEADER" then
		self:_pushTextToast("Only the leader can invite", 4)
	elseif kind == "QUEUED_BY_PARTY" then
		local meta = Maps.META[payload.mapId]
		local label = meta and meta.title or tostring(payload.mapId)
		self:_pushTextToast(string.format("%s queued you for %s", tostring(payload.fromName), label), 5)
	elseif kind == "PARTY_TOO_BIG" then
		local meta = Maps.META[payload.mapId]
		local label = meta and meta.title or tostring(payload.mapId)
		self:_pushTextToast(
			string.format("Party of %d too big for %s (max %d)", payload.partySize, label, payload.maxPlayers),
			5
		)
	elseif kind == "KICKED" then
		self:_pushTextToast(string.format("You were removed by %s", tostring(payload.fromName)), 5)
	elseif kind == "PARTY_ALREADY_PLAYED" then
		local meta = Maps.META[payload.mapId]
		local label = meta and meta.title or tostring(payload.mapId)
		self:_pushTextToast(
			string.format(
				"YOUR PARTY ALREADY PLAYED %s — try a different game first, then come back.",
				label
			),
			6
		)
	elseif kind == "NOT_ENOUGH_PLAYERS" then
		local meta = Maps.META[payload.mapId]
		local label = meta and meta.title or tostring(payload.mapId)
		self:_pushTextToast(string.format("Not enough players for %s", label), 4)
	elseif kind == "ADMIN" then
		-- Admin command echo (chat /end, /win, etc.). Length-aware lifetime so
		-- the multi-line /help block stays up long enough to read.
		local text = tostring(payload.text or "")
		local lifetime = (#text > 80) and 8 or 4
		self:_pushTextToast(text, lifetime)
	end
end

function PartyController:_pushTextToast(text: string, lifetime: number)
	local f = buildToastFrame()
	local t = Instance.new("TextLabel")
	t.BackgroundTransparency = 1
	t.Size = UDim2.fromScale(0.92, 1)
	t.Position = UDim2.fromScale(0.04, 0)
	t.Text = text
	t.TextColor3 = Color3.fromRGB(230, 230, 240)
	t.TextScaled = true
	t.TextWrapped = true
	t.Font = Enum.Font.GothamBold
	t.ZIndex = 7
	t.Parent = f
	f.LayoutOrder = os.clock() * 1000
	f.Parent = self._toastCol
	task.delay(lifetime, function()
		if f and f.Parent then
			TweenService:Create(f, TweenInfo.new(0.3), { BackgroundTransparency = 1 }):Play()
			task.delay(0.3, function()
				f:Destroy()
			end)
		end
	end)
end

function PartyController:_pushInviteToast(payload)
	local f = buildToastFrame()
	f.Size = UDim2.new(1, 0, 0, 110)
	f.LayoutOrder = os.clock() * 1000
	f.Parent = self._toastCol

	local title = Instance.new("TextLabel")
	title.BackgroundTransparency = 1
	title.Position = UDim2.fromScale(0.05, 0.05)
	title.Size = UDim2.fromScale(0.9, 0.3)
	title.Text = "PARTY INVITE"
	title.TextColor3 = ACCENT
	title.TextScaled = true
	title.Font = Enum.Font.LuckiestGuy
	title.ZIndex = 7
	title.Parent = f

	local from = Instance.new("TextLabel")
	from.BackgroundTransparency = 1
	from.Position = UDim2.fromScale(0.05, 0.32)
	from.Size = UDim2.fromScale(0.9, 0.25)
	from.Text = string.format("from %s", tostring(payload.fromName))
	from.TextColor3 = TEXT_DIM
	from.TextScaled = true
	from.Font = Enum.Font.GothamBold
	from.ZIndex = 7
	from.Parent = f

	local accept = Instance.new("TextButton")
	accept.Position = UDim2.fromScale(0.05, 0.6)
	accept.Size = UDim2.fromScale(0.42, 0.32)
	accept.Text = "ACCEPT"
	accept.ZIndex = 8
	styleButton(accept, Color3.fromRGB(120, 230, 130))
	accept.Parent = f

	local decline = Instance.new("TextButton")
	decline.Position = UDim2.fromScale(0.53, 0.6)
	decline.Size = UDim2.fromScale(0.42, 0.32)
	decline.Text = "DECLINE"
	decline.ZIndex = 8
	styleButton(decline, Color3.fromRGB(230, 130, 130))
	decline.Parent = f

	local ttl = payload.ttl or 30
	local resolved = false
	local function resolve(accept_: boolean)
		if resolved then
			return
		end
		resolved = true
		Remotes.event("PartyRespond"):FireServer(accept_)
		f:Destroy()
	end
	accept.Activated:Connect(function()
		resolve(true)
	end)
	decline.Activated:Connect(function()
		resolve(false)
	end)
	-- Auto-decline after TTL so the toast doesn't pile up forever.
	task.delay(ttl, function()
		if f and f.Parent then
			f:Destroy()
		end
	end)
end

return PartyController
