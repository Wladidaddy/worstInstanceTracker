worstInstanceTrackerDB = worstInstanceTrackerDB or { runs = {}, history = {}, minimapPos = 45 }
worstInstanceTrackerDB.history = worstInstanceTrackerDB.history or {}
worstInstanceTrackerDB.minimapPos = worstInstanceTrackerDB.minimapPos or 45

local MAX_DISPLAY_ROWS = 8
local REENTRY_THRESHOLD = 300
local rowFrames = {}
local inInstance = false
local currentZone = ""
local entryTime = 0
local mobKills = 0
local totalXP = 0
local totalRawMoney = 0
local enterLevel = 0
local groupSnapshot = {}
local wasExplicitlyReset = false
local activeTab = 1
local scrollOffset = 0

local CLASS_COLORS_HEX = {
    ["WARRIOR"] = "C79C6E",
    ["PALADIN"] = "F58CBA",
    ["HUNTER"]  = "ABD473",
    ["ROGUE"]   = "FFF569",
    ["PRIEST"]  = "FFFFFF",
    ["SHAMAN"]  = "0070DE",
    ["MAGE"]    = "69CCF0",
    ["WARLOCK"] = "9482C9",
    ["DRUID"]   = "FF7D0A",
}

local function GetAccurateZone()
    local real = GetRealZoneText() or ""
    local sub = GetSubZoneText() or ""
    local mini = GetMinimapZoneText() or ""

    if string.find(string.lower(sub .. " " .. mini), "vault") then
        return "Stormwind Vault"
    end
    if string.find(string.lower(sub .. " " .. mini), "stockade") or real == "Stormwind City" then
        return "Stormwind Stockade"
    end
    if sub ~= "" and sub ~= "Blackrock Mountain" and sub ~= "Orgrimmar" then
        return sub
    end
    return real ~= "" and real or "Dungeon"
end

local mainFrame = CreateFrame("Frame", "worstTrackerMainFrame", UIParent)
mainFrame:SetWidth(400)
mainFrame:SetHeight(330)
mainFrame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
mainFrame:SetMovable(true)
mainFrame:EnableMouse(true)
mainFrame:RegisterForDrag("LeftButton")
mainFrame:SetScript("OnDragStart", function() this:StartMoving() end)
mainFrame:SetScript("OnDragStop", function() this:StopMovingOrSizing() end)
mainFrame:EnableMouseWheel(true)
mainFrame:Hide()

local title = mainFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
title:SetPoint("TOP", mainFrame, "TOP", 0, -10)
title:SetText("worstInstanceTracker")

local statusText = mainFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
statusText:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 15, -28)
statusText:SetText("Hourly Lockouts: 0/5")

local closeBtn = CreateFrame("Button", "worstTrackerCloseBtn", mainFrame, "UIPanelCloseButton")
closeBtn:SetPoint("TOPRIGHT", mainFrame, "TOPRIGHT", -2, -2)

local tab1 = CreateFrame("Button", "worstTrackerTab1", mainFrame, "UIPanelButtonTemplate")
tab1:SetWidth(90)
tab1:SetHeight(20)
tab1:SetPoint("BOTTOMLEFT", mainFrame, "BOTTOMLEFT", 12, 10)
tab1:SetText("Lockouts")
tab1:SetScript("OnClick", function()
    activeTab = 1
    scrollOffset = 0
    worstInstanceTracker_UpdateUI()
end)

local tab2 = CreateFrame("Button", "worstTrackerTab2", mainFrame, "UIPanelButtonTemplate")
tab2:SetWidth(90)
tab2:SetHeight(20)
tab2:SetPoint("LEFT", tab1, "RIGHT", 5, 0)
tab2:SetText("History Log")
tab2:SetScript("OnClick", function()
    activeTab = 2
    scrollOffset = 0
    worstInstanceTracker_UpdateUI()
end)

