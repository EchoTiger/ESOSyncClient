--[[
    FissalRelay_AutoWelcome.lua
    Auto-Welcome Recruit Engine & Letter Studio Modal for Fissal Relay Prime
    Crafted by Echo & Fissal for Fissal Relay and the Redfur Guilds.

    Extracted from FissalRelay_Ranks.lua to keep rank evaluation and recruit onboarding
    modular while preserving every FR:* method signature and SavedVariables key (autoWelcome).
]]--

FissalRelay = FissalRelay or {}
local FR = FissalRelay

--[[ =========================================================================
     AUTOWELCOME HASHING, OFFICIAL RECONCILIATION HELPERS & STATE
========================================================================= ]]--

function FR:HashWelcomeHandle(displayName)
    local bare = string.gsub(string.lower(tostring(displayName or "")), "^@", "")
    if bare == "" then return "" end
    local h1 = 5381
    local h2 = 166136243
    for i = 1, #bare do
        local b = string.byte(bare, i)
        h1 = (h1 * 33 + b) % 1000000007
        h2 = (h2 * 131 + b) % 1000000009
    end
    return string.format("h_%d_%d", h1, h2)
end

function FR:IsOfficialWelcomed(guildId, displayName)
    if not guildId or not displayName then return false end
    local lower = string.lower(tostring(displayName))
    local bare = string.gsub(lower, "^@", "")
    local hashed = self:HashWelcomeHandle(bare)
    local memMap = self._officialWelcomedByGuild and self._officialWelcomedByGuild[guildId]
    if memMap and (memMap[hashed] or memMap[lower] or memMap[bare] or memMap["@" .. bare]) then
        return true
    end
    local gKey = self.GetGuildKey and self:GetGuildKey(guildId)
    local rawMap = gKey and FR.OfficialStaffConfig and FR.OfficialStaffConfig.autoWelcome
        and FR.OfficialStaffConfig.autoWelcome.welcomed and FR.OfficialStaffConfig.autoWelcome.welcomed[gKey]
    if type(rawMap) == "table" and (rawMap[hashed] or rawMap[lower] or rawMap["@" .. bare] or rawMap[bare]) then
        return true
    end
    return false
end

function FR:EnsureAutoWelcomeState()
    if not self.savedVars then return end
    if not self.savedVars.autoWelcome then
        self.savedVars.autoWelcome = {
            welcomed = {},
            pending = {},
            guildSettings = {},
            autoSendWhenMailOpen = false,
            initialized = false,
            mailDelay = 3200,
        }
    end
    local aw = self.savedVars.autoWelcome
    if aw.welcomed == nil then aw.welcomed = {} end
    if aw.pending == nil then aw.pending = {} end
    if aw.guildSettings == nil then aw.guildSettings = {} end
    if aw.autoSendWhenMailOpen == nil then aw.autoSendWhenMailOpen = false end
    if aw.mailDelay == nil or (tonumber(aw.mailDelay) or 0) < 3200 then aw.mailDelay = 3200 end
end

function FR:GetAutoWelcomePendingCount(guildId)
    if not self.savedVars or not self.savedVars.autoWelcome then return 0 end
    local aw = self.savedVars.autoWelcome
    if not aw.pending or not aw.pending[guildId] then return 0 end
    local count = 0
    for _ in pairs(aw.pending[guildId]) do
        count = count + 1
    end
    return count
end

function FR:UpdateAutoWelcomeButtonBadge()
    if not self.autoRanksWelcomeBtn then return end
    local gIdx = self.selectedGuildIndex
    if gIdx == nil then gIdx = 1 end

    local count = 0
    if gIdx == 0 then
        local redfurGuilds = self.GetRedfurGuilds and self:GetRedfurGuilds() or {}
        for _, g in ipairs(redfurGuilds) do
            if self:CanAutoWelcomeInGuild(g.guildId) then
                count = count + self:GetAutoWelcomePendingCount(g.guildId)
            end
        end
    else
        local guildId = self:ResolveGuildId(gIdx)
        count = self:CanAutoWelcomeInGuild(guildId) and self:GetAutoWelcomePendingCount(guildId) or 0
    end

    if count > 0 then
        self.autoRanksWelcomeBtn:SetText(string.format(gIdx == 0 and "Welcome All (%d)" or "Welcome (%d)", count))
        self:UpdateTactileTheme(self.autoRanksWelcomeBtn, {
            normalBg = { 0.16, 0.10, 0.04, 0.90 },
            hoverBg = { 0.24, 0.15, 0.06, 0.98 },
            normalEdge = { 0.90, 0.60, 0.15, 0.90 },
            hoverEdge = { 1.00, 0.80, 0.20, 1.00 },
            normalTextColor = { 1, 0.85, 0.20, 1 },
        })
    else
        self.autoRanksWelcomeBtn:SetText("Auto-Welcome")
        self:UpdateTactileTheme(self.autoRanksWelcomeBtn, {
            normalBg = { 0.08, 0.08, 0.12, 0.85 },
            hoverBg = { 0.12, 0.18, 0.22, 0.95 },
            normalEdge = { 0.30, 0.30, 0.35, 0.65 },
            hoverEdge = { 0, 0.85, 0.75, 1.0 },
            normalTextColor = { 0.7, 0.8, 0.85, 1 },
        })
    end
end

function FR:CanAutoWelcomeInGuild(guildId)
    if not guildId or guildId == 0 then return false end
    local aw = self.savedVars and self.savedVars.autoWelcome
    local gCfg = aw and aw.guildSettings and aw.guildSettings[guildId]
    if not (gCfg and gCfg.enabled) then
        return false
    end
    if self.IsPlayerRedfurOfficer then
        return self:IsPlayerRedfurOfficer(guildId) == true
    end
    local isOfficer = (IsPlayerGuildMaster and IsPlayerGuildMaster(guildId))
        or (DoesPlayerHaveGuildPermission and (
            (GUILD_PERMISSION_SET_MOTD and DoesPlayerHaveGuildPermission(guildId, GUILD_PERMISSION_SET_MOTD))
            or (GUILD_PERMISSION_PROMOTE and DoesPlayerHaveGuildPermission(guildId, GUILD_PERMISSION_PROMOTE))
            or (GUILD_PERMISSION_REMOVE and DoesPlayerHaveGuildPermission(guildId, GUILD_PERMISSION_REMOVE))
        ))
    return isOfficer == true
end

function FR:InterpolateWelcomeLetter(template, guildId, memberName)
    if not template or template == "" then return "" end
    local guildName = GetGuildName(guildId) or "our guild"
    local kiosk = "Guild Kiosk"
    local kName = GetGuildOwnedKioskInfo and GetGuildOwnedKioskInfo(guildId) or nil
    if kName and kName ~= "" then
        kiosk = kName
    end

    local rafflePot = "N/A"
    local isRaffleGuild = FR.IsRaffleGuildSafe(guildId)
    if isRaffleGuild then
        rafflePot = "Active"
        if self.CalculateRaffleMetrics then
            local metrics = self:CalculateRaffleMetrics(guildId, 7, 1000)
            if metrics and (tonumber(metrics.totalGold) or 0) > 0 then
                rafflePot = FR.FormatGold(metrics.totalGold)
            end
        end
    end

    local discord = "discord.gg/redfur"
    if self.savedVars and self.savedVars.settings and self.savedVars.settings.discordLink then
        discord = self.savedVars.settings.discordLink
    end

    local function SafeSub(str, pat, val)
        local rep = tostring(val or "")
        return string.gsub(str, pat, function() return rep end)
    end

    local text = template
    text = SafeSub(text, "{name}", memberName or "@Recruit")
    text = SafeSub(text, "{guild_name}", guildName)
    text = SafeSub(text, "{kiosk}", kiosk)
    text = SafeSub(text, "{kiosk_location}", kiosk)
    text = SafeSub(text, "{raffle_pot}", rafflePot)
    text = SafeSub(text, "{discord}", discord)
    return text
end

--[[ =========================================================================
     AUTOWELCOME DRAWER UI
========================================================================= ]]--

