--[[
    FissalRelay_UI.lua
    Settings panel (LibAddonMenu-2.0), Floating Telemetry HUD Status Meter,
    and TTC Guild Bumper Interface
    Crafted by Echo & Fissal for Fissal Relay and the Redfur Guilds.
]]--

FissalRelay = FissalRelay or {}
local FR = FissalRelay

-- Safe scene fragment attachment helpers
local function SafeAddFragment(scene, fragment)
    if scene and fragment then
        if not scene.HasFragment or not scene:HasFragment(fragment) then
            scene:AddFragment(fragment)
        end
    end
end

local function SafeRemoveFragment(scene, fragment)
    if scene and fragment then
        if not scene.HasFragment or scene:HasFragment(fragment) then
            scene:RemoveFragment(fragment)
        end
    end
end

-- Helper: Format seconds into a friendly ETA string
local function FormatETA(seconds)
    if not seconds or seconds ~= seconds or seconds == math.huge or seconds < 0 then return "" end
    if seconds < 60 then
        return string.format("~%ds", math.max(1, math.floor(seconds)))
    elseif seconds < 3600 then
        local m = math.floor(seconds / 60)
        local s = math.floor(seconds % 60)
        return string.format("~%dm %ds", m, s)
    else
        local h = math.floor(seconds / 3600)
        local m = math.floor((seconds % 3600) / 60)
        return string.format("~%dh %dm", h, m)
    end
end

-- Helper: Query live LibHistoire cache link state and processor event queues
local function GetLibHistoireSyncStatus()
    local totalCategories = 0
    local linkedCategories = 0
    local requestingCategories = 0
    local totalPendingEvents = 0
    local maxTimeLeft = 0
    local totalSpeed = 0

    local numGuilds = GetNumGuilds()
    for i = 1, numGuilds do
        local guildId = GetGuildId(i)
        for _, cat in ipairs({ GUILD_HISTORY_EVENT_CATEGORY_TRADER, GUILD_HISTORY_EVENT_CATEGORY_BANKED_CURRENCY, GUILD_HISTORY_EVENT_CATEGORY_ROSTER }) do
            local canTrack = FR.CanTrackCategory and FR:CanTrackCategory(guildId, cat)

            if canTrack then
                totalCategories = totalCategories + 1
                if LibHistoire and LibHistoire.internal and LibHistoire.internal.historyCache then
                    local cache = LibHistoire.internal.historyCache:GetCategoryCache(guildId, cat)
                    if cache then
                        if cache.HasLinked and cache:HasLinked() then
                            linkedCategories = linkedCategories + 1
                        elseif cache.HasPendingRequest and cache:HasPendingRequest() then
                            requestingCategories = requestingCategories + 1
                        end
                    end
                end
            end
        end
    end

    for _, proc in pairs(FR.processors or {}) do
        if proc.GetPendingEventMetrics then
            local remaining, speed, timeLeft = proc:GetPendingEventMetrics()
            if remaining and remaining > 0 then
                totalPendingEvents = totalPendingEvents + remaining
                if speed and speed > 0 then totalSpeed = totalSpeed + speed end
                if timeLeft and timeLeft > maxTimeLeft then maxTimeLeft = timeLeft end
            end
        end
    end

    return linkedCategories, totalCategories, requestingCategories, totalPendingEvents, totalSpeed, maxTimeLeft
end

--[[ =========================================================================
     UNIFIED COLLAPSIBLE MULTI-MODE HUD (Status | Recon | Bid Trail | Zone Nav)
========================================================================= ]]--

local UNIFIED_HUD_WIDTH = 396
local UNIFIED_HUD_COLLAPSED_H = 34
local UNIFIED_HUD_EXPANDED_H = 274

local function StyleUnifiedModeTab(self, btn, active, rgb)
    if not btn or not self.UpdateTactileTheme then return end
    if active then
        self:UpdateTactileTheme(btn, {
            normalBg = { rgb[1] * 0.20, rgb[2] * 0.20, rgb[3] * 0.20, 0.96 },
            hoverBg = { rgb[1] * 0.28, rgb[2] * 0.28, rgb[3] * 0.28, 1.0 },
            normalEdge = { rgb[1], rgb[2], rgb[3], 1.0 },
            hoverEdge = { 1, 1, 1, 1 },
            normalTextColor = { math.min(1, rgb[1] + 0.25), math.min(1, rgb[2] + 0.25), math.min(1, rgb[3] + 0.25), 1 },
            hoverTextColor = { 1, 1, 1, 1 },
        })
    else
        self:UpdateTactileTheme(btn, {
            normalBg = { 0.06, 0.06, 0.09, 0.85 },
            hoverBg = { 0.12, 0.13, 0.18, 0.95 },
            normalEdge = { 0.28, 0.28, 0.34, 0.65 },
            hoverEdge = { rgb[1], rgb[2], rgb[3], 0.85 },
            normalTextColor = { 0.65, 0.68, 0.72, 1 },
            hoverTextColor = { 1, 1, 1, 1 },
        })
    end
end
FR.StyleUnifiedModeTab = StyleUnifiedModeTab

function FR:ShouldShowUnifiedHud()
    if not self.savedVars or not self.savedVars.settings then return false end
    if not self.savedVars.settings.showHud then return false end
    if self._inCombatHudHidden == true then return false end
    if IsUnitInCombat and IsUnitInCombat("player") then return false end
    if self.consoleWindow and not self.consoleWindow:IsHidden() then return false end
    return true
end

function FR:RefreshUnifiedHudFragment()
    if not self.hud or not self.hudFragment then return end
    local wantEnabled = (self.savedVars and self.savedVars.settings and self.savedVars.settings.showHud == true)
    if wantEnabled then
        SafeAddFragment(HUD_SCENE, self.hudFragment)
        SafeAddFragment(HUD_UI_SCENE, self.hudFragment)
        SafeRemoveFragment(WORLD_MAP_SCENE, self.hudFragment)
        SafeRemoveFragment(GAMEPAD_WORLD_MAP_SCENE, self.hudFragment)
    else
        SafeRemoveFragment(HUD_SCENE, self.hudFragment)
        SafeRemoveFragment(HUD_UI_SCENE, self.hudFragment)
        SafeRemoveFragment(WORLD_MAP_SCENE, self.hudFragment)
        SafeRemoveFragment(GAMEPAD_WORLD_MAP_SCENE, self.hudFragment)
    end

    if self.hudFragment.Refresh then
        pcall(function() self.hudFragment:Refresh() end)
    end

    local inHudScene = (not SCENE_MANAGER or not SCENE_MANAGER.IsShowing)
        or SCENE_MANAGER:IsShowing("hud") or SCENE_MANAGER:IsShowing("hudui")
    if not wantEnabled or not self:ShouldShowUnifiedHud() then
        self.hud:SetHidden(true)
        if self.HideWayfinder3DNav then self:HideWayfinder3DNav() end
    elseif inHudScene then
        self.hud:SetHidden(false)
    end
end

function FR:UpdateUnifiedModeTabStyles()
    local hud = self.hud
    if not hud or not hud.modeBtns then return end
    local mode = self.wayfinderMode or "status"
    StyleUnifiedModeTab(self, hud.modeBtns.status,   mode == "status",   { 0.95, 0.68, 0.16 })
    StyleUnifiedModeTab(self, hud.modeBtns.speedrun, mode == "speedrun", { 0.25, 0.95, 0.55 })
    StyleUnifiedModeTab(self, hud.modeBtns.bidtrail, mode == "bidtrail", { 1.00, 0.72, 0.18 })
    StyleUnifiedModeTab(self, hud.modeBtns.zonenav,  mode == "zonenav",  { 0.00, 0.90, 0.95 })
    if hud.bg and mode == "status" then
        hud.bg:SetEdgeColor(0.75, 0.50, 0.10, 0.95)
    end
    if self.hudElements and self.hudElements.consoleBtn then
        if mode == "bidtrail" then
            self.hudElements.consoleBtn:SetText("[Planner]")
        elseif mode == "speedrun" then
            self.hudElements.consoleBtn:SetText("[Recon]")
        else
            self.hudElements.consoleBtn:SetText("[Console]")
        end
    end
end

