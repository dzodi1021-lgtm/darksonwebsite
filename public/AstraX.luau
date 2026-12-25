--[[
    AstraX UI Library
    Standalone, single-file, Fluent-style interface for Roblox.

    Load:
        local AstraX = loadstring(game:HttpGet("https://raw.githubusercontent.com/<user>/<repo>/main/public/AstraX.luau"))()

    Quick start:
        local win = AstraX:CreateWindow({ Title = "AstraX", Subtitle = "Driving Empire" })
        local tab = win:CreateTab({ Name = "Autofarms", SubTabs = { "Main", "Speed" } })
        tab:CreateSection("Appearance")
        tab:CreateToggle({ Name = "Show interface", Default = true, Callback = function(v) end })
]]

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local TextService = game:GetService("TextService")
local GuiService = game:GetService("GuiService")

local LocalPlayer = Players.LocalPlayer
local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
local IS_MOBILE = UserInputService.TouchEnabled and not UserInputService.MouseEnabled

local FONT = {
    regular = Enum.Font.BuilderSans,
    medium = Enum.Font.BuilderSansMedium,
    bold = Enum.Font.BuilderSansBold,
}

local DEFAULT_THEME = {
    base = Color3.fromRGB(18, 19, 22),
    side = Color3.fromRGB(23, 24, 28),
    panel = Color3.fromRGB(27, 29, 34),
    line = Color3.fromRGB(43, 46, 53),
    text = Color3.fromRGB(231, 233, 238),
    muted = Color3.fromRGB(151, 157, 170),
    blue = Color3.fromRGB(255, 255, 255),
    slider = Color3.fromRGB(255, 255, 255),
    track = Color3.fromRGB(51, 55, 64),
    header = Color3.fromRGB(28, 30, 35),
    selected = Color3.fromRGB(35, 42, 55),
    danger = Color3.fromRGB(235, 62, 70),
    dangerHover = Color3.fromRGB(255, 91, 98),
}

