--[[
    FissalRelay_Bids.lua
    Kiosk Recon & Bids Vault for Fissal Relay Prime
    Crafted by Echo & Fissal for Fissal Relay and the Redfur Guilds.

    Features:
      • Comprehensive Kiosk Bids Ledger tracking all guild kiosk bid submissions,
        direct purchases, and refunds parsed from LibHistoire banked currency events
      • Dynamic Kiosk Status Resolver (Won, Active Bid, Refunded, Closed) eliminating
        stale pending badges past trade-week reset
      • Multi-Guild filter tabs ([All Guilds], [Post], [Caravan], [Dealers])
      • Trade-Week Round filtering ([Active Round], [Prior Round], [All History])
      • Sortable column headers (Guild, Trader, Bidder, Amount, Status, Date)
      • Financial Telemetry Ribbon summarizing bids placed, total committed gold, and refunds
      • Ground Recon Vault cataloging scouted trader kiosks across Tamriel
      • Mouse wheel scrolling and smooth pagination
]]--

FissalRelay = FissalRelay or {}
local FR = FissalRelay

FR.bidsSubView = "bids" -- "bids", "recon", or "speedrun"
FR.bidsGuildFilter = "ALL" -- "ALL" or specific guildId (number)
FR.bidsRoundFilter = "CURRENT" -- "CURRENT", "PRIOR", or "ALL"
FR.reconStatusFilter = "ALL" -- "ALL", "VERIFIED", "UNVERIFIED", "VACANT", "OUTLAW"
FR.reconSearchQuery = ""
FR.bidsSortCol = "timestamp"
FR.bidsSortAsc = false
FR.bidsList = {}
FR.reconList = {}

local function FormatTimestampESO(ts)
    ts = tonumber(ts) or 0
    if ts <= 0 then return "Recorded" end
    if GetDateStringFromTimestamp then
        local ok, dStr = pcall(GetDateStringFromTimestamp, ts)
        if ok and dStr and dStr ~= "" then
            if ZO_FormatTime and TIME_FORMAT_STYLE_CLOCK_TIME and TIME_FORMAT_PRECISION_TWENTY_FOUR_HOUR then
                local okT, tStr = pcall(ZO_FormatTime, ts % 86400, TIME_FORMAT_STYLE_CLOCK_TIME, TIME_FORMAT_PRECISION_TWENTY_FOUR_HOUR)
                if okT and tStr and tStr ~= "" then
                    return string.format("%s %s UTC", dStr, tStr)
                end
            end
            return dStr
        end
    end
    local ago = math.max(0, (GetTimeStamp and GetTimeStamp() or 0) - ts)
    if ZO_FormatDurationAgo then
        return ZO_FormatDurationAgo(ago)
    end
    return "Recorded"
end

local function PreserveOutlawNotes(existing, newNotes)
    local merged = (newNotes and newNotes ~= "") and newNotes or (existing and existing.notes) or ""
    if existing and existing.notes and string.find(string.lower(existing.notes), "outlaw", 1, true)
        and not string.find(string.lower(merged), "outlaw", 1, true)
    then
        merged = (merged ~= "") and (existing.notes .. " • " .. merged) or existing.notes
    end
    return merged
end

--[[ =========================================================================
     DATA GATHERING & STATUS RESOLUTION
========================================================================= ]]--

function FR:CollectBidsData()
    local rawBids = {}
    if self.savedVars and self.savedVars.staff and self.savedVars.staff.bids then
        for id, b in pairs(self.savedVars.staff.bids) do
            table.insert(rawBids, b)
        end
    end

    local now = GetTimeStamp()
    local curWeekStart, curWeekEnd = 0, 0
    if self.GetTuesdayTradeWeek then
        curWeekStart, curWeekEnd = self:GetTuesdayTradeWeek(now)
    else
        curWeekStart = now - (7 * 86400)
        curWeekEnd = now + (7 * 86400)
    end
    local priorWeekStart = curWeekStart - 604800
    local priorWeekEnd = curWeekStart

    local filtered = {}
    local roundFilt = self.bidsRoundFilter or "CURRENT"
    local guildFilt = self.bidsGuildFilter or "ALL"

    for _, b in ipairs(rawBids) do
        local ts = tonumber(b.timestamp) or 0
        local matchGuild = (guildFilt == "ALL") or (b.guildId == guildFilt)
        local matchRound = true

        if roundFilt == "CURRENT" then
            matchRound = (ts >= curWeekStart)
        elseif roundFilt == "PRIOR" then
            matchRound = (ts >= priorWeekStart and ts < priorWeekEnd)
        elseif roundFilt == "ALL" then
            matchRound = true
        end

        if matchGuild and matchRound then
            -- Resolve status dynamically
            local statusText, statusColor = "Pending", "FFCC00"
            if self.ResolveBidStatus then
                statusText, statusColor = self:ResolveBidStatus(b)
            else
                statusText = b.status or "Pending"
                statusColor = (statusText == "Won" and "59E08A") or (string.find(statusText, "Refund") and "888888") or "FFCC00"
            end

            local resolvedBid = {
                id = b.id,
                timestamp = ts,
                guildId = b.guildId,
                guildName = b.guildName or (b.guildId and GetGuildName(b.guildId)) or "Guild",
                bidder = b.bidder or "Staff",
                kioskName = b.kioskName or "Unknown Kiosk",
                amount = tonumber(b.amount) or 0,
                statusText = statusText,
                statusColor = statusColor,
                rawStatus = b.status,
                refundTime = b.refundTime,
            }
            table.insert(filtered, resolvedBid)
        end
    end

    -- Sort data
    local col = self.bidsSortCol or "timestamp"
    local asc = self.bidsSortAsc or false

    table.sort(filtered, function(a, b)
        local valA, valB
        if col == "guild" then
            valA = a.guildName:lower()
            valB = b.guildName:lower()
        elseif col == "kiosk" then
            valA = a.kioskName:lower()
            valB = b.kioskName:lower()
        elseif col == "bidder" then
            valA = a.bidder:lower()
            valB = b.bidder:lower()
        elseif col == "amount" then
            valA = a.amount
            valB = b.amount
        elseif col == "status" then
            valA = a.statusText:lower()
            valB = b.statusText:lower()
        else
            valA = a.timestamp
            valB = b.timestamp
        end

        if valA == valB then
            return a.timestamp > b.timestamp
        end
        if asc then
            return valA < valB
        else
            return valA > valB
        end
    end)

    self.bidsList = filtered
end

function FR:InvalidateReconCache()
    self._reconDataVersion = (self._reconDataVersion or 0) + 1
    self._reconMasterCache = nil
end