local clearBtn = CreateFrame("Button", "worstTrackerClearBtn", mainFrame, "UIPanelButtonTemplate")
clearBtn:SetWidth(75)
clearBtn:SetHeight(20)
clearBtn:SetPoint("BOTTOMRIGHT", mainFrame, "BOTTOMRIGHT", -12, 10)
clearBtn:SetText("Clear View")
clearBtn:SetScript("OnClick", function()
    if activeTab == 1 then
        worstInstanceTrackerDB.runs = {}
        DEFAULT_CHAT_FRAME:AddMessage("|cff00ff00[worstInstanceTracker]|r Active hourly lockouts cleared.")
    else
        worstInstanceTrackerDB.history = {}
        DEFAULT_CHAT_FRAME:AddMessage("|cff00ff00[worstInstanceTracker]|r Instance history log cleared.")
    end
    scrollOffset = 0
    worstInstanceTracker_UpdateUI()
end)

mainFrame:SetScript("OnMouseWheel", function()
    if activeTab == 2 then
        local total = table.getn(worstInstanceTrackerDB.history or {})
        if arg1 > 0 then
            scrollOffset = math.max(0, scrollOffset - 1)
        else
            if (scrollOffset + MAX_DISPLAY_ROWS) < total then
                scrollOffset = scrollOffset + 1
            end
        end
        worstInstanceTracker_UpdateUI()
    end
end)

local function DeleteItemByIndex(index)
    local targetTable = (activeTab == 1) and worstInstanceTrackerDB.runs or worstInstanceTrackerDB.history
    if targetTable and targetTable[index] then
        local removedZone = targetTable[index].zone or "Unknown"
        table.remove(targetTable, index)
        worstInstanceTracker_UpdateUI()
        DEFAULT_CHAT_FRAME:AddMessage("|cff00ff00[worstInstanceTracker]|r Removed entry: |cffffd200" .. removedZone .. "|r")
    end
end

local function FormatMoney(amount)
    if not amount or amount <= 0 then return "0c" end
    local gold = math.floor(amount / 10000)
    local silver = math.floor(math.mod(amount, 10000) / 100)
    local copper = math.mod(amount, 100)
    local str = ""
    if gold > 0 then str = str .. "|cffffd700" .. gold .. "g|r " end
    if silver > 0 or gold > 0 then str = str .. "|cffc7c7cf" .. silver .. "s|r " end
    str = str .. "|cffeda55f" .. copper .. "c|r"
    return str
end

local function SnapshotGroup()
    local members = {}
    local pName = UnitName("player")
    local _, pClass = UnitClass("player")
    local pGuild = GetGuildInfo("player") or ""
    table.insert(members, {
        name = pName,
        level = UnitLevel("player"),
        class = pClass or "PALADIN",
        guild = pGuild
    })

    local numParty = GetNumPartyMembers()
    if numParty > 0 then
        for i = 1, numParty do
            local unit = "party" .. i
            local name = UnitName(unit)
            if name then
                local _, uClass = UnitClass(unit)
                local gName = GetGuildInfo(unit) or ""
                table.insert(members, {
                    name = name,
                    level = UnitLevel(unit) or 0,
                    class = uClass or "WARRIOR",
                    guild = gName
                })
            end
        end
    end
    return members
end

local function SkinForPfUI()
    if pfUI and pfUI.api then
        pfUI.api.CreateBackdrop(mainFrame, nil, nil, 0.85)
        pfUI.api.SkinButton(tab1)
        pfUI.api.SkinButton(tab2)
        pfUI.api.SkinButton(clearBtn)
        pfUI.api.SkinCloseButton(closeBtn, mainFrame.backdrop, -3, -3)

        if pfUI.font_default then
            title:SetFont(pfUI.font_default, 12, "OUTLINE")
            statusText:SetFont(pfUI.font_default, 10, "OUTLINE")
        end

        if pfUI.gui and pfUI.gui.UnlockPositions then
            table.insert(pfUI.movables, mainFrame)
        end
    else
        mainFrame:SetBackdrop({
            bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
            edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
            tile = true, tileSize = 32, edgeSize = 24,
            insets = { left = 8, right = 8, top = 8, bottom = 8 }
        })
    end
end

