--[[
    FissalRelay_Audit.lua
    Inactivity & Dues Auditor for Fissal Relay Prime
    Crafted by Echo & Fissal for Fissal Relay and the Redfur Guilds.

    Features:
      • High-performance roster auditing across all 5 guilds (up to 500 members each)
      • Smart exclusion filters:
          - Days offline thresholds (7d, 14d, 21d, 30d)
          - Officer / Leader rank immunity toggle
          - Excused / LOA detection in member notes ([LOA], [E], break, vacation)
          - Live text search filter by @handle or note keywords
      • Paginated data grid with smooth page controls (10 rows per page, zero frame drops)
      • Itemized bank deposits cross-referenced against LibHistoire banked currency records
      • 1-Click "Warn Mail" handoff directly to Fissal's Mail Assistant
      • Purge list export to chat and SavedVariables for Discord reporting
]]--

FissalRelay = FissalRelay or {}
local FR = FissalRelay

local ColorText = FR.ColorText

FR.auditFilterDays = 14
FR.auditStatusFilter = "all"
FR.auditExcludeOfficers = true
FR.auditExcludeLOA = true
FR.auditShieldActiveSellers = true
FR.auditRankFilter = "all"
FR.auditSortBy = "days"
FR.auditSortAsc = false
FR.auditSearchQuery = ""
FR.auditFilteredMembers = {}
FR._auditDetailedSalesCache = FR._auditDetailedSalesCache or {}
FR._auditScans = FR._auditScans or {}

local function StripNoteColorCodes(note)
    return string.lower(FR.StripColorCodes(note, " "))
end

local function IsAuditPermNote(note)
    local plain = StripNoteColorCodes(note)
    if plain == "" then return false end
    return string.find(plain, "%f[%w]perm%f[%W]") ~= nil
        or string.find(plain, "%f[%w]founder%f[%W]") ~= nil
        or string.find(plain, "%f[%w]core%f[%W]") ~= nil
        or string.find(plain, "%f[%w]vip%f[%W]") ~= nil
        or string.find(plain, "%f[%w]staff%f[%W]") ~= nil
end

local function IsAuditLOANote(note)
    local plain = StripNoteColorCodes(note)
    if plain == "" then return false end
    return string.find(plain, "%[loa%]") ~= nil
        or string.find(plain, "%[e%]") ~= nil
        or string.find(plain, "%f[%w]loa%f[%W]") ~= nil
        or string.find(plain, "%f[%w]excuse%f[%W]") ~= nil
        or string.find(plain, "%f[%w]excused%f[%W]") ~= nil
        or string.find(plain, "%f[%w]break%f[%W]") ~= nil
        or string.find(plain, "%f[%w]vacation%f[%W]") ~= nil
end

local function ResolveRankDisplayName(guildId, rankIndex)
    local rName = (GetGuildRankCustomName and GetGuildRankCustomName(guildId, rankIndex)) or ""
    if rName == "" and GetFinalGuildRankName then
        rName = GetFinalGuildRankName(guildId, rankIndex) or ""
    end
    return rName
end

local AUDIT_ACTIONS = { "Warn Mail", "Kick & Mail", "Kick Only", "Exempt [LOA]", "Void / Hide" }

local AUDIT_ACTION_THEMES = {
    ["Warn Mail"] = {
        normalBg = { 0.14, 0.10, 0.04, 0.90 },
        hoverBg = { 0.22, 0.16, 0.06, 0.98 },
        normalEdge = { 0.85, 0.65, 0.15, 0.90 },
        hoverEdge = { 1.00, 0.85, 0.25, 1.00 },
        normalTextColor = { 1, 0.85, 0.2, 1 },
        hoverTextColor = { 1, 0.95, 0.5, 1 },
        tipTitle = "Action: Warn Mail",
        tipText = "Stage a friendly inactivity notice mail to check in before taking roster action.",
    },
    ["Kick & Mail"] = {
        normalBg = { 0.16, 0.08, 0.04, 0.90 },
        hoverBg = { 0.24, 0.12, 0.06, 0.98 },
        normalEdge = { 0.95, 0.45, 0.15, 0.95 },
        hoverEdge = { 1.00, 0.60, 0.20, 1.00 },
        normalTextColor = { 1, 0.55, 0.1, 1 },
        hoverTextColor = { 1, 0.75, 0.3, 1 },
        tipTitle = "Action: Kick & Mail",
        tipText = "Send courtesy removal notification with invite-back link, then remove from roster.",
    },
    ["Kick Only"] = {
        normalBg = { 0.20, 0.05, 0.05, 0.95 },
        hoverBg = { 0.30, 0.08, 0.08, 1.00 },
        normalEdge = { 0.95, 0.20, 0.20, 1.00 },
        hoverEdge = { 1.00, 0.35, 0.35, 1.00 },
        normalTextColor = { 1, 0.25, 0.25, 1 },
        hoverTextColor = { 1, 0.50, 0.50, 1 },
        tipTitle = "Action: Kick Only",
        tipText = "Immediately remove from guild roster without sending in-game mail.",
    },
    ["Exempt [LOA]"] = {
        normalBg = { 0.04, 0.14, 0.12, 0.90 },
        hoverBg = { 0.06, 0.22, 0.18, 0.98 },
        normalEdge = { 0.00, 0.85, 0.75, 0.90 },
        hoverEdge = { 0.20, 1.00, 0.90, 1.00 },
        normalTextColor = { 0, 1, 0.8, 1 },
        hoverTextColor = { 0.4, 1, 0.9, 1 },
        tipTitle = "Action: Exempt [LOA]",
        tipText = "Mark member with Leave of Absence tag in guild note to prevent future audit flagging.",
    },
    ["Void / Hide"] = {
        normalBg = { 0.12, 0.06, 0.18, 0.90 },
        hoverBg = { 0.18, 0.10, 0.26, 0.98 },
        normalEdge = { 0.70, 0.40, 0.95, 0.90 },
        hoverEdge = { 0.85, 0.55, 1.00, 1.00 },
        normalTextColor = { 0.7, 0.5, 1, 1 },
        hoverTextColor = { 0.85, 0.7, 1, 1 },
        tipTitle = "Action: Void / Hide",
        tipText = "Permanently exclude this member (@Account) from audit lists across all sessions.",
    },
}

local function ApplyAuditActionStyle(btn, actionName)
    if not btn then return end
    local theme = AUDIT_ACTION_THEMES[actionName] or AUDIT_ACTION_THEMES["Warn Mail"]
    FR:UpdateTactileTheme(btn, theme)
    btn:SetText(actionName .. " v")
end

--[[ =========================================================================
     AUDITOR DATA ENGINE
========================================================================= ]]--