function FR:CreateHUD()
    if self.hud then return end
    if not self.savedVars or not self.savedVars.settings then return end

    local wm = WINDOW_MANAGER

    -- 1. Single Unified TopLevelWindow (396px wide, DL_CONTROLS so InformationTooltip always renders above)
    local hud = wm:CreateTopLevelWindow("FissalRelay_HUD")
    hud:SetDimensions(UNIFIED_HUD_WIDTH, UNIFIED_HUD_EXPANDED_H)
    hud:SetClampedToScreen(true)
    hud:SetMouseEnabled(true)
    hud:SetMovable(true)
    if hud.SetDrawTier and DT_MEDIUM then hud:SetDrawTier(DT_MEDIUM) end
    if hud.SetDrawLayer and DL_CONTROLS then hud:SetDrawLayer(DL_CONTROLS) end
    if hud.SetDrawLevel then hud:SetDrawLevel(20) end

    -- Anchor / Position restoration
    local pos = self.savedVars.settings.hudPos
    hud:ClearAnchors()
    if pos and pos.x and pos.y and (pos.x ~= 0 or pos.y ~= 0) then
        hud:SetAnchor(TOPLEFT, GuiRoot, TOPLEFT, pos.x, pos.y)
    else
        hud:SetAnchor(TOPRIGHT, GuiRoot, TOPRIGHT, -45, 85)
    end

    hud:SetHandler("OnMoveStop", function(control)
        self.savedVars.settings.hudPos = {
            x = control:GetLeft(),
            y = control:GetTop(),
        }
    end)

    -- 2. Dark Tinted Backdrop
    local backdrop = wm:CreateControl("$(parent)_Backdrop", hud, CT_BACKDROP)
    backdrop:SetAnchorFill()
    backdrop:SetCenterColor(0.04, 0.04, 0.06, 0.90)
    backdrop:SetEdgeColor(0.75, 0.50, 0.10, 0.95)
    backdrop:SetEdgeTexture("", 8, 1, 0)
    hud.bg = backdrop

    -- 3. Clock Addon Status Meter Munge Texture
    local munge = wm:CreateControl("$(parent)_Munge", hud, CT_TEXTURE)
    munge:SetAnchorFill()
    munge:SetTexture("EsoUI/Art/Performance/StatusMeterMunge.dds")
    munge:SetAlpha(0.60)

    -- 4. Header Icon
    local icon = wm:CreateControl("$(parent)_Icon", hud, CT_TEXTURE)
    icon:SetAnchor(TOPLEFT, hud, TOPLEFT, 10, 7)
    icon:SetDimensions(20, 20)
    icon:SetTexture("EsoUI/Art/MainMenu/menuBar_guilds_up.dds")

    -- 5. Close Button [×]
    local closeBtn = wm:CreateControl("$(parent)_Close", hud, CT_BUTTON)
    closeBtn:SetAnchor(TOPRIGHT, hud, TOPRIGHT, -6, 7)
    closeBtn:SetDimensions(20, 20)
    closeBtn:SetFont("ZoFontGameBold")
    closeBtn:SetNormalFontColor(0.65, 0.65, 0.65, 1)
    closeBtn:SetMouseOverFontColor(1, 0.35, 0.35, 1)
    closeBtn:SetText("X")
    closeBtn:SetHandler("OnClicked", function()
        self:ToggleHUD(false)
    end)
    closeBtn:SetHandler("OnMouseEnter", function(ctrl)
        InitializeTooltip(InformationTooltip, ctrl, TOP, 0, -4)
        SetTooltipText(InformationTooltip, "Hide Unified HUD (type /fissal ui or press Wayfinder keybind to restore).")
    end)
    closeBtn:SetHandler("OnMouseExit", function()
        ClearTooltip(InformationTooltip)
    end)

    -- 5b. Collapse / Expand Pill Toggle [▴] / [▾]
    local collapseBtn = wm:CreateControl("$(parent)_Collapse", hud, CT_BUTTON)
    collapseBtn:SetAnchor(RIGHT, closeBtn, LEFT, -3, 0)
    collapseBtn:SetDimensions(20, 20)
    collapseBtn:SetFont("ZoFontGameBold")
    collapseBtn:SetNormalFontColor(0.95, 0.76, 0.32, 1)
    collapseBtn:SetMouseOverFontColor(1, 0.95, 0.65, 1)
    collapseBtn:SetText("^")
    collapseBtn:SetHandler("OnClicked", function()
        self:ToggleHUDCollapsed()
    end)
    collapseBtn:SetHandler("OnMouseEnter", function(ctrl)
        InitializeTooltip(InformationTooltip, ctrl, TOP, 0, -4)
        local isCol = self.savedVars and self.savedVars.settings and self.savedVars.settings.hudCollapsed
        SetTooltipText(InformationTooltip, isCol and "Expand Unified Fissal HUD (Status / Recon / Bid Trail / Zone Nav)" or "Collapse into 396x34 Compact Pill")
    end)
    collapseBtn:SetHandler("OnMouseExit", function()
        ClearTooltip(InformationTooltip)
    end)

    -- 6. Console / Planner Quick Button [Console]
    local consoleBtn = wm:CreateControl("$(parent)_Console", hud, CT_BUTTON)
    consoleBtn:SetAnchor(RIGHT, collapseBtn, LEFT, -4, 0)
    consoleBtn:SetDimensions(68, 20)
    consoleBtn:SetFont("ZoFontGameSmall")
    consoleBtn:SetNormalFontColor(0, 1, 0.85, 1)
    consoleBtn:SetMouseOverFontColor(1, 0.9, 0.4, 1)
    consoleBtn:SetText("[Console]")
    consoleBtn:SetHandler("OnClicked", function()
        if self.ToggleConsole then
            local mode = self.wayfinderMode or "status"
            if mode == "bidtrail" then
                self.bidsSubView = "bidplan"
                self:ToggleConsole(true)
                if self.SelectConsoleTab then self:SelectConsoleTab(4) end
            elseif mode == "speedrun" then
                self.bidsSubView = "speedrun"
                self:ToggleConsole(true)
                if self.SelectConsoleTab then self:SelectConsoleTab(4) end
            else
                self:ToggleConsole()
            end
        end
    end)
    consoleBtn:SetHandler("OnMouseEnter", function(ctrl)
        InitializeTooltip(InformationTooltip, ctrl, TOP, 0, -4)
        SetTooltipText(InformationTooltip, "Open Fissal Command Console (jumps straight to Bid Planner or Flip Speedrun when in those HUD modes).")
    end)
    consoleBtn:SetHandler("OnMouseExit", function()
        ClearTooltip(InformationTooltip)
    end)

    -- 7. Header Title (visible when expanded)
    local title = wm:CreateControl("$(parent)_Title", hud, CT_LABEL)
    title:SetAnchor(LEFT, icon, RIGHT, 6, 0)
    title:SetAnchor(RIGHT, consoleBtn, LEFT, -6, 0)
    title:SetMaxLineCount(1)
    title:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    title:SetFont("ZoFontGameBold")
    title:SetText("|cFF9900FISSAL|r |c00FFCCRELAY|r")
    hud.titleLbl = title

    -- 7b. Compact Pill Summary Label (visible when collapsed)
    local pillLbl = wm:CreateControl("$(parent)_PillSummary", hud, CT_LABEL)
    pillLbl:SetAnchor(LEFT, icon, RIGHT, 6, 0)
    pillLbl:SetAnchor(RIGHT, consoleBtn, LEFT, -6, 0)
    pillLbl:SetMaxLineCount(1)
    pillLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    pillLbl:SetFont("ZoFontGameBold")
    pillLbl:SetText("|cFF9900Fissal|r | |c00FF00* Ready|r")
    pillLbl:SetHidden(true)
    pillLbl:SetMouseEnabled(true)
    pillLbl:SetHandler("OnMouseUp", function(_, button, upInside)
        if upInside and button == MOUSE_BUTTON_INDEX_LEFT then
            self:ToggleHUDCollapsed(false)
        elseif upInside and button == MOUSE_BUTTON_INDEX_RIGHT then
            if self.ToggleConsole then self:ToggleConsole() end
        end
    end)
    pillLbl:SetHandler("OnMouseEnter", function(ctrl)
        InitializeTooltip(InformationTooltip, ctrl, TOP, 0, -4)
        SetTooltipText(InformationTooltip, "Left-click to expand HUD | Right-click to open Fissal Command Console.")
    end)
    pillLbl:SetHandler("OnMouseExit", function() ClearTooltip(InformationTooltip) end)

    -- 8. Unified 4-Mode Tab Strip: [Status] | [Recon] | [Bid Trail] | [Zone Nav]
    local modeBar = wm:CreateControl("$(parent)_ModeBar", hud, CT_CONTROL)
    modeBar:SetAnchor(TOPLEFT, hud, TOPLEFT, 10, 32)
    modeBar:SetAnchor(TOPRIGHT, hud, TOPRIGHT, -10, 32)
    modeBar:SetHeight(22)
    hud.modeBar = modeBar

    local modeSpecs = {
        { id = "status",   label = "Status",     width = 74, tip = "Live sales ingest, LibHistoire link status, kiosk coverage, and bump telemetry. (Auto-Port inactive)" },
        { id = "speedrun", label = "Flip Recon", width = 96, tip = "Post-Tuesday-Flip scouting & open-stall hunting checklist (does NOT affect Weekly Bid Trail)." },
        { id = "bidtrail", label = "Bid Trail",  width = 94, tip = "Weekly blind bidding route with Wayshrine 0g Auto-Port, post-bid Auto-Port & native Bid dialog auto-prefill." },
        { id = "zonenav",  label = "Zone Nav",   width = 97, tip = "3D breadcrumb trail to Town, Overland, or Outlaw traders in your current zone." },
    }
    hud.modeBtns = {}
    local prevTab = nil
    for _, ms in ipairs(modeSpecs) do
        local mb = wm:CreateControl("$(parent)_Mode_" .. ms.id, modeBar, CT_BUTTON)
        if not prevTab then
            mb:SetAnchor(LEFT, modeBar, LEFT, 0, 0)
        else
            mb:SetAnchor(LEFT, prevTab, RIGHT, 5, 0)
        end
        mb:SetDimensions(ms.width, 20)
        mb:SetFont("ZoFontGameSmall")
        mb:SetText(ms.label)
        if self.StyleTactileButton then
            self:StyleTactileButton(mb, {
                tooltipTitle = ms.label,
                tooltipText = ms.tip,
            })
        end
        mb:SetHandler("OnClicked", function(ctrl)
            if self.SetWayfinderMode then
                self:SetWayfinderMode(ms.id, true)
            else
                self.wayfinderMode = ms.id
                self:ApplyHudCollapsedState()
                self:UpdateHUD()
            end
            if ms.id == "zonenav" and not self.zoneNavTarget and self.ShowZoneTradersMenu then
                self:ShowZoneTradersMenu(ctrl)
            end
        end)
        hud.modeBtns[ms.id] = mb
        prevTab = mb
    end

    -- 8b. Header Divider Line below Mode Tabs
    local divider = wm:CreateControl("$(parent)_Div1", hud, CT_TEXTURE)
    divider:SetAnchor(TOPLEFT, hud, TOPLEFT, 8, 56)
    divider:SetAnchor(TOPRIGHT, hud, TOPRIGHT, -8, 56)
    divider:SetHeight(1)
    divider:SetColor(0.8, 0.5, 0.1, 0.4)
    hud.divider = divider

    -- 9. Dual Content Panes (Status Telemetry Pane vs Wayfinder Navigation Pane)
    local statusPane = wm:CreateControl("$(parent)_StatusPane", hud, CT_CONTROL)
    statusPane:SetAnchor(TOPLEFT, hud, TOPLEFT, 0, 58)
    statusPane:SetAnchor(BOTTOMRIGHT, hud, BOTTOMRIGHT, 0, 0)
    hud.statusPane = statusPane

    local wayfinderPane = wm:CreateControl("$(parent)_WayfinderPane", hud, CT_CONTROL)
    wayfinderPane:SetAnchor(TOPLEFT, hud, TOPLEFT, 0, 58)
    wayfinderPane:SetAnchor(BOTTOMRIGHT, hud, BOTTOMRIGHT, 0, 0)
    wayfinderPane:SetHidden(true)
    hud.wayfinderPane = wayfinderPane

    self.hudExpandedControls = { title, modeBar, divider }

    -- 9b. Telemetry Meter Rows inside statusPane (1-line guarded)
    local function CreateMeterRow(name, labelText, yOffset)
        local lbl = wm:CreateControl("$(parent)_" .. name .. "_Lbl", statusPane, CT_LABEL)
        lbl:SetAnchor(TOPLEFT, statusPane, TOPLEFT, 12, yOffset)
        lbl:SetMaxLineCount(1)
        lbl:SetFont("ZoFontGame")
        lbl:SetColor(0.75, 0.75, 0.75, 1)
        lbl:SetText(labelText)

        local val = wm:CreateControl("$(parent)_" .. name .. "_Val", statusPane, CT_LABEL)
        val:SetAnchor(TOPRIGHT, statusPane, TOPRIGHT, -12, yOffset)
        val:SetWidth(246)
        val:SetMaxLineCount(1)
        val:SetFont("ZoFontGameBold")
        val:SetHorizontalAlignment(TEXT_ALIGN_RIGHT)
        val:SetText("--")
        val:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)

        return lbl, val
    end

    local _salesLbl,  _salesVal  = CreateMeterRow("Sales",   "Sales Ingest:",     6)
    local _syncLbl,   _syncVal   = CreateMeterRow("Sync",    "History Sync:",     28)
    local _kiosksLbl, _kiosksVal = CreateMeterRow("Kiosks",  "Kiosks & Bids:",    50)
    local _rosterLbl, _rosterVal = CreateMeterRow("Rosters", "Roster & Dues:",    72)
    local _readyLbl,  _readyVal  = CreateMeterRow("Ready",   "Upload Status:",    94)

    self.hudElements = {
        title       = title,
        consoleBtn  = consoleBtn,
        collapseBtn = collapseBtn,
        pillLbl     = pillLbl,
        salesVal    = _salesVal,
        syncVal     = _syncVal,
        kiosksVal   = _kiosksVal,
        rosterVal   = _rosterVal,
        readyVal    = _readyVal,
    }

    local readyLbl = _readyLbl
    local readyVal = _readyVal
    local function ShowReadyTooltip(ctrl)
        InitializeTooltip(InformationTooltip, ctrl, TOP, 0, -4)
        local saleCount = FR.GetCount and FR:GetCount("sales") or 0
        local deposits = FR.GetCount and FR:GetCount("deposits") or 0
        local totalGold = FR.savedVars and FR.savedVars.totalSalesGold or 0
        local isDirty = FR._svDirty == true
        local supportsPriority = FR.SupportsPrioritySave and FR:SupportsPrioritySave() or false
        local lastSaveTs = (FR.savedVars and FR.savedVars.lastPrioritySaveTs) or FR._lastPrioritySaveTs or 0
        local saveStatus
        if supportsPriority then
            saveStatus = isDirty and "|cFFD700* Staged (Auto-Save Pending)|r"
                or (lastSaveTs > 0 and string.format("|c59E08A* Flushed (%s ago)|r", ZO_FormatDurationAgo(math.max(0, GetTimeStamp() - lastSaveTs)))
                or "|c59E08A* Staged & Ready|r")
        else
            saveStatus = isDirty
                and "|cFFD700* Staged in RAM (flushes on /reloadui or logout)|r"
                or "|c59E08A* Ready (flushes on /reloadui or logout)|r"
        end
        local lines = {
            "|cFF9900Fissal Relay Sync Engine|r",
            "|c888888Status:|r " .. saveStatus,
            "",
            string.format("|c00FFCC%s|r Guild Sales recorded", ZO_LocalizeDecimalNumber(saleCount)),
            string.format("|cFFAA00%s|r Guild Bank Deposits recorded", ZO_LocalizeDecimalNumber(deposits)),
        }
        if totalGold > 0 then
            table.insert(lines, string.format("|cFFD700%s gold|r total sales volume", ZO_LocalizeDecimalNumber(totalGold)))
        end
        table.insert(lines, "")
        if supportsPriority then
            table.insert(lines, "|cE6C387How Micro-Sync Works:|r")
            table.insert(lines, "Fissal Relay automatically flushes new sales, bank deposits,")
            table.insert(lines, "and kiosk sweeps to disk in the background (30s debounce,")
            table.insert(lines, "wayshrine zoning, or /reloadui) so RedfurSync.exe can upload")
            table.insert(lines, "live without interrupting gameplay.")
        else
            table.insert(lines, "|cE6C387How Sync Persistence Works (PC ESO):|r")
            table.insert(lines, "Fissal Relay stages new sales, bank deposits, and kiosk")
            table.insert(lines, "recon in memory. ESO writes SavedVariables to disk on")
            table.insert(lines, "|c00FFCC/reloadui|r, character switch, or logout, and")
            table.insert(lines, "RedfurSync.exe immediately uploads the updated file.")
        end
        table.insert(lines, "")
        table.insert(lines, "|c888888- Zero manual exporting needed.\n- Safe, non-destructive background caching.|r")
        SetTooltipText(InformationTooltip, table.concat(lines, "\n"))
    end
    if readyLbl then
        readyLbl:SetMouseEnabled(true)
        readyLbl:SetHandler("OnMouseEnter", ShowReadyTooltip)
        readyLbl:SetHandler("OnMouseExit", function() ClearTooltip(InformationTooltip) end)
    end
    if readyVal then
        readyVal:SetMouseEnabled(true)
        readyVal:SetHandler("OnMouseEnter", ShowReadyTooltip)
        readyVal:SetHandler("OnMouseExit", function() ClearTooltip(InformationTooltip) end)
    end

    -- History Sync Channel Tooltip Breakdown
    local syncLbl = _syncLbl
    local syncVal = _syncVal

    local function ShowSyncTooltip(ctrl)
        InitializeTooltip(InformationTooltip, ctrl, TOP, 0, -4)
        local details = FR.GetLibHistoireChannelDetails and FR:GetLibHistoireChannelDetails() or {}
        local lines = { "|cFF9900History Sync Telemetry|r" }
        local eta = FR.GetNextAutoRequestEtaSeconds and FR:GetNextAutoRequestEtaSeconds() or nil
        if eta ~= nil then
            if eta <= 2 then
                table.insert(lines, "|c888888ZOS Auto Cooldown:|r |c59E08AReady now|r")
            else
                table.insert(lines, string.format("|c888888ZOS Auto Cooldown:|r |cFFD700Next slot in %s|r |c888888(1 per 4m)|r", FormatETA(eta)))
            end
        end
        if #details == 0 then
            table.insert(lines, "|c888888Connecting to LibHistoire cache...|r")
        else
            local nowTs = GetTimeStamp()
            local function FormatChan(ch, noReason)
                if not ch.canTrack then
                    return "|c666666[" .. noReason .. "]|r"
                elseif ch.linked then
                    return "|c00FF00[Linked]|r"
                elseif ch.processing then
                    return "|c00FFCC[Processing]|r"
                elseif ch.inFlight then
                    return "|c00FFCC[In-Flight]|r"
                elseif ch.pending then
                    local lag = (ch.newestTime and ch.newestTime > 0) and (" " .. ZO_FormatDurationAgo(math.max(0, nowTs - ch.newestTime))) or ""
                    return "|cFF9900[Queued" .. lag .. "]|r"
                else
                    return "|cFFCC00[Unlinked]|r"
                end
            end
            for _, d in ipairs(details) do
                local badge = d.isRedfur and "|cFFD700[RF]|r " or ""
                local rosterSuffix = (d.roster and d.roster.canTrack)
                    and ("  |  Roster: " .. FormatChan(d.roster, "Off"))
                    or ""
                table.insert(lines, string.format("%s|cFFFFFF%s|r\n  Sales: %s  |  Bank: %s%s",
                    badge, d.guildName,
                    FormatChan(d.trader, "No Trader"),
                    FormatChan(d.bank, "No Perms"),
                    rosterSuffix))
            end
        end
        table.insert(lines, "")
        table.insert(lines, "|c00FFCCLeft-Click:|r Open Guild History Fast-Sync Sprint (~2s/tab!)")
        table.insert(lines, "|cFFD700Right-Click:|r Open Fissal Command Console")
        SetTooltipText(InformationTooltip, table.concat(lines, "\n"))
    end

    local function OnSyncRowMouseUp(_, button, upInside)
        if not upInside then return end
        if button == MOUSE_BUTTON_INDEX_LEFT then
            if FR.OpenFastSyncSprint then FR:OpenFastSyncSprint() end
        elseif button == MOUSE_BUTTON_INDEX_RIGHT then
            if FR.ToggleConsole then
                FR:ToggleConsole(true)
                if FR.SelectConsoleTab then FR:SelectConsoleTab(1) end
            end
        end
    end

    if syncLbl then
        syncLbl:SetMouseEnabled(true)
        syncLbl:SetHandler("OnMouseEnter", ShowSyncTooltip)
        syncLbl:SetHandler("OnMouseExit", function() ClearTooltip(InformationTooltip) end)
        syncLbl:SetHandler("OnMouseUp", OnSyncRowMouseUp)
    end
    if syncVal then
        syncVal:SetMouseEnabled(true)
        syncVal:SetHandler("OnMouseEnter", ShowSyncTooltip)
        syncVal:SetHandler("OnMouseExit", function() ClearTooltip(InformationTooltip) end)
        syncVal:SetHandler("OnMouseUp", OnSyncRowMouseUp)
    end

    -- 10. Last Bump Meter Row (6th telemetry row)
    local _bumpLbl, _bumpVal = CreateMeterRow("Bump", "Last Bump:", 116)
    self.hudElements.bumpVal = _bumpVal

    local bumpLbl = _bumpLbl
    local bumpVal = _bumpVal
    local function ShowBumpTooltip(ctrl)
        InitializeTooltip(InformationTooltip, ctrl, TOP, 0, -4)
        local telem = FR.GetBumpTelemetryDetails and FR:GetBumpTelemetryDetails()
        if not telem then
            SetTooltipText(InformationTooltip, "|cFF9900TTC Bump Telemetry|r\n|c888888No bumps recorded yet this session.\nOpen Guild Store at a Banker to bump listings.|r")
            return
        end

        local agoStr = "just now"
        if telem.elapsed < 60 then
            agoStr = "just now"
        elseif telem.elapsed < 3600 then
            agoStr = string.format("%dm ago", math.floor(telem.elapsed / 60))
        elseif telem.elapsed < 86400 then
            agoStr = string.format("%dh ago", math.floor(telem.elapsed / 3600))
        else
            agoStr = string.format("%dd ago", math.floor(telem.elapsed / 86400))
        end

        local lines = {
            "|cFF9900TTC Bump Telemetry & Impact|r",
            string.format("|c888888Last Bump:|r |c00FFCC%s|r", agoStr),
            string.format("|c888888Sales Since Bump:|r |c59E08A%s sales|r (|cFFD700%sg|r)",
                ZO_LocalizeDecimalNumber(telem.salesSince), ZO_LocalizeDecimalNumber(telem.goldSince)),
            string.format("|c888888Sales Velocity:|r |c00FFCC%.1f sales/hr|r |c888888(vs %.1f/hr baseline)|r",
                telem.rateSince, telem.ratePre),
        }

        if telem.pctLift > 0 then
            table.insert(lines, string.format("|c888888Frequency Surge:|r |c59E08A+%.1f%% lift|r", telem.pctLift))
        elseif telem.pctLift < 0 then
            table.insert(lines, string.format("|c888888Frequency Change:|r |c888888%.1f%%|r", telem.pctLift))
        else
            table.insert(lines, "|c888888Frequency Change:|r |c888888Baseline steady|r")
        end

        if #telem.guilds > 0 then
            table.insert(lines, "")
            table.insert(lines, "|cE6C387Sales by Bumped Guild:|r")
            for _, g in ipairs(telem.guilds) do
                local liftStr = g.lift > 0 and string.format(" | |c59E08A+%.0f%%|r", g.lift) or ""
                table.insert(lines, string.format("- |cFFFFFF%s:|r |c00FFCC%d sales|r (|cFFD700%sg|r)%s",
                    g.name, g.salesSince, ZO_LocalizeDecimalNumber(g.goldSince), liftStr))
            end
        end

        table.insert(lines, "")
        table.insert(lines, "|c888888Tip: Bump every few hours at a Banker to keep listings at the top of TTC!|r")
        SetTooltipText(InformationTooltip, table.concat(lines, "\n"))
    end

    if bumpLbl then
        bumpLbl:SetMouseEnabled(true)
        bumpLbl:SetHandler("OnMouseEnter", ShowBumpTooltip)
        bumpLbl:SetHandler("OnMouseExit", function() ClearTooltip(InformationTooltip) end)
    end
    if bumpVal then
        bumpVal:SetMouseEnabled(true)
        bumpVal:SetHandler("OnMouseEnter", ShowBumpTooltip)
        bumpVal:SetHandler("OnMouseExit", function() ClearTooltip(InformationTooltip) end)
    end

    -- 10b. Kiosk Sweep Meter Row (7th telemetry row)
    local _sweepLbl, _sweepVal = CreateMeterRow("Sweep", "Kiosk Sweep:", 138)
    self.hudElements.sweepVal = _sweepVal

    local function ShowKioskSweepTooltip(ctrl)
        InitializeTooltip(InformationTooltip, ctrl, TOP, 0, -4)
        local kt = FR.GetKioskReconTelemetry and FR:GetKioskReconTelemetry() or nil
        if not kt then
            SetTooltipText(InformationTooltip, "|cFF9900Tamriel Kiosk Recon Engine|r\n|c888888Initializing Kiosk Recon...|r")
            return
        end

        local totalDir = FR.KIOSK_DIRECTORY_COUNT or 288
        local pct = math.min(100, (kt.weekCount / totalDir) * 100)
        local lines = {
            "|cFF9900Tamriel Autonomous Kiosk Recon|r",
        }

        if kt.active then
            if kt.phase == "guild_finder" then
                table.insert(lines, string.format("|c888888Status:|r |cFFD700~ ACTIVE - Phase 1/2 (Guild Finder)|r"))
                table.insert(lines, string.format("|c888888Current Pass:|r |cFFFFFF%d / %d|r |c00FFCC(%s)|r",
                    kt.passIndex, kt.totalPasses, kt.currentPassLabel ~= "" and kt.currentPassLabel or "Searching"))
            else
                local probePct = kt.totalProbes > 0 and math.floor((kt.probeIndex / kt.totalProbes) * 100) or 0
                table.insert(lines, string.format("|c888888Status:|r |c00FFCC~ ACTIVE - Phase 2/2 (Guild ID Probe)|r"))
                table.insert(lines, string.format("|c888888Probe Progress:|r |cFFFFFF%d / %d (%d%%)|r  |c888888%s|r",
                    kt.probeIndex, kt.totalProbes, probePct, FormatETA(kt.etaSeconds)))
                if kt.currentGuildName and kt.currentGuildName ~= "" then
                    table.insert(lines, string.format("|c888888Probing:|r |cE6C387%s|r", kt.currentGuildName))
                end
            end
            table.insert(lines, string.format("|c888888Session Harvest:|r |c59E08A%d kiosks|r (|c00FFCC%d new/updated|r)",
                kt.kiosksHarvested, kt.newOrUpdated))
        else
            if kt.lastCompletedTs and kt.lastCompletedTs > 0 then
                local ago = ZO_FormatDurationAgo(math.max(0, GetTimeStamp() - kt.lastCompletedTs))
                table.insert(lines, string.format("|c888888Status:|r |c59E08A* Complete|r |c888888(Swept %s ago - %d harvested)|r",
                    ago, kt.lastHarvested or 0))
            else
                table.insert(lines, "|c888888Status:|r |c59E08A* Standby / Passive Recon Active|r")
            end
        end

        table.insert(lines, "")
        table.insert(lines, string.format("|cE6C387This Week's Tamriel Coverage:|r |c00FFCC%d / %d|r (|cFFD700%.1f%%|r)", kt.weekCount, totalDir, pct))
        table.insert(lines, string.format("  - Guild Finder Sweep: |cFFFFFF%d|r", kt.bySource.guildFinder))
        table.insert(lines, string.format("  - Unlisted Guild ID Probe: |cFFFFFF%d|r", kt.bySource.guildProbe))
        table.insert(lines, string.format("  - Owned Guild Stalls: |c59E08A%d|r", kt.bySource.owned))
        table.insert(lines, string.format("  - In-Person / Reticle Recon: |c00FFCC%d|r", kt.bySource.scouted))
        if kt.bySource.vacant > 0 then
            table.insert(lines, string.format("  - Confirmed Vacant / Open: |cFFD700%d|r", kt.bySource.vacant))
        end
        table.insert(lines, string.format("|c888888Trading Guilds Indexed:|r |cFFFFFF%d|r |c888888(%d probed this week)|r",
            kt.totalKnownGuilds, kt.probedThisWeek))

        -- Owned guild traders breakdown
        local numGuilds = GetNumGuilds()
        local ownedLines = {}
        for i = 1, numGuilds do
            local gId = GetGuildId(i)
            local gName = GetGuildName(gId) or ("Guild " .. tostring(i))
            local hired = GetGuildOwnedKioskInfo and GetGuildOwnedKioskInfo(gId)
            if hired and hired ~= "" then
                local res = FR.ResolveCanonicalKiosk and FR:ResolveCanonicalKiosk(hired)
                local locStr = (res and res.matchedDirectory) and string.format("%s (%s)", res.trader, res.city) or hired
                table.insert(ownedLines, string.format("  - |c00FFCC%s:|r |cFFFFFF%s|r", gName, locStr))
            end
        end
        if #ownedLines > 0 then
            table.insert(lines, "")
            table.insert(lines, "|cE6C387Owned Guild Traders:|r")
            for _, ol in ipairs(ownedLines) do
                table.insert(lines, ol)
            end
        end

        table.insert(lines, "")
        table.insert(lines, "|c00FFCCLeft-Click:|r Start / Stop Tamriel Kiosk Sweep\n|cFFD700Right-Click:|r Open Kiosk Recon Vault")
        SetTooltipText(InformationTooltip, table.concat(lines, "\n"))
    end

    local function OnSweepRowMouseUp(ctrl, button, upInside)
        if not upInside then return end
        if button == MOUSE_BUTTON_INDEX_LEFT then
            if FR.StartKioskSweep then
                FR:StartKioskSweep()
                FR:UpdateHUD()
            end
        elseif button == MOUSE_BUTTON_INDEX_RIGHT then
            if FR.ToggleConsole then
                FR:ToggleConsole(true)
                if FR.SelectConsoleTab then FR:SelectConsoleTab(4) end
                FR.bidsSubView = "recon"
                if FR.UpdateBidsUI then FR:UpdateBidsUI() end
            end
        end
    end

    for _, ctrl in ipairs({ _kiosksLbl, _kiosksVal, _sweepLbl, _sweepVal }) do
        if ctrl then
            ctrl:SetMouseEnabled(true)
            ctrl:SetHandler("OnMouseEnter", ShowKioskSweepTooltip)
            ctrl:SetHandler("OnMouseExit", function() ClearTooltip(InformationTooltip) end)
            ctrl:SetHandler("OnMouseUp", OnSweepRowMouseUp)
        end
    end

    -- 10c. Kiosk Coverage / Sweep Visual Progress Bar (4px burnished-brass bar inside statusPane)
    local sweepProgTrack = wm:CreateControl("$(parent)_SweepProgTrack", statusPane, CT_BACKDROP)
    sweepProgTrack:SetAnchor(TOPLEFT, statusPane, TOPLEFT, 12, 162)
    sweepProgTrack:SetAnchor(TOPRIGHT, statusPane, TOPRIGHT, -12, 162)
    sweepProgTrack:SetHeight(4)
    sweepProgTrack:SetCenterColor(0.08, 0.08, 0.12, 0.90)
    sweepProgTrack:SetEdgeColor(0.45, 0.32, 0.10, 0.65)
    sweepProgTrack:SetEdgeTexture("", 1, 1, 0)

    local sweepProgFill = wm:CreateControl("$(parent)_SweepProgFill", sweepProgTrack, CT_TEXTURE)
    sweepProgFill:SetAnchor(TOPLEFT, sweepProgTrack, TOPLEFT, 1, 1)
    sweepProgFill:SetDimensions(0, 2)
    sweepProgFill:SetColor(0.0, 0.95, 0.78, 0.95)

    self.hudElements.sweepProgTrack = sweepProgTrack
    self.hudElements.sweepProgFill  = sweepProgFill

    -- 11. Bottom Divider Line
    local divider2 = wm:CreateControl("$(parent)_Div2", statusPane, CT_TEXTURE)
    divider2:SetAnchor(TOPLEFT, statusPane, TOPLEFT, 8, 174)
    divider2:SetAnchor(TOPRIGHT, statusPane, TOPRIGHT, -8, 174)
    divider2:SetHeight(1)
    divider2:SetColor(0.3, 0.3, 0.35, 0.4)

    -- 12. Footer Heartbeat & Status Indicator (1-line guarded)
    local footer = wm:CreateControl("$(parent)_Footer", statusPane, CT_LABEL)
    footer:SetAnchor(TOPLEFT, statusPane, TOPLEFT, 12, 182)
    footer:SetAnchor(TOPRIGHT, statusPane, TOPRIGHT, -12, 182)
    footer:SetMaxLineCount(1)
    footer:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    footer:SetFont("ZoFontGameSmall")
    footer:SetText("|c00FF00*|r Courier Ready | LibHistoire: Auto | /fissal")
    self.hudElements.footer = footer

    -- 12b. Single Unified Reference + Scene Fragment strictly on HUD_SCENE & HUD_UI_SCENE
    self.hud = hud
    self.speedrunHud = hud
    local savedMode = self.savedVars and self.savedVars.settings and self.savedVars.settings.wayfinderMode
    if savedMode == "status" or savedMode == "speedrun" or savedMode == "bidtrail" or savedMode == "zonenav" then
        self.wayfinderMode = savedMode
    else
        self.wayfinderMode = self.wayfinderMode or "status"
    end
    self._speedrunHudEnabled = (self.wayfinderMode ~= "status")
    self._bidNavigatorActive = (self.wayfinderMode == "bidtrail")
    if self.BuildUnifiedWayfinderPane then
        self:BuildUnifiedWayfinderPane(hud)
    end

    self.hudFragment = ZO_HUDFadeSceneFragment:New(hud)
    if self.hudFragment.SetConditional then
        self.hudFragment:SetConditional(function()
            return self:ShouldShowUnifiedHud()
        end)
    end
    self.speedrunHudFragment = self.hudFragment

    -- Default HUD visibility: auto-show for Redfur officers, stay hidden for regular members unless manually toggled
    if not self.savedVars.settings.showHudConfigured then
        local isStaff = (self.IsPlayerRedfurOfficer and self:IsPlayerRedfurOfficer()) or false
        self.savedVars.settings.showHud = isStaff
    end

    self:ApplyHudCollapsedState()
    self:RefreshUnifiedHudFragment()

    -- Combat Auto-Hide: hide Unified HUD + all 7 3D Wayfinder markers during combat, restore on combat exit
    if not self._unifiedCombatHookRegistered and EVENT_PLAYER_COMBAT_STATE then
        self._unifiedCombatHookRegistered = true
        EVENT_MANAGER:RegisterForEvent("FissalRelay_UnifiedHudCombat", EVENT_PLAYER_COMBAT_STATE, function(_, inCombat)
            self._inCombatHudHidden = (inCombat == true)
            if inCombat then
                if self.HideWayfinder3DNav then self:HideWayfinder3DNav() end
                if self.StopSpeedrunGPSLoop then self:StopSpeedrunGPSLoop() end
                self:RefreshUnifiedHudFragment()
            else
                self:RefreshUnifiedHudFragment()
                local mode = self.wayfinderMode or "status"
                if self.hud and not self.hud:IsHidden() then
                    if mode == "status" then
                        self:UpdateHUD()
                    else
                        if self.UpdateWayfinderHUD then self:UpdateWayfinderHUD(true) end
                        if self.StartSpeedrunGPSLoop then self:StartSpeedrunGPSLoop() end
                    end
                end
            end
        end)
    end

    hud:SetHandler("OnEffectivelyShown", function()
        local mode = self.wayfinderMode or "status"
        if mode == "status" then
            self:UpdateHUD()
            if self.StopSpeedrunGPSLoop then self:StopSpeedrunGPSLoop() end
        else
            if self.UpdateWayfinderHUD then self:UpdateWayfinderHUD() end
            if not self._inCombatHudHidden and self.StartSpeedrunGPSLoop then
                self:StartSpeedrunGPSLoop()
            end
        end
    end)
    hud:SetHandler("OnEffectivelyHidden", function()
        if self.StopSpeedrunGPSLoop then self:StopSpeedrunGPSLoop() end
        if self.HideWayfinder3DNav then self:HideWayfinder3DNav() end
    end)

    -- 13. Event-Driven Refresh (1.0s when dirty/sweeping/syncing, 15.0s when idle)
    local lastTick = 0
    hud:SetHandler("OnUpdate", function(_, currentTime)
        local isActiveWork = FR._hudDirty
            or (FR.kioskSweepState and FR.kioskSweepState.active)
            or FR._hudHasPendingSync
        local interval = isActiveWork and 1.0 or 15.0
        if currentTime - lastTick >= interval then
            lastTick = currentTime
            FR._hudDirty = false
            local mode = FR.wayfinderMode or "status"
            if mode == "status" or (FR.savedVars and FR.savedVars.settings and FR.savedVars.settings.hudCollapsed) then
                FR:UpdateHUD()
            elseif FR.UpdateWayfinderHUD then
                FR:UpdateWayfinderHUD(true)
            end
        end
    end)

    self:UpdateHUD()