local function ShowRunTooltip(frame)
    if not frame.itemData then return end
    local r = frame.itemData

    GameTooltip:SetOwner(frame, "ANCHOR_RIGHT")
    GameTooltip:ClearLines()
    GameTooltip:AddLine("|cffff2020Instance (" .. (r.zone or "Unknown") .. ")|r")
    GameTooltip:AddLine("|cffaaaaaaTime Entered:|r " .. date("%a %b %d %I:%M%p", r.time))
    if r.leaveTime and r.leaveTime > 0 then
        GameTooltip:AddLine("|cffaaaaaaTime Left:|r " .. date("%a %b %d %I:%M%p", r.leaveTime))
    end

    local dur = r.duration or 0
    GameTooltip:AddLine(string.format("|cffaaaaaaTime Inside:|r %d minutes %d seconds", math.floor(dur / 60), math.mod(dur, 60)))
    GameTooltip:AddLine("|cffaaaaaaMob Count:|r " .. (r.kills or 0))
    GameTooltip:AddLine("|cffaaaaaaExperience:|r " .. (r.xp or 0))

    local avgXP = 0
    if (r.kills or 0) > 0 then
        avgXP = (r.xp or 0) / r.kills
    end
    GameTooltip:AddLine(string.format("|cffaaaaaaAverage XP/Mob:|r %.2f", avgXP))
    GameTooltip:AddLine("|cffaaaaaaRaw Gold From Mobs:|r " .. FormatMoney(r.money or 0))
    GameTooltip:AddLine("|cffaaaaaaEntered Level:|r " .. (r.enterLevel or UnitLevel("player")))
    GameTooltip:AddLine("|cffaaaaaaLeft Level:|r " .. (r.leaveLevel or UnitLevel("player")))

    if r.members and table.getn(r.members) > 0 then
        local sumLvl = 0
        for _, m in ipairs(r.members) do
            sumLvl = sumLvl + (m.level or 0)
        end
        local avgLvl = sumLvl / table.getn(r.members)
        GameTooltip:AddLine(string.format("|cffaaaaaaAverage Group Level:|r %.1f", avgLvl))
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("|cffffd200Group Members:|r")
        for _, m in ipairs(r.members) do
            local gStr = (m.guild ~= "") and (" |cff888888(" .. m.guild .. ")|r") or ""
            local classHex = CLASS_COLORS_HEX[m.class] or "FFFFFF"
            GameTooltip:AddLine(string.format("  |cffffffff%d|r |cff%s%s|r%s", m.level, classHex, m.name, gStr))
        end
    end

    GameTooltip:Show()
end

local function CreateUIRows()
    for i = 1, MAX_DISPLAY_ROWS do
        local row = CreateFrame("Frame", "worstTrackerRow" .. i, mainFrame)
        row:SetWidth(376)
        row:SetHeight(24)
        row:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 12, -26 - (i * 26))
        row:EnableMouse(true)

        local bg = row:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints(row)
        bg:SetTexture(0, 0, 0, 0.4)
        row.bg = bg

        if pfUI and pfUI.api then
            pfUI.api.CreateBackdrop(row, nil, nil, 0.5)
        end

        local delBtn = CreateFrame("Button", nil, row)
        delBtn:SetWidth(16)
        delBtn:SetHeight(16)
        delBtn:SetPoint("LEFT", row, "LEFT", 4, 0)
        delBtn:SetNormalTexture("Interface\\Buttons\\UI-GroupLoot-Pass-Up")
        delBtn:SetPushedTexture("Interface\\Buttons\\UI-GroupLoot-Pass-Down")
        delBtn:SetHighlightTexture("Interface\\Buttons\\UI-GroupLoot-Pass-Highlight")
        delBtn:SetScript("OnClick", function()
            if this:GetParent().dbIndex then
                DeleteItemByIndex(this:GetParent().dbIndex)
            end
        end)
        row.delBtn = delBtn

        local left = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
        left:SetPoint("LEFT", delBtn, "RIGHT", 4, 0)
        left:SetJustifyH("LEFT")
        row.left = left

        local right = row:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
        right:SetPoint("RIGHT", row, "RIGHT", -6, 0)
        right:SetJustifyH("RIGHT")
        row.right = right

        row:SetScript("OnEnter", function()
            this.bg:SetTexture(1, 1, 1, 0.15)
            ShowRunTooltip(this)
        end)
        row:SetScript("OnLeave", function()
            this.bg:SetTexture(0, 0, 0, 0.4)
            GameTooltip:Hide()
        end)

        rowFrames[i] = row
        row:Hide()
    end
