--[[
    AstraX — exemple d'utilisation complet
    Héberge AstraX.luau sur GitHub (ou dans public/ du site) puis charge-le :
]]

local SOURCE = "https://raw.githubusercontent.com/dzodi1021-lgtm/darksonwebsite/main/public/AstraX.luau"
local AstraX = loadstring(game:HttpGet(SOURCE))()

-- Fenêtre ---------------------------------------------------------------------
local Window = AstraX:CreateWindow({
    Title = "AstraX",
    Subtitle = "Driving Empire",
    Size = Vector2.new(720, 440),
    Keybind = Enum.KeyCode.LeftAlt,
    Resizable = true,
    Theme = {
        blue = Color3.fromRGB(84, 134, 233),
    },
})

-- Onglet Interface + sous-onglets Main / Speed --------------------------------
local Interface = Window:CreateTab({
    Name = "Interface",
    SubTabs = { "Main", "Speed" },
})

Interface:CreateSection("Appearance")

Interface:CreateToggle({
    Name = "Show interface",
    Default = true,
    Flag = "show_interface",
    Callback = function(enabled)
        print("Interface visible:", enabled)
    end,
})

Interface:CreateSlider({
    Name = "Interface opacity",
    Min = 0,
    Max = 1,
    Rounding = 0.01,
    Default = 0.85,
    Percentage = true,
    Flag = "interface_opacity",
    Callback = function(value)
        print("Opacité:", value)
    end,
})

Interface:CreateSlider({
    Name = "Corner radius",
    Min = 0,
    Max = 16,
    Rounding = 1,
    Default = 7,
    Suffix = " px",
    Flag = "corner_radius",
    Callback = function(value)
        print("Arrondi:", value)
    end,
})

Interface:CreateDropdown({
    Name = "Theme preset",
    Options = { "AstraX Dark", "Midnight", "Contrast" },
    Default = "AstraX Dark",
    Flag = "theme_preset",
    Callback = function(option)
        print("Thème:", option)
    end,
})

Interface:CreateButton({
    Name = "Reset interface",
    Text = "Reset",
    Callback = function()
        Interface:CreateParagraph({ Content = "Interface réinitialisée." })
        print("Reset")
    end,
})

-- Sous-onglet Speed -----------------------------------------------------------
Interface:SelectSubTab("Speed")

Interface:CreateSection("Speed")

Interface:CreateSlider({
    Name = "UI speed",
    Min = 0.1,
    Max = 2,
    Rounding = 0.05,
    Default = 1,
    Format = function(value)
        return string.format("x%.2f", value)
    end,
    Flag = "ui_speed",
    Callback = function(value)
        print("Vitesse UI:", value)
    end,
})

-- Onglet Graphics -------------------------------------------------------------
local Graphics = Window:CreateTab("Graphics")

Graphics:CreateSection("Graphics")

Graphics:CreateToggle({
    Name = "Low detail",
    Default = false,
    Flag = "low_detail",
    Callback = function(enabled)
        print("Low detail:", enabled)
    end,
})

Graphics:CreateSlider({
    Name = "Render distance",
    Min = 100,
    Max = 2000,
    Rounding = 50,
    Default = 800,
    Suffix = " m",
    Flag = "render_distance",
    Callback = function(value)
        print("Distance:", value)
    end,
})

Graphics:CreateDropdown({
    Name = "Quality",
    Options = { "Low", "Medium", "High", "Ultra" },
    Default = "Medium",
    Flag = "quality",
    Callback = function(option)
        print("Qualité:", option)
    end,
})

Graphics:CreateParagraph({
    Title = "Interface",
    Content = "AstraX UI Library — réglages appliqués en direct.",
})

-- API de contrôle -------------------------------------------------------------
Interface:Select()                             -- revenir sur l'onglet Interface
Window:SelectTab("Graphics")                   -- changer d'onglet par nom
print(AstraX:GetFlag("ui_speed"))              -- valeur courante d'un flag
Window:SetVisible(true)                        -- ouvrir / fermer (LeftAlt aussi)
-- Window:Destroy()                            -- tout nettoyer (GUI + arrow + connexions)