end

function FR:ApplyHudCollapsedState()
    if not self.hud or not self.hudElements then return end
    local collapsed = (self.savedVars and self.savedVars.settings and self.savedVars.settings.hudCollapsed) == true
    local mode = self.wayfinderMode or "status"
    local isStatus = (mode == "status")

    for _, ctrl in ipairs(self.hudExpandedControls or {}) do
        ctrl:SetHidden(collapsed)
    end
    if self.hud.statusPane then
        self.hud.statusPane:SetHidden(collapsed or (not isStatus))
    end
    if self.hud.wayfinderPane then
        self.hud.wayfinderPane:SetHidden(collapsed or isStatus)
    end
    if self.hudElements.pillLbl then
        self.hudElements.pillLbl:SetHidden(not collapsed)
    end
    if self.hudElements.collapseBtn then
        self.hudElements.collapseBtn:SetText(collapsed and "v" or "^")
    end
    self.hud:SetDimensions(UNIFIED_HUD_WIDTH, collapsed and UNIFIED_HUD_COLLAPSED_H or UNIFIED_HUD_EXPANDED_H)
    self:UpdateUnifiedModeTabStyles()
end

function FR:ToggleHUDCollapsed(collapsed)
    if not self.savedVars or not self.savedVars.settings then return end
    if collapsed == nil then
        collapsed = not self.savedVars.settings.hudCollapsed
    end
    self.savedVars.settings.hudCollapsed = collapsed
    self:ApplyHudCollapsedState()
    if (self.wayfinderMode or "status") == "status" or collapsed then
        self:UpdateHUD()
    elseif self.UpdateWayfinderHUD then
        self:UpdateWayfinderHUD(true)
    end
end

function FR:UpdateHUD()
    if not self.hud or not self.hudElements or self.hud:IsHidden() then return end

    -- 1. Sales Count and Accumulated Value (O(1) lookup)
    local saleCount = self:GetCount("sales")
    local totalGold = self.savedVars and self.savedVars.totalSalesGold or 0
    local goldStr = ""
    if totalGold >= 1000000 then
        goldStr = string.format(" (|cFFD700%.1fM|r)", totalGold / 1000000)
    elseif totalGold >= 1000 then
        goldStr = string.format(" (|cFFD700%.1fk|r)", totalGold / 1000)
    elseif totalGold > 0 then
        goldStr = string.format(" (|cFFD700%d|r)", totalGold)
    end
    self.hudElements.salesVal:SetText(string.format("|c00FFCC%s|r%s", ZO_LocalizeDecimalNumber(saleCount), goldStr))

    -- 2. LibHistoire Sync Status: x-of-x Channels & Queue ETA
    local linked, totalCats, requesting, pendingEvents, speed, timeLeft = GetLibHistoireSyncStatus()
    self._hudHasPendingSync = (pendingEvents > 0) or (requesting > 0)

    if pendingEvents > 0 then
        local etaStr = FormatETA(timeLeft)
        local speedStr = (speed and speed > 0) and string.format(" (%d/s)", speed) or ""
        self.hudElements.syncVal:SetText(string.format("|cFFCC00%s queued %s%s|r",
            ZO_LocalizeDecimalNumber(pendingEvents), etaStr, speedStr))
    elseif linked > 0 and linked == totalCats then
        self.hudElements.syncVal:SetText(string.format("|c00FF00All %d of %d Synced (100%%)|r", linked, totalCats))
    elseif requesting > 0 or (totalCats > 0 and linked < totalCats) then
        local autoEta = self.GetNextAutoRequestEtaSeconds and self:GetNextAutoRequestEtaSeconds() or nil
        if autoEta and autoEta > 2 then
            self.hudElements.syncVal:SetText(string.format("|cFF9900%d/%d Linked|r |c888888(Next %s)|r", linked, totalCats, FormatETA(autoEta)))
        else
            self.hudElements.syncVal:SetText(string.format("|cFF9900%d/%d Linked|r |c00FFCC(Queued)|r", linked, totalCats))
        end
    else
        self.hudElements.syncVal:SetText("|c888888Connecting to History...|r")
    end

    -- 3. Kiosks & Bids Ledger + Tamriel Sweep Telemetry
    local totalDir = self.KIOSK_DIRECTORY_COUNT or 288
    local kt = self.GetKioskReconTelemetry and self:GetKioskReconTelemetry() or nil
    local weekKiosks = kt and kt.weekCount or NonContiguousCount(self.savedVars.kiosks or {})
    local ownedCount = 0
    local numGuilds = GetNumGuilds()
    for i = 1, numGuilds do
        local gId = GetGuildId(i)
        local ownedKiosk = GetGuildOwnedKioskInfo and GetGuildOwnedKioskInfo(gId)
        if ownedKiosk and ownedKiosk ~= "" then
            ownedCount = ownedCount + 1
        end
    end
    if self._hudCachedBidsCount == nil then
        self._hudCachedBidsCount = NonContiguousCount(self.savedVars.staff and self.savedVars.staff.bids or {})
    end
    local bidCount = self._hudCachedBidsCount
    self.hudElements.kiosksVal:SetText(string.format("|c00FF00%d|r owned | |c00FFCC%d/%d|r wk | |cFFD700%d|r bids",
        ownedCount, weekKiosks, totalDir, bidCount))

    -- Update Collapsed Micro-Pill Summary if present (reflects active HUD mode cleanly)
    if self.hudElements.pillLbl then
        local mode = self.wayfinderMode or "status"
        if mode == "bidtrail" then
            local bStats = self.bidTrailStats or { placed = 0, total = 0 }
            self.hudElements.pillLbl:SetText(string.format("|cFFD700Bid Trail|r | |c59E08A%d/%d|r Placed",
                bStats.placed or 0, bStats.total or 0))
        elseif mode == "speedrun" then
            local srStats = self.speedrunStats or {}
            self.hudElements.pillLbl:SetText(string.format("|c59E08ARecon|r | |c00FFCC%d/%d|r | |cFFD700%d|r Stops",
                srStats.verifiedWeekCount or weekKiosks, totalDir, srStats.hubCount or 0))
        elseif mode == "zonenav" then
            local tgtName = (self.zoneNavTarget and (self.zoneNavTarget.trader or self.zoneNavTarget.city)) or "Pick Trader"
            self.hudElements.pillLbl:SetText(string.format("|c00FFCCZone Nav|r | |cFFFFFF%s|r", tgtName))
        else
            local linkPill
            if kt and kt.active then
                linkPill = "|cFFD700~ Sweeping|r"
            elseif pendingEvents > 0 or requesting > 0 then
                linkPill = string.format("|cFFCC00~ %d/%d|r", linked, totalCats)
            elseif linked > 0 and linked == totalCats then
                linkPill = "|c00FF00* Linked|r"
            else
                linkPill = string.format("|c00FFCC* %d/%d|r", linked, totalCats)
            end
            self.hudElements.pillLbl:SetText(string.format("|cFF9900Fissal|r | %s | |c00FFCC%d/%d|r",
                linkPill, weekKiosks, totalDir))
        end
    end

    -- 3b. Last Bump Time & Impact Telemetry
    if self.hudElements.bumpVal then
        local telem = self.GetBumpTelemetryDetails and self:GetBumpTelemetryDetails()
        if telem then
            local agoStr = "just now"
            if telem.elapsed < 60 then
                agoStr = "just now"
            elseif telem.elapsed < 3600 then
                agoStr = string.format("%dm ago", math.floor(telem.elapsed / 60))
            elseif telem.elapsed < 86400 then
                agoStr = string.format("%dh ago", math.floor(telem.elapsed / 3600))
            else
                agoStr = string.format("%dd ago", math.floor(telem.elapsed / 86400))
            end

            if telem.salesSince > 0 then
                local liftStr = telem.pctLift > 0 and string.format(" | |c59E08A+%.0f%%|r", telem.pctLift) or ""
                self.hudElements.bumpVal:SetText(string.format("|c00FFCC%s|r |c59E08A(+%d sales%s)|r",
                    agoStr, telem.salesSince, liftStr))
            else
                self.hudElements.bumpVal:SetText(string.format("|c00FFCC%s|r |c888888(0 sales)|r", agoStr))
            end
        else
            self.hudElements.bumpVal:SetText("|c888888Never|r")
        end
    end

    -- 3c. Kiosk Sweep Live Status Row
    local function SafeSweepInt(raw, fallback)
        local n = tonumber(raw)
        if not n or n ~= n or n == math.huge or n == -math.huge or n < 0 then
            return fallback or 0
        end
        return math.floor(n)
    end
    local safeTotalDir = SafeSweepInt(totalDir, 0)
    local safeWeekKiosks = SafeSweepInt(weekKiosks, 0)
    if self.hudElements.sweepVal then
        if kt and kt.active then
            local pulse = (GetTimeStamp() % 2 == 0) and "|cFFD700~|r" or "|c00FFCC~|r"
            if kt.phase == "guild_finder" then
                local passLbl = (kt.currentPassLabel and kt.currentPassLabel ~= "") and kt.currentPassLabel or "Searching"
                local passIdx = SafeSweepInt(kt.passIndex, 1)
                local totalPasses = SafeSweepInt(kt.totalPasses, 0)
                local harvested = SafeSweepInt(kt.kiosksHarvested, 0)
                self.hudElements.sweepVal:SetText(string.format("%s |cFFD700Pass %d/%d|r |c888888(%s)|r | |c00FFCC%d|r",
                    pulse, passIdx, totalPasses, passLbl, harvested))
            else
                local probeIdx = SafeSweepInt(kt.probeIndex, 0)
                local totalProbes = SafeSweepInt(kt.totalProbes, 0)
                local pct = totalProbes > 0 and math.min(100, math.floor((probeIdx / totalProbes) * 100)) or 0
                local etaNum = tonumber(kt.etaSeconds)
                local etaStr = (etaNum and etaNum == etaNum and etaNum < math.huge and etaNum > 0) and (" " .. FormatETA(etaNum)) or ""
                self.hudElements.sweepVal:SetText(string.format("%s |c00FFCCProbe %d/%d|r (|cFFD700%d%%|r)%s",
                    pulse, probeIdx, totalProbes, pct, etaStr))
            end
        elseif kt then
            local ktWeekCount = SafeSweepInt(kt.weekCount, 0)
            if kt.lastCompletedTs and kt.lastCompletedTs > 0 then
                local elapsed = math.max(0, GetTimeStamp() - kt.lastCompletedTs)
                local agoStr = elapsed < 60 and "just now" or (elapsed < 3600 and string.format("%dm ago", math.floor(elapsed / 60)) or string.format("%dh ago", math.floor(elapsed / 3600)))
                self.hudElements.sweepVal:SetText(string.format("|c59E08AOK %d/%d wk|r | |c00FFCCSwept %s|r",
                    ktWeekCount, safeTotalDir, agoStr))
            elseif ktWeekCount > 0 then
                self.hudElements.sweepVal:SetText(string.format("|c59E08A* %d/%d wk|r | |cFF9900[Click to Sweep]|r",
                    ktWeekCount, safeTotalDir))
            else
                self.hudElements.sweepVal:SetText(string.format("|cFFCC00o 0/%d wk|r | |cFF9900[Click to Sweep]|r", safeTotalDir))
            end
        else
            self.hudElements.sweepVal:SetText("|c888888Standby|r")
        end
    end

    -- 3d. Update Sweep / Coverage Progress Bar Fill
    if self.hudElements.sweepProgTrack and self.hudElements.sweepProgFill then
        local trackW = math.max(0, (self.hudElements.sweepProgTrack:GetWidth() or 356) - 2)
        local frac = (safeTotalDir > 0) and math.min(1, math.max(0, safeWeekKiosks / safeTotalDir)) or 0
        if kt and kt.active then
            local totalPasses = tonumber(kt.totalPasses) or 0
            local passIndex = tonumber(kt.passIndex) or 1
            local totalProbes = tonumber(kt.totalProbes) or 0
            local probeIndex = tonumber(kt.probeIndex) or 0
            if kt.phase == "guild_finder" and totalPasses > 0 and totalPasses < math.huge and passIndex == passIndex then
                frac = math.min(1, math.max(0.03, passIndex / totalPasses * 0.35))
            elseif totalProbes > 0 and totalProbes < math.huge and probeIndex == probeIndex then
                frac = math.min(1, math.max(0.35, 0.35 + (probeIndex / totalProbes * 0.65)))
            end
            self.hudElements.sweepProgFill:SetColor(1.0, 0.78, 0.20, 0.98)
        else
            self.hudElements.sweepProgFill:SetColor(0.0, 0.92, 0.75, 0.90)
        end
        self.hudElements.sweepProgFill:SetDimensions(math.floor(trackW * frac), 2)
    end

    -- 4. Rosters & Bank Dues
    if self._hudCachedRostersCount == nil then
        self._hudCachedRostersCount = NonContiguousCount(self.savedVars.staff and self.savedVars.staff.rosterSnapshots or {})
    end
    local rosters = self._hudCachedRostersCount
    local deposits = self:GetCount("deposits")
    local rosterEvents = self.GetRosterEventsCount and self:GetRosterEventsCount() or 0
    if rosterEvents > 0 then
        self.hudElements.rosterVal:SetText(string.format("|c00FFFF%d|r g | |cFFAA00%s|r dep | |c59E08A%s|r log",
            rosters, ZO_LocalizeDecimalNumber(deposits), ZO_LocalizeDecimalNumber(rosterEvents)))
    else
        self.hudElements.rosterVal:SetText(string.format("|c00FFFF%d|r guilds | |cFFAA00%s|r deps",
            rosters, ZO_LocalizeDecimalNumber(deposits)))
    end

    -- 5. Upload Readiness & Telemetry Buffer Status
    if self.hudElements.readyVal then
        local totalStaged = saleCount + deposits
        if totalStaged > 0 then
            local supportsPriority = self.SupportsPrioritySave and self:SupportsPrioritySave() or false
            local badge
            if supportsPriority then
                badge = self._svDirty and "|cFFD700* Staged|r" or "|c59E08A* Synced|r"
            else
                badge = self._svDirty and "|cFFD700* RAM|r" or "|c59E08A* Ready|r"
            end
            self.hudElements.readyVal:SetText(string.format("%s |c00FFCC%s|r |c888888sales|r | |cFFAA00%s|r |c888888deps|r",
                badge, ZO_LocalizeDecimalNumber(saleCount), ZO_LocalizeDecimalNumber(deposits)))
        else
            self.hudElements.readyVal:SetText("|c888888o Idle (0 staged)|r")
        end
    end

    -- 6. Heartbeat & Listener Health
    local isListening = self.isReady and (NonContiguousCount(self.processors or {}) > 0)
    if kt and kt.active then
        local etaNum = tonumber(kt.etaSeconds)
        local etaStr = (etaNum and etaNum == etaNum and etaNum < math.huge and etaNum > 0) and (" | " .. FormatETA(etaNum)) or ""
        self.hudElements.footer:SetText(string.format("|cFFD700~|r Sweeping Kiosks (%d/%d wk)%s | Click Sweep to Stop",
            SafeSweepInt(kt.weekCount, 0), safeTotalDir, etaStr))
    elseif pendingEvents > 0 then
        local etaStr = FormatETA(timeLeft)
        self.hudElements.footer:SetText(string.format("|cFFCC00*|r Catching Up %s | /fissal", etaStr))
    else
        local statusDot = isListening and "|c00FF00*|r" or "|cFF9900*|r"
        local statusText = isListening and "Courier Ready" or "Waiting on History"
        self.hudElements.footer:SetText(string.format("%s %s | LibHistoire: Auto | /fissal", statusDot, statusText))
    end
