-- Questie Target Marker (v2, macrotext-only): floating quest-objective
-- target selector. NO saved macros are created at all: rows are secure
-- buttons whose macrotext is rebuilt only out of combat and executed by the
-- client on hardware click. ЛКМ = следующая цель (вперёд по списку),
-- ПКМ = предыдущая (назад), с закольцовкой в обе стороны.
local ADDON_NAME = ...
local ADDON_VERSION = "1.1.5"
local frame
local rows = {}
local scrollFrame
local content
local updateElapsed = 0
local refreshPending = false
-- True while the mini window is shown only because combat auto-hide did it.
local combatMiniShown = false
-- Test toggle: false = active targets, true = finished (turn-in) targets.
local showFinishedList = false
local ROW_HEIGHT = 48
local ZONE_HEADER_HEIGHT = 20
local ROW_GAP = 6
local MAX_ROWS = 250
-- Row clicks cycle through ALL targets of a quest (no cap): ЛКМ шагает
-- вперёд по списку, ПКМ — назад; обе стороны закольцованы. В книгу макросов
-- больше не пишется ничего (сохранившиеся v1-макросы чистятся при входе).
local slider
local locked = false
-- Forward declaration: the zone captions (defined before Refresh) toggle it.
local Refresh
local dragHandle
-- Kept only to identify OUR leftovers from v1 during the one-time migration
-- cleanup; the v2 system never writes to the macro book.
local managedMacros = QuestieTargetMarkerDB and QuestieTargetMarkerDB.managedMacros or {}
-- Click-cycle position per quest, keyed by quest id/name: index = LAST
-- targeted mob (0 = nothing targeted yet). Lives OUTSIDE the row frames so
-- the 2-second background refresh can never reset it. ЛКМ = вперёд, ПКМ = назад.
local cycleState = {}

-- Game quest-log facts per quest id (on-quest flag + real objective texts),
-- used by the accuracy guard; wiped on QUEST_LOG_UPDATE.
local lineLogCache = {}
-- Header button icons (TGA with alpha, shipped in the addon's Textures folder).
local TEXTURES = "Interface\\AddOns\\QuestieTargetMarker\\Textures\\"
QuestieTargetMarkerDB = QuestieTargetMarkerDB or {}

-- =============================================================================
-- SETTINGS: opacity, text/window scale (persisted in SavedVariables)
-- =============================================================================
-- One fixed colour scheme (the classic QTM dark look). Only the PANEL
-- background follows the opacity setting: buttons and rows are separate
-- frames and stay fully opaque.
local THEME = {
    frameBg = {0.08, 0.10, 0.13}, frameBorder = {0.20, 0.26, 0.32},
    header = {0.07, 0.10, 0.13}, accent = {0.95, 0.48, 0.16},
    rowBg = {0.055, 0.06, 0.075}, title = {0.96, 0.97, 0.98},
    label = {0.94, 0.96, 0.98}, quest = {0.63, 0.72, 0.79},
    status = {1, 0.68, 0.32},
    trackBg = {0.07, 0.09, 0.11}, trackBorder = {0.17, 0.22, 0.27},
    menuBg = {0.06, 0.07, 0.09}, menuBorder = {0.25, 0.32, 0.40},
}

---Millisecond timer for the performance lines in the debug log.
---debugprofilestop() is the high-resolution WoW timer; GetTime() is the
---fallback for clients that do not expose it.
local function ProfStart()
    return debugprofilestop and debugprofilestop() or ((GetTime and GetTime() or 0) * 1000)
end
local function ProfMs(startedAt)
    local now = debugprofilestop and debugprofilestop() or ((GetTime and GetTime() or 0) * 1000)
    return now - startedAt
end

---Flat button in the panel style (backdrop + centered label, accent border on
---hover). Shared by the settings menu and the debug log window.
local function CreateFlatButton(parent, width, height, text, onClick)
    local btn = CreateFrame("Button", nil, parent, "BackdropTemplate")
    btn:SetSize(width, height)
    btn:SetBackdrop({bgFile="Interface/Buttons/WHITE8X8", edgeFile="Interface/Buttons/WHITE8X8", tile=false, edgeSize=1, insets={left=1,right=1,top=1,bottom=1}})
    btn:SetBackdropColor(THEME.rowBg[1], THEME.rowBg[2], THEME.rowBg[3], 1)
    btn:SetBackdropBorderColor(THEME.menuBorder[1], THEME.menuBorder[2], THEME.menuBorder[3], 1)
    btn.label = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    btn.label:SetPoint("CENTER", 0, 0)
    btn.label:SetText(text)
    btn.label:SetTextColor(THEME.label[1], THEME.label[2], THEME.label[3])
    btn:SetScript("OnEnter", function(self)
        self:SetBackdropBorderColor(1, 0.68, 0.22, 1)
    end)
    btn:SetScript("OnLeave", function(self)
        self:SetBackdropBorderColor(THEME.menuBorder[1], THEME.menuBorder[2], THEME.menuBorder[3], 1)
    end)
    btn:SetScript("OnClick", onClick)
    return btn
end
local function PanelOpacity()
    local a = QuestieTargetMarkerDB and QuestieTargetMarkerDB.opacity
    if type(a) == "number" and a >= 0.05 and a <= 1 then return a end
    return 0.98
end
---Hand-in targets are on unless explicitly turned off in the settings.
local function ShowTurnIn()
    local v = QuestieTargetMarkerDB and QuestieTargetMarkerDB.showTurnIn
    if v == nil then return true end
    return v == true
end
---Zone captions in the target list are on unless turned off in the settings.
local function GroupByZone()
    local v = QuestieTargetMarkerDB and QuestieTargetMarkerDB.groupByZone
    if v == nil then return true end
    return v == true
end
---Auto-hide the panel in combat is on unless turned off in the settings.
local function AutoHideInCombat()
    local v = QuestieTargetMarkerDB and QuestieTargetMarkerDB.autoHideInCombat
    if v == nil then return true end
    return v == true
end
---Collapsed zones persist in SavedVariables (zone name -> true).
local function IsZoneCollapsed(zone)
    local collapsed = QuestieTargetMarkerDB and QuestieTargetMarkerDB.collapsedZones
    return type(zone) == "string" and type(collapsed) == "table" and collapsed[zone] == true
end
local function TextScale()
    local s = QuestieTargetMarkerDB and QuestieTargetMarkerDB.textScale
    if type(s) == "number" and s >= 0.5 and s <= 2 then return s end
    return 1
end
---Separate scale for the zone captions (they have their own setting).
local function ZoneTextScale()
    local s = QuestieTargetMarkerDB and QuestieTargetMarkerDB.zoneTextScale
    if type(s) == "number" and s >= 0.5 and s <= 2 then return s end
    return 1
end
local function WindowScale()
    local s = QuestieTargetMarkerDB and QuestieTargetMarkerDB.windowScale
    if type(s) == "number" and s >= 0.5 and s <= 2 then return s end
    return 1
end


-- =============================================================================
-- DEBUG FRAME: floating panel with all debug info, copyable text
-- =============================================================================
local QTM_DebugLines = {}
local QTM_DebugFrame = nil
local QTM_DebugEditBox = nil
local QTM_DebugTimeStart = GetTime and GetTime() or 0
-- The log is recorded even while its window is closed (the 2-second
-- auto-refresh writes to it), so the buffer is capped to keep memory flat.
local QTM_DEBUG_MAX_LINES = 1000

local function QTM_Debug(msg)
    local t = format("%.3f", (GetTime and GetTime() or 0) - QTM_DebugTimeStart)
    local line = format("[%s] %s", t, tostring(msg))
    local lines = QTM_DebugLines
    lines[#lines + 1] = line
    if #lines > QTM_DEBUG_MAX_LINES then
        table.remove(lines, 1)
    end
    if QTM_DebugEditBox then
        QTM_DebugEditBox:SetText(table.concat(lines, "\n"))
    end
end

local function QTM_DebugSection(title)
    QTM_Debug("")
    QTM_Debug("=== " .. title .. " ===")
end

---Addon version for chat/debug output. GetAddOnMetadata no longer exists on
---newer clients (Forever), so it is called only when present; falls back to
---the compile-time constant ADDON_VERSION.
local function AddonVersion()
    if GetAddOnMetadata then
        local ok, version = pcall(GetAddOnMetadata, ADDON_NAME, "Version")
        if ok and type(version) == "string" and version ~= "" then return version end
    end
    return ADDON_VERSION
end

---Persistent diagnostics. The in-game debug log is wiped when its window is
---first opened, so combat facts are mirrored into SavedVariables where they
---survive /reload and can be read from the saved file on disk.
local function QTM_Diag(key, value)
    if type(QuestieTargetMarkerDB) ~= "table" then return end
    local diag = QuestieTargetMarkerDB.diag
    if type(diag) ~= "table" then
        diag = {}
        QuestieTargetMarkerDB.diag = diag
    end
    diag[key] = value
end

local function QTM_DebugShow()
    if QTM_DebugFrame then
        QTM_DebugFrame:Show()
        return
    end
    QTM_DebugTimeStart = GetTime and GetTime() or 0
    QTM_DebugLines = {}

    local f = CreateFrame("Frame", "QTMDebugPanel", UIParent, "BackdropTemplate")
    f:SetSize(520, 420)
    f:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    f:SetBackdrop({bgFile="Interface/Buttons/WHITE8X8", edgeFile="Interface/Buttons/WHITE8X8", tile=false, edgeSize=1, insets={left=1,right=1,top=1,bottom=1}})
    f:SetBackdropColor(THEME.frameBg[1], THEME.frameBg[2], THEME.frameBg[3], 0.98)
    f:SetBackdropBorderColor(THEME.frameBorder[1], THEME.frameBorder[2], THEME.frameBorder[3], 1)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:SetFrameStrata("DIALOG")
    f:SetClampedToScreen(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function(self) self:StartMoving() end)
    f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)

    -- Header strip + accent line, exactly like the main window.
    local header = f:CreateTexture(nil, "ARTWORK")
    header:SetPoint("TOPLEFT", f, "TOPLEFT", 2, -2)
    header:SetPoint("TOPRIGHT", f, "TOPRIGHT", -2, -2)
    header:SetHeight(28)
    header:SetColorTexture(THEME.header[1], THEME.header[2], THEME.header[3], 1)

    local headerLine = f:CreateTexture(nil, "ARTWORK")
    headerLine:SetPoint("BOTTOMLEFT", header, "BOTTOMLEFT", 0, 0)
    headerLine:SetPoint("BOTTOMRIGHT", header, "BOTTOMRIGHT", 0, 0)
    headerLine:SetHeight(2)
    headerLine:SetColorTexture(THEME.accent[1], THEME.accent[2], THEME.accent[3], 1)

    local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -8)
    title:SetText(QuestieTargetMarkerLocale.DEBUG_TITLE)
    title:SetTextColor(THEME.title[1], THEME.title[2], THEME.title[3])

    local copyBtn = CreateFlatButton(f, 90, 20, QuestieTargetMarkerLocale.DEBUG_COPY, function()
        QTM_DebugEditBox:SetFocus()
        QTM_DebugEditBox:HighlightText(0, -1)
        QTM_DebugEditBox:SetCursorPosition(0)
        print("|cffFFAA00QTM|r " .. QuestieTargetMarkerLocale.DEBUG_COPIED)
    end)
    copyBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -34, -6)
    copyBtn:SetFrameLevel(f:GetFrameLevel() + 10)

    local clearBtn = CreateFlatButton(f, 70, 20, QuestieTargetMarkerLocale.DEBUG_CLEAR, function()
        QTM_DebugLines = {}
        QTM_DebugEditBox:SetText("")
    end)
    clearBtn:SetPoint("RIGHT", copyBtn, "LEFT", -6, 0)
    clearBtn:SetFrameLevel(f:GetFrameLevel() + 10)

    local closeBtn = CreateFrame("Button", nil, f)
    closeBtn:SetSize(20, 20)
    closeBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -6, -6)
    closeBtn:SetFrameLevel(f:GetFrameLevel() + 10)
    closeBtn:EnableMouse(true)
    closeBtn:RegisterForClicks("LeftButtonUp")
    local closeLbl = closeBtn:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    closeLbl:SetPoint("CENTER", 0, 1)
    closeLbl:SetText("X")
    closeLbl:SetTextColor(0.65, 0.72, 0.78)
    closeBtn:SetScript("OnEnter", function() closeLbl:SetTextColor(1, 0.45, 0.3) end)
    closeBtn:SetScript("OnLeave", function() closeLbl:SetTextColor(0.65, 0.72, 0.78) end)
    closeBtn:SetScript("OnClick", function() f:Hide() end)

    local sf = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
    sf:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -38)
    sf:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -28, 12)

    -- The template scrollbar stays functional but is tinted to the panel accent.
    if sf.ScrollBar then
        if sf.ScrollBar.ScrollUpButton then sf.ScrollBar.ScrollUpButton:Hide() end
        if sf.ScrollBar.ScrollDownButton then sf.ScrollBar.ScrollDownButton:Hide() end
        local thumb = sf.ScrollBar.GetThumbTexture and sf.ScrollBar:GetThumbTexture()
        if thumb then
            thumb:SetColorTexture(THEME.accent[1], THEME.accent[2], THEME.accent[3], 1)
        end
    end

    local eb = CreateFrame("EditBox", nil, sf)
    eb:SetMultiLine(true)
    eb:SetWidth(440)
    eb:SetFontObject(GameFontHighlightSmall)
    eb:SetTextColor(THEME.label[1], THEME.label[2], THEME.label[3])
    eb:SetText("")
    eb:EnableMouse(true)
    eb:SetAutoFocus(false)
    eb:SetMaxBytes(999999)
    eb:SetScript("OnEscapePressed", function() f:Hide() end)
    sf:SetScrollChild(eb)

    QTM_DebugFrame = f
    QTM_DebugEditBox = eb

    -- Seed with basic info immediately
    local addonTitle = GetAddOnMetadata and (GetAddOnMetadata(ADDON_NAME, "Title") or "?") or "?"
    local version = AddonVersion()
    QTM_Debug("QTM Debug started: " .. tostring(addonTitle) .. " v" .. tostring(version))
    QTM_Debug("Player: " .. (UnitName("player") or "?") .. " | " .. (GetRealmName() or "?"))
    QTM_Debug("Interface: " .. tostring((select(4, GetBuildInfo()))))
    -- Memory snapshot: addon footprint and total Lua heap (useful for leak checks).
    if UpdateAddOnMemoryUsage and GetAddOnMemoryUsage then
        UpdateAddOnMemoryUsage()
        QTM_Debug(string.format("Memory: addon=%.0f KB, Lua=%.0f KB",
            GetAddOnMemoryUsage(ADDON_NAME) or 0, collectgarbage("count")))
    end
    QTM_Debug("")

    f:Show()
end

local function QTM_DebugHide()
    if QTM_DebugFrame then QTM_DebugFrame:Hide() end
end

-- Debug panel opens only on demand: the green "D" button on the main panel or /qtmdump.

local function QuestieModules()
    local loader = QuestieLoader
    return loader and loader._modules
end

local function HasNonAscii(value)
    if type(value) ~= "string" then return false end
    for index = 1, #value do
        if string.byte(value, index) > 127 then return true end
    end
    return false
end

---Exact creature name from the client itself: this is the spelling /target
---matches. Forever exposes the modern C_CreatureInfo API; older clients had
---a plain GetCreatureName global. Creature names never change, so cache them.
local creatureNameCache = {}
local function GetClientCreatureName(id)
    if not id then return nil end
    local cached = creatureNameCache[id]
    if cached ~= nil then return cached or nil end
    local name
    if C_CreatureInfo and C_CreatureInfo.GetCreatureInfo then
        local ok, info = pcall(C_CreatureInfo.GetCreatureInfo, id)
        if ok and type(info) == "table"
            and type(info.name) == "string" and info.name ~= "" then
            name = info.name
        end
    end
    if not name and type(GetCreatureName) == "function" then
        local ok, value = pcall(GetCreatureName, id)
        if ok and type(value) == "string" and value ~= "" then name = value end
    end
    creatureNameCache[id] = name or false
    return name
end

local function GetNPCName(id)
    if not id then return nil end
    local modules = QuestieModules()
    local db = modules and modules.QuestieDB
    local npc = db and db.GetNPC and db:GetNPC(id)
    local dbName = npc and (npc.name or npc.Name)
    if type(dbName) ~= "string" or dbName == "" then dbName = nil end
    local clientName = GetClientCreatureName(id)
    -- The client's own spelling is what /target matches, so it wins over the
    -- database; an English-only DB name must never beat a localized one.
    if clientName and (not dbName or HasNonAscii(clientName) or not HasNonAscii(dbName)) then
        return clientName
    end
    return dbName
end

---NPC id from a unit GUID. Forever uses string GUIDs
---("Creature-0-...-<npcId>-<spawn>"); old hex GUIDs carry the entry in the
---six hex digits after the 0xF130 type marker.
local function CreatureIdFromGUID(guid)
    if type(guid) ~= "string" or guid == "" then return nil end
    local id = guid:match("^Creature%-[^-]+%-[^-]+%-[^-]+%-[^-]+%-(%d+)")
    if id then return tonumber(id) end
    id = guid:match("^0x[Ff]130(%x%x%x%x%x%x)")
    if id then return tonumber(id, 16) end
    return nil
end