function FR:EnsureReconMasterCache()
    local curWeekStart = self.GetTuesdayTradeWeek and self:GetTuesdayTradeWeek(GetTimeStamp()) or 0
    local dataVer = self._reconDataVersion or 0
    local sheetRef = self.SpreadsheetKiosks or (self.savedVars and self.savedVars.spreadsheetKiosks) or nil

    local cache = self._reconMasterCache
    if cache and cache.version == dataVer and cache.weekStart == curWeekStart and cache.sheetRef == sheetRef then
        return cache
    end

    local reconMap = {}

    local function IsKioskVacant(k)
        if k.guildId and tonumber(k.guildId) and tonumber(k.guildId) > 0 then return false end
        local src = tostring(k.source or "")
        if src == "Guild Finder Sweep" or src == "Guild ID Probe" or src == "Owned Guild Stall" or src == "Owned Ledger" then
            return false
        end
        if k.isOpen == true or k.isVacant == true then return true end
        local gName = string.lower(k.guildName or "")
        if gName == "" or gName == "none" or gName == "empty" or gName == "open" or gName == "vacant" or gName == "unhired" or gName == "no trader" or gName == "open spot" or gName == "none (open spot)" or gName == "no hiring guild (vacant)" or gName == "unclaimed" then
            return true
        end
        return false
    end

    -- 0. Seed all canonical Tamriel kiosks from KIOSK_DIRECTORY
    if self.KIOSK_DIRECTORY then
        for traderName, dirInfo in pairs(self.KIOSK_DIRECTORY) do
            local traderKey = string.lower(traderName)
            reconMap[traderKey] = {
                trader = dirInfo.trader or traderName,
                city = dirInfo.city or "Tamriel",
                zone = dirInfo.zone or "Tamriel",
                guildId = 0,
                guildName = "Unverified",
                timestamp = 0,
                isOpen = false,
                isCurrentWeek = false,
                isPriorWeek = false,
                isUnverified = true,
                source = "Directory",
                notes = dirInfo.isOutlaw and "Outlaws Refuge" or "",
            }
        end
    end

    -- 1. Ingest synced spreadsheet kiosks from Fissal Relay (blacklist & directory guarded, preserving Outlaws Refuge notes)
    local sheetKiosks = sheetRef or {}
    for key, sk in pairs(sheetKiosks) do
        local rawName = sk.trader or key
        local resolved = self.ResolveCanonicalKiosk and self:ResolveCanonicalKiosk(rawName, sk.city, sk.zone) or nil
        local canonicalName = (resolved and resolved.trader) or rawName
        local isBlacklisted = self.IsBlacklistedTrader and self:IsBlacklistedTrader(canonicalName)
        local isAllowed = (not isBlacklisted) and (not self.ResolveCanonicalKiosk or (resolved and resolved.matchedDirectory))
        if isAllowed then
            local traderKey = string.lower(canonicalName)
            local existing = reconMap[traderKey]
            local isOpen = IsKioskVacant(sk)
            local ts = tonumber(sk.timestamp or sk.updatedAt) or 0
            local isCur = (ts >= curWeekStart and curWeekStart > 0)
            reconMap[traderKey] = {
                trader = canonicalName,
                city = (resolved and resolved.city) or sk.city or (existing and existing.city) or "Unknown",
                zone = (resolved and resolved.zone) or sk.zone or (existing and existing.zone) or "Unknown",
                guildId = tonumber(sk.guildId) or 0,
                guildName = isOpen and "None (Open Spot)" or (sk.guildName or "Unknown"),
                timestamp = ts,
                isOpen = isOpen,
                isCurrentWeek = isCur,
                isPriorWeek = (ts > 0 and not isCur),
                isUnverified = (ts == 0),
                source = sk.source or "Spreadsheet",
                notes = PreserveOutlawNotes(existing, sk.notes),
            }
        end
    end

    -- 2. Ingest in-game ground truth & Guild Finder sweep observations (authoritative recon)
    if self.savedVars and self.savedVars.kiosks then
        for trader, k in pairs(self.savedVars.kiosks) do
            local rawName = k.trader or trader
            local resolved = self.ResolveCanonicalKiosk and self:ResolveCanonicalKiosk(rawName, k.city, k.zone) or nil
            local canonicalName = (resolved and resolved.trader) or rawName
            local isBlacklisted = self.IsBlacklistedTrader and self:IsBlacklistedTrader(canonicalName)
            local isAllowed = (not isBlacklisted) and (not self.ResolveCanonicalKiosk or (resolved and resolved.matchedDirectory))
            if isAllowed then
                local traderKey = string.lower(canonicalName)
                local isOpen = IsKioskVacant(k)
                local existing = reconMap[traderKey]
                local ts = tonumber(k.timestamp) or 0
                local existingIsSheet = existing and (existing.source == "Spreadsheet" or existing.source == "Tamriel United")
                if not existing or ts >= (existing.timestamp or 0) or (ts >= curWeekStart and curWeekStart > 0 and existingIsSheet) then
                    local isCur = (ts >= curWeekStart and curWeekStart > 0)
                    local effGuildName = k.guildName or "None"
                    if not isOpen and string.lower(effGuildName) == "vacant" then
                        effGuildName = "Available Trader Kiosk"
                    end
                    reconMap[traderKey] = {
                        trader = canonicalName,
                        city = (resolved and resolved.city) or k.city or (existing and existing.city) or "?",
                        zone = (resolved and resolved.zone) or k.zone or (existing and existing.zone) or "?",
                        guildId = tonumber(k.guildId) or 0,
                        guildName = isOpen and "None (Open Spot)" or effGuildName,
                        timestamp = ts,
                        isOpen = isOpen,
                        isCurrentWeek = isCur,
                        isPriorWeek = (ts > 0 and not isCur),
                        isUnverified = (ts == 0),
                        source = k.source or "Scouted",
                        notes = PreserveOutlawNotes(existing, k.notes),
                    }
                end
            end
        end
    end

    local masterRows = {}
    local verifiedThisWeekCount = 0
    local vacantCount = 0
    local unverifiedCount = 0

    for _, k in pairs(reconMap) do
        if k.isCurrentWeek then
            verifiedThisWeekCount = verifiedThisWeekCount + 1
            if k.isOpen then
                vacantCount = vacantCount + 1
            end
        elseif k.isUnverified then
            unverifiedCount = unverifiedCount + 1
        end

        local lowerNotes = string.lower(k.notes or "")
        local lowerCity = string.lower(k.city or "")
        k._isOutlaw = (string.find(lowerNotes, "outlaw", 1, true) ~= nil) or (string.find(lowerCity, "refuge", 1, true) ~= nil)
        k._sortTrader = string.lower(k.trader or "")
        k._sortLoc = lowerCity .. " " .. string.lower(k.zone or "")
        k._sortGuild = string.lower(k.guildName or "")
        k._sortSource = string.lower(k.source or "")
        k._searchHay = string.lower(string.format("%s %s %s %s %s %s",
            k.trader or "",
            k.city or "",
            k.zone or "",
            k.guildName or "",
            k.source or "",
            k.notes or ""))

        masterRows[#masterRows + 1] = k
    end

    local knownGuildsCount = 0
    if self.savedVars and self.savedVars.knownTradingGuilds then
        for _ in pairs(self.savedVars.knownTradingGuilds) do
            knownGuildsCount = knownGuildsCount + 1
        end
    end

    cache = {
        version = dataVer,
        weekStart = curWeekStart,
        sheetRef = sheetRef,
        rows = masterRows,
        totalDirectoryCount = #masterRows > 0 and #masterRows or (self.KIOSK_DIRECTORY_COUNT or 288),
        verifiedThisWeekCount = verifiedThisWeekCount,
        vacantCount = vacantCount,
        unverifiedCount = unverifiedCount,
        knownGuildsCount = knownGuildsCount,
    }
    self._reconMasterCache = cache
    return cache
end

function FR:CollectReconData()
    local cache = self:EnsureReconMasterCache()
    self.reconTotalDirectoryCount = cache.totalDirectoryCount
    self.reconVerifiedThisWeekCount = cache.verifiedThisWeekCount
    self.reconVacantCount = cache.vacantCount
    self.reconUnverifiedCount = cache.unverifiedCount
    self.reconKnownGuildsCount = cache.knownGuildsCount

    local recon = {}
    local statusFilt = self.reconStatusFilter or "ALL"
    local searchQ = string.lower(tostring(self.reconSearchQuery or "")):gsub("^%s+", ""):gsub("%s+$", "")

    local masterRows = cache.rows
    for i = 1, #masterRows do
        local k = masterRows[i]
        local passStatus = true
        if statusFilt == "VERIFIED" then
            passStatus = (k.isCurrentWeek == true)
        elseif statusFilt == "UNVERIFIED" then
            passStatus = (not k.isCurrentWeek)
        elseif statusFilt == "VACANT" then
            passStatus = (k.isOpen == true and k.isCurrentWeek == true)
        elseif statusFilt == "OUTLAW" then
            passStatus = (k._isOutlaw == true)
        end

        if passStatus and (searchQ == "" or string.find(k._searchHay, searchQ, 1, true) ~= nil) then
            recon[#recon + 1] = k
        end
    end

    local sortCol = self.reconSortCol
    local asc = self.reconSortAsc or false

    local function DefaultPriorityCompare(a, b)
        local aOpenCur = (a.isOpen and a.isCurrentWeek) and 1 or 0
        local bOpenCur = (b.isOpen and b.isCurrentWeek) and 1 or 0
        if aOpenCur ~= bOpenCur then
            return aOpenCur > bOpenCur
        end
        local aCur = a.isCurrentWeek and 1 or 0
        local bCur = b.isCurrentWeek and 1 or 0
        if aCur ~= bCur then
            return aCur > bCur
        end
        if (a.timestamp or 0) ~= (b.timestamp or 0) then
            return (a.timestamp or 0) > (b.timestamp or 0)
        end
        if (a.zone or "") ~= (b.zone or "") then
            return (a.zone or "") < (b.zone or "")
        end
        return (a.trader or "") < (b.trader or "")
    end

    local function ReconStatusTier(item)
        if item.isOpen and item.isCurrentWeek then return 4 end
        if item.isCurrentWeek then return 3 end
        if item.isPriorWeek then return 2 end
        return 1
    end

    -- 3. Sort by selected Recon column header or default 4-tier priority
    table.sort(recon, function(a, b)
        if not sortCol then
            return DefaultPriorityCompare(a, b)
        end
        local valA, valB
        if sortCol == "guild" then -- TRADER NPC
            valA = a._sortTrader
            valB = b._sortTrader
        elseif sortCol == "kiosk" then -- CITY / ZONE
            valA = a._sortLoc
            valB = b._sortLoc
        elseif sortCol == "bidder" then -- STATUS
            valA = ReconStatusTier(a)
            valB = ReconStatusTier(b)
        elseif sortCol == "amount" then -- CONTROLLING GUILD
            valA = a._sortGuild
            valB = b._sortGuild
        elseif sortCol == "status" then -- SOURCE
            valA = a._sortSource
            valB = b._sortSource
        else -- "timestamp" / SCOUTED
            valA = tonumber(a.timestamp) or 0
            valB = tonumber(b.timestamp) or 0
        end

        if valA == valB then
            return DefaultPriorityCompare(a, b)
        end
        if asc then
            return valA < valB
        else
            return valA > valB
        end
    end)

    self.reconList = recon
end

--[[ =========================================================================
     UI CONSTRUCTION
========================================================================= ]]--

function FR:BuildBidsReconUI(parent)
    local wm = WINDOW_MANAGER
    local panel = wm:CreateControl("FissalRelay_Console_Tab4", parent, CT_CONTROL)
    panel:SetAnchorFill()
    panel:SetHidden(true)
    self.consoleTabs[4] = panel

    -- 1. Main Backdrop Card
    local card = wm:CreateControl("$(parent)_Card", panel, CT_BACKDROP)
    card:SetAnchorFill()
    card:SetCenterColor(0.06, 0.06, 0.08, 0.85)
    card:SetEdgeColor(0.30, 0.25, 0.18, 0.70)
    card:SetEdgeTexture("", 8, 1, 0)
    card:SetMouseEnabled(true)

    -- 2. Sub-View Switcher Bar (Bids Ledger vs Ground Recon)
    local bidsBtn = wm:CreateControl("$(parent)_BidsBtn", card, CT_BUTTON)
    bidsBtn:SetAnchor(TOPLEFT, card, TOPLEFT, 12, 6)
    bidsBtn:SetDimensions(140, 24)
    bidsBtn:SetFont("ZoFontGameBold")
    bidsBtn:SetText("Kiosk Bids Ledger")
    self:StyleTactileButton(bidsBtn, {
        normalBg = { 0.06, 0.06, 0.09, 0.85 },
        hoverBg = { 0.14, 0.12, 0.06, 0.95 },
        normalEdge = { 0.35, 0.28, 0.18, 0.60 },
        hoverEdge = { 0.90, 0.70, 0.20, 1.0 },
        normalTextColor = { 0.7, 0.7, 0.7, 1 },
        hoverTextColor = { 1, 0.9, 0.4, 1 },
        tooltipTitle = "Kiosk Bids Ledger",
        tooltipText = "View all guild kiosk bid submissions, won kiosks, and bid refunds parsed from LibHistoire banked currency logs.",
    })
    bidsBtn:SetHandler("OnClicked", function()
        self.bidsSubView = "bids"
        self:UpdateBidsUI()
    end)
    self.bidsTabBtn = bidsBtn

    local reconBtn = wm:CreateControl("$(parent)_ReconBtn", card, CT_BUTTON)
    reconBtn:SetAnchor(LEFT, bidsBtn, RIGHT, 8, 0)
    reconBtn:SetDimensions(140, 24)
    reconBtn:SetFont("ZoFontGameBold")
    reconBtn:SetText("Ground Recon Vault")
    self:StyleTactileButton(reconBtn, {
        normalBg = { 0.06, 0.06, 0.09, 0.85 },
        hoverBg = { 0.08, 0.16, 0.18, 0.95 },
        normalEdge = { 0.25, 0.25, 0.30, 0.60 },
        hoverEdge = { 0, 0.90, 0.80, 1.0 },
        normalTextColor = { 0.7, 0.7, 0.7, 1 },
        hoverTextColor = { 0, 1, 0.9, 1 },
        tooltipTitle = "Ground Recon Vault",
        tooltipText = "View all trader kiosks scouted in-person or harvested via Guild Finder across Tamriel.",
    })
    reconBtn:SetHandler("OnClicked", function()
        self.bidsSubView = "recon"
        self:UpdateBidsUI()
    end)
    self.reconTabBtn = reconBtn

    local speedrunBtn = wm:CreateControl("$(parent)_SpeedrunBtn", card, CT_BUTTON)
    speedrunBtn:SetAnchor(LEFT, reconBtn, RIGHT, 8, 0)
    speedrunBtn:SetDimensions(136, 24)
    speedrunBtn:SetFont("ZoFontGameBold")
    speedrunBtn:SetText("Flip Speedrun")
    self:StyleTactileButton(speedrunBtn, {
        normalBg = { 0.06, 0.06, 0.09, 0.85 },
        hoverBg = { 0.06, 0.18, 0.12, 0.95 },
        normalEdge = { 0.25, 0.35, 0.28, 0.65 },
        hoverEdge = { 0.25, 0.95, 0.55, 1.0 },
        normalTextColor = { 0.7, 0.85, 0.75, 1 },
        hoverTextColor = { 0.4, 1, 0.65, 1 },
        tooltipTitle = "Trader Flip Speedrun Checklist",
        tooltipText = "Scan-first open-spot predictor & 1-click Housing / Wayshrine / Player teleport checklist for reset night.",
    })
    speedrunBtn:SetHandler("OnClicked", function()
        self.bidsSubView = "speedrun"
        self:UpdateBidsUI()
    end)
    self.speedrunTabBtn = speedrunBtn

    local scoutNowBtn = wm:CreateControl("$(parent)_ScoutNowBtn", card, CT_BUTTON)
    scoutNowBtn:SetAnchor(TOPRIGHT, card, TOPRIGHT, -12, 6)
    scoutNowBtn:SetDimensions(145, 24)
    scoutNowBtn:SetFont("ZoFontGameSmall")
    scoutNowBtn:SetText("Scout Current Kiosk")
    self:StyleTactileButton(scoutNowBtn, {
        normalBg = { 0.04, 0.12, 0.12, 0.90 },
        hoverBg = { 0.06, 0.18, 0.18, 0.98 },
        normalEdge = { 0, 0.75, 0.65, 0.80 },
        hoverEdge = { 0, 1.0, 0.85, 1.0 },
        normalTextColor = { 0, 1, 0.8, 1 },
        hoverTextColor = { 0.4, 1, 0.9, 1 },
        tooltipTitle = "Scout Current Kiosk",
        tooltipText = "Record an instant reconnaissance log of the guild trader you are currently interacting with or targeting in the world.",
    })
    scoutNowBtn:SetHandler("OnClicked", function()
        local recorded = self:RecordKioskObservation()
        if not recorded and self.InspectUnitKiosk then
            recorded = self:InspectUnitKiosk("interact", "Manual Scout", false)
                or self:InspectUnitKiosk("reticleover", "Manual Scout", false)
        end
        if recorded then
            self.PrintChat("Ground recon observation captured!")
            self:UpdateBidsUI()
        else
            self.PrintChat("No trader interaction or reticle target active. Aim at or open a guild trader to scout.")
        end
    end)

    local sweepTamrielBtn = wm:CreateControl("$(parent)_SweepTamrielBtn", card, CT_BUTTON)
    sweepTamrielBtn:SetAnchor(RIGHT, scoutNowBtn, LEFT, -8, 0)
    sweepTamrielBtn:SetDimensions(155, 24)
    sweepTamrielBtn:SetFont("ZoFontGameSmall")
    sweepTamrielBtn:SetText("Sweep Tamriel Kiosks")
    self:StyleTactileButton(sweepTamrielBtn, {
        normalBg = { 0.14, 0.10, 0.04, 0.90 },
        hoverBg = { 0.22, 0.16, 0.06, 0.98 },
        normalEdge = { 0.85, 0.65, 0.15, 0.80 },
        hoverEdge = { 1.0, 0.85, 0.25, 1.0 },
        normalTextColor = { 1.0, 0.85, 0.30, 1 },
        hoverTextColor = { 1.0, 0.95, 0.60, 1 },
        tooltipTitle = "Autonomous Tamriel Kiosk Sweep",
        tooltipText = "Sweeps all Guild Finder categories, alliances, and languages + probes 630+ known PC-NA trading guild IDs to map Tamriel guild traders without porting.",
    })
    sweepTamrielBtn:SetHandler("OnClicked", function()
        if self.StartKioskSweep then
            self:StartKioskSweep()
        else
            self.PrintChat("Kiosk Recon Sweep engine not loaded.")
        end
    end)
    self.sweepTamrielBtn = sweepTamrielBtn

    -- 3. Secondary Filter Bar (Guild Filter Tabs & Trade-Week Cycler)
    local filterBar = wm:CreateControl("$(parent)_FilterBar", card, CT_CONTROL)
    filterBar:SetAnchor(TOPLEFT, card, TOPLEFT, 12, 34)
    filterBar:SetAnchor(TOPRIGHT, card, TOPRIGHT, -12, 34)
    filterBar:SetHeight(28)
    self.bidsFilterBar = filterBar

    -- Guild Filter Buttons: [All Guilds] + 5 dynamic guild slots (refreshed on membership changes)
    self.bidsGuildBtns = {}
    self.bidsGuildSlotBtns = {}
    local allGuildBtn = wm:CreateControl("$(parent)_G_ALL", filterBar, CT_BUTTON)
    allGuildBtn:SetAnchor(LEFT, filterBar, LEFT, 0, 0)
    allGuildBtn:SetDimensions(74, 22)
    allGuildBtn:SetFont("ZoFontGameSmall")
    allGuildBtn:SetText("All Guilds")
    self:StyleTactileButton(allGuildBtn, {
        normalBg = { 0.08, 0.08, 0.12, 0.85 },
        hoverBg = { 0.12, 0.18, 0.22, 0.95 },
        normalEdge = { 0.30, 0.30, 0.35, 0.65 },
        hoverEdge = { 0, 0.85, 0.75, 1.0 },
    })
    allGuildBtn:SetHandler("OnClicked", function()
        self.bidsGuildFilter = "ALL"
        self:UpdateBidsFilterButtons()
        self:UpdateBidsUI()
    end)
    self.bidsAllGuildBtn = allGuildBtn
    self.bidsGuildBtns["ALL"] = allGuildBtn

    local prevCtrl = allGuildBtn
    for slot = 1, 5 do
        local gBtn = wm:CreateControl("$(parent)_GSlot_" .. slot, filterBar, CT_BUTTON)
        gBtn:SetAnchor(LEFT, prevCtrl, RIGHT, 6, 0)
        gBtn:SetDimensions(72, 22)
        gBtn:SetFont("ZoFontGameSmall")
        gBtn:SetText("")
        gBtn:SetHidden(true)
        self:StyleTactileButton(gBtn, {
            normalBg = { 0.08, 0.08, 0.12, 0.85 },
            hoverBg = { 0.12, 0.18, 0.22, 0.95 },
            normalEdge = { 0.30, 0.30, 0.35, 0.65 },
            hoverEdge = { 0, 0.85, 0.75, 1.0 },
            tooltipTitle = function(ctrl) return ctrl._guildFullName or "Guild" end,
            tooltipText = function(ctrl) return "Filter kiosk bids exclusively for " .. (ctrl._guildFullName or "this guild") end,
        })
        gBtn:SetHandler("OnClicked", function(ctrl)
            if ctrl._guildId then
                self.bidsGuildFilter = ctrl._guildId
                self:UpdateBidsFilterButtons()
                self:UpdateBidsUI()
            end
        end)
        self.bidsGuildSlotBtns[slot] = gBtn
        prevCtrl = gBtn
    end
    self:RefreshBidsGuildFilterBar()

    -- Round / Week Filters on the Right: [Active Round] [Prior Round] [All Rounds]
    local allRoundsBtn = wm:CreateControl("$(parent)_R_ALL", filterBar, CT_BUTTON)
    allRoundsBtn:SetAnchor(RIGHT, filterBar, RIGHT, 0, 0)
    allRoundsBtn:SetDimensions(82, 22)
    allRoundsBtn:SetFont("ZoFontGameSmall")
    allRoundsBtn:SetText("All History")
    self:StyleTactileButton(allRoundsBtn, {
        normalBg = { 0.08, 0.08, 0.12, 0.85 },
        hoverBg = { 0.14, 0.12, 0.06, 0.95 },
        normalEdge = { 0.30, 0.30, 0.35, 0.65 },
        hoverEdge = { 0.95, 0.70, 0.20, 1.0 },
    })
    allRoundsBtn:SetHandler("OnClicked", function()
        self.bidsRoundFilter = "ALL"
        self:UpdateBidsFilterButtons()
        self:UpdateBidsUI()
    end)
    self.bidsRoundBtns = self.bidsRoundBtns or {}
    self.bidsRoundBtns["ALL"] = allRoundsBtn

    local priorRoundBtn = wm:CreateControl("$(parent)_R_PRIOR", filterBar, CT_BUTTON)
    priorRoundBtn:SetAnchor(RIGHT, allRoundsBtn, LEFT, -6, 0)
    priorRoundBtn:SetDimensions(90, 22)
    priorRoundBtn:SetFont("ZoFontGameSmall")
    priorRoundBtn:SetText("Prior Round")
    self:StyleTactileButton(priorRoundBtn, {
        normalBg = { 0.08, 0.08, 0.12, 0.85 },
        hoverBg = { 0.14, 0.12, 0.06, 0.95 },
        normalEdge = { 0.30, 0.30, 0.35, 0.65 },
        hoverEdge = { 0.95, 0.70, 0.20, 1.0 },
        tooltipTitle = "Prior Week Bids",
        tooltipText = "View bids submitted for the previous Tuesday reset round.",
    })
    priorRoundBtn:SetHandler("OnClicked", function()
        self.bidsRoundFilter = "PRIOR"
        self:UpdateBidsFilterButtons()
        self:UpdateBidsUI()
    end)
    self.bidsRoundBtns["PRIOR"] = priorRoundBtn

    local activeRoundBtn = wm:CreateControl("$(parent)_R_CURRENT", filterBar, CT_BUTTON)
    activeRoundBtn:SetAnchor(RIGHT, priorRoundBtn, LEFT, -6, 0)
    activeRoundBtn:SetDimensions(102, 22)
    activeRoundBtn:SetFont("ZoFontGameBold")
    activeRoundBtn:SetText("Active Round")
    self:StyleTactileButton(activeRoundBtn, {
        normalBg = { 0.04, 0.14, 0.14, 0.90 },
        hoverBg = { 0.06, 0.20, 0.20, 0.98 },
        normalEdge = { 0, 0.75, 0.65, 0.85 },
        hoverEdge = { 0, 1.00, 0.90, 1.00 },
        tooltipTitle = "Current Week Bids",
        tooltipText = "View bids placed for the upcoming or newly resolved Tuesday reset round.",
    })
    activeRoundBtn:SetHandler("OnClicked", function()
        self.bidsRoundFilter = "CURRENT"
        self:UpdateBidsFilterButtons()
        self:UpdateBidsUI()
    end)
    self.bidsRoundBtns["CURRENT"] = activeRoundBtn

    -- 3B. Secondary Filter Bar for Ground Recon Vault (Status Filter Pills & Live Search Box)
    local reconFilterBar = wm:CreateControl("$(parent)_ReconFilterBar", card, CT_CONTROL)
    reconFilterBar:SetAnchor(TOPLEFT, card, TOPLEFT, 12, 34)
    reconFilterBar:SetAnchor(TOPRIGHT, card, TOPRIGHT, -12, 34)
    reconFilterBar:SetHeight(28)
    reconFilterBar:SetHidden(true)
    self.reconFilterBar = reconFilterBar

    self.reconStatusBtns = {}
    local dirTotal = self.KIOSK_DIRECTORY_COUNT or 288
    local reconFilters = {
        { id = "ALL", label = string.format("All (%d)", dirTotal), width = 76, tip = string.format("Show all %d canonical Tamriel guild traders.", dirTotal) },
        { id = "VERIFIED", label = "Verified", width = 72, tip = "Show only kiosks verified for the current Tuesday trade week." },
        { id = "UNVERIFIED", label = "Unverified", width = 82, tip = "Show only kiosks not yet verified this trade week (ideal for targeted scouting!)." },
        { id = "VACANT", label = "Vacant ⭐", width = 78, tip = "Show only verified Vacant / Open Spot kiosks available for immediate hire." },
        { id = "OUTLAW", label = "Refuges", width = 68, tip = "Show only Outlaws Refuge traders across Tamriel." },
    }
    local prevReconBtn = nil
    for _, rf in ipairs(reconFilters) do
        local rBtn = wm:CreateControl("$(parent)_RF_" .. rf.id, reconFilterBar, CT_BUTTON)
        if not prevReconBtn then
            rBtn:SetAnchor(LEFT, reconFilterBar, LEFT, 0, 0)
        else
            rBtn:SetAnchor(LEFT, prevReconBtn, RIGHT, 6, 0)
        end
        rBtn:SetDimensions(rf.width, 22)
        rBtn:SetFont("ZoFontGameSmall")
        rBtn:SetText(rf.label)
        self:StyleTactileButton(rBtn, {
            normalBg = { 0.08, 0.08, 0.12, 0.85 },
            hoverBg = { 0.08, 0.18, 0.20, 0.95 },
            normalEdge = { 0.30, 0.30, 0.35, 0.65 },
            hoverEdge = { 0, 0.90, 0.80, 1.0 },
            tooltipTitle = rf.label,
            tooltipText = rf.tip,
        })
        rBtn:SetHandler("OnClicked", function()
            self.reconStatusFilter = rf.id
            self:UpdateBidsFilterButtons()
            self:UpdateBidsUI()
        end)
        self.reconStatusBtns[rf.id] = rBtn
        prevReconBtn = rBtn
    end

    -- Clear Search Button [×] on far right of reconFilterBar
    local clearSearchBtn = wm:CreateControl("$(parent)_ClearSearch", reconFilterBar, CT_BUTTON)
    clearSearchBtn:SetAnchor(RIGHT, reconFilterBar, RIGHT, 0, 0)
    clearSearchBtn:SetDimensions(24, 22)
    clearSearchBtn:SetFont("ZoFontGameBold")
    clearSearchBtn:SetText("×")
    self:StyleTactileButton(clearSearchBtn, {
        normalBg = { 0.12, 0.06, 0.06, 0.85 },
        hoverBg = { 0.24, 0.08, 0.08, 0.95 },
        normalEdge = { 0.45, 0.22, 0.22, 0.70 },
        hoverEdge = { 1.0, 0.35, 0.35, 1.0 },
        tooltipTitle = "Clear Search",
        tooltipText = "Clear the trader/city/zone/guild search filter.",
    })

    local searchBg = wm:CreateControl("$(parent)_SearchBg", reconFilterBar, CT_BACKDROP)
    searchBg:SetAnchor(RIGHT, clearSearchBtn, LEFT, -4, 0)
    searchBg:SetDimensions(235, 22)
    searchBg:SetCenterColor(0.03, 0.04, 0.06, 0.92)
    searchBg:SetEdgeColor(0, 0.75, 0.65, 0.65)
    searchBg:SetEdgeTexture("", 8, 1, 0)

    local searchIconLbl = wm:CreateControl("$(parent)_SearchHint", searchBg, CT_LABEL)
    searchIconLbl:SetAnchor(LEFT, searchBg, LEFT, 6, 0)
    searchIconLbl:SetFont("ZoFontGameSmall")
    searchIconLbl:SetColor(0.45, 0.65, 0.65, 0.85)
    searchIconLbl:SetText("Filter:")

    local searchEdit = wm:CreateControl("$(parent)_SearchEdit", searchBg, CT_EDITBOX)
    searchEdit:SetAnchor(LEFT, searchIconLbl, RIGHT, 5, 0)
    searchEdit:SetAnchor(RIGHT, searchBg, RIGHT, -6, 0)
    searchEdit:SetHeight(20)
    searchEdit:SetFont("ZoFontGameSmall")
    searchEdit:SetMaxInputChars(48)
    searchEdit:SetMouseEnabled(true)
    searchEdit:SetHandler("OnTextChanged", function(eb)
        local txt = eb:GetText() or ""
        if self.reconSearchQuery ~= txt then
            self.reconSearchQuery = txt
            EVENT_MANAGER:UnregisterForUpdate("FissalRelay_ReconSearchDebounce")
            EVENT_MANAGER:RegisterForUpdate("FissalRelay_ReconSearchDebounce", 120, function()
                EVENT_MANAGER:UnregisterForUpdate("FissalRelay_ReconSearchDebounce")
                self:CollectReconData()
                if self.bidsSubView == "recon" and self.bidsRibbonLbl then
                    local verifiedWk = self.reconVerifiedThisWeekCount or 0
                    local vacantCnt = self.reconVacantCount or 0
                    local unverifiedCnt = self.reconUnverifiedCount or 0
                    local totalDir = self.reconTotalDirectoryCount or self.KIOSK_DIRECTORY_COUNT or 288
                    self.bidsRibbonLbl:SetText(string.format(
                        "• |c00FFCCGround Recon:|r Verified This Week: |c59E08A%d / %d|r  |  Vacant: |cFFD700%d|r  |  Unverified: |c888888%d|r  |  Showing: |cFFFFFF%d|r",
                        verifiedWk, totalDir, vacantCnt, unverifiedCnt, #(self.reconList or {})
                    ))
                end
                self:RenderBidsRows(false)
            end)
        end
    end)
    searchEdit:SetHandler("OnEscape", function(eb)
        eb:LoseFocus()
    end)
    searchEdit:SetHandler("OnEnter", function(eb)
        eb:LoseFocus()
    end)
    self.reconSearchEdit = searchEdit

    clearSearchBtn:SetHandler("OnClicked", function()
        EVENT_MANAGER:UnregisterForUpdate("FissalRelay_ReconSearchDebounce")
        self.reconSearchQuery = ""
        if self.reconSearchEdit then
            self.reconSearchEdit:SetText("")
            self.reconSearchEdit:LoseFocus()
        end
        self:UpdateBidsUI()
    end)

    -- 3C. Secondary Filter Bar for Flip Speedrun Checklist
    local speedrunFilterBar = wm:CreateControl("$(parent)_SpeedrunFilterBar", card, CT_CONTROL)
    speedrunFilterBar:SetAnchor(TOPLEFT, card, TOPLEFT, 12, 34)
    speedrunFilterBar:SetAnchor(TOPRIGHT, card, TOPRIGHT, -12, 34)
    speedrunFilterBar:SetHeight(28)
    speedrunFilterBar:SetHidden(true)
    self.speedrunFilterBar = speedrunFilterBar

    self.speedrunFilterBtns = {}
    local srFilters = {
        { id = "LIKELY",  label = "Likely Open", width = 88, tip = "Eliminate confirmed-owned stalls and rank remaining hubs by scan deduction + historical churn." },
        { id = "VACANT",  label = "Vacant *",    width = 76, tip = "Show only hubs with a confirmed Vacant / Open trader spot right now." },
        { id = "VACATED", label = "Vacated",     width = 72, tip = "Show only hubs where a prior-week guild moved elsewhere or probed empty." },
        { id = "ALL",     label = "All Hubs",    width = 72, tip = "Show all Tamriel trading hubs, including fully verified-owned cities." },
    }
    local prevSrBtn = nil
    for _, sf in ipairs(srFilters) do
        local sBtn = wm:CreateControl("$(parent)_SF_" .. sf.id, speedrunFilterBar, CT_BUTTON)
        if not prevSrBtn then
            sBtn:SetAnchor(LEFT, speedrunFilterBar, LEFT, 0, 0)
        else
            sBtn:SetAnchor(LEFT, prevSrBtn, RIGHT, 6, 0)
        end
        sBtn:SetDimensions(sf.width, 22)
        sBtn:SetFont("ZoFontGameSmall")
        sBtn:SetText(sf.label)
        self:StyleTactileButton(sBtn, {
            normalBg = { 0.08, 0.08, 0.12, 0.85 },
            hoverBg = { 0.06, 0.18, 0.14, 0.95 },
            normalEdge = { 0.30, 0.30, 0.35, 0.65 },
            hoverEdge = { 0.25, 0.90, 0.55, 1.0 },
            tooltipTitle = sf.label,
            tooltipText = sf.tip,
        })
        sBtn:SetHandler("OnClicked", function()
            self.speedrunFilter = sf.id
            self:UpdateBidsUI()
        end)
        self.speedrunFilterBtns[sf.id] = sBtn
        prevSrBtn = sBtn
    end

    local srHideRefugesBtn = wm:CreateControl("$(parent)_SrHideRefuges", speedrunFilterBar, CT_BUTTON)
    srHideRefugesBtn:SetAnchor(LEFT, prevSrBtn, RIGHT, 8, 0)
    srHideRefugesBtn:SetDimensions(88, 22)
    srHideRefugesBtn:SetFont("ZoFontGameSmall")
    srHideRefugesBtn:SetText("No Refuges")
    self:StyleTactileButton(srHideRefugesBtn, {
        normalBg = { 0.08, 0.08, 0.12, 0.85 },
        hoverBg = { 0.12, 0.16, 0.20, 0.95 },
        normalEdge = { 0.30, 0.30, 0.35, 0.65 },
        hoverEdge = { 0, 0.90, 0.80, 1.0 },
        tooltipTitle = "Hide Outlaws Refuges",
        tooltipText = "Hide Outlaws Refuge single-stall hubs unless a Vacant spot is confirmed there.",
    })
    srHideRefugesBtn:SetHandler("OnClicked", function()
        if not self.savedVars then return end
        if not self.savedVars.settings then self.savedVars.settings = {} end
        local cur = (self.savedVars.settings.speedrunHideRefuges ~= false)
        self.savedVars.settings.speedrunHideRefuges = not cur
        self:UpdateBidsUI()
    end)
    self.srHideRefugesBtn = srHideRefugesBtn

    local srHudBtn = wm:CreateControl("$(parent)_SrMiniHud", speedrunFilterBar, CT_BUTTON)
    srHudBtn:SetAnchor(RIGHT, speedrunFilterBar, RIGHT, 0, 0)
    srHudBtn:SetDimensions(82, 22)
    srHudBtn:SetFont("ZoFontGameBold")
    srHudBtn:SetText("Mini HUD")
    self:StyleTactileButton(srHudBtn, {
        normalBg = { 0.04, 0.14, 0.12, 0.92 },
        hoverBg = { 0.06, 0.22, 0.18, 0.98 },
        normalEdge = { 0.15, 0.80, 0.55, 0.85 },
        hoverEdge = { 0.30, 1.0, 0.70, 1.0 },
        normalTextColor = { 0.35, 1.0, 0.65, 1 },
        hoverTextColor = { 1, 1, 1, 1 },
        tooltipTitle = "Toggle Floating Speedrun HUD",
        tooltipText = "Show a compact draggable sprint overlay that stays open while porting and riding between stalls.",
    })
    srHudBtn:SetHandler("OnClicked", function()
        if self.ToggleSpeedrunHUD then
            self:ToggleSpeedrunHUD()
        end
    end)
    self.srMiniHudBtn = srHudBtn

    local srResetBtn = wm:CreateControl("$(parent)_SrReset", speedrunFilterBar, CT_BUTTON)
    srResetBtn:SetAnchor(RIGHT, srHudBtn, LEFT, -6, 0)
    srResetBtn:SetDimensions(92, 22)
    srResetBtn:SetFont("ZoFontGameSmall")
    srResetBtn:SetText("Reset Checks")
    self:StyleTactileButton(srResetBtn, {
        normalBg = { 0.14, 0.09, 0.04, 0.88 },
        hoverBg = { 0.24, 0.14, 0.06, 0.96 },
        normalEdge = { 0.70, 0.45, 0.15, 0.75 },
        hoverEdge = { 1.0, 0.75, 0.25, 1.0 },
        normalTextColor = { 1.0, 0.82, 0.45, 1 },
        hoverTextColor = { 1, 1, 1, 1 },
        tooltipTitle = "Reset Speedrun Checklist",
        tooltipText = "Clear all checked-off hubs for the current trade week.",
    })
    srResetBtn:SetHandler("OnClicked", function()
        if self.ResetSpeedrunChecks then
            self:ResetSpeedrunChecks()
        end
    end)

    local srClearBtn = wm:CreateControl("$(parent)_SrClearSearch", speedrunFilterBar, CT_BUTTON)
    srClearBtn:SetAnchor(RIGHT, srResetBtn, LEFT, -6, 0)
    srClearBtn:SetDimensions(22, 22)
    srClearBtn:SetFont("ZoFontGameBold")
    srClearBtn:SetText("×")
    self:StyleTactileButton(srClearBtn, {
        normalBg = { 0.12, 0.06, 0.06, 0.85 },
        hoverBg = { 0.24, 0.08, 0.08, 0.95 },
        normalEdge = { 0.45, 0.22, 0.22, 0.70 },
        hoverEdge = { 1.0, 0.35, 0.35, 1.0 },
        tooltipTitle = "Clear Filter",
        tooltipText = "Clear the speedrun city/zone/trader filter.",
    })

    local srSearchBg = wm:CreateControl("$(parent)_SrSearchBg", speedrunFilterBar, CT_BACKDROP)
    srSearchBg:SetAnchor(RIGHT, srClearBtn, LEFT, -4, 0)
    srSearchBg:SetDimensions(150, 22)
    srSearchBg:SetCenterColor(0.03, 0.04, 0.06, 0.92)
    srSearchBg:SetEdgeColor(0.25, 0.80, 0.50, 0.65)
    srSearchBg:SetEdgeTexture("", 8, 1, 0)

    local srSearchIcon = wm:CreateControl("$(parent)_SrSearchHint", srSearchBg, CT_LABEL)
    srSearchIcon:SetAnchor(LEFT, srSearchBg, LEFT, 6, 0)
    srSearchIcon:SetFont("ZoFontGameSmall")
    srSearchIcon:SetColor(0.45, 0.70, 0.55, 0.85)
    srSearchIcon:SetText("Find:")

    local srSearchEdit = wm:CreateControl("$(parent)_SrSearchEdit", srSearchBg, CT_EDITBOX)
    srSearchEdit:SetAnchor(LEFT, srSearchIcon, RIGHT, 4, 0)
    srSearchEdit:SetAnchor(RIGHT, srSearchBg, RIGHT, -6, 0)
    srSearchEdit:SetHeight(20)
    srSearchEdit:SetFont("ZoFontGameSmall")
    srSearchEdit:SetMaxInputChars(40)
    srSearchEdit:SetMouseEnabled(true)
    srSearchEdit:SetHandler("OnTextChanged", function(eb)
        local txt = eb:GetText() or ""
        if self.speedrunSearchQuery ~= txt then
            self.speedrunSearchQuery = txt
            EVENT_MANAGER:UnregisterForUpdate("FissalRelay_SrSearchDebounce")
            EVENT_MANAGER:RegisterForUpdate("FissalRelay_SrSearchDebounce", 120, function()
                EVENT_MANAGER:UnregisterForUpdate("FissalRelay_SrSearchDebounce")
                if self.bidsSubView == "speedrun" then
                    self:UpdateBidsUI()
                end
            end)
        end
    end)
    srSearchEdit:SetHandler("OnEscape", function(eb) eb:LoseFocus() end)
    srSearchEdit:SetHandler("OnEnter", function(eb) eb:LoseFocus() end)
    self.speedrunSearchEdit = srSearchEdit

    srClearBtn:SetHandler("OnClicked", function()
        EVENT_MANAGER:UnregisterForUpdate("FissalRelay_SrSearchDebounce")
        self.speedrunSearchQuery = ""
        if self.speedrunSearchEdit then
            self.speedrunSearchEdit:SetText("")
            self.speedrunSearchEdit:LoseFocus()
        end
        self:UpdateBidsUI()
    end)

    -- 4. Financial & Recon Telemetry Ribbon + 4px Brass Sweep Progress Bar
    local ribbon = wm:CreateControl("$(parent)_Ribbon", card, CT_BACKDROP)
    ribbon:SetAnchor(TOPLEFT, card, TOPLEFT, 10, 64)
    ribbon:SetAnchor(TOPRIGHT, card, TOPRIGHT, -10, 64)
    ribbon:SetHeight(25)
    ribbon:SetCenterColor(0.08, 0.07, 0.05, 0.80)
    ribbon:SetEdgeColor(0.40, 0.30, 0.15, 0.50)
    ribbon:SetEdgeTexture("", 8, 1, 0)
    self.bidsRibbon = ribbon

    local ribLbl = wm:CreateControl("$(parent)_RibLbl", ribbon, CT_LABEL)
    ribLbl:SetAnchor(TOPLEFT, ribbon, TOPLEFT, 8, 2)
    ribLbl:SetAnchor(TOPRIGHT, ribbon, TOPRIGHT, -8, 2)
    ribLbl:SetFont("ZoFontGameSmall")
    ribLbl:SetText("• Bids: --  |  Committed: --  |  Won: --  |  Refunded: --")
    self.bidsRibbonLbl = ribLbl

    local reconProgTrack = wm:CreateControl("$(parent)_ReconProgTrack", ribbon, CT_BACKDROP)
    reconProgTrack:SetAnchor(BOTTOMLEFT, ribbon, BOTTOMLEFT, 4, -2)
    reconProgTrack:SetAnchor(BOTTOMRIGHT, ribbon, BOTTOMRIGHT, -4, -2)
    reconProgTrack:SetHeight(4)
    reconProgTrack:SetCenterColor(0.03, 0.03, 0.04, 0.90)
    reconProgTrack:SetEdgeColor(0.45, 0.32, 0.12, 0.55)
    reconProgTrack:SetEdgeTexture("", 1, 1, 0)
    reconProgTrack:SetHidden(true)
    self.reconProgressTrack = reconProgTrack

    local reconProgFill = wm:CreateControl("$(parent)_ReconProgFill", reconProgTrack, CT_TEXTURE)
    reconProgFill:SetAnchor(TOPLEFT, reconProgTrack, TOPLEFT, 1, 1)
    reconProgFill:SetDimensions(0, 2)
    reconProgFill:SetColor(0.92, 0.68, 0.22, 0.95)
    self.reconProgressFill = reconProgFill

    -- 5. Sortable Column Header Row (Aligned with ZO_ScrollList Contents Area)
    local headerY = 92
    local colHeader = wm:CreateControl("$(parent)_Header", card, CT_BACKDROP)
    colHeader:SetAnchor(TOPLEFT, card, TOPLEFT, 10, headerY)
    colHeader:SetAnchor(TOPRIGHT, card, TOPRIGHT, -26, headerY)
    colHeader:SetHeight(24)
    colHeader:SetCenterColor(0.10, 0.10, 0.14, 0.95)
    colHeader:SetEdgeColor(0.25, 0.20, 0.15, 0.65)
    colHeader:SetEdgeTexture("", 8, 1, 0)

    local function MakeSortHeader(name, anchorCtrl, anchorPoint, toPoint, x, width, text, sortKey)
        local btn = wm:CreateControl("$(parent)_" .. name, colHeader, CT_BUTTON)
        btn:SetAnchor(anchorPoint, anchorCtrl, toPoint, x, 0)
        btn:SetDimensions(width, 22)
        btn:SetFont("ZoFontGameBold")
        btn:SetNormalFontColor(0.8, 0.75, 0.65, 1)
        btn:SetMouseOverFontColor(1.0, 0.90, 0.45, 1)
        btn:SetText(text)
        btn:SetHandler("OnClicked", function()
            if self.bidsSubView == "recon" then
                if self.reconSortCol == sortKey then
                    self.reconSortAsc = not self.reconSortAsc
                else
                    self.reconSortCol = sortKey
                    self.reconSortAsc = true
                end
                self:UpdateHeaderArrows()
                self:CollectReconData()
                self:RenderBidsRows(false)
            elseif self.bidsSubView == "speedrun" then
                self:CollectSpeedrunData()
                self:RenderBidsRows(false)
            else
                if self.bidsSortCol == sortKey then
                    self.bidsSortAsc = not self.bidsSortAsc
                else
                    self.bidsSortCol = sortKey
                    self.bidsSortAsc = false
                end
                self:UpdateHeaderArrows()
                self:CollectBidsData()
                self:RenderBidsRows(false)
            end
        end)
        return btn
    end

    self.bidsH1 = MakeSortHeader("H1", colHeader, LEFT, LEFT, 8, 140, "GUILD ▲", "guild")
    self.bidsH2 = MakeSortHeader("H2", self.bidsH1, LEFT, RIGHT, 8, 236, "KIOSK TRADER & LOCATION", "kiosk")
    self.bidsH3 = MakeSortHeader("H3", self.bidsH2, LEFT, RIGHT, 8, 120, "BIDDER", "bidder")
    self.bidsH4 = MakeSortHeader("H4", self.bidsH3, LEFT, RIGHT, 8, 150, "AMOUNT", "amount")
    self.bidsH5 = MakeSortHeader("H5", self.bidsH4, LEFT, RIGHT, 8, 120, "STATUS", "status")
    self.bidsH6 = MakeSortHeader("H6", self.bidsH5, LEFT, RIGHT, 8, 78, "DATE / AGE", "timestamp")

    -- 6. Pooled Virtual ZO_ScrollList with Burnished-Brass Scrollbar
    local scrollList = self:CreateBrassScrollList(
        "FissalRelay_BidsScrollList",
        card,
        28,
        function(row)
            row:SetMouseEnabled(true)

            local col1 = wm:CreateControl("$(parent)_Col1", row, CT_LABEL)
            col1:SetAnchor(LEFT, row, LEFT, 8, 0)
            col1:SetDimensions(140, 20)
            col1:SetFont("ZoFontGameMedium")
            col1:SetVerticalAlignment(TEXT_ALIGN_CENTER)
            col1:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
            row.col1 = col1

            local col2 = wm:CreateControl("$(parent)_Col2", row, CT_LABEL)
            col2:SetAnchor(LEFT, col1, RIGHT, 8, 0)
            col2:SetDimensions(236, 20)
            col2:SetFont("ZoFontGameSmall")
            col2:SetVerticalAlignment(TEXT_ALIGN_CENTER)
            col2:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
            row.col2 = col2

            local col3 = wm:CreateControl("$(parent)_Col3", row, CT_LABEL)
            col3:SetAnchor(LEFT, col2, RIGHT, 8, 0)
            col3:SetDimensions(120, 20)
            col3:SetFont("ZoFontGameSmall")
            col3:SetVerticalAlignment(TEXT_ALIGN_CENTER)
            col3:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
            row.col3 = col3

            local col4 = wm:CreateControl("$(parent)_Col4", row, CT_LABEL)
            col4:SetAnchor(LEFT, col3, RIGHT, 8, 0)
            col4:SetDimensions(150, 20)
            col4:SetFont("ZoFontGameBold")
            col4:SetVerticalAlignment(TEXT_ALIGN_CENTER)
            col4:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
            row.col4 = col4

            local col5 = wm:CreateControl("$(parent)_Col5", row, CT_LABEL)
            col5:SetAnchor(LEFT, col4, RIGHT, 8, 0)
            col5:SetDimensions(120, 20)
            col5:SetFont("ZoFontGameSmall")
            col5:SetVerticalAlignment(TEXT_ALIGN_CENTER)
            col5:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
            row.col5 = col5

            local col6 = wm:CreateControl("$(parent)_Col6", row, CT_LABEL)
            col6:SetAnchor(LEFT, col5, RIGHT, 8, 0)
            col6:SetAnchor(RIGHT, row, RIGHT, -8, 0)
            col6:SetFont("ZoFontGameSmall")
            col6:SetVerticalAlignment(TEXT_ALIGN_CENTER)
            col6:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
            row.col6 = col6

            local srPortBtn = wm:CreateControl("$(parent)_SrPortBtn", row, CT_BUTTON)
            srPortBtn:SetAnchor(LEFT, col4, RIGHT, 8, 0)
            srPortBtn:SetDimensions(116, 22)
            srPortBtn:SetFont("ZoFontGameSmall")
            srPortBtn:SetText("Port Now")
            self:StyleTactileButton(srPortBtn, {
                normalBg = { 0.04, 0.16, 0.12, 0.92 },
                hoverBg = { 0.08, 0.24, 0.18, 1.0 },
                normalEdge = { 0.15, 0.85, 0.55, 0.85 },
                hoverEdge = { 0.30, 1.0, 0.70, 1.0 },
                normalTextColor = { 0.40, 1.0, 0.70, 1 },
                hoverTextColor = { 1, 1, 1, 1 },
            })
            srPortBtn:SetHidden(true)
            srPortBtn:SetHandler("OnClicked", function()
                if row.speedrunData and self.ExecuteHubTeleport then
                    self:ExecuteHubTeleport(row.speedrunData)
                end
            end)
            row.srPortBtn = srPortBtn

            local srCheckBtn = wm:CreateControl("$(parent)_SrCheckBtn", row, CT_BUTTON)
            srCheckBtn:SetAnchor(LEFT, srPortBtn, RIGHT, 6, 0)
            srCheckBtn:SetDimensions(72, 22)
            srCheckBtn:SetFont("ZoFontGameSmall")
            srCheckBtn:SetText("Check")
            self:StyleTactileButton(srCheckBtn, {
                normalBg = { 0.08, 0.08, 0.12, 0.90 },
                hoverBg = { 0.16, 0.16, 0.22, 0.98 },
                normalEdge = { 0.45, 0.45, 0.55, 0.70 },
                hoverEdge = { 0.90, 0.70, 0.20, 1.0 },
                normalTextColor = { 0.85, 0.85, 0.85, 1 },
                hoverTextColor = { 1, 1, 1, 1 },
            })
            srCheckBtn:SetHidden(true)
            srCheckBtn:SetHandler("OnClicked", function()
                if row.speedrunData and self.ToggleHubChecked then
                    self:ToggleHubChecked(row.speedrunData.hubKey)
                end
            end)
            row.srCheckBtn = srCheckBtn

            local function ShowRowContextMenu(control)
                if not ClearMenu or not AddMenuItem or not ShowMenu then return end
                if control.speedrunData then
                    local h = control.speedrunData
                    ClearMenu()
                    local methods = h.altMethods or {}
                    for mIdx = 1, #methods do
                        local m = methods[mIdx]
                        local costTxt = (m.cost and m.cost > 0) and (" (" .. ZO_LocalizeDecimalNumber(m.cost) .. "g)") or " (Free)"
                        AddMenuItem("Port: " .. (m.label or m.shortLabel or m.name or "Route") .. costTxt, function()
                            if self.ExecuteHubTeleport then
                                self:ExecuteHubTeleport(h, m)
                            end
                        end)
                    end
                    if #methods == 0 then
                        AddMenuItem("|c888888No unlocked teleport available|r", function() end)
                    end
                    AddMenuItem(h.checked and "Uncheck Hub (Re-open Stop)" or "Mark Hub Checked / Done", function()
                        if self.ToggleHubChecked then
                            self:ToggleHubChecked(h.hubKey)
                        end
                    end)
                    ShowMenu(control)
                elseif control.reconData and self.ResolveBestHubTeleport then
                    local rData = control.reconData
                    local hKey = string.lower(rData.zone or "") .. "|" .. string.lower(rData.city or "")
                    local tmpHub = { hubKey = hKey, zone = rData.zone or "", city = rData.city or "" }
                    local _, methods = self:ResolveBestHubTeleport(tmpHub)
                    ClearMenu()
                    for mIdx = 1, #(methods or {}) do
                        local m = methods[mIdx]
                        local costTxt = (m.cost and m.cost > 0) and (" (" .. ZO_LocalizeDecimalNumber(m.cost) .. "g)") or " (Free)"
                        AddMenuItem("Port to " .. (rData.city or "Hub") .. ": " .. (m.label or m.shortLabel or "Route") .. costTxt, function()
                            if self.ExecuteHubTeleport then
                                self:ExecuteHubTeleport(tmpHub, m)
                            end
                        end)
                    end
                    if not methods or #methods == 0 then
                        AddMenuItem(string.format("|c888888No unlocked port to %s (%s)|r", rData.city or "?", rData.zone or "?"), function() end)
                    end
                    AddMenuItem("Open in Flip Speedrun", function()
                        self.bidsSubView = "speedrun"
                        self.speedrunSearchQuery = rData.city or rData.trader or ""
                        if self.speedrunSearchEdit then
                            self.speedrunSearchEdit:SetText(self.speedrunSearchQuery)
                        end
                        self:UpdateBidsUI()
                    end)
                    ShowMenu(control)
                end
            end

            srPortBtn:SetHandler("OnMouseUp", function(_, button, upInside)
                if button == 2 and upInside then
                    ShowRowContextMenu(row)
                end
            end)

            row:SetHandler("OnMouseEnter", function(control)
                if control.rowBg then
                    control.rowBg:SetCenterColor(0.10, 0.10, 0.16, 0.92)
                    control.rowBg:SetEdgeColor(0.90, 0.70, 0.20, 0.85)
                end
                if control.bidData then
                    local b = control.bidData
                    InitializeTooltip(InformationTooltip, control, RIGHT, 5, 0)
                    InformationTooltip:AddLine(string.format("|c00FFCC%s|r", b.kioskName), "ZoFontGameBold")
                    InformationTooltip:AddLine(string.format("• Guild: |cFFFFFF%s|r", b.guildName), "ZoFontGameSmall")
                    InformationTooltip:AddLine(string.format("• Bid Amount: |cFFD700%s gold|r", ZO_LocalizeDecimalNumber(b.amount)), "ZoFontGameSmall")
                    InformationTooltip:AddLine(string.format("• Bidder: |cFFFFFF%s|r", b.bidder), "ZoFontGameSmall")
                    InformationTooltip:AddLine(string.format("• Status: |c%s%s|r", b.statusColor or "FFFFFF", b.statusText or "Pending"), "ZoFontGameSmall")
                    if b.refundTime and b.refundTime > 0 then
                        local refAgo = ZO_FormatDurationAgo(math.max(0, GetTimeStamp() - b.refundTime))
                        InformationTooltip:AddLine(string.format("• Refunded: |c888888%s ago|r", refAgo), "ZoFontGameSmall")
                    end
                    InformationTooltip:AddLine(string.format("• Timestamp: |c888888%s|r", FormatTimestampESO(b.timestamp)), "ZoFontGameSmall")
                elseif control.reconData then
                    local rData = control.reconData
                    InitializeTooltip(InformationTooltip, control, RIGHT, 5, 0)
                    InformationTooltip:AddLine(string.format("|c00FFCC%s|r", rData.trader or "Trader"), "ZoFontGameBold")
                    InformationTooltip:AddLine(string.format("• Location: |cFFFFFF%s, %s|r", rData.city or "?", rData.zone or "?"), "ZoFontGameSmall")
                    InformationTooltip:AddLine(string.format("• Controlling Guild: |cFFD700%s|r", rData.guildName or "Unverified"), "ZoFontGameSmall")
                    InformationTooltip:AddLine(string.format("• Source: |c59E08A%s|r", rData.source or "Directory"), "ZoFontGameSmall")
                    if rData.notes and rData.notes ~= "" then
                        InformationTooltip:AddLine(string.format("• Notes: |cCCCCCC%s|r", rData.notes), "ZoFontGameSmall")
                    end
                    if rData.timestamp and rData.timestamp > 0 then
                        InformationTooltip:AddLine(string.format("• Scouted: |c888888%s|r", FormatTimestampESO(rData.timestamp)), "ZoFontGameSmall")
                    else
                        InformationTooltip:AddLine("• Scouted: |c888888Unverified this week|r", "ZoFontGameSmall")
                    end
                    InformationTooltip:AddLine("• Right-click row to teleport to this hub", "ZoFontGameSmall")
                elseif control.speedrunData then
                    local h = control.speedrunData
                    InitializeTooltip(InformationTooltip, control, RIGHT, 5, 0)
                    InformationTooltip:AddLine(string.format("|c00FFCC#%d %s|r |cAAAAAA(%s)|r", h.rank or 1, h.city or "?", h.zone or "?"), "ZoFontGameBold")
                    InformationTooltip:AddLine(string.format("• Candidate Stalls: |cFFFFFF%d / %d|r  (Vacant: |c59E08A%d|r, Vacated: |cFF9900%d|r, Owned: |c888888%d|r)",
                        #(h.candidates or {}), h.totalStalls or 0, h.vacantStalls or 0, h.vacatedStalls or 0, h.ownedStalls or 0), "ZoFontGameSmall")
                    for cIdx = 1, math.min(6, #(h.candidates or {})) do
                        local c = h.candidates[cIdx]
                        InformationTooltip:AddLine(string.format("  - |cFFD700%s|r (%s): |cCCCCCC%s|r",
                            c.trader or "?", c.reasonTag or "", c.reasonDetail or ""), "ZoFontGameSmall")
                    end
                    if h.teleport then
                        local costStr = (h.teleport.cost and h.teleport.cost > 0) and (ZO_LocalizeDecimalNumber(h.teleport.cost) .. "g") or "Free (0g)"
                        InformationTooltip:AddLine(string.format("• Best Port: %s |cAAAAAA[%s]|r", h.teleport.label or "None", costStr), "ZoFontGameSmall")
                        if h.teleport.hint and h.teleport.hint ~= "" then
                            InformationTooltip:AddLine(string.format("  |c59E08A%s|r", h.teleport.hint), "ZoFontGameSmall")
                        end
                    end
                    if h.altMethods and #h.altMethods > 1 then
                        InformationTooltip:AddLine(string.format("• %d Teleport Options (Right-click row to choose)", #h.altMethods), "ZoFontGameSmall")
                    else
                        InformationTooltip:AddLine("• Right-click row for travel & check options", "ZoFontGameSmall")
                    end
                    if h.tipNote and h.tipNote ~= "" then
                        InformationTooltip:AddLine(string.format("• |cE6C387%s|r", h.tipNote), "ZoFontGameSmall")
                    end
                end
            end)

            row:SetHandler("OnMouseExit", function(control)
                if control.rowBg then
                    if control._isVacantHighlight then
                        control.rowBg:SetCenterColor(0.06, 0.16, 0.08, 0.78)
                    elseif control._isVacatedHighlight then
                        control.rowBg:SetCenterColor(0.16, 0.10, 0.03, 0.78)
                    elseif control._isCheckedDim then
                        control.rowBg:SetCenterColor(0.03, 0.03, 0.045, 0.55)
                    elseif (control.rowIndex or 1) % 2 == 0 then
                        control.rowBg:SetCenterColor(0.065, 0.062, 0.085, 0.78)
                    else
                        control.rowBg:SetCenterColor(0.045, 0.045, 0.065, 0.70)
                    end
                    control.rowBg:SetEdgeColor(0.22, 0.18, 0.12, 0.42)
                end
                ClearTooltip(InformationTooltip)
            end)

            row:SetHandler("OnMouseUp", function(control, button, upInside)
                if button == 2 and upInside then
                    ShowRowContextMenu(control)
                end
            end)
        end,
        function(row, item, idx)
            if not item then return end
            self:BindBidsReconRow(row, item, idx)
        end
    )
    scrollList:SetAnchor(TOPLEFT, card, TOPLEFT, 10, headerY + 26)
    scrollList:SetAnchor(BOTTOMRIGHT, card, BOTTOMRIGHT, -10, -34)
    self.bidsScrollList = scrollList

    -- 7. Footer Status Bar
    local footerY = -8
    local statLbl = wm:CreateControl("$(parent)_StatLbl", card, CT_LABEL)
    statLbl:SetAnchor(BOTTOMLEFT, card, BOTTOMLEFT, 12, footerY)
    statLbl:SetFont("ZoFontGameSmall")
    statLbl:SetText("Bids Ledger: Initializing...")
    self.bidsStatLbl = statLbl

    local pageLbl = wm:CreateControl("$(parent)_PageLbl", card, CT_LABEL)
    pageLbl:SetAnchor(BOTTOMRIGHT, card, BOTTOMRIGHT, -14, footerY)
    pageLbl:SetFont("ZoFontGameSmall")
    pageLbl:SetText("0 records")
    self.bidsPageLbl = pageLbl
end

--[[ =========================================================================
     FILTER & HEADER BUTTON HIGHLIGHTS
========================================================================= ]]--

function FR:RefreshBidsGuildFilterBar()
    if not self.bidsGuildSlotBtns then return end
    local numGuilds = math.min((GetNumGuilds and GetNumGuilds()) or 0, 5)
    local sigParts = { tostring(numGuilds) }
    local guildInfos = {}
    for g = 1, numGuilds do
        local gId = GetGuildId(g)
        local gName = GetGuildName(gId) or ("Guild " .. tostring(g))
        sigParts[#sigParts + 1] = tostring(gId) .. ":" .. gName
        guildInfos[g] = { id = gId, name = gName }
    end
    local sig = table.concat(sigParts, "|")
    if self._bidsGuildBarSig == sig then return end
    self._bidsGuildBarSig = sig

    self.bidsGuildBtns = {}
    if self.bidsAllGuildBtn then
        self.bidsGuildBtns["ALL"] = self.bidsAllGuildBtn
    end

    for slot = 1, 5 do
        local gBtn = self.bidsGuildSlotBtns[slot]
        if gBtn then
            local info = guildInfos[slot]
            if info then
                local lowerName = string.lower(info.name)
                local shortName = info.name
                if string.find(lowerName, "post", 1, true) then shortName = "Post"
                elseif string.find(lowerName, "caravan", 1, true) then shortName = "Caravan"
                elseif string.find(lowerName, "dealer", 1, true) then shortName = "Dealers"
                else shortName = string.sub(info.name, 1, 9) end

                gBtn._guildId = info.id
                gBtn._guildFullName = info.name
                gBtn:SetText(shortName)
                gBtn:SetHidden(false)
                self.bidsGuildBtns[info.id] = gBtn
            else
                gBtn._guildId = nil
                gBtn._guildFullName = nil
                gBtn:SetHidden(true)
            end
        end
    end

    if self.bidsGuildFilter ~= "ALL" and not self.bidsGuildBtns[self.bidsGuildFilter] then
        self.bidsGuildFilter = "ALL"
    end
end

function FR:UpdateBidsFilterButtons()
    -- Guild Buttons
    for id, btn in pairs(self.bidsGuildBtns or {}) do
        if btn.bg then
            if id == self.bidsGuildFilter then
                btn.isCustomActive = true
                btn.bg:SetCenterColor(0.18, 0.12, 0.04, 0.95)
                btn.bg:SetEdgeColor(0.95, 0.70, 0.15, 1.0)
                btn:SetNormalFontColor(1, 0.85, 0.2, 1)
            else
                btn.isCustomActive = false
                btn.bg:SetCenterColor(0.08, 0.08, 0.12, 0.85)
                btn.bg:SetEdgeColor(0.30, 0.30, 0.35, 0.65)
                btn:SetNormalFontColor(0.7, 0.7, 0.7, 1)
            end
        end
    end

    -- Round Buttons
    for id, btn in pairs(self.bidsRoundBtns or {}) do
        if btn.bg then
            if id == self.bidsRoundFilter then
                btn.isCustomActive = true
                btn.bg:SetCenterColor(0.04, 0.18, 0.16, 0.95)
                btn.bg:SetEdgeColor(0, 0.90, 0.80, 1.0)
                btn:SetNormalFontColor(0, 1, 0.85, 1)
            else
                btn.isCustomActive = false
                btn.bg:SetCenterColor(0.08, 0.08, 0.12, 0.85)
                btn.bg:SetEdgeColor(0.30, 0.30, 0.35, 0.65)
                btn:SetNormalFontColor(0.7, 0.7, 0.7, 1)
            end
        end
    end

    -- Recon Status Buttons
    for id, btn in pairs(self.reconStatusBtns or {}) do
        if btn.bg then
            if id == (self.reconStatusFilter or "ALL") then
                btn.isCustomActive = true
                btn.bg:SetCenterColor(0.04, 0.18, 0.16, 0.95)
                btn.bg:SetEdgeColor(0, 0.90, 0.80, 1.0)
                btn:SetNormalFontColor(0, 1, 0.85, 1)
            else
                btn.isCustomActive = false
                btn.bg:SetCenterColor(0.08, 0.08, 0.12, 0.85)
                btn.bg:SetEdgeColor(0.30, 0.30, 0.35, 0.65)
                btn:SetNormalFontColor(0.7, 0.7, 0.7, 1)
            end
        end
    end

    -- Speedrun Filter Buttons
    for id, btn in pairs(self.speedrunFilterBtns or {}) do
        if btn.bg then
            if id == (self.speedrunFilter or "LIKELY") then
                btn.isCustomActive = true
                btn.bg:SetCenterColor(0.18, 0.12, 0.04, 0.95)
                btn.bg:SetEdgeColor(0.95, 0.70, 0.15, 1.0)
                btn:SetNormalFontColor(1, 0.85, 0.2, 1)
            else
                btn.isCustomActive = false
                btn.bg:SetCenterColor(0.08, 0.08, 0.12, 0.85)
                btn.bg:SetEdgeColor(0.30, 0.30, 0.35, 0.65)
                btn:SetNormalFontColor(0.7, 0.7, 0.7, 1)
            end
        end
    end

    if self.srHideRefugesBtn and self.srHideRefugesBtn.bg then
        local hideRefuges = (not self.savedVars or not self.savedVars.settings or self.savedVars.settings.speedrunHideRefuges ~= false)
        if hideRefuges then
            self.srHideRefugesBtn.isCustomActive = true
            self.srHideRefugesBtn.bg:SetCenterColor(0.18, 0.12, 0.04, 0.95)
            self.srHideRefugesBtn.bg:SetEdgeColor(0.95, 0.70, 0.15, 1.0)
            self.srHideRefugesBtn:SetNormalFontColor(1, 0.85, 0.2, 1)
        else
            self.srHideRefugesBtn.isCustomActive = false
            self.srHideRefugesBtn.bg:SetCenterColor(0.08, 0.08, 0.12, 0.85)
            self.srHideRefugesBtn.bg:SetEdgeColor(0.30, 0.30, 0.35, 0.65)
            self.srHideRefugesBtn:SetNormalFontColor(0.7, 0.7, 0.7, 1)
        end
    end
end

function FR:UpdateHeaderArrows()
    if self.bidsSubView == "recon" then
        local arrow = self.reconSortAsc and " ▲" or " ▼"
        local col = self.reconSortCol
        if self.bidsH1 then self.bidsH1:SetText("TRADER NPC" .. (col == "guild" and arrow or "")) end
        if self.bidsH2 then self.bidsH2:SetText("CITY / ZONE" .. (col == "kiosk" and arrow or "")) end
        if self.bidsH3 then self.bidsH3:SetText("STATUS" .. (col == "bidder" and arrow or "")) end
        if self.bidsH4 then self.bidsH4:SetText("CONTROLLING GUILD" .. (col == "amount" and arrow or "")) end
        if self.bidsH5 then self.bidsH5:SetText("SOURCE" .. (col == "status" and arrow or "")) end
        if self.bidsH6 then self.bidsH6:SetText("SCOUTED" .. (col == "timestamp" and arrow or "")) end
    elseif self.bidsSubView == "speedrun" then
        if self.bidsH1 then self.bidsH1:SetText("#  HUB CITY") end
        if self.bidsH2 then self.bidsH2:SetText("ZONE & CANDIDATES") end
        if self.bidsH3 then self.bidsH3:SetText("OPENNESS SIGNAL") end
        if self.bidsH4 then self.bidsH4:SetText("BEST TELEPORT") end
        if self.bidsH5 then self.bidsH5:SetText("TELEPORT") end
        if self.bidsH6 then self.bidsH6:SetText("CHECK") end
    else
        local arrow = self.bidsSortAsc and " ▲" or " ▼"
        local col = self.bidsSortCol
        if self.bidsH1 then self.bidsH1:SetText("GUILD" .. (col == "guild" and arrow or "")) end
        if self.bidsH2 then self.bidsH2:SetText("KIOSK TRADER & LOCATION" .. (col == "kiosk" and arrow or "")) end
        if self.bidsH3 then self.bidsH3:SetText("BIDDER" .. (col == "bidder" and arrow or "")) end
        if self.bidsH4 then self.bidsH4:SetText("AMOUNT" .. (col == "amount" and arrow or "")) end
        if self.bidsH5 then self.bidsH5:SetText("STATUS" .. (col == "status" and arrow or "")) end
        if self.bidsH6 then self.bidsH6:SetText("DATE" .. (col == "timestamp" and arrow or "")) end
    end
end

--[[ =========================================================================
     RENDERING & LOGIC
========================================================================= ]]--

function FR:UpdateBidsUI()
    self:RefreshBidsGuildFilterBar()
    local isBids = (self.bidsSubView == "bids")
    local isSpeedrun = (self.bidsSubView == "speedrun")
    local isRecon = (not isBids and not isSpeedrun)

    if isBids then
        self:CollectBidsData()
    elseif isSpeedrun and self.CollectSpeedrunData then
        self:CollectSpeedrunData()
    else
        self:CollectReconData()
    end
    if self.reconStatusBtns and self.reconStatusBtns["ALL"] then
        local dirTotal = self.reconTotalDirectoryCount or self.KIOSK_DIRECTORY_COUNT or 288
        self.reconStatusBtns["ALL"]:SetText(string.format("All (%d)", dirTotal))
    end
    self:UpdateBidsFilterButtons()
    self:UpdateHeaderArrows()

    -- Toggle Sub-view Tab Buttons
    if self.bidsTabBtn and self.bidsTabBtn.bg then
        if isBids then
            self.bidsTabBtn.isCustomActive = true
            self.bidsTabBtn.bg:SetCenterColor(0.18, 0.12, 0.04, 0.95)
            self.bidsTabBtn.bg:SetEdgeColor(0.95, 0.70, 0.15, 1.0)
            self.bidsTabBtn:SetNormalFontColor(1, 0.85, 0.2, 1)
        else
            self.bidsTabBtn.isCustomActive = false
            self.bidsTabBtn.bg:SetCenterColor(0.06, 0.06, 0.09, 0.85)
            self.bidsTabBtn.bg:SetEdgeColor(0.35, 0.28, 0.18, 0.60)
            self.bidsTabBtn:SetNormalFontColor(0.65, 0.65, 0.65, 1)
        end
    end
    if self.reconTabBtn and self.reconTabBtn.bg then
        if isRecon then
            self.reconTabBtn.isCustomActive = true
            self.reconTabBtn.bg:SetCenterColor(0.04, 0.15, 0.16, 0.95)
            self.reconTabBtn.bg:SetEdgeColor(0, 0.90, 0.80, 1.0)
            self.reconTabBtn:SetNormalFontColor(0, 1, 0.8, 1)
        else
            self.reconTabBtn.isCustomActive = false
            self.reconTabBtn.bg:SetCenterColor(0.06, 0.06, 0.09, 0.85)
            self.reconTabBtn.bg:SetEdgeColor(0.25, 0.25, 0.30, 0.60)
            self.reconTabBtn:SetNormalFontColor(0.6, 0.6, 0.6, 1)
        end
    end
    if self.speedrunTabBtn and self.speedrunTabBtn.bg then
        if isSpeedrun then
            self.speedrunTabBtn.isCustomActive = true
            self.speedrunTabBtn.bg:SetCenterColor(0.05, 0.17, 0.10, 0.95)
            self.speedrunTabBtn.bg:SetEdgeColor(0.30, 0.95, 0.55, 1.0)
            self.speedrunTabBtn:SetNormalFontColor(0.45, 1.0, 0.65, 1)
        else
            self.speedrunTabBtn.isCustomActive = false
            self.speedrunTabBtn.bg:SetCenterColor(0.06, 0.06, 0.09, 0.85)
            self.speedrunTabBtn.bg:SetEdgeColor(0.25, 0.30, 0.26, 0.60)
            self.speedrunTabBtn:SetNormalFontColor(0.6, 0.72, 0.65, 1)
        end
    end

    -- Toggle filter bar and keep ribbon visible across views
    if self.bidsFilterBar then self.bidsFilterBar:SetHidden(not isBids) end
    if self.reconFilterBar then self.reconFilterBar:SetHidden(not isRecon) end
    if self.speedrunFilterBar then self.speedrunFilterBar:SetHidden(not isSpeedrun) end
    if self.bidsRibbon then self.bidsRibbon:SetHidden(false) end
    if self.reconProgressTrack then self.reconProgressTrack:SetHidden(isBids) end

    -- Financial, Recon & Speedrun Telemetry calculation
    if self.bidsRibbonLbl then
        if isBids then
            local totalBids = #self.bidsList
            local totalCommitted = 0
            local totalRefunded = 0
            local wonTraders = {}
            local wonSeen = {}

            for _, b in ipairs(self.bidsList) do
                totalCommitted = totalCommitted + b.amount
                if string.find(b.statusText, "Won") then
                    local kName = b.kioskName or "Kiosk"
                    local wKey = tostring(b.guildId or "") .. "|" .. kName
                    if not wonSeen[wKey] then
                        wonSeen[wKey] = true
                        table.insert(wonTraders, kName)
                    end
                elseif string.find(b.statusText, "Refund") then
                    totalRefunded = totalRefunded + b.amount
                end
            end

            local wonSummary = "None"
            if #wonTraders == 1 then
                wonSummary = wonTraders[1]
            elseif #wonTraders == 2 then
                wonSummary = string.format("2 (%s, %s)", wonTraders[1], wonTraders[2])
            elseif #wonTraders > 2 then
                wonSummary = string.format("%d (%s, +%d)", #wonTraders, wonTraders[1], #wonTraders - 1)
            end

            local roundLabel = (self.bidsRoundFilter == "CURRENT" and "Active Round")
                or (self.bidsRoundFilter == "PRIOR" and "Prior Round")
                or "All History"

            self.bidsRibbonLbl:SetText(string.format(
                "• |cE6C387%s:|r |cFFFFFF%d|r bids  |  Committed: |cFFD700%sg|r  |  Won: |c59E08A%s|r  |  Refunded: |c888888%sg|r",
                roundLabel, totalBids, ZO_LocalizeDecimalNumber(totalCommitted), wonSummary, ZO_LocalizeDecimalNumber(totalRefunded)
            ))
        elseif isSpeedrun then
            local missingGuilds = (self.GetMissingKioskGuilds and self:GetMissingKioskGuilds()) or {}
            local missStr = "|c59E08AAll Officer Guilds Hold Kiosks|r"
            if #missingGuilds > 0 then
                local names = {}
                for mIdx = 1, math.min(2, #missingGuilds) do
                    table.insert(names, missingGuilds[mIdx].guildName or "Guild")
                end
                if #missingGuilds > 2 then
                    table.insert(names, "+" .. tostring(#missingGuilds - 2))
                end
                missStr = string.format("|cFF7755Missing (%d):|r %s", #missingGuilds, table.concat(names, ", "))
            end

            local stats = self.speedrunStats or {}
            local verifiedWk = stats.verifiedWeekCount or 0
            local vacantCnt = stats.vacantTotal or 0
            local vacatedCnt = stats.vacatedTotal or 0
            local totalDir = self.reconTotalDirectoryCount or self.KIOSK_DIRECTORY_COUNT or 288

            self.bidsRibbonLbl:SetText(string.format(
                "• |cFF9900Flip Speedrun:|r %s  |  Scan: |c00FFCC%d/%d|r  |  Vacant: |c59E08A%d|r  |  Vacated: |cFFD700%d|r  |  Stops: |cFFFFFF%d|r",
                missStr, verifiedWk, totalDir, vacantCnt, vacatedCnt, stats.hubCount or 0
            ))

            if self.reconProgressFill and self.reconProgressTrack then
                local pct = 0
                local sweep = self.kioskSweep
                if sweep and sweep.active and (sweep.totalSteps or 0) > 0 then
                    pct = math.max(0, math.min(1, (sweep.completedSteps or 0) / sweep.totalSteps))
                    self.reconProgressFill:SetColor(0.95, 0.72, 0.22, 0.98)
                elseif totalDir > 0 then
                    pct = math.max(0, math.min(1, verifiedWk / totalDir))
                    self.reconProgressFill:SetColor(0.35, 0.88, 0.54, 0.92)
                end
                local trackW = math.max(0, (self.reconProgressTrack:GetWidth() or 900) - 2)
                self.reconProgressFill:SetWidth(math.floor(trackW * pct))
            end
        else
            local verifiedWk = self.reconVerifiedThisWeekCount or 0
            local vacantCnt = self.reconVacantCount or 0
            local unverifiedCnt = self.reconUnverifiedCount or 0
            local totalDir = self.reconTotalDirectoryCount or self.KIOSK_DIRECTORY_COUNT or 288
            self.bidsRibbonLbl:SetText(string.format(
                "• |c00FFCCGround Recon:|r Verified This Week: |c59E08A%d / %d|r  |  Vacant: |cFFD700%d|r  |  Unverified: |c888888%d|r  |  Showing: |cFFFFFF%d|r",
                verifiedWk, totalDir, vacantCnt, unverifiedCnt, #(self.reconList or {})
            ))

            if self.reconProgressFill and self.reconProgressTrack then
                local pct = 0
                local sweep = self.kioskSweep
                if sweep and sweep.active and (sweep.totalSteps or 0) > 0 then
                    pct = math.max(0, math.min(1, (sweep.completedSteps or 0) / sweep.totalSteps))
                    self.reconProgressFill:SetColor(0.95, 0.72, 0.22, 0.98)
                elseif totalDir > 0 then
                    pct = math.max(0, math.min(1, verifiedWk / totalDir))
                    self.reconProgressFill:SetColor(0.35, 0.88, 0.54, 0.92)
                end
                local trackW = math.max(0, (self.reconProgressTrack:GetWidth() or 900) - 2)
                self.reconProgressFill:SetWidth(math.floor(trackW * pct))
            end
        end
    end

    self:RenderBidsRows(false)
end

function FR:BindBidsReconRow(row, item, idx)
    local isBids = (self.bidsSubView == "bids")
    local isSpeedrun = (self.bidsSubView == "speedrun")
    row.rowIndex = idx
    row.bidData = isBids and item or nil
    row.reconData = (not isBids and not isSpeedrun) and item or nil
    row.speedrunData = isSpeedrun and item or nil
    row._isVacantHighlight = false
    row._isVacatedHighlight = false
    row._isCheckedDim = false

    if row.col5 then row.col5:SetHidden(isSpeedrun) end
    if row.col6 then row.col6:SetHidden(isSpeedrun) end
    if row.srPortBtn then row.srPortBtn:SetHidden(not isSpeedrun) end
    if row.srCheckBtn then row.srCheckBtn:SetHidden(not isSpeedrun) end

    if row.rowBg then
        if idx % 2 == 0 then
            row.rowBg:SetCenterColor(0.065, 0.062, 0.085, 0.78)
        else
            row.rowBg:SetCenterColor(0.045, 0.045, 0.065, 0.70)
        end
    end

    if isBids then
        row.col1:SetText(string.format("|c00FFCC%s|r", item.guildName or "Guild"))
        row.col2:SetText(item.kioskName or "Unknown Kiosk")
        row.col3:SetText(string.format("|cCCCCCC%s|r", item.bidder or "Staff"))
        row.col4:SetText(string.format("|cFFD700%sg|r", ZO_LocalizeDecimalNumber(item.amount or 0)))
        row.col5:SetText(string.format("|c%s● %s|r", item.statusColor or "FFFFFF", item.statusText or "Pending"))

        local timeAgo = (item.timestamp and item.timestamp > 0) and ZO_FormatDurationAgo(math.max(0, GetTimeStamp() - item.timestamp)) or "--"
        row.col6:SetText(timeAgo)
    elseif isSpeedrun then
        local isChecked = (item.checked == true)
        local isVacant = (item.vacantStalls or 0) > 0
        local isVacated = (not isVacant) and ((item.vacatedStalls or 0) > 0)

        if row.rowBg then
            if isChecked then
                row._isCheckedDim = true
                row.rowBg:SetCenterColor(0.03, 0.03, 0.045, 0.55)
            elseif isVacant then
                row._isVacantHighlight = true
                row.rowBg:SetCenterColor(0.06, 0.16, 0.08, 0.78)
            elseif isVacated then
                row._isVacatedHighlight = true
                row.rowBg:SetCenterColor(0.16, 0.10, 0.03, 0.78)
            end
        end

        if isChecked then
            row.col1:SetText(string.format("|c666666✓ #%d %s|r", item.rank or idx, item.city or "?"))
        elseif isVacant then
            row.col1:SetText(string.format("|c59E08A* #%d %s|r", item.rank or idx, item.city or "?"))
        else
            row.col1:SetText(string.format("|cFFD700#%d %s|r", item.rank or idx, item.city or "?"))
        end

        local candTxt = (item.candidatePreview and item.candidatePreview ~= "") and item.candidatePreview or "All Owned"
        if isChecked then
            row.col2:SetText(string.format("|c666666%s (%d/%d): %s|r", item.zone or "?", #(item.candidates or {}), item.totalStalls or 0, candTxt))
            row.col3:SetText("|c666666Checked Off|r")
        else
            row.col2:SetText(string.format("%s |c888888(%d/%d):|r |cCCCCCC%s|r", item.zone or "?", #(item.candidates or {}), item.totalStalls or 0, candTxt))
            row.col3:SetText(item.topReasonTag or "|cAAAAAAHistorical|r")
        end

        local tp = item.teleport or {}
        local costTxt = (tp.cost and tp.cost > 0) and string.format(" |cAAAAAA(%sg)|r", ZO_LocalizeDecimalNumber(tp.cost)) or ""
        row.col4:SetText((tp.label or "|c888888[Locked]|r") .. costTxt)

        if row.srPortBtn then
            local locked = (not tp or tp.kind == "locked")
            row.srPortBtn:SetEnabled(not locked)
            if locked then
                row.srPortBtn:SetText("No Port")
                if self.UpdateTactileTheme then
                    self:UpdateTactileTheme(row.srPortBtn, {
                        normalBg = { 0.06, 0.06, 0.08, 0.70 },
                        hoverBg = { 0.08, 0.08, 0.10, 0.75 },
                        normalEdge = { 0.25, 0.25, 0.30, 0.50 },
                        hoverEdge = { 0.35, 0.35, 0.40, 0.60 },
                        normalTextColor = { 0.5, 0.5, 0.5, 1 },
                        hoverTextColor = { 0.6, 0.6, 0.6, 1 },
                    })
                end
            elseif tp.kind == "house_out" then
                row.srPortBtn:SetText("[Home] Outside")
                if self.UpdateTactileTheme then
                    self:UpdateTactileTheme(row.srPortBtn, {
                        normalBg = { 0.04, 0.17, 0.11, 0.94 },
                        hoverBg = { 0.07, 0.26, 0.17, 1.0 },
                        normalEdge = { 0.20, 0.92, 0.55, 0.95 },
                        hoverEdge = { 0.35, 1.0, 0.70, 1.0 },
                        normalTextColor = { 0.45, 1.0, 0.70, 1 },
                        hoverTextColor = { 1, 1, 1, 1 },
                    })
                end
            elseif tp.kind == "player" then
                row.srPortBtn:SetText("Port Player")
                if self.UpdateTactileTheme then
                    self:UpdateTactileTheme(row.srPortBtn, {
                        normalBg = { 0.04, 0.14, 0.18, 0.94 },
                        hoverBg = { 0.07, 0.22, 0.28, 1.0 },
                        normalEdge = { 0.10, 0.85, 0.85, 0.90 },
                        hoverEdge = { 0.30, 1.0, 1.0, 1.0 },
                        normalTextColor = { 0.35, 1.0, 0.95, 1 },
                        hoverTextColor = { 1, 1, 1, 1 },
                    })
                end
            else
                row.srPortBtn:SetText("Port Shrine")
                if self.UpdateTactileTheme then
                    self:UpdateTactileTheme(row.srPortBtn, {
                        normalBg = { 0.15, 0.11, 0.03, 0.94 },
                        hoverBg = { 0.22, 0.16, 0.05, 1.0 },
                        normalEdge = { 0.88, 0.68, 0.16, 0.90 },
                        hoverEdge = { 1.0, 0.85, 0.25, 1.0 },
                        normalTextColor = { 1.0, 0.88, 0.35, 1 },
                        hoverTextColor = { 1, 1, 1, 1 },
                    })
                end
            end
        end

        if row.srCheckBtn then
            row.srCheckBtn:SetText(isChecked and "Undo" or "Check")
            if self.UpdateTactileTheme then
                if isChecked then
                    self:UpdateTactileTheme(row.srCheckBtn, {
                        normalBg = { 0.14, 0.10, 0.04, 0.90 },
                        hoverBg = { 0.20, 0.14, 0.06, 0.98 },
                        normalEdge = { 0.75, 0.55, 0.18, 0.80 },
                        hoverEdge = { 0.95, 0.75, 0.25, 1.0 },
                        normalTextColor = { 0.95, 0.80, 0.40, 1 },
                        hoverTextColor = { 1, 1, 1, 1 },
                    })
                else
                    self:UpdateTactileTheme(row.srCheckBtn, {
                        normalBg = { 0.08, 0.08, 0.12, 0.90 },
                        hoverBg = { 0.14, 0.16, 0.22, 0.98 },
                        normalEdge = { 0.45, 0.45, 0.55, 0.75 },
                        hoverEdge = { 0.85, 0.70, 0.25, 1.0 },
                        normalTextColor = { 0.85, 0.85, 0.85, 1 },
                        hoverTextColor = { 1, 1, 1, 1 },
                    })
                end
            end
        end
    else
        local timeAgo = (item.timestamp and item.timestamp > 0) and ZO_FormatDurationAgo(math.max(0, GetTimeStamp() - item.timestamp)) or "--"
        if item.isOpen and item.isCurrentWeek then
            row._isVacantHighlight = true
            if row.rowBg then
                row.rowBg:SetCenterColor(0.06, 0.16, 0.08, 0.78)
            end
            row.col1:SetText(string.format("|cFFD700⭐ %s|r", item.trader or "Trader"))
            row.col2:SetText(string.format("%s, %s", item.city or "?", item.zone or "?"))
            row.col3:SetText("|c59E08A⭐ VACANT / OPEN|r")
            row.col4:SetText("|c00FFCC(No Guild Claimed)|r")
            row.col5:SetText(string.format("|c00FFCC%s|r", item.source or "Recon"))
            row.col6:SetText(timeAgo)
        elseif item.isCurrentWeek then
            row.col1:SetText(string.format("|cFFFFFF%s|r", item.trader or "Trader"))
            row.col2:SetText(string.format("%s, %s", item.city or "?", item.zone or "?"))
            row.col3:SetText("|c59E08A● Verified (Week)|r")
            row.col4:SetText(string.format("|c00FFCC%s|r", item.guildName or "None"))
            row.col5:SetText(string.format("|c59E08A%s|r", item.source or "Scouted"))
            row.col6:SetText(timeAgo)
        elseif item.isPriorWeek then
            row.col1:SetText(string.format("|cCCCCCC%s|r", item.trader or "Trader"))
            row.col2:SetText(string.format("%s, %s", item.city or "?", item.zone or "?"))
            row.col3:SetText("|cE6C387○ Prior Week|r")
            row.col4:SetText(string.format("|c888888%s|r", item.guildName or "None"))
            row.col5:SetText(string.format("|c888888%s|r", item.source or "Prior"))
            row.col6:SetText(timeAgo)
        else
            row.col1:SetText(string.format("|c777777%s|r", item.trader or "Trader"))
            row.col2:SetText(string.format("|c777777%s, %s|r", item.city or "?", item.zone or "?"))
            row.col3:SetText("|c666666○ Unscavenged|r")
            row.col4:SetText("|c555555Unverified|r")
            row.col5:SetText("|c555555Directory|r")
            row.col6:SetText("--")
        end
    end
end

function FR:RenderBidsRows(keepScrollPos)
    local isBids = (self.bidsSubView == "bids")
    local isSpeedrun = (self.bidsSubView == "speedrun")
    local list = isBids and (self.bidsList or {}) or (isSpeedrun and (self.speedrunList or {}) or (self.reconList or {}))
    local total = #list

    if self.bidsScrollList and self.CommitBrassScrollList then
        self:CommitBrassScrollList(self.bidsScrollList, list, keepScrollPos == true)
    end

    if self.bidsPageLbl then
        self.bidsPageLbl:SetText(string.format("|cE6C387%d|r |c888888records|r", total))
    end

    if self.bidsStatLbl then
        if isBids then
            self.bidsStatLbl:SetText(string.format("Bids Ledger: %d records  •  Mouse-wheel or drag brass scrollbar", total))
        elseif isSpeedrun then
            local stats = self.speedrunStats or {}
            self.bidsStatLbl:SetText(string.format("Flip Speedrun: %d hubs (%d candidate stalls, %d confirmed open)  •  Right-click row for alternate ports",
                total, stats.candidateTotal or 0, stats.vacantTotal or 0))
        else
            local verifiedWk = self.reconVerifiedThisWeekCount or 0
            local totalDir = self.reconTotalDirectoryCount or self.KIOSK_DIRECTORY_COUNT or 288
            local knownGuilds = self.reconKnownGuildsCount or 0
            self.bidsStatLbl:SetText(string.format("Ground Recon: %d/%d Tamriel kiosks verified this week  •  %d trading guilds indexed", verifiedWk, totalDir, knownGuilds))
        end
    end
end