end

function FR:ToggleHUD(show)
    if not self.savedVars or not self.savedVars.settings then return end
    if show == nil then
        show = not self.savedVars.settings.showHud
    end
    self.savedVars.settings.showHud = show
    self.savedVars.settings.showHudConfigured = true

    if not self.hud then
        self:CreateHUD()
    end

    if self.hud then
        if show then
            self._speedrunHudEnabled = ((self.wayfinderMode or "status") ~= "status")
            self:ApplyHudCollapsedState()
            self:RefreshUnifiedHudFragment()
            if not self.hud:IsHidden() then
                if (self.wayfinderMode or "status") == "status" then
                    self:UpdateHUD()
                elseif self.UpdateWayfinderHUD then
                    self:UpdateWayfinderHUD()
                end
            end
            if self.consoleWindow and not self.consoleWindow:IsHidden() then
                self.PrintChat("Unified Fissal HUD |c00FF00enabled|r (will appear automatically when Command Console closes).")
            else
                self.PrintChat("Unified Fissal HUD |c00FF00shown|r. Drag anywhere to reposition.")
            end
            if self.UpdateMiniHudButtonState then self:UpdateMiniHudButtonState() end
        else
            self._speedrunHudEnabled = false
            if self.StopSpeedrunGPSLoop then self:StopSpeedrunGPSLoop() end
            if self.HideWayfinder3DNav then self:HideWayfinder3DNav() end
            self:RefreshUnifiedHudFragment()
            self.PrintChat("Unified Fissal HUD |cFF5555hidden|r. (Type /fissal ui to restore)")
            if self.UpdateMiniHudButtonState then self:UpdateMiniHudButtonState() end
        end
    end
end

function FR:ResetHUDPosition()
    if not self.savedVars or not self.savedVars.settings then return end
    if not self.hud then
        self:CreateHUD()
    end

    if self.hud then
        self.hud:ClearAnchors()
        self.hud:SetAnchor(TOPRIGHT, GuiRoot, TOPRIGHT, -45, 85)
        self.savedVars.settings.hudPos = {
            x = self.hud:GetLeft(),
            y = self.hud:GetTop(),
        }
        if self.ResetHistoryDockPosition then self:ResetHistoryDockPosition(true) end
        self.PrintChat("Unified HUD position reset to top right.")
        self:UpdateHUD()
    end
end

--[[ =========================================================================
     GUILD HISTORY FAST-SYNC GUIDED SPRINT DOCK (~2s Native Human Cooldown)
========================================================================= ]]--

local HISTORY_DOCK_WIDTH = 348
local HISTORY_DOCK_MAX_ROWS = 15

function FR:GetOrderedHistorySyncChannels()
    local details = self.GetLibHistoireChannelDetails and self:GetLibHistoireChannelDetails() or {}
    local rows = {}
    for _, d in ipairs(details) do
        local gOrder = d.isRedfur and 1 or 2
        if d.trader and d.trader.canTrack then
            table.insert(rows, {
                guildId = d.guildId,
                guildIndex = d.guildIndex,
                guildName = d.guildName,
                shortTag = d.shortTag,
                isRedfur = d.isRedfur,
                category = GUILD_HISTORY_EVENT_CATEGORY_TRADER,
                catLabel = "Sales",
                linked = d.trader.linked == true,
                pending = d.trader.pending == true,
                inFlight = d.trader.inFlight == true,
                processing = d.trader.processing == true,
                newestTime = d.trader.newestTime or 0,
                sortWeight = (gOrder * 100) + 10 + (d.guildIndex or 9),
            })
        end
        if d.bank and d.bank.canTrack then
            table.insert(rows, {
                guildId = d.guildId,
                guildIndex = d.guildIndex,
                guildName = d.guildName,
                shortTag = d.shortTag,
                isRedfur = d.isRedfur,
                category = GUILD_HISTORY_EVENT_CATEGORY_BANKED_CURRENCY,
                catLabel = "Bank Gold",
                linked = d.bank.linked == true,
                pending = d.bank.pending == true,
                inFlight = d.bank.inFlight == true,
                processing = d.bank.processing == true,
                newestTime = d.bank.newestTime or 0,
                sortWeight = (gOrder * 100) + 20 + (d.guildIndex or 9),
            })
        end
        if d.roster and d.roster.canTrack then
            table.insert(rows, {
                guildId = d.guildId,
                guildIndex = d.guildIndex,
                guildName = d.guildName,
                shortTag = d.shortTag,
                isRedfur = d.isRedfur,
                category = GUILD_HISTORY_EVENT_CATEGORY_ROSTER,
                catLabel = "Roster",
                linked = d.roster.linked == true,
                pending = d.roster.pending == true,
                inFlight = d.roster.inFlight == true,
                processing = d.roster.processing == true,
                newestTime = d.roster.newestTime or 0,
                sortWeight = (gOrder * 100) + 30 + (d.guildIndex or 9),
            })
        end
    end
    table.sort(rows, function(a, b)
        if a.sortWeight ~= b.sortWeight then return a.sortWeight < b.sortWeight end
        return (a.guildIndex or 0) < (b.guildIndex or 0)
    end)
    return rows
end

function FR:JumpToHistoryChannel(guildIndex, category)
    if not guildIndex or not category then return false end
    local hist = GUILD_HISTORY_KEYBOARD
    if not hist or hist.initialized == false then return false end

    -- Always navigate with autoRequest suppressed so addon lua never fires a tainted 240s cooldown request;
    -- the player then presses [E] ("Show More") or clicks the tab in ESO's left tree at ~2s native speed!
    local okGuild = true
    if hist.SwapToGuildIndexWithoutAutoRequest then
        okGuild = pcall(function() hist:SwapToGuildIndexWithoutAutoRequest(guildIndex) end)
    elseif GUILD_SELECTOR and GUILD_SELECTOR.SelectGuildByIndex then
        local prevAuto = hist.autoRequestEnabled
        hist.autoRequestEnabled = false
        okGuild = pcall(function() GUILD_SELECTOR:SelectGuildByIndex(guildIndex) end)
        hist.autoRequestEnabled = prevAuto
    end

    local okCat = true
    if hist.SelectNodeForEventCategory and hist.categoryTree then
        okCat = pcall(function() hist:SelectNodeForEventCategory(category, 1, true) end)
    end

    -- Ensure we land on Page 1 (never stranded on Page 9 looking at 3-day-old cached rows)
    if hist.currentPage and hist.currentPage > 1 and hist.SetCurrentPage then
        local prevAuto = hist.autoRequestEnabled
        hist.autoRequestEnabled = false
        pcall(function() hist:SetCurrentPage(1, false) end)
        hist.autoRequestEnabled = prevAuto
    end

    if self.PlayFissalSound then
        self:PlayFissalSound(SOUNDS and SOUNDS.CLICK)
    end
    zo_callLater(function()
        if FR.UpdateHistorySyncDock then FR:UpdateHistorySyncDock() end
    end, 80)
    return okGuild and okCat
end

function FR:JumpToNextUnlinkedHistoryChannel()
    local rows = self:GetOrderedHistorySyncChannels()
    local curGuildId = GUILD_HISTORY_KEYBOARD and GUILD_HISTORY_KEYBOARD.guildId
    local curCategory = GUILD_HISTORY_KEYBOARD and GUILD_HISTORY_KEYBOARD.selectedEventCategory

    local firstUnlinked = nil
    local nextDifferentUnlinked = nil
    for _, row in ipairs(rows) do
        if not row.linked then
            if not firstUnlinked then firstUnlinked = row end
            if not nextDifferentUnlinked and (row.guildId ~= curGuildId or row.category ~= curCategory) then
                nextDifferentUnlinked = row
            end
        end
    end

    local target = nextDifferentUnlinked or firstUnlinked
    if not target then
        self.PrintChat("|c59E08AAll tracked guild history channels are 100%% linked!|r")
        self:UpdateHistorySyncDock()
        return false
    end

    return self:JumpToHistoryChannel(target.guildIndex, target.category)
end

function FR:ResetHistoryDockPosition(silent)
    if self.savedVars and self.savedVars.settings then
        self.savedVars.settings.historyDockPos = { x = 0, y = 0 }
    end
    if self.historySyncDock then
        self.historySyncDock:ClearAnchors()
        self.historySyncDock:SetAnchor(TOPLEFT, GuiRoot, TOPLEFT, 24, 108)
    end
    if not silent and self.PrintChat then
        self.PrintChat("Fast-Sync Sprint dock position reset to upper-left.")
    end
end

function FR:StartHistorySyncDockTicker()
    local scene = SCENE_MANAGER and SCENE_MANAGER:GetScene("guildHistory") or GUILD_HISTORY_KEYBOARD_SCENE
    if not scene then return end
    local evName = self.name .. "_HistoryDockTick"
    EVENT_MANAGER:UnregisterForUpdate(evName)
    EVENT_MANAGER:RegisterForUpdate(evName, 500, function()
        if scene:IsShowing() and self.historySyncDock and not self.historySyncDock:IsHidden() then
            self:UpdateHistorySyncDock()
        else
            EVENT_MANAGER:UnregisterForUpdate(evName)
        end
    end)
end

function FR:RefreshHistorySyncDockFragment()
    if not self.historySyncDock or not self.historySyncDockFragment then return end
    local scene = SCENE_MANAGER and SCENE_MANAGER:GetScene("guildHistory") or GUILD_HISTORY_KEYBOARD_SCENE
    if not scene then return end
    local wantShow = not (self.savedVars and self.savedVars.settings and self.savedVars.settings.showHistorySyncDock == false)
    if wantShow then
        SafeAddFragment(scene, self.historySyncDockFragment)
        if scene:IsShowing() then
            self:UpdateHistorySyncDock()
            self:StartHistorySyncDockTicker()
        end
    else
        SafeRemoveFragment(scene, self.historySyncDockFragment)
        EVENT_MANAGER:UnregisterForUpdate(self.name .. "_HistoryDockTick")
        self.historySyncDock:SetHidden(true)
    end
end

function FR:OpenFastSyncSprint()
    if IsConsoleUI and IsConsoleUI() then
        self.PrintChat("Fast-Sync Sprint dock is available in Keyboard UI mode.")
        return
    end
    if self.savedVars and self.savedVars.settings then
        self.savedVars.settings.showHistorySyncDock = true
    end
    if not self.historySyncDock then
        self:CreateHistorySyncDock()
    end
    self:RefreshHistorySyncDockFragment()

    if MAIN_MENU_KEYBOARD and MAIN_MENU_KEYBOARD.ShowScene then
        pcall(function() MAIN_MENU_KEYBOARD:ShowScene("guildHistory") end)
    elseif SCENE_MANAGER and SCENE_MANAGER.Show then
        pcall(function() SCENE_MANAGER:Show("guildHistory") end)
    end

    zo_callLater(function()
        local isShowing = SCENE_MANAGER and SCENE_MANAGER.IsShowing and SCENE_MANAGER:IsShowing("guildHistory")
        if not isShowing then return end
        if FR.UpdateHistorySyncDock then FR:UpdateHistorySyncDock() end
        local rows = FR:GetOrderedHistorySyncChannels()
        for _, r in ipairs(rows) do
            if not r.linked then
                FR:JumpToHistoryChannel(r.guildIndex, r.category)
                break
            end
        end
    end, 220)
end