end

local function CleanupOldRuns()
    local now = time()
    local cutoff = now - 3600
    local validRuns = {}
    for i = 1, table.getn(worstInstanceTrackerDB.runs) do
        if worstInstanceTrackerDB.runs[i].time > cutoff then
            table.insert(validRuns, worstInstanceTrackerDB.runs[i])
        end
    end
    worstInstanceTrackerDB.runs = validRuns
end

function worstInstanceTracker_UpdateUI()
    if not mainFrame:IsVisible() then return end
    CleanupOldRuns()

    local now = time()

    if activeTab == 1 then
        local count = table.getn(worstInstanceTrackerDB.runs)
        local lockColor = "|cff00ff00"
        if count >= 5 then lockColor = "|cffff0000" elseif count >= 4 then lockColor = "|cffffff00" end
        statusText:SetText(string.format("Hourly Lockouts: %s%d/5|r", lockColor, count))

        for i = 1, MAX_DISPLAY_ROWS do
            local row = rowFrames[i]
            if i <= count then
                local dbIndex = count - i + 1
                local r = worstInstanceTrackerDB.runs[dbIndex]
                local timeLeft = 3600 - (now - r.time)
                local dur = r.duration or 0

                row.dbIndex = dbIndex
                row.itemData = r
                row.left:SetText(string.format("|cffffd200%s|r |cff888888(Kills: %d | Dur: %dm)|r", r.zone, r.kills or 0, math.floor(dur / 60)))
                
                if timeLeft > 0 then
                    row.right:SetText(string.format("|cffaaaaaa%dm %ds|r", math.floor(timeLeft / 60), math.mod(timeLeft, 60)))
                else
                    row.right:SetText("|cff55ff55Ready|r")
                end
                row:Show()
            else
                row.dbIndex = nil
                row.itemData = nil
                row:Hide()
            end
        end
    else
        local totalHistory = table.getn(worstInstanceTrackerDB.history or {})
        statusText:SetText(string.format("Total Recorded Runs: |cffffd200%d|r (Scroll to browse)", totalHistory))

        for i = 1, MAX_DISPLAY_ROWS do
            local row = rowFrames[i]
            local displayIndex = (totalHistory - scrollOffset) - (i - 1)
            if displayIndex > 0 and displayIndex <= totalHistory then
                local r = worstInstanceTrackerDB.history[displayIndex]
                local dur = r.duration or 0

                row.dbIndex = displayIndex
                row.itemData = r
                row.left:SetText(string.format("|cffffd200%s|r |cff888888(K: %d | Dur: %dm)|r", r.zone, r.kills or 0, math.floor(dur / 60)))
                row.right:SetText("|cffaaaaaa" .. date("%m/%d %H:%M", r.time) .. "|r")
                row:Show()
            else
                row.dbIndex = nil
                row.itemData = nil
                row:Hide()
            end
        end
    end
end

local minimapBtn = CreateFrame("Button", "worstTrackerMinimapButton", Minimap)
minimapBtn:SetWidth(31)
minimapBtn:SetHeight(31)
minimapBtn:SetFrameStrata("LOW")
minimapBtn:SetToplevel(true)
minimapBtn:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-Button-Highlight")
minimapBtn:RegisterForClicks("LeftButtonUp")
minimapBtn:RegisterForDrag("RightButton")

local minimapIcon = minimapBtn:CreateTexture(nil, "BACKGROUND")
minimapIcon:SetWidth(20)
minimapIcon:SetHeight(20)
minimapIcon:SetPoint("CENTER", minimapBtn, "CENTER", 0, 0)
minimapIcon:SetTexture("Interface\\Icons\\Spell_Holy_MindVision")

local minimapBorder = minimapBtn:CreateTexture(nil, "OVERLAY")
minimapBorder:SetWidth(53)
minimapBorder:SetHeight(53)
minimapBorder:SetPoint("TOPLEFT", minimapBtn, "TOPLEFT", 0, 0)
minimapBorder:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")