function FR:BuildAutoWelcomeDrawer(parent)
    local wm = WINDOW_MANAGER
    local drawer = wm:CreateControl("$(parent)_WelcomeDrawer", parent, CT_CONTROL)
    drawer:SetAnchor(TOPLEFT, parent, TOPLEFT, 4, 4)
    drawer:SetAnchor(BOTTOMRIGHT, parent, BOTTOMRIGHT, -4, -4)
    drawer:SetMouseEnabled(true)
    drawer:SetHandler("OnMouseWheel", function() end)
    drawer:SetHidden(true)
    self.autoWelcomeDrawer = drawer

    -- Dedicated opaque plate guaranteeing zero label or texture bleed-through
    local bg = wm:CreateControl("$(parent)_Bg", drawer, CT_BACKDROP)
    bg:SetAnchorFill()
    bg:SetCenterColor(0.04, 0.04, 0.07, 1.0)
    bg:SetEdgeColor(0.0, 0.85, 0.75, 0.95)
    bg:SetEdgeTexture("", 8, 1, 0)
    bg:SetDrawLayer(DL_BACKGROUND)
    bg:SetDrawLevel(0)

    local defBg = wm:CreateControlFromVirtual("$(parent)_DefBg", drawer, "ZO_DefaultBackdrop")
    defBg:SetAnchorFill()
    defBg:SetAlpha(1.0)
    defBg:SetDrawLayer(DL_BACKGROUND)
    defBg:SetDrawLevel(1)

    local munge = wm:CreateControl("$(parent)_Munge", drawer, CT_TEXTURE)
    munge:SetAnchorFill()
    munge:SetTexture("EsoUI/Art/Performance/StatusMeterMunge.dds")
    munge:SetColor(0.05, 0.04, 0.08, 0.98)
    munge:SetDrawLayer(DL_BACKGROUND)
    munge:SetDrawLevel(2)

    -- Title & Subtitle
    local titleLbl = wm:CreateControl("$(parent)_Title", drawer, CT_LABEL)
    titleLbl:SetAnchor(TOPLEFT, drawer, TOPLEFT, 16, 12)
    titleLbl:SetFont("ZoFontGameBold")
    titleLbl:SetText("|cFF9900AUTO-WELCOME RECRUIT ENGINE|r | |c00FFCCOnboarding & Letter Studio|r")

    local subLbl = wm:CreateControl("$(parent)_Subtitle", drawer, CT_LABEL)
    subLbl:SetAnchor(TOPLEFT, titleLbl, BOTTOMLEFT, 0, 4)
    subLbl:SetFont("ZoFontGameSmall")
    subLbl:SetText("|cAAAAAAMonitor newly joined recruits, customize onboarding letters, and dispatch welcome mails.|r")

    local closeBtn = wm:CreateControl("$(parent)_CloseBtn", drawer, CT_BUTTON)
    closeBtn:SetAnchor(TOPRIGHT, drawer, TOPRIGHT, -12, 10)
    closeBtn:SetDimensions(28, 22)
    closeBtn:SetFont("ZoFontGameBold")
    closeBtn:SetText("X")
    self:StyleTactileButton(closeBtn, {
        normalBg = { 0.15, 0.05, 0.05, 0.85 },
        hoverBg = { 0.30, 0.08, 0.08, 0.95 },
        normalEdge = { 0.60, 0.20, 0.20, 0.80 },
        hoverEdge = { 1.00, 0.30, 0.30, 1.00 },
        normalTextColor = { 1, 0.5, 0.5, 1 },
        hoverTextColor = { 1, 0.8, 0.8, 1 },
        tooltipTitle = "Close AutoWelcome Studio",
    })
    closeBtn:SetHandler("OnClicked", function()
        self:CloseAutoWelcomeDrawer()
    end)

    -- LEFT COLUMN: Pending Recruits List (Width 360)
    local leftCol = wm:CreateControl("$(parent)_LeftCol", drawer, CT_CONTROL)
    leftCol:SetAnchor(TOPLEFT, drawer, TOPLEFT, 14, 52)
    leftCol:SetDimensions(360, 400)

    local pendingHdr = wm:CreateControl("$(parent)_PendingHdr", leftCol, CT_LABEL)
    pendingHdr:SetAnchor(TOPLEFT, leftCol, TOPLEFT, 0, 0)
    pendingHdr:SetFont("ZoFontGameBold")
    pendingHdr:SetText("Pending Recruits (0)")
    self.autoWelcomePendingHdr = pendingHdr

    local pendNextBtn = wm:CreateControl("$(parent)_PendNext", leftCol, CT_BUTTON)
    pendNextBtn:SetAnchor(TOPRIGHT, leftCol, TOPRIGHT, 0, -2)
    pendNextBtn:SetDimensions(22, 20)
    pendNextBtn:SetFont("ZoFontGameBold")
    pendNextBtn:SetText(">")
    self:StyleTactileButton(pendNextBtn, { normalBg = { 0.08, 0.08, 0.12, 0.85 } })
    pendNextBtn:SetHandler("OnClicked", function()
        self.autoWelcomePendingPage = (self.autoWelcomePendingPage or 1) + 1
        self:RefreshAutoWelcomeDrawer()
    end)
    self.autoWelcomePendNextBtn = pendNextBtn

    local pendPageLbl = wm:CreateControl("$(parent)_PendPageLbl", leftCol, CT_LABEL)
    pendPageLbl:SetAnchor(RIGHT, pendNextBtn, LEFT, -4, 0)
    pendPageLbl:SetFont("ZoFontGameSmall")
    pendPageLbl:SetColor(0.7, 0.7, 0.7, 1)
    pendPageLbl:SetText("1/1")
    self.autoWelcomePendPageLbl = pendPageLbl

    local pendPrevBtn = wm:CreateControl("$(parent)_PendPrev", leftCol, CT_BUTTON)
    pendPrevBtn:SetAnchor(RIGHT, pendPageLbl, LEFT, -4, 0)
    pendPrevBtn:SetDimensions(22, 20)
    pendPrevBtn:SetFont("ZoFontGameBold")
    pendPrevBtn:SetText("<")
    self:StyleTactileButton(pendPrevBtn, { normalBg = { 0.08, 0.08, 0.12, 0.85 } })
    pendPrevBtn:SetHandler("OnClicked", function()
        self.autoWelcomePendingPage = math.max(1, (self.autoWelcomePendingPage or 1) - 1)
        self:RefreshAutoWelcomeDrawer()
    end)
    self.autoWelcomePendPrevBtn = pendPrevBtn

    -- Recruits List Box
    local listCard = wm:CreateControl("$(parent)_ListCard", leftCol, CT_BACKDROP)
    listCard:SetAnchor(TOPLEFT, pendingHdr, BOTTOMLEFT, 0, 6)
    listCard:SetDimensions(360, 310)
    listCard:SetCenterColor(0.03, 0.03, 0.05, 0.85)
    listCard:SetEdgeColor(0.25, 0.25, 0.30, 0.50)
    listCard:SetEdgeTexture("", 8, 1, 0)

    self.autoWelcomeRecruitRows = {}
    local RECRUIT_ROWS = 9
    for i = 1, RECRUIT_ROWS do
        local r = wm:CreateControl("$(parent)_R_" .. i, listCard, CT_BACKDROP)
        r:SetAnchor(TOPLEFT, listCard, TOPLEFT, 6, 6 + (i - 1) * 33)
        r:SetAnchor(TOPRIGHT, listCard, TOPRIGHT, -6, 6 + (i - 1) * 33)
        r:SetHeight(30)
        r:SetCenterColor(0.05, 0.05, 0.08, 0.60)
        r:SetEdgeColor(0.20, 0.18, 0.25, 0.40)
        r:SetEdgeTexture("", 8, 1, 0)

        local nameLbl = wm:CreateControl("$(parent)_Name", r, CT_LABEL)
        nameLbl:SetAnchor(LEFT, r, LEFT, 8, 0)
        nameLbl:SetDimensions(220, 20)
        nameLbl:SetFont("ZoFontGameMedium")
        nameLbl:SetMaxLineCount(1)
        nameLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
        nameLbl:SetText("@Recruit")
        r.nameLbl = nameLbl

        local statusLbl = wm:CreateControl("$(parent)_Status", r, CT_LABEL)
        statusLbl:SetAnchor(LEFT, nameLbl, RIGHT, 4, 0)
        statusLbl:SetDimensions(75, 20)
        statusLbl:SetFont("ZoFontGameSmall")
        statusLbl:SetText("|cFFD700Pending|r")
        r.statusLbl = statusLbl

        local delBtn = wm:CreateControl("$(parent)_DelBtn", r, CT_BUTTON)
        delBtn:SetAnchor(RIGHT, r, RIGHT, -6, 0)
        delBtn:SetDimensions(22, 20)
        delBtn:SetFont("ZoFontGameBold")
        delBtn:SetText("X")
        self:StyleTactileButton(delBtn, {
            normalBg = { 0.15, 0.05, 0.05, 0.80 },
            hoverBg = { 0.25, 0.08, 0.08, 0.95 },
            normalEdge = { 0.50, 0.20, 0.20, 0.70 },
            hoverEdge = { 0.90, 0.30, 0.30, 1.00 },
            normalTextColor = { 1, 0.5, 0.5, 1 },
            hoverTextColor = { 1, 0.8, 0.8, 1 },
            tooltipTitle = "Dismiss Recruit",
            tooltipText = "Mark this recruit as welcomed without sending mail.",
        })
        r.delBtn = delBtn

        self.autoWelcomeRecruitRows[i] = r
    end

    -- Left Column Bottom Buttons: Dispatch / Abort & Mark All Welcomed
    local dispatchBtn = wm:CreateControl("$(parent)_DispatchBtn", leftCol, CT_BUTTON)
    dispatchBtn:SetAnchor(TOPLEFT, listCard, BOTTOMLEFT, 0, 10)
    dispatchBtn:SetDimensions(175, 26)
    dispatchBtn:SetFont("ZoFontGameBold")
    dispatchBtn:SetText("Dispatch Welcomes")
    self:StyleTactileButton(dispatchBtn, {
        normalBg = { 0.18, 0.12, 0.04, 0.90 },
        hoverBg = { 0.26, 0.16, 0.06, 0.98 },
        normalEdge = { 0.90, 0.60, 0.15, 0.90 },
        hoverEdge = { 1.00, 0.80, 0.20, 1.00 },
        normalTextColor = { 1, 0.85, 0.20, 1 },
        hoverTextColor = { 1, 0.95, 0.50, 1 },
        tooltipTitle = "Dispatch Welcomes",
        tooltipText = "Sequentially send personalized welcome mails to pending recruits with safe >=3.2s pacing & breather pauses.",
    })
    dispatchBtn:SetHandler("OnClicked", function()
        local gId = (self.selectedGuildIndex == 0) and 0 or self:ResolveGuildId(self.selectedGuildIndex or 1)
        self:DispatchWelcomeMails(gId, false)
    end)
    self.autoWelcomeDispatchBtn = dispatchBtn

    local abortWelcomeBtn = wm:CreateControl("$(parent)_AbortBtn", leftCol, CT_BUTTON)
    abortWelcomeBtn:SetAnchor(TOPLEFT, listCard, BOTTOMLEFT, 0, 10)
    abortWelcomeBtn:SetDimensions(175, 26)
    abortWelcomeBtn:SetFont("ZoFontGameBold")
    abortWelcomeBtn:SetText("|cFF5555[STOP / ABORT]|r")
    abortWelcomeBtn:SetHidden(true)
    self:StyleTactileButton(abortWelcomeBtn, {
        normalBg = { 0.25, 0.05, 0.05, 0.95 },
        hoverBg = { 0.38, 0.08, 0.08, 1.00 },
        normalEdge = { 0.95, 0.25, 0.25, 1.00 },
        hoverEdge = { 1.00, 0.40, 0.40, 1.00 },
        normalTextColor = { 1, 0.4, 0.4, 1 },
        hoverTextColor = { 1, 1, 1, 1 },
        tooltipTitle = "Abort Welcome Dispatch",
        tooltipText = "Immediately halt active welcome mail dispatching. Remaining recruits stay queued.",
    })
    abortWelcomeBtn:SetHandler("OnClicked", function()
        self:AbortWelcomeDispatch()
    end)
    self.autoWelcomeAbortBtn = abortWelcomeBtn

    local markAllBtn = wm:CreateControl("$(parent)_MarkAllBtn", leftCol, CT_BUTTON)
    markAllBtn:SetAnchor(TOPLEFT, dispatchBtn, TOPRIGHT, 10, 0)
    markAllBtn:SetDimensions(175, 26)
    markAllBtn:SetFont("ZoFontGameBold")
    markAllBtn:SetText("Mark All Welcomed")
    self:StyleTactileButton(markAllBtn, {
        normalBg = { 0.04, 0.14, 0.10, 0.85 },
        hoverBg = { 0.06, 0.20, 0.14, 0.95 },
        normalEdge = { 0.20, 0.70, 0.35, 0.80 },
        hoverEdge = { 0.30, 1.00, 0.50, 1.00 },
        normalTextColor = { 0.3, 1, 0.5, 1 },
        hoverTextColor = { 0.6, 1, 0.7, 1 },
        tooltipTitle = "Mark All Welcomed",
        tooltipText = "Clear all pending recruits and mark them as welcomed (prevents mailing existing roster).",
    })
    markAllBtn:SetHandler("OnClicked", function()
        local gId = (self.selectedGuildIndex == 0) and 0 or self:ResolveGuildId(self.selectedGuildIndex or 1)
        self:MarkAllCurrentWelcomed(gId)
    end)
    self.autoWelcomeMarkAllBtn = markAllBtn

    local welcomeStatLbl = wm:CreateControl("$(parent)_StatLbl", leftCol, CT_LABEL)
    welcomeStatLbl:SetAnchor(TOPLEFT, dispatchBtn, BOTTOMLEFT, 2, 8)
    welcomeStatLbl:SetFont("ZoFontGameSmall")
    welcomeStatLbl:SetText("Status: Ready")
    self.autoWelcomeStatusLbl = welcomeStatLbl

    -- RIGHT COLUMN: Welcome Letter Template Editor (Width 450)
    local rightCol = wm:CreateControl("$(parent)_RightCol", drawer, CT_CONTROL)
    rightCol:SetAnchor(TOPLEFT, leftCol, TOPRIGHT, 20, 0)
    rightCol:SetAnchor(BOTTOMRIGHT, drawer, BOTTOMRIGHT, -14, -10)

    local editorHdr = wm:CreateControl("$(parent)_EditorHdr", rightCol, CT_LABEL)
    editorHdr:SetAnchor(TOPLEFT, rightCol, TOPLEFT, 0, 0)
    editorHdr:SetFont("ZoFontGameBold")
    editorHdr:SetText("Welcome Letter Template")
    self.autoWelcomeEditorHdr = editorHdr

    -- Quick Guild Switcher Pills for Welcome Letter Template (Post / Dealers / Caravan)
    self.autoWelcomeGuildBtns = {}
    local awPillSpecs = {
        { id = FR.REDFUR_POST_ID,    label = "Post" },
        { id = FR.REDFUR_DEALERS_ID, label = "Dealers" },
        { id = FR.REDFUR_CARAVAN_ID, label = "Caravan" },
    }
    local awPrevPill = nil
    for idx = #awPillSpecs, 1, -1 do
        local spec = awPillSpecs[idx]
        local pBtn = wm:CreateControl("$(parent)_AWPill_" .. spec.id, rightCol, CT_BUTTON)
        if not awPrevPill then
            pBtn:SetAnchor(TOPRIGHT, rightCol, TOPRIGHT, -4, -2)
        else
            pBtn:SetAnchor(RIGHT, awPrevPill, LEFT, -4, 0)
        end
        pBtn:SetDimensions(62, 20)
        pBtn:SetFont("ZoFontGameSmall")
        pBtn:SetText(spec.label)
        self:StyleTactileButton(pBtn, {
            normalBg = { 0.08, 0.08, 0.12, 0.85 },
            hoverBg = { 0.12, 0.18, 0.22, 0.95 },
            normalEdge = { 0.30, 0.30, 0.35, 0.65 },
            hoverEdge = { 0, 0.85, 0.75, 1.0 },
            tooltipTitle = "Edit Welcome Letter: " .. spec.label,
            tooltipText = "Switch the Welcome Letter studio to this Redfur guild. Changes synchronize across Redfur staff via the Fissal Relay.",
        })
        pBtn:SetHandler("OnClicked", function()
            self.welcomeDrawerGuildId = spec.id
            self:RefreshAutoWelcomeDrawer()
        end)
        self.autoWelcomeGuildBtns[spec.id] = pBtn
        awPrevPill = pBtn
    end

    -- Guild Enable Toggle
    local enableBtn = wm:CreateControl("$(parent)_EnableBtn", rightCol, CT_BUTTON)
    enableBtn:SetAnchor(TOPLEFT, editorHdr, BOTTOMLEFT, 0, 8)
    enableBtn:SetDimensions(215, 22)
    enableBtn:SetFont("ZoFontGameSmall")
    enableBtn:SetText("[X] Enable for Guild")
    self:StyleTactileButton(enableBtn, {
        normalBg = { 0.05, 0.12, 0.08, 0.85 },
        hoverBg = { 0.08, 0.18, 0.12, 0.95 },
        normalEdge = { 0.20, 0.75, 0.35, 0.80 },
        hoverEdge = { 0.30, 1.00, 0.50, 1.00 },
        normalTextColor = { 0.3, 1, 0.5, 1 },
    })
    enableBtn:SetHandler("OnClicked", function()
        local gId = self.welcomeDrawerGuildId or self:ResolveGuildId(self.selectedGuildIndex or 1)
        local aw = self.savedVars and self.savedVars.autoWelcome
        if aw then
            local nowTs = GetTimeStamp()
            local me = GetDisplayName() or "@Staff"
            aw.guildSettings[gId] = aw.guildSettings[gId] or {}
            local cur = aw.guildSettings[gId].enabled
            aw.guildSettings[gId].enabled = not cur
            aw.guildSettings[gId].guildName = GetGuildName(gId) or aw.guildSettings[gId].guildName
            aw.guildSettings[gId].updatedAt = nowTs
            aw.guildSettings[gId].updatedBy = me
            aw.updatedAt = nowTs
            aw.updatedBy = me
            if self.MarkSavedVarsDirty then
                self:MarkSavedVarsDirty("auto_welcome")
            end
            self:RefreshAutoWelcomeDrawer()
        end
    end)
    self.autoWelcomeEnableBtn = enableBtn

    -- Auto-Send When Mail Opens Toggle
    local autoSendBtn = wm:CreateControl("$(parent)_AutoSendBtn", rightCol, CT_BUTTON)
    autoSendBtn:SetAnchor(LEFT, enableBtn, RIGHT, 10, 0)
    autoSendBtn:SetDimensions(220, 22)
    autoSendBtn:SetFont("ZoFontGameSmall")
    autoSendBtn:SetText("[ ] Auto-Send on Mail Open")
    self:StyleTactileButton(autoSendBtn, {
        normalBg = { 0.08, 0.08, 0.12, 0.85 },
        hoverBg = { 0.12, 0.16, 0.22, 0.95 },
        normalEdge = { 0.30, 0.40, 0.55, 0.70 },
        hoverEdge = { 0.50, 0.70, 0.90, 1.00 },
        normalTextColor = { 0.7, 0.8, 0.9, 1 },
    })
    autoSendBtn:SetHandler("OnClicked", function()
        local aw = self.savedVars and self.savedVars.autoWelcome
        if aw then
            aw.autoSendWhenMailOpen = not aw.autoSendWhenMailOpen
            aw.updatedAt = GetTimeStamp()
            aw.updatedBy = GetDisplayName() or "@Staff"
            if self.MarkSavedVarsDirty then
                self:MarkSavedVarsDirty("auto_welcome")
            end
            self:RefreshAutoWelcomeDrawer()
        end
    end)
    self.autoWelcomeAutoSendBtn = autoSendBtn

    -- Subject Field (aligned to 512px width + live post-token UTF-8 byte counter)
    local subjLbl = wm:CreateControl("$(parent)_SubjLbl", rightCol, CT_LABEL)
    subjLbl:SetAnchor(TOPLEFT, enableBtn, BOTTOMLEFT, 0, 10)
    subjLbl:SetFont("ZoFontGameSmall")
    subjLbl:SetText("Mail Subject (Max 50 bytes):")

    local subjBg = wm:CreateControlFromVirtual("$(parent)_SubjBg", rightCol, "ZO_EditBackdrop")
    subjBg:SetAnchor(TOPLEFT, subjLbl, BOTTOMLEFT, 0, 4)
    subjBg:SetDimensions(512, 24)

    local subjGaugeLbl = wm:CreateControl("$(parent)_SubjGauge", rightCol, CT_LABEL)
    subjGaugeLbl:SetAnchor(BOTTOMRIGHT, subjBg, TOPRIGHT, 0, -2)
    subjGaugeLbl:SetDimensions(220, 18)
    subjGaugeLbl:SetMaxLineCount(1)
    subjGaugeLbl:SetHorizontalAlignment(TEXT_ALIGN_RIGHT)
    subjGaugeLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    subjGaugeLbl:SetFont("ZoFontGameSmall")
    subjGaugeLbl:SetText("|c59E08A0 / 50 bytes|r")
    self.autoWelcomeSubjGaugeLbl = subjGaugeLbl

    local subjBox = wm:CreateControlFromVirtual("$(parent)_SubjBox", subjBg, "ZO_DefaultEditForBackdrop")
    subjBox:SetAnchorFill()
    subjBox:SetFont("ZoFontGameSmall")
    subjBox:SetMaxInputChars(80)
    subjBox:SetHandler("OnTextChanged", function()
        if self.UpdateAutoWelcomeByteCounters then self:UpdateAutoWelcomeByteCounters() end
    end)
    self.autoWelcomeSubjBox = subjBox

    -- Body Field (aligned to 512px width + live post-token UTF-8 byte counter)
    local bodyLbl = wm:CreateControl("$(parent)_BodyLbl", rightCol, CT_LABEL)
    bodyLbl:SetAnchor(TOPLEFT, subjBg, BOTTOMLEFT, 0, 10)
    bodyLbl:SetFont("ZoFontGameSmall")
    bodyLbl:SetText("Mail Body (Max 700 bytes post-tokens):")

    local bodyBg = wm:CreateControlFromVirtual("$(parent)_BodyBg", rightCol, "ZO_EditBackdrop")
    bodyBg:SetAnchor(TOPLEFT, bodyLbl, BOTTOMLEFT, 0, 4)
    bodyBg:SetDimensions(512, 175)

    local bodyGaugeLbl = wm:CreateControl("$(parent)_BodyGauge", rightCol, CT_LABEL)
    bodyGaugeLbl:SetAnchor(BOTTOMRIGHT, bodyBg, TOPRIGHT, 0, -2)
    bodyGaugeLbl:SetDimensions(240, 18)
    bodyGaugeLbl:SetMaxLineCount(1)
    bodyGaugeLbl:SetHorizontalAlignment(TEXT_ALIGN_RIGHT)
    bodyGaugeLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    bodyGaugeLbl:SetFont("ZoFontGameSmall")
    bodyGaugeLbl:SetText("|c59E08A0 / 700 bytes|r")
    self.autoWelcomeBodyGaugeLbl = bodyGaugeLbl

    local bodyBox = wm:CreateControlFromVirtual("$(parent)_BodyBox", bodyBg, "ZO_DefaultEditForBackdrop")
    bodyBox:SetAnchorFill()
    bodyBox:SetFont("ZoFontGameSmall")
    bodyBox:SetMaxInputChars(900)
    bodyBox:SetMultiLine(true)
    bodyBox:SetHandler("OnTextChanged", function()
        if self.UpdateAutoWelcomeByteCounters then self:UpdateAutoWelcomeByteCounters() end
    end)
    self.autoWelcomeBodyBox = bodyBox

    -- Token Chips Row
    local tokenLbl = wm:CreateControl("$(parent)_TokenLbl", rightCol, CT_LABEL)
    tokenLbl:SetAnchor(TOPLEFT, bodyBg, BOTTOMLEFT, 0, 8)
    tokenLbl:SetFont("ZoFontGameSmall")
    tokenLbl:SetText("Insert Token Chips:")

    local tokens = {
        { id = "{name}", label = "{name}", tip = "Inserts the recruit's account name." },
        { id = "{guild_name}", label = "{guild_name}", tip = "Inserts the active guild name." },
        { id = "{kiosk}", label = "{kiosk}", tip = "Inserts the guild's current kiosk trader location." },
        { id = "{raffle_pot}", label = "{raffle_pot}", tip = "Inserts the active weekly raffle pot amount." },
        { id = "{discord}", label = "{discord}", tip = "Inserts the guild Discord invite link." },
    }
    local tX = 0
    for _, t in ipairs(tokens) do
        local tBtn = wm:CreateControl("$(parent)_T_" .. t.label, rightCol, CT_BUTTON)
        tBtn:SetAnchor(TOPLEFT, tokenLbl, BOTTOMLEFT, tX, 4)
        tBtn:SetDimensions(86, 20)
        tBtn:SetFont("ZoFontGameSmall")
        tBtn:SetText(t.label)
        self:StyleTactileButton(tBtn, {
            normalBg = { 0.10, 0.08, 0.14, 0.85 },
            hoverBg = { 0.16, 0.12, 0.22, 0.95 },
            normalEdge = { 0.50, 0.35, 0.70, 0.70 },
            hoverEdge = { 0.80, 0.50, 1.00, 1.00 },
            normalTextColor = { 0.8, 0.7, 1, 1 },
            tooltipTitle = "Insert Token: " .. t.id,
            tooltipText = t.tip,
        })
        tBtn:SetHandler("OnClicked", function()
            local cur = bodyBox:GetText() or ""
            bodyBox:SetText(cur .. " " .. t.id)
            bodyBox:TakeFocus()
            if self.UpdateAutoWelcomeByteCounters then self:UpdateAutoWelcomeByteCounters() end
        end)
        tX = tX + 94
    end

    -- Save Letter Button
    local saveBtn = wm:CreateControl("$(parent)_SaveBtn", rightCol, CT_BUTTON)
    saveBtn:SetAnchor(BOTTOMLEFT, rightCol, BOTTOMLEFT, 0, 0)
    saveBtn:SetDimensions(150, 24)
    saveBtn:SetFont("ZoFontGameBold")
    saveBtn:SetText("Save Letter Template")
    self:StyleTactileButton(saveBtn, {
        normalBg = { 0.04, 0.14, 0.14, 0.90 },
        hoverBg = { 0.06, 0.22, 0.20, 0.98 },
        normalEdge = { 0, 0.80, 0.70, 0.85 },
        hoverEdge = { 0, 1.00, 0.90, 1.00 },
        normalTextColor = { 0, 1, 0.85, 1 },
    })
    saveBtn:SetHandler("OnClicked", function()
        local gId = self.welcomeDrawerGuildId or self:ResolveGuildId(self.selectedGuildIndex or 1)
        local aw = self.savedVars and self.savedVars.autoWelcome
        if aw then
            local nowTs = GetTimeStamp()
            local me = GetDisplayName() or "@Staff"
            aw.guildSettings[gId] = aw.guildSettings[gId] or {}
            aw.guildSettings[gId].subject = subjBox:GetText() or ""
            aw.guildSettings[gId].message = bodyBox:GetText() or ""
            aw.guildSettings[gId].guildName = GetGuildName(gId) or aw.guildSettings[gId].guildName
            aw.guildSettings[gId].updatedAt = nowTs
            aw.guildSettings[gId].updatedBy = me
            aw.updatedAt = nowTs
            aw.updatedBy = me
            if self.MarkSavedVarsDirty then
                self:MarkSavedVarsDirty("auto_welcome")
            end
            self.PrintChat("|c59E08AAutoWelcome:|r Saved & queued welcome letter template for " .. (GetGuildName(gId) or "Guild") .. " (Staff Relay sync)")
        end
    end)
    self.autoWelcomeSaveBtn = saveBtn

    if self.ApplyPopupDrawOrder then
        self:ApplyPopupDrawOrder(drawer, DT_HIGH)
    end