function FR:CreateHistorySyncDock()
    if self.historySyncDock then return end
    if IsConsoleUI and IsConsoleUI() then return end
    if not self.savedVars or not self.savedVars.settings then return end

    local scene = SCENE_MANAGER and SCENE_MANAGER:GetScene("guildHistory") or GUILD_HISTORY_KEYBOARD_SCENE
    if not scene then return end

    local wm = WINDOW_MANAGER
    local dock = wm:CreateTopLevelWindow("FissalRelay_HistorySyncDock")
    dock:SetDimensions(HISTORY_DOCK_WIDTH, 290)
    dock:SetClampedToScreen(true)
    dock:SetMouseEnabled(true)
    dock:SetMovable(true)
    if dock.SetDrawTier and DT_MEDIUM then dock:SetDrawTier(DT_MEDIUM) end
    if dock.SetDrawLayer and DL_CONTROLS then dock:SetDrawLayer(DL_CONTROLS) end
    if dock.SetDrawLevel then dock:SetDrawLevel(30) end
    dock:SetHidden(true)

    local pos = self.savedVars.settings.historyDockPos
    dock:ClearAnchors()
    if pos and pos.x and pos.y and (pos.x ~= 0 or pos.y ~= 0) then
        dock:SetAnchor(TOPLEFT, GuiRoot, TOPLEFT, pos.x, pos.y)
    else
        dock:SetAnchor(TOPLEFT, GuiRoot, TOPLEFT, 24, 108)
    end

    dock:SetHandler("OnMoveStop", function(ctrl)
        if self.savedVars and self.savedVars.settings then
            self.savedVars.settings.historyDockPos = { x = ctrl:GetLeft(), y = ctrl:GetTop() }
        end
    end)

    local bg = wm:CreateControl("$(parent)_Bg", dock, CT_BACKDROP)
    bg:SetAnchorFill()
    bg:SetCenterColor(0.04, 0.04, 0.06, 0.94)
    bg:SetEdgeColor(0.78, 0.54, 0.12, 0.94)
    bg:SetEdgeTexture("", 8, 1, 0)
    dock.bg = bg

    local munge = wm:CreateControl("$(parent)_Munge", dock, CT_TEXTURE)
    munge:SetAnchorFill()
    munge:SetTexture("EsoUI/Art/Performance/StatusMeterMunge.dds")
    munge:SetAlpha(0.55)

    local icon = wm:CreateControl("$(parent)_Icon", dock, CT_TEXTURE)
    icon:SetAnchor(TOPLEFT, dock, TOPLEFT, 10, 8)
    icon:SetDimensions(18, 18)
    icon:SetTexture("EsoUI/Art/MainMenu/menuBar_guilds_up.dds")

    local closeBtn = wm:CreateControl("$(parent)_Close", dock, CT_BUTTON)
    closeBtn:SetAnchor(TOPRIGHT, dock, TOPRIGHT, -7, 6)
    closeBtn:SetDimensions(18, 18)
    closeBtn:SetFont("ZoFontGameBold")
    closeBtn:SetNormalFontColor(0.65, 0.65, 0.65, 1)
    closeBtn:SetMouseOverFontColor(1, 0.35, 0.35, 1)
    closeBtn:SetText("X")
    closeBtn:SetHandler("OnClicked", function()
        if self.savedVars and self.savedVars.settings then
            self.savedVars.settings.showHistorySyncDock = false
        end
        self:RefreshHistorySyncDockFragment()
        self.PrintChat("Fast-Sync Sprint dock hidden. Type |c00FFCC/fr fastsync|r anytime to restore it.")
    end)

    local countBadge = wm:CreateControl("$(parent)_CountBadge", dock, CT_LABEL)
    countBadge:SetAnchor(RIGHT, closeBtn, LEFT, -6, 0)
    countBadge:SetFont("ZoFontGameBold")
    countBadge:SetMaxLineCount(1)
    countBadge:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    countBadge:SetText("|cFFCC000/0|r")
    dock.countBadge = countBadge

    local title = wm:CreateControl("$(parent)_Title", dock, CT_LABEL)
    title:SetAnchor(LEFT, icon, RIGHT, 6, 0)
    title:SetAnchor(RIGHT, countBadge, LEFT, -6, 0)
    title:SetMaxLineCount(1)
    title:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    title:SetFont("ZoFontGameBold")
    title:SetText("|cFF9900FISSAL|r |c00FFCCFAST-SYNC|r")

    local div1 = wm:CreateControl("$(parent)_Div1", dock, CT_TEXTURE)
    div1:SetAnchor(TOPLEFT, dock, TOPLEFT, 8, 30)
    div1:SetAnchor(TOPRIGHT, dock, TOPRIGHT, -8, 30)
    div1:SetHeight(1)
    div1:SetColor(0.8, 0.55, 0.12, 0.45)

    local guideLbl = wm:CreateControl("$(parent)_Guide", dock, CT_LABEL)
    guideLbl:SetAnchor(TOPLEFT, dock, TOPLEFT, 10, 35)
    guideLbl:SetAnchor(TOPRIGHT, dock, TOPRIGHT, -10, 35)
    guideLbl:SetMaxLineCount(1)
    guideLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    guideLbl:SetFont("ZoFontGameBold")
    guideLbl:SetText("|c00FFCCChecking LibHistoire channels...|r")
    dock.guideLbl = guideLbl

    local cdLbl = wm:CreateControl("$(parent)_Cooldown", dock, CT_LABEL)
    cdLbl:SetAnchor(TOPLEFT, dock, TOPLEFT, 10, 54)
    cdLbl:SetAnchor(TOPRIGHT, dock, TOPRIGHT, -10, 54)
    cdLbl:SetMaxLineCount(1)
    cdLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    cdLbl:SetFont("ZoFontGameSmall")
    cdLbl:SetColor(0.76, 0.78, 0.82, 1)
    cdLbl:SetText("Manual (~2s): Ready  |  Auto (4m): --")
    dock.cdLbl = cdLbl

    local div2 = wm:CreateControl("$(parent)_Div2", dock, CT_TEXTURE)
    div2:SetAnchor(TOPLEFT, dock, TOPLEFT, 8, 72)
    div2:SetAnchor(TOPRIGHT, dock, TOPRIGHT, -8, 72)
    div2:SetHeight(1)
    div2:SetColor(0.35, 0.35, 0.40, 0.45)

    dock.rows = {}
    for r = 1, HISTORY_DOCK_MAX_ROWS do
        local rowBtn = wm:CreateControl("$(parent)_Row" .. r, dock, CT_BUTTON)
        rowBtn:SetAnchor(TOPLEFT, dock, TOPLEFT, 10, 76 + (r - 1) * 23)
        rowBtn:SetAnchor(TOPRIGHT, dock, TOPRIGHT, -10, 76 + (r - 1) * 23)
        rowBtn:SetHeight(21)
        rowBtn:SetHidden(true)

        local rBg = wm:CreateControl("$(parent)_Bg", rowBtn, CT_BACKDROP)
        rBg:SetAnchorFill()
        rBg:SetCenterColor(0.07, 0.08, 0.11, 0.85)
        rBg:SetEdgeColor(0.28, 0.25, 0.20, 0.55)
        rBg:SetEdgeTexture("", 1, 1, 0)
        rowBtn.bg = rBg

        local leftLbl = wm:CreateControl("$(parent)_Left", rowBtn, CT_LABEL)
        leftLbl:SetAnchor(LEFT, rowBtn, LEFT, 6, 0)
        leftLbl:SetWidth(205)
        leftLbl:SetMaxLineCount(1)
        leftLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
        leftLbl:SetFont("ZoFontGameSmall")
        rowBtn.leftLbl = leftLbl

        local rightLbl = wm:CreateControl("$(parent)_Right", rowBtn, CT_LABEL)
        rightLbl:SetAnchor(RIGHT, rowBtn, RIGHT, -6, 0)
        rightLbl:SetWidth(108)
        rightLbl:SetMaxLineCount(1)
        rightLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
        rightLbl:SetHorizontalAlignment(TEXT_ALIGN_RIGHT)
        rightLbl:SetFont("ZoFontGameSmall")
        rowBtn.rightLbl = rightLbl

        rowBtn:SetHandler("OnClicked", function(ctrl)
            if ctrl._chanData then
                FR:JumpToHistoryChannel(ctrl._chanData.guildIndex, ctrl._chanData.category)
            end
        end)
        rowBtn:SetHandler("OnMouseEnter", function(ctrl)
            if ctrl._chanData then
                ctrl.bg:SetEdgeColor(0.95, 0.75, 0.20, 0.95)
                InitializeTooltip(InformationTooltip, ctrl, RIGHT, 8, 0)
                local c = ctrl._chanData
                local statusStr = c.linked and "|c59E08ALinked (Up to Date)|r"
                    or (c.inFlight and "|c00FFCCIn-Flight (Receiving...)|r"
                    or (c.pending and "|cFFD700Queued for ZOS Auto Slot|r" or "|cFF9900Unlinked|r"))
                SetTooltipText(InformationTooltip, string.format(
                    "|cFF9900%s - %s|r\nStatus: %s\n\n|c00FFCCClick:|r Jump Guild History window here cleanly.\nThen press |c59E08A[E] (Show More)|r or click the left category tab to pull at ~2s human speed!",
                    c.guildName, c.catLabel, statusStr))
            end
        end)
        rowBtn:SetHandler("OnMouseExit", function(ctrl)
            ClearTooltip(InformationTooltip)
            if FR.UpdateHistorySyncDock then FR:UpdateHistorySyncDock() end
        end)

        dock.rows[r] = rowBtn
    end

    local jumpBtn = wm:CreateControl("$(parent)_JumpBtn", dock, CT_BUTTON)
    jumpBtn:SetAnchor(BOTTOMLEFT, dock, BOTTOMLEFT, 10, -10)
    jumpBtn:SetDimensions(196, 26)
    jumpBtn:SetFont("ZoFontGameBold")
    jumpBtn:SetText("Jump Next Unlinked >>")
    if self.StyleTactileButton then
        self:StyleTactileButton(jumpBtn, {
            normalBg = { 0.05, 0.16, 0.09, 0.94 },
            hoverBg = { 0.08, 0.24, 0.14, 1.0 },
            normalEdge = { 0.22, 0.85, 0.45, 0.90 },
            hoverEdge = { 0.40, 1.00, 0.65, 1.0 },
            normalTextColor = { 0.45, 1.0, 0.65, 1 },
            hoverTextColor = { 1, 1, 1, 1 },
            tooltipTitle = "Jump to Next Unlinked Channel",
            tooltipText = "Safely switches ESO's Guild History screen to your next unlinked Redfur Sales or Bank tab without firing a slow addon cooldown. Then press [E] or click the left tab!",
        })
    end
    jumpBtn:SetHandler("OnClicked", function()
        self:JumpToNextUnlinkedHistoryChannel()
    end)
    dock.jumpBtn = jumpBtn

    local pumpBtn = wm:CreateControl("$(parent)_PumpBtn", dock, CT_BUTTON)
    pumpBtn:SetAnchor(BOTTOMRIGHT, dock, BOTTOMRIGHT, -10, -10)
    pumpBtn:SetDimensions(124, 26)
    pumpBtn:SetFont("ZoFontGameSmall")
    pumpBtn:SetText("Align Queue")
    if self.StyleTactileButton then
        self:StyleTactileButton(pumpBtn, {
            normalBg = { 0.06, 0.10, 0.14, 0.90 },
            hoverBg = { 0.10, 0.16, 0.22, 0.98 },
            normalEdge = { 0.20, 0.72, 0.82, 0.85 },
            hoverEdge = { 0.40, 0.95, 1.00, 1.0 },
            normalTextColor = { 0.35, 0.95, 1.0, 1 },
            hoverTextColor = { 1, 1, 1, 1 },
            tooltipTitle = "Align Background Sync Queue",
            tooltipText = "Verify LibHistoire requests and prioritize Redfur channels cleanly without destroying valid queued requests.",
        })
    end
    pumpBtn:SetHandler("OnClicked", function()
        self:PumpLibHistoire(true)
        self:UpdateHistorySyncDock()
    end)
    dock.pumpBtn = pumpBtn

    self.historySyncDock = dock
    self.historySyncDockFragment = ZO_SimpleSceneFragment:New(dock)
    self:RefreshHistorySyncDockFragment()

    -- Zero-cost refresh ticker: runs ONLY while ESO's native Guild History screen is open
    scene:RegisterCallback("StateChange", function(_, newState)
        local evName = self.name .. "_HistoryDockTick"
        if newState == SCENE_SHOWING or newState == SCENE_SHOWN then
            self:UpdateHistorySyncDock()
            self:StartHistorySyncDockTicker()
        elseif newState == SCENE_HIDING or newState == SCENE_HIDDEN then
            EVENT_MANAGER:UnregisterForUpdate(evName)
        end
    end)
end

function FR:UpdateHistorySyncDock(fromLinkEvent)
    local dock = self.historySyncDock
    if not dock or dock:IsHidden() then return end

    local rows = self:GetOrderedHistorySyncChannels()
    local total = #rows
    local linkedCount = 0
    local firstUnlinked = nil
    local curGuildId = GUILD_HISTORY_KEYBOARD and GUILD_HISTORY_KEYBOARD.guildId
    local curCategory = GUILD_HISTORY_KEYBOARD and GUILD_HISTORY_KEYBOARD.selectedEventCategory
    local viewingRow = nil

    for _, r in ipairs(rows) do
        if r.linked then
            linkedCount = linkedCount + 1
        elseif not firstUnlinked then
            firstUnlinked = r
        end
        if r.guildId == curGuildId and r.category == curCategory then
            viewingRow = r
        end
    end

    local allLinked = (total > 0 and linkedCount == total)
    if fromLinkEvent and allLinked and not self._fastSyncAllLinkedCelebrated then
        self._fastSyncAllLinkedCelebrated = true
        if self.PlayFissalSound then self:PlayFissalSound(SOUNDS and SOUNDS.LOCKPICKING_UNLOCKED) end
    elseif not allLinked then
        self._fastSyncAllLinkedCelebrated = false
    end

    dock.countBadge:SetText(allLinked
        and string.format("|c59E08A%d/%d OK|r", linkedCount, total)
        or string.format("|cFFD700%d/%d|r", linkedCount, total))
    dock.bg:SetEdgeColor(allLinked and 0.25 or 0.78, allLinked and 0.88 or 0.54, allLinked and 0.45 or 0.12, 0.94)

    -- Live manual (~2s) vs automated (4m) cooldown readout (persisted across /reloadui)
    local nowMs = GetGameTimeMilliseconds and GetGameTimeMilliseconds() or (GetTimeStamp() * 1000)
    local minManualMs = (GetGuildHistoryRequestMinCooldownMs and tonumber(GetGuildHistoryRequestMinCooldownMs())) or 2000
    if minManualMs ~= minManualMs or minManualMs == math.huge or minManualMs <= 0 then minManualMs = 2000 end
    local manualRemMs = self._lastManualHistoryResponseMs and math.max(0, minManualMs - (nowMs - self._lastManualHistoryResponseMs)) or 0
    local manualTxt = (manualRemMs > 100)
        and string.format("|cFFD700Cooling %.1fs|r", manualRemMs / 1000)
        or "|c59E08A[OK] Ready (~2s)|r"
    local autoEta = self.GetNextAutoRequestEtaSeconds and self:GetNextAutoRequestEtaSeconds() or nil
    local autoTxt
    if allLinked then
        autoTxt = "|c59E08AIdle|r"
    elseif autoEta and autoEta > 2 then
        autoTxt = "|c00FFCC" .. FormatETA(autoEta) .. "|r"
    elseif autoEta ~= nil then
        autoTxt = "|c59E08AReady|r"
    else
        autoTxt = "|cFFD700Server CD|r"
    end
    dock.cdLbl:SetText(string.format("Manual: %s  |  Auto (4m): %s", manualTxt, autoTxt))

    -- Context-aware 1-line next-action guide (100% ESO ZoFont-safe glyphs + Page > 1 guidance)
    local curPage = (GUILD_HISTORY_KEYBOARD and tonumber(GUILD_HISTORY_KEYBOARD.currentPage)) or 1
    if curPage ~= curPage or curPage == math.huge then curPage = 1 end
    if allLinked then
        dock.guideLbl:SetText(string.format("|c59E08A[OK] All %d/%d channels 100%% linked!|r", linkedCount, total))
    elseif viewingRow and not viewingRow.linked then
        local okShowMore, canShowMore = false, false
        if GUILD_HISTORY_KEYBOARD and GUILD_HISTORY_KEYBOARD.CanShowMore then
            okShowMore, canShowMore = pcall(function() return GUILD_HISTORY_KEYBOARD:CanShowMore() end)
        end
        canShowMore = okShowMore and (canShowMore == true)
        if viewingRow.inFlight or viewingRow.processing then
            dock.guideLbl:SetText("|c00FFCC* Receiving chunk for " .. viewingRow.shortTag .. " " .. viewingRow.catLabel .. "...|r")
        elseif canShowMore then
            dock.guideLbl:SetText("|c59E08A>> Press [E] (Show More) now (~2s)!|r")
        elseif curPage > 1 then
            dock.guideLbl:SetText(string.format("|cFFD700>> On Pg %d! Shift+Click [<] (Pg 1) or [>] (Gap)|r", curPage))
        else
            dock.guideLbl:SetText("|cFFD700>> Click " .. viewingRow.catLabel .. " in left tree (or Shift+Click [>])|r")
        end
    elseif firstUnlinked then
        dock.guideLbl:SetText(string.format("|c00FFCC>> Click [Jump Next] -> %s %s|r", firstUnlinked.shortTag, firstUnlinked.catLabel))
    else
        dock.guideLbl:SetText("|c888888Waiting for LibHistoire...|r")
    end

    -- Render ordered channel rows (pure ASCII ZoFont-safe glyphs - zero missing unicode boxes)
    local nowTs = GetTimeStamp()
    local shownRows = math.min(total, HISTORY_DOCK_MAX_ROWS)
    for i = 1, HISTORY_DOCK_MAX_ROWS do
        local rowBtn = dock.rows[i]
        local data = rows[i]
        if data then
            rowBtn._chanData = data
            rowBtn:SetHidden(false)
            local isCurrent = (data.guildId == curGuildId and data.category == curCategory)
            local isNextTarget = (firstUnlinked ~= nil and data == firstUnlinked)

            local iconTxt
            if data.linked then
                iconTxt = "|c59E08A[OK]|r"
            elseif data.inFlight or data.processing then
                iconTxt = "|c00FFCC>>|r"
            elseif isNextTarget then
                iconTxt = "|cFFD700>>|r"
            else
                iconTxt = "|cFF9900[-]|r"
            end

            local tag = tostring(data.shortTag or "Guild"):gsub("%s+$", "")
            local guildColor = data.isRedfur and "FFD700" or "CCCCCC"
            rowBtn.leftLbl:SetText(string.format("%s |c%s%s|r |cAAAAAA%s|r", iconTxt, guildColor, tag, data.catLabel))

            if data.linked then
                rowBtn.rightLbl:SetText("|c59E08ALinked|r")
            elseif data.inFlight then
                rowBtn.rightLbl:SetText("|c00FFCCFetching...|r")
            elseif data.processing then
                rowBtn.rightLbl:SetText("|c00FFCCProcessing|r")
            elseif data.newestTime and data.newestTime > 0 then
                rowBtn.rightLbl:SetText("|cFFD700" .. ZO_FormatDurationAgo(math.max(0, nowTs - data.newestTime)) .. "|r")
            else
                rowBtn.rightLbl:SetText("|cFF9900Unlinked|r")
            end

            if isCurrent and not data.linked then
                rowBtn.bg:SetCenterColor(0.08, 0.16, 0.14, 0.95)
                rowBtn.bg:SetEdgeColor(0.00, 0.90, 0.80, 0.95)
            elseif isNextTarget then
                rowBtn.bg:SetCenterColor(0.14, 0.11, 0.04, 0.92)
                rowBtn.bg:SetEdgeColor(0.95, 0.72, 0.16, 0.85)
            elseif data.linked then
                rowBtn.bg:SetCenterColor(0.04, 0.09, 0.06, 0.72)
                rowBtn.bg:SetEdgeColor(0.20, 0.55, 0.30, 0.45)
            else
                rowBtn.bg:SetCenterColor(0.07, 0.08, 0.11, 0.85)
                rowBtn.bg:SetEdgeColor(0.28, 0.25, 0.20, 0.55)
            end
        else
            rowBtn._chanData = nil
            rowBtn:SetHidden(true)
        end
    end

    local desiredHeight = 76 + (math.max(1, shownRows) * 23) + 46
    dock:SetHeight(desiredHeight)
    dock.jumpBtn:SetText(allLinked and "All Channels Linked" or "Jump Next Unlinked >>")
end

--[[ =========================================================================
     TTC GUILD BUMPER UI (At the Guild Store)
========================================================================= ]]--