local function UpdateMinimapButtonPos()
    local angle = math.rad(worstInstanceTrackerDB.minimapPos or 45)
    local x = math.cos(angle) * 80
    local y = math.sin(angle) * 80
    minimapBtn:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

minimapBtn:SetScript("OnDragStart", function()
    this.isDragging = true
end)

minimapBtn:SetScript("OnDragStop", function()
    this.isDragging = false
end)

minimapBtn:SetScript("OnUpdate", function()
    if this.isDragging then
        local mx, my = Minimap:GetCenter()
        local px, py = GetCursorPosition()
        local scale = UIParent:GetEffectiveScale()
        px, py = px / scale, py / scale
        local angle = math.deg(math.atan2(py - my, px - mx))
        if angle < 0 then angle = angle + 360 end
        worstInstanceTrackerDB.minimapPos = angle
        UpdateMinimapButtonPos()
    end
end)

local function ShowMinimapTooltip()
    CleanupOldRuns()
    local now = time()
    local count1h = table.getn(worstInstanceTrackerDB.runs)

    local count24h = 0
    local cutoff24h = now - 86400
    for i = 1, table.getn(worstInstanceTrackerDB.history or {}) do
        if worstInstanceTrackerDB.history[i].time > cutoff24h then
            count24h = count24h + 1
        end
    end

    GameTooltip:SetOwner(minimapBtn, "ANCHOR_BOTTOMLEFT")
    GameTooltip:ClearLines()
    GameTooltip:AddLine("|cffffd200worstInstanceTracker|r")
    GameTooltip:AddLine(string.format("|cffff8000%d|r instances in the past hour.", count1h))
    GameTooltip:AddLine(string.format("|cffff8000%d|r instances in the past 24h.", count24h))

    if count1h < 5 then
        GameTooltip:AddLine("|cff00ff00Next instance available now.|r")
    else
        local oldestRun = worstInstanceTrackerDB.runs[1]
        local waitSec = 3600 - (now - oldestRun.time)
        GameTooltip:AddLine(string.format("|cffff0000Next instance in %dm %ds|r", math.floor(waitSec / 60), math.mod(waitSec, 60)))
    end

    if count1h > 0 then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("|cffffd200Current Hour Lockouts:|r")
        for i = 1, count1h do
            local r = worstInstanceTrackerDB.runs[i]
            local expireSec = 3600 - (now - r.time)
            if expireSec > 0 then
                GameTooltip:AddLine(string.format("  |cff69ccf0%s|r expires in |cffffffff%d minutes %d seconds|r", r.zone, math.floor(expireSec / 60), math.mod(expireSec, 60)))
            else
                GameTooltip:AddLine(string.format("  |cff69ccf0%s|r |cff00ff00expired|r", r.zone))
            end
        end
    end

    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("|cff69ccf0Left-Click|r Open Instance Frame", 0.7, 0.7, 0.7)
    GameTooltip:AddLine("|cff69ccf0Right-Drag|r Move Button", 0.7, 0.7, 0.7)
    GameTooltip:Show()
end

minimapBtn:SetScript("OnEnter", function()
    ShowMinimapTooltip()
end)

minimapBtn:SetScript("OnLeave", function()
    GameTooltip:Hide()
end)

minimapBtn:SetScript("OnClick", function()
    if mainFrame:IsVisible() then
        mainFrame:Hide()
    else
        mainFrame:Show()
        worstInstanceTracker_UpdateUI()
    end
end)

local orig_ResetInstances = ResetInstances
function ResetInstances()
    wasExplicitlyReset = true
    if orig_ResetInstances then orig_ResetInstances() end
end

local core = CreateFrame("Frame", "worstTrackerCore")
core:RegisterEvent("PLAYER_ENTERING_WORLD")
core:RegisterEvent("ZONE_CHANGED_NEW_AREA")
core:RegisterEvent("CHAT_MSG_SYSTEM")
core:RegisterEvent("CHAT_MSG_COMBAT_XP_GAIN")
core:RegisterEvent("CHAT_MSG_COMBAT_HOSTILE_DEATH")
core:RegisterEvent("CHAT_MSG_MONEY")