-- Memoized bank deposits per guild (invalidated canonically by FissalRelay.lua's FR:InvalidateDepositCache)
FR.depositCache = FR.depositCache or {}

function FR:GetMemberDeposits(guildId, scanWindowDays)
    local windowDays = tonumber(scanWindowDays) or 14
    local windowKey = tostring(windowDays)
    if self.depositCache[guildId] and self.depositCache[guildId][windowKey] then
        return self.depositCache[guildId][windowKey]
    end

    local cutoffTs = (windowDays > 0) and (GetTimeStamp() - (windowDays * 86400)) or 0
    local lookup = {}
    local bucket = self.GetGuildDepositsBucket and self:GetGuildDepositsBucket(guildId) or nil
    if bucket then
        for i = 1, #bucket do
            local dep = bucket[i]
            if dep.depositor then
                local depTs = tonumber(dep.timestamp) or 0
                if depTs >= cutoffTs then
                    local lowerDep = string.gsub(string.lower(dep.depositor), "^@", "")
                    local newTotal = (lookup[lowerDep] or 0) + (dep.amount or 0)
                    lookup[lowerDep] = newTotal
                    lookup["@" .. lowerDep] = newTotal
                end
            end
        end
    elseif self.savedVars and self.savedVars.staff and self.savedVars.staff.bankDeposits then
        for _, dep in pairs(self.savedVars.staff.bankDeposits) do
            if dep.guildId == guildId and dep.depositor then
                local depTs = tonumber(dep.timestamp) or 0
                if depTs >= cutoffTs then
                    local lowerDep = string.gsub(string.lower(dep.depositor), "^@", "")
                    local newTotal = (lookup[lowerDep] or 0) + (dep.amount or 0)
                    lookup[lowerDep] = newTotal
                    lookup["@" .. lowerDep] = newTotal
                end
            end
        end
    end
    if not self.depositCache[guildId] then
        self.depositCache[guildId] = {}
    end
    self.depositCache[guildId][windowKey] = lookup
    return lookup
end

function FR:RunRosterAudit()
    self._auditDetailedSalesCache = {}
    local guildId = self:ResolveGuildId(self.selectedGuildIndex)
    if not guildId or guildId == 0 then
        self.auditFilteredMembers = {}
        self.auditTotalMembers = 0
        self.auditExcusedCount = 0
        self.auditOfficerCount = 0
        self.auditShieldedCount = 0
        return
    end
    local guildName = GetGuildName(guildId) or ("Guild " .. tostring(guildId))
    local memberCount = GetNumGuildMembers(guildId)
    local filterDays = tonumber(self.auditFilterDays)
    if filterDays == nil then filterDays = 14 end
    local cutoffSecs = filterDays * 86400
    local statusFilter = self.auditStatusFilter or "all"

    local duesRule = self.GetRedfurDuesRule and self:GetRedfurDuesRule(guildId) or { windowDays = 10 }
    local scanWindowDays = math.max(filterDays > 0 and filterDays or 14, duesRule.windowDays or 10)

    -- Retrieve memoized deposit lookup for this guild and window (case-insensitive)
    local depositsByMember = self:GetMemberDeposits(guildId, scanWindowDays)
    -- Retrieve member sales lookup for this guild (case-insensitive)
    local salesByMember = self.GetMemberSales and self:GetMemberSales(guildId, scanWindowDays) or {}

    local myDisplayName = string.lower(string.gsub(GetDisplayName() or "", "^@", ""))
    local myMemberIdx = GetGuildMemberIndexFromDisplayName and GetGuildMemberIndexFromDisplayName(guildId, GetDisplayName())
    local myRankIndex = 99
    if myMemberIdx and myMemberIdx > 0 then
        local _, _, mRank = GetGuildMemberInfo(guildId, myMemberIdx)
        if mRank and mRank > 0 then myRankIndex = mRank end
    else
        self.PrintChat(string.format("|cFF9900[Safety Notice]|r Could not resolve rank for %s in %s; kick candidate listing disabled for safety.", myDisplayName, guildName))
    end

    local rawInactives = {}
    local excusedCount = 0
    local officerCount = 0
    local shieldedSellerCount = 0
    local rankCache = {}

    for m = 1, memberCount do
        local name, note, rankIndex, playerStatus, secsSinceLogoff = GetGuildMemberInfo(guildId, m)
        local isOffline = (playerStatus == PLAYER_STATUS_OFFLINE) or (secsSinceLogoff and secsSinceLogoff > 0)

        if (filterDays == 0) or (isOffline and secsSinceLogoff and secsSinceLogoff >= cutoffSecs) then
            local days = isOffline and math.floor((secsSinceLogoff or 0) / 86400) or 0
            local rankName = rankCache[rankIndex]
            if rankName == nil then
                rankName = ResolveRankDisplayName(guildId, rankIndex)
                rankCache[rankIndex] = rankName
            end
            local isLeaderOrOfficer = (rankIndex and rankIndex <= 2)

            local rawName = name or ""
            local cleanName = (rawName:sub(1,1) == "@") and rawName:sub(2) or rawName
            local lowerName = string.lower(cleanName)

            -- Sales & Deposits
            local sRec = salesByMember[lowerName] or { count = 0, gold = 0, lastSaleTs = 0 }
            local mDeposits = depositsByMember[lowerName] or 0
            local duesMet, duesReason = false, ""
            if self.EvaluateRedfurDues then
                duesMet, duesReason = self:EvaluateRedfurDues(guildId, name, mDeposits, sRec.count, sRec.gold)
            else
                duesMet = (sRec.count > 0 or mDeposits > 0)
                duesReason = duesMet and "Active" or "Unmet"
            end

            -- Word-boundary LOA / Excused & [PERM] Permanent Member detection
            local noteLower = string.lower(note or "")
            local isLOA = IsAuditLOANote(note)
            local isPerm = IsAuditPermNote(note)

            if isLeaderOrOfficer then officerCount = officerCount + 1 end
            if isLOA or isPerm then excusedCount = excusedCount + 1 end

            local memberIsGM = (IsGuildRankGuildMaster and IsGuildRankGuildMaster(guildId, rankIndex)) or (rankIndex == 1)

            local passFilter = true
            -- Permanent Void / Exclusion Guard
            local exclusions = self.savedVars and self.savedVars.auditExclusions and self.savedVars.auditExclusions[guildId]
            if exclusions and (exclusions[lowerName] or exclusions["@" .. lowerName]) then
                passFilter = false
            end

            -- Unconditional Guard (Fable 5.1 B1): Never list GM, executing staff account, or members at/above executor rank for kick
            if lowerName == myDisplayName or memberIsGM or (not rankIndex) or (rankIndex <= myRankIndex) then
                passFilter = false
            end
            -- Enforce [PERM]/Founder/Core/VIP/Staff shielding from purge candidates
            if isPerm and statusFilter ~= "met" then
                passFilter = false
            end
            if self.auditExcludeOfficers and isLeaderOrOfficer then
                passFilter = false
            end
            if self.auditExcludeLOA and isLOA then
                passFilter = false
            end

            -- Invisible Player Protection: Shield active sellers from purge (unless explicitly inspecting Dues Met)
            if statusFilter ~= "met" and self.auditShieldActiveSellers and (sRec.count > 0 or duesMet) then
                shieldedSellerCount = shieldedSellerCount + 1
                passFilter = false
            end

            -- Dues Status Pill Filter
            if statusFilter == "unmet" and duesMet then
                passFilter = false
            elseif statusFilter == "met" and not duesMet then
                passFilter = false
            end

            -- Rank Filter (e.g. "all" or specific rank name or index)
            if self.auditRankFilter and self.auditRankFilter ~= "all" then
                local rankMatches = (tostring(rankIndex) == tostring(self.auditRankFilter)) or
                                    (string.lower(rankName or "") == string.lower(self.auditRankFilter))
                if not rankMatches then
                    passFilter = false
                end
            end

            if passFilter then
                -- Text search filter
                if self.auditSearchQuery and self.auditSearchQuery ~= "" then
                    local q = string.lower(self.auditSearchQuery)
                    local nameMatch = string.find(string.lower(name or ""), q, 1, true)
                    local noteMatch = string.find(noteLower, q, 1, true)
                    if not nameMatch and not noteMatch then
                        passFilter = false
                    end
                end
            end

            if passFilter then
                local cleanRank = (rankName and rankName ~= "") and rankName or string.format("Rank %d", rankIndex or 0)
                table.insert(rawInactives, {
                    guildId = guildId,
                    name = name or "@Unknown",
                    note = note or "",
                    rank = cleanRank,
                    rankIndex = rankIndex or 0,
                    days = days,
                    isOnline = not isOffline,
                    isLOA = isLOA,
                    isPerm = isPerm,
                    isOfficer = isLeaderOrOfficer,
                    deposits = mDeposits,
                    salesCount = sRec.count,
                    salesGold = sRec.gold,
                    duesMet = duesMet,
                    duesReason = duesReason,
                })
            end
        end
    end

    self.auditFilteredMembers = rawInactives
    self:SortAuditorMembers()
    self.auditTotalMembers = memberCount
    self.auditExcusedCount = excusedCount
    self.auditOfficerCount = officerCount
    self.auditShieldedCount = shieldedSellerCount

    -- Save lean shallow-copied audit snapshot (NEVER alias self.auditFilteredMembers into SavedVariables!)
    local isUnfiltered = (filterDays > 0) and (statusFilter == "all") and ((self.auditSearchQuery or "") == "") and ((self.auditRankFilter or "all") == "all")
    if isUnfiltered and self.savedVars and self.savedVars.staff then
        if not self.savedVars.staff.inactivityAudits then
            self.savedVars.staff.inactivityAudits = {}
        end
        local exportMembers = {}
        for idx = 1, #rawInactives do
            local item = rawInactives[idx]
            exportMembers[idx] = {
                name = item.name,
                note = item.note,
                rank = item.rank,
                rankIndex = item.rankIndex,
                days = item.days,
                isOnline = item.isOnline,
                isLOA = item.isLOA,
                isOfficer = item.isOfficer,
                deposits = item.deposits,
                salesCount = item.salesCount,
                salesGold = item.salesGold,
                duesMet = item.duesMet,
                duesReason = item.duesReason,
            }
        end
        self.savedVars.staff.inactivityAudits[tostring(guildId)] = {
            guildId = guildId,
            guildName = guildName,
            auditedAt = GetTimeStamp(),
            minDays = filterDays,
            totalMembers = memberCount,
            inactiveCount = #exportMembers,
            shieldedSellers = shieldedSellerCount,
            members = exportMembers,
        }
    end

    local voidedCount = 0
    if self.savedVars and self.savedVars.auditExclusions and self.savedVars.auditExclusions[guildId] then
        for _ in pairs(self.savedVars.auditExclusions[guildId]) do
            voidedCount = voidedCount + 1
        end
    end
    self.auditVoidedCount = voidedCount
    if self.auditExclusionsBtn then
        self.auditExclusionsBtn:SetText(string.format("Void (%d)", voidedCount))
    end
end

--[[ =========================================================================
     AUDITOR UI CONSTRUCTION
========================================================================= ]]--

function FR:BuildAuditorUI(parent)
    local wm = WINDOW_MANAGER
    local panel = wm:CreateControl("FissalRelay_Console_Tab3", parent, CT_CONTROL)
    panel:SetAnchorFill()
    panel:SetHidden(true)
    self.consoleTabs[3] = panel

    -- 1. Backdrop Card
    local card = wm:CreateControl("$(parent)_Card", panel, CT_BACKDROP)
    card:SetAnchorFill()
    card:SetCenterColor(0.06, 0.06, 0.08, 0.85)
    card:SetEdgeColor(0.30, 0.25, 0.18, 0.70)
    card:SetEdgeTexture("", 8, 1, 0)

    -- =====================================================================
    -- 2A. Toolbar Row 1: Offline Thresholds + Dues Status Pills + Search
    -- =====================================================================
    local daysLbl = wm:CreateControl("$(parent)_DaysLbl", card, CT_LABEL)
    daysLbl:SetAnchor(TOPLEFT, card, TOPLEFT, 10, 10)
    daysLbl:SetFont("ZoFontGameSmall")
    daysLbl:SetText("|c888888Min Offline:|r")
    self.auditDaysLbl = daysLbl

    self.auditDayBtns = {}
    local dayOptions = {
        { days = 0, label = "All", tip = "Inspect all eligible roster members (online & offline) for weekly dues and sales." },
        { days = 7, label = "7d", tip = "Show members offline for 7 or more days." },
        { days = 14, label = "14d", tip = "Show members offline for 14 or more days (standard check-in threshold)." },
        { days = 21, label = "21d", tip = "Show members offline for 21 or more days." },
        { days = 30, label = "30d", tip = "Show members offline for 30 or more days (standard purge threshold)." },
    }
    for idx, opt in ipairs(dayOptions) do
        local d = opt.days
        local btn = wm:CreateControl("$(parent)_DayBtn_" .. d, card, CT_BUTTON)
        btn:SetAnchor(TOPLEFT, card, TOPLEFT, 86 + (idx - 1) * 38, 7)
        btn:SetDimensions(34, 22)
        btn:SetFont("ZoFontGameSmall")
        btn:SetText(opt.label)
        self:StyleTactileButton(btn, {
            normalBg = { 0.06, 0.06, 0.08, 0.80 },
            hoverBg = { 0.14, 0.12, 0.06, 0.95 },
            normalEdge = { 0.35, 0.28, 0.18, 0.60 },
            hoverEdge = { 0.90, 0.70, 0.20, 1.0 },
            normalTextColor = { 0.7, 0.7, 0.7, 1 },
            hoverTextColor = { 1, 0.9, 0.4, 1 },
            tooltipTitle = d == 0 and "Filter: Full Roster" or string.format("Filter: %d+ Days Offline", d),
            tooltipText = opt.tip,
        })
        btn:SetHandler("OnClicked", function()
            self.auditFilterDays = d
            self:UpdateAuditorUI()
        end)
        self.auditDayBtns[d] = btn
    end

    -- Dues Status Filter Pills: [All | Unmet Dues | Met]
    local duesFilterLbl = wm:CreateControl("$(parent)_DuesFilterLbl", card, CT_LABEL)
    duesFilterLbl:SetAnchor(TOPLEFT, card, TOPLEFT, 290, 10)
    duesFilterLbl:SetFont("ZoFontGameSmall")
    duesFilterLbl:SetText("|c888888Dues:|r")
    self.auditDuesFilterLbl = duesFilterLbl

    self.auditStatusBtns = {}
    local statusOptions = {
        { key = "all", label = "All", width = 46, tip = "Show members regardless of weekly dues status." },
        { key = "unmet", label = "Unmet Dues", width = 92, tip = "Show only members who have NOT met weekly sales/bank dues." },
        { key = "met", label = "Met", width = 52, tip = "Show members who have met weekly guild dues via sales or bank deposits." },
    }
    local pillX = 332
    for _, sOpt in ipairs(statusOptions) do
        local sKey = sOpt.key
        local sBtn = wm:CreateControl("$(parent)_StatusPill_" .. sKey, card, CT_BUTTON)
        sBtn:SetAnchor(TOPLEFT, card, TOPLEFT, pillX, 7)
        sBtn:SetDimensions(sOpt.width, 22)
        sBtn:SetFont("ZoFontGameSmall")
        sBtn:SetText(sOpt.label)
        self:StyleTactileButton(sBtn, {
            normalBg = { 0.06, 0.06, 0.08, 0.82 },
            hoverBg = { 0.14, 0.12, 0.06, 0.95 },
            normalEdge = { 0.35, 0.28, 0.18, 0.65 },
            hoverEdge = { 0.90, 0.70, 0.20, 1.0 },
            normalTextColor = { 0.72, 0.72, 0.72, 1 },
            hoverTextColor = { 1, 0.92, 0.45, 1 },
            tooltipTitle = "Dues Filter: " .. sOpt.label,
            tooltipText = sOpt.tip,
        })
        sBtn:SetHandler("OnClicked", function()
            self.auditStatusFilter = sKey
            self:UpdateAuditorUI()
        end)
        self.auditStatusBtns[sKey] = sBtn
        pillX = pillX + sOpt.width + 6
    end

    -- Search Box Container (Row 1 Right, generous 196px width)
    local searchBg = wm:CreateControlFromVirtual("$(parent)_SearchBg", card, "ZO_EditBackdrop")
    searchBg:SetAnchor(TOPRIGHT, card, TOPRIGHT, -12, 6)
    searchBg:SetDimensions(196, 24)

    local searchBox = wm:CreateControlFromVirtual("$(parent)_Search", searchBg, "ZO_DefaultEditForBackdrop")
    searchBox:SetAnchorFill()
    searchBox:SetFont("ZoFontGameSmall")
    searchBox:SetTextType(TEXT_TYPE_ALL)
    searchBox:SetDefaultText("Search @member or note...")
    searchBox:SetHandler("OnTextChanged", function(ctrl)
        self.auditSearchQuery = ctrl:GetText()
        EVENT_MANAGER:UnregisterForUpdate("FissalRelay_AuditSearchDebounce")
        EVENT_MANAGER:RegisterForUpdate("FissalRelay_AuditSearchDebounce", 150, function()
            EVENT_MANAGER:UnregisterForUpdate("FissalRelay_AuditSearchDebounce")
            if not self.consoleWindow or (self.consoleWindow.IsHidden and self.consoleWindow:IsHidden()) then
                return
            end
            if self.activeConsoleTab ~= 3 then
                return
            end
            self:UpdateAuditorUI()
        end)
    end)
    self.auditSearchBox = searchBox

    -- =====================================================================
    -- 2B. Toolbar Row 2: Protection Toggles + Rank Filter + Batch Actions
    -- =====================================================================
    local filterRowLbl = wm:CreateControl("$(parent)_FilterRowLbl", card, CT_LABEL)
    filterRowLbl:SetAnchor(TOPLEFT, card, TOPLEFT, 10, 38)
    filterRowLbl:SetFont("ZoFontGameSmall")
    filterRowLbl:SetText("|c888888Shields:|r")
    self.auditFilterRowLbl = filterRowLbl

    local offToggle = wm:CreateControl("$(parent)_OffToggle", card, CT_BUTTON)
    offToggle:SetAnchor(TOPLEFT, card, TOPLEFT, 68, 35)
    offToggle:SetDimensions(88, 22)
    offToggle:SetFont("ZoFontGameSmall")
    offToggle:SetText("No Officers")
    self:StyleTactileButton(offToggle, {
        normalBg = { 0.04, 0.12, 0.08, 0.85 },
        hoverBg = { 0.06, 0.18, 0.12, 0.95 },
        normalEdge = { 0.20, 0.75, 0.35, 0.80 },
        hoverEdge = { 0.30, 1.00, 0.50, 1.00 },
        normalTextColor = { 0.3, 1, 0.5, 1 },
        hoverTextColor = { 0.6, 1, 0.7, 1 },
        tooltipTitle = "Exclude Officers",
        tooltipText = "Hide Guild Master and Officer ranks (Ranks 1 & 2) from purge list.",
    })
    offToggle:SetHandler("OnClicked", function()
        self.auditExcludeOfficers = not self.auditExcludeOfficers
        self:UpdateAuditorUI()
    end)
    self.auditOffToggle = offToggle

    local loaToggle = wm:CreateControl("$(parent)_LoaToggle", card, CT_BUTTON)
    loaToggle:SetAnchor(LEFT, offToggle, RIGHT, 6, 0)
    loaToggle:SetDimensions(80, 22)
    loaToggle:SetFont("ZoFontGameSmall")
    loaToggle:SetText("No [LOA]")
    self:StyleTactileButton(loaToggle, {
        normalBg = { 0.04, 0.12, 0.08, 0.85 },
        hoverBg = { 0.06, 0.18, 0.12, 0.95 },
        normalEdge = { 0.20, 0.75, 0.35, 0.80 },
        hoverEdge = { 0.30, 1.00, 0.50, 1.00 },
        normalTextColor = { 0.3, 1, 0.5, 1 },
        hoverTextColor = { 0.6, 1, 0.7, 1 },
        tooltipTitle = "Exclude [LOA]",
        tooltipText = "Hide members whose member notes contain [LOA], [E], break, or vacation tags.",
    })
    loaToggle:SetHandler("OnClicked", function()
        self.auditExcludeLOA = not self.auditExcludeLOA
        self:UpdateAuditorUI()
    end)
    self.auditLoaToggle = loaToggle

    local shieldToggle = wm:CreateControl("$(parent)_ShieldToggle", card, CT_BUTTON)
    shieldToggle:SetAnchor(LEFT, loaToggle, RIGHT, 6, 0)
    shieldToggle:SetDimensions(102, 22)
    shieldToggle:SetFont("ZoFontGameSmall")
    shieldToggle:SetText("Shield Sellers")
    self:StyleTactileButton(shieldToggle, {
        normalBg = { 0.04, 0.12, 0.14, 0.85 },
        hoverBg = { 0.06, 0.18, 0.20, 0.95 },
        normalEdge = { 0.0, 0.75, 0.85, 0.80 },
        hoverEdge = { 0.0, 1.00, 0.95, 1.00 },
        normalTextColor = { 0, 1, 0.9, 1 },
        hoverTextColor = { 0.4, 1, 1, 1 },
        tooltipTitle = "Shield Active Sellers (Invisible Players)",
        tooltipText = "Do not flag or kick players who appear offline if they have actively made sales or met guild dues in the active window.",
    })
    shieldToggle:SetHandler("OnClicked", function()
        self.auditShieldActiveSellers = not self.auditShieldActiveSellers
        self:UpdateAuditorUI()
    end)
    self.auditShieldToggle = shieldToggle

    local rankBtn = wm:CreateControl("$(parent)_RankFilterBtn", card, CT_BUTTON)
    rankBtn:SetAnchor(LEFT, shieldToggle, RIGHT, 6, 0)
    rankBtn:SetDimensions(114, 22)
    rankBtn:SetFont("ZoFontGameSmall")
    rankBtn:SetText("Rank: All")
    self:StyleTactileButton(rankBtn, {
        normalBg = { 0.10, 0.08, 0.14, 0.85 },
        hoverBg = { 0.16, 0.12, 0.22, 0.95 },
        normalEdge = { 0.60, 0.40, 0.85, 0.80 },
        hoverEdge = { 0.80, 0.50, 1.00, 1.00 },
        normalTextColor = { 0.85, 0.70, 1, 1 },
        hoverTextColor = { 1, 0.85, 1, 1 },
        tooltipTitle = "Rank Filter",
        tooltipText = "Filter table by specific guild rank (click to cycle through ranks).",
    })
    rankBtn:SetHandler("OnClicked", function()
        self:CycleAuditRankFilter()
    end)
    self.auditRankFilterBtn = rankBtn

    -- Row 2 Right Action Buttons: [Void (0)] [Refresh] [Batch Run]
    local batchBtn = wm:CreateControl("$(parent)_BatchBtn", card, CT_BUTTON)
    batchBtn:SetAnchor(TOPRIGHT, card, TOPRIGHT, -12, 35)
    batchBtn:SetDimensions(94, 22)
    batchBtn:SetFont("ZoFontGameBold")
    batchBtn:SetText("Batch Run")
    self:StyleTactileButton(batchBtn, {
        normalBg = { 0.18, 0.10, 0.04, 0.90 },
        hoverBg = { 0.26, 0.15, 0.06, 0.98 },
        normalEdge = { 0.90, 0.55, 0.15, 0.90 },
        hoverEdge = { 1.00, 0.75, 0.20, 1.00 },
        normalTextColor = { 1, 0.85, 0.20, 1 },
        hoverTextColor = { 1, 0.95, 0.50, 1 },
        tooltipTitle = "Batch Auto-Process",
        tooltipText = "Sequentially execute all selected/staged actions with safe 1.85s pacing and live progress.",
    })
    batchBtn:SetHandler("OnClicked", function()
        self:StartAuditBatch()
    end)
    self.auditBatchBtn = batchBtn

    local refreshBtn = wm:CreateControl("$(parent)_RefreshBtn", card, CT_BUTTON)
    refreshBtn:SetAnchor(RIGHT, batchBtn, LEFT, -6, 0)
    refreshBtn:SetDimensions(78, 22)
    refreshBtn:SetFont("ZoFontGameSmall")
    refreshBtn:SetText("Run Audit")
    self:StyleTactileButton(refreshBtn, {
        normalBg = { 0.05, 0.14, 0.10, 0.88 },
        hoverBg = { 0.08, 0.22, 0.15, 0.98 },
        normalEdge = { 0.20, 0.80, 0.45, 0.85 },
        hoverEdge = { 0.35, 1.00, 0.60, 1.00 },
        normalTextColor = { 0.4, 0.95, 0.65, 1 },
        hoverTextColor = { 1, 1, 1, 1 },
        tooltipTitle = "Re-Scan Guild Roster",
        tooltipText = "Re-evaluate offline durations, sales velocity, and bank deposits for the selected guild.",
    })
    refreshBtn:SetHandler("OnClicked", function()
        self:UpdateAuditorUI()
    end)
    self.auditRefreshBtn = refreshBtn

    local exclusionsBtn = wm:CreateControl("$(parent)_ExclusionsBtn", card, CT_BUTTON)
    exclusionsBtn:SetAnchor(RIGHT, refreshBtn, LEFT, -6, 0)
    exclusionsBtn:SetDimensions(84, 22)
    exclusionsBtn:SetFont("ZoFontGameSmall")
    exclusionsBtn:SetText("Void (0)")
    self:StyleTactileButton(exclusionsBtn, {
        normalBg = { 0.10, 0.06, 0.16, 0.85 },
        hoverBg = { 0.16, 0.10, 0.24, 0.95 },
        normalEdge = { 0.60, 0.35, 0.85, 0.80 },
        hoverEdge = { 0.80, 0.50, 1.00, 1.00 },
        normalTextColor = { 0.75, 0.55, 1, 1 },
        hoverTextColor = { 0.90, 0.75, 1, 1 },
        tooltipTitle = "Permanent Void Registry",
        tooltipText = "View and unhide members permanently excluded from inactivity auditing.",
    })
    exclusionsBtn:SetHandler("OnClicked", function()
        self:ToggleAuditExclusionsDrawer()
    end)
    self.auditExclusionsBtn = exclusionsBtn

    -- =====================================================================
    -- 3. Table Column Headers (Aligned to ZO_ScrollList Contents Area)
    -- =====================================================================
    local headerY = 64
    local colHeader = wm:CreateControl("$(parent)_Header", card, CT_BACKDROP)
    colHeader:SetAnchor(TOPLEFT, card, TOPLEFT, 10, headerY)
    colHeader:SetAnchor(TOPRIGHT, card, TOPRIGHT, -26, headerY)
    colHeader:SetHeight(22)
    colHeader:SetCenterColor(0.10, 0.10, 0.14, 0.90)
    colHeader:SetEdgeColor(0.25, 0.20, 0.15, 0.60)
    colHeader:SetEdgeTexture("", 8, 1, 0)
    self.auditColHeader = colHeader

    local h1 = wm:CreateControl("$(parent)_H1", colHeader, CT_LABEL)
    h1:SetAnchor(LEFT, colHeader, LEFT, 10, 0)
    h1:SetFont("ZoFontGameBold")
    h1:SetText(ColorText("MEMBER", "FF9900"))
    h1:SetMouseEnabled(true)
    h1:SetHandler("OnMouseDown", function()
        if self.auditSortBy == "name" then self.auditSortAsc = not self.auditSortAsc else self.auditSortBy = "name"; self.auditSortAsc = true end
        self:UpdateAuditorUI(true)
    end)
    self.auditHdrMember = h1

    local h2 = wm:CreateControl("$(parent)_H2", colHeader, CT_LABEL)
    h2:SetAnchor(LEFT, colHeader, LEFT, 198, 0)
    h2:SetFont("ZoFontGameBold")
    h2:SetText(ColorText("RANK", "00FFCC"))
    h2:SetMouseEnabled(true)
    h2:SetHandler("OnMouseDown", function()
        if self.auditSortBy == "rank" then self.auditSortAsc = not self.auditSortAsc else self.auditSortBy = "rank"; self.auditSortAsc = true end
        self:UpdateAuditorUI(true)
    end)
    self.auditHdrRank = h2

    local h3 = wm:CreateControl("$(parent)_H3", colHeader, CT_LABEL)
    h3:SetAnchor(LEFT, colHeader, LEFT, 316, 0)
    h3:SetFont("ZoFontGameBold")
    h3:SetText(ColorText("OFFLINE", "FFD700"))
    h3:SetMouseEnabled(true)
    h3:SetHandler("OnMouseDown", function()
        if self.auditSortBy == "days" then self.auditSortAsc = not self.auditSortAsc else self.auditSortBy = "days"; self.auditSortAsc = false end
        self:UpdateAuditorUI(true)
    end)
    self.auditHdrOffline = h3

    local h4 = wm:CreateControl("$(parent)_H4", colHeader, CT_LABEL)
    h4:SetAnchor(LEFT, colHeader, LEFT, 390, 0)
    h4:SetFont("ZoFontGameBold")
    h4:SetText(ColorText("SALES", "59E08A"))
    h4:SetMouseEnabled(true)
    h4:SetHandler("OnMouseDown", function()
        if self.auditSortBy == "sales" then self.auditSortAsc = not self.auditSortAsc else self.auditSortBy = "sales"; self.auditSortAsc = false end
        self:UpdateAuditorUI(true)
    end)
    self.auditHdrSales = h4

    local h5 = wm:CreateControl("$(parent)_H5", colHeader, CT_LABEL)
    h5:SetAnchor(LEFT, colHeader, LEFT, 480, 0)
    h5:SetFont("ZoFontGameBold")
    h5:SetText(ColorText("DUES", "59E08A"))
    h5:SetMouseEnabled(true)
    h5:SetHandler("OnMouseDown", function()
        if self.auditSortBy == "dues" then self.auditSortAsc = not self.auditSortAsc else self.auditSortBy = "dues"; self.auditSortAsc = false end
        self:UpdateAuditorUI(true)
    end)
    self.auditHdrDues = h5

    local h6 = wm:CreateControl("$(parent)_H6", colHeader, CT_LABEL)
    h6:SetAnchor(LEFT, colHeader, LEFT, 566, 0)
    h6:SetFont("ZoFontGameBold")
    h6:SetText(ColorText("NOTE / MAIL", "00FFCC"))

    local h8 = wm:CreateControl("$(parent)_H8", colHeader, CT_LABEL)
    h8:SetAnchor(LEFT, colHeader, LEFT, 688, 0)
    h8:SetFont("ZoFontGameBold")
    h8:SetText(ColorText("ACTION / DISPATCH", "FF9900"))

    -- =====================================================================
    -- 4. Pooled Virtual ZO_ScrollList with Burnished-Brass Scrollbar
    -- =====================================================================
    local scrollList = self:CreateBrassScrollList(
        "FissalRelay_AuditScrollList",
        card,
        32,
        function(row)
            local nameLbl = wm:CreateControl("$(parent)_Name", row, CT_LABEL)
            nameLbl:SetAnchor(LEFT, row, LEFT, 10, 0)
            nameLbl:SetDimensions(182, 22)
            nameLbl:SetFont("ZoFontGameMedium")
            nameLbl:SetMaxLineCount(1)
            nameLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
            nameLbl:SetVerticalAlignment(TEXT_ALIGN_CENTER)
            row.nameLbl = nameLbl

            local rankLbl = wm:CreateControl("$(parent)_Rank", row, CT_LABEL)
            rankLbl:SetAnchor(LEFT, row, LEFT, 198, 0)
            rankLbl:SetDimensions(112, 22)
            rankLbl:SetFont("ZoFontGameSmall")
            rankLbl:SetMaxLineCount(1)
            rankLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
            rankLbl:SetVerticalAlignment(TEXT_ALIGN_CENTER)
            row.rankLbl = rankLbl

            local daysLbl = wm:CreateControl("$(parent)_Days", row, CT_LABEL)
            daysLbl:SetAnchor(LEFT, row, LEFT, 316, 0)
            daysLbl:SetDimensions(68, 22)
            daysLbl:SetFont("ZoFontGameBold")
            daysLbl:SetVerticalAlignment(TEXT_ALIGN_CENTER)
            daysLbl:SetMaxLineCount(1)
            daysLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
            row.daysLbl = daysLbl

            local salesLbl = wm:CreateControl("$(parent)_Sales", row, CT_LABEL)
            salesLbl:SetAnchor(LEFT, row, LEFT, 390, 0)
            salesLbl:SetDimensions(84, 22)
            salesLbl:SetFont("ZoFontGameSmall")
            salesLbl:SetVerticalAlignment(TEXT_ALIGN_CENTER)
            salesLbl:SetMaxLineCount(1)
            salesLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
            row.salesLbl = salesLbl

            local duesLbl = wm:CreateControl("$(parent)_Dues", row, CT_LABEL)
            duesLbl:SetAnchor(LEFT, row, LEFT, 480, 0)
            duesLbl:SetDimensions(80, 22)
            duesLbl:SetFont("ZoFontGameSmall")
            duesLbl:SetVerticalAlignment(TEXT_ALIGN_CENTER)
            duesLbl:SetMaxLineCount(1)
            duesLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
            row.duesLbl = duesLbl

            local noteLbl = wm:CreateControl("$(parent)_Note", row, CT_LABEL)
            noteLbl:SetAnchor(LEFT, row, LEFT, 566, 0)
            noteLbl:SetDimensions(116, 22)
            noteLbl:SetFont("ZoFontGameSmall")
            noteLbl:SetVerticalAlignment(TEXT_ALIGN_CENTER)
            noteLbl:SetMaxLineCount(1)
            noteLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
            row.noteLbl = noteLbl

            local actionBtn = wm:CreateControl("$(parent)_ActionBtn", row, CT_BUTTON)
            actionBtn:SetAnchor(LEFT, row, LEFT, 688, 0)
            actionBtn:SetDimensions(126, 22)
            actionBtn:SetFont("ZoFontGameSmall")
            row.actionIndex = 1
            row.selectedAction = "Warn Mail"
            self:StyleTactileButton(actionBtn, AUDIT_ACTION_THEMES["Warn Mail"])
            ApplyAuditActionStyle(actionBtn, "Warn Mail")
            actionBtn:SetHandler("OnClicked", function()
                row.actionIndex = (row.actionIndex % #AUDIT_ACTIONS) + 1
                row.selectedAction = AUDIT_ACTIONS[row.actionIndex]
                ApplyAuditActionStyle(actionBtn, row.selectedAction)
                if row.memberData then
                    row.memberData.stagedAction = row.selectedAction
                end
            end)
            row.actionBtn = actionBtn

            local applyBtn = wm:CreateControl("$(parent)_ApplyBtn", row, CT_BUTTON)
            applyBtn:SetAnchor(LEFT, actionBtn, RIGHT, 6, 0)
            applyBtn:SetDimensions(64, 22)
            applyBtn:SetFont("ZoFontGameBold")
            applyBtn:SetText("Apply")
            self:StyleTactileButton(applyBtn, {
                normalBg = { 0.04, 0.14, 0.10, 0.90 },
                hoverBg = { 0.06, 0.20, 0.14, 0.98 },
                normalEdge = { 0.20, 0.80, 0.40, 0.85 },
                hoverEdge = { 0.30, 1.00, 0.50, 1.00 },
                normalTextColor = { 0.3, 1, 0.5, 1 },
                hoverTextColor = { 0.6, 1, 0.7, 1 },
                tooltipTitle = "Apply Action",
                tooltipText = "Execute the selected action on this member with safe confirmation.",
            })
            row.applyBtn = applyBtn
        end,
        function(row, m)
            if not m then return end
            self:BindAuditorRow(row, m)
        end
    )
    scrollList:SetAnchor(TOPLEFT, card, TOPLEFT, 10, headerY + 24)
    scrollList:SetAnchor(BOTTOMRIGHT, card, BOTTOMRIGHT, -10, -36)
    self.auditScrollList = scrollList
    self.auditCard = card
    self.auditScrollTopY = headerY + 24

    -- =====================================================================
    -- 5. Bottom Status & Export Bar
    -- =====================================================================
    local footerY = -8
    local exportBtn = wm:CreateControl("$(parent)_ExportBtn", card, CT_BUTTON)
    exportBtn:SetAnchor(BOTTOMRIGHT, card, BOTTOMRIGHT, -12, footerY + 2)
    exportBtn:SetDimensions(116, 22)
    exportBtn:SetFont("ZoFontGameSmall")
    exportBtn:SetText("Export to Chat")
    self:StyleTactileButton(exportBtn, {
        normalBg = { 0.12, 0.10, 0.04, 0.90 },
        hoverBg = { 0.18, 0.14, 0.06, 0.98 },
        normalEdge = { 0.75, 0.55, 0.10, 0.80 },
        hoverEdge = { 1.00, 0.85, 0.20, 1.00 },
        normalTextColor = { 1, 0.85, 0.2, 1 },
        hoverTextColor = { 1, 0.95, 0.5, 1 },
        tooltipTitle = "Export Inactivity Audit",
        tooltipText = "Print a clean summary of inactive members, sales, and bank dues to chat and SavedVariables for Discord export.",
    })
    exportBtn:SetHandler("OnClicked", function()
        self:ExportAuditToChat()
    end)
    self.auditExportBtn = exportBtn

    local pageLbl = wm:CreateControl("$(parent)_PageLbl", card, CT_LABEL)
    pageLbl:SetAnchor(RIGHT, exportBtn, LEFT, -14, 0)
    pageLbl:SetFont("ZoFontGameSmall")
    pageLbl:SetText("0 shown")
    self.auditPageLbl = pageLbl

    local statLbl = wm:CreateControl("$(parent)_StatLbl", card, CT_LABEL)
    statLbl:SetAnchor(BOTTOMLEFT, card, BOTTOMLEFT, 14, footerY)
    statLbl:SetAnchor(BOTTOMRIGHT, pageLbl, BOTTOMLEFT, -12, 0)
    statLbl:SetMaxLineCount(1)
    statLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    statLbl:SetFont("ZoFontGameSmall")
    statLbl:SetText("Roster: -- | Inactive: -- | Shielded: 0")
    self.auditStatLbl = statLbl

    self:BuildAuditBatchProgressPanel(card)
    self:BuildAuditExclusionsDrawer(card)
end

function FR:CycleAuditRankFilter()
    local guildId = self:ResolveGuildId(self.selectedGuildIndex)
    if not guildId or guildId == 0 then return end
    local numRanks = GetNumGuildRanks(guildId)

    if self.auditRankFilter == "all" then
        self.auditRankFilter = numRanks
    else
        local cur = tonumber(self.auditRankFilter) or numRanks
        cur = cur - 1
        if cur < 1 then
            self.auditRankFilter = "all"
        else
            self.auditRankFilter = cur
        end
    end

    self:UpdateAuditorUI()
end

--[[ =========================================================================
     AUDITOR RENDERING & ACTIONS
========================================================================= ]]--

function FR:SanitizeNote(note)
    if not note or note == "" then return "" end
    local s = tostring(note)
    -- 1. Strip texture tags: |t<w>:<h>:<path>|t / |T...|T (bounded so plain text between two |t substrings survives)
    s = string.gsub(s, "|[tT][%d%.%%]+:[%d%.%%]+:[^|]-|[tT]", "")
    -- 2. Strip hyperlinks: |H<type>:...|h(.-)|h -> %1
    s = string.gsub(s, "|H%d+:[^|]-|h(.-)|h", "%1")
    -- 3. Strip color codes: |c[0-9a-fA-F]{6} / |C... and |r / |R
    s = string.gsub(s, "|[cC]%x%x%x%x%x%x", "")
    s = string.gsub(s, "|[rR]", "")
    -- 4. Strip rogue pipes
    s = string.gsub(s, "|", "")
    -- 5. Flatten multiple whitespaces/newlines to single space
    s = string.gsub(s, "%s+", " ")
    -- 6. Trim edges
    s = string.gsub(s, "^%s+", "")
    s = string.gsub(s, "%s+$", "")
    return s
end

function FR:SortAuditorMembers()
    local list = self.auditFilteredMembers
    if not list or #list <= 1 then return end
    table.sort(list, function(a, b)
        local sortBy = self.auditSortBy or "days"
        local asc = self.auditSortAsc or false

        if sortBy == "rank" then
            if a.rankIndex ~= b.rankIndex then
                return asc and (a.rankIndex < b.rankIndex) or (a.rankIndex > b.rankIndex)
            end
            return a.days > b.days
        elseif sortBy == "sales" then
            if a.salesCount ~= b.salesCount then
                return asc and (a.salesCount < b.salesCount) or (a.salesCount > b.salesCount)
            end
            return a.salesGold > b.salesGold
        elseif sortBy == "dues" then
            if a.duesMet ~= b.duesMet then
                return asc and (a.duesMet and not b.duesMet) or (not a.duesMet and b.duesMet)
            end
            return a.deposits < b.deposits
        elseif sortBy == "name" then
            return asc and (a.name < b.name) or (a.name > b.name)
        else -- "days"
            return asc and (a.days < b.days) or (a.days > b.days)
        end
    end)
end

function FR:UpdateAuditorUI(sortOnly)
    if self.auditExclusionsDrawer and not self.auditExclusionsDrawer:IsHidden() then
        self:RefreshAuditExclusionsDrawer()
        return
    end

    if sortOnly and self.auditFilteredMembers then
        self:SortAuditorMembers()
    else
        self:RunRosterAudit()
    end

    local guildId = self:ResolveGuildId(self.selectedGuildIndex)

    -- Dynamic ASCII sort indicators
    local nameSort = (self.auditSortBy == "name") and (self.auditSortAsc and " ^" or " v") or ""
    local rankSort = (self.auditSortBy == "rank") and (self.auditSortAsc and " ^" or " v") or ""
    local daysSort = (self.auditSortBy == "days") and (self.auditSortAsc and " ^" or " v") or ""
    local salesSort = (self.auditSortBy == "sales") and (self.auditSortAsc and " ^" or " v") or ""
    local duesSort = (self.auditSortBy == "dues") and (self.auditSortAsc and " ^" or " v") or ""
    if self.auditHdrMember then self.auditHdrMember:SetText(ColorText("MEMBER" .. nameSort, "FF9900")) end
    if self.auditHdrRank then self.auditHdrRank:SetText(ColorText("RANK" .. rankSort, "00FFCC")) end
    if self.auditHdrOffline then self.auditHdrOffline:SetText(ColorText("OFFLINE" .. daysSort, "FFD700")) end
    if self.auditHdrSales then self.auditHdrSales:SetText(ColorText("SALES" .. salesSort, "59E08A")) end
    if self.auditHdrDues then self.auditHdrDues:SetText(ColorText("DUES" .. duesSort, "59E08A")) end

    -- Update filter button visual states
    for d, btn in pairs(self.auditDayBtns or {}) do
        if btn.bg then
            if d == self.auditFilterDays then
                btn.isCustomActive = true
                btn.bg:SetCenterColor(0.18, 0.12, 0.04, 0.95)
                btn.bg:SetEdgeColor(0.95, 0.70, 0.15, 1.0)
                btn:SetNormalFontColor(1, 0.85, 0.2, 1)
            else
                btn.isCustomActive = false
                btn.bg:SetCenterColor(0.06, 0.06, 0.08, 0.80)
                btn.bg:SetEdgeColor(0.35, 0.28, 0.18, 0.60)
                btn:SetNormalFontColor(0.6, 0.6, 0.6, 1)
            end
        end
    end

    -- Update Dues Status Pill visual states ([All | Unmet Dues | Met])
    local curStatus = self.auditStatusFilter or "all"
    for sKey, sBtn in pairs(self.auditStatusBtns or {}) do
        if sBtn.bg then
            if sKey == curStatus then
                sBtn.isCustomActive = true
                if sKey == "unmet" then
                    sBtn.bg:SetCenterColor(0.20, 0.06, 0.06, 0.95)
                    sBtn.bg:SetEdgeColor(0.95, 0.35, 0.30, 1.0)
                    sBtn:SetNormalFontColor(1, 0.55, 0.50, 1)
                elseif sKey == "met" then
                    sBtn.bg:SetCenterColor(0.04, 0.16, 0.10, 0.95)
                    sBtn.bg:SetEdgeColor(0.25, 0.90, 0.50, 1.0)
                    sBtn:SetNormalFontColor(0.35, 1, 0.60, 1)
                else
                    sBtn.bg:SetCenterColor(0.18, 0.12, 0.04, 0.95)
                    sBtn.bg:SetEdgeColor(0.95, 0.70, 0.15, 1.0)
                    sBtn:SetNormalFontColor(1, 0.85, 0.2, 1)
                end
            else
                sBtn.isCustomActive = false
                sBtn.bg:SetCenterColor(0.06, 0.06, 0.08, 0.82)
                sBtn.bg:SetEdgeColor(0.35, 0.28, 0.18, 0.65)
                sBtn:SetNormalFontColor(0.62, 0.62, 0.62, 1)
            end
        end
    end

    if self.auditOffToggle and self.auditOffToggle.bg then
        if self.auditExcludeOfficers then
            self.auditOffToggle.isCustomActive = true
            self.auditOffToggle.bg:SetCenterColor(0.04, 0.14, 0.08, 0.95)
            self.auditOffToggle.bg:SetEdgeColor(0.20, 0.85, 0.40, 0.85)
            self.auditOffToggle:SetNormalFontColor(0.3, 1, 0.5, 1)
        else
            self.auditOffToggle.isCustomActive = false
            self.auditOffToggle.bg:SetCenterColor(0.06, 0.06, 0.08, 0.80)
            self.auditOffToggle.bg:SetEdgeColor(0.35, 0.35, 0.35, 0.60)
            self.auditOffToggle:SetNormalFontColor(0.6, 0.6, 0.6, 1)
        end
    end

    if self.auditLoaToggle and self.auditLoaToggle.bg then
        if self.auditExcludeLOA then
            self.auditLoaToggle.isCustomActive = true
            self.auditLoaToggle.bg:SetCenterColor(0.04, 0.14, 0.08, 0.95)
            self.auditLoaToggle.bg:SetEdgeColor(0.20, 0.85, 0.40, 0.85)
            self.auditLoaToggle:SetNormalFontColor(0.3, 1, 0.5, 1)
        else
            self.auditLoaToggle.isCustomActive = false
            self.auditLoaToggle.bg:SetCenterColor(0.06, 0.06, 0.08, 0.80)
            self.auditLoaToggle.bg:SetEdgeColor(0.35, 0.35, 0.35, 0.60)
            self.auditLoaToggle:SetNormalFontColor(0.6, 0.6, 0.6, 1)
        end
    end

    if self.auditShieldToggle and self.auditShieldToggle.bg then
        if self.auditShieldActiveSellers then
            self.auditShieldToggle.isCustomActive = true
            self.auditShieldToggle.bg:SetCenterColor(0.04, 0.14, 0.18, 0.95)
            self.auditShieldToggle.bg:SetEdgeColor(0.0, 0.85, 0.95, 0.85)
            self.auditShieldToggle:SetNormalFontColor(0, 1, 0.9, 1)
        else
            self.auditShieldToggle.isCustomActive = false
            self.auditShieldToggle.bg:SetCenterColor(0.06, 0.06, 0.08, 0.80)
            self.auditShieldToggle.bg:SetEdgeColor(0.35, 0.35, 0.35, 0.60)
            self.auditShieldToggle:SetNormalFontColor(0.6, 0.6, 0.6, 1)
        end
    end

    if self.auditRankFilterBtn then
        if self.auditRankFilter == "all" then
            self.auditRankFilterBtn:SetText("Rank: All")
            if self.auditRankFilterBtn.bg then
                self.auditRankFilterBtn.bg:SetCenterColor(0.10, 0.08, 0.14, 0.85)
                self.auditRankFilterBtn.bg:SetEdgeColor(0.40, 0.30, 0.55, 0.60)
            end
        else
            local rName = ResolveRankDisplayName(guildId, tonumber(self.auditRankFilter) or 1)
            if not rName or rName == "" then rName = string.format("Rank %s", tostring(self.auditRankFilter)) end
            if #rName > 8 then rName = rName:sub(1, 6) .. ".." end
            self.auditRankFilterBtn:SetText("Rank: " .. rName)
            if self.auditRankFilterBtn.bg then
                self.auditRankFilterBtn.bg:SetCenterColor(0.18, 0.10, 0.25, 0.95)
                self.auditRankFilterBtn.bg:SetEdgeColor(0.85, 0.50, 1.00, 1.00)
            end
        end
    end

    self:RenderAuditorRows(false)
end

function FR:RecordMemberMailSent(memberName, mailType)
    if not self.savedVars then return end
    if not self.savedVars.staff then self.savedVars.staff = {} end
    if not self.savedVars.staff.mailHistory then self.savedVars.staff.mailHistory = {} end
    local clean = string.gsub(string.lower(memberName or ""), "^@", "")
    local hist = self.savedVars.staff.mailHistory[clean] or { count = 0, lastMailTime = 0, types = {} }
    if type(hist.types) ~= "table" then hist.types = {} end
    hist.count = (hist.count or 0) + 1
    hist.lastMailTime = GetTimeStamp()
    table.insert(hist.types, { type = mailType or "warn", time = hist.lastMailTime })
    while #hist.types > 20 do
        table.remove(hist.types, 1)
    end
    self.savedVars.staff.mailHistory[clean] = hist
end

function FR:GetMemberMailInfo(memberName)
    if not self.savedVars or not self.savedVars.staff or not self.savedVars.staff.mailHistory then return 0, 0 end
    local clean = string.gsub(string.lower(memberName or ""), "^@", "")
    local hist = self.savedVars.staff.mailHistory[clean]
    if hist then
        return hist.count or 0, hist.lastMailTime or 0
    end
    return 0, 0
end

local function RegisterAuditorCustomDialogs()
    if ESO_Dialogs and not ESO_Dialogs["FISSAL_CONFIRM_KICK_AND_MAIL"] then
        ESO_Dialogs["FISSAL_CONFIRM_KICK_AND_MAIL"] = {
            title = { text = "Confirm Kick & Courtesy Mail" },
            mainText = { text = "Remove |c00FFCC<<1>>|r from |c00FFCC<<2>>|r and send courtesy re-invite mail?\n\n|cCCCCCCMail Message:|r\n|cFFFFFFThank you for being part of <<2>>! As our trading roster is currently full, we had to open up your space to keep trades flowing while you take a break. You are always warmly welcome back whenever you return to Tamriel - simply message an officer or re-apply!\n\nWarm regards,\n<<2>> Staff|r" },
            buttons = {
                {
                    text = SI_DIALOG_CONFIRM,
                    callback = function(dialog)
                        if dialog.data and dialog.data.onConfirm then dialog.data.onConfirm() end
                    end,
                },
                { text = SI_DIALOG_CANCEL },
            },
        }
    end

    if ESO_Dialogs and not ESO_Dialogs["FISSAL_CONFIRM_KICK_MEMBER"] then
        ESO_Dialogs["FISSAL_CONFIRM_KICK_MEMBER"] = {
            title = { text = "Confirm Guild Removal" },
            mainText = { text = "Remove |c00FFCC<<1>>|r from |c00FFCC<<2>>|r without sending mail?" },
            buttons = {
                {
                    text = SI_DIALOG_CONFIRM,
                    callback = function(dialog)
                        if dialog.data and dialog.data.onConfirm then dialog.data.onConfirm() end
                    end,
                },
                { text = SI_DIALOG_CANCEL },
            },
        }
    end

    if ESO_Dialogs and not ESO_Dialogs["FISSAL_CONFIRM_AUDIT_BATCH"] then
        ESO_Dialogs["FISSAL_CONFIRM_AUDIT_BATCH"] = {
            title = { text = "Confirm Batch Inactivity Processing" },
            mainText = { text = "<<1>>" },
            buttons = {
                {
                    text = SI_DIALOG_CONFIRM,
                    callback = function(dialog)
                        if dialog.data and dialog.data.onConfirm then dialog.data.onConfirm() end
                    end,
                },
                { text = SI_DIALOG_CANCEL },
            },
        }
    end
end

function FR:CheckAuditActionPermission(guildId, targetName, action)
    if not guildId or guildId == 0 then
        return false, "Invalid target guild ID.", nil, true
    end
    local guildName = GetGuildName and GetGuildName(guildId) or ""
    if guildName == "" then
        return false, "Not a member of target guild.", nil, true
    end
    if not targetName or targetName == "" then
        return false, "Invalid member target.", nil, false
    end

    local playerDisplayName = GetDisplayName() or ""
    local cleanTarget = string.gsub(string.lower(targetName), "^@", "")
    local cleanMe = string.gsub(string.lower(playerDisplayName), "^@", "")
    if cleanTarget == cleanMe then
        return false, "Cannot target yourself!", nil, false
    end

    local mIdx = GetGuildMemberIndexFromDisplayName and GetGuildMemberIndexFromDisplayName(guildId, targetName)
    if not mIdx or mIdx <= 0 then
        local numM = GetNumGuildMembers(guildId)
        for i = 1, numM do
            local dName = GetGuildMemberInfo(guildId, i)
            if dName and string.gsub(string.lower(dName), "^@", "") == cleanTarget then
                mIdx = i
                break
            end
        end
    end

    local isGM = IsPlayerGuildMaster and IsPlayerGuildMaster(guildId)

    if action == "Kick Only" or action == "Kick & Mail" then
        if not (isGM or (DoesPlayerHaveGuildPermission and DoesPlayerHaveGuildPermission(guildId, GUILD_PERMISSION_REMOVE))) then
            return false, "Missing guild permission: Remove Member.", nil, true
        end
        if not mIdx or mIdx <= 0 then
            return false, "Member not found on guild roster.", nil, false
        end

        local _, liveNote, targetRank = GetGuildMemberInfo(guildId, mIdx)
        if not targetRank or targetRank <= 0 then
            return false, "Unable to verify target guild rank (fail-closed).", nil, false
        end
        if targetRank == 1 or (IsGuildRankGuildMaster and IsGuildRankGuildMaster(guildId, targetRank)) then
            return false, "Cannot remove the Guild Master!", nil, false
        end

        local myIdx = GetGuildMemberIndexFromDisplayName and GetGuildMemberIndexFromDisplayName(guildId, playerDisplayName)
        if not myIdx or myIdx <= 0 then
            local numM = GetNumGuildMembers(guildId)
            for i = 1, numM do
                local dName = GetGuildMemberInfo(guildId, i)
                if dName and string.gsub(string.lower(dName), "^@", "") == cleanMe then
                    myIdx = i
                    break
                end
            end
        end
        local myRank = (myIdx and myIdx > 0) and select(3, GetGuildMemberInfo(guildId, myIdx)) or nil
        if not myRank or myRank <= 0 then
            return false, "Unable to verify your guild rank (fail-closed).", nil, true
        end
        -- Strictly fail-closed: lower rank number = higher rank (1 is Guild Leader); require targetRank > myRank
        if targetRank <= myRank then
            return false, "Cannot remove member with equal or higher guild rank!", nil, false
        end

        -- Enforce [PERM] / protected note shielding live
        if IsAuditPermNote(liveNote) then
            return false, "Member is protected by permanent note tag ([PERM]/Founder/Core/VIP/Staff).", nil, false
        end
    elseif action == "Exempt [LOA]" then
        if not (isGM or (DoesPlayerHaveGuildPermission and DoesPlayerHaveGuildPermission(guildId, GUILD_PERMISSION_NOTE_EDIT))) then
            return false, "Missing guild permission: Edit Member Notes.", nil, true
        end
        if not mIdx or mIdx <= 0 then
            return false, "Member not found on guild roster.", nil, false
        end
    end

    return true, nil, mIdx, false
end

function FR:ApplyAuditAction(m, action, isBatch, targetGuildId)
    if not m or not m.name then return false, false, "Invalid member" end
    local guildId = targetGuildId or m.guildId or self:ResolveGuildId(self.selectedGuildIndex)
    if not guildId or guildId == 0 then return false, true, "Invalid guild ID" end
    local guildName = GetGuildName(guildId) or "Guild"
    action = action or "Warn Mail"

    local allowed, errMsg, mIdx, isAuthFailure = self:CheckAuditActionPermission(guildId, m.name, action)
    if not allowed then
        self.PrintChat(string.format("|cFF5555Error:|r Cannot perform '%s' on %s in %s: %s", action, m.name, guildName, errMsg or "Not allowed."))
        return false, isAuthFailure == true, errMsg
    end

    if action == "Warn Mail" then
        self:RecordMemberMailSent(m.name, "warn")
        self:TriggerInactivityMailHandoff(m.name, m.days, guildId)
        self.PrintChat(string.format("Staged warning mail for %s. (Recorded in mail history)", ColorText(m.name, "00FFCC")))
        if not isBatch then
            self:RenderAuditorRows()
        end

    elseif action == "Kick & Mail" then
        local function DoKickAndMail()
            if IsInGamepadPreferredMode and IsInGamepadPreferredMode() then
                FR.PrintChat("|cFFCC00[Mail Notice]|r Switch out of Gamepad UI mode before staging courtesy mail.")
                return
            end
            -- Re-verify permission & protected status right before executing confirmed kick
            local okNow, errNow = FR:CheckAuditActionPermission(guildId, m.name, "Kick & Mail")
            if not okNow then
                FR.PrintChat(string.format("|cFF5555Blocked:|r %s", errNow or "Permission check failed."))
                return
            end
            SCENE_MANAGER:Show("mailSend")
            zo_callLater(function()
                if IsInGamepadPreferredMode and IsInGamepadPreferredMode() then return end
                if not SCENE_MANAGER or not SCENE_MANAGER:IsShowing("mailSend") then return end
                if FR.ResetMailComposeForm then
                    FR:ResetMailComposeForm()
                else
                    if ClearQueuedMail then pcall(ClearQueuedMail) end
                    if QueueMoneyAttachment then pcall(QueueMoneyAttachment, 0) end
                    if QueueCOD then pcall(QueueCOD, 0) end
                    if MAIL_SEND and MAIL_SEND.ClearFields then pcall(function() MAIL_SEND:ClearFields() end) end
                end
                local subj = string.format("[%s] Roster Space Update", guildName)
                local body = string.format("Greetings %s,\n\nThank you for being part of %s! As our trading roster is currently full, we had to open up your space to keep trades flowing while you take a break. You are always warmly welcome back whenever you return to Tamriel - simply message any officer or re-apply!\n\nWarm regards,\n%s Staff",
                    m.name, guildName, guildName)
                if FR.TruncateUtf8 then
                    subj = FR:TruncateUtf8(subj, 50)
                    body = FR:TruncateUtf8(body, 700)
                end
                if ZO_MailSendToField then ZO_MailSendToField:SetText(m.name) end
                if ZO_MailSendSubjectField then ZO_MailSendSubjectField:SetText(subj) end
                if ZO_MailSendBodyField then
                    ZO_MailSendBodyField:SetText(body)
                    ZO_MailSendBodyField:TakeFocus()
                end
            end, 200)

            FR:RecordMemberMailSent(m.name, "kick_mail")
            GuildRemove(guildId, m.name)
            FR.PrintChat(string.format("|c59E08ARemoved:|r %s from %s and staged courtesy mail.", ColorText(m.name, "00FFCC"), ColorText(guildName, "FF9900")))

            if not isBatch then
                zo_callLater(function()
                    FR:UpdateAuditorUI()
                end, 500)
            end
        end

        if isBatch then
            DoKickAndMail()
        elseif self.ShowConfirmModal then
            self:ShowConfirmModal({
                title = "CONFIRM KICK & COURTESY MAIL",
                titleColor = "FF6666",
                danger = true,
                body = string.format(
                    "|cE6C387Member:|r |c00FFCC%s|r\n" ..
                    "|cE6C387Guild:|r |cFFFFFF%s|r\n" ..
                    "|cE6C387Offline:|r |cFFD700%d days|r\n\n" ..
                    "|cCCCCCCRemoves this member from the guild roster and opens the ESO Mail tab pre-filled with a polite courtesy re-invite note.|r",
                    m.name, guildName, m.days or 0
                ),
                confirmText = "Kick & Stage Mail",
                cancelText = "Cancel",
                onConfirm = DoKickAndMail,
            })
        else
            RegisterAuditorCustomDialogs()
            ZO_Dialogs_ShowDialog("FISSAL_CONFIRM_KICK_AND_MAIL", {
                onConfirm = DoKickAndMail,
            }, {
                mainTextParams = { m.name, guildName }
            })
        end

    elseif action == "Kick Only" then
        local function DoKickOnly()
            local okNow, errNow = FR:CheckAuditActionPermission(guildId, m.name, "Kick Only")
            if not okNow then
                FR.PrintChat(string.format("|cFF5555Blocked:|r %s", errNow or "Permission check failed."))
                return
            end
            GuildRemove(guildId, m.name)
            FR.PrintChat(string.format("|c59E08ARemoved:|r %s from %s.", ColorText(m.name, "00FFCC"), ColorText(guildName, "FF9900")))

            if not isBatch then
                zo_callLater(function()
                    FR:UpdateAuditorUI()
                end, 500)
            end
        end

        if isBatch then
            DoKickOnly()
        elseif self.ShowConfirmModal then
            self:ShowConfirmModal({
                title = "CONFIRM MEMBER REMOVAL",
                titleColor = "FF5555",
                danger = true,
                body = string.format(
                    "|cE6C387Member:|r |c00FFCC%s|r\n" ..
                    "|cE6C387Guild:|r |cFFFFFF%s|r\n" ..
                    "|cE6C387Offline:|r |cFFD700%d days|r\n\n" ..
                    "|cFF6666Are you sure you want to remove %s from %s?|r",
                    m.name, guildName, m.days or 0, m.name, guildName
                ),
                confirmText = "Remove Member",
                cancelText = "Cancel",
                onConfirm = DoKickOnly,
            })
        else
            RegisterAuditorCustomDialogs()
            ZO_Dialogs_ShowDialog("FISSAL_CONFIRM_KICK_MEMBER", {
                onConfirm = DoKickOnly,
            }, {
                mainTextParams = { m.name, guildName }
            })
        end

    elseif action == "Exempt [LOA]" then
        if mIdx and mIdx > 0 then
            -- Read live guild note from ESO API before appending [LOA] (prevents clobbering concurrent officer edits)
            local _, liveNote = GetGuildMemberInfo(guildId, mIdx)
            local curNote = liveNote or ""
            if string.find(string.lower(curNote), "%[loa%]") then
                self.PrintChat(string.format("%s already has [LOA] in their guild note (%s).", ColorText(m.name, "00FFCC"), ColorText(guildName, "FF9900")))
            else
                local maxNoteLen = MAX_GUILD_MEMBER_NOTE_LENGTH or 254
                local suffix = (curNote ~= "") and " [LOA]" or "[LOA]"
                local newNote = curNote .. suffix
                if #newNote > maxNoteLen then
                    local keepBytes = math.max(0, maxNoteLen - #suffix)
                    local trimmed = self.TruncateUtf8 and self:TruncateUtf8(curNote, keepBytes) or string.sub(curNote, 1, keepBytes)
                    newNote = (trimmed ~= "") and (trimmed .. suffix) or "[LOA]"
                end
                SetGuildMemberNote(guildId, mIdx, newNote)
                self.PrintChat(string.format("Added [LOA] exemption tag to %s's note in %s.", ColorText(m.name, "00FFCC"), ColorText(guildName, "FF9900")))
            end
            if not isBatch then
                zo_callLater(function()
                    FR:UpdateAuditorUI()
                end, 500)
            end
        else
            self.PrintChat(string.format("|cFF5555Error:|r Could not find member index for %s to edit note.", m.name))
            return false, false, "Member index not found"
        end

    elseif action == "Void / Hide" then
        if not self.savedVars.auditExclusions then self.savedVars.auditExclusions = {} end
        if not self.savedVars.auditExclusions[guildId] then self.savedVars.auditExclusions[guildId] = {} end
        local clean = string.gsub(string.lower(m.name), "^@", "")
        self.savedVars.auditExclusions[guildId][clean] = {
            displayName = m.name,
            reason = "Staff Void",
            date = GetTimeStamp(),
        }
        self.PrintChat(string.format("|c59E08AVoided:|r Added %s to permanent audit exclusion list (%s).", ColorText(m.name, "00FFCC"), ColorText(guildName, "FF9900")))
        if not isBatch then
            self:UpdateAuditorUI()
            if self.auditExclusionsDrawer and not self.auditExclusionsDrawer:IsHidden() then
                self:RefreshAuditExclusionsDrawer()
            end
        end
    end

    return true, false, nil
end

--[[ =========================================================================
     PERMANENT VOID / EXCLUSIONS REGISTRY DRAWER
========================================================================= ]]--

function FR:BuildAuditExclusionsDrawer(card)
    local wm = WINDOW_MANAGER
    local drawer = wm:CreateControl("$(parent)_ExclusionsDrawer", card, CT_CONTROL)
    drawer:SetAnchor(TOPLEFT, card, TOPLEFT, 4, 4)
    drawer:SetAnchor(BOTTOMRIGHT, card, BOTTOMRIGHT, -4, -4)
    drawer:SetMouseEnabled(true)
    drawer:SetHandler("OnMouseWheel", function() end)
    drawer:SetHidden(true)
    self.auditExclusionsDrawer = drawer

    local bg = wm:CreateControl("$(parent)_Bg", drawer, CT_BACKDROP)
    bg:SetAnchorFill()
    bg:SetCenterColor(0.03, 0.03, 0.05, 1.0)
    bg:SetEdgeColor(0.60, 0.35, 0.85, 0.95)
    bg:SetEdgeTexture("", 8, 1, 0)
    bg:SetDrawLayer(DL_BACKGROUND)
    bg:SetDrawLevel(0)

    -- Core ESO Default Backdrop for 100% solid opacity
    local defBg = wm:CreateControlFromVirtual("$(parent)_DefBg", drawer, "ZO_DefaultBackdrop")
    defBg:SetAnchorFill()
    defBg:SetAlpha(1.0)
    defBg:SetDrawLayer(DL_BACKGROUND)
    defBg:SetDrawLevel(1)

    -- Midnight Munge Texture plate
    local munge = wm:CreateControl("$(parent)_Munge", drawer, CT_TEXTURE)
    munge:SetAnchorFill()
    munge:SetTexture("EsoUI/Art/Performance/StatusMeterMunge.dds")
    munge:SetAlpha(0.96)
    munge:SetDrawLayer(DL_BACKGROUND)
    munge:SetDrawLevel(2)

    local titleLbl = wm:CreateControl("$(parent)_Title", drawer, CT_LABEL)
    titleLbl:SetAnchor(TOPLEFT, drawer, TOPLEFT, 16, 12)
    titleLbl:SetFont("ZoFontGameBold")
    titleLbl:SetText("|cFF9900PERMANENT VOID / EXCLUSIONS REGISTRY|r  |c888888(Shielded Accounts)|r")

    local descLbl = wm:CreateControl("$(parent)_Desc", drawer, CT_LABEL)
    descLbl:SetAnchor(TOPLEFT, titleLbl, BOTTOMLEFT, 0, 4)
    descLbl:SetFont("ZoFontGameSmall")
    descLbl:SetText("|cAAAAAAMembers listed here are permanently excluded from inactivity purges, check-ins, and warnings.|r")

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
        tooltipTitle = "Close Exclusions Registry",
    })
    closeBtn:SetHandler("OnClicked", function()
        self:CloseAuditExclusionsDrawer()
    end)

    local headerY = 48
    local colHeader = wm:CreateControl("$(parent)_Header", drawer, CT_BACKDROP)
    colHeader:SetAnchor(TOPLEFT, drawer, TOPLEFT, 12, headerY)
    colHeader:SetAnchor(TOPRIGHT, drawer, TOPRIGHT, -12, headerY)
    colHeader:SetHeight(22)
    colHeader:SetCenterColor(0.10, 0.08, 0.14, 0.90)
    colHeader:SetEdgeColor(0.40, 0.25, 0.55, 0.60)
    colHeader:SetEdgeTexture("", 8, 1, 0)

    local h1 = wm:CreateControl("$(parent)_H1", colHeader, CT_LABEL)
    h1:SetAnchor(LEFT, colHeader, LEFT, 12, 0)
    h1:SetFont("ZoFontGameBold")
    h1:SetText(ColorText("EXCLUDED ACCOUNT", "FF9900"))

    local h2 = wm:CreateControl("$(parent)_H2", colHeader, CT_LABEL)
    h2:SetAnchor(LEFT, colHeader, LEFT, 260, 0)
    h2:SetFont("ZoFontGameBold")
    h2:SetText(ColorText("DATE ADDED", "00FFCC"))

    local h3 = wm:CreateControl("$(parent)_H3", colHeader, CT_LABEL)
    h3:SetAnchor(LEFT, colHeader, LEFT, 440, 0)
    h3:SetFont("ZoFontGameBold")
    h3:SetText(ColorText("REASON", "FFD700"))

    local h4 = wm:CreateControl("$(parent)_H4", colHeader, CT_LABEL)
    h4:SetAnchor(LEFT, colHeader, LEFT, 640, 0)
    h4:SetFont("ZoFontGameBold")
    h4:SetText(ColorText("MANAGEMENT", "59E08A"))

    self.auditExclusionsRows = {}
    local EXCL_ROWS = 10
    local startY = headerY + 24
    for i = 1, EXCL_ROWS do
        local row = wm:CreateControl("$(parent)_Row_" .. i, drawer, CT_BACKDROP)
        row:SetAnchor(TOPLEFT, drawer, TOPLEFT, 12, startY + (i - 1) * 34)
        row:SetAnchor(TOPRIGHT, drawer, TOPRIGHT, -12, startY + (i - 1) * 34)
        row:SetHeight(32)
        row:SetCenterColor(0.06, 0.05, 0.08, 0.70)
        row:SetEdgeColor(0.25, 0.18, 0.35, 0.40)
        row:SetEdgeTexture("", 8, 1, 0)

        local nameLbl = wm:CreateControl("$(parent)_Name", row, CT_LABEL)
        nameLbl:SetAnchor(LEFT, row, LEFT, 12, 0)
        nameLbl:SetDimensions(240, 22)
        nameLbl:SetFont("ZoFontGameMedium")
        nameLbl:SetMaxLineCount(1)
        nameLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
        nameLbl:SetText("@Member")
        row.nameLbl = nameLbl

        local dateLbl = wm:CreateControl("$(parent)_Date", row, CT_LABEL)
        dateLbl:SetAnchor(LEFT, row, LEFT, 260, 0)
        dateLbl:SetDimensions(170, 22)
        dateLbl:SetFont("ZoFontGameSmall")
        dateLbl:SetText("--")
        row.dateLbl = dateLbl

        local reasonLbl = wm:CreateControl("$(parent)_Reason", row, CT_LABEL)
        reasonLbl:SetAnchor(LEFT, row, LEFT, 440, 0)
        reasonLbl:SetDimensions(190, 22)
        reasonLbl:SetFont("ZoFontGameSmall")
        reasonLbl:SetText("Staff Void")
        row.reasonLbl = reasonLbl

        local unhideBtn = wm:CreateControl("$(parent)_UnhideBtn", row, CT_BUTTON)
        unhideBtn:SetAnchor(LEFT, row, LEFT, 640, 0)
        unhideBtn:SetDimensions(135, 22)
        unhideBtn:SetFont("ZoFontGameSmall")
        unhideBtn:SetText("Unhide / Restore")
        self:StyleTactileButton(unhideBtn, {
            normalBg = { 0.06, 0.12, 0.08, 0.85 },
            hoverBg = { 0.10, 0.20, 0.14, 0.95 },
            normalEdge = { 0.20, 0.70, 0.35, 0.80 },
            hoverEdge = { 0.30, 1.00, 0.50, 1.00 },
            normalTextColor = { 0.3, 1, 0.5, 1 },
            hoverTextColor = { 0.6, 1, 0.7, 1 },
            tooltipTitle = "Restore Account",
            tooltipText = "Remove this member from permanent void exclusion and return them to standard auditing.",
        })
        row.unhideBtn = unhideBtn

        self.auditExclusionsRows[i] = row
    end

    local footerY = -10
    local countLbl = wm:CreateControl("$(parent)_CountLbl", drawer, CT_LABEL)
    countLbl:SetAnchor(BOTTOMLEFT, drawer, BOTTOMLEFT, 16, footerY)
    countLbl:SetFont("ZoFontGameSmall")
    countLbl:SetText("Total Excluded: 0")
    self.auditExclCountLbl = countLbl

    local nextBtn = wm:CreateControl("$(parent)_NextBtn", drawer, CT_BUTTON)
    nextBtn:SetAnchor(BOTTOMRIGHT, drawer, BOTTOMRIGHT, -14, footerY + 2)
    nextBtn:SetDimensions(60, 20)
    nextBtn:SetFont("ZoFontGameSmall")
    nextBtn:SetText("Next >")
    self:StyleTactileButton(nextBtn, {
        normalBg = { 0.06, 0.06, 0.09, 0.85 },
        hoverBg = { 0.08, 0.16, 0.18, 0.95 },
        normalEdge = { 0.25, 0.25, 0.30, 0.60 },
        hoverEdge = { 0, 0.90, 0.80, 1.0 },
        normalTextColor = { 0.7, 0.7, 0.7, 1 },
        hoverTextColor = { 0, 1, 0.9, 1 },
    })
    nextBtn:SetHandler("OnClicked", function()
        local total = self.auditExclTotalCount or 0
        local maxPages = math.max(1, math.ceil(total / 10))
        if (self.auditExclPage or 1) < maxPages then
            self.auditExclPage = (self.auditExclPage or 1) + 1
            self:RefreshAuditExclusionsDrawer()
        end
    end)
    self.auditExclNextBtn = nextBtn

    local pageLbl = wm:CreateControl("$(parent)_PageLbl", drawer, CT_LABEL)
    pageLbl:SetAnchor(RIGHT, nextBtn, LEFT, -8, 0)
    pageLbl:SetFont("ZoFontGameSmall")
    pageLbl:SetText("Page 1/1")
    self.auditExclPageLbl = pageLbl

    local prevBtn = wm:CreateControl("$(parent)_PrevBtn", drawer, CT_BUTTON)
    prevBtn:SetAnchor(RIGHT, pageLbl, LEFT, -8, 0)
    prevBtn:SetDimensions(60, 20)
    prevBtn:SetFont("ZoFontGameSmall")
    prevBtn:SetText("< Prev")
    self:StyleTactileButton(prevBtn, {
        normalBg = { 0.06, 0.06, 0.09, 0.85 },
        hoverBg = { 0.08, 0.16, 0.18, 0.95 },
        normalEdge = { 0.25, 0.25, 0.30, 0.60 },
        hoverEdge = { 0, 0.90, 0.80, 1.0 },
        normalTextColor = { 0.7, 0.7, 0.7, 1 },
        hoverTextColor = { 0, 1, 0.9, 1 },
    })
    prevBtn:SetHandler("OnClicked", function()
        if (self.auditExclPage or 1) > 1 then
            self.auditExclPage = (self.auditExclPage or 1) - 1
            self:RefreshAuditExclusionsDrawer()
        end
    end)
    self.auditExclPrevBtn = prevBtn

    if self.ApplyPopupDrawOrder then
        self:ApplyPopupDrawOrder(drawer, DT_HIGH)
    end
end

function FR:SetAuditTableHidden(hidden)
    if self.auditColHeader then self.auditColHeader:SetHidden(hidden) end
    if self.auditScrollList then self.auditScrollList:SetHidden(hidden) end
    if self.auditExportBtn then self.auditExportBtn:SetHidden(hidden) end
    if self.auditPageLbl then self.auditPageLbl:SetHidden(hidden) end
    if self.auditStatLbl then self.auditStatLbl:SetHidden(hidden) end

    -- Hide 2-row toolbar controls so nothing bleeds through
    if self.auditDaysLbl then self.auditDaysLbl:SetHidden(hidden) end
    if self.auditDayBtns then
        for _, b in pairs(self.auditDayBtns) do b:SetHidden(hidden) end
    end
    if self.auditDuesFilterLbl then self.auditDuesFilterLbl:SetHidden(hidden) end
    if self.auditStatusBtns then
        for _, b in pairs(self.auditStatusBtns) do b:SetHidden(hidden) end
    end
    if self.auditFilterRowLbl then self.auditFilterRowLbl:SetHidden(hidden) end
    if self.auditOffToggle then self.auditOffToggle:SetHidden(hidden) end
    if self.auditLoaToggle then self.auditLoaToggle:SetHidden(hidden) end
    if self.auditShieldToggle then self.auditShieldToggle:SetHidden(hidden) end
    if self.auditRankFilterBtn then self.auditRankFilterBtn:SetHidden(hidden) end
    if self.auditRefreshBtn then self.auditRefreshBtn:SetHidden(hidden) end
    if self.auditExclusionsBtn then self.auditExclusionsBtn:SetHidden(hidden) end
    if self.auditBatchBtn then self.auditBatchBtn:SetHidden(hidden) end
    if self.auditSearchBox and self.auditSearchBox:GetParent() then
        self.auditSearchBox:GetParent():SetHidden(hidden)
    end
end

function FR:OpenAuditExclusionsDrawer()
    if not self.auditExclusionsDrawer then return end
    self.auditExclPage = 1
    self:SetAuditTableHidden(true)
    self:RefreshAuditExclusionsDrawer()
    self.auditExclusionsDrawer:SetHidden(false)
    if self.ApplyPopupDrawOrder then
        self:ApplyPopupDrawOrder(self.auditExclusionsDrawer, DT_HIGH)
    end
end

function FR:CloseAuditExclusionsDrawer()
    if not self.auditExclusionsDrawer then return end
    self.auditExclusionsDrawer:SetHidden(true)
    self:SetAuditTableHidden(false)
    self:UpdateAuditorUI()
end

function FR:ToggleAuditExclusionsDrawer()
    if not self.auditExclusionsDrawer then return end
    if self.auditExclusionsDrawer:IsHidden() then
        self:OpenAuditExclusionsDrawer()
    else
        self:CloseAuditExclusionsDrawer()
    end
end

function FR:RefreshAuditExclusionsDrawer()
    if not self.auditExclusionsDrawer then return end
    local guildId = self:ResolveGuildId(self.selectedGuildIndex)

    local excls = {}
    if self.savedVars and self.savedVars.auditExclusions and self.savedVars.auditExclusions[guildId] then
        for cleanName, data in pairs(self.savedVars.auditExclusions[guildId]) do
            table.insert(excls, {
                clean = cleanName,
                displayName = data.displayName or ("@" .. cleanName),
                reason = data.reason or "Staff Void",
                date = data.date or 0,
            })
        end
    end

    table.sort(excls, function(a, b)
        return (a.date or 0) > (b.date or 0)
    end)

    local total = #excls
    self.auditExclTotalCount = total
    local maxPages = math.max(1, math.ceil(total / 10))
    if not self.auditExclPage or self.auditExclPage > maxPages then self.auditExclPage = maxPages end
    if self.auditExclPage < 1 then self.auditExclPage = 1 end

    local startIndex = (self.auditExclPage - 1) * 10
    for i = 1, 10 do
        local row = self.auditExclusionsRows and self.auditExclusionsRows[i]
        local idx = startIndex + i
        if row then
            if idx <= total then
                local entry = excls[idx]
                row:SetHidden(false)
                row.nameLbl:SetText(string.format("|c00FFCC%s|r", entry.displayName))

                local dateStr = "Unknown"
                if entry.date and entry.date > 0 then
                    local ago = math.max(0, GetTimeStamp() - entry.date)
                    if ago < 3600 then dateStr = string.format("%dm ago", math.floor(ago / 60))
                    elseif ago < 86400 then dateStr = string.format("%dh ago", math.floor(ago / 3600))
                    else dateStr = string.format("%dd ago", math.floor(ago / 86400)) end
                end
                row.dateLbl:SetText(string.format("|c888888%s|r", dateStr))
                row.reasonLbl:SetText(string.format("|cFFD700%s|r", entry.reason))

                row.unhideBtn:SetHandler("OnClicked", function()
                    if FR.savedVars and FR.savedVars.auditExclusions and FR.savedVars.auditExclusions[guildId] then
                        FR.savedVars.auditExclusions[guildId][entry.clean] = nil
                        FR.PrintChat(string.format("|c59E08ARestored:|r %s returned to standard auditing.", ColorText(entry.displayName, "00FFCC")))
                        FR:RunRosterAudit()
                        FR:RefreshAuditExclusionsDrawer()
                    end
                end)
            else
                row:SetHidden(true)
            end
        end
    end

    if self.auditExclCountLbl then
        self.auditExclCountLbl:SetText(string.format("Total Excluded: |c00FFCC%d|r member(s)", total))
    end
    if self.auditExclPageLbl then
        self.auditExclPageLbl:SetText(string.format("Page %d/%d", self.auditExclPage, maxPages))
    end
end

--[[ =========================================================================
     SAFE PACED BATCH AUTO-PROCESSOR
========================================================================= ]]--

function FR:SetAuditBatchPanelVisible(visible)
    if self.auditBatchProgressPanel then
        self.auditBatchProgressPanel:SetHidden(not visible)
        if visible and self.ApplyPopupDrawOrder then
            self:ApplyPopupDrawOrder(self.auditBatchProgressPanel, DT_HIGH)
        end
    end
    if self.auditScrollList and self.auditCard then
        local topY = self.auditScrollTopY or 124
        local bottomOff = visible and -64 or -36
        self.auditScrollList:ClearAnchors()
        self.auditScrollList:SetAnchor(TOPLEFT, self.auditCard, TOPLEFT, 10, topY)
        self.auditScrollList:SetAnchor(BOTTOMRIGHT, self.auditCard, BOTTOMRIGHT, -10, bottomOff)
        if ZO_ScrollList_SetHeight then
            ZO_ScrollList_SetHeight(self.auditScrollList, self.auditScrollList:GetHeight())
        end
        if ZO_ScrollList_Commit then
            ZO_ScrollList_Commit(self.auditScrollList)
        end
    end
end

function FR:BuildAuditBatchProgressPanel(card)
    local wm = WINDOW_MANAGER
    local batchPanel = wm:CreateControl("$(parent)_BatchProgress", card, CT_BACKDROP)
    batchPanel:SetAnchor(BOTTOMLEFT, card, BOTTOMLEFT, 10, -32)
    batchPanel:SetAnchor(BOTTOMRIGHT, card, BOTTOMRIGHT, -10, -32)
    batchPanel:SetHeight(28)
    batchPanel:SetCenterColor(0.12, 0.08, 0.02, 0.98)
    batchPanel:SetEdgeColor(1.00, 0.65, 0.15, 0.95)
    batchPanel:SetEdgeTexture("", 8, 1, 0)
    batchPanel:SetHidden(true)
    self.auditBatchProgressPanel = batchPanel

    local abortBtn = wm:CreateControl("$(parent)_AbortBtn", batchPanel, CT_BUTTON)
    abortBtn:SetAnchor(RIGHT, batchPanel, RIGHT, -8, 0)
    abortBtn:SetDimensions(110, 22)
    abortBtn:SetFont("ZoFontGameBold")
    abortBtn:SetText("STOP / ABORT")
    self:StyleTactileButton(abortBtn, {
        normalBg = { 0.25, 0.05, 0.05, 0.95 },
        hoverBg = { 0.40, 0.08, 0.08, 1.00 },
        normalEdge = { 0.90, 0.20, 0.20, 0.90 },
        hoverEdge = { 1.00, 0.35, 0.35, 1.00 },
        normalTextColor = { 1, 0.8, 0.8, 1 },
        hoverTextColor = { 1, 1, 1, 1 },
        tooltipTitle = "Emergency Abort",
        tooltipText = "Immediately halt the active batch processing queue.",
    })
    abortBtn:SetHandler("OnClicked", function()
        self:AbortAuditBatch()
    end)
    self.auditBatchAbortBtn = abortBtn

    local statusLbl = wm:CreateControl("$(parent)_StatusLbl", batchPanel, CT_LABEL)
    statusLbl:SetAnchor(LEFT, batchPanel, LEFT, 12, 0)
    statusLbl:SetAnchor(RIGHT, abortBtn, LEFT, -10, 0)
    statusLbl:SetMaxLineCount(1)
    statusLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    statusLbl:SetFont("ZoFontGameBold")
    statusLbl:SetText("[BATCH] Processing: Initializing...")
    self.auditBatchStatusLbl = statusLbl

    if self.ApplyPopupDrawOrder then
        self:ApplyPopupDrawOrder(batchPanel, DT_HIGH)
    end
end

function FR:StartAuditBatch()
    if self.isAuditBatchRunning then
        self.PrintChat("|cFF5555Error:|r Audit batch is already running!")
        return
    end

    local members = self.auditFilteredMembers or {}
    if #members == 0 then
        self.PrintChat("|cFFCC00Notice:|r No flagged members in current audit filter to batch process.")
        return
    end

    local guildId = self:ResolveGuildId(self.selectedGuildIndex)
    if not guildId or guildId == 0 then return end
    local guildName = GetGuildName(guildId) or "Guild"

    local queue = {}
    local firstMailItem = nil
    local warnCount, kickMailCount, kickCount, loaCount, voidCount = 0, 0, 0, 0, 0
    for _, m in ipairs(members) do
        if not m.guildId or m.guildId == guildId then
            local act = m.stagedAction or "Warn Mail"
            if act == "Warn Mail" then
                warnCount = warnCount + 1
                if not firstMailItem then firstMailItem = { member = m, action = act } end
            elseif act == "Kick & Mail" then
                kickMailCount = kickMailCount + 1
                if not firstMailItem then firstMailItem = { member = m, action = act } end
            elseif act == "Kick Only" then
                kickCount = kickCount + 1
                table.insert(queue, { member = m, action = act })
            elseif act == "Exempt [LOA]" then
                loaCount = loaCount + 1
                table.insert(queue, { member = m, action = act })
            elseif act == "Void / Hide" then
                voidCount = voidCount + 1
                table.insert(queue, { member = m, action = act })
            end
        end
    end

    if #queue == 0 then
        if firstMailItem then
            self.PrintChat(string.format("|cFFCC00[Mail Safety]|r ESO requires manual confirmation per outgoing letter. Staging first %s for %s - use each row's Apply button to send letters one at a time.",
                ColorText(firstMailItem.action, "FFD700"),
                ColorText(firstMailItem.member.name, "00FFCC")))
            self:ApplyAuditAction(firstMailItem.member, firstMailItem.action, false, guildId)
        else
            self.PrintChat("|cFFCC00Notice:|r No batchable actions selected.")
        end
        return
    end

    local total = #queue
    local skippedMailCount = warnCount + kickMailCount
    local mailNotice = ""
    if skippedMailCount > 0 then
        mailNotice = string.format("\n|cFFCC00Note: %d mail action(s) require manual ESO mail sending (first mail will stage upon completion).|r", skippedMailCount)
    end
    local summaryStr = string.format(
        "|cE6C387Guild:|r |cFFFFFF%s|r  |  |cE6C387Queued Actions:|r |c00FFCC%d|r\n" ..
        "- Kick Only: |cFF4444%d|r   | Exempt [LOA]: |c59E08A%d|r   | Void / Hide: |cAA66FF%d|r%s\n\n" ..
        "|cAAAAAAPolite 1.85s ACK-gated server pacing + breather every 5 kicks to prevent ESO rate-limiting.|r",
        guildName, total, kickCount, loaCount, voidCount, mailNotice
    )

    if self.ShowConfirmModal then
        self:ShowConfirmModal({
            title = "CONFIRM AUDITOR BATCH RUN",
            titleColor = "FFCC00",
            danger = (kickCount > 0),
            body = summaryStr,
            confirmText = string.format("Run Batch (%d)", total),
            cancelText = "Cancel",
            onConfirm = function()
                FR:ExecuteAuditBatchQueue(guildId, queue, firstMailItem)
            end,
        })
    else
        RegisterAuditorCustomDialogs()
        ZO_Dialogs_ShowDialog("FISSAL_CONFIRM_AUDIT_BATCH", {
            onConfirm = function()
                FR:ExecuteAuditBatchQueue(guildId, queue, firstMailItem)
            end,
        }, {
            mainTextParams = { summaryStr }
        })
    end
end

function FR:AbortAuditBatch(reason)
    if not self.isAuditBatchRunning then return end
    self.isAuditBatchRunning = false
    EVENT_MANAGER:UnregisterForUpdate("FissalRelay_AuditBatchPacer")
    if EVENT_GUILD_MEMBER_REMOVED then
        EVENT_MANAGER:UnregisterForEvent("FissalRelay_AuditBatchRemoveAck", EVENT_GUILD_MEMBER_REMOVED)
    end
    self:SetAuditBatchPanelVisible(false)
    if reason and reason ~= "" then
        self.PrintChat(string.format("|cFF5555Audit Batch ABORTED:|r %s", tostring(reason)))
    else
        self.PrintChat("|cFF5555Audit Batch ABORTED by user.|r")
    end
    self:UpdateAuditorUI()
end

function FR:ExecuteAuditBatchQueue(guildId, queue, firstMailItem)
    if not guildId or guildId == 0 or not queue or #queue == 0 then return end
    local lockedGuildId = guildId
    local lockedGuildName = GetGuildName(lockedGuildId) or ("Guild " .. tostring(lockedGuildId))

    self.isAuditBatchRunning = true
    self.auditBatchQueue = queue
    self.auditBatchIndex = 0
    self.auditBatchTotal = #queue

    self:SetAuditBatchPanelVisible(true)

    local SERVER_SPACING_MS = 1850
    local LOCAL_SPACING_MS = 50
    local KICK_BREATHER_EVERY = 5
    local KICK_BREATHER_MS = 4000
    local KICK_ACK_TIMEOUT_MS = 4500

    local awaitingKickLower = nil
    local kickSentAtMs = 0
    local kicksSent = 0
    local executedCount = 0
    local nextAllowedAtMs = 0

    local function CleanupBatchEvents()
        EVENT_MANAGER:UnregisterForUpdate("FissalRelay_AuditBatchPacer")
        if EVENT_GUILD_MEMBER_REMOVED then
            EVENT_MANAGER:UnregisterForEvent("FissalRelay_AuditBatchRemoveAck", EVENT_GUILD_MEMBER_REMOVED)
        end
    end

    local function SchedulePostKickSpacing(nowMs)
        if kicksSent > 0 and (kicksSent % KICK_BREATHER_EVERY == 0) then
            nextAllowedAtMs = nowMs + KICK_BREATHER_MS
        else
            nextAllowedAtMs = nowMs + SERVER_SPACING_MS
        end
    end

    if EVENT_GUILD_MEMBER_REMOVED then
        EVENT_MANAGER:RegisterForEvent("FissalRelay_AuditBatchRemoveAck", EVENT_GUILD_MEMBER_REMOVED, function(_, evGuildId, displayName)
            if not self.isAuditBatchRunning or not awaitingKickLower then return end
            if evGuildId ~= lockedGuildId then return end
            local cleanEv = string.gsub(string.lower(tostring(displayName or "")), "^@", "")
            if cleanEv == awaitingKickLower then
                awaitingKickLower = nil
                SchedulePostKickSpacing(GetGameTimeMilliseconds())
            end
        end)
    end

    local function ProcessTick()
        if not self.isAuditBatchRunning then
            CleanupBatchEvents()
            return
        end

        local nowMs = GetGameTimeMilliseconds()

        -- Wait for server ACK on in-flight kick before sending the next mutation
        if awaitingKickLower then
            if (nowMs - kickSentAtMs) < KICK_ACK_TIMEOUT_MS then
                return
            end
            awaitingKickLower = nil
            SchedulePostKickSpacing(nowMs)
        end

        if nowMs < nextAllowedAtMs then
            return
        end

        -- Verify we are still in the locked guild
        if not GetGuildName or (GetGuildName(lockedGuildId) or "") == "" then
            self:AbortAuditBatch("Lost membership in " .. lockedGuildName)
            return
        end

        self.auditBatchIndex = self.auditBatchIndex + 1

        if self.auditBatchIndex > self.auditBatchTotal then
            self.isAuditBatchRunning = false
            CleanupBatchEvents()
            self:SetAuditBatchPanelVisible(false)
            self.PrintChat(string.format("|c59E08ABatch Processing Complete (%s):|r Executed actions for %d / %d member(s).",
                lockedGuildName, executedCount, self.auditBatchTotal))
            self:UpdateAuditorUI()
            if firstMailItem and firstMailItem.member then
                self:ApplyAuditAction(firstMailItem.member, firstMailItem.action, false, lockedGuildId)
            end
            return
        end

        local item = self.auditBatchQueue[self.auditBatchIndex]
        if item and item.member then
            if self.auditBatchStatusLbl then
                self.auditBatchStatusLbl:SetText(string.format("[BATCH %s] (%d/%d): |c00FFCC%s|r [%s]...",
                    lockedGuildName, self.auditBatchIndex, self.auditBatchTotal, item.member.name, item.action))
            end
            local ok, isAuthFailure, errMsg = self:ApplyAuditAction(item.member, item.action, true, lockedGuildId)
            if not ok then
                if isAuthFailure then
                    self:AbortAuditBatch(string.format("Permission failed in %s: %s", lockedGuildName, tostring(errMsg or "Unauthorized")))
                    return
                end
                nextAllowedAtMs = nowMs + LOCAL_SPACING_MS
                return
            end

            executedCount = executedCount + 1
            if item.action == "Kick Only" then
                kicksSent = kicksSent + 1
                awaitingKickLower = string.gsub(string.lower(item.member.name or ""), "^@", "")
                kickSentAtMs = nowMs
                SchedulePostKickSpacing(nowMs)
            elseif item.action == "Void / Hide" then
                -- Purely local exclusion; skip 1.85s server delay
                nextAllowedAtMs = nowMs + LOCAL_SPACING_MS
            else
                -- Server note write (Exempt [LOA])
                nextAllowedAtMs = nowMs + SERVER_SPACING_MS
            end
        end
    end

    CleanupBatchEvents()
    ProcessTick()
    if self.isAuditBatchRunning then
        EVENT_MANAGER:RegisterForUpdate("FissalRelay_AuditBatchPacer", 100, ProcessTick)
    end
end

function FR:BindAuditorRow(row, m)
    if not row or not m then return end
    local rowGuildId = m.guildId or self:ResolveGuildId(self.selectedGuildIndex)
    local mailCount, lastMailTime = self:GetMemberMailInfo(m.name)
    local isPerm = (m.isPerm == true) or IsAuditPermNote(m.note)

    -- Name & Rich Tooltip
    row.nameLbl:SetText(m.name)
    row.nameLbl:SetMouseEnabled(true)
    row.nameLbl:SetHandler("OnMouseEnter", function(ctrl)
        InitializeTooltip(InformationTooltip, ctrl, TOP, 0, -4)
        self._auditDetailedSalesCache = self._auditDetailedSalesCache or {}
        local dsKey = tostring(rowGuildId or 0) .. "|" .. string.lower(m.name or "")
        local sDetails = self._auditDetailedSalesCache[dsKey]
        if sDetails == nil and FR.GetMemberDetailedSales then
            sDetails = FR:GetMemberDetailedSales(rowGuildId, m.name) or false
            self._auditDetailedSalesCache[dsKey] = sDetails
        end
        if sDetails == false then sDetails = nil end
        local statusTag = m.isOnline and "Online" or string.format("%d days offline", m.days or 0)
        local lines = {
            string.format("|c00FFCC%s|r  |c888888(Rank: %s | %s)|r", m.name, m.rank, statusTag),
        }
        if m.note and m.note ~= "" then
            local cleanNote = self:SanitizeNote(m.note)
            if cleanNote ~= "" then
                table.insert(lines, string.format("|cFFD700Member Note:|r |cFFFFFF%s|r", cleanNote))
            end
        end

        if FR.GetMemberJoinTimestamp then
            local joinTs, joinSrc = FR:GetMemberJoinTimestamp(rowGuildId, m.name)
            if joinTs and joinTs > 0 then
                local dateStr = nil
                if GetDateStringFromTimestamp then
                    local okD, dVal = pcall(GetDateStringFromTimestamp, joinTs)
                    if okD and dVal and dVal ~= "" then dateStr = dVal end
                end
                local agoStr = ZO_FormatDurationAgo and ZO_FormatDurationAgo(math.max(0, GetTimeStamp() - joinTs)) or ""
                local srcTag = (joinSrc == "roster_history") and "" or " (approx)"
                if dateStr and agoStr ~= "" then
                    table.insert(lines, string.format("|c888888Joined Guild:|r |c59E08A%s|r |c888888(%s ago%s)|r", dateStr, agoStr, srcTag))
                elseif dateStr then
                    table.insert(lines, string.format("|c888888Joined Guild:|r |c59E08A%s|r%s", dateStr, srcTag))
                end
            end
        end

        if mailCount > 0 then
            local agoStr = "just now"
            local ago = math.max(0, GetTimeStamp() - lastMailTime)
            if ago < 3600 then agoStr = string.format("%dm ago", math.floor(ago / 60))
            elseif ago < 86400 then agoStr = string.format("%dh ago", math.floor(ago / 3600))
            else agoStr = string.format("%dd ago", math.floor(ago / 86400)) end
            table.insert(lines, string.format("|c888888Mail History:|r |cFFCC00Mail: %d time(s) (last: %s)|r", mailCount, agoStr))
        else
            table.insert(lines, "|c888888Mail History:|r |c888888Never mailed check-in|r")
        end

        table.insert(lines, "")
        table.insert(lines, "|cE6C387Trade Velocity Breakdown:|r")
        if sDetails then
            table.insert(lines, string.format("- Current Trade Week: |c59E08A%d sales|r (|cFFD700%sg|r)",
                sDetails.thisWeekCount, ZO_LocalizeDecimalNumber(sDetails.thisWeekGold)))
            table.insert(lines, string.format("- Prior Trade Week:   |c59E08A%d sales|r (|cFFD700%sg|r)",
                sDetails.priorWeekCount, ZO_LocalizeDecimalNumber(sDetails.priorWeekGold)))
            table.insert(lines, string.format("- Total Recorded:     |c00FFCC%d sales|r (|cFFD700%sg|r)",
                sDetails.totalCount, ZO_LocalizeDecimalNumber(sDetails.totalGold)))
            if sDetails.lastSaleTs > 0 then
                local ago = math.max(0, GetTimeStamp() - sDetails.lastSaleTs)
                local agoStr = (ago < 86400) and string.format("%dh ago", math.floor(ago / 3600)) or string.format("%dd ago", math.floor(ago / 86400))
                table.insert(lines, string.format("- Last Recorded Sale: |c00FFCC%s|r", agoStr))
            else
                table.insert(lines, "- Last Recorded Sale: |c888888None recorded|r")
            end
        else
            table.insert(lines, string.format("- Recorded Sales: |c59E08A%d|r (|cFFD700%sg|r)", m.salesCount or 0, ZO_LocalizeDecimalNumber(m.salesGold or 0)))
        end

        table.insert(lines, "")
        table.insert(lines, "|cE6C387Treasury & Dues Status:|r")
        table.insert(lines, string.format("- Bank Deposits: |cFFAA00%sg|r", ZO_LocalizeDecimalNumber(m.deposits or 0)))
        local duesColor = m.duesMet and "59E08A" or "FF5555"
        table.insert(lines, string.format("- Dues Status: |c%s%s (%s)|r", duesColor, m.duesMet and "DUES MET" or "MISSING DUES", m.duesReason or "Unmet"))

        if isPerm then
            table.insert(lines, "")
            table.insert(lines, "|c00FFCC[PROTECTED]|r Permanent member note keyword detected!")
        end

        SetTooltipText(InformationTooltip, table.concat(lines, "\n"))
    end)
    row.nameLbl:SetHandler("OnMouseExit", function() ClearTooltip(InformationTooltip) end)

    -- Rank
    row.rankLbl:SetText(m.rank)

    -- Offline duration
    if m.isOnline then
        row.daysLbl:SetText("|c59E08AOnline|r")
    elseif (m.days or 0) == 0 then
        row.daysLbl:SetText("|c00FFCC< 1d|r")
    else
        local dayColor = m.days >= 30 and "FF5555" or (m.days >= 14 and "FFAA00" or "FFD700")
        row.daysLbl:SetText(string.format("|c%s%d days|r", dayColor, m.days))
    end

    -- Sales
    if m.salesCount and m.salesCount > 0 then
        local gVal = tonumber(m.salesGold) or 0
        local goldStr = gVal >= 1000000 and string.format("%.1fM", gVal / 1000000)
            or (gVal >= 1000 and string.format("%dk", math.floor(gVal / 1000))
            or string.format("%dg", gVal))
        row.salesLbl:SetText(string.format("|c59E08A%d|r |c888888(%s)|r", m.salesCount, goldStr))
    else
        row.salesLbl:SetText("|c6666660|r")
    end

    -- Bank Dues & Dues Status
    local depText
    if (m.deposits or 0) > 0 then
        local depColor = m.duesMet and "59E08A" or "FFAA00"
        depText = string.format("|c%s%sg|r", depColor, ZO_LocalizeDecimalNumber(m.deposits))
    elseif m.duesMet then
        depText = "|c59E08AMet|r"
    else
        depText = "|cFF5555Unmet|r"
    end
    row.duesLbl:SetText(depText)

    -- Note / Shield / Mail column
    if isPerm then
        row.noteLbl:SetText("|c00FFCC[PERM]|r")
    elseif mailCount > 0 then
        row.noteLbl:SetText(string.format("|cFFCC00Mail: %dx|r", mailCount))
    elseif m.note and m.note ~= "" then
        local cleanNote = self:SanitizeNote(m.note)
        if #cleanNote > 14 then
            cleanNote = string.sub(cleanNote, 1, 12) .. ".."
        end
        if cleanNote ~= "" then
            row.noteLbl:SetText(string.format("|cFFD700%s|r", cleanNote))
        else
            row.noteLbl:SetText("|c444444--|r")
        end
    else
        row.noteLbl:SetText("|c444444--|r")
    end

    row.noteLbl:SetMouseEnabled(true)
    row.noteLbl:SetHandler("OnMouseEnter", function(ctrl)
        InitializeTooltip(InformationTooltip, ctrl, TOP, 0, -4)
        local cleanTipNote = self:SanitizeNote(m.note)
        local tip = string.format("|c00FFCC%s|r\n|cFFD700Note:|r %s\n|c888888Mail Count:|r %d time(s) mailed",
            m.name, (cleanTipNote ~= "") and cleanTipNote or "None", mailCount)
        if isPerm then tip = tip .. "\n|c00FFCC[PROTECTED]|r Permanent member note keyword detected!" end
        SetTooltipText(InformationTooltip, tip)
    end)
    row.noteLbl:SetHandler("OnMouseExit", function() ClearTooltip(InformationTooltip) end)

    -- Dynamic Action button sync
    row.memberData = m
    local stagedAction = m.stagedAction or "Warn Mail"
    row.selectedAction = stagedAction
    for idx, act in ipairs(AUDIT_ACTIONS) do
        if act == stagedAction then
            row.actionIndex = idx
            break
        end
    end
    ApplyAuditActionStyle(row.actionBtn, stagedAction)

    -- Apply button handler
    row.applyBtn:SetHandler("OnClicked", function()
        self:ApplyAuditAction(m, row.selectedAction or "Warn Mail", false, rowGuildId)
    end)
end

function FR:RenderAuditorRows(keepScrollPos)
    local members = self.auditFilteredMembers or {}
    local total = #members

    if self.auditScrollList and self.CommitBrassScrollList then
        self:CommitBrassScrollList(self.auditScrollList, members, keepScrollPos ~= false)
    end

    if self.auditPageLbl then
        self.auditPageLbl:SetText(string.format("|cE6C387%d|r |c888888shown|r", total))
    end

    if self.auditStatLbl then
        local scopePrefix = ""
        if self.selectedGuildIndex == 0 then
            local aGId = self:ResolveGuildId(0)
            local aGName = (aGId and GetGuildName and GetGuildName(aGId)) or "Guild"
            scopePrefix = string.format("|cFFAA00[Single-Guild: %s]|r  |  ", aGName)
        end
        if not self.auditShieldActiveSellers and (self.auditStatusFilter or "all") ~= "met" then
            self.auditStatLbl:SetText(string.format("%s|cFF5555[!] Seller Shield OFF (Appear-Offline sellers listed)!|r Shown: |cFF5555%d|r | Excused: %d",
                scopePrefix, total, self.auditExcusedCount or 0))
        else
            self.auditStatLbl:SetText(string.format("%sRoster: %d | Flagged: |cFF5555%d|r | Shielded Active: |c59E08A%d|r | Excused: %d",
                scopePrefix, self.auditTotalMembers or 0, total, self.auditShieldedCount or 0, self.auditExcusedCount or 0))
        end
    end
end

function FR:TriggerInactivityMailHandoff(memberName, daysOffline, targetGuildId)
    local guildId = targetGuildId or self:ResolveGuildId(self.selectedGuildIndex)
    local guildName = GetGuildName(guildId) or "Guild"

    -- Auto-hide Console & suppress RaffleMailWindow while staging an audit warning letter
    self._auditMailDispatchActive = true
    if self.consoleWindow and not self.consoleWindow:IsHidden() and self.ToggleConsole then
        self:ToggleConsole(false)
    end
    if self.raffleMailWindow and not self.raffleMailWindow:IsHidden() then
        self.raffleMailWindow:SetHidden(true)
    end
    zo_callLater(function()
        if not SCENE_MANAGER or not SCENE_MANAGER:IsShowing("mailSend") then
            self._auditMailDispatchActive = false
        end
    end, 4000)

    if self.StageInactivityWarning then
        self:StageInactivityWarning(memberName, guildName, daysOffline)
    else
        if IsInGamepadPreferredMode and IsInGamepadPreferredMode() then
            self.PrintChat("|cFFCC00[Mail Notice]|r Switch out of Gamepad UI mode before staging warning mail.")
            return
        end
        SCENE_MANAGER:Show("mailSend")
        zo_callLater(function()
            if IsInGamepadPreferredMode and IsInGamepadPreferredMode() then return end
            if not SCENE_MANAGER or not SCENE_MANAGER:IsShowing("mailSend") then return end
            if self.ResetMailComposeForm then
                self:ResetMailComposeForm()
            else
                if ClearQueuedMail then pcall(ClearQueuedMail) end
                if QueueMoneyAttachment then pcall(QueueMoneyAttachment, 0) end
                if QueueCOD then pcall(QueueCOD, 0) end
                if MAIL_SEND and MAIL_SEND.ClearFields then pcall(function() MAIL_SEND:ClearFields() end) end
            end
            local subj = string.format("[%s] Roster Check-in", guildName)
            local body = string.format("Greetings %s,\n\nThis is a friendly check-in from %s! We noticed you haven't logged in for %d days. If you are taking a break, please let an officer know so we can safeguard your roster spot!\n\nWarm regards,\n%s Staff",
                memberName, guildName, daysOffline, guildName)
            if self.TruncateUtf8 then
                subj = self:TruncateUtf8(subj, 50)
                body = self:TruncateUtf8(body, 700)
            end
            if ZO_MailSendToField then ZO_MailSendToField:SetText(memberName) end
            if ZO_MailSendSubjectField then ZO_MailSendSubjectField:SetText(subj) end
            if ZO_MailSendBodyField then
                ZO_MailSendBodyField:SetText(body)
                ZO_MailSendBodyField:TakeFocus()
            end
        end, 200)
    end

    self.PrintChat(string.format("Inactivity warning staged for %s (%d days offline in %s).",
        memberName, daysOffline, guildName))
end

function FR:ExportAuditToChat()
    local guildId = self:ResolveGuildId(self.selectedGuildIndex)
    local guildName = GetGuildName(guildId) or "Guild"
    local members = self.auditFilteredMembers or {}

    self.PrintChat(string.format("=== Inactivity Purge Audit: %s (%d+ Days Offline) ===", guildName, self.auditFilterDays or 14))
    self.PrintChat(string.format("Found %d flagged members. Summary:", #members))

    local count = math.min(#members, 15)
    for i = 1, count do
        local m = members[i]
        df("  - %s (%d days offline, %s) | Sales: %d (%sg) | Bank: %sg | %s",
            m.name, m.days, m.rank, m.salesCount or 0, ZO_LocalizeDecimalNumber(m.salesGold or 0),
            ZO_LocalizeDecimalNumber(m.deposits or 0), m.duesMet and "|c59E08A[DUES MET]|r" or "|cFF5555[UNMET]|r")
    end
    if #members > count then
        df("  ...and %d more inactive members saved to SavedVariables.", #members - count)
    end
end

--[[ =========================================================================
     CHUNKED AUDIT REBUILD & SHADOW RECONCILIATION ENGINE
     Volatile RAM scan state (FR._auditScans) — never persisted in SavedVars!
========================================================================= ]]--

local FRAME_BUDGET_MS = 2.0
local MAX_PER_TICK    = 2000

function FR:CancelAuditRebuild(domain)
    local domains = self.savedVars and self.savedVars.audit and self.savedVars.audit.domains
    if domain then
        local a = domains and domains[domain]
        if a and a.scan ~= nil then
            a.scan = nil
        end
        EVENT_MANAGER:UnregisterForUpdate("FissalAuditRebuild_" .. tostring(domain))
        local wasActive = (self._auditScans and self._auditScans[domain] ~= nil) or false
        if self._auditScans then
            self._auditScans[domain] = nil
        end
        if wasActive and a then
            a.valid = false
            a.generation = (a.generation or 0) + 1
        end
        return wasActive
    else
        local anyActive = false
        for d in pairs(self._auditScans or {}) do
            EVENT_MANAGER:UnregisterForUpdate("FissalAuditRebuild_" .. tostring(d))
            local a = domains and domains[d]
            if a then
                a.scan = nil
                a.valid = false
                a.generation = (a.generation or 0) + 1
            end
            anyActive = true
        end
        self._auditScans = {}
        return anyActive
    end
end

function FR:BeginRebuild(domain)
    if not self.savedVars or not self.savedVars.audit or not self.savedVars.audit.domains then return end
    local a = self.savedVars.audit.domains[domain]
    if not a then return end

    -- Always scrub any legacy persisted a.scan from SavedVariables so reloads can never deadlock rebuilds
    a.scan = nil

    self._auditScans = self._auditScans or {}
    if self._auditScans[domain] then return end -- already running in volatile RAM

    local records = (domain == "sales") and self.savedVars.sales or (self.savedVars.staff and self.savedVars.staff.bankDeposits)
    if not records then return end

    self._auditScans[domain] = {
        ceiling  = self.savedVars.nextSeq or 0,
        count    = 0,
        iter     = nil,
        pending  = {},
        startGen = a.generation or 0,
    }
    a.valid = false

    local updateEventName = "FissalAuditRebuild_" .. tostring(domain)
    EVENT_MANAGER:UnregisterForUpdate(updateEventName)
    EVENT_MANAGER:RegisterForUpdate(updateEventName, 0, function()
        self:RebuildTick(domain)
    end)
end

function FR:RebuildTick(domain)
    local updateEventName = "FissalAuditRebuild_" .. tostring(domain)
    local a = self.savedVars and self.savedVars.audit and self.savedVars.audit.domains and self.savedVars.audit.domains[domain]
    local s = self._auditScans and self._auditScans[domain]
    if not a or not s then
        EVENT_MANAGER:UnregisterForUpdate(updateEventName)
        if self._auditScans then self._auditScans[domain] = nil end
        return
    end

    local records = (domain == "sales") and self.savedVars.sales or (self.savedVars.staff and self.savedVars.staff.bankDeposits)
    if not records then
        EVENT_MANAGER:UnregisterForUpdate(updateEventName)
        self._auditScans[domain] = nil
        return
    end

    -- Check generation BEFORE calling next(records, s.iter) so concurrent PruneExpiredData never causes invalid key to 'next'
    if (a.generation or 0) ~= s.startGen then
        EVENT_MANAGER:UnregisterForUpdate(updateEventName)
        self._auditScans[domain] = nil
        return self:BeginRebuild(domain)
    end

    local t0 = GetGameTimeMilliseconds()
    local n = 0
    local ok, k, v = pcall(next, records, s.iter)
    if not ok then
        EVENT_MANAGER:UnregisterForUpdate(updateEventName)
        self._auditScans[domain] = nil
        return self:BeginRebuild(domain)
    end

    while k ~= nil do
        local seq = (type(v) == "table" and v.seq) or 0
        if seq <= s.ceiling then
            s.count = s.count + 1
        end
        n = n + 1
        if n >= MAX_PER_TICK or (GetGameTimeMilliseconds() - t0) >= FRAME_BUDGET_MS then
            s.iter = k
            return
        end
        k, v = next(records, k)
    end

    -- Scan complete
    EVENT_MANAGER:UnregisterForUpdate(updateEventName)

    if (a.generation or 0) ~= s.startGen then
        -- Something pruned/mutated mid-scan; restart cleanly
        self._auditScans[domain] = nil
        return self:BeginRebuild(domain)
    end

    self:CommitRebuild(domain)
end

function FR:CommitRebuild(domain)
    local a = self.savedVars and self.savedVars.audit and self.savedVars.audit.domains and self.savedVars.audit.domains[domain]
    local s = self._auditScans and self._auditScans[domain]
    if not a or not s then return end

    -- Step 1: adopt scan result. Everything <= ceiling is now counted.
    a.counter   = s.count
    a.watermark = s.ceiling

    -- Step 2: drain buffered live events strictly > ceiling
    table.sort(s.pending)
    for _, seq in ipairs(s.pending) do
        if seq > a.watermark then
            a.watermark = seq
            a.counter   = a.counter + 1
        end
    end

    self._auditScans[domain] = nil
    a.scan  = nil
    a.valid = true

    if self.UpdateHUD then self:UpdateHUD() end
    if self.UpdateConsoleStatus then self:UpdateConsoleStatus() end
end

function FR:ScheduleShadowReconciliation()
    local function TryReconcile()
        if IsUnitInCombat and IsUnitInCombat("player") then
            zo_callLater(TryReconcile, 15000)
            return
        end
        self:RunShadowReconciliation()
    end
    zo_callLater(TryReconcile, 10000)
end

function FR:RunShadowReconciliation()
    if not self.savedVars or not self.savedVars.audit or not self.savedVars.audit.domains then return end
    if self.BeginRebuild then
        self:BeginRebuild("sales")
        self:BeginRebuild("deposits")
    end
end