function FR:CreateBumperUI()
    if self.bumperWindow then return end
    if not self.savedVars or not self.savedVars.settings then return end

    local wm = WINDOW_MANAGER

    -- 1. Main TopLevelWindow (Draggable & clamped)
    local bumper = wm:CreateTopLevelWindow("FissalRelay_Bumper")
    bumper:SetDimensions(320, 314)
    bumper:SetClampedToScreen(true)
    bumper:SetMouseEnabled(true)
    bumper:SetMovable(true)
    bumper:SetDrawLayer(DL_CONTROLS)
    bumper:SetDrawTier(DT_HIGH)
    bumper:SetDrawLevel((self.POPUP_DRAW_LEVELS and self.POPUP_DRAW_LEVELS.bumperWindow) or 7000)

    -- Initially hidden so it doesn't pop up on login/world entry
    bumper:SetHidden(true)

    -- Anchor: Default cleanly to outer-left edge of ZO_TradingHouse (never covering prices, gold, or keybind strip)
    local pos = self.savedVars.settings.bumperPos
    bumper:ClearAnchors()
    if pos and pos.x and pos.y and (pos.x ~= 0 or pos.y ~= 0) then
        bumper:SetAnchor(TOPLEFT, GuiRoot, TOPLEFT, pos.x, pos.y)
    elseif ZO_TradingHouse then
        bumper:SetAnchor(TOPRIGHT, ZO_TradingHouse, TOPLEFT, -16, 48)
    else
        bumper:SetAnchor(TOPLEFT, GuiRoot, TOPLEFT, 24, 120)
    end

    bumper:SetHandler("OnMoveStop", function(control)
        self.savedVars.settings.bumperPos = {
            x = control:GetLeft(),
            y = control:GetTop(),
        }
    end)

    -- 2. Dark Tinted Backdrop
    local backdrop = wm:CreateControl("$(parent)_Backdrop", bumper, CT_BACKDROP)
    backdrop:SetAnchorFill()
    backdrop:SetCenterColor(0.04, 0.04, 0.06, 0.94)
    backdrop:SetEdgeColor(0.75, 0.50, 0.10, 0.92)
    backdrop:SetEdgeTexture("", 8, 1, 0)

    -- 3. Munge Bezel Texture
    local munge = wm:CreateControl("$(parent)_Munge", bumper, CT_TEXTURE)
    munge:SetAnchorFill()
    munge:SetTexture("EsoUI/Art/Performance/StatusMeterMunge.dds")
    munge:SetAlpha(0.65)

    -- 4. Header Icon
    local icon = wm:CreateControl("$(parent)_Icon", bumper, CT_TEXTURE)
    icon:SetAnchor(TOPLEFT, bumper, TOPLEFT, 10, 8)
    icon:SetDimensions(20, 20)
    icon:SetTexture("EsoUI/Art/MainMenu/menuBar_guilds_up.dds")

    -- 5. Title
    local title = wm:CreateControl("$(parent)_Title", bumper, CT_LABEL)
    title:SetAnchor(LEFT, icon, RIGHT, 6, 0)
    title:SetFont("ZoFontGameBold")
    title:SetText("|cFF9900FISSAL|r |c00FFCCTTC BUMPER|r")

    -- 6. Close Button [×]
    local closeBtn = wm:CreateControl("$(parent)_Close", bumper, CT_BUTTON)
    closeBtn:SetAnchor(TOPRIGHT, bumper, TOPRIGHT, -8, 6)
    closeBtn:SetDimensions(18, 18)
    closeBtn:SetDrawLevel(20)
    closeBtn:SetFont("ZoFontGameBold")
    closeBtn:SetNormalFontColor(0.6, 0.6, 0.6, 1)
    closeBtn:SetMouseOverFontColor(1, 0.3, 0.3, 1)
    closeBtn:SetText("X")
    closeBtn:SetHandler("OnClicked", function()
        if self.isBumping or self.isWaitingForLibHistoireReload then
            self:CancelBump("closed by user")
        end
        self:ToggleBumperUI(false)
    end)

    -- 7. Header Divider Line
    local divider = wm:CreateControl("$(parent)_Div1", bumper, CT_TEXTURE)
    divider:SetAnchor(TOPLEFT, bumper, TOPLEFT, 8, 31)
    divider:SetAnchor(TOPRIGHT, bumper, TOPRIGHT, -8, 31)
    divider:SetHeight(1)
    divider:SetColor(0.8, 0.5, 0.1, 0.4)

    -- 8. Subtitle
    local subtitle = wm:CreateControl("$(parent)_Subtitle", bumper, CT_LABEL)
    subtitle:SetAnchor(TOPLEFT, bumper, TOPLEFT, 12, 34)
    subtitle:SetAnchor(TOPRIGHT, bumper, TOPRIGHT, -12, 34)
    subtitle:SetMaxLineCount(1)
    subtitle:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    subtitle:SetFont("ZoFontGameSmall")
    subtitle:SetColor(0.8, 0.8, 0.8, 1)
    subtitle:SetText("Select guilds to bump to TamrielTradeCentre:")

    -- 9. Guild Checkbox Rows (up to 5 guilds; click handlers bound once to avoid per-refresh closures)
    self.bumperGuildRows = {}
    local startY = 52
    for i = 1, 5 do
        local rowY = startY + (i - 1) * 23

        local row = wm:CreateControl("$(parent)_GuildRow_" .. i, bumper, CT_CONTROL)
        row:SetAnchor(TOPLEFT, bumper, TOPLEFT, 10, rowY)
        row:SetDimensions(300, 22)
        row:SetMouseEnabled(true)

        local checkBtn = wm:CreateControl("$(parent)_Check", row, CT_BUTTON)
        checkBtn:SetAnchor(LEFT, row, LEFT, 2, 0)
        checkBtn:SetDimensions(20, 20)
        checkBtn:SetFont("ZoFontGameBold")
        checkBtn:SetText("[ ]")

        local kioskBadge = wm:CreateControl("$(parent)_Kiosk", row, CT_LABEL)
        kioskBadge:SetAnchor(RIGHT, row, RIGHT, -4, 0)
        kioskBadge:SetFont("ZoFontGameSmall")
        kioskBadge:SetHorizontalAlignment(TEXT_ALIGN_RIGHT)
        kioskBadge:SetText("")

        local nameLbl = wm:CreateControl("$(parent)_Name", row, CT_LABEL)
        nameLbl:SetAnchor(LEFT, checkBtn, RIGHT, 6, 0)
        nameLbl:SetAnchor(RIGHT, kioskBadge, LEFT, -6, 0)
        nameLbl:SetMaxLineCount(1)
        nameLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
        nameLbl:SetFont("ZoFontGame")
        nameLbl:SetText("--")

        local rowData = {
            control = row,
            checkBtn = checkBtn,
            nameLbl = nameLbl,
            kioskBadge = kioskBadge,
            guildId = nil,
        }
        local function ToggleThisRow()
            if self.isBumping or self.isWaitingForLibHistoireReload then return end
            local gId = rowData.guildId
            if not gId then return end
            local newVal = not self:IsGuildBumpSelected(gId)
            self:SetGuildBumpSelected(gId, newVal)
            self:UpdateBumperUI()
        end
        checkBtn:SetHandler("OnClicked", ToggleThisRow)
        row:SetHandler("OnMouseUp", function(_, button, upInside)
            if upInside and button == MOUSE_BUTTON_INDEX_LEFT then
                ToggleThisRow()
            end
        end)

        self.bumperGuildRows[i] = rowData
    end

    -- 10. Mid Divider Line
    local divider2 = wm:CreateControl("$(parent)_Div2", bumper, CT_TEXTURE)
    divider2:SetAnchor(TOPLEFT, bumper, TOPLEFT, 8, 170)
    divider2:SetAnchor(TOPRIGHT, bumper, TOPRIGHT, -8, 170)
    divider2:SetHeight(1)
    divider2:SetColor(0.3, 0.3, 0.35, 0.4)

    -- 11. Status / Progress Label + 4px Visual Progress Bar
    local statusLbl = wm:CreateControl("$(parent)_Status", bumper, CT_LABEL)
    statusLbl:SetAnchor(TOPLEFT, bumper, TOPLEFT, 12, 173)
    statusLbl:SetAnchor(TOPRIGHT, bumper, TOPRIGHT, -12, 173)
    statusLbl:SetHeight(17)
    statusLbl:SetMaxLineCount(1)
    statusLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    statusLbl:SetFont("ZoFontGameSmall")
    statusLbl:SetText("Ready to bump.")
    self.bumperStatusText = statusLbl

    local bumperProgTrack = wm:CreateControl("$(parent)_ProgTrack", bumper, CT_BACKDROP)
    bumperProgTrack:SetAnchor(TOPLEFT, bumper, TOPLEFT, 12, 191)
    bumperProgTrack:SetAnchor(TOPRIGHT, bumper, TOPRIGHT, -12, 191)
    bumperProgTrack:SetHeight(4)
    bumperProgTrack:SetCenterColor(0.08, 0.08, 0.12, 0.90)
    bumperProgTrack:SetEdgeColor(0.55, 0.38, 0.12, 0.70)
    bumperProgTrack:SetEdgeTexture("", 1, 1, 0)

    local bumperProgFill = wm:CreateControl("$(parent)_ProgFill", bumperProgTrack, CT_TEXTURE)
    bumperProgFill:SetAnchor(TOPLEFT, bumperProgTrack, TOPLEFT, 1, 1)
    bumperProgFill:SetDimensions(0, 2)
    bumperProgFill:SetColor(0.0, 0.95, 0.78, 0.95)
    self.bumperProgTrack = bumperProgTrack
    self.bumperProgFill  = bumperProgFill

    -- 12. Automation Option Divider
    local divider3 = wm:CreateControl("$(parent)_Div3", bumper, CT_TEXTURE)
    divider3:SetAnchor(TOPLEFT, bumper, TOPLEFT, 8, 198)
    divider3:SetAnchor(TOPRIGHT, bumper, TOPRIGHT, -8, 198)
    divider3:SetHeight(1)
    divider3:SetColor(0.8, 0.5, 0.1, 0.25)

    -- 13. Auto-Reload UI Checkbox Row
    local autoReloadRow = wm:CreateControl("$(parent)_AutoReloadRow", bumper, CT_CONTROL)
    autoReloadRow:SetAnchor(TOPLEFT, bumper, TOPLEFT, 10, 201)
    autoReloadRow:SetDimensions(300, 20)
    autoReloadRow:SetMouseEnabled(true)

    local arCheck = wm:CreateControl("$(parent)_Check", autoReloadRow, CT_BUTTON)
    arCheck:SetAnchor(LEFT, autoReloadRow, LEFT, 2, 0)
    arCheck:SetDimensions(18, 18)
    arCheck:SetFont("ZoFontGameBold")
    arCheck:SetText("[ ]")

    local arLbl = wm:CreateControl("$(parent)_Lbl", autoReloadRow, CT_LABEL)
    arLbl:SetAnchor(LEFT, arCheck, RIGHT, 6, 0)
    arLbl:SetFont("ZoFontGameSmall")
    arLbl:SetText("Auto-Reload UI after bump")

    local function ToggleAutoReload()
        if self.isBumping or self.isWaitingForLibHistoireReload then return end
        local cur = self.savedVars.settings.bumperAutoReload or false
        self.savedVars.settings.bumperAutoReload = not cur
        self:UpdateBumperUI()
    end

    arCheck:SetHandler("OnClicked", ToggleAutoReload)
    autoReloadRow:SetHandler("OnMouseUp", function(_, button, upInside)
        if upInside and button == MOUSE_BUTTON_INDEX_LEFT then
            ToggleAutoReload()
        end
    end)
    autoReloadRow:SetHandler("OnMouseEnter", function(c)
        InitializeTooltip(InformationTooltip, c, TOP, 0, -4)
        SetTooltipText(InformationTooltip, "Automatically reload the interface once all selected guild stores are bumped, uploading fresh listings to TamrielTradeCentre.")
    end)
    autoReloadRow:SetHandler("OnMouseExit", function() ClearTooltip(InformationTooltip) end)

    self.bumperAutoReloadCheck = arCheck
    self.bumperAutoReloadLbl = arLbl

    -- 14. Wait for LibHistoire Checkbox Row (Subordinate)
    local waitLHRow = wm:CreateControl("$(parent)_WaitLHRow", bumper, CT_CONTROL)
    waitLHRow:SetAnchor(TOPLEFT, bumper, TOPLEFT, 20, 221)
    waitLHRow:SetDimensions(290, 20)
    waitLHRow:SetMouseEnabled(true)

    local wlhCheck = wm:CreateControl("$(parent)_Check", waitLHRow, CT_BUTTON)
    wlhCheck:SetAnchor(LEFT, waitLHRow, LEFT, 2, 0)
    wlhCheck:SetDimensions(18, 18)
    wlhCheck:SetFont("ZoFontGameBold")
    wlhCheck:SetText("[ ]")

    local wlhLbl = wm:CreateControl("$(parent)_Lbl", waitLHRow, CT_LABEL)
    wlhLbl:SetAnchor(LEFT, wlhCheck, RIGHT, 6, 0)
    wlhLbl:SetFont("ZoFontGameSmall")
    wlhLbl:SetText("Wait for LibHistoire requests")

    local function ToggleWaitLH()
        if self.isBumping or self.isWaitingForLibHistoireReload then return end
        if not (self.savedVars.settings.bumperAutoReload) then return end
        local cur = self.savedVars.settings.bumperWaitForLibHistoire or false
        self.savedVars.settings.bumperWaitForLibHistoire = not cur
        self:UpdateBumperUI()
    end

    wlhCheck:SetHandler("OnClicked", ToggleWaitLH)
    waitLHRow:SetHandler("OnMouseUp", function(_, button, upInside)
        if upInside and button == MOUSE_BUTTON_INDEX_LEFT then
            ToggleWaitLH()
        end
    end)
    waitLHRow:SetHandler("OnMouseEnter", function(c)
        InitializeTooltip(InformationTooltip, c, TOP, 0, -4)
        SetTooltipText(InformationTooltip, "Ensure active LibHistoire guild history server requests and event queues finish before reloading UI, preventing interrupted history synchronization.")
    end)
    waitLHRow:SetHandler("OnMouseExit", function() ClearTooltip(InformationTooltip) end)

    self.bumperWaitLHCheck = wlhCheck
    self.bumperWaitLHLbl = wlhLbl

    -- 14B. Alt-Tab Safe Mode (UI Lock + Borderless) Checkbox Row
    local borderlessRow = wm:CreateControl("$(parent)_BorderlessRow", bumper, CT_CONTROL)
    borderlessRow:SetAnchor(TOPLEFT, bumper, TOPLEFT, 10, 243)
    borderlessRow:SetDimensions(300, 20)
    borderlessRow:SetMouseEnabled(true)

    local blCheck = wm:CreateControl("$(parent)_Check", borderlessRow, CT_BUTTON)
    blCheck:SetAnchor(LEFT, borderlessRow, LEFT, 2, 0)
    blCheck:SetDimensions(18, 18)
    blCheck:SetFont("ZoFontGameBold")
    blCheck:SetText("[ ]")

    local blLbl = wm:CreateControl("$(parent)_Lbl", borderlessRow, CT_LABEL)
    blLbl:SetAnchor(LEFT, blCheck, RIGHT, 6, 0)
    blLbl:SetFont("ZoFontGameSmall")
    blLbl:SetText("Alt-Tab Safe Mode (UI Lock + Borderless)")

    local function ToggleBorderlessMode()
        local cur = (self.savedVars.settings.bumperBorderlessMode ~= false)
        self.savedVars.settings.bumperBorderlessMode = not cur
        self.savedVars.settings.bumperBorderlessConfigured = true
        if self.isBumping and self.savedVars.settings.bumperBorderlessMode and self.EnsureBorderlessForBump then
            self:EnsureBorderlessForBump()
        end
        self:UpdateBumperUI()
        if self.UpdateTTCBumperTab then self.UpdateTTCBumperTab() end
    end

    blCheck:SetHandler("OnClicked", ToggleBorderlessMode)
    borderlessRow:SetHandler("OnMouseUp", function(_, button, upInside)
        if upInside and button == MOUSE_BUTTON_INDEX_LEFT then
            ToggleBorderlessMode()
        end
    end)
    borderlessRow:SetHandler("OnMouseEnter", function(c)
        InitializeTooltip(InformationTooltip, c, TOP, 0, -4)
        SetTooltipText(InformationTooltip, "Locks ESO's interface with an Alt-absorbing modal dialog (just like TTC) so Alt+Tab never closes the Guild Store, and switches Exclusive Fullscreen to Borderless so scans keep running while tabbed out.")
    end)
    borderlessRow:SetHandler("OnMouseExit", function() ClearTooltip(InformationTooltip) end)

    self.bumperBorderlessCheck = blCheck
    self.bumperBorderlessLbl = blLbl

    -- 15. Action Button Divider
    local divider4 = wm:CreateControl("$(parent)_Div4", bumper, CT_TEXTURE)
    divider4:SetAnchor(TOPLEFT, bumper, TOPLEFT, 8, 267)
    divider4:SetAnchor(TOPRIGHT, bumper, TOPRIGHT, -8, 267)
    divider4:SetHeight(1)
    divider4:SetColor(0.3, 0.3, 0.35, 0.4)

    -- 16. Bump Action Button [Bump Selected Guilds]
    local bumpBtn = wm:CreateControl("$(parent)_BumpBtn", bumper, CT_BUTTON)
    bumpBtn:SetAnchor(BOTTOMLEFT, bumper, BOTTOMLEFT, 12, -8)
    bumpBtn:SetAnchor(BOTTOMRIGHT, bumper, BOTTOMRIGHT, -12, -8)
    bumpBtn:SetHeight(26)
    bumpBtn:SetFont("ZoFontGameBold")
    bumpBtn:SetNormalFontColor(0, 1, 0.8, 1)
    bumpBtn:SetMouseOverFontColor(1, 0.9, 0.4, 1)
    bumpBtn:SetText("Bump Selected")
    if self.StyleTactileButton then
        self:StyleTactileButton(bumpBtn, {
            normalBg = { 0.04, 0.14, 0.14, 0.90 },
            hoverBg = { 0.06, 0.22, 0.22, 0.98 },
            normalEdge = { 0, 0.75, 0.65, 0.85 },
            hoverEdge = { 0, 1.00, 0.90, 1.00 },
            normalTextColor = { 0, 1, 0.8, 1 },
            hoverTextColor = { 0.5, 1, 0.9, 1 },
        })
    end
    bumpBtn:SetHandler("OnClicked", function()
        if self.isBumping or self.isWaitingForLibHistoireReload then
            self:CancelBump()
        else
            self:StartBump()
        end
    end)
    self.bumperActionBtn = bumpBtn

    -- 17. ReloadUI relocated to right-click context on bumper header (H7 safety fix)
    --     headerClickZone is non-blocking so bumper remains draggable and closeBtn [×] stays clickable.
    local headerClickZone = wm:CreateControl("$(parent)_HeaderClick", bumper, CT_CONTROL)
    headerClickZone:SetAnchor(TOPLEFT, bumper, TOPLEFT, 0, 0)
    headerClickZone:SetAnchor(BOTTOMRIGHT, closeBtn, BOTTOMLEFT, -4, 4)
    headerClickZone:SetMouseEnabled(false)
    bumper:SetHandler("OnMouseUp", function(ctrl, btn, upInside)
        if upInside and btn == MOUSE_BUTTON_INDEX_RIGHT then
            ClearMenu()
            AddMenuItem("|cFF9900[Debug]|r Reload UI", function()
                ReloadUI()
            end)
            ShowMenu(ctrl)
        end
    end)
    bumper:SetHandler("OnMouseEnter", function(ctrl)
        InitializeTooltip(InformationTooltip, ctrl, BOTTOM, 0, 4)
        SetTooltipText(InformationTooltip, "Drag to move | Right-click for debug options.")
    end)
    bumper:SetHandler("OnMouseExit", function()
        ClearTooltip(InformationTooltip)
    end)
    self.bumperReloadBtn = nil  -- no longer a standalone button (H7)

    -- 18. Guild Store Scene Fragment Integration (ZO_HUDFadeSceneFragment strictly on TRADING_HOUSE_SCENE)
    if self.ApplyPopupDrawOrder then
        self:ApplyPopupDrawOrder(bumper, DT_HIGH, (self.POPUP_DRAW_LEVELS and self.POPUP_DRAW_LEVELS.bumperWindow) or 7000)
    end
    self.bumperWindow = bumper

    if ZO_HUDFadeSceneFragment then
        self.bumperFragment = ZO_HUDFadeSceneFragment:New(bumper)
        if self.bumperFragment.SetConditional then
            self.bumperFragment:SetConditional(function()
                if self._bumperManualPreview == true then return true end
                if self._bumperDismissedThisVisit == true then return false end
                return self.savedVars and self.savedVars.settings
                    and self.savedVars.settings.showBumper == true
                    and TamrielTradeCentre ~= nil
            end)
        end
    end

    if TRADING_HOUSE_SCENE then
        if self.bumperFragment then
            SafeAddFragment(TRADING_HOUSE_SCENE, self.bumperFragment)
        end
        TRADING_HOUSE_SCENE:RegisterCallback("StateChange", function(oldState, newState)
            if newState == SCENE_SHOWING then
                if self._bumperManualPreview or (self.savedVars.settings.showBumper and TamrielTradeCentre ~= nil) then
                    local curPos = self.savedVars.settings.bumperPos
                    local hasValidPos = curPos
                        and type(curPos.x) == "number" and type(curPos.y) == "number"
                        and curPos.x == curPos.x and curPos.y == curPos.y
                        and curPos.x ~= math.huge and curPos.x ~= -math.huge
                        and curPos.y ~= math.huge and curPos.y ~= -math.huge
                        and (curPos.x ~= 0 or curPos.y ~= 0)
                    if not hasValidPos and ZO_TradingHouse then
                        self.bumperWindow:ClearAnchors()
                        self.bumperWindow:SetAnchor(TOPRIGHT, ZO_TradingHouse, TOPLEFT, -16, 48)
                    end
                    if self.ApplyPopupDrawOrder then
                        self:ApplyPopupDrawOrder(self.bumperWindow, DT_HIGH, (self.POPUP_DRAW_LEVELS and self.POPUP_DRAW_LEVELS.bumperWindow) or 7000)
                    end
                    self:UpdateBumperUI()
                end
            elseif newState == SCENE_HIDING or newState == SCENE_HIDDEN then
                self._bumperManualPreview = false
                self._bumperDismissedThisVisit = false
                if self.isBumping or self.isWaitingForLibHistoireReload then
                    self:CancelBump("Guild Store closed")
                end
                self.bumperWindow:SetHidden(true)
            end
        end)
    end

    self:UpdateBumperUI()