---Map npcId -> exact unit name for creatures with a visible nameplate.
---The tracker often shows a generic male wording ("Вор Синдиката") while
---the spawned creature is female ("Воровка из Синдиката"); /target needs
---the name the client actually displays, and the GUID gives us the id.
local function NearbyCreatureNames()
    local names = {}
    if not (C_NamePlate and C_NamePlate.GetNamePlates) then return names end
    local ok, plates = pcall(C_NamePlate.GetNamePlates)
    if not ok or type(plates) ~= "table" then return names end
    for _, plate in ipairs(plates) do
        local unit = plate.namePlateUnitToken or (plate.UnitFrame and plate.UnitFrame.unit)
        if unit and UnitExists(unit) then
            local okGuid, guid = pcall(UnitGUID, unit)
            local npcId = okGuid and CreatureIdFromGUID(guid) or nil
            if npcId then
                local okName, name = pcall(UnitName, unit)
                if okName and type(name) == "string" and name ~= ""
                    and not (issecret and issecret(name)) then
                    names[npcId] = name
                end
            end
        end
    end
    return names
end

-- Questie's tracker text ends with a localized status suffix ("Пират Южных
-- морей – убито"). Only known status words are cut, so a legitimate dash or
-- word inside a real name survives. Matching is case-insensitive even for
-- Cyrillic, because string.lower() in Lua 5.1 maps only ASCII.
local STATUS_WORDS = {
    ["убито"] = true, ["убит"] = true, ["убита"] = true, ["убиты"] = true,
    ["добыто"] = true, ["добыт"] = true, ["добыта"] = true, ["добыты"] = true,
    ["собрано"] = true, ["собран"] = true, ["собрана"] = true, ["собраны"] = true,
    ["найдено"] = true, ["найден"] = true, ["найдена"] = true, ["найдены"] = true,
    ["использовано"] = true, ["использован"] = true, ["использована"] = true,
    ["освобождено"] = true, ["освобожден"] = true, ["освобождена"] = true,
    ["выполнено"] = true, ["выполнен"] = true, ["выполнена"] = true,
    ["получено"] = true, ["получен"] = true, ["получена"] = true,
    ["открыто"] = true, ["открыт"] = true, ["открыта"] = true,
    ["уничтожено"] = true, ["уничтожен"] = true, ["уничтожена"] = true,
    ["поймано"] = true, ["пойман"] = true, ["поймана"] = true,
    ["наполнено"] = true, ["наполнен"] = true, ["наполнена"] = true,
    ["спасено"] = true, ["спасен"] = true, ["спасена"] = true,
    ["исцелено"] = true, ["исцелен"] = true, ["исцелена"] = true,
    ["прочитано"] = true, ["взято"] = true, ["взят"] = true, ["взята"] = true,
    ["killed"] = true, ["slain"] = true, ["collected"] = true,
    ["found"] = true, ["rescued"] = true, ["completed"] = true,
}

-- Dash spellings the tracker may use: en dash, em dash, figure dash,
-- horizontal bar, minus sign, ASCII hyphen (UTF-8 byte sequences).
local DASHES = {
    "\226\128\147", "\226\128\148", "\226\128\146", "\226\128\149", "\226\136\146", "-",
}

-- WoW text uses U+00A0 (UTF-8 C2 A0) instead of a regular space in places.
local function NormalizeSpaces(text)
    return (string.gsub(text, "\194\160", " "))
end

local function TrimEdges(text)
    text = string.gsub(text, "^%s+", "")
    text = string.gsub(text, "%s+$", "")
    return text
end