core:SetScript("OnEvent", function()
    if event == "CHAT_MSG_SYSTEM" then
        if arg1 and string.find(arg1, "has been reset") then
            wasExplicitlyReset = true
        end
        return
    end

    if event == "CHAT_MSG_MONEY" and inInstance then
        local text = arg1 or ""
        local g, s, c = 0, 0, 0

        local _, _, goldMatch = string.find(text, "(%d+)%s+[Gg]old")
        if goldMatch then g = tonumber(goldMatch) or 0 end

        local _, _, silverMatch = string.find(text, "(%d+)%s+[Ss]ilver")
        if silverMatch then s = tonumber(silverMatch) or 0 end

        local _, _, copperMatch = string.find(text, "(%d+)%s+[Cc]opper")
        if copperMatch then c = tonumber(copperMatch) or 0 end

        local looted = (g * 10000) + (s * 100) + c
        if looted > 0 then
            totalRawMoney = totalRawMoney + looted
            local runIndex = table.getn(worstInstanceTrackerDB.runs)
            if runIndex > 0 then
                worstInstanceTrackerDB.runs[runIndex].money = totalRawMoney
            end
            local histIndex = table.getn(worstInstanceTrackerDB.history)
            if histIndex > 0 then
                worstInstanceTrackerDB.history[histIndex].money = totalRawMoney
            end
        end
        return
    end

    if event == "CHAT_MSG_COMBAT_XP_GAIN" and inInstance then
        local _, _, gained = string.find(arg1 or "", "(%d+)%s+experience")
        if gained then
            totalXP = totalXP + (tonumber(gained) or 0)
            local runIndex = table.getn(worstInstanceTrackerDB.runs)
            if runIndex > 0 then
                worstInstanceTrackerDB.runs[runIndex].xp = totalXP
            end
            local histIndex = table.getn(worstInstanceTrackerDB.history)
            if histIndex > 0 then
                worstInstanceTrackerDB.history[histIndex].xp = totalXP
            end
        end
        return
    end

    if event == "CHAT_MSG_COMBAT_HOSTILE_DEATH" and inInstance then
        local text = arg1 or ""
        if not string.find(text, "slain") and (string.find(text, "dies") or string.find(text, "destroyed")) then
            mobKills = mobKills + 1
            local runIndex = table.getn(worstInstanceTrackerDB.runs)
            if runIndex > 0 then
                worstInstanceTrackerDB.runs[runIndex].kills = mobKills
            end
            local histIndex = table.getn(worstInstanceTrackerDB.history)
            if histIndex > 0 then
                worstInstanceTrackerDB.history[histIndex].kills = mobKills
            end
        end
        return
    end

    if event == "PLAYER_ENTERING_WORLD" or event == "ZONE_CHANGED_NEW_AREA" then
        local isInst, instType = IsInInstance()
        local zone = GetAccurateZone()

        if isInst and (instType == "party" or instType == "raid") then
            if not inInstance then
                inInstance = true
                currentZone = zone
                local now = time()
                local lastRun = worstInstanceTrackerDB.runs[table.getn(worstInstanceTrackerDB.runs)]

                local isSameInstance = false
                if lastRun and lastRun.zone == zone and not wasExplicitlyReset then
                    local elapsed = now - (lastRun.leaveTime or lastRun.time)
                    if elapsed < REENTRY_THRESHOLD then
                        isSameInstance = true
                    end
                end

                if isSameInstance then
                    entryTime = now - (lastRun.duration or 0)
                    mobKills = lastRun.kills or 0
                    totalXP = lastRun.xp or 0
                    totalRawMoney = lastRun.money or 0
                    enterLevel = lastRun.enterLevel or UnitLevel("player")
                    groupSnapshot = lastRun.members or SnapshotGroup()
                else
                    entryTime = now
                    mobKills = 0
                    totalXP = 0
                    totalRawMoney = 0
                    enterLevel = UnitLevel("player")
                    groupSnapshot = SnapshotGroup()

                    local newEntry = {
                        zone = zone,
                        time = entryTime,
                        leaveTime = 0,
                        kills = 0,
                        xp = 0,
                        money = 0,
                        enterLevel = enterLevel,
                        leaveLevel = enterLevel,
                        members = groupSnapshot,
                        duration = 0
                    }

                    table.insert(worstInstanceTrackerDB.runs, newEntry)
                    table.insert(worstInstanceTrackerDB.history, newEntry)
                    wasExplicitlyReset = false
                end
                worstInstanceTracker_UpdateUI()
            end
        else
            if inInstance then
                local now = time()
                local duration = now - entryTime
                
                local runIndex = table.getn(worstInstanceTrackerDB.runs)
                if runIndex > 0 then
                    worstInstanceTrackerDB.runs[runIndex].duration = duration
                    worstInstanceTrackerDB.runs[runIndex].kills = mobKills
                    worstInstanceTrackerDB.runs[runIndex].xp = totalXP
                    worstInstanceTrackerDB.runs[runIndex].money = totalRawMoney
                    worstInstanceTrackerDB.runs[runIndex].leaveLevel = UnitLevel("player")
                    worstInstanceTrackerDB.runs[runIndex].leaveTime = now
                end

                local histIndex = table.getn(worstInstanceTrackerDB.history)
                if histIndex > 0 then
                    worstInstanceTrackerDB.history[histIndex].duration = duration
                    worstInstanceTrackerDB.history[histIndex].kills = mobKills
                    worstInstanceTrackerDB.history[histIndex].xp = totalXP
                    worstInstanceTrackerDB.history[histIndex].money = totalRawMoney
                    worstInstanceTrackerDB.history[histIndex].leaveLevel = UnitLevel("player")
                    worstInstanceTrackerDB.history[histIndex].leaveTime = now
                end

                inInstance = false
                currentZone = ""
                worstInstanceTracker_UpdateUI()
            end
        end
    end
end)