end

function FR:UpdateBumperUI(customStatus)
    if not self.bumperWindow or not self.bumperGuildRows then return end

    -- Filter Bumper rows to actual trading house guilds (exclude <50 member non-trading guilds)
    local thGuilds = self.GetTradingHouseGuilds and self:GetTradingHouseGuilds() or {}
    local numTHGuilds = #thGuilds

    for i = 1, 5 do
        local rowData = self.bumperGuildRows[i]
        if i <= numTHGuilds then
            local gInfo = thGuilds[i]
            local gId = gInfo.id
            local gName = gInfo.name
            local kioskName = GetGuildOwnedKioskInfo and GetGuildOwnedKioskInfo(gId)

            rowData.guildId = gId
            rowData.control:SetHidden(false)
            rowData.nameLbl:SetText(gName)

            local isSelected = self:IsGuildBumpSelected(gId)
            if isSelected then
                -- H5: filled amber square for selected guild
                rowData.checkBtn:SetText("|cFFB347[X]|r")
            else
                -- H5: hollow square for unselected guild
                rowData.checkBtn:SetText("|c555555[ ]|r")
            end

            if kioskName and kioskName ~= "" then
                local _, parsedLoc = FR.ParseKioskLocation(kioskName)
                local location = parsedLoc or kioskName
                rowData.kioskBadge:SetText(string.format("|c00FF00[%s]|r", location))
            else
                rowData.kioskBadge:SetText("|c666666[No Kiosk]|r")
            end
        else
            rowData.control:SetHidden(true)
            rowData.guildId = nil
        end
    end

    if self.bumperActionBtn then
        if self.isBumping then
            self.bumperActionBtn:SetText("|cFF5555Cancel Bump|r")
            self.bumperActionBtn:SetNormalFontColor(1, 0.3, 0.3, 1)
        elseif self.isWaitingForLibHistoireReload then
            self.bumperActionBtn:SetText("|cFF5555Cancel Reload|r")
            self.bumperActionBtn:SetNormalFontColor(1, 0.3, 0.3, 1)
        else
            self.bumperActionBtn:SetText("|c00FFCCBump Selected|r")
            self.bumperActionBtn:SetNormalFontColor(0, 1, 0.8, 1)
        end
    end

    if self.bumperStatusText then
        if customStatus then
            self.bumperStatusText:SetText(customStatus)
        elseif self.isBumping then
            local entry = self.bumpQueue and self.bumpQueue[self.currentBumpIndex or 1]
            local name = entry and entry.name or "Guild"
            self.bumperStatusText:SetText(string.format("|cFFCC00Bumping %s...|r", name))
        elseif self.isWaitingForLibHistoireReload then
            self.bumperStatusText:SetText("|cFF9900Waiting to auto-reload UI...|r")
        else
            local count = 0
            for i = 1, numTHGuilds do
                if self:IsGuildBumpSelected(thGuilds[i].id) then count = count + 1 end
            end
            if numTHGuilds == 0 then
                self.bumperStatusText:SetText("|c888888No trading house guilds available.|r")
            elseif count > 0 then
                self.bumperStatusText:SetText(string.format("|c00FFCCReady (%d guild%s selected)|r", count, count == 1 and "" or "s"))
            else
                self.bumperStatusText:SetText("|cFF5555No guilds selected. Check a guild above.|r")
            end
        end
    end

    if self.bumperProgTrack and self.bumperProgFill then
        local trackW = math.max(0, (self.bumperProgTrack:GetWidth() or 296) - 2)
        local frac = 0
        if self.isBumping and self.bumpQueue and #self.bumpQueue > 0 then
            local totalG = #self.bumpQueue
            local curIdx = math.max(1, math.min(totalG, self.currentBumpIndex or 1))
            local pageHint = math.min(0.85, ((self.bumpCurrentPage or 0) + 1) * 0.12)
            frac = math.min(1, ((curIdx - 1) + pageHint) / totalG)
            self.bumperProgFill:SetColor(1.0, 0.78, 0.20, 0.98)
        elseif customStatus and tostring(customStatus):find("Complete", 1, true) then
            frac = 1
            self.bumperProgFill:SetColor(0.2, 0.95, 0.55, 0.95)
        end
        self.bumperProgFill:SetDimensions(math.floor(trackW * frac), 2)
    end

    -- Update Auto-Reload UI and Wait for LibHistoire toggles
    local isAutoReload = self.savedVars and self.savedVars.settings and self.savedVars.settings.bumperAutoReload
    local isWaitLH = self.savedVars and self.savedVars.settings and self.savedVars.settings.bumperWaitForLibHistoire

    if self.bumperAutoReloadCheck then
        if isAutoReload then
            self.bumperAutoReloadCheck:SetText("|c59E08A[X]|r")
            if self.bumperAutoReloadLbl then
                self.bumperAutoReloadLbl:SetText("|cFFFFFFAuto-Reload UI after bump|r")
            end
        else
            self.bumperAutoReloadCheck:SetText("|c555555[ ]|r")
            if self.bumperAutoReloadLbl then
                self.bumperAutoReloadLbl:SetText("|c888888Auto-Reload UI after bump|r")
            end
        end
    end

    if self.bumperWaitLHCheck then
        if not isAutoReload then
            self.bumperWaitLHCheck:SetText("|c333333[ ]|r")
            if self.bumperWaitLHLbl then
                self.bumperWaitLHLbl:SetText("|c555555Wait for LibHistoire requests|r")
            end
        elseif isWaitLH then
            self.bumperWaitLHCheck:SetText("|c00FFCC[X]|r")
            if self.bumperWaitLHLbl then
                self.bumperWaitLHLbl:SetText("|c00FFCCWait for LibHistoire requests|r")
            end
        else
            self.bumperWaitLHCheck:SetText("|c555555[ ]|r")
            if self.bumperWaitLHLbl then
                self.bumperWaitLHLbl:SetText("|c888888Wait for LibHistoire requests|r")
            end
        end
    end

    local isBorderless = (not self.savedVars or not self.savedVars.settings or self.savedVars.settings.bumperBorderlessMode ~= false)
    if self.bumperBorderlessCheck then
        if isBorderless then
            self.bumperBorderlessCheck:SetText("|c00FFCC[X]|r")
            if self.bumperBorderlessLbl then
                self.bumperBorderlessLbl:SetText("|c00FFCCAlt-Tab Safe Mode (UI Lock + Borderless)|r")
            end
        else
            self.bumperBorderlessCheck:SetText("|c555555[ ]|r")
            if self.bumperBorderlessLbl then
                self.bumperBorderlessLbl:SetText("|c888888Alt-Tab Safe Mode (UI Lock + Borderless)|r")
            end
        end
    end
end

function FR:ToggleBumperUI(show)
    if not self.bumperWindow then
        self:CreateBumperUI()
    end
    if not self.bumperWindow then return end

    if show == nil then
        show = self.bumperWindow:IsHidden()
    end

    self._bumperManualPreview = (show == true)
    self._bumperDismissedThisVisit = (show ~= true)
    if self.bumperFragment and self.bumperFragment.Refresh then
        pcall(function() self.bumperFragment:Refresh() end)
    end
    self.bumperWindow:SetHidden(not show)
    if show then
        if self.ApplyPopupDrawOrder then
            self:ApplyPopupDrawOrder(self.bumperWindow, DT_HIGH, (self.POPUP_DRAW_LEVELS and self.POPUP_DRAW_LEVELS.bumperWindow) or 7000)
        elseif self.bumperWindow.BringWindowToTop then
            self.bumperWindow:BringWindowToTop()
        end
        self:UpdateBumperUI()
    end
end

function FR:ResetBumperPosition()
    if not self.savedVars or not self.savedVars.settings then return end
    if not self.bumperWindow then
        self:CreateBumperUI()
    end

    if self.bumperWindow then
        self.bumperWindow:ClearAnchors()
        if ZO_TradingHouse then
            self.bumperWindow:SetAnchor(TOPRIGHT, ZO_TradingHouse, TOPLEFT, -16, 48)
        else
            self.bumperWindow:SetAnchor(TOPLEFT, GuiRoot, TOPLEFT, 24, 120)
        end
        self.savedVars.settings.bumperPos = { x = 0, y = 0 }
        self.PrintChat("Bumper position reset to default (outer-left of Guild Store).")
    end
end

--[[ =========================================================================
     MOTD RAFFLE MANAGER UI (Delegates to Master Console Tab 2)
========================================================================= ]]--

function FR:ToggleMotDUI(show, initialGuildIndex)
    if initialGuildIndex and tonumber(initialGuildIndex) then
        self.selectedGuildIndex = tonumber(initialGuildIndex)
    end

    if self.ToggleConsole then
        self:ToggleConsole(show)
        if show or (show == nil and self.consoleWindow and not self.consoleWindow:IsHidden()) then
            self:SelectConsoleTab(2)
        end
    end
end

function FR:ResetConsolePosition()
    if self.savedVars and self.savedVars.settings then
        self.savedVars.settings.consolePos = { x = 0, y = 0 }
    end
    if self.consoleWindow then
        self.consoleWindow:ClearAnchors()
        self.consoleWindow:SetAnchor(CENTER, GuiRoot, CENTER, 0, -20)
    end
    self.PrintChat("Master Console position reset to screen center.")
end

--[[ =========================================================================
     LIBADDONMENU-2.0 SETTINGS PANEL
========================================================================= ]]--