---string.lower() only maps ASCII: "Убито" with a capital would never match the
---lowercase list. Map the UTF-8 Cyrillic ranges byte-wise; everything else
---falls through to string.lower.
local function Utf8Lower(text)
    if type(text) ~= "string" then return text end
    local out = {}
    local index = 1
    local length = #text
    while index <= length do
        local byte1 = string.byte(text, index)
        if byte1 < 0x80 then
            out[#out + 1] = string.lower(string.sub(text, index, index))
            index = index + 1
        elseif byte1 >= 0xF0 then
            out[#out + 1] = string.sub(text, index, index + 3)
            index = index + 4
        elseif byte1 >= 0xE0 then
            out[#out + 1] = string.sub(text, index, index + 2)
            index = index + 3
        elseif byte1 >= 0xC0 then
            local byte2 = string.byte(text, index + 1) or 0
            if byte1 == 0xD0 and byte2 >= 0x90 and byte2 <= 0x9F then
                out[#out + 1] = string.char(0xD0, byte2 + 0x20)   -- А..П -> а..п
            elseif byte1 == 0xD0 and byte2 >= 0xA0 and byte2 <= 0xAF then
                out[#out + 1] = string.char(0xD1, byte2 - 0x20)   -- Р..Я -> р..я
            elseif byte1 == 0xD0 and byte2 == 0x81 then
                out[#out + 1] = string.char(0xD1, 0x91)           -- Ё -> ё
            else
                out[#out + 1] = string.sub(text, index, index + 1)
            end
            index = index + 2
        else
            out[#out + 1] = string.sub(text, index, index)
            index = index + 1
        end
    end
    return table.concat(out)
end

---Cut "– <status word>" sections. Several dashes may appear in one text, so
---every dash position is tried: only a tail starting with a known status word
---makes the cut ("Зум'рах – Голова знаксаря – убито" keeps its first dash).
local function StripStatusSuffix(name)
    if type(name) ~= "string" then return name end
    local text = NormalizeSpaces(name)
    for _, dash in ipairs(DASHES) do
        local pos = 1
        while true do
            local startPos = string.find(text, dash, pos, true)
            if not startPos then break end
            local head = TrimEdges(string.sub(text, 1, startPos - 1))
            local tail = TrimEdges(string.sub(text, startPos + #dash))
            local firstWord = Utf8Lower(string.gsub(tail, "[%s%p].*$", ""))
            if STATUS_WORDS[firstWord] and head ~= "" then
                return head
            end
            pos = startPos + 1
        end
    end
    return text
end

local function GetLocalizedTargetName(description, fallback)
    if type(description) ~= "string" or description == "" then return fallback end
    local name = string.gsub(description, "|c%x%x%x%x%x%x%x%x", "")
    name = string.gsub(name, "|r", "")
    name = string.gsub(name, "%s*:%s*%d+%s*/%s*%d+%s*$", "")
    name = StripStatusSuffix(name)
    -- Progress without a colon: "Пират Южных морей убито 3/10" -> "… убито".
    name = string.gsub(name, "[%s:]+%d+%s*/%s*%d+%s*$", "")
    -- Trailing status word without a dash: "Пират Южных морей убито".
    for word in pairs(STATUS_WORDS) do
        name = string.gsub(name, "%s+" .. word .. "%s*$", "")
    end
    name = TrimEdges(NormalizeSpaces(name))
    return name ~= "" and name or fallback
end

local function WordCount(text)
    local count = 0
    for _ in text:gmatch("%S+") do count = count + 1 end
    return count
end

-- Short connector words ("из", "of") never identify a creature on their own.
local NAME_STOP_WORDS = {
    ["из"] = true, ["в"] = true, ["во"] = true, ["на"] = true, ["и"] = true,
    ["с"] = true, ["со"] = true, ["по"] = true, ["к"] = true, ["о"] = true,
    ["об"] = true, ["от"] = true, ["до"] = true, ["за"] = true,
    ["the"] = true, ["of"] = true, ["a"] = true, ["an"] = true,
}

-- Russian creature names differ by gender: "Вор"/"Воровка",
-- "Преступник"/"Преступница". Strip frequent noun endings so both spellings
-- collapse to one stem.
local NAME_ENDINGS = {
    "овка", "евка", "ица", "ница", "щица", "истка", "чка", "шка",
    "ка", "ша", "ха", "а", "я", "ик", "ник", "щик", "чик",
    "ец", "ок", "арь", "тель", "ант",
}

local function CleanWord(word)
    word = string.gsub(word, "^[%p]+", "")
    return string.gsub(word, "[%p]+$", "")
end

local function WordStem(word)
    for _, ending in ipairs(NAME_ENDINGS) do
        if #word > #ending + 2 and string.sub(word, -#ending) == ending then
            return string.sub(word, 1, #word - #ending)
        end
    end
    return word
end

---Number of characters (not bytes) shared by two UTF-8 strings.
local function CommonPrefixChars(a, b)
    local max = math.min(#a, #b)
    local bytes = 0
    while bytes < max and string.byte(a, bytes + 1) == string.byte(b, bytes + 1) do
        bytes = bytes + 1
    end
    local chars = 0
    for index = 1, bytes do
        local byte = string.byte(a, index)
        if byte < 0x80 or byte >= 0xC0 then chars = chars + 1 end
    end
    return chars
end

---True when two words likely name the same thing: equal stems after a
---gender/case ending ("вор"/"воровка", "преступник"/"преступница"), or a
---long common prefix for words the stemmer does not know.
local function WordsMatch(a, b)
    if a == b then return true end
    local stemA, stemB = WordStem(a), WordStem(b)
    if stemA == stemB and #stemA >= 3 then return true end
    return CommonPrefixChars(a, b) >= 5
end

-- Imperative verbs that start quest-objective sentences ("Раскройте тайну…").
-- A creature name never starts with one, so such text is not a unit name.
local SENTENCE_START_WORDS = {
    ["раскройте"] = true, ["найдите"] = true, ["убейте"] = true,
    ["принесите"] = true, ["поговорите"] = true, ["используйте"] = true,
    ["отправляйтесь"] = true, ["доставьте"] = true, ["соберите"] = true,
    ["узнайте"] = true, ["спасите"] = true, ["защитите"] = true,
    ["помогите"] = true, ["разгадайте"] = true, ["исследуйте"] = true,
    ["разведайте"] = true, ["посетите"] = true, ["вернитесь"] = true,
    ["расскажите"] = true, ["победите"] = true, ["уничтожьте"] = true,
    ["загляните"] = true, ["проверьте"] = true, ["доберитесь"] = true,
    ["поймайте"] = true, ["освободите"] = true, ["встретьтесь"] = true,
    ["explore"] = true, ["find"] = true, ["kill"] = true, ["bring"] = true,
    ["speak"] = true, ["talk"] = true, ["use"] = true, ["collect"] = true,
    ["slay"] = true, ["destroy"] = true, ["defeat"] = true, ["rescue"] = true,
    ["escort"] = true, ["travel"] = true, ["return"] = true, ["deliver"] = true,
    ["investigate"] = true, ["search"] = true, ["go"] = true,
}

---True when the text reads like a quest objective sentence rather than a
---unit name. Word count alone is not enough: "Пират Южных морей" is a name,
---while "Раскройте огненную тайну Странбрада" is an instruction.
local function LooksLikeSentence(text)
    if type(text) ~= "string" or text == "" then return false end
    local first = CleanWord(Utf8Lower(text):match("%S+") or "")
    if SENTENCE_START_WORDS[first] then return true end
    return WordCount(text) > 4
end

---True when every significant word of `name` occurs in `text`, so Russian
---case and gender endings still match ("Ардином" ~ "Ардин",
---"Воровка" ~ "Вор").
local function TextMentionsName(text, name)
    if type(text) ~= "string" or type(name) ~= "string" then return false end
    local lowerText, lowerName = Utf8Lower(text), Utf8Lower(name)
    for word in lowerName:gmatch("%S+") do
        word = CleanWord(word)
        if word ~= "" and not NAME_STOP_WORDS[word] then
            local found = false
            for candidate in lowerText:gmatch("%S+") do
                if WordsMatch(word, CleanWord(candidate)) then
                    found = true
                    break
                end
            end
            if not found then return false end
        end
    end
    return true
end

---Name to show and target for a creature objective. The tracker usually keeps
---the mob name in Description, but for "find/talk" objectives it holds the
---whole sentence ("Узнайте, что случилось с Ардином Грассманом"). /target
---needs the real NPC name, so a sentence-like description is replaced by it.
---Returns nil when the text is an instruction that does not mention the NPC:
---there is nothing the client could target.
local function CreatureTargetName(description, npcName)
    local name = GetLocalizedTargetName(description, npcName)
    if not name then return nil end
    if not npcName or name == npcName then return name end
    if TextMentionsName(name, npcName) then return npcName end
    if LooksLikeSentence(name) then return nil end
    -- A localized tracker wording must never be replaced by an English-only
    -- database name: /target on a Russian client only knows Russian names.
    if HasNonAscii(name) and not HasNonAscii(npcName) then return name end
    return name
end

local function HideRows()
    for _, row in ipairs(rows) do
        row:Hide()
        -- Drop the stale zone caption too: a row reused from an older, longer
        -- list must not draw its old header at the end of the next refresh.
        row.zoneHeaderText = nil
        if row.zoneHeader then row.zoneHeader:Hide() end
    end
end

---Height of a font string once word-wrapped into availableWidth.
---GetStringHeight() cannot be used for layout: before the frame is first
---drawn it reports one line, so rows sized on login left wrapped text
---outside the backdrop. The old estimate ceil(fullWidth / availableWidth)
---undercounted too: word wrapping wastes line ends, so long two-name hints
---grew a line taller than predicted and stuck out of the row backdrop.
---Now the wrap is simulated word by word with a hidden measurer font
---string — pure metrics, deterministic on every client, no render needed.
local measureFS, measureKey
local function Measurer(fontString)
    local font, size, flags = fontString:GetFont()
    local key = tostring(font) .. ":" .. tostring(size) .. ":" .. tostring(flags)
    if not measureFS then
        measureFS = UIParent:CreateFontString(nil, "BACKGROUND")
    end
    if measureKey ~= key then
        measureFS:SetFont(font or "Fonts\\FRIZQT__.TTF", size or 12, flags)
        measureKey = key
    end
    return measureFS
end

local function MeasuredWidth(measurer, text)
    measurer:SetText(text)
    return measurer:GetStringWidth() or 0
end

local function WrappedHeight(fontString, availableWidth)
    local lineHeight = fontString:GetLineHeight() or 0
    if lineHeight <= 0 then
        local _, size = fontString:GetFont()
        lineHeight = (size or 12) + 2
    end

    local text = fontString:GetText()
    if type(text) ~= "string" or text == "" then return lineHeight end
    if availableWidth <= 0 then return lineHeight end

    local measurer = Measurer(fontString)
    -- Space width via "x x" minus "xx": deterministic, no render required.
    local spaceWidth = math.max(0, MeasuredWidth(measurer, "x x") - MeasuredWidth(measurer, "xx"))

    local lines = 1
    local lineWidth = 0
    for word in text:gmatch("%S+") do
        local wordWidth = MeasuredWidth(measurer, word)
        -- 2px slack: never undercount a line because of 1px metric rounding —
        -- one extra pixel of padding is always safer than an overflow.
        if wordWidth > availableWidth then
            -- A word wider than the line: the client hard-breaks it mid-word.
            lines = lines + math.max(1, math.ceil(wordWidth / availableWidth))
            lineWidth = 0
        elseif lineWidth == 0 then
            lineWidth = wordWidth
        elseif lineWidth + spaceWidth + wordWidth <= availableWidth - 2 then
            lineWidth = lineWidth + spaceWidth + wordWidth
        else
            lines = lines + 1
            lineWidth = wordWidth
        end
    end

    if lines > 10 then lines = 10 end
    return lines * lineHeight
end

---Remembers a FontString's original size so a scale can be applied to it
---later without compounding (size * scale is always computed from the base).
local function CaptureBaseSize(fs)
    if not fs then return end
    local _, size = fs:GetFont()
    fs.baseFontSize = size
end

local function ApplyFontScale(fs, scale)
    if not fs or not fs.baseFontSize then return end
    local path, _, flags = fs:GetFont()
    if path then
        fs:SetFont(path, math.max(6, math.floor(fs.baseFontSize * scale + 0.5)), flags)
    end
end

---Caption above the first row of a zone when grouping is enabled. Clicking it
---collapses/expands the zone (state persisted in SavedVariables).
local function CreateZoneHeader()
    local header = CreateFrame("Button", nil, content)
    header:SetHeight(ZONE_HEADER_HEIGHT)
    header:EnableMouse(true)
    header.text = header:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    header.text:SetPoint("TOPLEFT", header, "TOPLEFT", 16, 0)
    header.text:SetPoint("TOPRIGHT", header, "TOPRIGHT", -10, 0)
    header.text:SetJustifyH("LEFT")
    header.text:SetTextColor(0.95, 0.60, 0.25)
    CaptureBaseSize(header.text)
    -- Collapse arrow (▸ collapsed / ▾ expanded), left of the zone name.
    header.arrow = header:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    header.arrow:SetPoint("TOPLEFT", header, "TOPLEFT", 2, 0)
    header.arrow:SetTextColor(0.95, 0.60, 0.25)
    CaptureBaseSize(header.arrow)
    header.line = header:CreateTexture(nil, "ARTWORK")
    header.line:SetPoint("BOTTOMLEFT", header, "BOTTOMLEFT", 16, 0)
    header.line:SetPoint("BOTTOMRIGHT", header, "BOTTOMRIGHT", -10, 0)
    header.line:SetHeight(1)
    header.line:SetColorTexture(0.25, 0.32, 0.40, 1)
    header:SetScript("OnEnter", function(self)
        self.text:SetTextColor(1, 0.75, 0.4)
        self.arrow:SetTextColor(1, 0.75, 0.4)
    end)
    header:SetScript("OnLeave", function(self)
        self.text:SetTextColor(0.95, 0.60, 0.25)
        self.arrow:SetTextColor(0.95, 0.60, 0.25)
    end)
    header:SetScript("OnClick", function(self)
        local zone = self.zoneName
        if not zone or InCombatLockdown() then return end
        local collapsed = QuestieTargetMarkerDB.collapsedZones
        if type(collapsed) ~= "table" then
            collapsed = {}
            QuestieTargetMarkerDB.collapsedZones = collapsed
        end
        if collapsed[zone] then
            collapsed[zone] = nil
        else
            collapsed[zone] = true
        end
        Refresh(true)
    end)
    return header
end

---Zone name of a quest, from QuestieDB's zoneOrSort (AreaTable id). Falls
---back to the localized "Other" bucket when the zone cannot be resolved.
local function QuestZoneName(questId)
    local modules = QuestieModules()
    local db = modules and modules.QuestieDB
    local quest
    if db and db.GetQuest then
        local ok, value = pcall(db.GetQuest, questId)
        if ok then quest = value end
    end
    local zoneOrSort = quest and quest.zoneOrSort
    if type(zoneOrSort) == "number" and zoneOrSort > 0 then
        local trackerUtils = modules and modules.TrackerUtils
        if trackerUtils and trackerUtils.GetZoneNameByID then
            local ok, name = pcall(trackerUtils.GetZoneNameByID, trackerUtils, zoneOrSort)
            if ok and type(name) == "string" and name ~= "" then return name end
        end
        if C_Map and C_Map.GetAreaInfo then
            local ok, name = pcall(C_Map.GetAreaInfo, zoneOrSort)
            if ok and type(name) == "string" and name ~= "" then return name end
        end
    end
    return QuestieTargetMarkerLocale.ZONE_OTHER or "?"
end

---Stable zone sort: zones keep the order of their first appearance, quests
---keep their order inside a zone.
local function SortGroupsByZone(groups)
    local rank, zoneCount = {}, 0
    for index, group in ipairs(groups) do
        group.sortIndex = index
        local zone = QuestZoneName(group.questId)
        group.zoneName = zone
        if not rank[zone] then
            zoneCount = zoneCount + 1
            rank[zone] = zoneCount
        end
    end
    table.sort(groups, function(a, b)
        local ra, rb = rank[a.zoneName], rank[b.zoneName]
        if ra ~= rb then return ra < rb end
        return (a.sortIndex or 0) < (b.sortIndex or 0)
    end)
end

---Reflow every visible row for the current content width and recompute the scroll range.
---Called after building the panel, after Refresh, and during a resize.
local function LayoutRows()
    if not frame or not content or not scrollFrame then return end

    local contentWidth = content:GetWidth()
    if contentWidth <= 1 then
        contentWidth = math.max(160, frame:GetWidth() - 46)
        content:SetWidth(contentWidth)
    end

    local rowTop = 0
    for _, row in ipairs(rows) do
        local rowWidth = math.max(160, contentWidth - 10)
        -- Zone captions also draw for hidden rows: a collapsed zone keeps its
        -- caption while all of its quest rows are hidden.
        if row.zoneHeaderText then
            local header = row.zoneHeader
            if not header then
                header = CreateZoneHeader()
                row.zoneHeader = header
            end
            header.zoneName = row.zoneHeaderText
            ApplyFontScale(header.text, ZoneTextScale())
            local collapsed = IsZoneCollapsed(row.zoneHeaderText)
            header.text:SetText(row.zoneHeaderText)
            if header.arrow then
                ApplyFontScale(header.arrow, ZoneTextScale())
                header.arrow:SetText(collapsed and "\194\187" or "\194\171")
            end
            header:SetWidth(rowWidth)
            header:ClearAllPoints()
            header:SetPoint("TOP", content, "TOP", 0, -rowTop)
            header:Show()
            local headerHeight = math.max(ZONE_HEADER_HEIGHT, (header.text:GetLineHeight() or 12) + 6)
            header:SetHeight(headerHeight)
            rowTop = rowTop + headerHeight
        elseif row.zoneHeader then
            row.zoneHeader:Hide()
        end
        if row:IsShown() then
            row:SetWidth(rowWidth)
            row.questLabel:SetWidth(rowWidth - 28)
            row.label:SetWidth(rowWidth - 28)
            local labelHeight = WrappedHeight(row.label, rowWidth - 28)
            local rowHeight = 22 + labelHeight + 6
            row:SetHeight(rowHeight)
            row:ClearAllPoints()
            row:SetPoint("TOP", content, "TOP", 0, -rowTop)
            rowTop = rowTop + rowHeight + ROW_GAP
        end
    end

    content:SetHeight(math.max(1, rowTop))
    scrollFrame:UpdateScrollChildRect()

    if slider then
        local maxScroll = math.max(0, content:GetHeight() - scrollFrame:GetHeight())
        slider:SetMinMaxValues(0, maxScroll)
        slider:SetValue(math.min(scrollFrame:GetVerticalScroll(), maxScroll))
        slider:SetShown(maxScroll > 0)
    end
end

---One-time v1->v2 migration: the saved-macro system is gone (pure
---macrotext). Leftover QTM-prefixed macros created by earlier versions are
---deleted on login. A user macro is only touched when its name starts with
---QTM AND it is in the managed list OR its body matches the QTM signature.
local function CleanupQtmMacros()
    if InCombatLockdown() then return false end
    local ok, accountCount, characterCount = pcall(GetNumMacros)
    if not ok then return false end
    local deleted = 0
    for index = accountCount + characterCount, 1, -1 do
        local name, _, body = GetMacroInfo(index)
        if type(name) == "string" and string.sub(name, 1, 3) == "QTM" then
            local ours = managedMacros[name]
                or (type(body) == "string" and string.find(body, "/target ", 1, true) ~= nil)
            if ours then
                DeleteMacro(index)
                managedMacros[name] = nil
                deleted = deleted + 1
            end
        end
    end
    return deleted
end

---Shared macro tail: nothing to mark -> stop, dead -> clear, then set mark 1.
local MACRO_TAIL = "\n/stopmacro [noexists]\n/cleartarget [dead]\n/tm 1"

---One target = one body: a single /target line, so an armed row always
---selects exactly this mob when it is nearby — a later line for another mob
---cannot override it.
local function TargetMacroBody(targetName)
    return "/cleartarget\n/target " .. targetName .. MACRO_TAIL
end

---Cycle indices for directional arming: position = index of the LAST
---targeted mob (0 = nothing targeted yet). ЛКМ steps forward, ПКМ backward,
---both directions wrap. Returns (lmbIndex, rmbIndex) in 1..n.
local function CycleIndices(position, n)
    local lmb = (position % n) + 1
    local rmb = (position == 0) and n or (((position - 2) % n) + 1)
    return lmb, rmb
end

---Arms a row for directional cycling: macrotext1 (ЛКМ) targets the next mob,
---macrotext2 (ПКМ) the previous one. Also refreshes the row hint label.
local function ArmDirectional(row, bodies, names, position)
    local n = #bodies
    if n == 0 then return end
    local lmb, rmb = CycleIndices(position or 0, n)
    row.cycleLmbIndex = lmb
    row.cycleRmbIndex = rmb
    row:SetAttribute("macrotext1", bodies[lmb] or "")
    row:SetAttribute("macrotext2", bodies[rmb] or "")
    row.cycleIndex = lmb
    if row.label then
        -- Show only the CURRENT target and its position in the cycle
        -- ("Ужасающий кондор (1/4)"), never the whole list.
        local current = names[lmb] or "?"
        if n > 1 then
            row.label:SetText(current .. "  (" .. lmb .. "/" .. n .. ")")
        else
            row.label:SetText(current)
        end
    end
end

---True when the objective text describes a MAP EXPLORATION / SCOUTING zone,
---not a creature. Questie forks sometimes label these as Type="monster"
---with an NPC id, but the objective text contains only a zone name.
---Detection heuristics (any match is enough):
---  - contains the word "разведать" (разведать Аубердин)
---  - contains the word "обследовать" (обследовать пещеру)
---  - contains the word "исследовать" (исследовать остров)
---  - contains the word "расследовать" (расследовать дело)
---  - starts with a known location-type word (Локация: ... or Location: ...)
---  - ALL-CAPS location header (CAPSLOCK means Questie formatted the zone name)
local _exploreWords
local function isExplorationType(description, text)
    local t = description or text
    if type(t) ~= "string" or #t == 0 then return false end
    if not _exploreWords then
        _exploreWords = {
            [Utf8Lower("разведать")] = true,
            [Utf8Lower("обследовать")] = true,
            [Utf8Lower("исследовать")] = true,
            [Utf8Lower("расследовать")] = true,
            [Utf8Lower("разведка")] = true,
            [Utf8Lower("explore")] = true,
            [Utf8Lower("scout")] = true,
            [Utf8Lower("investigate")] = true,
            [Utf8Lower("search")] = true,
        }
    end
    local lower = Utf8Lower(NormalizeSpaces(t))
    -- Word-boundary prefix match on common exploration verbs
    for word in string.gmatch(lower, "%S+") do
        if _exploreWords[word] then return true end
    end
    -- Explicit location header (Questie formats zone names like "Локация: <zone>"
    -- or "Location: <zone>" or "<ZONE>")
    if string.find(lower, "^локация%s*[:%-]") or string.find(lower, "^location%s*[:%-]") then
        return true
    end
    -- ALL-CAPS zone name (Questie capitalizes zone-only objectives)
    if lower == string.upper(t) and #t > 3 and not string.match(lower, "%d") then
        return true
    end
    return false
end

local function AddTarget(targets, seen, name, questName, questId, entityType, entityId, localizedName, origin)
    if type(name) ~= "string" or name == "" or string.find(name, "[\r\n]") then return end
    local key = string.lower(name)
    -- Entity IDs deduplicate the same NPC/object across quests and languages.
    local dedupeKey = entityType and entityId and (entityType .. ":" .. tostring(entityId)) or key
    local existing = seen[dedupeKey]
    if existing then
        -- Keep the localized wording: QuestieDB names are English-only, so a plain
        -- database name must never replace a localized tracker name (and vice versa).
        local incomingBetter = (localizedName and not existing.localizedName)
            or (HasNonAscii(name) and not HasNonAscii(existing.name))
        if incomingBetter then
            existing.name = name
            existing.localizedName = localizedName or HasNonAscii(name)
        end
        local existingIsFallback = existing.quest == "" or string.match(existing.quest, "^Quest %d+$")
        local newIsBetter = questName and questName ~= "" and not string.match(questName, "^Quest %d+$")
        if existingIsFallback and newIsBetter then
            existing.quest = questName
            existing.questId = questId
        end
        return
    end
    local target = {
        name = name,
        quest = questName or "",
        questId = questId,
        entityType = entityType,
        entityId = entityId,
        localizedName = localizedName or HasNonAscii(name),
        origin = origin or entityType,
    }
    seen[dedupeKey] = target
    targets[#targets + 1] = target
end

local function AddItemSources(result, seen, itemId, questName, questId, modules, localizedByNpcId, localizedByDbName, expectedDescription, quiet)
    local db = modules and modules.QuestieDB
    local item = db and db.GetItem and db:GetItem(itemId)

    -- Accuracy cross-check: the resolved item must be the quest's objective.
    -- A fork DB with shifted ids would resolve a DIFFERENT item and drag in a
    -- stranger mob's droppers (the classic "цели чужого квеста" report).
    local expectedName = expectedDescription and GetLocalizedTargetName(expectedDescription, nil) or nil
    local resolvedName
    local okGame, gameName = pcall(GetItemInfo, itemId)
    if okGame and type(gameName) == "string" and gameName ~= "" then
        resolvedName = gameName
    end
    if not resolvedName and item then
        resolvedName = item.name or item.Name
    end
    if expectedName and resolvedName then
        local hay = Utf8Lower(NormalizeSpaces(resolvedName))
        local needle = Utf8Lower(NormalizeSpaces(expectedName))
        if not string.find(hay, needle, 1, true) and not string.find(needle, hay, 1, true) then
            QTM_Debug("AddItemSources: item " .. tostring(itemId)
                .. " («" .. resolvedName .. "») не совпадает с целью задания «"
                .. expectedName .. "» — дропперы пропущены")
            return
        end
    end

    if not item or type(item.Sources) ~= "table" then
        if not quiet then QTM_Debug("AddItemSources: item " .. tostring(itemId) .. " без Sources в QuestieDB") end
        return
    end

    -- Only creature drops are useful here: object containers (urns, chests, crates)
    -- cannot be targeted, so an item whose only source is an object adds no button.
    local vendorIds = {}
    local ids = {}
    for _, source in ipairs(item.Sources) do
        if source.Id then
            if source.Vendor then
                vendorIds[source.Id] = true
            elseif source.Type == "monster" then
                ids[source.Id] = "Sources"
            end
        end
    end

    -- Extended droppers (DropDB tables) are optional: they add mobs the
    -- compiled DB does not list, but on custom servers these tables can
    -- carry garbage — the usual source of "чужие цели" reports.
    -- Toggle: /qtm drops. Default OFF (Sources only).
    local dropDbAdded = 0
    if QuestieTargetMarkerDB.extendedDroppers == true then
        local okDropDb, dropDb = pcall(QuestieLoader.ImportModule, QuestieLoader, "DropDB")
        if okDropDb and type(dropDb) == "table" then
            for _, tableName in ipairs({"tableCorrections", "tablePserver", "tableWowhead"}) do
                local byNpc = dropDb[tableName] and dropDb[tableName][itemId]
                if type(byNpc) == "table" then
                    for npcId in pairs(byNpc) do
                        if type(npcId) == "number" and npcId > 0 and not vendorIds[npcId] and not ids[npcId] then
                            ids[npcId] = tableName
                            dropDbAdded = dropDbAdded + 1
                        end
                    end
                end
            end
        end
    end

    local npcIdList = {}
    for npcId in pairs(ids) do
        npcIdList[#npcIdList + 1] = npcId
    end
    table.sort(npcIdList)
    if #npcIdList == 0 then
        if not quiet then QTM_Debug("AddItemSources: item " .. tostring(itemId) .. " — нет мобов-дроперов") end
        return
    end

    -- Resolve a name per creature. Every unknown creature is skipped: copying
    -- another mob's localized name onto it erased the second mob of two-drop
    -- quests on forked clients (both buttons collapsed into one).
    local noNameCount = 0
    local names = {}
    for _, npcId in ipairs(npcIdList) do
        local npcName = GetNPCName(npcId)
        local name
        if type(npcName) == "string" and npcName ~= "" then
            name = (localizedByNpcId and localizedByNpcId[npcId])
                or (localizedByDbName and localizedByDbName[string.lower(npcName)])
                or npcName
        end
        if type(name) ~= "string" or name == "" then
            noNameCount = noNameCount + 1
        end
        names[npcId] = name
    end
    if not quiet then
        QTM_Debug("AddItemSources: item=" .. tostring(itemId) .. " мобов=" .. #npcIdList
            .. " (из DropDB=" .. dropDbAdded .. ")"
            .. (noNameCount > 0 and (" без имени в БД=" .. noNameCount) or ""))
    end

    for _, npcId in ipairs(npcIdList) do
        local name = names[npcId]
        AddTarget(result, seen, name, questName, questId, "monster", npcId,
            type(name) == "string" and HasNonAscii(name),
            "дроппер item:" .. tostring(itemId) .. " [" .. tostring(ids[npcId] or "?") .. "]")
    end
end

---True when the quest log considers this objective COMPLETED ("Кабан 8/8"):
---its mobs must not reach the panel or the macros. Checks (1) numeric fields
---across Questie forks, then (2) the "x/y" progress in the tracker text —
---the wording most forks always provide, even when the numeric fields are
---absent. No numeric progress (talk-to objectives) never matches.
local function objectiveCompleted(objective, line)
    local required = objective.requiredAmmount or objective.requiredAmount
        or objective.Needed or objective.needed
    local done = objective.numFulfilled or objective.fulfilled
        or objective.Completed or objective.completed
    if type(required) == "number" and required > 0
        and type(done) == "number" and done >= required then
        return true
    end
    local texts = {}
    if type(objective.Description) == "string" then texts[#texts + 1] = objective.Description end
    if type(objective.Text) == "string" then texts[#texts + 1] = objective.Text end
    if line then
        -- Tracker lines may be font strings holding the composed wording
        -- ("Моора - убито 3/3"); a plain frame has no GetText, pcall guards.
        local ok, text = pcall(line.GetText, line)
        if ok and type(text) == "string" then texts[#texts + 1] = text end
    end
    for _, text in ipairs(texts) do
        local haveText, needText = string.match(text, "(%d+)%s*/%s*(%d+)")
        local haveNumber = haveText and tonumber(haveText)
        local needNumber = needText and tonumber(needText)
        if haveNumber and needNumber and needNumber > 0 and haveNumber >= needNumber then
            return true
        end
    end
    return false
end

---Accuracy guard: verifies that a tracker line really belongs to the quest
---it claims. Questie's pooled tracker lines are reused between renders, and
---a stale binding (line.Quest from one quest, line.Objective from another)
---makes a row take targets from the wrong quest. Two checks, both fail-open
---when the client lacks data:
---  1. the questId must be an actual quest in the player's log;
---  2. monster/item objectives: the extracted target name must appear in
---     the quest's real objective texts from the game log. Killcredit texts
---     do not contain mob names, so they skip check 2.
local function GetLogFacts(questId)
    if not questId then return nil end
    local cached = lineLogCache[questId]
    if cached then return cached end
    local facts = { onQuest = nil, texts = {}, title = nil }
    if C_QuestLog and C_QuestLog.IsOnQuest then
        local ok, onQuest = pcall(C_QuestLog.IsOnQuest, questId)
        if ok then facts.onQuest = onQuest and true or false end
    end
    if C_QuestLog and C_QuestLog.GetTitleForQuestID then
        local ok, title = pcall(C_QuestLog.GetTitleForQuestID, questId)
        if ok and type(title) == "string" and title ~= "" then
            facts.title = title
        end
    end
    if C_QuestLog and C_QuestLog.GetQuestObjectives then
        local ok, objectives = pcall(C_QuestLog.GetQuestObjectives, questId)
        if ok and type(objectives) == "table" then
            for _, obj in ipairs(objectives) do
                local text = obj.text or obj.Text or obj.description or obj.Description
                if type(text) == "string" and text ~= "" then
                    facts.texts[#facts.texts + 1] = Utf8Lower(NormalizeSpaces(text))
                end
            end
        end
    end
    lineLogCache[questId] = facts
    return facts
end

local function ValidateLine(questId, objectiveType, description, quiet)
    local facts = GetLogFacts(questId)
    if not facts then
        if not quiet then QTM_Debug("ValidateLine: журнал недоступен — проверка пропущена") end
        return true, nil
    end
    if facts.onQuest == false then
        return false, "задания " .. tostring(questId) .. " нет в журнале"
    end
    if (objectiveType == "monster" or objectiveType == "item")
        and type(description) == "string" and description ~= ""
        and #facts.texts > 0 then
        local core = GetLocalizedTargetName(description, nil)
        if core and core ~= "" then
            local needle = Utf8Lower(NormalizeSpaces(core))
            local found = false
            for _, text in ipairs(facts.texts) do
                if string.find(text, needle, 1, true) then
                    found = true
                    break
                end
            end
            if not found then
                return false, "цель «" .. core .. "» не найдена в текстах квеста "
                    .. tostring(questId)
            end
        end
    end
    return true, nil
end

---A quest is ready to hand in when its objectives are complete. The quest
---log info carries the flag; ReadyForTurnIn / IsQuestComplete are fallbacks
---for clients that do not expose it.
local function QuestReadyForTurnIn(questId, info)
    if info and info.isComplete ~= nil then return info.isComplete == true end
    if C_QuestLog and C_QuestLog.ReadyForTurnIn then
        local ok, ready = pcall(C_QuestLog.ReadyForTurnIn, questId)
        if ok and ready ~= nil then return ready == true end
    end
    if IsQuestComplete then
        local ok, complete = pcall(IsQuestComplete, questId)
        if ok and complete ~= nil then return complete == true end
    end
    return false
end

---Walks the player's quest log entries (headers skipped).
local function ForEachLoggedQuest(callback)
    if not (C_QuestLog and C_QuestLog.GetNumQuestLogEntries) then return end
    local count = C_QuestLog.GetNumQuestLogEntries()
    for index = 1, count do
        local info
        if C_QuestLog.GetInfo then
            local ok, value = pcall(C_QuestLog.GetInfo, index)
            if ok then info = value end
        end
        if info and not info.isHeader and info.questID then
            callback(info.questID, info)
        end
    end
end

---Turn-in targets: for every completed quest, the NPC(s) that finish it.
---QuestieDB knows the finishers; the rows reuse the normal target machinery,
---so a click targets the NPC and marks it like any other target.
local function AddTurnInTargets(result, seen)
    if not ShowTurnIn() then return end
    local modules = QuestieModules()
    local db = modules and modules.QuestieDB
    if not db or not db.GetQuest then return end
    ForEachLoggedQuest(function(questId, info)
        if not QuestReadyForTurnIn(questId, info) then return end
        local ok, quest = pcall(db.GetQuest, questId)
        if not ok or type(quest) ~= "table" then return end
        local finisher = quest.Finisher
        local npcIds = finisher and finisher.NPC
        if type(npcIds) ~= "table" and type(quest.finishedBy) == "table" then
            npcIds = quest.finishedBy[1]
        end
        if type(npcIds) ~= "table" then return end
        local facts = GetLogFacts(questId)
        local questName = (facts and facts.title) or quest.name or ("Quest " .. tostring(questId))
        for _, npcId in ipairs(npcIds) do
            local npcName = GetNPCName(npcId)
            if npcName then
                AddTarget(result, seen, npcName, questName, questId, "monster", npcId, true, "сдача")
            end
        end
    end)
end

local function GatherTargets(quiet, validate)
    validate = validate ~= false
    local result, seen = {}, {}
    local modules = QuestieModules()
    local pool = modules and modules.TrackerLinePool
    local getLine = pool and pool.GetLine
    if type(getLine) ~= "function" then
        QTM_Debug("GatherTargets: TrackerLinePool.GetLine НЕ функция (Questie не загружен?)")
        return result
    end

    local lineCount, shownCount = 0, 0
    local completedCount = 0
    local mismatchCount = 0
    local typeCounts = {}

    -- Use a per-scan key to distinguish which quest/objective lines we've already
    -- seen in THIS call. Lines are reused across Quest/Section/Journey renders and
    -- `line:IsShown()` alone is not enough — the same line may hold different
    -- quest+objective data at different moments in the same render cycle.
    local lineSeen = {}
    -- Remember localized NPC names so item-objectives cannot add the same
    -- creature again from the English-only QuestieDB name table.
    local localizedByNpcId = {}
    local localizedByDbName = {}

    for index = 1, MAX_ROWS do
        local line = getLine(index)
        lineCount = lineCount + 1
        local objective, quest = line and line.Objective, line and line.Quest
        if line and line:IsShown() and objective and quest then
            shownCount = shownCount + 1
            local objType = objective.Type or objective.type or "?"
            typeCounts[objType] = (typeCounts[objType] or 0) + 1
            local questId = quest.Id or quest.id
            local objIndex = objective.Index or objective.index or 0
            local id = objective.Id or objective.id
            -- Unique key: the same quest+objective must be processed at most once
            -- per scan, but two DIFFERENT objectives of one quest must never
            -- collapse into one. Some Questie forks do not fill objective.Index —
            -- then "quest:0" alone silently swallowed every objective except the
            -- first (e.g. a two-mob quest losing its second mob). Adding the
            -- objective identity (creature id / text) keeps the per-scan dedupe
            -- for reused lines while distinguishing distinct objectives.
            -- (Lua 5.1 — no goto; use a plain flag.)
            local idPart = tostring(id or objective.Description or "")
            local lineKey = tostring(questId or "?") .. ":" .. tostring(objIndex) .. ":" .. idPart
            local duplicate = lineSeen[lineKey]
            lineSeen[lineKey] = true
            if not duplicate then
                local objectiveType = objective.Type or objective.type
                local valid, reason = ValidateLine(questId, objectiveType, objective.Description, quiet)
                if valid and objectiveCompleted(objective, line) then
                    -- Skip objectives the quest log already marks COMPLETED
                    -- (e.g. "Кабан 8/8"): their tracker lines may still be
                    -- shown, but targeting those mobs is pointless.
                    completedCount = completedCount + 1
                    if not quiet then
                        QTM_Debug("GatherTargets: объектив выполнен, пропуск — "
                            .. tostring(objective.Description or "?"))
                    end
                elseif valid then
                    -- The quest title comes from the GAME log (server truth):
                    -- the fork DB can carry wrong names for custom quests.
                    local facts = GetLogFacts(questId)
                    local questName = (facts and facts.title)
                        or quest.Name or quest.name
                        or (questId and ("Quest " .. questId)) or ""
                    if not quiet and facts and facts.title and quest.Name
                        and facts.title ~= quest.Name then
                        QTM_Debug("GatherTargets: q=" .. tostring(questId)
                            .. " — имя из журнала «" .. facts.title
                            .. "», у Questie было «" .. tostring(quest.Name) .. "»")
                    end
                    -- Exploration/scouting zones often come with Type="monster"
                    -- (or item) in Questie forks but describe a MAP AREA, not a
                    -- creature. Must be checked BEFORE the type branches below,
                    -- otherwise a monster line with an NPC id never reaches it.
                    if isExplorationType(objective.Description, objective.Text) then
                        if not quiet then
                            QTM_Debug("GatherTargets: зона разведки пропущена — " .. tostring(objective.Description or objective.Text or "?"))
                        end
                    elseif objectiveType == "monster" and id then
                        local npcName = GetNPCName(id)
                        local targetName = CreatureTargetName(objective.Description, npcName)
                        if targetName then
                            localizedByNpcId[id] = targetName
                            if npcName then localizedByDbName[string.lower(npcName)] = targetName end
                        end
                        AddTarget(result, seen, targetName, questName, questId, "monster", id, true, "строка-моб")
                    elseif objectiveType == "object" and id then
                        -- Quest objects (urns, chests, crates) are not targetable in combat
                        -- and are not what the player wants on the panel; skip them.
                    elseif objectiveType == "item" and id then
                        AddItemSources(result, seen, id, questName, questId, modules, localizedByNpcId, localizedByDbName, objective.Description, quiet)
                    elseif objectiveType == "killcredit" and type(objective.IdList) == "table" then
                        for _, npcId in ipairs(objective.IdList) do
                            local npcName = GetNPCName(npcId)
                            local localized = localizedByNpcId[npcId]
                            if not localized and type(npcName) == "string" then
                                localized = localizedByDbName[string.lower(npcName)]
                            end
                            -- No DB name for this creature: fall back to the objective
                            -- text only when it is a name, not a sentence ("Найдите…").
                            local targetName = localized or npcName
                            if not targetName then
                                local fallbackName = GetLocalizedTargetName(objective.Description, nil)
                                if fallbackName and not LooksLikeSentence(fallbackName) then
                                    targetName = fallbackName
                                end
                            end
                            AddTarget(result, seen, targetName, questName, questId, "monster", npcId, localized ~= nil, "killcredit")
                        end
                    end
                elseif not valid then
                    mismatchCount = mismatchCount + 1
                    if not quiet then
                        QTM_Debug("GatherTargets: СТРОКА ОТБРОШЕНА (чужой квест?) — " .. tostring(reason)
                            .. " | q=" .. tostring(questId)
                            .. " desc=" .. tostring(objective.Description or "?"))
                    end
                end
            end
        end
    end

    AddTurnInTargets(result, seen)

    if completedCount > 0 and not quiet then
        QTM_Debug("GatherTargets: выполненных объективов пропущено=" .. completedCount)
    end

    -- Final guard: one creature can reach this list twice — from a tracker objective
    -- (localized wording) and from a QuestieDB item-source lookup (English-only name).
    -- Those records may even carry different entity ids, so the reliable key is the
    -- normalized English database name, not the id.
    local englishNameCache = {}

    local function englishOf(entityId)
        if not entityId then return nil end
        if englishNameCache[entityId] == nil then
            englishNameCache[entityId] = GetNPCName(entityId)
        end
        return englishNameCache[entityId]
    end

    local function identityOf(target)
        local englishName = target.entityType == "monster" and englishOf(target.entityId) or nil
        -- Prefer the localized spelling when this creature already has one.
        if type(englishName) == "string" and englishName ~= "" then
            local mapped = localizedByNpcId[target.entityId]
                or localizedByDbName[string.lower(englishName)]
            if mapped then
                target.name = mapped
                target.localizedName = true
            end
        end
        -- Identity is the DISPLAYED name: two drops of one quest item may carry
        -- different NPC ids (one with a localized name, one English-only), and only
        -- the shown wording reliably identifies them as the same list entry.
        return string.lower(target.name)
    end

    local finalResult = {}
    local byQuestAndName = {}

    for _, target in ipairs(result) do
        local identity = identityOf(target)
        local questKey = tostring(target.questId or "")
        local bucket = byQuestAndName[questKey]
        if not bucket then
            bucket = {}
            byQuestAndName[questKey] = bucket
        end

        local duplicate = false
        for index, existing in ipairs(bucket) do
            if identity == existing.identity then
                duplicate = true
                -- Keep the localized/longer spelling, drop the English-only variant.
                if existing.target.localizedName and not target.localizedName then
                    -- existing wins; nothing to do
                elseif target.localizedName and not existing.target.localizedName then
                    bucket[index].target.name = target.name
                    bucket[index].target.localizedName = true
                end
                break
            end
        end

        if not duplicate then
            bucket[#bucket + 1] = { identity = identity, target = target }
            finalResult[#finalResult + 1] = target
        end
    end

    -- Nameplates and the client's creature DB carry the exact creature names
    -- the client displays, and the npc id tells us which creature it is. The
    -- tracker often shows a generic male wording ("Вор Синдиката") while the
    -- spawned mob is female ("Воровка из Синдиката") — /target only knows
    -- the real name.
    local plateNames = NearbyCreatureNames()
    local plateCount, renamedCount = 0, 0
    local firstOld, firstNew
    for npcId in pairs(plateNames) do plateCount = plateCount + 1 end
    for _, target in ipairs(finalResult) do
        if target.entityType == "monster" and target.entityId then
            local oldName = target.name
            local exact = plateNames[target.entityId]
            if exact and not TextMentionsName(exact, oldName) then
                exact = nil -- a misparsed GUID must never rename the row
            end
            if not exact then
                local clientName = GetClientCreatureName(target.entityId)
                if clientName and (HasNonAscii(clientName) or not HasNonAscii(oldName)) then
                    exact = clientName
                end
            end
            if exact and exact ~= oldName then
                target.name = exact
                target.localizedName = true
                if not firstOld then firstOld, firstNew = oldName, exact end
                renamedCount = renamedCount + 1
            end
        end
    end
    if renamedCount > 0 then
        -- Persistent (SavedVariables) sample: the debug log is wiped on open.
        QTM_Diag("nameFix", string.format("%d: %s -> %s", renamedCount, firstOld, firstNew))
    end
    if not quiet and (plateCount > 0 or renamedCount > 0) then
        QTM_Debug(string.format("GatherTargets: неймлейтов=%d, имён уточнено=%d", plateCount, renamedCount))
    end

    -- On a Russian client /target searches by the names THE CLIENT displays,
    -- so an English-only name (an unlocalized QuestieDB entry from item
    -- sources or killcredit lists) can never be matched anyway. Drop such
    -- targets: their localized twins are already in the list, and the ones
    -- without a localized twin are unusable for macros.
    local isRuClient = GetLocale and GetLocale() == "ruRU"
    if isRuClient then
        local kept, droppedCount = {}, 0
        for _, target in ipairs(finalResult) do
            if HasNonAscii(target.name) then
                kept[#kept + 1] = target
            else
                droppedCount = droppedCount + 1
                if not quiet then
                    QTM_Debug("GatherTargets: английское имя пропущено (ruRU) — " .. tostring(target.name))
                end
            end
        end
        if droppedCount > 0 then
            QTM_Debug("GatherTargets: английских имён пропущено=" .. droppedCount)
            finalResult = kept
        end
    end

    if not quiet then
        QTM_Debug(string.format(
            "GatherTargets: строк=%d видимых=%d типов=%s чужих=%d целей=%d",
            lineCount, shownCount,
            (function() local parts={} for t,c in pairs(typeCounts) do parts[#parts+1]=t.."="..c end return #parts>0 and table.concat(parts,",") or "нет" end)(),
            mismatchCount, #finalResult
        ))
        if #finalResult == 0 and shownCount > 0 then
            QTM_Debug("GatherTargets: строки есть, но целей 0 — проверьте objective.Type/IdList")
        elseif shownCount == 0 then
            QTM_Debug("GatherTargets: трекер пуст или строки скрыты")
        end
    end

    -- Safety valve: if the accuracy guard rejected every line while the
    -- tracker clearly had lines, the client's quest-log facts are likely
    -- non-standard — rerun once without the guard so the panel stays alive.
    if validate and #finalResult == 0 and mismatchCount > 0 and shownCount > 0 then
        QTM_Debug("GatherTargets: все строки отбракованы проверкой — повтор без проверки")
        return GatherTargets(quiet, false)
    end
    return finalResult
end

---Scrollbar follows the panel opacity, but never vanishes completely:
---at least 1% alpha is kept so it stays findable.
local function ApplyAuxOpacity(alpha)
    local a = math.max(0.01, alpha)
    if frame and frame.track then
        frame.track:SetBackdropColor(THEME.trackBg[1], THEME.trackBg[2], THEME.trackBg[3], a)
        frame.track:SetBackdropBorderColor(THEME.trackBorder[1], THEME.trackBorder[2], THEME.trackBorder[3], a)
    end
    if slider then slider:SetAlpha(a) end
end

---Theme colours on the main panel (background, header, accent, scrollbar).
---The panel background alpha follows the opacity setting; buttons and rows
---stay fully opaque, while the scrollbar and resize grip fade with it.
local function ApplyTheme()
    if not frame then return end
    local t = THEME
    local a = PanelOpacity()
    frame:SetBackdropColor(t.frameBg[1], t.frameBg[2], t.frameBg[3], a)
    frame:SetBackdropBorderColor(t.frameBorder[1], t.frameBorder[2], t.frameBorder[3], 1)
    if frame.header then frame.header:SetColorTexture(t.header[1], t.header[2], t.header[3], 1) end
    if frame.headerLine then frame.headerLine:SetColorTexture(t.accent[1], t.accent[2], t.accent[3], 1) end
    if frame.title then frame.title:SetTextColor(t.title[1], t.title[2], t.title[3]) end
    if frame.status then frame.status:SetTextColor(t.status[1], t.status[2], t.status[3]) end
    if slider and slider.thumb then
        slider.thumb:SetColorTexture(t.accent[1], t.accent[2], t.accent[3], 1)
    end
    if frame.settings then
        if frame.settings.restyle then
            frame.settings.restyle()
        else
            frame.settings:SetBackdropColor(t.menuBg[1], t.menuBg[2], t.menuBg[3], 1)
            frame.settings:SetBackdropBorderColor(t.menuBorder[1], t.menuBorder[2], t.menuBorder[3], 1)
        end
    end
    ApplyAuxOpacity(a)
end

---Opacity: the panel backdrop plus the scrollbar (floored at 1%), never the
---buttons or the resize grip.
local function ApplyOpacity()
    if not frame then return end
    local t = THEME
    local a = PanelOpacity()
    frame:SetBackdropColor(t.frameBg[1], t.frameBg[2], t.frameBg[3], a)
    ApplyAuxOpacity(a)
end

---Text scale on every row (and the status line). Row heights reflow after.
local function ApplyTextScale()
    local s = TextScale()
    for _, row in ipairs(rows) do
        ApplyFontScale(row.label, s)
        ApplyFontScale(row.questLabel, s)
    end
    if frame and frame.status then ApplyFontScale(frame.status, s) end
    if frame and frame.title then ApplyFontScale(frame.title, s) end
    if frame and frame.settings then
        for _, fs in ipairs(frame.settings.scalable or {}) do ApplyFontScale(fs, s) end
    end
    if frame then LayoutRows() end
end

---Window scale of the whole main panel. Protected in combat (the panel holds
---secure buttons), so it is refused there and reported instead.
local function ApplyWindowScale()
    if not frame then return end
    if InCombatLockdown() then
        QTM_Debug("Масштаб окна: в бою нельзя")
        return false
    end
    frame:SetScale(WindowScale())
    return true
end

---Smooth fade-in when the panel is shown (0.15 s). Falls back to an instant
---show on clients without animation support.
local function ShowPanelAnimated()
    if not frame then return end
    frame:Show()
    if not frame.CreateAnimationGroup then return end
    local group = frame:CreateAnimationGroup("QTMFadeIn")
    local alpha = group:CreateAnimation("Alpha")
    alpha:SetFromAlpha(0)
    alpha:SetToAlpha(1)
    alpha:SetDuration(0.15)
    alpha:SetSmoothing("OUT")
    group:SetScript("OnFinished", function()
        frame:SetAlpha(1)
        -- The fade leaves the backdrop ignoring the saved opacity on this
        -- client: repaint it so the panel keeps the configured transparency.
        ApplyOpacity()
    end)
    group:Play()
end

---The settings menu lives under UIParent (so panel scaling never distorts
---it); hide it explicitly whenever the main panel is hidden.
local function HideSettingsMenu()
    if frame and frame.settings then frame.settings:Hide() end
end

---Registers the secure combat-visibility driver. The driver runs a restricted
---snippet, so the panel can be hidden in combat without tainting (a plain
---Hide() on a frame holding secure buttons is blocked there). Protected calls
---are skipped in combat: the driver is (re)registered after the fight.
local function SyncCombatAutoHide()
    if not frame or not frame.miniPanel or InCombatLockdown() then
        QTM_Diag("driver", "skip (combat or no panel)")
        return
    end
    -- Only manage the driver while the window is in its normal (expanded)
    -- state: minimizing/closing has its own saved state and the driver must
    -- not force the panel back open afterwards.
    local state = QuestieTargetMarkerDB.windowState or "normal"
    if AutoHideInCombat() and state == "normal" then
        local ok, err = pcall(RegisterStateDriver, frame, "combathide", "[combat] hide; show")
        QTM_Diag("driver", ok and "registered" or ("register error: " .. tostring(err)))
        QTM_Diag("registerType", type(RegisterStateDriver))
        QTM_Debug("Автоскрытие в бою: драйвер включён")
    else
        UnregisterStateDriver(frame, "combathide")
        QTM_Diag("driver", "unregistered (setting=" .. tostring(AutoHideInCombat()) .. ", state=" .. state .. ")")
        QTM_Debug("Автоскрытие в бою: драйвер выключен (настройка="
            .. tostring(AutoHideInCombat()) .. ", состояние=" .. state .. ")")
    end
end

local function CreateRow(index)
    local row = CreateFrame("Button", nil, content, "SecureActionButtonTemplate,BackdropTemplate")
    row:SetSize(content:GetWidth() - 10, ROW_HEIGHT)
    -- Rows are centred horizontally inside the scroll content, not pinned to its left edge.
    row:SetPoint("TOP", content, "TOP", 0, -(index - 1) * (ROW_HEIGHT + ROW_GAP))
    row:SetBackdrop({bgFile="Interface/Buttons/WHITE8X8", edgeFile="Interface/Buttons/WHITE8X8", tile=false, edgeSize=1, insets={left=1,right=1,top=1,bottom=1}})
    row:SetBackdropColor(0.055, 0.07, 0.09, 1)
    row:SetBackdropBorderColor(0.17, 0.22, 0.27, 1)
    -- Zebra striping: even rows get a slightly lighter background (set in
    -- Refresh); OnLeave restores it after hover.
    row.zebra = false
    row.glow = row:CreateTexture(nil, "BACKGROUND")
    row.glow:SetPoint("TOPLEFT", row, "TOPLEFT", 1, -1)
    row.glow:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -1, 1)
    row.glow:SetColorTexture(0.08, 0.11, 0.14, 0.5)
    row.accent = row:CreateTexture(nil, "ARTWORK")
    row.accent:SetPoint("TOPLEFT", row, "TOPLEFT", 2, -5)
    row.accent:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 2, 5)
    row.accent:SetWidth(3)
    row.accent:SetColorTexture(0.95, 0.55, 0.2, 1)
    row.questLabel = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    row.questLabel:SetPoint("TOPLEFT", row, "TOPLEFT", 13, -6)
    row.questLabel:SetPoint("TOPRIGHT", row, "TOPRIGHT", -10, -6)
    row.questLabel:SetJustifyH("LEFT")
    row.questLabel:SetJustifyV("TOP")
    row.questLabel:SetTextColor(0.63, 0.72, 0.79)
    row.questLabel:SetWordWrap(false)
    CaptureBaseSize(row.questLabel)
    ApplyFontScale(row.questLabel, TextScale())
    row.label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    row.label:SetPoint("TOPLEFT", row, "TOPLEFT", 13, -22)
    row.label:SetPoint("TOPRIGHT", row, "TOPRIGHT", -10, -22)
    row.label:SetJustifyH("LEFT")
    row.label:SetJustifyV("TOP")
    -- Long target names wrap to a second line instead of being clipped by the window.
    row.label:SetWordWrap(true)
    row.label:SetTextColor(0.94, 0.96, 0.98)
    CaptureBaseSize(row.label)
    ApplyFontScale(row.label, TextScale())
    -- Execution and rotation are split across two different events so they
    -- can never interfere: the secure OnClick fires on mouse DOWN and runs
    -- the body armed earlier (refresh-time arming is the proven write path);
    -- OnMouseUp fires later on RELEASE and re-arms both directions (ЛКМ
    -- вперёд, ПКМ назад). The "macro" attribute is deliberately NOT used: on
    -- some clients it shadows macrotext and RunMacro-by-name fails silently,
    -- killing all clicks.
    row:RegisterForClicks("AnyDown")
    row:EnableMouseWheel(true)
    row:SetScript("OnMouseWheel", function(_, delta)
        if scrollFrame then
            local current = scrollFrame:GetVerticalScroll()
            local maxScroll = math.max(0, content:GetHeight() - scrollFrame:GetHeight())
            scrollFrame:SetVerticalScroll(math.max(0, math.min(maxScroll, current - delta * 70)))
        end
    end)
    row:SetAttribute("type", "macro")
    row:SetAttribute("macrotext1", "")
    row:SetAttribute("macrotext2", "")
    row:SetScript("OnMouseUp", function(self, mouseButton)
        -- Re-arm AFTER the click: the secure OnClick on DOWN has already
        -- executed the armed body. ЛКМ = вперёд по списку, ПКМ = назад;
        -- only these two buttons affect the cycle (middle/side ignored).
        -- Runs on RELEASE, so it never races the DOWN-time secure execution.
        if mouseButton ~= "LeftButton" and mouseButton ~= "RightButton" then return end
        -- A corpse must never stay selected: clear it here as well, since the
        -- secure body's [dead] check can miss (e.g. a ghost or a stale unit).
        if not InCombatLockdown() and UnitExists("target") then
            local okDead, isDead = pcall(UnitIsDeadOrGhost, "target")
            if okDead and isDead then pcall(ClearTarget) end
        end
        local bodies = self.cycleBodies
        if not bodies or #bodies == 0 then return end
        if InCombatLockdown() then return end -- insecure writes are blocked in combat
        local questKey = self.questKey
        if not questKey then return end
        local state = cycleState[questKey]
        if not state then
            state = { names = self.cycleNames, index = 0 }
            cycleState[questKey] = state
        end
        local position = (mouseButton == "RightButton")
            and (self.cycleRmbIndex or 0)
            or (self.cycleLmbIndex or 0)
        state.index = position
        ArmDirectional(self, bodies, self.cycleNames, position)
        -- The new wording can wrap to more lines than the old one: reflow row
        -- heights right now instead of waiting for the next refresh.
        if #bodies > 1 then LayoutRows() end
        QTM_Debug("клик (" .. tostring(mouseButton) .. "): позиция " .. (position or 0)
            .. "/" .. #bodies .. " — "
            .. tostring(self.cycleNames and self.cycleNames[position] or "?"))
    end)
    row:SetScript("PostClick", function(self, mouseButton)
        -- Diagnostic: if this line appears in /qtmdump, the secure click WAS
        -- processed and the armed body ran; a missing line means the client
        -- did not process the click as a secure action at all.
        local attr = (mouseButton == "RightButton") and "macrotext2" or "macrotext1"
        local bodyText = self:GetAttribute(attr)
        QTM_Debug("PostClick (" .. tostring(mouseButton) .. "): исполнено, телоБайт="
            .. tostring(bodyText and #bodyText or 0)
            .. ", бой=" .. tostring(InCombatLockdown() == 1))
    end)
    row:SetScript("OnEnter", function(self)
        -- Hover only highlights the row; no tooltip popup is shown.
        self:SetBackdropColor(0.10, 0.13, 0.17, 1)
        self:SetBackdropBorderColor(1, 0.68, 0.22, 1)
    end)
    row:SetScript("OnLeave", function(self)
        local r, g, b = self.borderR or 0.38, self.borderG or 0.4, self.borderB or 0.46
        self:SetBackdropColor(0.055, 0.07, 0.09, 1)
        self:SetBackdropBorderColor(r, g, b, 1)
    end)
    rows[index] = row
    return row
end

---Shifts the quest rows down while a status message is visible, so the
---message gets its own strip between the header and the list instead of
---drawing behind the first rows. active=false restores the tight layout.
local function SetStatusStripOffset(active)
    if not scrollFrame then return end
    local yOffset = active and -80 or -50
    scrollFrame:ClearAllPoints()
    scrollFrame:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, yOffset)
    scrollFrame:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -34, 12)
    scrollFrame:UpdateScrollChildRect()
end

Refresh = function(quiet)
    if not quiet then
        QTM_DebugSection("Refresh")
    end
    if not frame or not frame.status then
        -- The panel was never built (missed ADDON_LOADED/PLAYER_LOGIN) or is partial.
        -- Discard any partial frame and rebuild.
        if frame and not frame.status then
            frame = nil
        end
        if not quiet then QTM_Debug("Refresh: панель не построена — строю сейчас") end
        local okBuild, errBuild = pcall(BuildPanel)
        if not okBuild then
            QTM_Debug("ОШИБКА BuildPanel (из Refresh): " .. tostring(errBuild))
            return
        end
        if not frame or not frame.status then
            QTM_Debug("Refresh: панель всё ещё не готова, выход")
            return
        end
    end
    if InCombatLockdown() then
        QTM_Debug("Refresh: в бою, откладываю")
        refreshPending = true
        return
    end
    refreshPending = false
    local gatherStart = ProfStart()
    local gathered = GatherTargets(quiet)
    local gatherMs = ProfMs(gatherStart)
    -- Two lists switched by the header checkbox: active targets and finished
    -- (turn-in) targets. AddTurnInTargets tags hand-in targets with origin.
    local targets = {}
    for _, target in ipairs(gathered) do
        if (target.origin == "сдача") == showFinishedList then
            targets[#targets + 1] = target
        end
    end
    QTM_Debug(string.format("Refresh: целей собрано=%d, показано=%d (GatherTargets %.1f ms)", #gathered, #targets, gatherMs))
    -- One button per quest: merge all mobs of a quest into a single group, so
    -- a quest with several creatures is one click and one macro.
    local groups, groupById = {}, {}
    for _, target in ipairs(targets) do
        local key = tostring(target.questId or target.quest)
        local group = groupById[key]
        if not group then
            group = { questId = target.questId, quest = target.quest, targets = {}, seenNames = {} }
            groupById[key] = group
            groups[#groups + 1] = group
        end
        -- The macro targets by name, so a repeated display name adds nothing.
        if not group.seenNames[target.name] then
            group.seenNames[target.name] = true
            group.targets[#group.targets + 1] = target
        end
    end
    local groupByZone = GroupByZone()
    if groupByZone then SortGroupsByZone(groups) end
    HideRows()
    if not frame then return end
    if #targets == 0 then
        frame.status:SetText(showFinishedList and QuestieTargetMarkerLocale.STATUS_NO_TURNIN or QuestieTargetMarkerLocale.STATUS_NO_TARGETS)
        frame.status:Show()
        SetStatusStripOffset(true)
        content:SetHeight(1)
        scrollFrame:SetVerticalScroll(0)
        scrollFrame:UpdateScrollChildRect()
        if slider then
            slider:SetMinMaxValues(0, 0)
            slider:SetValue(0)
            slider:Hide()
        end
        return
    end
    frame.status:Hide()

    local questColors = {}
    local colorIndex = 0
    local lastZoneShown
    local displayIndex = 0
    for i = 1, math.min(#groups, MAX_ROWS) do
        local group = groups[i]
        local questKey = tostring(group.questId or "")
        if not questColors[questKey] then
            colorIndex = colorIndex + 1
            local hue = ((colorIndex - 1) * 0.61803398875) % 1
            local r, g, b = 0.5 + 0.5 * math.cos(6.28318 * hue), 0.5 + 0.5 * math.cos(6.28318 * (hue + 0.3333)), 0.5 + 0.5 * math.cos(6.28318 * (hue + 0.6667))
            questColors[questKey] = {r, g, b}
        end

        displayIndex = displayIndex + 1
        local row = rows[displayIndex] or CreateRow(displayIndex)
        if groupByZone then
            if group.zoneName and group.zoneName ~= lastZoneShown then
                row.zoneHeaderText = group.zoneName
                lastZoneShown = group.zoneName
            else
                row.zoneHeaderText = nil
            end
        else
            row.zoneHeaderText = nil
        end
        -- Collapsed zones keep only their caption (LayoutRows draws it even
        -- for hidden rows); their quest rows stay hidden.
        local collapsedRow = groupByZone and IsZoneCollapsed(group.zoneName)
        row.questLabel:SetText(group.quest ~= "" and group.quest or QuestieTargetMarkerLocale.TARGET_OF_QUEST)
        -- The row lists every mob merged into this quest's macro.
        local namesList = {}
        for _, target in ipairs(group.targets) do
            namesList[#namesList + 1] = target.name
        end
        local labelText
        if #namesList <= 3 then
            labelText = table.concat(namesList, ", ")
        else
            labelText = namesList[1] .. ", " .. namesList[2] .. ", " .. namesList[3] .. string.format(QuestieTargetMarkerLocale.ROW_MORE, #namesList - 3)
        end
        row.label:SetText(labelText ~= "" and labelText or QuestieTargetMarkerLocale.TARGET_LABEL)
        local color = questColors[questKey]
        local theme = THEME
        row.accent:SetColorTexture(color[1], color[2], color[3], 1)
        -- Zebra striping: every second visible row is slightly lighter.
        row.zebra = (displayIndex % 2 == 0)
        row:SetBackdropColor(theme.rowBg[1], theme.rowBg[2], theme.rowBg[3], 1)
        row.questLabel:SetTextColor(theme.quest[1], theme.quest[2], theme.quest[3])
        row.label:SetTextColor(theme.label[1], theme.label[2], theme.label[3])
        row.borderR, row.borderG, row.borderB = color[1] * 0.68 + 0.18, color[2] * 0.68 + 0.18, color[3] * 0.68 + 0.18
        row:SetBackdropBorderColor(row.borderR, row.borderG, row.borderB, 1)
        row.glow:SetColorTexture(color[1] * 0.14, color[2] * 0.14, color[3] * 0.14, 0.45)
        if row.zebra then
            row.glow:SetColorTexture(color[1] * 0.14 + 0.03, color[2] * 0.14 + 0.03, color[3] * 0.14 + 0.035, 0.45)
        end
        -- Pure macrotext (v2): no saved macros at all. The ROW cycles its
        -- targets directionally: ЛКМ = следующая цель (вперёд), ПКМ =
        -- предыдущая (назад); обе стороны закольцованы. Position survives
        -- the 2-second auto-refresh via cycleState.
        local rowBodies, rowNames = {}, {}
        for _, target in ipairs(group.targets) do
            rowBodies[#rowBodies + 1] = TargetMacroBody(target.name)
            rowNames[#rowNames + 1] = target.name
        end
        if #rowBodies > 0 then
            row:SetAttribute("type", "macro")
            -- Sync the click-cycle with the persistent per-quest state: the
            -- position survives the 2-second auto-refresh; it resets only when
            -- the target list itself changed (new objective, quest done...).
            local questKey = tostring(group.questId or group.quest)
            local state = cycleState[questKey]
            local sameList = state ~= nil and state.names ~= nil and #state.names == #rowNames
            if sameList then
                for nameIndex = 1, #rowNames do
                    if state.names[nameIndex] ~= rowNames[nameIndex] then
                        sameList = false
                        break
                    end
                end
            end
            if not sameList then
                cycleState[questKey] = { names = rowNames, index = 0 }
            else
                if (state.index or 0) > #rowNames then state.index = #rowNames end
                state.names = rowNames
                state.index = state.index or 0
            end
            row.questKey = questKey
            row.cycleBodies = rowBodies
            row.cycleNames = rowNames
            row:EnableMouse(true)
            row:SetAlpha(1)
            ArmDirectional(row, rowBodies, rowNames, cycleState[questKey].index or 0)
        else
            row:SetAttribute("type", "macro")
            row.cycleBodies = nil
            row.cycleNames = nil
            row:EnableMouse(false)
            row:SetAlpha(0.45)
        end
        row:SetShown(not collapsedRow)
    end
    if not quiet then
        QTM_Debug("Refresh: квестов=" .. #groups)
    end
    -- Status is transient: hide stale warnings from previous refreshes.
    frame.status:Hide()
    SetStatusStripOffset(false)
    -- One reflow path: applies restored width/height immediately on login too.
    LayoutRows()
end

---Converts HSV to RGB (for the rainbow shimmer on the mini panel).
local function HSVtoRGB(h, s, v)
    h = h % 1
    local i = math.floor(h * 6)
    local f = h * 6 - i
    local p = v * (1 - s)
    local q = v * (1 - f * s)
    local t = v * (1 - (1 - f) * s)
    i = i % 6
    if i == 0 then return v, t, p
    elseif i == 1 then return q, v, p
    elseif i == 2 then return p, v, t
    elseif i == 3 then return p, q, v
    elseif i == 4 then return t, p, v
    else return v, p, q end
end

-- =============================================================================
-- SETTINGS MENU: opened by the "S" button in the header. Sliders first:
--   1. window opacity   2. text scale   3. window scale   4. zone text scale
-- then the feature checkboxes:
--   5. turn-in targets  6. group by zone  7. auto-hide in combat
--   8. debug log
-- =============================================================================
local function CreateSettingsMenu()
    local L = QuestieTargetMarkerLocale
    local t = THEME
    local menu = CreateFrame("Frame", "QTMSettingsMenu", UIParent, "BackdropTemplate")
    menu:SetSize(300, 382)
    menu:SetPoint("CENTER", frame, "CENTER", 0, 0)
    menu:SetFrameStrata("DIALOG")
    menu:SetMovable(true)
    menu:SetClampedToScreen(true)
    menu:EnableMouse(true)
    menu:RegisterForDrag("LeftButton")
    menu:SetScript("OnDragStart", function(self) self:StartMoving() end)
    menu:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
    menu:SetBackdrop({bgFile="Interface/Buttons/WHITE8X8", edgeFile="Interface/Buttons/WHITE8X8", tile=false, edgeSize=1, insets={left=1,right=1,top=1,bottom=1}})
    menu.scalable = {}
    menu.captions = {}
    menu.valueTexts = {}
    menu.buttons = {}
    menu.sliders = {}

    -- Header strip + accent line, exactly like the main window.
    menu.header = menu:CreateTexture(nil, "ARTWORK")
    menu.header:SetPoint("TOPLEFT", menu, "TOPLEFT", 2, -2)
    menu.header:SetPoint("TOPRIGHT", menu, "TOPRIGHT", -2, -2)
    menu.header:SetHeight(28)
    menu.headerLine = menu:CreateTexture(nil, "ARTWORK")
    menu.headerLine:SetPoint("BOTTOMLEFT", menu.header, "BOTTOMLEFT", 0, 0)
    menu.headerLine:SetPoint("BOTTOMRIGHT", menu.header, "BOTTOMRIGHT", 0, 0)
    menu.headerLine:SetHeight(2)

    menu.title = menu:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    menu.title:SetPoint("TOPLEFT", menu, "TOPLEFT", 12, -8)
    menu.title:SetText(L.SETTINGS_TITLE)
    menu.scalable[#menu.scalable + 1] = menu.title
    CaptureBaseSize(menu.title)

    local close = CreateFrame("Button", nil, menu)
    close:SetSize(20, 20)
    close:SetPoint("TOPRIGHT", menu, "TOPRIGHT", -6, -6)
    close:SetFrameLevel(menu:GetFrameLevel() + 5)
    close:EnableMouse(true)
    close:RegisterForClicks("LeftButtonUp")
    menu.closeLbl = close:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    menu.closeLbl:SetPoint("CENTER", 0, 1)
    menu.closeLbl:SetText("X")
    close:SetScript("OnEnter", function() menu.closeLbl:SetTextColor(1, 0.45, 0.3) end)
    close:SetScript("OnLeave", function() menu.closeLbl:SetTextColor(0.65, 0.72, 0.78) end)
    close:SetScript("OnClick", function() menu:Hide() end)

    -- One caption line + room for the control underneath.
    local function NewRow(y)
        local row = CreateFrame("Frame", nil, menu)
        row:SetPoint("TOPLEFT", menu, "TOPLEFT", 14, y)
        row:SetPoint("TOPRIGHT", menu, "TOPRIGHT", -14, y)
        row:SetHeight(40)
        row.label = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        row.label:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
        menu.scalable[#menu.scalable + 1] = row.label
        menu.captions[#menu.captions + 1] = row.label
        CaptureBaseSize(row.label)
        return row
    end

    local function NewSlider(row, minV, maxV, value, fmt, onChange)
        local track = CreateFrame("Frame", nil, row, "BackdropTemplate")
        track:SetSize(190, 8)
        track:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 6)
        track:SetBackdrop({bgFile="Interface/Buttons/WHITE8X8", edgeFile="Interface/Buttons/WHITE8X8", tile=false, edgeSize=1, insets={left=1,right=1,top=1,bottom=1}})
        track:SetBackdropColor(t.trackBg[1], t.trackBg[2], t.trackBg[3], 1)
        track:SetBackdropBorderColor(t.trackBorder[1], t.trackBorder[2], t.trackBorder[3], 1)
        local sl = CreateFrame("Slider", nil, track)
        sl:SetOrientation("HORIZONTAL")
        sl:SetPoint("TOPLEFT", track, "TOPLEFT", 0, 0)
        sl:SetPoint("BOTTOMRIGHT", track, "BOTTOMRIGHT", 0, 0)
        sl:SetMinMaxValues(minV, maxV)
        sl:SetValueStep(1)
        if sl.SetObeyStepOnDrag then sl:SetObeyStepOnDrag(true) end
        local thumb = sl:CreateTexture(nil, "ARTWORK")
        thumb:SetSize(10, 16)
        thumb:SetColorTexture(t.accent[1], t.accent[2], t.accent[3], 1)
        sl:SetThumbTexture(thumb)
        local val = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        val:SetPoint("LEFT", track, "RIGHT", 10, 0)
        menu.scalable[#menu.scalable + 1] = val
        menu.valueTexts[#menu.valueTexts + 1] = val
        menu.sliders[#menu.sliders + 1] = { track = track, thumb = thumb }
        CaptureBaseSize(val)
        sl.valueText, sl.fmt = val, fmt
        sl:SetValue(value)
        val:SetText(fmt(value))
        sl.ready = true
        sl:SetScript("OnValueChanged", function(self, v)
            v = math.floor(v + 0.5)
            self.valueText:SetText(self.fmt(v))
            if self.ready then onChange(v, self) end
        end)
        return sl
    end

    -- Button styled like the panel rows (backdrop + hover accent), not the
    -- default Blizzard button template.
    local function NewButton(row, text, onClick)
        local btn = CreateFlatButton(row, 190, 22, text, onClick)
        btn:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 2)
        menu.scalable[#menu.scalable + 1] = btn.label
        CaptureBaseSize(btn.label)
        menu.buttons[#menu.buttons + 1] = btn
        return btn
    end

    ---Small square checkbox right after the caption text. onToggle gets the
    ---new checked state; the box is filled with the accent check texture.
    local function NewCheckbox(row, checked, onToggle)
        local cb = CreateFrame("Button", nil, row, "BackdropTemplate")
        cb:SetSize(16, 16)
        cb:SetPoint("LEFT", row.label, "RIGHT", 10, 0)
        cb:SetBackdrop({bgFile="Interface/Buttons/WHITE8X8", edgeFile="Interface/Buttons/WHITE8X8", tile=false, edgeSize=1, insets={left=1,right=1,top=1,bottom=1}})
        cb:SetBackdropColor(THEME.rowBg[1], THEME.rowBg[2], THEME.rowBg[3], 1)
        cb:SetBackdropBorderColor(THEME.menuBorder[1], THEME.menuBorder[2], THEME.menuBorder[3], 1)
        cb.mark = cb:CreateTexture(nil, "ARTWORK")
        cb.mark:SetAllPoints()
        cb.mark:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
        cb.mark:SetVertexColor(THEME.accent[1], THEME.accent[2], THEME.accent[3], 1)
        cb.checked = checked == true
        local function Update()
            cb.mark:SetShown(cb.checked)
        end
        Update()
        cb:SetScript("OnEnter", function(self)
            self:SetBackdropBorderColor(1, 0.68, 0.22, 1)
        end)
        cb:SetScript("OnLeave", function(self)
            self:SetBackdropBorderColor(THEME.menuBorder[1], THEME.menuBorder[2], THEME.menuBorder[3], 1)
        end)
        cb:SetScript("OnClick", function(self)
            self.checked = not self.checked
            Update()
            if onToggle then onToggle(self.checked) end
        end)
        return cb
    end

    -- Sliders first: appearance and text scales
    -- 1) Window opacity: the panel backdrop only, buttons stay opaque
    local row1 = NewRow(-40)
    row1.label:SetText(L.SETTINGS_OPACITY)
    NewSlider(row1, 5, 100, math.floor(PanelOpacity() * 100 + 0.5), function(v) return v .. "%" end,
        function(v)
            QuestieTargetMarkerDB.opacity = v / 100
            ApplyOpacity()
        end)

    -- 2) Text scale
    local row2 = NewRow(-84)
    row2.label:SetText(L.SETTINGS_TEXT_SCALE)
    NewSlider(row2, 80, 160, math.floor(TextScale() * 100 + 0.5), function(v) return v .. "%" end,
        function(v)
            QuestieTargetMarkerDB.textScale = v / 100
            ApplyTextScale()
        end)

    -- 3) Window scale (protected in combat)
    local row3 = NewRow(-128)
    row3.label:SetText(L.SETTINGS_WINDOW_SCALE)
    NewSlider(row3, 80, 140, math.floor(WindowScale() * 100 + 0.5), function(v) return v .. "%" end,
        function(v)
            if InCombatLockdown() then
                if DEFAULT_CHAT_FRAME then
                    DEFAULT_CHAT_FRAME:AddMessage("|cffFFAA00QTM|r " .. L.SETTINGS_COMBAT)
                end
                return
            end
            QuestieTargetMarkerDB.windowScale = v / 100
            ApplyWindowScale()
        end)

    -- 4) Zone caption text scale (independent from the rows' text scale)
    local row4 = NewRow(-172)
    row4.label:SetText(L.SETTINGS_ZONETEXT)
    NewSlider(row4, 80, 160, math.floor(ZoneTextScale() * 100 + 0.5), function(v) return v .. "%" end,
        function(v)
            QuestieTargetMarkerDB.zoneTextScale = v / 100
            LayoutRows()
        end)

    -- Checkboxes below: feature toggles (compact rows, one line each)
    -- 5) Turn-in targets toggle
    local row5 = NewRow(-216)
    row5:SetHeight(24)
    row5.label:SetText(L.SETTINGS_TURNIN)
    NewCheckbox(row5, ShowTurnIn(), function(checked)
        QuestieTargetMarkerDB.showTurnIn = checked
        -- The list switch in the header only makes sense with turn-in targets.
        if frame and frame.listToggle then
            if not checked and showFinishedList then
                showFinishedList = false
                frame.listToggle.mark:SetShown(false)
            end
            frame.listToggle:SetShown(checked)
        end
        if not InCombatLockdown() then Refresh(true) end
    end)

    -- 6) Group by zone toggle
    local row6 = NewRow(-246)
    row6:SetHeight(24)
    row6.label:SetText(L.SETTINGS_ZONEGROUP)
    NewCheckbox(row6, GroupByZone(), function(checked)
        QuestieTargetMarkerDB.groupByZone = checked
        if not InCombatLockdown() then Refresh(true) end
    end)

    -- 7) Auto-hide in combat toggle
    local row7 = NewRow(-276)
    row7:SetHeight(24)
    row7.label:SetText(L.SETTINGS_COMBATHIDE)
    NewCheckbox(row7, AutoHideInCombat(), function(checked)
        QuestieTargetMarkerDB.autoHideInCombat = checked
        SyncCombatAutoHide()
        if not InCombatLockdown() then Refresh(true) end
    end)

    -- 8) Debug log (bottom row)
    local row8 = NewRow(-306)
    row8.label:SetText(L.SETTINGS_DEBUG)
    NewButton(row8, L.SETTINGS_DEBUG_OPEN, function() QTM_DebugShow() end)

    -- Recolours every menu element from the fixed palette. Called once at
    -- creation and again from ApplyTheme on appearance updates.
    menu.restyle = function()
        local nt = THEME
        menu:SetBackdropColor(nt.menuBg[1], nt.menuBg[2], nt.menuBg[3], 1)
        menu:SetBackdropBorderColor(nt.menuBorder[1], nt.menuBorder[2], nt.menuBorder[3], 1)
        menu.header:SetColorTexture(nt.header[1], nt.header[2], nt.header[3], 1)
        menu.headerLine:SetColorTexture(nt.accent[1], nt.accent[2], nt.accent[3], 1)
        menu.title:SetTextColor(nt.title[1], nt.title[2], nt.title[3])
        for _, caption in ipairs(menu.captions) do
            caption:SetTextColor(nt.quest[1], nt.quest[2], nt.quest[3])
        end
        for _, vt in ipairs(menu.valueTexts) do
            vt:SetTextColor(nt.label[1], nt.label[2], nt.label[3])
        end
        for _, btn in ipairs(menu.buttons) do
            btn:SetBackdropColor(nt.rowBg[1], nt.rowBg[2], nt.rowBg[3], 1)
            btn:SetBackdropBorderColor(nt.menuBorder[1], nt.menuBorder[2], nt.menuBorder[3], 1)
            btn.label:SetTextColor(nt.label[1], nt.label[2], nt.label[3])
        end
        for _, sl in ipairs(menu.sliders) do
            sl.track:SetBackdropColor(nt.trackBg[1], nt.trackBg[2], nt.trackBg[3], 1)
            sl.track:SetBackdropBorderColor(nt.trackBorder[1], nt.trackBorder[2], nt.trackBorder[3], 1)
            sl.thumb:SetColorTexture(nt.accent[1], nt.accent[2], nt.accent[3], 1)
        end
    end
    menu.restyle()
    -- Apply the saved text scale to the freshly built menu right away.
    for _, fs in ipairs(menu.scalable) do ApplyFontScale(fs, TextScale()) end

    ---Place the menu beside the main panel instead of over it: left when
    ---there is room, right otherwise (and vice versa when only one side
    ---fits). The menu is anchored to UIParent with absolute coordinates, so
    ---resizing/scaling the panel (window scale slider) never moves it.
    menu.reposition = function()
        if not frame then return end
        local gap = 8
        local menuWidth, menuHeight = menu:GetWidth(), menu:GetHeight()
        local frameLeft, frameRight, frameTop = frame:GetLeft(), frame:GetRight(), frame:GetTop()
        if not frameLeft or not frameRight then return end
        local frameScale, uiScale = frame:GetEffectiveScale(), UIParent:GetEffectiveScale()
        local scale = 1
        if frameScale and frameScale > 0 and uiScale and uiScale > 0 then
            scale = frameScale / uiScale
        end
        local uiWidth, uiHeight = UIParent:GetWidth(), UIParent:GetHeight()
        frameLeft, frameRight = frameLeft * scale, frameRight * scale
        if frameTop then frameTop = frameTop * scale end
        local roomLeft = frameLeft >= menuWidth + gap
        local roomRight = (uiWidth - frameRight) >= menuWidth + gap
        local placeLeft
        if roomLeft then
            placeLeft = true
        elseif roomRight then
            placeLeft = false
        else
            placeLeft = frameLeft >= (uiWidth - frameRight)
        end
        local x
        if placeLeft then
            x = frameLeft - gap - menuWidth
        else
            x = frameRight + gap
        end
        x = math.max(4, math.min(uiWidth - menuWidth - 4, x))
        local y = (frameTop or uiHeight) - menuHeight
        y = math.max(4, math.min(uiHeight - menuHeight - 4, y))
        menu:ClearAllPoints()
        menu:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", x, y)
    end

    menu:Hide()
    frame.settings = menu
    return menu
end

local function BuildPanel()
    -- If a partial frame exists without status, discard it and rebuild.
    if frame and not frame.status then
        QTM_Debug("BuildPanel: частичная панель (без status), перестраиваю")
        frame = nil
    end
    if frame then
        QTM_Debug("BuildPanel: панель уже построена, пропуск")
        return
    end
    QTM_Debug("BuildPanel: начинаю сборку панели")
    local saved = QuestieTargetMarkerDB or {}
    frame = CreateFrame("Frame", "QuestieTargetMarkerPanel", UIParent, "SecureHandlerStateTemplate,BackdropTemplate")
    -- Secure visibility snippet: combat locks the panel, so only this
    -- restricted handler may hide/show it. The mini window is not protected,
    -- so it is toggled from the combat event handler instead (no frame refs:
    -- SetFrameRef is not available on this client).
    frame:SetAttribute("_onstate-combathide", [[
        if newstate == "show" then
            self:Show()
        else
            self:Hide()
        end
    ]])
    frame:SetSize(saved.width or 420, saved.height or 480)
    if saved.point then
        frame:SetPoint(saved.point, UIParent, saved.relativePoint or saved.point, saved.x or 0, saved.y or 0)
    else
        frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    end
    locked = saved.locked == true
    local panelWidth = saved.width or 420
    local panelHeight = saved.height or 480
    frame:SetSize(panelWidth, panelHeight)
    frame:SetAlpha(1)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    -- Dragging is bound to a dedicated title-bar handle; panel-level mouse scripts
    -- can be swallowed by child controls and made the lock state appear stuck.
    frame:SetClampedToScreen(true)
    frame:SetBackdrop({bgFile="Interface/Buttons/WHITE8X8", edgeFile="Interface/Buttons/WHITE8X8", tile=false, edgeSize=1, insets={left=1,right=1,top=1,bottom=1}})
    frame:SetBackdropColor(0.08, 0.10, 0.13, 0.98)
    frame:SetBackdropBorderColor(0.20, 0.26, 0.32, 1)
    frame.header = frame:CreateTexture(nil, "ARTWORK")
    frame.header:SetPoint("TOPLEFT", frame, "TOPLEFT", 2, -2)
    frame.header:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -2, -2)
    frame.header:SetHeight(40)
    frame.header:SetColorTexture(0.07, 0.10, 0.13, 1)
    frame.headerLine = frame:CreateTexture(nil, "ARTWORK")
    frame.headerLine:SetPoint("BOTTOMLEFT", frame.header, "BOTTOMLEFT", 0, 0)
    frame.headerLine:SetPoint("BOTTOMRIGHT", frame.header, "BOTTOMRIGHT", 0, 0)
    frame.headerLine:SetHeight(2)
    frame.headerLine:SetColorTexture(0.95, 0.48, 0.16, 1)

    dragHandle = CreateFrame("Button", nil, frame)
    dragHandle:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -6)
    dragHandle:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -42, -6)
    dragHandle:SetHeight(38)
    dragHandle:EnableMouse(true)
    dragHandle:RegisterForDrag("LeftButton")
    dragHandle:SetScript("OnDragStart", function(self)
        if not locked and not InCombatLockdown() then
            frame:StartMoving()
        end
    end)
    dragHandle:SetScript("OnDragStop", function(self)
        frame:StopMovingOrSizing()
        local point, _, relativePoint, x, y = frame:GetPoint(1)
        QuestieTargetMarkerDB.point = point
        QuestieTargetMarkerDB.relativePoint = relativePoint
        QuestieTargetMarkerDB.x = x
        QuestieTargetMarkerDB.y = y
    end)

    local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", frame, "TOPLEFT", 18, -11)
    title:SetText(QuestieTargetMarkerLocale.TITLE)
    title:SetTextColor(0.96, 0.97, 0.98)
    frame.title = title
    CaptureBaseSize(title)

    -- Lock/unlock icon button: red padlock = locked, green padlock = unlocked.
    local lockButton = CreateFrame("Button", "QTM_LockButton", frame)
    lockButton:SetSize(16, 16)
    lockButton:SetPoint("RIGHT", frame, "TOPRIGHT", -78, -25)
    lockButton:EnableMouse(true)
    lockButton:SetFrameLevel(frame:GetFrameLevel() + 30)
    lockButton.iconLocked = lockButton:CreateTexture(nil, "OVERLAY")
    lockButton.iconLocked:SetAllPoints()
    lockButton.iconLocked:SetTexture(TEXTURES .. "lock")
    lockButton.iconUnlocked = lockButton:CreateTexture(nil, "OVERLAY")
    lockButton.iconUnlocked:SetAllPoints()
    lockButton.iconUnlocked:SetTexture(TEXTURES .. "unlock")

    local function LockColors()
        lockButton.iconLocked:SetShown(locked == true)
        lockButton.iconUnlocked:SetShown(locked ~= true)
        lockButton.iconLocked:SetVertexColor(1, 1, 1)
        lockButton.iconUnlocked:SetVertexColor(1, 1, 1)
        -- The resize grip is an unlocked-only affordance.
        if frame.resizeGrip then frame.resizeGrip:SetShown(locked ~= true) end
    end
    LockColors()

    lockButton:SetScript("OnEnter", function(self)
        self.iconLocked:SetVertexColor(1.4, 1.4, 1.4)
        self.iconUnlocked:SetVertexColor(1.4, 1.4, 1.4)
    end)
    lockButton:SetScript("OnLeave", function(self)
        self.iconLocked:SetVertexColor(1, 1, 1)
        self.iconUnlocked:SetVertexColor(1, 1, 1)
        LockColors()
    end)
    lockButton:SetScript("OnClick", function(self)
        if InCombatLockdown() then
            QTM_Debug("Замок: в бою — кнопка неактивна")
            return
        end
        locked = not locked
        QuestieTargetMarkerDB.locked = locked
        LockColors()
    end)

    frame.status = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    frame.status:SetPoint("TOPLEFT", frame, "TOPLEFT", 18, -54)
    frame.status:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -34, -78)
    frame.status:SetJustifyH("LEFT")
    frame.status:SetTextColor(1, 0.68, 0.32)
    frame.status:Hide()
    CaptureBaseSize(frame.status)

    scrollFrame = CreateFrame("ScrollFrame", "QuestieTargetMarkerScrollFrame", frame)
    scrollFrame:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, -50)
    scrollFrame:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -34, 12)
    scrollFrame:SetClipsChildren(true)
    content = CreateFrame("Frame", nil, scrollFrame)
    content:SetSize(panelWidth - 46, 1)
    scrollFrame:SetScrollChild(content)
    scrollFrame:EnableMouseWheel(true)
    scrollFrame:SetScript("OnMouseWheel", function(self, delta)
        local current = self:GetVerticalScroll()
        local maxScroll = math.max(0, content:GetHeight() - self:GetHeight())
        self:SetVerticalScroll(math.max(0, math.min(maxScroll, current - delta * 70)))
    end)
    scrollFrame:SetScript("OnVerticalScroll", function(self, offset)
        if slider and not slider.userChanging then slider:SetValue(offset) end
    end)
    scrollFrame:EnableMouse(true)

    local track = CreateFrame("Frame", nil, frame, "BackdropTemplate")
    track:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -12, -54)
    track:SetScript("OnMouseWheel", function(_, delta)
        local current = scrollFrame:GetVerticalScroll()
        local maxScroll = math.max(0, content:GetHeight() - scrollFrame:GetHeight())
        scrollFrame:SetVerticalScroll(math.max(0, math.min(maxScroll, current - delta * (ROW_HEIGHT + ROW_GAP))))
    end)
    track:EnableMouseWheel(true)
    track:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -12, 15)
    track:SetWidth(12)
    track:SetFrameLevel(frame:GetFrameLevel() + 5)
    track:SetBackdrop({bgFile="Interface/Buttons/WHITE8X8", edgeFile="Interface/Buttons/WHITE8X8", tile=false, edgeSize=1, insets={left=1,right=1,top=1,bottom=1}})
    track:SetBackdropColor(0.07, 0.09, 0.11, 1)
    track:SetBackdropBorderColor(0.17, 0.22, 0.27, 1)
    frame.track = track
    slider = CreateFrame("Slider", "QuestieTargetMarkerScrollSlider", track, "BackdropTemplate")
    slider:SetHitRectInsets(-4, -4, 0, 0)
    slider:SetPoint("TOPLEFT", track, "TOPLEFT", 2, -3)
    slider:SetPoint("BOTTOMRIGHT", track, "BOTTOMRIGHT", -2, 3)
    slider:SetOrientation("VERTICAL")
    slider:SetMinMaxValues(0, 0)
    slider:SetValueStep(ROW_HEIGHT + ROW_GAP)
    if slider.SetObeyStepOnDrag then slider:SetObeyStepOnDrag(true) end
    local thumb = slider:CreateTexture(nil, "ARTWORK")
    thumb:SetColorTexture(0.95, 0.48, 0.18, 1)
    thumb:SetSize(8, 24)
    slider:SetThumbTexture(thumb)
    slider.thumb = thumb
    slider:SetScript("OnValueChanged", function(self, value)
        if not self.userChanging then scrollFrame:SetVerticalScroll(value) end
    end)
    slider:SetScript("OnMouseWheel", function(self, delta)
        local value = self:GetValue() - delta * (ROW_HEIGHT + ROW_GAP)
        local minValue, maxValue = self:GetMinMaxValues()
        self:SetValue(math.max(minValue, math.min(maxValue, value)))
    end)

    local resizeGrip = CreateFrame("Button", nil, frame)
    resizeGrip:SetSize(16, 16)
    resizeGrip:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -2, 2)
    resizeGrip:SetFrameLevel(frame:GetFrameLevel() + 30)
    resizeGrip:EnableMouse(true)
    -- Blizzard chat-frame style corner grip: normal / pushed / highlight states.
    resizeGrip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    resizeGrip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    resizeGrip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    resizeGrip:SetScript("OnMouseDown", function(self, button)
        if button == "LeftButton" and not locked and not InCombatLockdown() then
            self.resizing = true
            self.startCursorX, self.startCursorY = GetCursorPosition()
            self.startWidth, self.startHeight = frame:GetWidth(), frame:GetHeight()
        end
    end)
    resizeGrip:SetScript("OnUpdate", function(self)
        if not self.resizing then return end
        local cursorX, cursorY = GetCursorPosition()
        local scale = frame:GetEffectiveScale() or UIParent:GetEffectiveScale()
        local width = math.max(300, math.min(700, self.startWidth + (cursorX - self.startCursorX) / scale))
        local height = math.max(250, math.min(800, self.startHeight + (self.startCursorY - cursorY) / scale))
        frame:SetSize(width, height)
        content:SetWidth(width - 46)
        -- Same reflow path used at login and after Refresh.
        LayoutRows()
        resizeGrip:ClearAllPoints()
        resizeGrip:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -2, 2)
        track:ClearAllPoints()
        track:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -12, -54)
        track:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -12, 15)
    end)
    resizeGrip:SetScript("OnMouseUp", function(self)
        if self.resizing then
            self.resizing = nil
            QuestieTargetMarkerDB.width = frame:GetWidth()
            QuestieTargetMarkerDB.height = frame:GetHeight()
        end
    end)
    resizeGrip:SetScript("OnLeave", function(self)
        if self.resizing and not IsMouseButtonDown("LeftButton") then
            self.resizing = nil
            QuestieTargetMarkerDB.width = frame:GetWidth()
            QuestieTargetMarkerDB.height = frame:GetHeight()
        end
    end)
    frame.resizeGrip = resizeGrip
    -- Locked panels cannot be resized, so the grip is hidden then.
    resizeGrip:SetShown(locked ~= true)

    local close = CreateFrame("Button", "QTM_CloseButton", frame)
    close:SetSize(15, 15)
    close:SetPoint("RIGHT", frame, "TOPRIGHT", -10, -25)
    close:SetFrameLevel(frame:GetFrameLevel() + 30)
    close:EnableMouse(true)
    close:RegisterForClicks("LeftButtonUp")
    close.icon = close:CreateTexture(nil, "OVERLAY")
    close.icon:SetAllPoints()
    close.icon:SetTexture(TEXTURES .. "close")
    close:SetScript("OnEnter", function(self)
        self.icon:SetVertexColor(1, 0.55, 0.45)
    end)
    close:SetScript("OnLeave", function(self)
        self.icon:SetVertexColor(1, 1, 1)
    end)
    close:SetScript("OnClick", function()
        if InCombatLockdown() then
            QTM_Debug("Закрыть: в бою — кнопка неактивна")
            return
        end
        frame:Hide()
        QuestieTargetMarkerDB.windowState = "hidden"
        SyncCombatAutoHide()
        HideSettingsMenu()
        QTM_Debug("Окно закрыто (состояние сохранено)")
    end)

    -- Small collapsed window: dragging moves it, clicking restores the panel.
    local mini = CreateFrame("Button", "QTM_MiniPanel", UIParent, "BackdropTemplate")
    if QuestieTargetMarkerDB.miniPoint then
        mini:SetPoint(QuestieTargetMarkerDB.miniPoint, UIParent,
            QuestieTargetMarkerDB.miniRelative or QuestieTargetMarkerDB.miniPoint,
            QuestieTargetMarkerDB.miniX or 0, QuestieTargetMarkerDB.miniY or 0)
    else
        mini:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    end
    mini:SetFrameLevel(frame:GetFrameLevel() + 40)
    mini:SetMovable(true)
    mini:EnableMouse(true)
    mini:RegisterForDrag("LeftButton")
    mini:SetClampedToScreen(true)
    mini:SetBackdrop({bgFile="Interface/Buttons/WHITE8X8", edgeFile="Interface/Buttons/WHITE8X8", tile=false, edgeSize=1, insets={left=1,right=1,top=1,bottom=1}})
    mini:SetBackdropColor(0.08, 0.10, 0.13, 0.98)
    mini:SetBackdropBorderColor(0.20, 0.26, 0.32, 1)
    local miniTitle = mini:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    miniTitle:SetPoint("CENTER", mini, "CENTER", 0, 0)
    miniTitle:SetText(QuestieTargetMarkerLocale.TITLE)
    -- Size the button to the text (small padding around the glyphs).
    local miniTextWidth = miniTitle:GetStringWidth()
    if not miniTextWidth or miniTextWidth <= 0 then miniTextWidth = 32 end
    mini:SetSize(math.max(miniTextWidth + 14, 36), 18)
    -- Looping RAINBOW shimmer: the hue of both gradient endpoints sweeps the
    -- full color wheel continuously, with the right edge offset a quarter
    -- turn, so a moving rainbow band flows across the letters forever. The
    -- backdrop border tints along for a matching glow. SetTextColor cycling
    -- is the fallback for clients without FontString:SetGradientAlpha.
    if miniTitle.SetGradientAlpha then
        mini:SetScript("OnUpdate", function()
            local t = GetTime() % 6 / 6 -- full hue cycle in 6 seconds
            local r1, g1, b1 = HSVtoRGB(t, 0.95, 1)
            local r2, g2, b2 = HSVtoRGB(t + 0.25, 0.95, 1)
            miniTitle:SetGradientAlpha("HORIZONTAL", r1, g1, b1, 1, r2, g2, b2, 1)
            if mini.SetBackdropBorderColor then
                mini:SetBackdropBorderColor(r1 * 0.6 + 0.2, g1 * 0.6 + 0.2, b1 * 0.6 + 0.2, 1)
            end
        end)
    else
        mini:SetScript("OnUpdate", function()
            local t = GetTime() % 6 / 6
            local r, g, b = HSVtoRGB(t, 0.95, 1)
            miniTitle:SetTextColor(r, g, b)
            if mini.SetBackdropBorderColor then
                mini:SetBackdropBorderColor(r * 0.6 + 0.2, g * 0.6 + 0.2, b * 0.6 + 0.2, 1)
            end
        end)
    end
    mini:SetScript("OnDragStart", function(self) self:StartMoving() end)
    mini:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local point, _, relativePoint, x, y = self:GetPoint(1)
        QuestieTargetMarkerDB.miniPoint = point
        QuestieTargetMarkerDB.miniRelative = relativePoint
        QuestieTargetMarkerDB.miniX = x
        QuestieTargetMarkerDB.miniY = y
    end)
    mini:SetScript("OnClick", function(self)
        if InCombatLockdown() then
            QTM_Debug("Развернуть: в бою — кнопка неактивна")
            return
        end
        self:Hide()
        ShowPanelAnimated()
        QuestieTargetMarkerDB.windowState = "normal"
        SyncCombatAutoHide()
        QTM_Debug("Окно развернуто из мини-панели (состояние сохранено)")
        if not InCombatLockdown() then
            local ok, err = pcall(Refresh)
            if not ok then QTM_Debug("ОШИБКА Refresh (restore): " .. tostring(err)) end
        end
    end)
    mini:SetScript("OnEnter", function(self)
    end)
    mini:SetScript("OnLeave", function(self) end)
    mini:Hide()
    frame.miniPanel = mini

    -- Minimize button (dash icon): hides the panel and shows the small restore window.
    local minimizeBtn = CreateFrame("Button", "QTM_MinimizeButton", frame)
    minimizeBtn:SetSize(16, 16)
    minimizeBtn:SetPoint("RIGHT", frame, "TOPRIGHT", -44, -27)
    minimizeBtn:SetFrameLevel(frame:GetFrameLevel() + 30)
    minimizeBtn:EnableMouse(true)
    minimizeBtn:RegisterForClicks("LeftButtonUp")
    minimizeBtn.icon = minimizeBtn:CreateTexture(nil, "OVERLAY")
    minimizeBtn.icon:SetAllPoints()
    minimizeBtn.icon:SetTexture(TEXTURES .. "minus")
    minimizeBtn:SetScript("OnEnter", function(self)
        self.icon:SetVertexColor(1, 1, 1)
    end)
    minimizeBtn:SetScript("OnLeave", function(self)
        self.icon:SetVertexColor(0.85, 0.85, 0.85)
    end)
    minimizeBtn:SetScript("OnClick", function()
        if InCombatLockdown() then
            QTM_Debug("Свернуть: в бою — кнопка неактивна")
            return
        end
        frame:Hide()
        mini:Show()
        QuestieTargetMarkerDB.windowState = "minimized"
        SyncCombatAutoHide()
        HideSettingsMenu()
        QTM_Debug("Окно свернуто в мини-панель (состояние сохранено)")
    end)

    -- Settings button: opens the QTM settings menu (opacity, debug,
    -- text scale, window scale). Sits left of the header icons.
    local settingsBtn = CreateFrame("Button", "QTM_SettingsButton", frame)
    settingsBtn:SetSize(16, 16)
    settingsBtn:SetPoint("RIGHT", frame, "TOPRIGHT", -112, -25)
    settingsBtn:SetFrameLevel(frame:GetFrameLevel() + 30)
    settingsBtn:EnableMouse(true)
    settingsBtn:RegisterForClicks("LeftButtonUp")
    settingsBtn.icon = settingsBtn:CreateTexture(nil, "OVERLAY")
    settingsBtn.icon:SetAllPoints()
    settingsBtn.icon:SetTexture(TEXTURES .. "settings")
    settingsBtn.icon:SetVertexColor(0.85, 0.85, 0.85)
    settingsBtn:SetScript("OnEnter", function(self)
        self.icon:SetVertexColor(1, 1, 1)
    end)
    settingsBtn:SetScript("OnLeave", function(self)
        self.icon:SetVertexColor(0.85, 0.85, 0.85)
    end)
    settingsBtn:SetScript("OnClick", function()
        local menu = frame.settings or CreateSettingsMenu()
        if menu:IsShown() then
            menu:Hide()
        else
            if menu.reposition then menu.reposition() end
            menu:Show()
        end
    end)

    -- Test toggle: switches the list between active targets and finished
    -- (turn-in) targets. Session-only (resets on /reload).
    local listToggle = CreateFrame("Button", "QTM_ListToggle", frame, "BackdropTemplate")
    listToggle:SetSize(16, 16)
    listToggle:SetPoint("RIGHT", frame, "TOPRIGHT", -150, -25)
    listToggle:SetFrameLevel(frame:GetFrameLevel() + 30)
    listToggle:EnableMouse(true)
    listToggle:RegisterForClicks("LeftButtonUp")
    listToggle:SetBackdrop({bgFile="Interface/Buttons/WHITE8X8", edgeFile="Interface/Buttons/WHITE8X8", tile=false, edgeSize=1, insets={left=1,right=1,top=1,bottom=1}})
    listToggle:SetBackdropColor(THEME.rowBg[1], THEME.rowBg[2], THEME.rowBg[3], 1)
    listToggle:SetBackdropBorderColor(THEME.menuBorder[1], THEME.menuBorder[2], THEME.menuBorder[3], 1)
    listToggle.mark = listToggle:CreateTexture(nil, "ARTWORK")
    listToggle.mark:SetAllPoints()
    listToggle.mark:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
    listToggle.mark:SetVertexColor(THEME.accent[1], THEME.accent[2], THEME.accent[3], 1)
    listToggle.mark:SetShown(showFinishedList)
    -- Meaningless without turn-in targets, so it follows that setting.
    listToggle:SetShown(ShowTurnIn())
    frame.listToggle = listToggle
    listToggle:SetScript("OnEnter", function(self)
        self:SetBackdropBorderColor(1, 0.68, 0.22, 1)
    end)
    listToggle:SetScript("OnLeave", function(self)
        self:SetBackdropBorderColor(THEME.menuBorder[1], THEME.menuBorder[2], THEME.menuBorder[3], 1)
    end)
    listToggle:SetScript("OnClick", function(self)
        if InCombatLockdown() then return end
        showFinishedList = not showFinishedList
        self.mark:SetShown(showFinishedList)
        Refresh(true)
    end)

    -- Debug log button removed by request: /qtmdump opens the debug log.
    -- Restore the saved window state across reloads:
    --   "normal"    big panel shown
    --   "minimized" big panel hidden, small "QTM" restore button shown
    --   "hidden"    closed with X, /qtm brings it back
    local windowState = QuestieTargetMarkerDB.windowState or "normal"
    if windowState == "minimized" then
        frame:Hide()
        mini:Show()
    elseif windowState == "hidden" then
        frame:Hide()
        mini:Hide()
    else
        ShowPanelAnimated()
    end
    QTM_Debug("BuildPanel: панель построена, состояние=" .. windowState
        .. ", width=" .. tostring(frame:GetWidth())
        .. " height=" .. tostring(frame:GetHeight()))
    -- Apply the saved appearance settings (opacity/text/window scale).
    ApplyTheme()
    ApplyTextScale()
    ApplyWindowScale()
    -- Register the secure combat auto-hide driver (no-op if disabled).
    SyncCombatAutoHide()
    -- Apply the restored panel width before rows are measured for the first time.
    LayoutRows()
    -- The first Refresh is scheduled from PLAYER_LOGIN (delayed), not here:
    -- at ADDON_LOADED time the macro API may not be ready and an error inside
    -- Refresh would abort the event handler before slash commands register.
end

local function TogglePanel()
    if InCombatLockdown() then
        QTM_Debug("/qtm: в бою нельзя менять видимость панели")
        return
    end
    BuildPanel()
    if frame:IsShown() then
        frame:Hide()
        frame.miniPanel:Hide()
        QuestieTargetMarkerDB.windowState = "hidden"
        SyncCombatAutoHide()
        HideSettingsMenu()
        QTM_Debug("/qtm: панель скрыта (состояние сохранено)")
    elseif frame.miniPanel and frame.miniPanel:IsShown() then
        -- Minimized before: /qtm restores the full panel.
        frame.miniPanel:Hide()
        frame:Show()
        QuestieTargetMarkerDB.windowState = "normal"
        SyncCombatAutoHide()
        QTM_Debug("/qtm: панель развернута из мини-панели")
        if not InCombatLockdown() then
            local ok, err = pcall(Refresh)
            if not ok then QTM_Debug("ОШИБКА Refresh (TogglePanel): " .. tostring(err)) end
        end
    else
        frame.miniPanel:Hide()
        ShowPanelAnimated()
        QuestieTargetMarkerDB.windowState = "normal"
        SyncCombatAutoHide()
        QTM_Debug("/qtm: панель показана (состояние сохранено)")
        if not InCombatLockdown() then
            local ok, err = pcall(Refresh)
            if not ok then QTM_Debug("ОШИБКА Refresh (TogglePanel): " .. tostring(err)) end
        end
    end
end

-- Diagnostic slash command: prints the raw Questie tracker lines and the resolved
-- target list, so duplicate English/Russian entries can be traced to their source.
local function DumpTargets()
    local chat = DEFAULT_CHAT_FRAME or ChatFrame1
    local modules = QuestieModules()
    local pool = modules and modules.TrackerLinePool
    local getLine = pool and pool.GetLine

    chat:AddMessage("|cffFFAA00QTM|r " .. QuestieTargetMarkerLocale.DUMP_RAW_LINES
        .. AddonVersion()
        .. QuestieTargetMarkerLocale.DUMP_HINT)
    if type(getLine) ~= "function" then
        chat:AddMessage("|cffFF4444QTM|r " .. QuestieTargetMarkerLocale.DUMP_UNAVAILABLE)
    else
        local shown = 0
        for index = 1, MAX_ROWS do
            local line = getLine(index)
            local objective = line and line.Objective
            local quest = line and line.Quest
            if line and line:IsShown() and objective and quest then
                shown = shown + 1
                local questId = quest.Id or quest.id
                local objType = objective.Type or objective.type
                local objId = objective.Id or objective.id
                local npcName = (objType == "monster" and objId) and GetNPCName(objId) or nil
                local valid, reason = ValidateLine(questId, objType, objective.Description, true)
                chat:AddMessage(string.format(
                    "%d) q=%s obj=%s type=%s id=%s db=%s valid=%s%s desc=%s",
                    index,
                    tostring(questId),
                    tostring(objective.Index or objective.index),
                    tostring(objType),
                    tostring(objId),
                    tostring(npcName or "-"),
                    tostring(valid and "OK" or "ЧУЖОЙ"),
                    tostring(valid and "" or (" (" .. tostring(reason) .. ")")),
                    tostring(objective.Description or "-")
                ))
            end
        end
        chat:AddMessage("|cffFFAA00QTM|r " .. QuestieTargetMarkerLocale.DUMP_VISIBLE .. shown)
    end

    local targets = GatherTargets()
    chat:AddMessage("|cffFFAA00QTM|r " .. QuestieTargetMarkerLocale.DUMP_TARGETS .. #targets .. " ---")
    for index, target in ipairs(targets) do
        chat:AddMessage(string.format(
            "%d) q=%s id=%s type=%s origin=%s db=%s shown=%s loc=%s",
            index,
            tostring(target.questId),
            tostring(target.entityId),
            tostring(target.entityType),
            tostring(target.origin or "-"),
            tostring(target.entityType == "monster" and target.entityId and GetNPCName(target.entityId) or "-"),
            tostring(target.name),
            tostring(target.localizedName and "yes" or "no")
        ))
    end
end

local eventFrame = CreateFrame("Frame")
eventFrame:RegisterEvent("PLAYER_LOGIN")
eventFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
eventFrame:RegisterEvent("QUEST_LOG_UPDATE")
eventFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
eventFrame:RegisterEvent("PLAYER_REGEN_DISABLED")
eventFrame:RegisterEvent("ADDON_LOADED")
eventFrame:SetScript("OnEvent", function(_, event, addonName)
    QTM_Debug("EVENT: " .. tostring(event) .. (addonName and (" addon=" .. tostring(addonName)) or ""))
    local QTMPrint = function(msg) print("|cffFFAA00QTM|r " .. msg) end
    if event == "ADDON_LOADED" and addonName == ADDON_NAME then
        -- SavedVariables are loaded by the time ADDON_LOADED fires: rebind the
        -- v1 managed list (used only by the one-time migration cleanup).
        QuestieTargetMarkerDB = QuestieTargetMarkerDB or {}
        managedMacros = QuestieTargetMarkerDB.managedMacros or {}
        -- SavedVariables only exist after ADDON_LOADED: drop the theme key
        -- left over from builds that had a theme switcher.
        QuestieTargetMarkerDB.theme = nil
        -- Drop dead setting from v1.1.2 (aggregate "All targets" button removed in 1.1.3).
        QuestieTargetMarkerDB.singleTargetButton = nil
        -- Questie is a TOC dependency and loads before this addon, so its
        -- ADDON_LOADED fires before this file exists; build on our own event.
        QTM_Debug("ADDON_LOADED: строю панель")
        local ok, err = pcall(BuildPanel)
        if not ok then
            QTM_Debug("ОШИБКА BuildPanel: " .. tostring(err))
            QTM_Diag("buildError", tostring(err))
        else
            QTM_Diag("buildError", nil)
        end
    end
    if event == "PLAYER_LOGIN" then
        if not frame then
            QTM_Debug("PLAYER_LOGIN: панель не построена, fallback BuildPanel")
            local ok, err = pcall(BuildPanel)
            if not ok then QTM_Debug("ОШИБКА BuildPanel (fallback): " .. tostring(err)) end
        end
        -- Separate SlashCmdList keys: otherwise /qtmdump would toggle the panel.
        SLASH_QUESTIETARGETMARKER1 = "/qtm"
        SlashCmdList.QUESTIETARGETMARKER = function(msg)
            msg = Utf8Lower(TrimEdges(msg or ""))
            if msg == "drops" or msg == "дроп" then
                QuestieTargetMarkerDB.extendedDroppers = not (QuestieTargetMarkerDB.extendedDroppers == true)
                print("|cffFFAA00QTM|r " .. (QuestieTargetMarkerDB.extendedDroppers == true and QuestieTargetMarkerLocale.CHAT_DROPS_ON or QuestieTargetMarkerLocale.CHAT_DROPS_OFF))
                if not InCombatLockdown() then
                    local ok, err = pcall(Refresh)
                    if not ok then QTM_Debug("ОШИБКА Refresh (drops toggle): " .. tostring(err)) end
                end
                return
            end
            TogglePanel()
        end

        SLASH_QUESTIETARGETMARKERDUMP1 = "/qtmdump"
        SlashCmdList.QUESTIETARGETMARKERDUMP = function()
            QTM_DebugShow()
            DumpTargets()
        end
        QTM_Debug("Команды /qtm и /qtmdump зарегистрированы")

        -- Loaded message
        local version = AddonVersion()
        print(string.format("|cffFFAA00QTM|r " .. QuestieTargetMarkerLocale.CHAT_LOADED, version))

        -- v1 -> v2 migration: the saved-macro system is gone; delete leftover
        -- QTM-prefixed macros created by earlier versions (one-time).
        local deletedMacros = CleanupQtmMacros()
        if deletedMacros and deletedMacros > 0 then
            QTM_Debug("Миграция: удалено старых QTM-макросов: " .. deletedMacros)
            print(string.format("|cffFFAA00QTM|r " .. QuestieTargetMarkerLocale.CHAT_MIGRATION, deletedMacros))
        end
        if deletedMacros ~= false then
            QuestieTargetMarkerDB.managedMacros = nil
        end

        -- Check Questie modules presence
        QTM_DebugSection("Проверка Questie")
        local modules = QuestieModules()
        if not modules then
            QTM_Debug("QuestieLoader._modules = nil (Questie не загружен?)")
        else
            local names = {}
            for name in pairs(modules) do names[#names+1] = name end
            table.sort(names)
            QTM_Debug("Модулей Questie: " .. #names)
            local wanted = {TrackerLinePool=true, QuestieDB=true, QuestieTracker=true, TrackerData=true}
            for _, n in ipairs(names) do
                if wanted[n] then QTM_Debug("  найден модуль: " .. n) end
            end
            if not modules.TrackerLinePool then QTM_Debug("  ОТСУТСТВУЕТ: TrackerLinePool") end
            if not modules.QuestieDB then QTM_Debug("  ОТСУТСТВУЕТ: QuestieDB") end
        end
        QTM_DebugSection("Макросы до первого Refresh")
        local okM, acc, ch = pcall(GetNumMacros)
        if okM then
            QTM_Debug("GetNumMacros: account=" .. tostring(acc) .. " character=" .. tostring(ch))
        else
            QTM_Debug("GetNumMacros ОШИБКА: " .. tostring(acc))
        end
        QTM_Debug("MAX_ACCOUNT_MACROS=" .. tostring(MAX_ACCOUNT_MACROS) .. " MAX_CHARACTER_MACROS=" .. tostring(MAX_CHARACTER_MACROS))

        -- Reapply the SAVED window state: /reload fires PLAYER_ENTERING_WORLD
        -- again, and a blind frame:Show() here would expand a minimized or
        -- closed panel (the "mini + big window both visible" bug).
        local windowState = QuestieTargetMarkerDB.windowState or "normal"
        if windowState == "minimized" then
            frame:Hide()
            frame.miniPanel:Show()
        elseif windowState == "hidden" then
            frame:Hide()
            frame.miniPanel:Hide()
        else
            ShowPanelAnimated()
        end
        QTM_Debug("Панель: состояние=" .. windowState .. ", жду трекер Questie...")
        -- Delay the first refresh so Questie's tracker lines are populated.
        C_Timer.After(0.5, function()
            QTM_Debug("Первичный Refresh (через 0.5 сек)")
            local ok, err = pcall(Refresh)
            if not ok then QTM_Debug("ОШИБКА Refresh: " .. tostring(err) .. "\n" .. tostring(debugstack and debugstack(2) or "")) end
        end)
        C_Timer.After(3, function()
            QTM_Debug("Повторный Refresh (через 3 сек, после загрузки Questie)")
            local ok, err = pcall(Refresh)
            if not ok then QTM_Debug("ОШИБКА Refresh: " .. tostring(err)) end
        end)
    end
    if event == "QUEST_LOG_UPDATE" then
        -- Game-log facts (on-quest flags, objective texts) may all change.
        lineLogCache = {}
    end
    if event == "QUEST_LOG_UPDATE" and frame and frame:IsShown() and not InCombatLockdown() then
        -- Debounce: the log can fire several times in a row during one update.
        if not eventFrame.logDebounce then
            eventFrame.logDebounce = C_Timer.NewTimer(0.5, function()
                eventFrame.logDebounce = nil
                if frame and frame:IsShown() and not InCombatLockdown() then
                    local ok, err = pcall(Refresh)
                    if not ok then QTM_Debug("ОШИБКА Refresh (QUEST_LOG_UPDATE): " .. tostring(err)) end
                end
            end)
        end
    end
    if event == "PLAYER_REGEN_DISABLED" then
        -- The secure driver hides the protected panel; the mini window is a
        -- normal frame, so it can be shown from here even in combat. The
        -- settings menu is no longer a child of the panel, so hide it too.
        HideSettingsMenu()
        if AutoHideInCombat() and frame and frame.miniPanel
            and (QuestieTargetMarkerDB.windowState or "normal") == "normal" then
            frame.miniPanel:Show()
            combatMiniShown = true
        end
        -- Give the secure driver a moment, then record what it actually did.
        C_Timer.After(0.3, function()
            QTM_Diag("combatStart", "panel=" .. tostring(frame and frame:IsShown())
                .. " mini=" .. tostring(frame and frame.miniPanel and frame.miniPanel:IsShown()))
        end)
    end
    if event == "PLAYER_REGEN_ENABLED" and refreshPending then
        local ok, err = pcall(Refresh)
        if not ok then QTM_Debug("ОШИБКА Refresh (REGEN_ENABLED): " .. tostring(err)) end
    end
    if event == "PLAYER_REGEN_ENABLED" then
        if combatMiniShown then
            combatMiniShown = false
            if frame and frame.miniPanel then frame.miniPanel:Hide() end
        end
        QTM_Diag("combatEnd", "panel=" .. tostring(frame and frame:IsShown())
            .. " mini=" .. tostring(frame and frame.miniPanel and frame.miniPanel:IsShown()))
        -- Registers the auto-hide driver if the panel was built during combat.
        SyncCombatAutoHide()
    end
    -- PLAYER_ENTERING_WORLD fires on zone entry and is our most reliable
    -- initialization hook on Forever/older clients where PLAYER_LOGIN may come
    -- before all addons are loaded. Build the panel here as a secondary entry.
    if event == "PLAYER_ENTERING_WORLD" then
        QTM_Debug("PLAYER_ENTERING_WORLD: проверяю инициализацию")
        if not frame or not frame.status then
            QTM_Debug("PLAYER_ENTERING_WORLD: панель не построена, строю")
            local ok, err = pcall(BuildPanel)
            if not ok then QTM_Debug("ОШИБКА BuildPanel (PEW): " .. tostring(err)) end
        end
        if frame and frame:IsShown() then
            -- Force a fresh Refresh now that the world has fully loaded.
            C_Timer.After(0.2, function()
                local ok, err = pcall(Refresh)
                if not ok then QTM_Debug("ОШИБКА Refresh (PEW timer): " .. tostring(err)) end
            end)
        end
    end
end)
eventFrame:SetScript("OnUpdate", function(_, elapsed)
    updateElapsed = updateElapsed + elapsed
    if updateElapsed >= 2 then
        updateElapsed = 0
        if frame and frame:IsShown() and not InCombatLockdown() then
            local ok, err = pcall(Refresh, true)
            if not ok then QTM_Debug("ОШИБКА Refresh (OnUpdate): " .. tostring(err)) end
        end
    end
end)