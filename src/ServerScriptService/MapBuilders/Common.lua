--!strict
-- Reusable part-builder helpers. Every map builder calls into these.

local Common = {}

function Common.newPart(props: { [string]: any }): BasePart
	local className = props.ClassName or "Part"
	local part = Instance.new(className) :: BasePart
	for k, v in props do
		if k == "ClassName" or k == "Parent" then
			continue
		end
		(part :: any)[k] = v
	end
	if props.Parent then
		part.Parent = props.Parent
	end
	return part
end

function Common.newSurfaceLabel(parent: BasePart, text: string, face: Enum.NormalId, color: Color3?)
	local sg = Instance.new("SurfaceGui")
	sg.Face = face
	sg.LightInfluence = 0
	sg.PixelsPerStud = 50
	sg.Parent = parent

	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Text = text
	label.TextColor3 = color or Color3.fromRGB(255, 255, 255)
	label.TextScaled = true
	label.Font = Enum.Font.LuckiestGuy
	label.TextStrokeTransparency = 0
	label.TextStrokeColor3 = Color3.fromRGB(0, 0, 0)
	label.Parent = sg
	return label
end

function Common.newBillboard(adornee: BasePart, text: string, size: UDim2?, height: number?)
	local bg = Instance.new("BillboardGui")
	bg.Adornee = adornee
	bg.Size = size or UDim2.new(0, 240, 0, 60)
	bg.AlwaysOnTop = true
	-- Cull labels at zone boundaries so the lobby's text doesn't bleed into
	-- Block Party's view (zones are ~2000 studs apart; 650 keeps a single
	-- zone fully visible with a healthy margin to the next).
	bg.MaxDistance = 650
	bg.StudsOffsetWorldSpace = Vector3.new(0, height or 4, 0)
	bg.Parent = adornee

	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Text = text
	label.TextColor3 = Color3.fromRGB(255, 255, 255)
	label.TextScaled = true
	label.Font = Enum.Font.LuckiestGuy
	label.TextStrokeTransparency = 0
	label.TextStrokeColor3 = Color3.fromRGB(0, 0, 0)
	label.Parent = bg
	return label
end

function Common.attribute(part: Instance, key: string, value: any)
	part:SetAttribute(key, value)
end

function Common.makePlatform(
	parent: Instance,
	cf: CFrame,
	size: Vector3,
	color: Color3,
	material: Enum.Material?
): Part
	local p = Common.newPart({
		Name = "Platform",
		Size = size,
		CFrame = cf,
		Anchored = true,
		Material = material or Enum.Material.Plastic,
		Color = color,
		TopSurface = Enum.SurfaceType.Smooth,
		BottomSurface = Enum.SurfaceType.Smooth,
		Parent = parent,
	}) :: Part
	return p
end

function Common.makeColumn(
	parent: Instance,
	cf: CFrame,
	height: number,
	thickness: number,
	color: Color3
): Part
	return Common.makePlatform(
		parent,
		cf,
		Vector3.new(thickness, height, thickness),
		color,
		Enum.Material.Slate
	)
end

function Common.makeArch(
	parent: Instance,
	basePos: Vector3,
	width: number,
	height: number,
	color: Color3,
	mapId: string
)
	local archFolder = Instance.new("Folder")
	archFolder.Name = "Arch_" .. mapId
	archFolder.Parent = parent

	local pillarSize = 2
	local left = Common.makeColumn(
		archFolder,
		CFrame.new(basePos + Vector3.new(-width / 2, height / 2, 0)),
		height,
		pillarSize,
		color
	)
	local right = Common.makeColumn(
		archFolder,
		CFrame.new(basePos + Vector3.new(width / 2, height / 2, 0)),
		height,
		pillarSize,
		color
	)
	local top = Common.makePlatform(
		archFolder,
		CFrame.new(basePos + Vector3.new(0, height + 1, 0)),
		Vector3.new(width + 2, 2, 4),
		color,
		Enum.Material.Slate
	)
	return archFolder, left, right, top
end

return Common