local TWEEN_ANIM = TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local TWEEN_OPEN = TweenInfo.new(0.42, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
local TWEEN_CLOSE = TweenInfo.new(0.32, Enum.EasingStyle.Quint, Enum.EasingDirection.In)

local AstraX = {}
AstraX.Flags = {}
AstraX.Theme = table.clone(DEFAULT_THEME)
AstraX.IsMobile = IS_MOBILE == true

local currentWindow = nil

-- Every pointer consumer (sliders, color picker, drag, resize, dismiss) shares
-- one coordinate space: the one GuiObject.AbsolutePosition uses. Live check on
-- desktop: InputObject.Position already has the topbar inset removed (it equals
-- PlayerGui Mouse.X/Y and AbsolutePosition), whereas GetMouseLocation() is in
-- screen space and needs the inset subtracted.
local function pointerPosition(input)
    local p = input and input.Position
    if p ~= nil then
        return Vector2.new(tonumber(p.X) or 0, tonumber(p.Y) or 0)
    end
    local ok, gml = pcall(function() return UserInputService:GetMouseLocation() end)
    if ok and gml ~= nil then
        local x, y = tonumber(gml.X) or 0, tonumber(gml.Y) or 0
        local okInset, inset = pcall(function() return GuiService:GetGuiInset() end)
        if okInset and inset ~= nil then
            x = x - (tonumber(inset.X) or 0)
            y = y - (tonumber(inset.Y) or 0)
        end
        return Vector2.new(x, y)
    end
    local mouse = LocalPlayer:GetMouse()
    return Vector2.new(tonumber(mouse.X) or 0, tonumber(mouse.Y) or 0)
end

-- ---------------------------------------------------------------------------
-- Instance helpers
-- ---------------------------------------------------------------------------

local function anim(obj, props)
    TweenService:Create(obj, TWEEN_ANIM, props):Play()
end

local function round(obj, radius)
    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(0, radius)
    corner.Parent = obj
    return corner
end

local function box(name, parent, pos, size, color)
    local frame = Instance.new("Frame")
    frame.Name = name
    frame.Position = pos
    frame.Size = size
    frame.BackgroundColor3 = color
    frame.BorderSizePixel = 0
    frame.Parent = parent
    return frame
end

local function text(parent, str, pos, size, textSize, color, font)
    local label = Instance.new("TextLabel")
    label.BackgroundTransparency = 1
    label.Text = str
    label.Font = font or FONT.medium
    label.TextSize = textSize
    label.TextColor3 = color
    label.TextXAlignment = Enum.TextXAlignment.Left
    label.Position = pos
    label.Size = size
    label.Parent = parent
    return label
end

local function hit(parent, pos, size)
    local button = Instance.new("TextButton")
    button.Text = ""
    button.BackgroundTransparency = 1
    button.AutoButtonColor = false
    button.BorderSizePixel = 0
    button.Position = pos
    button.Size = size
    button.Parent = parent
    return button
end

local function createBag()
    local bag = { connections = {} }
    function bag:add(conn)
        if conn then table.insert(self.connections, conn) end
        return conn
    end
    function bag:clear()
        for _, conn in ipairs(self.connections) do
            pcall(function() conn:Disconnect() end)
        end
        table.clear(self.connections)
    end
    return bag
end

local function cleanupPrevious()
    local ok, env = pcall(function()
        if typeof(getgenv) == "function" then
            return getgenv()
        end
        return nil
    end)
    if ok and type(env) == "table" then
        local previous = env.__AstraXDestroy
        if type(previous) == "function" then
            pcall(previous)
        end
    end
end

local function registerDestroy(fn)
    local ok, env = pcall(function()
        if typeof(getgenv) == "function" then
            return getgenv()
        end
        return nil
    end)
    if ok and type(env) == "table" then
        env.__AstraXDestroy = fn
    end
end

local function clearDestroy(fn)
    local ok, env = pcall(function()
        if typeof(getgenv) == "function" then
            return getgenv()
        end
        return nil
    end)
    if ok and type(env) == "table" and env.__AstraXDestroy == fn then
        env.__AstraXDestroy = nil
    end
end

-- ---------------------------------------------------------------------------
-- Value helpers
-- ---------------------------------------------------------------------------

local function decimalsOf(step)
    local decimals = 0
    local scaled = step
    while decimals < 8 and math.abs(scaled - math.round(scaled)) > 1e-9 do
        scaled *= 10
        decimals += 1
    end
    return decimals
end

local function roundToStep(value, min, step)
    if step <= 0 then return value end
    local snapped = math.floor(value / step + 0.5) * step
    local mult = 10 ^ decimalsOf(step)
    snapped = math.round(snapped * mult) / mult
    if snapped < min then snapped = min end
    return snapped
end

-- ---------------------------------------------------------------------------
-- Window
-- ---------------------------------------------------------------------------

local function createWindow(opts)
    opts = type(opts) == "table" and opts or {}
    cleanupPrevious()
    for _, staleName in ipairs({ "AstraXUI", "AstraXArrowGui" }) do
        local stale = PlayerGui:FindFirstChild(staleName)
        if stale then stale:Destroy() end
    end

    local C = {}
    for key, value in pairs(DEFAULT_THEME) do C[key] = value end
    for key, value in pairs(AstraX.Theme) do
        if DEFAULT_THEME[key] ~= nil then C[key] = value end
    end
    if type(opts.Theme) == "table" then
        for key, value in pairs(opts.Theme) do
            if DEFAULT_THEME[key] ~= nil then C[key] = value end
        end
    end

    local title = tostring(opts.Title or "AstraX")
    local subtitle = tostring(opts.Subtitle or "")
    local defaultW = opts.Size and tonumber(opts.Size.X) or 720
    local defaultH = opts.Size and tonumber(opts.Size.Y) or 440
    local toggleKey = opts.Keybind
    if toggleKey == nil then toggleKey = Enum.KeyCode.LeftAlt end
    local resizable = opts.Resizable ~= false

    local minW = IS_MOBILE and 240 or math.min(500, defaultW)
    local minH = IS_MOBILE and 160 or math.min(300, defaultH)
    if not IS_MOBILE and type(opts.MinSize) == "table" then
        minW = math.min(tonumber(opts.MinSize.X) or minW, defaultW)
        minH = math.min(tonumber(opts.MinSize.Y) or minH, defaultH)
    end
    local COLUMN_COUNT = IS_MOBILE and 1 or 2

    local gui = Instance.new("ScreenGui")
    gui.Name = "AstraXUI"
    gui.ResetOnSpawn = false
    gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    gui.DisplayOrder = tonumber(opts.DisplayOrder) or 10
    gui.Parent = PlayerGui

    local win = box("Window", gui,
        opts.Position or UDim2.new(0.5, -defaultW / 2, 0.5, -defaultH / 2),
        UDim2.fromOffset(defaultW, defaultH), C.base)
    round(win, 7)
    local border = Instance.new("UIStroke")
    border.Color = C.line
    border.Parent = win

    -- Header -----------------------------------------------------------------
    local header = box("Header", win, UDim2.new(), UDim2.new(1, 0, 0, 42), C.header)
    round(header, 8)
    box("BrandRule", header, UDim2.fromOffset(14, 13), UDim2.fromOffset(2, 16), C.blue)
    local brandWidth = math.max(62, math.ceil(TextService:GetTextSize(title, 18, FONT.bold, Vector2.new(1000, 100)).X) + 2)
    text(header, title, UDim2.fromOffset(23, 0), UDim2.fromOffset(brandWidth, 41), 18, C.text, FONT.bold)
    local dividerX = 23 + brandWidth + 6
    box("BrandDivider", header, UDim2.fromOffset(dividerX, 14), UDim2.fromOffset(1, 14), C.track)
    local subtitleWidth = math.max(120, math.ceil(TextService:GetTextSize(subtitle ~= "" and subtitle or "M", 12, FONT.medium, Vector2.new(1000, 100)).X) + 4)
    local subtitleLabel = text(header, subtitle, UDim2.fromOffset(dividerX + 10, 0), UDim2.fromOffset(subtitleWidth, 41), 12, C.muted, FONT.medium)
    subtitleLabel.Name = "Subtitle"
    subtitleLabel.Visible = subtitle ~= ""
    box("Divider", win, UDim2.fromOffset(0, 42), UDim2.new(1, 0, 0, 1), C.line)

    -- Navigation -------------------------------------------------------------
    local side = box("Navigation", win, UDim2.fromOffset(0, 43), UDim2.new(0, 150, 1, -43), C.side)
    local navDivider = box("Divider", side, UDim2.new(1, -1, 0, 0), UDim2.new(0, 1, 1, 0), C.line)
    if not IS_MOBILE then
        text(side, "SETTINGS", UDim2.fromOffset(12, 8), UDim2.fromOffset(125, 20), 10, C.muted, FONT.medium)
    end
    local body = box("Pages", win, UDim2.fromOffset(151, 43), UDim2.new(1, -151, 1, -43), C.base)

    -- Session state ----------------------------------------------------------
    local tabs = {}
    local navButtons = {}
    local currentTab = nil
    local activeSlider = nil
    local activeColor = nil
    local drag = nil
    local sizing = nil
    local transitioning = false
    local destroyed = false
    local transitionToken = 0
    local setOpen, destroy, stopResize
    local savedPosition, savedSize, savedRotation
    local bag = createBag()

    local function safeCall(fn, ...)
        local ok, err = pcall(fn, ...)
        if not ok then
            warn("[AstraX] " .. tostring(err))
        end
    end

    local function defaultSub(tab)
        return tab.buildSub or tab.subs[1]
    end

    local function pickColumn(sub)
        local index = sub.nextCol
        sub.nextCol = (index % #sub.columns) + 1
        return sub.columns[index]
    end

    local function pickColumnAt(sub, wanted)
        local index = tonumber(wanted)
        if not index then return pickColumn(sub) end
        index = math.clamp(math.floor(index), 1, #sub.columns)
        return sub.columns[index]
    end

    local function createSectionCard(sub, name)
        local titled = name ~= nil and tostring(name) ~= ""
        local card = box(titled and tostring(name) or "Card", pickColumn(sub), UDim2.new(), UDim2.new(1, 0, 0, titled and 32 or 10), C.panel)
        round(card, 5)
        if titled then
            text(card, string.upper(tostring(name)), UDim2.fromOffset(10, 0), UDim2.new(1, -20, 0, 30), 12, C.text, FONT.bold)
            box("Line", card, UDim2.fromOffset(10, 29), UDim2.new(1, -20, 0, 1), C.line)
        end
        local top = titled and 32 or 10
        local section = { card = card, sub = sub, y = top, height = top }
        sub.section = section
        return section
    end

    local function nextRow(sub, height)
        local section = sub.section
        if not section then
            section = createSectionCard(sub, nil)
        end
        local row = box("Row", section.card, UDim2.fromOffset(10, section.y), UDim2.new(1, -20, 0, height), C.panel)
        section.y = section.y + height
        section.height = section.height + height
        section.card.Size = UDim2.new(1, 0, 0, section.height)
        return row
    end

    local DESC_SIZE = IS_MOBILE and 12 or 11
    local DESC_LINE = IS_MOBILE and 15 or 14
    local DESC_Y = IS_MOBILE and 22 or 19

    local function descriptionInfo(desc)
        if type(desc) ~= "string" or desc == "" then return nil, 0 end
        local measured = TextService:GetTextSize(desc, DESC_SIZE, FONT.regular, Vector2.new(IS_MOBILE and 150 or 210, 1000))
        local lines = math.clamp(math.ceil(measured.Y / DESC_LINE), 1, 8)
        return desc, lines * DESC_LINE
    end

    local function addDescription(row, desc, descH, rightPad, color, yOffset)
        if not desc then return end
        local label = text(row, desc, UDim2.fromOffset(0, DESC_Y + (yOffset or 0)), UDim2.new(1, -(rightPad or 4), 0, descH), DESC_SIZE, color or C.muted, FONT.regular)
        label.Name = "Description"
        label.TextWrapped = true
        label.TextYAlignment = Enum.TextYAlignment.Top
        label.TextTruncate = Enum.TextTruncate.AtEnd
    end

    -- Controls ---------------------------------------------------------------

    local themeHooks = {}
    local function accentLum(color)
        return color.R * 0.299 + color.G * 0.587 + color.B * 0.114
    end
    local function accentContrast(color)
        if accentLum(color) > 0.6 then return Color3.fromRGB(18, 19, 22) end
        return Color3.fromRGB(245, 246, 250)
    end
    local function accentHover(color, amount)
        local delta = tonumber(amount) or 0.12
        if accentLum(color) > 0.72 then
            return Color3.new(color.R * (1 - delta * 1.4), color.G * (1 - delta * 1.4), color.B * (1 - delta * 1.4))
        end
        return Color3.new(
            math.min(1, color.R + delta),
            math.min(1, color.G + delta),
            math.min(1, color.B + delta)
        )
    end

    local function addToggle(sub, opts2)
        local o = type(opts2) == "table" and opts2 or { Name = tostring(opts2) }
        local name = tostring(o.Name or "Toggle")
        local flag = o.Flag
        local listeners = {}
        if type(o.Callback) == "function" then table.insert(listeners, o.Callback) end
        local state = o.Default == true
        if flag and AstraX.Flags[flag] ~= nil then
            state = AstraX.Flags[flag] == true
        end
        if flag then AstraX.Flags[flag] = state end
        local desc, descH = descriptionInfo(o.Description)
        local warn = o.Warning == true or o.Danger == true
        local rowH = 28
        if desc then rowH = (IS_MOBILE and 30 or 26) + descH end
        if IS_MOBILE and rowH < 40 then rowH = 40 end
        local row = nextRow(sub, rowH)
        local swW, swH = IS_MOBILE and 44 or 30, IS_MOBILE and 24 or 16
        local rightPad = swW + 14
        text(row, name, UDim2.new(), UDim2.new(1, -rightPad, 0, 18), 13, warn and C.danger or C.text, FONT.medium)
        addDescription(row, desc, descH, rightPad, warn and C.danger or C.muted)
        local function onColor() return warn and C.danger or C.blue end
        local function offColor() return warn and Color3.new(0.34, 0.13, 0.15) or C.track end
        local swPos = IS_MOBILE and UDim2.new(1, -(swW + 1), 0.5, -swH / 2) or UDim2.new(1, -31, 0, 6)
        local sw = box("Switch", row, swPos, UDim2.fromOffset(swW, swH), state and onColor() or offColor())
        round(sw, swH / 2)
        local knobSize = swH - 6
        local knobOn = IS_MOBILE and (swW - knobSize - 3) or 16
        local knob = box("Knob", sw, UDim2.fromOffset(state and knobOn or 3, 3), UDim2.fromOffset(knobSize, knobSize), accentContrast(state and onColor() or offColor()))
        round(knob, knobSize / 2)

        local control = {}
        local function paintToggle()
            local track = state and onColor() or offColor()
            sw.BackgroundColor3 = track
            knob.BackgroundColor3 = accentContrast(track)
        end
        table.insert(themeHooks, paintToggle)
        local function fire()
            for _, fn in ipairs(listeners) do safeCall(fn, state) end
        end
        function control:Set(value, silent)
            local nextState = value == true
            if nextState == state then return self end
            state = nextState
            if flag then AstraX.Flags[flag] = state end
            anim(sw, { BackgroundColor3 = state and onColor() or offColor() })
            knob.BackgroundColor3 = accentContrast(state and onColor() or offColor())
            anim(knob, { Position = UDim2.fromOffset(state and knobOn or 3, 3) })
            if not silent then fire() end
            return self
        end
        function control:Get() return state end
        function control:OnChanged(fn)
            if type(fn) == "function" then table.insert(listeners, fn) end
            return self
        end
        function control:SetVisible(visible) row.Visible = visible == true; return self end
        local button = hit(row, UDim2.new(), UDim2.fromScale(1, 1))
        button.Activated:Connect(function() control:Set(not state) end)
        return control
    end

    local function addSlider(sub, opts2)
        local o = type(opts2) == "table" and opts2 or { Name = tostring(opts2) }
        local name = tostring(o.Name or "Slider")
        local flag = o.Flag
        local min = tonumber(o.Min) or 0
        local max = tonumber(o.Max) or 1
        if max <= min then max = min + 1 end
        local step = tonumber(o.Rounding) or 0
        local percent = o.Percentage
        if percent == nil then
            percent = (min == 0 and max == 1 and o.Suffix == nil and o.Format == nil)
        end
        local listeners = {}
        if type(o.Callback) == "function" then table.insert(listeners, o.Callback) end

        local function normalize(v)
            v = math.clamp(tonumber(v) or min, min, max)
            return roundToStep(v, min, step)
        end
        local function formatValue(v)
            if type(o.Format) == "function" then
                local ok, res = pcall(o.Format, v)
                if ok and res ~= nil then return tostring(res) end
            end
            if percent then
                return string.format("%d%%", math.floor(v * 100 + 0.5))
            end
            local out
            if math.abs(v - math.round(v)) < 1e-9 then
                out = tostring(math.round(v))
            else
                out = (string.format("%.2f", v):gsub("0+$", ""):gsub("%.$", ""))
            end
            return out .. (o.Suffix and tostring(o.Suffix) or "")
        end

        local value = normalize(flag and AstraX.Flags[flag] or o.Default or min)
        if flag then AstraX.Flags[flag] = value end

        local desc, descH = descriptionInfo(o.Description)
        local readW = IS_MOBILE and 52 or 40
        local trackY = desc and ((IS_MOBILE and 36 or 30) + descH) or (IS_MOBILE and 34 or 23)
        local row = nextRow(sub, trackY + (IS_MOBILE and 30 or 19))
        text(row, name, UDim2.new(), UDim2.new(1, -(readW + 2), 0, 18), 13, C.text, FONT.medium)
        addDescription(row, desc, descH, 4)
        local read = text(row, formatValue(value), UDim2.new(1, -readW, 0, 0), UDim2.fromOffset(readW, 18), IS_MOBILE and 13 or 11, C.muted, FONT.medium)
        read.TextXAlignment = Enum.TextXAlignment.Right

        local trackH = IS_MOBILE and 5 or 3
        local area = hit(row, UDim2.fromOffset(0, trackY - (IS_MOBILE and 11 or 5)), UDim2.new(1, 0, 0, IS_MOBILE and 34 or 22))
        local track = box("Track", area, UDim2.new(0, 0, 0.5, -trackH / 2), UDim2.new(1, 0, 0, trackH), C.track)
        round(track, trackH / 2)
        local fill = box("Fill", track, UDim2.new(), UDim2.fromScale(0, 1), C.slider)
        round(fill, trackH / 2)
        local thumbSize = IS_MOBILE and 18 or 10
        local thumb = box("Thumb", track, UDim2.new(0, 0, 0.5, 0), UDim2.fromOffset(thumbSize, thumbSize), C.text)
        thumb.AnchorPoint = Vector2.new(0.5, 0.5)
        round(thumb, thumbSize / 2)

        local function render()
            local ratio = (value - min) / (max - min)
            fill.Size = UDim2.fromScale(ratio, 1)
            thumb.Position = UDim2.new(ratio, 0, 0.5, 0)
            read.Text = formatValue(value)
        end
        render()

        local control = {}
        local function fire()
            for _, fn in ipairs(listeners) do safeCall(fn, value) end
        end
        function control:Set(v, silent)
            local nextValue = normalize(v)
            if nextValue == value then return self end
            value = nextValue
            if flag then AstraX.Flags[flag] = value end
            render()
            if not silent then fire() end
            return self
        end
        function control:Get() return value end
        function control:OnChanged(fn)
            if type(fn) == "function" then table.insert(listeners, fn) end
            return self
        end
        function control:SetVisible(visible) row.Visible = visible == true; return self end

        local function setFromX(x)
            local ratio = math.clamp((x - track.AbsolutePosition.X) / math.max(1, track.AbsoluteSize.X), 0, 1)
            control:Set(min + ratio * (max - min))
        end
        area.InputBegan:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                activeSlider = { input = input, setFromX = setFromX }
                setFromX(pointerPosition(input).X)
            end
        end)
        return control
    end

    local function addDropdown(sub, opts2)
        local o = type(opts2) == "table" and opts2 or { Name = tostring(opts2) }
        local name = tostring(o.Name or "Dropdown")
        local flag = o.Flag
        local options = {}
        if type(o.Options) == "table" then
            for _, option in ipairs(o.Options) do table.insert(options, tostring(option)) end
        end
        if #options == 0 then options = { "" } end
        local current = o.Default ~= nil and tostring(o.Default) or options[1]
        if flag and AstraX.Flags[flag] ~= nil then current = tostring(AstraX.Flags[flag]) end
        local valid = false
        for _, option in ipairs(options) do
            if option == current then valid = true break end
        end
        if not valid then current = options[1] end
        if flag then AstraX.Flags[flag] = current end
        local listeners = {}
        if type(o.Callback) == "function" then table.insert(listeners, o.Callback) end
        local function fire()
            for _, fn in ipairs(listeners) do safeCall(fn, current) end
        end

        local desc, descH = descriptionInfo(o.Description)
        local dropW, dropH = IS_MOBILE and 132 or 112, IS_MOBILE and 36 or 25
        local dropPad = dropW + 6
        local rowH = desc and (descH + 34) or 28
        if IS_MOBILE then rowH = desc and (descH + 46) or 42 end
        local row = nextRow(sub, rowH)
        text(row, name, UDim2.new(), UDim2.new(1, -dropPad, 0, 18), 13, C.text, FONT.medium)
        addDescription(row, desc, descH, dropPad)
        local trigPos = UDim2.new(1, -dropPad, 0, desc and (descH + (IS_MOBILE and 6 or 8)) or (IS_MOBILE and 3 or 1))
        local trigger = hit(row, trigPos, UDim2.fromOffset(dropW, dropH))
        trigger.BackgroundTransparency = 0
        trigger.BackgroundColor3 = C.track
        trigger.BorderSizePixel = 0
        round(trigger, 5)
        local chevW = IS_MOBILE and 22 or 14
        local caption = text(trigger, current, UDim2.fromOffset(IS_MOBILE and 10 or 8, 0), UDim2.new(1, -(chevW + 7), 1, 0), IS_MOBILE and 13 or 12, C.text, FONT.medium)
        local chevron = text(trigger, "▾", UDim2.new(1, -(chevW + 2), 0, 0), UDim2.fromOffset(chevW, dropH), IS_MOBILE and 15 or 13, C.muted, FONT.medium)
        chevron.TextXAlignment = Enum.TextXAlignment.Center

        local control = {}
        function control:Set(option, silent)
            option = tostring(option)
            local found = false
            for _, entry in ipairs(options) do
                if entry == option then found = true break end
            end
            if not found or option == current then return self end
            current = option
            if flag then AstraX.Flags[flag] = current end
            caption.Text = current
            if not silent then fire() end
            return self
        end
        function control:Get() return current end
        function control:OnChanged(fn)
            if type(fn) == "function" then table.insert(listeners, fn) end
            return self
        end
        function control:SetVisible(visible) row.Visible = visible == true; return self end

        trigger.Activated:Connect(function()
            local existing = gui:FindFirstChild("DropdownOverlay")
            if existing then existing:Destroy() end
            local overlay = box("DropdownOverlay", gui, UDim2.new(), UDim2.fromScale(1, 1), C.base)
            overlay.BackgroundTransparency = 1
            overlay.ZIndex = 80
            local outside = hit(overlay, UDim2.new(), UDim2.fromScale(1, 1))
            outside.ZIndex = 81
            outside.InputBegan:Connect(function(input)
                if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                    overlay:Destroy()
                end
            end)
            local anchor = trigger.AbsolutePosition - overlay.AbsolutePosition
            local overlayW, overlayH = overlay.AbsoluteSize.X, overlay.AbsoluteSize.Y
            local itemRow, itemH = IS_MOBILE and 42 or 28, IS_MOBILE and 38 or 26
            local itemText = IS_MOBILE and 14 or 12
            local triggerW = trigger.AbsoluteSize.X
            if triggerW < 60 then triggerW = dropW end
            local minPopupW = IS_MOBILE and 132 or 112
            local popupW = math.clamp(math.floor(triggerW), minPopupW, math.max(minPopupW, math.floor(overlayW) - 8))
            local fullHeight = #options * itemRow + 8
            local height = fullHeight
            local scrollable = false
            if overlayH > 60 then
                local maxHeight = math.min(IS_MOBILE and 300 or 196, math.max(84, overlayH - 16))
                if fullHeight > maxHeight then
                    height = maxHeight
                    scrollable = true
                end
            end
            -- Keep the option list inside the viewport on short screens (landscape phones).
            if overlayH > 20 and height > overlayH - 8 then height = overlayH - 8 end
            local x = math.clamp(anchor.X, 0, math.max(0, overlayW - popupW))
            local top = anchor.Y + trigger.AbsoluteSize.Y + 4
            if top + height > overlayH then
                local above = anchor.Y - height - 4
                top = above >= 0 and above or math.max(0, overlayH - height)
            end
            top = math.max(0, top)
            local popup = box("Options", overlay, UDim2.fromOffset(x, top), UDim2.fromOffset(popupW, height), C.header)
            popup.ZIndex = 82
            round(popup, 6)
            local edge = Instance.new("UIStroke")
            edge.Color = C.line
            edge.Parent = popup
            local listParent = popup
            if scrollable then
                local list = Instance.new("ScrollingFrame")
                list.Name = "List"
                list.BackgroundTransparency = 1
                list.BorderSizePixel = 0
                list.Position = UDim2.fromOffset(0, 4)
                list.Size = UDim2.new(1, 0, 1, -8)
                list.CanvasSize = UDim2.new(0, 0, 0, #options * itemRow)
                list.ScrollBarThickness = 3
                list.ScrollBarImageColor3 = C.blue
                list.ZIndex = 83
                list.Parent = popup
                listParent = list
            end
            for index, option in ipairs(options) do
                local item = Instance.new("TextButton")
                item.Name = option
                item.Text = "  " .. option
                item.Font = FONT.medium
                item.TextSize = itemText
                item.TextColor3 = option == current and C.text or C.muted
                item.BackgroundColor3 = option == current and C.selected or C.header
                item.BorderSizePixel = 0
                item.AutoButtonColor = false
                item.TextXAlignment = Enum.TextXAlignment.Left
                item.TextTruncate = Enum.TextTruncate.AtEnd
                item.Position = UDim2.fromOffset(4, (scrollable and 0 or 4) + (index - 1) * itemRow)
                item.Size = UDim2.new(1, -8, 0, itemH)
                item.ZIndex = 83
                item.Parent = listParent
                round(item, 4)
                item.MouseEnter:Connect(function()
                    item.BackgroundColor3 = C.selected
                    item.TextColor3 = C.text
                end)
                item.MouseLeave:Connect(function()
                    local selected = option == current
                    item.BackgroundColor3 = selected and C.selected or C.header
                    item.TextColor3 = selected and C.text or C.muted
                end)
                item.Activated:Connect(function()
                    control:Set(option)
                    overlay:Destroy()
                end)
            end
        end)
        return control
    end

    local function addButton(sub, opts2)
        local o = type(opts2) == "table" and opts2 or { Name = tostring(opts2) }
        local name = tostring(o.Name or "Button")
        local desc, descH = descriptionInfo(o.Description)
        local btnW, btnH = IS_MOBILE and 92 or 64, IS_MOBILE and 36 or 25
        local btnPad = btnW + 12
        local aligned = desc ~= nil
        local titleY, btnY, rowH
        if aligned then
            -- Key-cap button sits on the title line, not down beside the blurb.
            titleY = IS_MOBILE and 9 or 3
            btnY = 0
            rowH = (IS_MOBILE and 28 or 22) + descH + 8
        else
            titleY = 0
            btnY = IS_MOBILE and 3 or 1
            rowH = IS_MOBILE and 42 or 28
        end
        local row = nextRow(sub, rowH)
        text(row, name, UDim2.fromOffset(0, titleY), UDim2.new(1, -btnPad, 0, 18), 13, C.text, FONT.medium)
        addDescription(row, desc, descH, btnPad, nil, aligned and (IS_MOBILE and 6 or 3) or 0)
        local button = hit(row, UDim2.new(1, -(btnW + 6), 0, btnY), UDim2.fromOffset(btnW, btnH))
        button.Text = tostring(o.Text or "Run")
        button.Font = FONT.medium
        button.TextSize = IS_MOBILE and 13 or 12
        button.TextColor3 = C.text
        button.BackgroundTransparency = 0
        button.BackgroundColor3 = C.track
        button.BorderSizePixel = 0
        round(button, 5)
        button.MouseEnter:Connect(function() anim(button, { BackgroundColor3 = C.selected }) end)
        button.MouseLeave:Connect(function() anim(button, { BackgroundColor3 = C.track }) end)
        button.Activated:Connect(function()
            if type(o.Callback) == "function" then safeCall(o.Callback) end
        end)
        local control = {}
        function control:SetText(value) button.Text = tostring(value) end
        function control:SetVisible(visible) row.Visible = visible == true end
        function control:Destroy()
            if row and row.Parent then row:Destroy() end
        end
        return control
    end

    local function addActionRow(sub, opts2)
        local o = type(opts2) == "table" and opts2 or {}
        local name = tostring(o.Name or o.Title or "Row")
        local actions = type(o.Actions) == "table" and o.Actions or {}
        local row = nextRow(sub, IS_MOBILE and 42 or 30)
        local count = math.max(1, math.min(#actions, 2))
        local btnW = count == 2 and (IS_MOBILE and 68 or 64) or (IS_MOBILE and 92 or 88)
        local btnH = IS_MOBILE and 36 or 25
        local namePad = (btnW + 6) * count + 12
        local nameLabel = text(row, name, IS_MOBILE and UDim2.fromOffset(6, 11) or UDim2.fromOffset(6, 0), UDim2.new(1, -namePad, 0, 18), 13, C.text, FONT.medium)
        nameLabel.Name = "RowLabel"
        nameLabel.TextTruncate = Enum.TextTruncate.AtEnd
        local buttons = {}
        for index = 1, count do
            local action = type(actions[index]) == "table" and actions[index] or { Text = tostring(actions[index] or "Run") }
            local btn = hit(row, UDim2.new(1, -(btnW + 6) * (count - index + 1) - 2, 0, IS_MOBILE and 3 or 1), UDim2.fromOffset(btnW, btnH))
            btn.Name = "Action" .. tostring(index)
            btn.Text = tostring(action.Text or action.Title or "Run")
            btn.Font = FONT.medium
            btn.TextSize = IS_MOBILE and 13 or 12
            btn.TextColor3 = C.text
            btn.BackgroundColor3 = C.track
            btn.BackgroundTransparency = 0
            btn.BorderSizePixel = 0
            round(btn, 5)
            btn.MouseEnter:Connect(function() anim(btn, { BackgroundColor3 = C.selected }) end)
            btn.MouseLeave:Connect(function() anim(btn, { BackgroundColor3 = C.track }) end)
            btn.Activated:Connect(function()
                if type(action.Callback) == "function" then safeCall(action.Callback) end
            end)
            buttons[index] = btn
        end
        local control = {}
        function control:SetName(value) nameLabel.Text = tostring(value or "") end
        function control:SetActionText(index, value)
            local btn = buttons[tonumber(index) or 1]
            if btn then btn.Text = tostring(value or "") end
        end
        function control:SetVisible(visible) row.Visible = visible == true end
        function control:Destroy()
            if row and row.Parent then row:Destroy() end
        end
        return control
    end

    local function addInput(sub, opts2)
        local o = type(opts2) == "table" and opts2 or { Name = tostring(opts2) }
        local name = tostring(o.Name or "Input")
        local flag = o.Flag
        local listeners = {}
        if type(o.Callback) == "function" then table.insert(listeners, o.Callback) end
        local value = o.Default ~= nil and tostring(o.Default) or ""
        if flag and AstraX.Flags[flag] ~= nil then value = tostring(AstraX.Flags[flag]) end
        if flag then AstraX.Flags[flag] = value end
        local desc, descH = descriptionInfo(o.Description)
        local inpW, inpH = IS_MOBILE and 160 or 148, IS_MOBILE and 36 or 24
        local inpPad = inpW + 10
        local rowH = desc and (descH + 52) or 30
        if IS_MOBILE then rowH = desc and (descH + 22 + inpH + 8) or 44 end
        local row = nextRow(sub, rowH)
        text(row, name, UDim2.new(), UDim2.new(1, -inpPad, 0, 18), 13, C.text, FONT.medium)
        addDescription(row, desc, descH, IS_MOBILE and 4 or 158)
        local holderY = desc and (descH + (IS_MOBILE and 26 or 24)) or (IS_MOBILE and 4 or 3)
        local holder = box("InputBg", row, UDim2.new(1, -inpW, 0, holderY), UDim2.fromOffset(inpW, inpH), C.track)
        round(holder, 5)
        local tb = Instance.new("TextBox")
        tb.Name = "Input"
        tb.Text = value
        tb.PlaceholderText = tostring(o.Placeholder or "")
        tb.PlaceholderColor3 = C.muted
        tb.ClearTextOnFocus = false
        tb.Font = FONT.medium
        tb.TextSize = IS_MOBILE and 14 or 12
        tb.TextColor3 = C.text
        tb.TextXAlignment = Enum.TextXAlignment.Left
        tb.BackgroundTransparency = 1
        tb.BorderSizePixel = 0
        tb.Position = UDim2.fromOffset(8, 0)
        tb.Size = UDim2.new(1, -16, 1, 0)
        tb.Parent = holder

        local control = {}
        local function fire()
            for _, fn in ipairs(listeners) do safeCall(fn, value) end
        end
        local function commit()
            local nextValue = tostring(tb.Text or "")
            if nextValue == value then return end
            value = nextValue
            if flag then AstraX.Flags[flag] = value end
            fire()
        end
        tb.FocusLost:Connect(commit)
        function control:Set(nextValue, silent)
            nextValue = tostring(nextValue or "")
            if nextValue == value then return self end
            value = nextValue
            if flag then AstraX.Flags[flag] = value end
            tb.Text = value
            if not silent then fire() end
            return self
        end
        function control:Get() return value end
        function control:OnChanged(fn)
            if type(fn) == "function" then table.insert(listeners, fn) end
            return self
        end
        function control:SetVisible(visible) row.Visible = visible == true; return self end
        return control
    end

    local function isColor3(v)
        if typeof(v) == "Color3" then return true end
        return type(v) == "table" and type(v.R) == "number" and type(v.G) == "number" and type(v.B) == "number"
    end

    local function colorToHex(c)
        if not isColor3(c) then return "#------" end
        local r = math.clamp(math.floor(c.R * 255 + 0.5), 0, 255)
        local g = math.clamp(math.floor(c.G * 255 + 0.5), 0, 255)
        local b = math.clamp(math.floor(c.B * 255 + 0.5), 0, 255)
        return string.format("#%02X%02X%02X", r, g, b)
    end

    local function addColorpicker(sub, opts2)
        local o = type(opts2) == "table" and opts2 or { Name = tostring(opts2) }
        local name = tostring(o.Name or "Color")
        local flag = o.Flag
        local listeners = {}
        if type(o.Callback) == "function" then table.insert(listeners, o.Callback) end
        local value = nil
        if isColor3(o.Default) then value = o.Default end
        if flag and isColor3(AstraX.Flags[flag]) then value = AstraX.Flags[flag] end

        local trigW, trigH = IS_MOBILE and 100 or 76, IS_MOBILE and 36 or 24
        local trigPad = trigW + 12
        local row = nextRow(sub, IS_MOBILE and 46 or 30)
        text(row, name, IS_MOBILE and UDim2.fromOffset(0, 14) or UDim2.new(), UDim2.new(1, -trigPad, 0, 18), 13, C.text, FONT.medium)
        local trigger = hit(row, UDim2.new(1, -(trigW + 6), 0, IS_MOBILE and 5 or 3), UDim2.fromOffset(trigW, trigH))
        trigger.Name = "ColorTrigger"
        trigger.BackgroundColor3 = C.track
        trigger.BackgroundTransparency = 0
        trigger.BorderSizePixel = 0
        round(trigger, 5)
        local preview = box("Preview", trigger, UDim2.fromOffset(3, 3), UDim2.new(1, -6, 1, -6), C.panel)
        round(preview, 3)
        local hexLabel = text(trigger, "#------", UDim2.new(), UDim2.fromScale(1, 1), IS_MOBILE and 12 or 10, C.text, FONT.medium)
        hexLabel.TextXAlignment = Enum.TextXAlignment.Center

        local function renderTrigger()
            if isColor3(value) then
                preview.BackgroundColor3 = value
                hexLabel.Text = colorToHex(value)
                local lum = value.R * 0.299 + value.G * 0.587 + value.B * 0.114
                hexLabel.TextColor3 = lum > 0.6 and Color3.fromRGB(18, 19, 22) or Color3.fromRGB(245, 246, 250)
            else
                preview.BackgroundColor3 = C.panel
                hexLabel.Text = "#------"
                hexLabel.TextColor3 = C.muted
            end
        end
        renderTrigger()

        local control = {}
        local function fire()
            for _, fn in ipairs(listeners) do safeCall(fn, value) end
        end
        local function applyColor(color, silent)
            value = color
            if flag then AstraX.Flags[flag] = value end
            renderTrigger()
            if not silent then fire() end
        end

        trigger.Activated:Connect(function()
            local existing = gui:FindFirstChild("ColorPickerOverlay")
            if existing then existing:Destroy() end
            local overlay = box("ColorPickerOverlay", gui, UDim2.new(), UDim2.fromScale(1, 1), C.base)
            overlay.BackgroundTransparency = 1
            overlay.ZIndex = 80
            local anchor = trigger.AbsolutePosition - overlay.AbsolutePosition
            local ow, oh = overlay.AbsoluteSize.X, overlay.AbsoluteSize.Y
            -- Desktop keeps the compact 220x232 panel; touch gets a wider
            -- panel, taller SV area, thick Hue strip and full-width Apply.
            local pad, gap = 12, 8
            local popupW = math.min(IS_MOBILE and 300 or 220, math.max(160, ow - 16))
            local innerW = math.max(60, popupW - pad * 2)
            local hueH = IS_MOBILE and 26 or 14
            local infoH = IS_MOBILE and 22 or 20
            local applyH = IS_MOBILE and 40 or 26
            local svDesired = IS_MOBILE and math.clamp(math.floor(innerW * 0.58), 96, 160) or 120
            local reserved = pad * 2 + gap * 3 + hueH + infoH + applyH
            local svH = svDesired
            if IS_MOBILE then
                svH = math.max(56, math.min(svDesired, math.floor(oh - reserved - 24)))
            end
            local svW = IS_MOBILE and innerW or 196
            local svY = pad
            local hueY = svY + svH + gap
            local infoY = hueY + hueH + gap
            local applyY = IS_MOBILE and (infoY + infoH + gap) or 194
            local applyX = IS_MOBILE and pad or 140
            local applyW = IS_MOBILE and svW or 68
            local popupH = IS_MOBILE and (applyY + applyH + pad) or 232
            local x = math.clamp(anchor.X + trigger.AbsoluteSize.X - popupW, 0, math.max(0, ow - popupW))
            local below = anchor.Y + trigger.AbsoluteSize.Y + 4
            local above = anchor.Y - popupH - 4
            local top
            if below + popupH <= oh then
                top = below
            elseif above >= 0 then
                top = above
            else
                top = math.clamp(below, 0, math.max(0, oh - popupH))
            end
            top = math.clamp(top, 0, math.max(0, oh - popupH))
            local popup = box("ColorPicker", overlay, UDim2.fromOffset(x, top), UDim2.fromOffset(popupW, popupH), C.header)
            popup.ZIndex = 82
            popup.Active = true
            round(popup, 6)
            local edge = Instance.new("UIStroke")
            edge.Color = C.line
            edge.Parent = popup

            -- Dismiss only on a press that is truly outside the popup and the trigger.
            -- A hit-test TextButton underneath let presses on SV/Hue fall through and close
            -- the picker; checking the pointer against the popup rect is hit-test proof.
            local dismissConn
            dismissConn = UserInputService.InputBegan:Connect(function(input)
                if input.UserInputType ~= Enum.UserInputType.MouseButton1 and input.UserInputType ~= Enum.UserInputType.Touch then return end
                local pos = pointerPosition(input)
                local base = overlay.AbsolutePosition
                local px, py = base.X + x, base.Y + top
                if pos.X >= px and pos.X <= px + popupW and pos.Y >= py and pos.Y <= py + popupH then return end
                local tp, ts = trigger.AbsolutePosition, trigger.AbsoluteSize
                if pos.X >= tp.X and pos.X <= tp.X + ts.X and pos.Y >= tp.Y and pos.Y <= tp.Y + ts.Y then return end
                activeColor = nil
                overlay:Destroy()
            end)
            overlay.Destroying:Connect(function()
                if dismissConn then
                    dismissConn:Disconnect()
                    dismissConn = nil
                end
            end)

            local h, s, v = 0, 1, 1
            if isColor3(value) then
                local hh, ss, vv = value:ToHSV()
                h, s, v = hh, ss, vv
            end

            local sv = box("SV", popup, UDim2.fromOffset(pad, svY), UDim2.fromOffset(svW, svH), Color3.fromRGB(255, 255, 255))
            sv.ZIndex = 83
            sv.Active = true
            round(sv, 4)
            local sat = box("Sat", sv, UDim2.new(), UDim2.fromScale(1, 1), Color3.fromRGB(255, 255, 255))
            sat.ZIndex = 84
            round(sat, 4)
            local satGrad = Instance.new("UIGradient")
            satGrad.Name = "SatGradient"
            satGrad.Parent = sat
            local val = box("Val", sv, UDim2.new(), UDim2.fromScale(1, 1), Color3.fromRGB(0, 0, 0))
            val.ZIndex = 85
            round(val, 4)
            local valGrad = Instance.new("UIGradient")
            valGrad.Name = "ValGradient"
            valGrad.Rotation = 90
            valGrad.Transparency = NumberSequence.new({
                NumberSequenceKeypoint.new(0, 1),
                NumberSequenceKeypoint.new(1, 0),
            })
            valGrad.Parent = val
            local svMarkerSize = IS_MOBILE and 18 or 10
            local svMarkerHalf = svMarkerSize / 2
            local svMarker = box("SVMarker", sv, UDim2.new(), UDim2.fromOffset(svMarkerSize, svMarkerSize), Color3.fromRGB(255, 255, 255))
            svMarker.ZIndex = 86
            round(svMarker, svMarkerHalf)
            local markerEdge = Instance.new("UIStroke")
            markerEdge.Color = C.base
            markerEdge.Thickness = 1.5
            markerEdge.Parent = svMarker

            local hue = box("Hue", popup, UDim2.fromOffset(pad, hueY), UDim2.fromOffset(svW, hueH), Color3.fromRGB(255, 255, 255))
            hue.ZIndex = 83
            hue.Active = true
            round(hue, 4)
            local hueGrad = Instance.new("UIGradient")
            hueGrad.Name = "HueGradient"
            hueGrad.Color = ColorSequence.new({
                ColorSequenceKeypoint.new(0, Color3.fromHSV(0, 1, 1)),
                ColorSequenceKeypoint.new(1 / 6, Color3.fromHSV(1 / 6, 1, 1)),
                ColorSequenceKeypoint.new(2 / 6, Color3.fromHSV(2 / 6, 1, 1)),
                ColorSequenceKeypoint.new(3 / 6, Color3.fromHSV(3 / 6, 1, 1)),
                ColorSequenceKeypoint.new(4 / 6, Color3.fromHSV(4 / 6, 1, 1)),
                ColorSequenceKeypoint.new(5 / 6, Color3.fromHSV(5 / 6, 1, 1)),
                ColorSequenceKeypoint.new(1, Color3.fromHSV(0, 1, 1)),
            })
            hueGrad.Parent = hue
            local hueMarkerW = IS_MOBILE and 8 or 5
            local hueMarkerH = IS_MOBILE and (hueH + 8) or 20
            local hueMarkerHalfW, hueMarkerHalfH = hueMarkerW / 2, hueMarkerH / 2
            local hueMarker = box("HueMarker", hue, UDim2.new(), UDim2.fromOffset(hueMarkerW, hueMarkerH), C.text)
            hueMarker.ZIndex = 86
            round(hueMarker, IS_MOBILE and 4 or 2)

            local hexText = text(popup, "#------", UDim2.fromOffset(pad, infoY), UDim2.fromOffset(120, infoH), IS_MOBILE and 13 or 12, C.text, FONT.medium)
            hexText.Name = "Hex"
            hexText.ZIndex = 83
            local hintText = text(popup, "HSV", IS_MOBILE and UDim2.new(1, -(pad + 68), 0, infoY) or UDim2.fromOffset(140, 162), UDim2.fromOffset(68, infoH), IS_MOBILE and 11 or 10, C.muted, FONT.medium)
            hintText.TextXAlignment = Enum.TextXAlignment.Right
            hintText.ZIndex = 83
            local applyBtn = hit(popup, UDim2.fromOffset(applyX, applyY), UDim2.fromOffset(applyW, applyH))
            applyBtn.Name = "Apply"
            applyBtn.Text = "Apply"
            applyBtn.Font = FONT.medium
            applyBtn.TextSize = IS_MOBILE and 14 or 12
            applyBtn.TextColor3 = accentContrast(C.blue)
            applyBtn.BackgroundColor3 = C.blue
            applyBtn.BackgroundTransparency = 0
            applyBtn.AutoButtonColor = false
            applyBtn.BorderSizePixel = 0
            applyBtn.ZIndex = 84
            round(applyBtn, 5)
            local blueHover = accentHover(C.blue, 0.12)
            applyBtn.MouseEnter:Connect(function() anim(applyBtn, { BackgroundColor3 = blueHover }) end)
            applyBtn.MouseLeave:Connect(function() anim(applyBtn, { BackgroundColor3 = C.blue }) end)
            applyBtn.Activated:Connect(function()
                local committed = Color3.fromHSV(h, s, v)
                activeColor = nil
                overlay:Destroy()
                applyColor(committed, false)
            end)

            local function renderPicker()
                local draft = Color3.fromHSV(h, s, v)
                satGrad.Color = ColorSequence.new({
                    ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 255, 255)),
                    ColorSequenceKeypoint.new(1, Color3.fromHSV(h, 1, 1)),
                })
                -- Marker boxes are centered via offsets so the ring sits on
                -- the pointer at any marker size (10 desktop / 18 touch).
                svMarker.Position = UDim2.new(s, -svMarkerHalf, 1 - v, -svMarkerHalf)
                hueMarker.Position = UDim2.new(h, -hueMarkerHalfW, 0.5, -hueMarkerHalfH)
                hexText.Text = colorToHex(draft)
            end
            renderPicker()

            local function emit()
                renderPicker()
            end
            local function svAt(pos)
                local ap, as = sv.AbsolutePosition, sv.AbsoluteSize
                s = math.clamp((pos.X - ap.X) / math.max(1, as.X), 0, 1)
                v = 1 - math.clamp((pos.Y - ap.Y) / math.max(1, as.Y), 0, 1)
                emit()
            end
            local function hueAt(pos)
                local ap, as = hue.AbsolutePosition, hue.AbsoluteSize
                h = math.clamp((pos.X - ap.X) / math.max(1, as.X), 0, 0.9999)
                emit()
            end
            local function pointer(input)
                return pointerPosition(input)
            end
            sv.InputBegan:Connect(function(input)
                if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                    activeColor = { input = input, update = svAt }
                    svAt(pointer(input))
                end
            end)
            hue.InputBegan:Connect(function(input)
                if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                    activeColor = { input = input, update = hueAt }
                    hueAt(pointer(input))
                end
            end)
        end)

        function control:Set(nextValue, silent)
            if nextValue ~= nil and not isColor3(nextValue) then return self end
            if nextValue == value then return self end
            if nextValue == nil then
                value = nil
                if flag then AstraX.Flags[flag] = nil end
                renderTrigger()
                if not silent then fire() end
                return self
            end
            applyColor(nextValue, silent)
            return self
        end
        function control:Get() return value end
        function control:OnChanged(fn)
            if type(fn) == "function" then table.insert(listeners, fn) end
            return self
        end
        function control:SetVisible(visible) row.Visible = visible == true; return self end
        return control
    end

    local function addGrid(sub, opts2)
        local o = type(opts2) == "table" and opts2 or { Name = tostring(opts2) }
        local name = tostring(o.Name or "Grid")
        local items = type(o.Items) == "table" and o.Items or {}
        local columns = math.max(1, math.floor(tonumber(o.Columns) or 3))
        if IS_MOBILE then columns = math.min(columns, 2) end
        local cellHeight = math.max(76, math.floor(tonumber(o.CellHeight) or 120))
        local gap = math.max(2, math.floor(tonumber(o.Gap) or 8))
        local listeners = {}
        if type(o.Callback) == "function" then table.insert(listeners, o.Callback) end

        local cardY = 0
        if sub.section and tonumber(sub.section.height) and sub.section.height > cardY then
            cardY = sub.section.height
        end
        for _, col in ipairs(sub.columns) do
            local bottom = col.AbsoluteSize.Y
            if bottom > cardY then cardY = bottom end
        end
        local holder = box(name, sub.page, UDim2.fromOffset(5, cardY + 8), UDim2.new(1, -10, 0, 10), C.base)
        holder.BackgroundTransparency = 1
        holder.AutomaticSize = Enum.AutomaticSize.Y

        local grid = Instance.new("UIGridLayout")
        grid.Name = "Grid"
        -- Scale slightly under 1/columns: float rounding of 1/3 pushes the row 1px over and wraps to fewer columns.
        grid.CellSize = UDim2.new((1 / columns) * 0.998, -gap + gap / columns, 0, cellHeight)
        grid.CellPadding = UDim2.fromOffset(gap, gap)
        grid.SortOrder = Enum.SortOrder.LayoutOrder
        grid.FillDirectionMaxCells = columns
        grid.Parent = holder

        local function hoverColor()
            return accentHover(C.blue, 0.14)
        end
        local btnH, labelH, topPad, bottomPad = IS_MOBILE and 36 or 18, IS_MOBILE and 18 or 16, 6, 6
        local btnY = cellHeight - bottomPad - btnH
        local labelY = btnY - labelH
        local thumbH = math.max(24, labelY - topPad - 2)

        local cells = {}
        for index, item in ipairs(items) do
            local data = type(item) == "table" and item or { Name = tostring(item) }
            local cell = box("Cell", holder, UDim2.new(), UDim2.new(0, 0, 0, cellHeight), C.panel)
            cell.LayoutOrder = index
            round(cell, 5)

            local thumb = box("Thumb", cell, UDim2.fromOffset(6, topPad), UDim2.new(1, -12, 0, thumbH), C.header)
            round(thumb, 4)
            local image = Instance.new("ImageLabel")
            image.Name = "Image"
            image.BackgroundTransparency = 1
            image.Image = tostring(data.Image or data.Thumbnail or data.ThumbnailImageId or "")
            image.ScaleType = Enum.ScaleType.Fit
            image.Position = UDim2.fromOffset(3, 3)
            image.Size = UDim2.new(1, -6, 1, -6)
            image.Parent = thumb

            local label = text(cell, tostring(data.Name or data.DisplayName or data.ID or index), UDim2.fromOffset(8, labelY), UDim2.new(1, -16, 0, labelH), IS_MOBILE and 12 or 11, C.muted, FONT.medium)
            label.Name = "Label"
            label.TextYAlignment = Enum.TextYAlignment.Center
            label.TextTruncate = Enum.TextTruncate.AtEnd

            local button = Instance.new("TextButton")
            button.Name = "Action"
            button.Text = tostring(data.ButtonText or o.ButtonText or "Spawn")
            button.Font = FONT.medium
            button.TextSize = IS_MOBILE and 13 or 11
            button.TextColor3 = accentContrast(C.blue)
            button.BackgroundColor3 = C.blue
            button.BorderSizePixel = 0
            button.AutoButtonColor = false
            button.Position = UDim2.fromOffset(6, btnY)
            button.Size = UDim2.new(1, -12, 0, btnH)
            button.Parent = cell
            round(button, 4)
            button.MouseEnter:Connect(function() button.BackgroundColor3 = hoverColor() end)
            button.MouseLeave:Connect(function() button.BackgroundColor3 = C.blue end)
            button.Activated:Connect(function()
                for _, fn in ipairs(listeners) do safeCall(fn, data, index) end
            end)
            cells[index] = { cell = cell, image = image, label = label, button = button, data = data }
        end
        table.insert(themeHooks, function()
            local accent = C.blue
            for _, entry in ipairs(cells) do
                if entry.button then
                    entry.button.BackgroundColor3 = accent
                    entry.button.TextColor3 = accentContrast(accent)
                end
            end
        end)

        local control = {}
        function control:GetItems() return cells end
        function control:SetVisible(visible) holder.Visible = visible == true; return self end
        function control:Destroy()
            if holder then holder:Destroy() end
            holder = nil
        end
        return control
    end

    local function addParagraph(sub, opts2)
        local o = type(opts2) == "table" and opts2 or { Content = tostring(opts2 or "") }
        local paragraphTitle = o.Title and tostring(o.Title) or nil
        local content = tostring(o.Content or o.Text or "")
        local card = box("Paragraph", pickColumnAt(sub, o.Column), UDim2.new(), UDim2.new(1, 0, 0, 20), C.panel)
        round(card, 5)
        local y = 10
        if paragraphTitle and paragraphTitle ~= "" then
            local titleLabel = text(card, string.upper(paragraphTitle), UDim2.fromOffset(10, 0), UDim2.new(1, -20, 0, 30), 12, C.text, FONT.bold)
            titleLabel.Name = "Title"
            titleLabel.TextTruncate = Enum.TextTruncate.AtEnd
            local line = box("Line", card, UDim2.fromOffset(10, 29), UDim2.new(1, -20, 0, 1), C.line)
            line.Name = "ParagraphLine"
            y = 38
        end
        local label = Instance.new("TextLabel")
        label.Name = "Content"
        label.BackgroundTransparency = 1
        label.Text = content
        label.Font = FONT.regular
        label.TextSize = 14
        label.TextColor3 = C.text
        label.TextWrapped = true
        label.TextXAlignment = Enum.TextXAlignment.Left
        label.TextYAlignment = Enum.TextYAlignment.Top
        label.Position = UDim2.fromOffset(10, y)
        label.Size = UDim2.new(1, -20, 0, 18)
        label.Parent = card
        local measuredWidth = -1
        local function measureLabel()
            local width = label.AbsoluteSize.X
            if width < 1 then width = 200 end
            if math.abs(width - measuredWidth) < 0.5 then return end
            measuredWidth = width
            local okM, bounds = pcall(function()
                return TextService:GetTextSize(content, 14, FONT.regular, Vector2.new(width, 100000))
            end)
            local h = okM and typeof(bounds) == "Vector2" and math.ceil(bounds.Y) + 2 or 18
            label.Size = UDim2.new(1, -20, 0, math.max(14, h))
        end
        local function refresh()
            measureLabel()
            local contentHeight = label.AbsoluteSize.Y
            if contentHeight <= 0 then contentHeight = 18 end
            card.Size = UDim2.new(1, 0, 0, y + contentHeight + 10)
        end
        refresh()
        label:GetPropertyChangedSignal("AbsoluteSize"):Connect(refresh)
        card:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
            local width = label.AbsoluteSize.X
            if width >= 1 and math.abs(width - measuredWidth) >= 0.5 then refresh() end
        end)
        return card
    end

    local function addCommunityCard(sub, opts2)
        local o = type(opts2) == "table" and opts2 or {}
        local name = tostring(o.Name or "CommunityCard")
        local heading = tostring(o.Title or "Join our community")
        local subheading = tostring(o.Subheading or "")
        local desc = tostring(o.Description or "")
        local btnText = tostring(o.ButtonText or "Join")
        local badge = tostring(o.Badge or string.sub(heading, 1, 1))
        local badgeImage = tostring(o.BadgeImage or "")
        local listeners = {}
        if type(o.Callback) == "function" then table.insert(listeners, o.Callback) end
        local column = pickColumnAt(sub, o.Column)
        local card = box(name, column, UDim2.new(), UDim2.new(1, 0, 0, 158), C.panel)
        round(card, 6)
        local BADGE_TILE = Color3.fromRGB(0, 0, 0)
        local glow = box("AccentBar", card, UDim2.fromOffset(0, 14), UDim2.fromOffset(3, 34), C.blue)
        round(glow, 2)
        local icon = box("Badge", card, UDim2.fromOffset(14, 12), UDim2.fromOffset(38, 38), BADGE_TILE)
        round(icon, 9)
        if badgeImage ~= "" then
            local image = Instance.new("ImageLabel")
            image.Name = "BadgeImage"
            image.BackgroundTransparency = 1
            image.BorderSizePixel = 0
            image.Image = badgeImage
            image.ScaleType = Enum.ScaleType.Fit
            image.Size = UDim2.fromScale(1.25, 1.25)
            image.Position = UDim2.fromScale(-0.125, -0.125)
            image.ZIndex = 2
            image.Parent = icon
        else
            local iconText = text(icon, badge, UDim2.new(), UDim2.fromScale(1, 1), 17, Color3.fromRGB(245, 246, 250), FONT.bold)
            iconText.TextXAlignment = Enum.TextXAlignment.Center
            iconText.TextYAlignment = Enum.TextYAlignment.Center
        end
        local titleLabel = text(card, heading, UDim2.fromOffset(62, 12), UDim2.new(1, -74, 0, 22), 15, C.text, FONT.bold)
        titleLabel.Name = "Title"
        titleLabel.TextXAlignment = Enum.TextXAlignment.Left
        titleLabel.TextTruncate = Enum.TextTruncate.AtEnd
        local subLabel = text(card, subheading, UDim2.fromOffset(62, 33), UDim2.new(1, -74, 0, 16), 11, C.muted, FONT.regular)
        subLabel.Name = "Subheading"
        subLabel.TextXAlignment = Enum.TextXAlignment.Left
        subLabel.TextTruncate = Enum.TextTruncate.AtEnd
        subLabel.Visible = subheading ~= ""
        local label = Instance.new("TextLabel")
        label.Name = "Description"
        label.BackgroundTransparency = 1
        label.Text = desc
        label.Font = FONT.regular
        label.TextSize = 12
        label.TextColor3 = C.muted
        label.TextXAlignment = Enum.TextXAlignment.Left
        label.TextYAlignment = Enum.TextYAlignment.Top
        label.TextWrapped = true
        label.Size = UDim2.new(1, -28, 0, 18)
        label.Position = UDim2.fromOffset(14, 60)
        label.ZIndex = 2
        label.Parent = card
        local measuredWidth = -1
        local function measureDesc()
            local width = label.AbsoluteSize.X
            if width < 1 then width = 205 end
            if math.abs(width - measuredWidth) < 0.5 then return end
            measuredWidth = width
            local okM, bounds = pcall(function()
                return TextService:GetTextSize(desc, 12, FONT.regular, Vector2.new(width, 100000))
            end)
            local h = okM and typeof(bounds) == "Vector2" and math.ceil(bounds.Y) + 2 or 18
            label.Size = UDim2.new(1, -28, 0, math.max(14, h))
        end
        local btn = hit(card, UDim2.new(0, 14, 1, -12), UDim2.new(1, -28, 0, 32))
        btn.Name = "Action"
        btn.Text = btnText
        btn.Font = FONT.medium
        btn.TextSize = 13
        btn.TextColor3 = accentContrast(C.blue)
        btn.BackgroundColor3 = C.blue
        btn.BackgroundTransparency = 0
        btn.AutoButtonColor = false
        btn.BorderSizePixel = 0
        btn.AnchorPoint = Vector2.new(0, 1)
        btn.Position = UDim2.new(0, 14, 1, -12)
        btn.ZIndex = 3
        round(btn, 5)
        local hover = accentHover(C.blue)
        local function paintHover(on)
            local color = on and hover or C.blue
            if typeof(color) == "Color3" then
                btn.BackgroundColor3 = color
                glow.BackgroundColor3 = color
            end
        end
        table.insert(themeHooks, function()
            local accent = C.blue
            btn.BackgroundColor3 = accent
            btn.TextColor3 = accentContrast(accent)
            glow.BackgroundColor3 = accent
        end)
        btn.MouseEnter:Connect(function() paintHover(true) end)
        btn.MouseLeave:Connect(function() paintHover(false) end)
        local function refresh()
            measureDesc()
            local descH = label.AbsoluteSize.Y
            if descH <= 0 then descH = 18 end
            local h = 60 + descH + 12 + 32 + 12
            if h < 120 then h = 120 end
            card.Size = UDim2.new(1, 0, 0, h)
        end
        refresh()
        label:GetPropertyChangedSignal("AbsoluteSize"):Connect(refresh)
        card:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
            local width = label.AbsoluteSize.X
            if width >= 1 and math.abs(width - measuredWidth) >= 0.5 then refresh() end
        end)
        local control = {}
        function control:Get() return card end
        function control:SetText(value) btn.Text = tostring(value or "") end
        function control:SetDescription(value)
            label.Text = tostring(value or "")
            refresh()
        end
        function control:OnClick(fn)
            if type(fn) == "function" then table.insert(listeners, fn) end
            return control
        end
        function control:SetVisible(visible) card.Visible = visible == true; return control end
        function control:Destroy() pcall(function() card:Destroy() end) end
        btn.Activated:Connect(function()
            for _, fn in ipairs(listeners) do safeCall(fn) end
        end)
        return control
    end

    -- Tabs -------------------------------------------------------------------

    local function createSubPage(parent, topInset)
        local page = Instance.new("ScrollingFrame")
        page.Name = "Page"
        page.BackgroundTransparency = 1
        page.BorderSizePixel = 0
        page.Position = UDim2.fromOffset(10, topInset)
        page.Size = UDim2.new(1, -20, 1, -topInset - 10)
        page.CanvasSize = UDim2.new()
        page.AutomaticCanvasSize = Enum.AutomaticSize.Y
        page.ScrollBarThickness = 3
        page.ScrollBarImageColor3 = C.blue
        page.Parent = parent
        local sub = { page = page, columns = {}, nextCol = 1, section = nil }
        for columnIndex = 1, COLUMN_COUNT do
            local column = box("Column", page, UDim2.new((columnIndex - 1) * 0.5, 0, 0, 0),
                UDim2.new(IS_MOBILE and 1 or 0.5, IS_MOBILE and 0 or -5, 0, 1), C.base)
            column.BackgroundTransparency = 1
            local layout = Instance.new("UIListLayout")
            layout.Padding = UDim.new(0, 8)
            layout.Parent = column
            layout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(function()
                column.Size = UDim2.new(IS_MOBILE and 1 or 0.5, IS_MOBILE and 0 or -5, 0, layout.AbsoluteContentSize.Y)
            end)
            sub.columns[columnIndex] = column
        end
        return sub
    end

    local function applySubView(tab)
        for _, entry in ipairs(tab.subs) do
            local active = entry == tab.viewSub
            if entry.page then entry.page.Visible = active end
            if entry.button then
                entry.button.TextColor3 = active and C.text or C.muted
                if entry.activeBar then entry.activeBar.Visible = active end
            end
        end
    end

    local function showTab(tab)
        currentTab = tab
        activeColor = nil
        for _, name in ipairs({ "DropdownOverlay", "ColorPickerOverlay" }) do
            local over = gui:FindFirstChild(name)
            if over then over:Destroy() end
        end
        for index, other in ipairs(tabs) do
            other.frame.Visible = other == tab
            local nav = navButtons[index]
            if nav then
                local active = other == tab
                nav.BackgroundColor3 = active and C.panel or C.side
                nav.TextColor3 = active and C.text or C.muted
            end
        end
        applySubView(tab)
    end

    local function resolveSub(tab, key)
        if key == nil then return tab.subs[1] end
        if type(key) == "number" then return tab.subs[key] end
        local lower = string.lower(tostring(key))
        for _, entry in ipairs(tab.subs) do
            if entry.name and string.lower(entry.name) == lower then return entry end
        end
        return nil
    end

    local function buildTab(tabOpts)
        local o = type(tabOpts) == "table" and tabOpts or { Name = tostring(tabOpts or "Tab") }
        local tab = { name = tostring(o.Name or "Tab"), subs = {} }
        tab.frame = box("Tab", body, UDim2.new(), UDim2.fromScale(1, 1), C.base)
        tab.frame.BackgroundTransparency = 1
        tab.frame.Visible = false
        local hasSubTabs = type(o.SubTabs) == "table" and #o.SubTabs > 0
        local subBarH, subBtnH, subFont = IS_MOBILE and 46 or 36, IS_MOBILE and 42 or 34, IS_MOBILE and 14 or 13
        if hasSubTabs then
            local bar = box("SubTabs", tab.frame, UDim2.fromOffset(IS_MOBILE and 8 or 10, IS_MOBILE and 2 or 4), UDim2.new(1, IS_MOBILE and -16 or -20, 0, subBarH), C.base)
            bar.BackgroundTransparency = 1
            box("Divider", bar, UDim2.fromOffset(0, subBarH - 1), UDim2.new(1, 0, 0, 1), C.line)
            tab.subBar = bar
        end
        local topInset = hasSubTabs and (subBarH + 8) or 10
        local count = hasSubTabs and #o.SubTabs or 1
        for index = 1, count do
            local entry = createSubPage(tab.frame, topInset)
            if hasSubTabs then entry.name = tostring(o.SubTabs[index]) end
            tab.subs[index] = entry
        end
        if hasSubTabs then
            local x = 0
            for _, entry in ipairs(tab.subs) do
                local width = math.max(IS_MOBILE and 84 or 60, math.ceil(TextService:GetTextSize(entry.name, subFont, FONT.medium, Vector2.new(1000, 100)).X) + (IS_MOBILE and 32 or 24))
                local button = Instance.new("TextButton")
                button.Name = entry.name
                button.Text = entry.name
                button.Font = FONT.medium
                button.TextSize = subFont
                button.TextColor3 = C.muted
                button.BackgroundTransparency = 1
                button.AutoButtonColor = false
                button.Position = UDim2.fromOffset(x, 0)
                button.Size = UDim2.fromOffset(width, subBtnH)
                button.Parent = tab.subBar
                local activeBar = box("Active", button, UDim2.new(0, 5, 1, -2), UDim2.new(1, -10, 0, 2), C.blue)
                activeBar.Visible = false
                x = x + width + (IS_MOBILE and 8 or 5)
                entry.button = button
                entry.activeBar = activeBar
                button.Activated:Connect(function()
                    if tab.viewSub ~= entry then
                        tab.viewSub = entry
                        applySubView(tab)
                    end
                end)
            end
        end
        tab.viewSub = tab.subs[tonumber(o.ActiveSubTab) or 1] or tab.subs[1]
        tab.buildSub = tab.viewSub

        function tab:Select()
            showTab(self)
            return self
        end
        function tab:SelectSubTab(key)
            local entry = resolveSub(self, key)
            if entry then
                self.viewSub = entry
                self.buildSub = entry
                applySubView(self)
            end
            return self
        end
        function tab:CreateSection(sectionName)
            local label = type(sectionName) == "table" and sectionName.Name or sectionName
            createSectionCard(defaultSub(self), tostring(label or "Section"))
            return self
        end
        function tab:CreateToggle(options) return addToggle(defaultSub(self), options) end
        function tab:CreateSlider(options) return addSlider(defaultSub(self), options) end
        function tab:CreateDropdown(options) return addDropdown(defaultSub(self), options) end
        function tab:CreateButton(options) return addButton(defaultSub(self), options) end
        function tab:CreateActionRow(options) return addActionRow(defaultSub(self), options) end
        function tab:CreateInput(options) return addInput(defaultSub(self), options) end
        function tab:CreateColorpicker(options) return addColorpicker(defaultSub(self), options) end
        function tab:CreateGrid(options) return addGrid(defaultSub(self), options) end
        function tab:CreateParagraph(options) return addParagraph(defaultSub(self), options) end
        function tab:CreateCommunityCard(options) return addCommunityCard(defaultSub(self), options) end
        return tab
    end

    local function layoutMobileNav()
        if not IS_MOBILE then return end
        local count = #tabs
        for index, tab in ipairs(tabs) do
            local button = tab.navButton
            button.Position = UDim2.new((index - 1) / count, 2, 0, 3)
            button.Size = UDim2.new(1 / count, -4, 0, 40)
            button.Text = tab.name
            button.TextSize = 12
            button.TextXAlignment = Enum.TextXAlignment.Center
            button.TextTruncate = Enum.TextTruncate.AtEnd
        end
    end

    local function addTab(tabOpts)
        local tab = buildTab(tabOpts)
        local index = #tabs + 1
        local button = Instance.new("TextButton")
        button.Name = tab.name
        button.Text = "   " .. tab.name
        button.Font = FONT.medium
        button.TextSize = 13
        button.TextXAlignment = Enum.TextXAlignment.Left
        button.BackgroundColor3 = C.side
        button.TextColor3 = C.muted
        button.BorderSizePixel = 0
        button.AutoButtonColor = false
        button.Position = UDim2.fromOffset(6, 30 + (index - 1) * 30)
        button.Size = UDim2.new(1, -12, 0, 28)
        button.Parent = side
        round(button, 4)
        tab.navButton = button
        table.insert(tabs, tab)
        navButtons[index] = button
        button.Activated:Connect(function()
            if currentTab ~= tab then showTab(tab) end
        end)
        if IS_MOBILE then layoutMobileNav() end
        if not currentTab then showTab(tab) end
        return tab
    end

    local function targetTab()
        if currentTab then return currentTab end
        return addTab("Main")
    end

    local function resolveTab(key)
        if type(key) == "number" then return tabs[key] end
        local lower = string.lower(tostring(key))
        for _, tab in ipairs(tabs) do
            if string.lower(tab.name) == lower then return tab end
        end
        return nil
    end

    -- Close button -----------------------------------------------------------
    local close = Instance.new("TextButton")
    close.Name = "Close"
    close.Text = "×"
    close.Font = FONT.medium
    close.TextColor3 = C.danger
    close.BackgroundTransparency = 1
    close.BorderSizePixel = 0
    close.AutoButtonColor = false
    close.Position = UDim2.new(1, IS_MOBILE and -44 or -34, 0, IS_MOBILE and 1 or 7)
    close.Size = IS_MOBILE and UDim2.fromOffset(40, 40) or UDim2.fromOffset(26, 26)
    close.TextSize = IS_MOBILE and 24 or 21
    close.ZIndex = 30
    round(close, 5)
    close.Parent = win
    close.MouseEnter:Connect(function() anim(close, { TextColor3 = C.dangerHover }) end)
    close.MouseLeave:Connect(function() anim(close, { TextColor3 = C.danger }) end)

    -- Mobile ----------------------------------------------------------------
    local mobileButton
    if IS_MOBILE then
        side.Position = UDim2.fromOffset(0, 43)
        side.Size = UDim2.new(1, 0, 0, 46)
        if navDivider then navDivider.Visible = false end
        body.Position = UDim2.fromOffset(0, 89)
        body.Size = UDim2.new(1, 0, 1, -89)
        local function fit()
            local camera = workspace.CurrentCamera
            if not camera then return end
            local view = camera.ViewportSize
            local w = math.min(720, math.max(240, view.X - 20))
            local h = math.min(440, math.max(160, view.Y - 110))
            win.Size = UDim2.fromOffset(w, h)
            win.Position = UDim2.new(0.5, -w / 2, 0, 56)
        end
        fit()
        local camera = workspace.CurrentCamera
        if camera then
            bag:add(camera:GetPropertyChangedSignal("ViewportSize"):Connect(fit))
        end
        win.Visible = false
        mobileButton = Instance.new("ImageButton")
        mobileButton.Name = "MobileToggle"
        mobileButton.Size = UDim2.fromOffset(48, 48)
        mobileButton.Position = UDim2.fromOffset(8, 4)
        mobileButton.BackgroundColor3 = C.panel
        mobileButton.BorderSizePixel = 0
        mobileButton.Image = tostring(opts.MobileLogo or "")
        mobileButton.ScaleType = Enum.ScaleType.Fit
        mobileButton.ZIndex = 20
        round(mobileButton, 8)
        if mobileButton.Image == "" then
            local fallback = text(mobileButton, "A", UDim2.new(), UDim2.fromScale(1, 1), 20, C.text, FONT.bold)
            fallback.TextXAlignment = Enum.TextXAlignment.Center
        end
        mobileButton.Parent = gui
    end

    -- Arrow / reopen ---------------------------------------------------------
    local arrowGui = Instance.new("ScreenGui")
    arrowGui.Name = "AstraXArrowGui"
    arrowGui.ResetOnSpawn = false
    arrowGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
    arrowGui.DisplayOrder = gui.DisplayOrder + 1
    arrowGui.Parent = PlayerGui

    local arrow = Instance.new("TextButton")
    arrow.Name = "Reopen"
    arrow.Text = ""
    arrow.BackgroundColor3 = C.panel
    arrow.BorderSizePixel = 0
    arrow.AutoButtonColor = false
    arrow.Position = UDim2.new(0.5, IS_MOBILE and -22 or -18, 0, 0)
    arrow.Size = IS_MOBILE and UDim2.fromOffset(44, 34) or UDim2.fromOffset(36, 26)
    arrow.ZIndex = 40
    round(arrow, 6)
    arrow.Parent = arrowGui
    for _, direction in ipairs({ -1, 1 }) do
        local stroke = box("Chevron", arrow, UDim2.new(0.5, direction * 3, 0.5, 0), UDim2.fromOffset(9, 2), C.blue)
        stroke.AnchorPoint = Vector2.new(0.5, 0.5)
        stroke.Rotation = -direction * 45
        stroke.ZIndex = 41
    end
    local origin = box("ArrowOrigin", gui, UDim2.new(), UDim2.new(), C.base)
    origin.BackgroundTransparency = 1
    arrowGui.Destroying:Connect(function()
        if not destroyed and win and win.Parent then
            win.Visible = false
        end
    end)

    local function arrowTarget()
        if IS_MOBILE then
            local view = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize or Vector2.new(720, 440)
            local w = math.min(720, math.max(240, view.X - 20))
            return UDim2.new(0.5, -w / 2, 0, 56)
        end
        local pos = arrow.AbsolutePosition - origin.AbsolutePosition
        return UDim2.fromOffset(pos.X, pos.Y)
    end

    savedPosition, savedSize, savedRotation = win.Position, win.Size, win.Rotation
    local originalClip = win.ClipsDescendants
    arrow.Visible = (not IS_MOBILE) and not win.Visible

    -- Input ------------------------------------------------------------------
    local grip = hit(header, UDim2.new(), UDim2.fromScale(1, 1))
    grip.InputBegan:Connect(function(input)
        if win:GetAttribute("Resizing") then return end
        if transitioning then return end
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            drag = {
                input = input,
                start = pointerPosition(input),
                pos = win.Position,
                abs = win.AbsolutePosition,
            }
        end
    end)

    local function setTransitionChromeVisible(visible)
        header.Visible = visible
        side.Visible = visible
        body.Visible = visible
        if mobileButton then mobileButton.Visible = visible and not win.Visible end
    end

    local function resetPagesScroll()
        if not body then return end
        for _, page in ipairs(body:GetDescendants()) do
            if page:IsA("ScrollingFrame") then
                page.CanvasPosition = Vector2.new(0, 0)
            end
        end
    end

    setOpen = function(open)
        if destroyed or transitioning or open == win.Visible then return end
        if not open then
            local overlay = gui:FindFirstChild("DropdownOverlay")
            if overlay then overlay:Destroy() end
        end
        transitioning = true
        drag = nil
        transitionToken += 1
        local token = transitionToken
        win.ClipsDescendants = true
        setTransitionChromeVisible(false)
        if open then
            arrow.Visible = false
            win.Position = arrowTarget()
            win.Size = arrow.Size
            win.Rotation = -5
            resetPagesScroll()
            win.Visible = true
            local tween = TweenService:Create(win, TWEEN_OPEN, { Position = savedPosition, Size = savedSize, Rotation = savedRotation })
            tween.Completed:Connect(function()
                if token ~= transitionToken or destroyed then return end
                setTransitionChromeVisible(true)
                win.ClipsDescendants = originalClip
                transitioning = false
            end)
            tween:Play()
        else
            savedPosition, savedSize, savedRotation = win.Position, win.Size, win.Rotation
            local tween = TweenService:Create(win, TWEEN_CLOSE, { Position = arrowTarget(), Size = arrow.Size, Rotation = -5 })
            tween.Completed:Connect(function()
                if token ~= transitionToken or destroyed then return end
                win.Visible = false
                win.Position, win.Size, win.Rotation = savedPosition, savedSize, savedRotation
                arrow.Visible = not IS_MOBILE
                setTransitionChromeVisible(true)
                win.ClipsDescendants = originalClip
                transitioning = false
            end)
            tween:Play()
        end
    end

    close.Activated:Connect(function() setOpen(false) end)
    arrow.Activated:Connect(function() setOpen(true) end)
    if mobileButton then
        mobileButton.Activated:Connect(function() setOpen(true) end)
    end

    local toggleConn = nil
    local function bindToggleKey(keyCode)
        if toggleConn then
            pcall(function() toggleConn:Disconnect() end)
            toggleConn = nil
        end
        toggleKey = keyCode or nil
        if toggleKey then
            toggleConn = UserInputService.InputBegan:Connect(function(input)
                if destroyed or input.KeyCode ~= toggleKey then return end
                if not UserInputService:GetFocusedTextBox() then
                    setOpen(not win.Visible)
                end
            end)
        end
    end
    bindToggleKey(toggleKey)

    -- Resize -----------------------------------------------------------------
    local corners = IS_MOBILE and { { 1, 1, 1, 1 } } or { { 0, 0, -1, -1 }, { 1, 0, 1, -1 }, { 0, 1, -1, 1 }, { 1, 1, 1, 1 } }
    if resizable then
        for _, corner in ipairs(corners) do
            local isBottomRight = corner[1] == 1 and corner[2] == 1
            local handle = Instance.new("TextButton")
            handle.Name = "ResizeCorner"
            handle.AutoButtonColor = false
            handle.BackgroundTransparency = 1
            handle.BorderSizePixel = 0
            handle.ZIndex = 20
            if isBottomRight then
                handle.Text = "↗"
                handle.Font = FONT.regular
                handle.TextSize = IS_MOBILE and 18 or 15
                handle.TextColor3 = C.muted
                handle.Size = IS_MOBILE and UDim2.fromOffset(44, 44) or UDim2.fromOffset(22, 22)
                handle.Position = IS_MOBILE and UDim2.new(1, -44, 1, -44) or UDim2.new(1, -22, 1, -22)
            else
                handle.Text = ""
                handle.Position = UDim2.new(corner[1], corner[1] == 1 and -15 or 0, corner[2], corner[2] == 1 and -15 or 0)
                handle.Size = UDim2.fromOffset(15, 15)
            end
            handle.Parent = win
            handle.InputBegan:Connect(function(input)
                if sizing or transitioning then return end
                if input.UserInputType ~= Enum.UserInputType.MouseButton1 and input.UserInputType ~= Enum.UserInputType.Touch then return end
                local point = pointerPosition(input)
                win:SetAttribute("Resizing", true)
                sizing = {
                    input = input,
                    start = point,
                    pos = win.Position,
                    size = win.AbsoluteSize,
                    abs = win.AbsolutePosition,
                    dx = corner[3],
                    dy = corner[4],
                }
            end)
        end
    end

    stopResize = function()
        sizing = nil
        if not destroyed then win:SetAttribute("Resizing", false) end
    end

    bag:add(UserInputService.InputChanged:Connect(function(input)
        if activeSlider then
            if activeSlider.input.UserInputType == Enum.UserInputType.Touch then
                if input == activeSlider.input then activeSlider.setFromX(pointerPosition(input).X) end
            elseif input.UserInputType == Enum.UserInputType.MouseMovement then
                activeSlider.setFromX(pointerPosition(input).X)
            end
        end
        if activeColor then
            if activeColor.input.UserInputType == Enum.UserInputType.Touch then
                if input == activeColor.input then
                    activeColor.update(pointerPosition(input))
                end
            elseif input.UserInputType == Enum.UserInputType.MouseMovement then
                activeColor.update(pointerPosition(input))
            end
        end
        if drag then
            local point
            if drag.input.UserInputType == Enum.UserInputType.Touch then
                if input == drag.input then point = pointerPosition(input) end
            elseif input.UserInputType == Enum.UserInputType.MouseMovement then
                point = pointerPosition(input)
            end
            if point then
                local delta = point - drag.start
                local offX, offY = drag.pos.X.Offset + delta.X, drag.pos.Y.Offset + delta.Y
                if IS_MOBILE and drag.abs then
                    -- Keep the header and a sliver of the window on-screen so a
                    -- finger drag can never strand it off the viewport edge.
                    local view = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize or Vector2.new(1280, 720)
                    local keep = 56
                    local wantX = drag.abs.X + delta.X
                    local wantY = drag.abs.Y + delta.Y
                    local minX = -(win.AbsoluteSize.X - keep)
                    local maxY = math.max(0, view.Y - keep - 24)
                    offX = drag.pos.X.Offset + (math.clamp(wantX, minX, view.X - keep) - drag.abs.X)
                    offY = drag.pos.Y.Offset + (math.clamp(wantY, 0, maxY) - drag.abs.Y)
                end
                win.Position = UDim2.new(drag.pos.X.Scale, offX, drag.pos.Y.Scale, offY)
            end
        end
        if sizing then
            local point
            if sizing.input.UserInputType == Enum.UserInputType.Touch then
                if input == sizing.input then point = pointerPosition(input) end
            elseif input.UserInputType == Enum.UserInputType.MouseMovement then
                point = pointerPosition(input)
            end
            if point then
                local delta = point - sizing.start
                local camera = workspace.CurrentCamera
                local view = camera and camera.ViewportSize or Vector2.new(1600, 1000)
                local maxW = sizing.dx == 1 and view.X - sizing.abs.X or sizing.abs.X + sizing.size.X
                local maxH = sizing.dy == 1 and view.Y - sizing.abs.Y or sizing.abs.Y + sizing.size.Y
                local w = math.clamp(sizing.size.X + delta.X * sizing.dx, minW, math.max(minW, maxW))
                local h = math.clamp(sizing.size.Y + delta.Y * sizing.dy, minH, math.max(minH, maxH))
                local pos = sizing.pos
                win.Position = UDim2.new(pos.X.Scale, pos.X.Offset + (sizing.dx == -1 and sizing.size.X - w or 0),
                    pos.Y.Scale, pos.Y.Offset + (sizing.dy == -1 and sizing.size.Y - h or 0))
                win.Size = UDim2.fromOffset(w, h)
            end
        end
    end))

    bag:add(UserInputService.InputEnded:Connect(function(input)
        if activeSlider then
            local active = activeSlider.input
            if input == active or (active.UserInputType == Enum.UserInputType.MouseButton1 and input.UserInputType == Enum.UserInputType.MouseButton1) then
                activeSlider = nil
            end
        end
        if activeColor then
            local active = activeColor.input
            if input == active or (active.UserInputType == Enum.UserInputType.MouseButton1 and input.UserInputType == Enum.UserInputType.MouseButton1) then
                activeColor = nil
            end
        end
        if drag and (input == drag.input or (drag.input.UserInputType == Enum.UserInputType.MouseButton1 and input.UserInputType == Enum.UserInputType.MouseButton1)) then
            drag = nil
        end
        if sizing and (input == sizing.input or (sizing.input.UserInputType == Enum.UserInputType.MouseButton1 and input.UserInputType == Enum.UserInputType.MouseButton1)) then
            stopResize()
        end
    end))
    bag:add(UserInputService.WindowFocusReleased:Connect(function() stopResize() end))

    -- Window object ----------------------------------------------------------
    local window = {}

    function window:CreateTab(tabOpts) return addTab(tabOpts) end
    function window:SelectTab(key)
        local tab = resolveTab(key)
        if tab then showTab(tab) end
        return self
    end
    function window:GetTab(key) return resolveTab(key) end
    function window:CreateSection(sectionName) return targetTab():CreateSection(sectionName) end
    function window:CreateToggle(options) return targetTab():CreateToggle(options) end
    function window:CreateSlider(options) return targetTab():CreateSlider(options) end
    function window:CreateDropdown(options) return targetTab():CreateDropdown(options) end
    function window:CreateButton(options) return targetTab():CreateButton(options) end
    function window:CreateActionRow(options) return targetTab():CreateActionRow(options) end
    function window:CreateInput(options) return targetTab():CreateInput(options) end
    function window:CreateColorpicker(options) return targetTab():CreateColorpicker(options) end
    function window:CreateGrid(options) return targetTab():CreateGrid(options) end
    function window:CreateParagraph(options) return targetTab():CreateParagraph(options) end
    function window:CreateCommunityCard(options) return targetTab():CreateCommunityCard(options) end
    function window:SetVisible(open) setOpen(open == true) end
    function window:IsVisible() return win.Visible end
    function window:Toggle() setOpen(not win.Visible) end
    function window:GetFlag(name) return AstraX.Flags[name] end
    function window:SetSubtitle(value)
        local nextSubtitle = tostring(value or "")
        subtitleLabel.Text = nextSubtitle
        subtitleLabel.Visible = nextSubtitle ~= ""
    end
    function window:SetKeybind(keyCode)
        bindToggleKey(keyCode or nil)
        return self
    end
    function window:GetKeybind()
        return toggleKey
    end
    function window:SetTheme(key, value)
        if type(key) == "table" then
            for themeKey, themeValue in pairs(key) do
                window:SetTheme(themeKey, themeValue)
            end
            return self
        end
        if type(key) ~= "string" or DEFAULT_THEME[key] == nil or not isColor3(value) then
            return self
        end
        local oldValue = C[key]
        if oldValue == value then
            AstraX.Theme[key] = value
            return self
        end
        C[key] = value
        AstraX.Theme[key] = value
        local function remap(container)
            if not container then return end
            for _, d in ipairs(container:GetDescendants()) do
                if d:IsA("GuiObject") then
                    if d.BackgroundColor3 == oldValue then d.BackgroundColor3 = value end
                    if d:IsA("TextLabel") or d:IsA("TextButton") or d:IsA("TextBox") then
                        if d.TextColor3 == oldValue then d.TextColor3 = value end
                        if d:IsA("TextBox") and d.PlaceholderColor3 == oldValue then d.PlaceholderColor3 = value end
                    end
                    if d:IsA("ImageLabel") or d:IsA("ImageButton") then
                        if d:GetAttribute("KeepImageColor") ~= true and d.ImageColor3 == oldValue then d.ImageColor3 = value end
                    end
                    if d:IsA("ScrollingFrame") and d.ScrollBarImageColor3 == oldValue then
                        d.ScrollBarImageColor3 = value
                    end
                end
                if d:IsA("UIStroke") then
                    if d.Color == oldValue then d.Color = value end
                end
            end
        end
        remap(gui)
        remap(arrowGui)
        for _, hook in ipairs(themeHooks) do safeCall(hook) end
        return self
    end
    function window:GetTheme()
        local copy = {}
        for themeKey, themeValue in pairs(C) do copy[themeKey] = themeValue end
        return copy
    end
    window.Gui = gui
    window.ArrowGui = arrowGui

    destroy = function()
        if destroyed then return end
        destroyed = true
        transitionToken += 1
        transitioning = false
        bag:clear()
        if toggleConn then
            pcall(function() toggleConn:Disconnect() end)
            toggleConn = nil
        end
        activeSlider = nil
        activeColor = nil
        drag = nil
        if sizing then
            sizing = nil
        end
        clearDestroy(destroy)
        pcall(function() arrowGui:Destroy() end)
        pcall(function() gui:Destroy() end)
        if currentWindow == window then currentWindow = nil end
    end
    function window:Destroy() destroy() end

    currentWindow = window
    registerDestroy(destroy)
    return window
end

-- ---------------------------------------------------------------------------
-- Facade: AstraX:CreateWindow / CreateTab / CreateToggle / ...
-- ---------------------------------------------------------------------------

function AstraX:CreateWindow(opts)
    if currentWindow then currentWindow:Destroy() end
    return createWindow(opts)
end

function AstraX:GetWindow()
    return currentWindow
end

function AstraX:CreateTab(tabOpts)
    if not currentWindow then createWindow({}) end
    return currentWindow:CreateTab(tabOpts)
end

function AstraX:SelectTab(key)
    if currentWindow then return currentWindow:SelectTab(key) end
    return nil
end

local function delegate(method)
    return function(_, ...)
        if not currentWindow then createWindow({}) end
        return currentWindow[method](currentWindow, ...)
    end
end

AstraX.CreateSection = delegate("CreateSection")
AstraX.CreateToggle = delegate("CreateToggle")
AstraX.CreateSlider = delegate("CreateSlider")
AstraX.CreateDropdown = delegate("CreateDropdown")
AstraX.CreateButton = delegate("CreateButton")
AstraX.CreateActionRow = delegate("CreateActionRow")
AstraX.CreateInput = delegate("CreateInput")
AstraX.CreateColorpicker = delegate("CreateColorpicker")
AstraX.CreateGrid = delegate("CreateGrid")
AstraX.CreateParagraph = delegate("CreateParagraph")
AstraX.CreateCommunityCard = delegate("CreateCommunityCard")
AstraX.SetVisible = delegate("SetVisible")

function AstraX:IsVisible()
    return currentWindow ~= nil and currentWindow:IsVisible()
end

function AstraX:Toggle()
    if currentWindow then currentWindow:Toggle() end
end

function AstraX:Destroy()
    if currentWindow then currentWindow:Destroy() end
end

function AstraX:GetFlag(name)
    return AstraX.Flags[name]
end

return AstraX