function FR:CreateSettingsMenu()
    local LAM = LibAddonMenu2
    if not LAM then return end

    local panelData = {
        type = "panel",
        name = "Fissal's Cogwork Relay",
        displayName = "|cFF9900Fissal's|r Cogwork Relay",
        author = "Echo & Fissal",
        version = FR.version,
        registerForRefresh = true,
        registerForDefaults = true,
    }

    local optionsData = {
        {
            type = "header",
            name = "Courier Options",
        },
        {
            type = "description",
            text = "Fissal watches your guild store transactions, kiosk ground recon, and bank ledgers with clockwork precision, feeding data smoothly to Redfur Relay.",
        },
        {
            type = "checkbox",
            name = "Chat Announcements",
            tooltip = "Display Fissal status notifications and purrs in the chat window.",
            getFunc = function() return FR.savedVars.settings.chatAnnouncements end,
            setFunc = function(value) FR.savedVars.settings.chatAnnouncements = value end,
            default = true,
        },
        {
            type = "checkbox",
            name = "Announce Kiosk Ground Recon",
            tooltip = "Print a notification whenever you open a guild trader kiosk with its confirmed hiring guild.",
            getFunc = function() return FR.savedVars.settings.announceKioskRecon end,
            setFunc = function(value) FR.savedVars.settings.announceKioskRecon = value end,
            default = true,
        },
        {
            type = "checkbox",
            name = "Mechanical Sound Effects",
            tooltip = "Play soft brass lockpicking cues when Fissal executes commands.",
            getFunc = function() return FR.savedVars.settings.soundEffects end,
            setFunc = function(value) FR.savedVars.settings.soundEffects = value end,
            default = false,
        },
        {
            type = "checkbox",
            name = "Prioritize Redfur Guilds in Sync Queue",
            tooltip = "Boosts Redfur Trader Sales and Bank Currency channels ahead of non-Redfur guilds and background categories (Roster, Banked Items, Milestones) inside LibHistoire's 4-minute automated queue.",
            getFunc = function() return FR.savedVars.settings.prioritizeRedfurSync ~= false end,
            setFunc = function(value)
                FR.savedVars.settings.prioritizeRedfurSync = (value == true)
                if FR.FixLibHistoire then FR:FixLibHistoire() end
            end,
            default = true,
        },
        {
            type = "checkbox",
            name = "Show Guild History Fast-Sync Sprint Dock",
            tooltip = "Attach a compact guided checklist beside ESO's native Guild History window so you can manually link all Redfur Sales & Bank channels at ZOS's ~2-second manual cooldown instead of waiting on the 4-minute background queue.",
            getFunc = function() return FR.savedVars.settings.showHistorySyncDock ~= false end,
            setFunc = function(value)
                FR.savedVars.settings.showHistorySyncDock = (value == true)
                if FR.RefreshHistorySyncDockFragment then FR:RefreshHistorySyncDockFragment() end
            end,
            default = true,
        },
        {
            type = "button",
            name = "Open Guild History Fast-Sync Sprint",
            tooltip = "Opens ESO's native Guild History screen with Fissal's Fast-Sync Sprint checklist docked beside it (~2s/tab).",
            func = function()
                if FR.OpenFastSyncSprint then FR:OpenFastSyncSprint() end
            end,
            width = "full",
        },
        {
            type = "slider",
            name = "History Depth (Days)",
            tooltip = "How many days of guild sales and bank deposits to retain locally (kiosk bids always retain at least 30 days).",
            min = 15,
            max = 60,
            step = 1,
            getFunc = function() return math.max(15, tonumber(FR.savedVars.historyDepthDays) or 15) end,
            setFunc = function(value) FR.savedVars.historyDepthDays = math.max(15, tonumber(value) or 15) end,
            default = 15,
        },
        {
            type = "button",
            name = "Prune Old Data Now",
            tooltip = "Immediately purge local sales records older than your configured History Depth.",
            func = function()
                local pruned = FR:PruneExpiredData(true)
                local depthDays = math.max(15, tonumber(FR.savedVars.historyDepthDays) or 15)
                local msg
                if pruned and pruned > 0 then
                    msg = string.format("Pruning complete! Purged %s expired sales records (> %d days old).",
                        ZO_LocalizeDecimalNumber(pruned), depthDays)
                else
                    msg = string.format("All records are fresh! No sales older than %d days found.",
                        depthDays)
                end
                ZO_Alert(UI_ALERT_CATEGORY_ALERT, nil, "|cFF9900[Fissal]|r " .. msg)
                if FR.PlayFissalSound then
                    FR:PlayFissalSound(SOUNDS and SOUNDS.LOCKPICKING_UNLOCKED)
                end
            end,
            isDangerous = true,
            warning = "This will immediately remove stored sales older than your configured History Depth from SavedVariables.",
            width = "full",
        },
        {
            type = "header",
            name = "Fissal HUD Status Meter",
        },
        {
            type = "description",
            text = "A sleek, floating in-game telemetry widget showing real-time sales ingest, LibHistoire sync progress, bids, and roster sync status.",
        },
        {
            type = "checkbox",
            name = "Show Floating Status HUD",
            tooltip = "Display the floating Fissal status meter widget on screen. You can also toggle it anytime using /fissal ui or /fissal hud.",
            getFunc = function() return FR.savedVars.settings.showHud end,
            setFunc = function(value) FR:ToggleHUD(value) end,
            default = false,
        },
        {
            type = "button",
            name = "Reset HUD Position",
            tooltip = "Reset the HUD widget back to its default position on the top-right of your screen.",
            func = function()
                FR:ResetHUDPosition()
            end,
            width = "half",
        },
        {
            type = "button",
            name = "Toggle HUD (Show/Hide)",
            tooltip = "Quickly toggle the HUD on or off.",
            func = function()
                FR:ToggleHUD()
            end,
            width = "half",
        },
        {
            type = "button",
            name = "Reset Console Position",
            tooltip = "Reset the Fissal Command Console window back to screen center.",
            func = function()
                FR:ResetConsolePosition()
            end,
            width = "full",
        },
        {
            type = "header",
            name = "TTC Guild Bumper",
        },
        {
            type = "description",
            text = "Automated multi-guild scanning to push fresh listings to TamrielTradeCentre so your sales are seen first.",
        },
        {
            type = "checkbox",
            name = "Auto-Show Bumper at Guild Store",
            tooltip = "Automatically display the Bumper selection panel whenever you open the Guild Store.",
            getFunc = function() return FR.savedVars.settings.showBumper end,
            setFunc = function(value)
                FR.savedVars.settings.showBumper = value
                if FR.bumperFragment and FR.bumperFragment.Refresh then
                    pcall(function() FR.bumperFragment:Refresh() end)
                end
                if not value and FR.bumperWindow then FR.bumperWindow:SetHidden(true) end
                if FR.UpdateTTCBumperTab then FR.UpdateTTCBumperTab() end
            end,
            default = true,
        },
        {
            type = "checkbox",
            name = "Automatically Reload UI After Bump",
            tooltip = "Automatically execute /reloadui once all selected guild stores are bumped to write TTC listings to disk.",
            getFunc = function() return FR.savedVars.settings.bumperAutoReload end,
            setFunc = function(value)
                FR.savedVars.settings.bumperAutoReload = value
                if FR.UpdateBumperUI then FR:UpdateBumperUI() end
                if FR.UpdateTTCBumperTab then FR.UpdateTTCBumperTab() end
            end,
            default = false,
        },
        {
            type = "checkbox",
            name = "Wait for LibHistoire Requests",
            tooltip = "When auto-reloading UI after a bump, wait for any active LibHistoire guild history server requests or event queues to settle before reloading.",
            getFunc = function() return FR.savedVars.settings.bumperWaitForLibHistoire end,
            setFunc = function(value)
                FR.savedVars.settings.bumperWaitForLibHistoire = value
                if FR.UpdateBumperUI then FR:UpdateBumperUI() end
                if FR.UpdateTTCBumperTab then FR.UpdateTTCBumperTab() end
            end,
            disabled = function() return not FR.savedVars.settings.bumperAutoReload end,
            default = true,
        },
        {
            type = "checkbox",
            name = "Alt-Tab Safe Mode (UI Lock + Borderless)",
            tooltip = "Locks ESO's interface with an Alt-absorbing modal dialog (just like TTC) so Alt+Tab never closes the Guild Store, and switches Exclusive Fullscreen to Borderless so scans keep running while tabbed out.",
            getFunc = function() return FR.savedVars.settings.bumperBorderlessMode ~= false end,
            setFunc = function(value)
                FR.savedVars.settings.bumperBorderlessMode = value
                FR.savedVars.settings.bumperBorderlessConfigured = true
                if FR.isBumping and value and FR.EnsureBorderlessForBump then FR:EnsureBorderlessForBump() end
                if FR.UpdateBumperUI then FR:UpdateBumperUI() end
                if FR.UpdateTTCBumperTab then FR.UpdateTTCBumperTab() end
            end,
            default = true,
        },
        {
            type = "button",
            name = "Reset Bumper Position",
            tooltip = "Reset the Bumper window position back to default.",
            func = function()
                FR:ResetBumperPosition()
            end,
            width = "half",
        },
        {
            type = "button",
            name = "Trigger TTC Bump Now",
            tooltip = "Start scanning selected guilds right now (requires open guild store).",
            func = function()
                FR:StartBump()
            end,
            width = "half",
        },
        {
            type = "checkbox",
            name = "Auto-Clear Zone Waypoint on Arrival",
            tooltip = "Automatically clears your active Zone Nav waypoint and 3D trail once you fully approach a confirmed accurate 3D trader stall (does not auto-clear coarse 2D map pins or reticle-only estimates). Also toggleable via /fr autoclear.",
            getFunc = function() return FR.savedVars.settings.navAutoClearOnArrival == true end,
            setFunc = function(value) FR.savedVars.settings.navAutoClearOnArrival = (value == true) end,
            default = false,
        },
        {
            type = "checkbox",
            name = "Auto-Learn 3D Wayfinder Corridors",
            tooltip = "Passively records clean walking routes between hub wayshrines/houses and guild traders to improve 3D breadcrumb paths.",
            getFunc = function() return FR.savedVars.settings.navCorridorAutoLearn ~= false end,
            setFunc = function(value) FR.savedVars.settings.navCorridorAutoLearn = (value == true) end,
            default = true,
        },
        {
            type = "header",
            name = "Ground Recon & Scouting",
        },
        {
            type = "description",
            text = "Visiting any Guild Trader in Tamriel automatically records the holding guild and coordinates, grounding Redfur Relay with authoritative in-game truth.",
        },
        {
            type = "checkbox",
            name = "Auto-Sweep Kiosks on Weekly Reset",
            tooltip = "Automatically launches a polite Tamriel kiosk sweep shortly after Tuesday trader flip to detect open stalls and updated guild holdings.",
            getFunc = function() return FR.savedVars.settings.autoSweepKiosksOnReset ~= false end,
            setFunc = function(value) FR.savedVars.settings.autoSweepKiosksOnReset = (value == true) end,
            default = true,
        },
        {
            type = "checkbox",
            name = "Background Kiosk Guild Probes",
            tooltip = "Allow gentle background Guild ID probing during recon speedruns to clear verified stalls without physically visiting each trader.",
            getFunc = function() return FR.savedVars.settings.autoTrickleKioskProbes ~= false end,
            setFunc = function(value) FR.savedVars.settings.autoTrickleKioskProbes = (value == true) end,
            default = true,
        },
        {
            type = "button",
            name = "View Scouted Kiosks",
            tooltip = "Display all in-person verified kiosks in chat.",
            func = function()
                FR:HandleSlashCommand("scout chat")
            end,
            width = "half",
        },
        {
            type = "button",
            name = "Check Relay Status",
            tooltip = "Inspect current sales tally, kiosks scouted, and active listeners.",
            func = function()
                FR:HandleSlashCommand("status")
            end,
            width = "half",
        },
        {
            type = "button",
            name = "View Kiosk Bids Ledger",
            tooltip = "Display all recorded bids, winning stalls, and refunds in chat.",
            func = function()
                FR:HandleSlashCommand("bids chat")
            end,
            width = "full",
        },
    }

    -- Staff Management Tools (only visible to officers/GM)
    if FR:IsPlayerOfficerInAnyGuild() then
        table.insert(optionsData, {
            type = "header",
            name = "Staff Management Tools",
        })
        table.insert(optionsData, {
            type = "checkbox",
            name = "Auto Roster Snapshot on Login",
            tooltip = "Automatically snapshot guild rosters 10 seconds after logging in.",
            getFunc = function() return FR.savedVars.settings.autoRosterSnapshotOnLogin end,
            setFunc = function(value) FR.savedVars.settings.autoRosterSnapshotOnLogin = value end,
            default = true,
        })
        table.insert(optionsData, {
            type = "button",
            name = "Audit Inactives (Selected Guild, 14d)",
            tooltip = "Scan members inactive > 14 days in the currently selected guild (defaults to Guild 1) and print summary for Discord purge.",
            func = function()
                local idx = (FR.selectedGuildIndex and FR.selectedGuildIndex >= 1) and FR.selectedGuildIndex or (FR.lastSingleGuildIndex or 1)
                FR:AuditInactives(idx, 14)
            end,
            width = "half",
        })
        table.insert(optionsData, {
            type = "button",
            name = "Audit Bank Dues (Selected Guild, 7d)",
            tooltip = "Aggregate weekly gold deposits for raffle tickets and dues in the currently selected guild (defaults to Guild 1).",
            func = function()
                local idx = (FR.selectedGuildIndex and FR.selectedGuildIndex >= 1) and FR.selectedGuildIndex or (FR.lastSingleGuildIndex or 1)
                FR:AuditBankDues(idx, 7)
            end,
            width = "half",
        })
        table.insert(optionsData, {
            type = "button",
            name = "Snapshot Rosters Now",
            tooltip = "Capture current member list, ranks, and notes for all guilds.",
            func = function()
                local count = FR:TakeRosterSnapshot()
                FR.PrintChat(string.format("Snapped roster for %d guild(s).", count))
            end,
            width = "full",
        })
        table.insert(optionsData, {
            type = "button",
            name = "Open MotD Raffle Manager",
            tooltip = "Open the visual MotD editor with live character limit counter, raffle metrics, and template insertion.",
            func = function()
                if FR.ToggleMotDUI then
                    FR:ToggleMotDUI(true)
                end
            end,
            width = "full",
        })
        table.insert(optionsData, {
            type = "button",
            name = "Preview MotD Raffle (Selected Guild)",
            tooltip = "Preview updated raffle pot, tickets, entrants, and entries in chat without saving for the currently selected guild.",
            func = function()
                if FR.UpdateGuildMotDRaffle then
                    local idx = (FR.selectedGuildIndex and FR.selectedGuildIndex >= 1) and FR.selectedGuildIndex or (FR.lastSingleGuildIndex or 1)
                    FR:UpdateGuildMotDRaffle(idx, true, 7)
                end
            end,
            width = "half",
        })
        table.insert(optionsData, {
            type = "button",
            name = "Push MotD Raffle (Selected Guild)",
            tooltip = "Surgically update the in-game Message of the Day with fresh raffle data from bank deposits for the currently selected guild.",
            isDangerous = true,
            warning = "Opens a confirmation prompt before overwriting the live Guild Message of the Day.",
            func = function()
                if FR.UpdateGuildMotDRaffle then
                    local idx = (FR.selectedGuildIndex and FR.selectedGuildIndex >= 1) and FR.selectedGuildIndex or (FR.lastSingleGuildIndex or 1)
                    FR:UpdateGuildMotDRaffle(idx, false, 7, nil, true)
                end
            end,
            width = "half",
        })
        table.insert(optionsData, {
            type = "header",
            name = "Raffle Mail Payout Assistant",
        })
        table.insert(optionsData, {
            type = "checkbox",
            name = "Auto-Show on Mail Compose",
            tooltip = "Automatically open the Raffle Payout Assistant whenever you compose a mail in the mailbox.",
            getFunc = function()
                if FR.savedVars and FR.savedVars.settings and FR.savedVars.settings.raffleMail then
                    return FR.savedVars.settings.raffleMail.autoShowOnMail ~= false
                end
                return true
            end,
            setFunc = function(value)
                if not FR.savedVars.settings.raffleMail then FR.savedVars.settings.raffleMail = {} end
                FR.savedVars.settings.raffleMail.autoShowOnMail = value
            end,
            default = true,
        })
        table.insert(optionsData, {
            type = "checkbox",
            name = "Only Auto-Show if Pending Payouts Exist",
            tooltip = "When enabled, the Raffle Assistant only opens automatically if there are unpaid winners in the active ledger. Once all winners are marked [PAID], regular mail opens unobstructed.",
            getFunc = function()
                if FR.savedVars and FR.savedVars.settings and FR.savedVars.settings.raffleMail then
                    return FR.savedVars.settings.raffleMail.onlyShowIfPending ~= false
                end
                return true
            end,
            setFunc = function(value)
                if not FR.savedVars.settings.raffleMail then FR.savedVars.settings.raffleMail = {} end
                FR.savedVars.settings.raffleMail.onlyShowIfPending = value
            end,
            disabled = function()
                return FR.savedVars and FR.savedVars.settings and FR.savedVars.settings.raffleMail and FR.savedVars.settings.raffleMail.autoShowOnMail == false
            end,
            default = true,
        })
        table.insert(optionsData, {
            type = "button",
            name = "Open Raffle Mail Assistant",
            tooltip = "Open the Raffle Mail Assistant docking window to view winners and auto-fill payout mails.",
            func = function()
                if FR.ToggleRaffleMailUI then
                    FR:ToggleRaffleMailUI(true)
                end
            end,
            width = "full",
        })
    end -- Staff tools rank gate

    table.insert(optionsData, {
        type = "header",
        name = "Guild Trader Sales Tracking",
    })
    table.insert(optionsData, {
        type = "description",
        text = "Fissal monitors your guild store sales using LibHistoire. Guilds that do not have a Trading House unlocked (less than 50 members) are automatically excluded to prevent request lockouts.",
    })

    local numGuilds = GetNumGuilds()
    for i = 1, numGuilds do
        local guildId = GetGuildId(i)
        local guildName = GetGuildName(guildId)
        if not guildName or guildName == "" then guildName = "Guild " .. tostring(i) end
        local hasTrader = DoesGuildHavePrivilege and DoesGuildHavePrivilege(guildId, GUILD_PRIVILEGE_TRADING_HOUSE)

        local traderStatus
        if hasTrader then
            traderStatus = "|c00FF00(Store Active)|r"
        else
            traderStatus = "|c888888(No Trading House - Skipped)|r"
        end

        table.insert(optionsData, {
            type = "checkbox",
            name = string.format("%s %s", guildName, traderStatus),
            tooltip = string.format("Enable or disable trader sales tracking for %s.", guildName),
            getFunc = function()
                if FR.savedVars and FR.savedVars.settings and FR.savedVars.settings.traderGuilds then
                    local val = FR.savedVars.settings.traderGuilds[guildId]
                    if val ~= nil then return val end
                end
                return hasTrader and true or false
            end,
            setFunc = function(value)
                if not FR.savedVars.settings.traderGuilds then
                    FR.savedVars.settings.traderGuilds = {}
                end
                FR.savedVars.settings.traderGuilds[guildId] = value
                if FR.SetupProcessors then FR:SetupProcessors() end
                if FR.UpdateHUD then FR:UpdateHUD() end
            end,
            disabled = function()
                return not (DoesGuildHavePrivilege and DoesGuildHavePrivilege(guildId, GUILD_PRIVILEGE_TRADING_HOUSE))
            end,
            default = hasTrader and true or false,
        })
    end

    table.insert(optionsData, {
        type = "header",
        name = "Guild Bank Deposit Tracking",
    })
    table.insert(optionsData, {
        type = "description",
        text = "Fissal verifies rank permissions before requesting guild bank deposits and bids. Guilds where you do not have permission to view bank gold are automatically skipped to prevent request stalls and queue lockouts.",
    })

    numGuilds = GetNumGuilds()
    for i = 1, numGuilds do
        local guildId = GetGuildId(i)
        local guildName = GetGuildName(guildId)
        if not guildName or guildName == "" then guildName = "Guild " .. tostring(i) end
        local hasPrivilege = DoesGuildHavePrivilege and DoesGuildHavePrivilege(guildId, GUILD_PRIVILEGE_BANK_DEPOSIT)
        local hasPermission = DoesPlayerHaveGuildPermission and GUILD_PERMISSION_BANK_VIEW_GOLD and DoesPlayerHaveGuildPermission(guildId, GUILD_PERMISSION_BANK_VIEW_GOLD)
        local isGM = IsPlayerGuildMaster and IsPlayerGuildMaster(guildId)

        local permStatus
        if isGM then
            permStatus = "|c00FF00(Guild Master)|r"
        elseif hasPermission then
            permStatus = "|c00FF00(Permission Granted)|r"
        elseif not hasPrivilege then
            permStatus = "|c888888(No Guild Bank)|r"
        else
            permStatus = "|cFF5555(No Permission - Skipped)|r"
        end

        table.insert(optionsData, {
            type = "checkbox",
            name = string.format("%s %s", guildName, permStatus),
            tooltip = string.format("Enable or disable bank deposit tracking for %s. When enabled, Fissal requires 'View Guild Bank Gold' permission.", guildName),
            getFunc = function()
                if FR.savedVars and FR.savedVars.settings and FR.savedVars.settings.bankGuilds then
                    local val = FR.savedVars.settings.bankGuilds[guildId]
                    if val ~= nil then return val end
                end
                return (isGM or hasPermission) and true or false
            end,
            setFunc = function(value)
                if not FR.savedVars.settings.bankGuilds then
                    FR.savedVars.settings.bankGuilds = {}
                end
                FR.savedVars.settings.bankGuilds[guildId] = value
                if FR.SetupProcessors then FR:SetupProcessors() end
                if FR.UpdateHUD then FR:UpdateHUD() end
            end,
            disabled = function()
                local livePriv = DoesGuildHavePrivilege and DoesGuildHavePrivilege(guildId, GUILD_PRIVILEGE_BANK_DEPOSIT)
                local livePerm = DoesPlayerHaveGuildPermission and GUILD_PERMISSION_BANK_VIEW_GOLD and DoesPlayerHaveGuildPermission(guildId, GUILD_PERMISSION_BANK_VIEW_GOLD)
                local liveGM = IsPlayerGuildMaster and IsPlayerGuildMaster(guildId)
                return not (liveGM or (livePriv and livePerm))
            end,
            default = (isGM or hasPermission) and true or false,
        })
    end

    table.insert(optionsData, {
        type = "header",
        name = "Guild Roster History Tracking",
    })
    table.insert(optionsData, {
        type = "description",
        text = "Captures guild joins, leaves, kicks, invites, promotions, and demotions via LibHistoire (180-day ESO history) for RedfurBot analytics and exact Auto-Ranks probation dates. Enabled by default for Redfur guilds at lower priority than Sales & Bank Gold so trader/raffle sync always goes first.",
    })

    numGuilds = GetNumGuilds()
    for i = 1, numGuilds do
        local guildId = GetGuildId(i)
        local guildName = GetGuildName(guildId)
        if not guildName or guildName == "" then guildName = "Guild " .. tostring(i) end
        local isRedfur = FR.IsRedfurGuild and FR:IsRedfurGuild(guildId) or false
        local rosterTag = isRedfur and "|cFFD700(Redfur Default)|r" or "|c888888(Optional)|r"

        table.insert(optionsData, {
            type = "checkbox",
            name = string.format("%s %s", guildName, rosterTag),
            tooltip = string.format("Enable or disable LibHistoire Roster history syncing (joins/leaves/kicks/promotes/demotes) for %s.", guildName),
            getFunc = function()
                if FR.savedVars and FR.savedVars.settings and FR.savedVars.settings.rosterGuilds then
                    local val = FR.savedVars.settings.rosterGuilds[guildId]
                    if val ~= nil then return val end
                end
                return isRedfur
            end,
            setFunc = function(value)
                if not FR.savedVars.settings.rosterGuilds then
                    FR.savedVars.settings.rosterGuilds = {}
                end
                FR.savedVars.settings.rosterGuilds[guildId] = value
                if FR.SetupProcessors then FR:SetupProcessors() end
                if FR.UpdateHUD then FR:UpdateHUD() end
                if FR.UpdateHistorySyncDock then FR:UpdateHistorySyncDock() end
            end,
            default = isRedfur,
        })
    end

    self.settingsPanel = LAM:RegisterAddonPanel("FissalRelay_Options", panelData)
    LAM:RegisterOptionControls("FissalRelay_Options", optionsData)
end

--[[ =========================================================================
     INITIALIZATION
========================================================================= ]]--

local function OnPlayerActivated()
    EVENT_MANAGER:UnregisterForEvent("FissalRelay_UI", EVENT_PLAYER_ACTIVATED)
    FR:CreateSettingsMenu()
    FR:CreateHUD()
    FR:CreateBumperUI()
    if FR.CreateHistorySyncDock then
        FR:CreateHistorySyncDock()
    end
    if FR.CreateConsoleUI then
        FR:CreateConsoleUI()
    end
end

EVENT_MANAGER:RegisterForEvent("FissalRelay_UI", EVENT_PLAYER_ACTIVATED, OnPlayerActivated)