end

function FR:OpenAutoWelcomeDrawer()
    if not self.autoWelcomeDrawer then return end
    if self.rankConfigDrawer and not self.rankConfigDrawer:IsHidden() then
        self:CloseRankConfigDrawer()
    end
    if self.selectedGuildIndex and self.selectedGuildIndex > 0 then
        self.welcomeDrawerGuildId = self:ResolveGuildId(self.selectedGuildIndex)
    elseif not self.welcomeDrawerGuildId then
        self.welcomeDrawerGuildId = self:ResolveGuildId(self.lastSingleGuildIndex or 1)
    end
    self:SetAutoRanksTableHidden(true)
    self:RefreshAutoWelcomeDrawer()
    self.autoWelcomeDrawer:SetHidden(false)
    if self.ApplyPopupDrawOrder then
        self:ApplyPopupDrawOrder(self.autoWelcomeDrawer, DT_HIGH)
    end
end

function FR:CloseAutoWelcomeDrawer()
    if not self.autoWelcomeDrawer then return end
    self.autoWelcomeDrawer:SetHidden(true)
    if not self.rankConfigDrawer or self.rankConfigDrawer:IsHidden() then
        self:SetAutoRanksTableHidden(false)
        self:RenderAutoRanksRows()
    end
end

function FR:ToggleAutoWelcomeDrawer()
    if not self.autoWelcomeDrawer then return end
    if self.autoWelcomeDrawer:IsHidden() then
        self:OpenAutoWelcomeDrawer()
    else
        self:CloseAutoWelcomeDrawer()
    end