local function SetupPfUISettings()
    if pfUI and pfUI.gui and pfUI.gui.CreateConfig then
        pfUI.gui.tabs.thirdparty.tabs.worsttracker = pfUI.gui.tabs.thirdparty:CreateTabChild("worstTracker", true)
        pfUI.gui.tabs.thirdparty.tabs.worsttracker:SetScript("OnShow", function()
            this.title = this:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            this.title:SetPoint("TOPLEFT", 15, -15)
            this.title:SetText("worstInstanceTracker")

            if not this.toggleBtn then
                this.toggleBtn = CreateFrame("Button", nil, this, "UIPanelButtonTemplate")
                this.toggleBtn:SetWidth(140)
                this.toggleBtn:SetHeight(22)
                this.toggleBtn:SetPoint("TOPLEFT", 15, -45)
                this.toggleBtn:SetText("Toggle Tracker Frame")
                this.toggleBtn:SetScript("OnClick", function()
                    if mainFrame:IsVisible() then mainFrame:Hide() else mainFrame:Show(); worstInstanceTracker_UpdateUI() end
                end)
                if pfUI.api then pfUI.api.SkinButton(this.toggleBtn) end
            end
        end)
    end
end

local timerFrame = CreateFrame("Frame")
local lastTick = 0
timerFrame:SetScript("OnUpdate", function()
    if (GetTime() - lastTick) > 1.0 then
        lastTick = GetTime()
        worstInstanceTracker_UpdateUI()
        if GameTooltip:IsOwned(minimapBtn) then
            ShowMinimapTooltip()
        end
    end
end)

local initFrame = CreateFrame("Frame")
initFrame:RegisterEvent("VARIABLES_LOADED")
initFrame:SetScript("OnEvent", function()
    SkinForPfUI()
    CreateUIRows()
    SetupPfUISettings()
    UpdateMinimapButtonPos()
end)

SLASH_WORSTTRACKER1 = "/wit"
SLASH_WORSTTRACKER2 = "/worsttracker"

SlashCmdList["WORSTTRACKER"] = function()
    if mainFrame:IsVisible() then
        mainFrame:Hide()
    else
        mainFrame:Show()
        worstInstanceTracker_UpdateUI()
    end
end