end

function FR:RefreshAutoWelcomeDrawer()
    if not self.autoWelcomeDrawer then return end
    local editorGId = self.welcomeDrawerGuildId or self:ResolveGuildId(self.selectedGuildIndex or 1)
    if not editorGId or editorGId == 0 or (GetGuildName and (GetGuildName(editorGId) or "") == "") then
        editorGId = self:ResolveGuildId(self.lastSingleGuildIndex or 1)
    end
    self.welcomeDrawerGuildId = editorGId
    local gName = (editorGId and GetGuildName and GetGuildName(editorGId)) or ""
    if gName == "" then gName = "Guild" end
    local aw = self.savedVars and self.savedVars.autoWelcome

    if self.autoWelcomeEditorHdr then
        local scopeHint = (self.selectedGuildIndex == 0) and " |c888888(Per-Guild Template; queue shows All Redfur)|r" or ""
        self.autoWelcomeEditorHdr:SetText(string.format("Per-Guild Letter: |c00FFCC%s|r%s", gName, scopeHint))
    end

    if self.autoWelcomeGuildBtns then
        for pillGuildId, pBtn in pairs(self.autoWelcomeGuildBtns) do
            local isMember = (GetGuildName and (GetGuildName(pillGuildId) or "") ~= "")
            pBtn:SetHidden(not isMember)
            if isMember then
                local isSel = (pillGuildId == editorGId)
                self:UpdateTactileTheme(pBtn, {
                    normalBg = isSel and { 0.06, 0.22, 0.20, 0.95 } or { 0.08, 0.08, 0.12, 0.85 },
                    hoverBg = { 0.10, 0.26, 0.24, 1.00 },
                    normalEdge = isSel and { 0, 0.95, 0.85, 1.00 } or { 0.30, 0.30, 0.35, 0.65 },
                    normalTextColor = isSel and { 0, 1, 0.9, 1 } or { 0.7, 0.75, 0.8, 1 },
                })
            end
        end
    end

    local gCfg = aw and aw.guildSettings and aw.guildSettings[editorGId] or {}
    local isEnabled = gCfg.enabled == true
    if self.autoWelcomeEnableBtn then
        self.autoWelcomeEnableBtn:SetText(isEnabled and "|c59E08A[X] Enabled for Guild|r" or "|c888888[ ] Disabled for Guild|r")
    end

    if self.autoWelcomeAutoSendBtn and aw then
        self.autoWelcomeAutoSendBtn:SetText(aw.autoSendWhenMailOpen and "|c00FFCC[X] Auto-Send on Mail Open|r" or "|c888888[ ] Auto-Send on Mail Open|r")
    end

    if self.autoWelcomeSubjBox then
        self.autoWelcomeSubjBox:SetText(gCfg.subject or string.format("Welcome to %s!", gName))
    end

    if self.autoWelcomeBodyBox then
        local defBody = string.format("Greetings {name},\n\nWelcome to %s! We are thrilled to have you in our trading family.\n\nGuild Kiosk: {kiosk}\nWeekly Raffle Pot: {raffle_pot} gold\nCommunity Discord: {discord}\n\nWarm regards,\n%s Staff", gName, gName)
        self.autoWelcomeBodyBox:SetText((gCfg.message and gCfg.message ~= "") and gCfg.message or defBody)
    end
    if self.UpdateAutoWelcomeByteCounters then
        self:UpdateAutoWelcomeByteCounters()
    end

    -- Populate Pending Recruits (Single Guild OR All Redfur Guilds when selectedGuildIndex == 0)
    local recList = {}
    if self.selectedGuildIndex == 0 then
        local redfurGuilds = self.GetRedfurGuilds and self:GetRedfurGuilds() or {}
        for _, g in ipairs(redfurGuilds) do
            local pending = (aw and aw.pending and aw.pending[g.guildId]) or {}
            for lowerName, dispName in pairs(pending) do
                table.insert(recList, {
                    guildId = g.guildId,
                    guildShortTag = g.shortTag,
                    guildBadgeColor = g.badgeColor,
                    lower = lowerName,
                    display = dispName,
                })
            end
        end
    else
        local gId = self:ResolveGuildId(self.selectedGuildIndex or 1)
        local pending = (aw and aw.pending and aw.pending[gId]) or {}
        for lowerName, dispName in pairs(pending) do
            table.insert(recList, {
                guildId = gId,
                lower = lowerName,
                display = dispName,
            })
        end
    end
    table.sort(recList, function(a, b) return a.display < b.display end)

    local RECRUIT_ROWS = 9
    local totalPages = math.max(1, math.ceil(#recList / RECRUIT_ROWS))
    self.autoWelcomePendingPage = math.max(1, math.min(self.autoWelcomePendingPage or 1, totalPages))
    local startOffset = (self.autoWelcomePendingPage - 1) * RECRUIT_ROWS

    if self.autoWelcomePendingHdr then
        if self.selectedGuildIndex == 0 then
            self.autoWelcomePendingHdr:SetText(string.format("* All Redfur Pending (|c00FFCC%d|r)", #recList))
        else
            self.autoWelcomePendingHdr:SetText(string.format("Pending Recruits (|c00FFCC%d|r)", #recList))
        end
    end
    if self.autoWelcomePendPageLbl then
        self.autoWelcomePendPageLbl:SetText(string.format("%d/%d", self.autoWelcomePendingPage, totalPages))
        self.autoWelcomePendPageLbl:SetHidden(totalPages <= 1)
    end
    if self.autoWelcomePendPrevBtn then
        self.autoWelcomePendPrevBtn:SetHidden(totalPages <= 1)
        self.autoWelcomePendPrevBtn:SetEnabled(self.autoWelcomePendingPage > 1)
    end
    if self.autoWelcomePendNextBtn then
        self.autoWelcomePendNextBtn:SetHidden(totalPages <= 1)
        self.autoWelcomePendNextBtn:SetEnabled(self.autoWelcomePendingPage < totalPages)
    end

    for i = 1, RECRUIT_ROWS do
        local r = self.autoWelcomeRecruitRows and self.autoWelcomeRecruitRows[i]
        local recIdx = startOffset + i
        if r then
            if recIdx <= #recList then
                local rec = recList[recIdx]
                r:SetHidden(false)
                if self.selectedGuildIndex == 0 and rec.guildShortTag then
                    r.nameLbl:SetText(string.format("|c%s[%s]|r %s", rec.guildBadgeColor or "FFD700", rec.guildShortTag, rec.display))
                else
                    r.nameLbl:SetText(rec.display)
                end
                r.delBtn:SetHandler("OnClicked", function()
                    local targetGId = rec.guildId
                    if aw and aw.pending and aw.pending[targetGId] then
                        aw.pending[targetGId][rec.lower] = nil
                        aw.welcomed[targetGId] = aw.welcomed[targetGId] or {}
                        if not self:IsOfficialWelcomed(targetGId, rec.lower) then
                            aw.welcomed[targetGId][rec.lower] = GetTimeStamp()
                        end
                        aw.updatedAt = GetTimeStamp()
                        aw.updatedBy = GetDisplayName() or "@Staff"
                        if self.MarkSavedVarsDirty then
                            self:MarkSavedVarsDirty("auto_welcome")
                        end
                        self:RefreshAutoWelcomeDrawer()
                        self:UpdateAutoWelcomeButtonBadge()
                    end
                end)
            else
                r:SetHidden(true)
            end
        end
    end

    local inFlight = self._welcomeDispatchInFlight == true
    if self.autoWelcomeDispatchBtn then
        self.autoWelcomeDispatchBtn:SetText(self.selectedGuildIndex == 0 and "Dispatch All Redfur" or "Dispatch Welcomes")
        self.autoWelcomeDispatchBtn:SetEnabled(#recList > 0)
        self.autoWelcomeDispatchBtn:SetHidden(inFlight)
    end
    if self.autoWelcomeAbortBtn then
        self.autoWelcomeAbortBtn:SetHidden(not inFlight)
    end
    if self.autoWelcomeMarkAllBtn then
        self.autoWelcomeMarkAllBtn:SetText(self.selectedGuildIndex == 0 and "Mark All Redfur" or "Mark All Welcomed")
    end

    self:UpdateAutoWelcomeButtonBadge()
end

--[[ =========================================================================
     MAIL DISPATCH ENGINE & ROSTER RETENTION
========================================================================= ]]--

function FR:IsMailComposeOccupied()
    if self.stagedRaffleWinner then return true end
    if GetQueuedMoneyAttachment and (tonumber(GetQueuedMoneyAttachment()) or 0) > 0 then return true end
    if GetQueuedCOD and (tonumber(GetQueuedCOD()) or 0) > 0 then return true end
    if GetQueuedItemAttachmentInfo then
        local maxSlots = MAIL_MAX_ATTACHED_ITEMS or 6
        for slot = 1, maxSlots do
            local icon = GetQueuedItemAttachmentInfo(slot)
            if icon and icon ~= "" then return true end
        end
    end
    local toTxt = (ZO_MailSendToField and ZO_MailSendToField.GetText and ZO_MailSendToField:GetText()) or ""
    local subTxt = (ZO_MailSendSubjectField and ZO_MailSendSubjectField.GetText and ZO_MailSendSubjectField:GetText()) or ""
    local bodyTxt = (ZO_MailSendBodyField and ZO_MailSendBodyField.GetText and ZO_MailSendBodyField:GetText()) or ""
    if toTxt ~= "" or subTxt ~= "" or bodyTxt ~= "" then return true end
    return false
end

function FR:UpdateAutoWelcomeByteCounters()
    local gId = self.welcomeDrawerGuildId or self:ResolveGuildId(self.selectedGuildIndex or 1)
    local sampleName = "@RecruitExampleName"
    if self.autoWelcomeSubjBox and self.autoWelcomeSubjGaugeLbl then
        local rawS = self.autoWelcomeSubjBox:GetText() or ""
        local resS = (self.InterpolateWelcomeLetter and self:InterpolateWelcomeLetter(rawS, gId, sampleName)) or rawS
        local b = #resS
        local col = (b > 50) and "FF5555" or ((b >= 44) and "FFCC00" or "59E08A")
        self.autoWelcomeSubjGaugeLbl:SetText(string.format("|c%s%d / 50 bytes|r%s", col, b, (b > 50) and " (trims)" or ""))
    end
    if self.autoWelcomeBodyBox and self.autoWelcomeBodyGaugeLbl then
        local rawB = self.autoWelcomeBodyBox:GetText() or ""
        local resB = (self.InterpolateWelcomeLetter and self:InterpolateWelcomeLetter(rawB, gId, sampleName)) or rawB
        local b = #resB
        local col = (b > 700) and "FF5555" or ((b >= 630) and "FFCC00" or "59E08A")
        self.autoWelcomeBodyGaugeLbl:SetText(string.format("Post-tokens: |c%s%d / 700 bytes|r%s", col, b, (b > 700) and " (trims)" or ""))
    end
end

function FR:EnsureWelcomeDispatchBar()
    if self.welcomeDispatchBar or not WINDOW_MANAGER then return self.welcomeDispatchBar end
    local wm = WINDOW_MANAGER
    local bar = wm:CreateTopLevelWindow("FissalRelay_WelcomeDispatchBar")
    bar:SetDimensions(430, 40)
    bar:SetAnchor(BOTTOM, GuiRoot, BOTTOM, 0, -215)
    bar:SetClampedToScreen(true)
    bar:SetMouseEnabled(true)
    bar:SetMovable(true)
    bar:SetHidden(true)

    local bg = wm:CreateControl("$(parent)_Bg", bar, CT_BACKDROP)
    bg:SetAnchorFill()
    bg:SetCenterColor(0.05, 0.04, 0.07, 0.96)
    bg:SetEdgeColor(0.0, 0.85, 0.78, 0.95)
    bg:SetEdgeTexture("", 8, 2, 0)

    local abortBtn = wm:CreateControl("$(parent)_AbortBtn", bar, CT_BUTTON)
    abortBtn:SetAnchor(RIGHT, bar, RIGHT, -8, 0)
    abortBtn:SetDimensions(118, 26)
    abortBtn:SetFont("ZoFontGameBold")
    abortBtn:SetText("|cFF5555[STOP / ABORT]|r")
    if self.StyleTactileButton then
        self:StyleTactileButton(abortBtn, {
            normalBg = { 0.25, 0.05, 0.05, 0.96 },
            hoverBg = { 0.40, 0.08, 0.08, 1.00 },
            normalEdge = { 0.95, 0.25, 0.25, 1.00 },
            hoverEdge = { 1.00, 0.42, 0.42, 1.00 },
            normalTextColor = { 1, 0.45, 0.45, 1 },
            hoverTextColor = { 1, 1, 1, 1 },
            tooltipTitle = "Abort Welcome Dispatch",
            tooltipText = "Immediately halt active welcome mail dispatching. Remaining recruits stay queued.",
        })
    end
    abortBtn:SetHandler("OnClicked", function()
        self:AbortWelcomeDispatch()
    end)

    local lbl = wm:CreateControl("$(parent)_Lbl", bar, CT_LABEL)
    lbl:SetAnchor(LEFT, bar, LEFT, 12, 0)
    lbl:SetAnchor(RIGHT, abortBtn, LEFT, -10, 0)
    lbl:SetMaxLineCount(1)
    lbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    lbl:SetFont("ZoFontGameBold")
    lbl:SetText("|c00FFCCAuto-Welcome:|r Dispatching...")
    bar.lbl = lbl

    if self.ApplyPopupDrawOrder then
        self:ApplyPopupDrawOrder(bar, DT_HIGH, (self.POPUP_DRAW_LEVELS and self.POPUP_DRAW_LEVELS.welcomeDispatchBar) or 6000)
    else
        if bar.SetDrawTier and DT_HIGH then bar:SetDrawTier(DT_HIGH) end
        if bar.SetDrawLayer and DL_CONTROLS then bar:SetDrawLayer(DL_CONTROLS) end
        if bar.SetDrawLevel then bar:SetDrawLevel(6000) end
    end

    self.welcomeDispatchBar = bar
    return bar
end

function FR:AbortWelcomeDispatch()
    if self._abortWelcomeDispatchFn then
        self._abortWelcomeDispatchFn()
    else
        self._welcomeDispatchInFlight = false
        EVENT_MANAGER:UnregisterForUpdate("FissalRelay_AutoWelcome_MailTimeout")
        EVENT_MANAGER:UnregisterForUpdate("FissalRelay_AutoWelcome_NextStep")
        EVENT_MANAGER:UnregisterForUpdate("FissalRelay_AutoWelcome_WaitOpen")
        EVENT_MANAGER:UnregisterForEvent("FissalRelay_AutoWelcome_MailSuccess", EVENT_MAIL_SEND_SUCCESS)
        EVENT_MANAGER:UnregisterForEvent("FissalRelay_AutoWelcome_MailFailed", EVENT_MAIL_SEND_FAILED)
        if EVENT_MAIL_OPEN_MAILBOX then
            EVENT_MANAGER:UnregisterForEvent("FissalRelay_AutoWelcome_MailboxOpen", EVENT_MAIL_OPEN_MAILBOX)
        end
        if self.autoWelcomeDispatchBtn then self.autoWelcomeDispatchBtn:SetHidden(false) end
        if self.autoWelcomeAbortBtn then self.autoWelcomeAbortBtn:SetHidden(true) end
        if self.welcomeDispatchBar then self.welcomeDispatchBar:SetHidden(true) end
    end
end

function FR:DispatchWelcomeMails(guildId, confirmed)
    if self._welcomeDispatchInFlight then return end
    if not self.savedVars or not self.savedVars.autoWelcome then return end
    local aw = self.savedVars.autoWelcome

    local isAllGuilds = (guildId == 0) or (guildId == nil and self.selectedGuildIndex == 0)
    local targetGuildIds = {}
    if isAllGuilds then
        local redfurGuilds = self.GetRedfurGuilds and self:GetRedfurGuilds() or {}
        for _, g in ipairs(redfurGuilds) do
            if self:CanAutoWelcomeInGuild(g.guildId) then
                table.insert(targetGuildIds, g.guildId)
            end
        end
    else
        local resolvedId = self:ResolveGuildId(guildId or self.selectedGuildIndex or 1)
        if resolvedId and resolvedId > 0 then
            if self:CanAutoWelcomeInGuild(resolvedId) then
                table.insert(targetGuildIds, resolvedId)
            else
                self.PrintChat(string.format("|cFFCC00AutoWelcome:|r Disabled or missing officer permission in %s.", GetGuildName(resolvedId) or tostring(resolvedId)))
                return
            end
        end
    end

    local queue = {}
    for _, gId in ipairs(targetGuildIds) do
        local pending = aw.pending and aw.pending[gId]
        if pending then
            for lowerName, dispName in pairs(pending) do
                table.insert(queue, {
                    guildId = gId,
                    guildShortTag = self.GetGuildShortTag and self:GetGuildShortTag(gId) or nil,
                    lower = lowerName,
                    display = dispName,
                })
            end
        end
    end

    if #queue == 0 then
        self.PrintChat("|cFFCC00AutoWelcome:|r No pending recruits to welcome.")
        return
    end

    if IsInGamepadPreferredMode and IsInGamepadPreferredMode() then
        self.PrintChat("|cFFCC00AutoWelcome:|r Switch out of Gamepad UI mode before dispatching welcome letters.")
        return
    end

    local scopeLabel = isAllGuilds and "ALL Redfur guilds" or (GetGuildName(targetGuildIds[1]) or "guild")
    local mailDelay = math.max(3200, tonumber(aw.mailDelay) or 3200)
    local BREATHER_EVERY = 6
    local BREATHER_MS = math.max(mailDelay + 3000, 6500)

    -- Require explicit confirmation modal before clearing mail compose and transmitting letters
    if not confirmed then
        if self.ShowConfirmModal then
            local estSec = math.ceil(#queue * (mailDelay / 1000) + math.floor(#queue / BREATHER_EVERY) * (BREATHER_MS / 1000))
            self:ShowConfirmModal({
                title = "CONFIRM AUTO-WELCOME MAIL DISPATCH",
                titleColor = "00FFCC",
                body = string.format(
                    "|cE6C387Scope:|r |cFFFFFF%s|r\n" ..
                    "|cE6C387Pending Recruits:|r |c00FFCC%d letter(s)|r\n" ..
                    "|cE6C387Pacing:|r |cFFD700%.1fs|r per mail + breather every %d mails (~%ds)\n\n" ..
                    "|cAAAAAARequires an open Mail window/mailbox. You may click [STOP / ABORT] at any time.|r",
                    scopeLabel, #queue, mailDelay / 1000, BREATHER_EVERY, estSec
                ),
                warning = "Clears any unsent mail compose draft before sending welcome letters.",
                confirmText = string.format("Dispatch (%d)", #queue),
                cancelText = "Cancel",
                onConfirm = function()
                    self:DispatchWelcomeMails(guildId, true)
                end,
            })
            return
        end
    end

    self._welcomeDispatchInFlight = true
    if self.autoWelcomeDispatchBtn then self.autoWelcomeDispatchBtn:SetHidden(true) end
    if self.autoWelcomeAbortBtn then self.autoWelcomeAbortBtn:SetHidden(false) end

    -- Eliminate Console + RaffleMailWindow pile-up over mailSend while keeping [STOP / ABORT] unburied
    if self.raffleMailWindow and not self.raffleMailWindow:IsHidden() then
        self.raffleMailWindow:SetHidden(true)
    end
    if self.consoleWindow and not self.consoleWindow:IsHidden() and self.ToggleConsole then
        self:ToggleConsole(false)
    end
    local dBar = self:EnsureWelcomeDispatchBar()
    if dBar then
        if dBar.lbl then
            dBar.lbl:SetText(string.format("|c00FFCCAuto-Welcome:|r Opening mail (%d queued)...", #queue))
        end
        dBar:SetHidden(false)
    end

    if SCENE_MANAGER and not SCENE_MANAGER:IsShowing("mailSend") then
        SCENE_MANAGER:Show("mailSend")
    end

    local total = #queue
    local sentCount = 0
    local dismissedCount = 0
    local currentIdx = 0
    local awaitingMailEvent = false
    local startedDispatch = false
    local evSuccess = "FissalRelay_AutoWelcome_MailSuccess"
    local evFailed = "FissalRelay_AutoWelcome_MailFailed"
    local evTimeout = "FissalRelay_AutoWelcome_MailTimeout"
    local evNextStep = "FissalRelay_AutoWelcome_NextStep"
    local evWaitOpen = "FissalRelay_AutoWelcome_WaitOpen"
    local evMailboxOpen = "FissalRelay_AutoWelcome_MailboxOpen"

    self.PrintChat(string.format("|c00FFCCAutoWelcome:|r Dispatching welcome letters to %d recruit(s) across %s (%.1fs pacing)...", total, scopeLabel, mailDelay / 1000))

    local SendNext

    local function CleanupDispatch(statusText, chatMsg)
        awaitingMailEvent = false
        self._welcomeDispatchInFlight = false
        self._abortWelcomeDispatchFn = nil
        EVENT_MANAGER:UnregisterForEvent(evSuccess, EVENT_MAIL_SEND_SUCCESS)
        EVENT_MANAGER:UnregisterForEvent(evFailed, EVENT_MAIL_SEND_FAILED)
        if EVENT_MAIL_OPEN_MAILBOX then
            EVENT_MANAGER:UnregisterForEvent(evMailboxOpen, EVENT_MAIL_OPEN_MAILBOX)
        end
        EVENT_MANAGER:UnregisterForUpdate(evTimeout)
        EVENT_MANAGER:UnregisterForUpdate(evNextStep)
        EVENT_MANAGER:UnregisterForUpdate(evWaitOpen)
        if self.autoWelcomeDispatchBtn then self.autoWelcomeDispatchBtn:SetHidden(false) end
        if self.autoWelcomeAbortBtn then self.autoWelcomeAbortBtn:SetHidden(true) end
        if self.welcomeDispatchBar then self.welcomeDispatchBar:SetHidden(true) end
        if chatMsg then
            self.PrintChat(chatMsg)
        end
        if self.autoWelcomeStatusLbl and statusText then
            self.autoWelcomeStatusLbl:SetText(statusText)
        end
        if (sentCount > 0 or dismissedCount > 0) and self.MarkSavedVarsDirty then
            self:MarkSavedVarsDirty("auto_welcome")
        end
        self:RefreshAutoWelcomeDrawer()
        self:UpdateAutoWelcomeButtonBadge()
    end

    self._abortWelcomeDispatchFn = function()
        CleanupDispatch(
            string.format("Aborted (%d / %d sent)", sentCount, total),
            string.format("|cFF5555AutoWelcome ABORTED by staff|r (%d sent; remaining recruits stay queued).", sentCount)
        )
    end

    local function ScheduleNextStep(nextIdx, useBreather)
        local delay = useBreather and BREATHER_MS or mailDelay
        EVENT_MANAGER:UnregisterForUpdate(evNextStep)
        EVENT_MANAGER:RegisterForUpdate(evNextStep, delay, function()
            EVENT_MANAGER:UnregisterForUpdate(evNextStep)
            if self._welcomeDispatchInFlight then
                SendNext(nextIdx)
            end
        end)
    end

    local function IsPermanentUnmailable(r)
        if r == nil then return false end
        return (MAIL_SEND_RESULT_CANT_SEND_TO_SELF ~= nil and r == MAIL_SEND_RESULT_CANT_SEND_TO_SELF)
            or (MAIL_SEND_RESULT_FAIL_INVALID_NAME ~= nil and r == MAIL_SEND_RESULT_FAIL_INVALID_NAME)
            or (MAIL_SEND_RESULT_RECIPIENT_NOT_FOUND ~= nil and r == MAIL_SEND_RESULT_RECIPIENT_NOT_FOUND)
            or (MAIL_SEND_RESULT_FAIL_IGNORED ~= nil and r == MAIL_SEND_RESULT_FAIL_IGNORED)
    end

    local function IsTempSkipFailure(r)
        if r == nil then return false end
        return (MAIL_SEND_RESULT_FAIL_MAILBOX_FULL ~= nil and r == MAIL_SEND_RESULT_FAIL_MAILBOX_FULL)
    end

    EVENT_MANAGER:RegisterForEvent(evSuccess, EVENT_MAIL_SEND_SUCCESS, function()
        if not self._welcomeDispatchInFlight or not awaitingMailEvent then return end
        awaitingMailEvent = false
        EVENT_MANAGER:UnregisterForUpdate(evTimeout)

        local item = queue[currentIdx]
        if item then
            local nowTs = GetTimeStamp()
            aw.welcomed[item.guildId] = aw.welcomed[item.guildId] or {}
            if not self:IsOfficialWelcomed(item.guildId, item.lower) then
                aw.welcomed[item.guildId][item.lower] = nowTs
            end
            if aw.pending[item.guildId] then
                aw.pending[item.guildId][item.lower] = nil
            end
            aw.updatedAt = nowTs
            aw.updatedBy = GetDisplayName() or "@Staff"
            sentCount = sentCount + 1
        end

        local needsBreather = (sentCount > 0) and (sentCount % BREATHER_EVERY == 0) and (currentIdx < total)
        if needsBreather then
            local bText = string.format("Breather pause (%d/%d sent)...", sentCount, total)
            if self.autoWelcomeStatusLbl then self.autoWelcomeStatusLbl:SetText(bText) end
            if self.welcomeDispatchBar and self.welcomeDispatchBar.lbl then
                self.welcomeDispatchBar.lbl:SetText("|cFFD700Auto-Welcome:|r " .. bText)
            end
        end
        ScheduleNextStep(currentIdx + 1, needsBreather)
    end)

    EVENT_MANAGER:RegisterForEvent(evFailed, EVENT_MAIL_SEND_FAILED, function(_, reason)
        if not self._welcomeDispatchInFlight or not awaitingMailEvent then return end
        awaitingMailEvent = false
        EVENT_MANAGER:UnregisterForUpdate(evTimeout)

        local item = queue[currentIdx]
        local targetLabel = item and item.display or "recruit"

        if IsPermanentUnmailable(reason) then
            -- Dismiss permanently unmailable recipients from aw.pending so they never loop forever
            if item then
                local nowTs = GetTimeStamp()
                if aw.pending[item.guildId] then
                    aw.pending[item.guildId][item.lower] = nil
                end
                aw.welcomed[item.guildId] = aw.welcomed[item.guildId] or {}
                if not self:IsOfficialWelcomed(item.guildId, item.lower) then
                    aw.welcomed[item.guildId][item.lower] = nowTs
                end
                dismissedCount = dismissedCount + 1
            end
            self.PrintChat(string.format("|cFFCC00AutoWelcome:|r Dismissed unmailable recipient %s (ESO result %s).", targetLabel, tostring(reason)))
            ScheduleNextStep(currentIdx + 1, false)
        elseif IsTempSkipFailure(reason) then
            self.PrintChat(string.format("|cFFCC00AutoWelcome:|r %s has a full mailbox (ESO result %s); skipping for now.", targetLabel, tostring(reason)))
            ScheduleNextStep(currentIdx + 1, false)
        else
            CleanupDispatch(
                string.format("Paused (%d / %d sent)", sentCount, total),
                string.format("|cFFCC00AutoWelcome:|r Paused on %s (ESO mail result %s). Open a mailbox to resume remaining recruits.", targetLabel, tostring(reason))
            )
        end
    end)

    SendNext = function(idx)
        local okStep, stepErr = xpcall(function()
            if not self._welcomeDispatchInFlight then return end
            if idx > total then
                CleanupDispatch(
                    string.format("Dispatched %d / %d", sentCount, total),
                    string.format("OK |c59E08AAutoWelcome Complete:|r Dispatched %d welcome letter(s)%s.",
                        sentCount, dismissedCount > 0 and string.format(" (%d unmailable dismissed)", dismissedCount) or "")
                )
                return
            end

            if not SCENE_MANAGER or not SCENE_MANAGER:IsShowing("mailSend") then
                CleanupDispatch(
                    string.format("Paused (%d / %d sent)", sentCount, total),
                    "|cFFCC00AutoWelcome:|r Mail window closed; paused dispatch so remaining recruits stay queued."
                )
                return
            end

            if IsMailboxOpen and not IsMailboxOpen() then
                CleanupDispatch(
                    string.format("Paused (%d / %d sent)", sentCount, total),
                    "|cFFCC00AutoWelcome:|r Mailbox is not open; paused dispatch so remaining recruits stay queued."
                )
                return
            end

            currentIdx = idx
            local item = queue[idx]
            local itemGuildId = item.guildId
            local gCfg = aw.guildSettings and aw.guildSettings[itemGuildId]
            local subjectTpl = (gCfg and gCfg.subject and gCfg.subject ~= "") and gCfg.subject or "Welcome to {guild_name}!"
            local bodyTpl = (gCfg and gCfg.message and gCfg.message ~= "") and gCfg.message or "Welcome {name} to {guild_name}!"

            local rawSubject = FR:InterpolateWelcomeLetter(subjectTpl, itemGuildId, item.display)
            local rawBody = FR:InterpolateWelcomeLetter(bodyTpl, itemGuildId, item.display)
            local subject = self.TruncateUtf8 and self:TruncateUtf8(rawSubject, 50) or string.sub(rawSubject, 1, 50)
            local body = self.TruncateUtf8 and self:TruncateUtf8(rawBody, 700) or string.sub(rawBody, 1, 700)

            local tagPrefix = (isAllGuilds and item.guildShortTag) and ("[" .. item.guildShortTag .. "] ") or ""
            local sendText = string.format("Sending (%d/%d): %s%s...", idx, total, tagPrefix, item.display)
            if self.autoWelcomeStatusLbl then
                self.autoWelcomeStatusLbl:SetText(sendText)
            end
            if self.welcomeDispatchBar and self.welcomeDispatchBar.lbl then
                self.welcomeDispatchBar.lbl:SetText("|c00FFCCAuto-Welcome:|r " .. sendText)
            end

            -- CRITICAL GOLD/ITEM/COD SAFETY: Reset full mail compose form before calling SendMail!
            if self.ResetMailComposeForm then
                self:ResetMailComposeForm()
            else
                if ClearQueuedMail then pcall(ClearQueuedMail) end
                if QueueMoneyAttachment then pcall(QueueMoneyAttachment, 0) end
                if QueueCOD then pcall(QueueCOD, 0) end
                if MAIL_SEND and MAIL_SEND.ClearFields then pcall(function() MAIL_SEND:ClearFields() end) end
            end

            awaitingMailEvent = true
            EVENT_MANAGER:UnregisterForUpdate(evTimeout)
            EVENT_MANAGER:RegisterForUpdate(evTimeout, 10000, function()
                if not self._welcomeDispatchInFlight or not awaitingMailEvent then return end
                CleanupDispatch(
                    string.format("Timed out (%d / %d sent)", sentCount, total),
                    "|cFFCC00AutoWelcome:|r Mail server response timed out; remaining recruits stay safely queued."
                )
            end)

            SendMail(item.display, subject, body)
        end, function(err)
            return tostring(err)
        end)

        if not okStep then
            CleanupDispatch(
                string.format("Error - Aborted (%d / %d sent)", sentCount, total),
                string.format("|cFF5555AutoWelcome Error:|r %s", tostring(stepErr))
            )
        end
    end

    local function TryBeginDispatch()
        if not self._welcomeDispatchInFlight or startedDispatch then return false end
        local sceneReady = SCENE_MANAGER and SCENE_MANAGER:IsShowing("mailSend")
        local mailboxReady = (not IsMailboxOpen) or IsMailboxOpen()
        if sceneReady and mailboxReady then
            startedDispatch = true
            EVENT_MANAGER:UnregisterForUpdate(evWaitOpen)
            if EVENT_MAIL_OPEN_MAILBOX then
                EVENT_MANAGER:UnregisterForEvent(evMailboxOpen, EVENT_MAIL_OPEN_MAILBOX)
            end
            SendNext(1)
            return true
        end
        return false
    end

    if EVENT_MAIL_OPEN_MAILBOX then
        EVENT_MANAGER:RegisterForEvent(evMailboxOpen, EVENT_MAIL_OPEN_MAILBOX, function()
            TryBeginDispatch()
        end)
    end

    if RequestOpenMailbox and (not IsMailboxOpen or not IsMailboxOpen()) then
        pcall(RequestOpenMailbox)
    end

    local waitAttempts = 0
    EVENT_MANAGER:UnregisterForUpdate(evWaitOpen)
    EVENT_MANAGER:RegisterForUpdate(evWaitOpen, 250, function()
        if not self._welcomeDispatchInFlight or startedDispatch then
            EVENT_MANAGER:UnregisterForUpdate(evWaitOpen)
            return
        end
        if TryBeginDispatch() then return end
        waitAttempts = waitAttempts + 1
        if waitAttempts >= 16 then
            CleanupDispatch(
                "Open Mailbox Required",
                "|cFFCC00AutoWelcome:|r Open the Mail interface so ESO opens the mailbox before dispatching welcome letters."
            )
        end
    end)
end

function FR:MarkAllCurrentWelcomed(guildId)
    if not self.savedVars or not self.savedVars.autoWelcome then return end
    local aw = self.savedVars.autoWelcome

    local isAllGuilds = (guildId == 0) or (guildId == nil and self.selectedGuildIndex == 0)
    local targetGuildIds = {}
    if isAllGuilds then
        local redfurGuilds = self.GetRedfurGuilds and self:GetRedfurGuilds() or {}
        for _, g in ipairs(redfurGuilds) do
            table.insert(targetGuildIds, g.guildId)
        end
    else
        local resolvedId = self:ResolveGuildId(guildId or self.selectedGuildIndex or 1)
        if resolvedId and resolvedId > 0 then
            table.insert(targetGuildIds, resolvedId)
        end
    end

    local nowTs = GetTimeStamp()
    local totalMembers = 0
    for _, gId in ipairs(targetGuildIds) do
        aw.welcomed[gId] = aw.welcomed[gId] or {}
        aw.pending[gId] = aw.pending[gId] or {}

        for lower, _ in pairs(aw.pending[gId]) do
            if not self:IsOfficialWelcomed(gId, lower) then
                aw.welcomed[gId][lower] = nowTs
            end
        end
        aw.pending[gId] = {}

        local numM = GetNumGuildMembers(gId)
        for m = 1, numM do
            local displayName = select(1, GetGuildMemberInfo(gId, m))
            if displayName then
                local lower = string.lower(displayName)
                if not self:IsOfficialWelcomed(gId, lower) then
                    aw.welcomed[gId][lower] = nowTs
                end
                totalMembers = totalMembers + 1
            end
        end
    end

    aw.updatedAt = nowTs
    aw.updatedBy = GetDisplayName() or "@Staff"
    if self.MarkSavedVarsDirty then
        self:MarkSavedVarsDirty("auto_welcome")
    end

    if isAllGuilds then
        self.PrintChat(string.format("|c59E08AAutoWelcome:|r Marked all %d active & pending members across all %d Redfur guilds as welcomed (synced via Relay).", totalMembers, #targetGuildIds))
    else
        local singleId = targetGuildIds[1]
        self.PrintChat(string.format("|c59E08AAutoWelcome:|r Marked all %d active and pending members of %s as welcomed.", totalMembers, (singleId and GetGuildName(singleId)) or "Guild"))
    end
    self:RefreshAutoWelcomeDrawer()
    self:UpdateAutoWelcomeButtonBadge()
end

function FR:ScanRosterForNewRecruits()
    if not self.savedVars or not self.savedVars.autoWelcome then return {} end
    if self.IsPlayerRedfurOfficer and not self:IsPlayerRedfurOfficer() then
        self:UpdateAutoWelcomeButtonBadge()
        return {}
    end
    local aw = self.savedVars.autoWelcome
    if not aw.initialized then
        self:CaptureInitialWelcomeRoster()
        return {}
    end

    aw.firstSeen = aw.firstSeen or {}
    local nowTs = GetTimeStamp()
    local found = {}
    for i = 1, GetNumGuilds() do
        local guildId = GetGuildId(i)
        local canWelcome = self:CanAutoWelcomeInGuild(guildId)
        if canWelcome or (self.IsRedfurGuild and self:IsRedfurGuild(guildId)) then
            aw.welcomed[guildId] = aw.welcomed[guildId] or {}
            aw.pending[guildId] = aw.pending[guildId] or {}
            aw.firstSeen[guildId] = aw.firstSeen[guildId] or {}

            local numM = GetNumGuildMembers(guildId)
            for m = 1, numM do
                local displayName = select(1, GetGuildMemberInfo(guildId, m))
                if displayName then
                    local lower = string.lower(displayName)
                    local rawLower = string.gsub(lower, "^@", "")
                    local alreadyWelcomed = aw.welcomed[guildId][lower] or self:IsOfficialWelcomed(guildId, lower)
                    if not alreadyWelcomed and not aw.pending[guildId][lower] then
                        aw.firstSeen[guildId][rawLower] = aw.firstSeen[guildId][rawLower] or aw.firstSeen[guildId][lower] or nowTs
                        aw.firstSeen[guildId][lower] = nil
                        if canWelcome then
                            aw.pending[guildId][lower] = displayName
                            table.insert(found, { guildId = guildId, displayName = displayName })
                        else
                            aw.welcomed[guildId][lower] = true
                        end
                    end
                end
            end
        end
    end

    self:UpdateAutoWelcomeButtonBadge()
    return found
end

function FR:CaptureInitialWelcomeRoster()
    if not self.savedVars or not self.savedVars.autoWelcome then return end
    local aw = self.savedVars.autoWelcome
    aw.welcomed = aw.welcomed or {}
    aw.pending = aw.pending or {}

    if not self.IsPlayerRedfurOfficer or self:IsPlayerRedfurOfficer() then
        for i = 1, GetNumGuilds() do
            local guildId = GetGuildId(i)
            if self:IsRedfurGuild(guildId) then
                aw.welcomed[guildId] = aw.welcomed[guildId] or {}
                aw.pending[guildId] = aw.pending[guildId] or {}
                local numM = GetNumGuildMembers(guildId)
                for m = 1, numM do
                    local displayName = select(1, GetGuildMemberInfo(guildId, m))
                    if displayName then
                        local lower = string.lower(displayName)
                        if not self:IsOfficialWelcomed(guildId, lower) then
                            aw.welcomed[guildId][lower] = true
                        end
                    end
                end
            end
        end
    end
    aw.initialized = true
    self:UpdateAutoWelcomeButtonBadge()
end

function FR:PruneAutoWelcomeRetention(nowTs)
    if not self.savedVars or not self.savedVars.autoWelcome then return 0 end
    local aw = self.savedVars.autoWelcome
    local now = nowTs or (GetTimeStamp and GetTimeStamp()) or 0
    if now <= 0 then return 0 end
    local pruned = 0

    if type(aw.firstSeen) == "table" then
        local firstSeenCutoff = now - (30 * 86400)
        for gId, map in pairs(aw.firstSeen) do
            if type(map) == "table" then
                local normalized = {}
                local hadChanges = false
                for k, tsVal in pairs(map) do
                    local cleanK = string.gsub(string.lower(tostring(k)), "^@", "")
                    local tsNum = tonumber(tsVal) or 0
                    if tsNum >= firstSeenCutoff and tsNum < math.huge and cleanK ~= "" then
                        if not normalized[cleanK] or tsNum < normalized[cleanK] then
                            normalized[cleanK] = tsNum
                        end
                        if tostring(k) ~= cleanK then
                            hadChanges = true
                            pruned = pruned + 1
                        end
                    else
                        hadChanges = true
                        pruned = pruned + 1
                    end
                end
                if hadChanges then
                    aw.firstSeen[gId] = normalized
                end
            end
        end
    end

    if type(aw.welcomed) == "table" then
        local welcomedCutoff = now - (90 * 86400)
        for gId, map in pairs(aw.welcomed) do
            if type(map) == "table" then
                local numGId = tonumber(gId)
                local memberCount = (GetNumGuildMembers and numGId) and (GetNumGuildMembers(numGId) or 0) or 0
                local rosterSet = (memberCount > 0 and self.GetGuildMemberLookupSet) and self:GetGuildMemberLookupSet(numGId) or nil
                for handle, val in pairs(map) do
                    if numGId and self:IsOfficialWelcomed(numGId, handle) then
                        map[handle] = nil
                        pruned = pruned + 1
                    elseif rosterSet then
                        local clean = string.gsub(string.lower(tostring(handle)), "^@", "")
                        local inRoster = rosterSet["@" .. clean] or rosterSet[clean]
                        if not inRoster then
                            if type(val) == "number" then
                                if val < welcomedCutoff then
                                    map[handle] = nil
                                    pruned = pruned + 1
                                end
                            elseif val == true then
                                map[handle] = nil
                                pruned = pruned + 1
                            end
                        end
                    end
                end
            end
        end
    end

    return pruned
end

function FR:OnGuildMemberAdded(guildId, displayName)
    if not self.savedVars or not self.savedVars.autoWelcome then return end
    local lower = string.lower(displayName or "")
    local rawLower = string.gsub(lower, "^@", "")
    local nowTs = GetTimeStamp()

    -- Always record join timestamp for Welcome / Trainee grace timer even if Auto-Welcome mail is disabled
    if rawLower ~= "" and guildId and guildId > 0 and self.savedVars.autoRanks then
        self.savedVars.autoRanks.welcomeFirstSeen = self.savedVars.autoRanks.welcomeFirstSeen or {}
        self.savedVars.autoRanks.welcomeFirstSeen[guildId] = self.savedVars.autoRanks.welcomeFirstSeen[guildId] or {}
        self.savedVars.autoRanks.welcomeFirstSeen[guildId][rawLower] = self.savedVars.autoRanks.welcomeFirstSeen[guildId][rawLower] or nowTs
    end

    if not self:CanAutoWelcomeInGuild(guildId) then
        return
    end
    local aw = self.savedVars.autoWelcome
    aw.welcomed = aw.welcomed or {}
    aw.pending = aw.pending or {}
    aw.firstSeen = aw.firstSeen or {}
    aw.welcomed[guildId] = aw.welcomed[guildId] or {}
    aw.pending[guildId] = aw.pending[guildId] or {}
    aw.firstSeen[guildId] = aw.firstSeen[guildId] or {}

    aw.firstSeen[guildId][rawLower] = aw.firstSeen[guildId][rawLower] or aw.firstSeen[guildId][lower] or nowTs
    aw.firstSeen[guildId][lower] = nil

    if not aw.welcomed[guildId][lower] and not self:IsOfficialWelcomed(guildId, lower) then
        aw.pending[guildId][lower] = displayName
        self.PrintChat(string.format("|c00FFCCAutoWelcome:|r New recruit queued for %s: %s", GetGuildName(guildId) or "Guild", displayName))
        self:UpdateAutoWelcomeButtonBadge()
        if self.autoWelcomeDrawer and not self.autoWelcomeDrawer:IsHidden() then
            self:RefreshAutoWelcomeDrawer()
        end

        if aw.autoSendWhenMailOpen and SCENE_MANAGER and SCENE_MANAGER:IsShowing("mailSend") then
            if self:IsMailComposeOccupied() then
                self.PrintChat("|cFFCC00AutoWelcome:|r Deferred auto-dispatch because Mail Send has an active draft, raffle payout, or attachment.")
            else
                self:DispatchWelcomeMails(guildId, false)
            end
        end
    end
end

-- Event & Hook registrations
EVENT_MANAGER:RegisterForEvent("FissalRelay_AutoWelcome_MemberAdded", EVENT_GUILD_MEMBER_ADDED, function(_, guildId, displayName)
    FR:OnGuildMemberAdded(guildId, displayName)
end)

EVENT_MANAGER:RegisterForEvent("FissalRelay_AutoWelcome_PlayerActivated", EVENT_PLAYER_ACTIVATED, function()
    EVENT_MANAGER:UnregisterForEvent("FissalRelay_AutoWelcome_PlayerActivated", EVENT_PLAYER_ACTIVATED)
    zo_callLater(function()
        local recruits = FR:ScanRosterForNewRecruits()
        if recruits and #recruits > 0 then
            FR.PrintChat(string.format("|c00FFCCAutoWelcome:|r Detected %d new recruit(s) joined while offline.", #recruits))
        end
    end, 4000)
end)

if SCENE_MANAGER and SCENE_MANAGER:GetScene("mailSend") then
    SCENE_MANAGER:GetScene("mailSend"):RegisterCallback("StateChange", function(oldState, newState)
        if newState == SCENE_SHOWN and FR.savedVars and FR.savedVars.autoWelcome and FR.savedVars.autoWelcome.autoSendWhenMailOpen then
            if FR:IsMailComposeOccupied() then
                return
            end
            if FR.selectedGuildIndex == 0 then
                local totalPending = 0
                for _, g in ipairs(FR.GetRedfurGuilds and FR:GetRedfurGuilds() or {}) do
                    if FR:CanAutoWelcomeInGuild(g.guildId) then
                        totalPending = totalPending + FR:GetAutoWelcomePendingCount(g.guildId)
                    end
                end
                if totalPending > 0 then
                    FR:DispatchWelcomeMails(0, false)
                end
            else
                local gIdx = FR.selectedGuildIndex or 1
                local gId = FR:ResolveGuildId(gIdx)
                if FR:CanAutoWelcomeInGuild(gId) and FR:GetAutoWelcomePendingCount(gId) > 0 then
                    FR:DispatchWelcomeMails(gId, false)
                end
            end
        end
    end)
end
