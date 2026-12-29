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
    ts = tonumber(ts)
    if not ts or ts ~= ts or ts == math.huge or ts == -math.huge or ts <= 0 then return "Recorded" end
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
        merged = (merged ~= "") and (existing.notes .. " | " .. merged) or existing.notes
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
        local rawTs = tonumber(b.timestamp)
        local ts = (rawTs and rawTs == rawTs and rawTs >= 0 and rawTs < math.huge) and rawTs or 0
        local rawAmt = tonumber(b.amount)
        local amt = (rawAmt and rawAmt == rawAmt and rawAmt >= 0 and rawAmt <= 1e11) and rawAmt or 0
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
                guildName = tostring(b.guildName or (b.guildId and GetGuildName(b.guildId)) or "Guild"),
                bidder = tostring(b.bidder or "Staff"),
                kioskName = tostring(b.kioskName or "Unknown Kiosk"),
                amount = amt,
                statusText = tostring(statusText or "Pending"),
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

    local function SanitizeFiniteTs(raw)
        local n = tonumber(raw)
        if not n or n ~= n or n == math.huge or n == -math.huge or n < 0 then
            return 0
        end
        return n
    end
    local function SanitizeFiniteGid(raw)
        local n = tonumber(raw)
        if not n or n ~= n or n == math.huge or n == -math.huge or n <= 0 then
            return 0
        end
        return math.floor(n)
    end

    local function IsKioskVacant(k)
        if k.guildId and SanitizeFiniteGid(k.guildId) > 0 then return false end
        local rawSrc = tostring(k.source or "")
        local src = (self.StripVacancyProvenanceTag and self.StripVacancyProvenanceTag(rawSrc)) or rawSrc
        if src == "Guild Finder Sweep" or src == "Guild ID Probe" or src == "Owned Guild Stall" or src == "Owned Ledger" then
            return false
        end
        if k.isOpen == true or k.isVacant == true then return true end
        local gName = string.lower(tostring(k.guildName or ""))
        if gName == "" or gName == "none" or gName == "empty" or gName == "open" or gName == "vacant" or gName == "unhired" or gName == "no trader" or gName == "open spot" or gName == "none (open spot)" or gName == "no hiring guild (vacant)" or gName == "unclaimed" then
            return true
        end
        return false
    end

    local function IsSpreadsheetSource(rawSrc)
        local clean = tostring(rawSrc or "")
        if self.StripVacancyProvenanceTag then
            clean = self.StripVacancyProvenanceTag(clean) or clean
        end
        local low = string.lower(clean)
        return (low == "spreadsheet" or low == "tamriel united")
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
                isSheetCurrentWeek = false,
                isSpreadsheetFallback = false,
                isPriorWeek = false,
                isUnverified = true,
                source = "Directory",
                notes = dirInfo.isOutlaw and "Outlaws Refuge" or "",
            }
        end
    end

    -- 1. Ingest synced kiosk table from Fissal Relay (blacklist & directory guarded, preserving Outlaws Refuge notes).
    -- Tamriel United "Spreadsheet" rows are kept strictly as unverified reference (isSheetCurrentWeek = true,
    -- isCurrentWeek = false) so Flip Recon never skips stalls based on third-party sheet entries.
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
            local ts = SanitizeFiniteTs(sk.timestamp or sk.updatedAt)
            local isCur = (ts >= curWeekStart and curWeekStart > 0)
            local rowSrc = sk.source or "Spreadsheet"
            local isSheet = IsSpreadsheetSource(rowSrc)
            local isRelayCur = isCur and (not isSheet)
            reconMap[traderKey] = {
                trader = canonicalName,
                city = (resolved and resolved.city) or sk.city or (existing and existing.city) or "Unknown",
                zone = (resolved and resolved.zone) or sk.zone or (existing and existing.zone) or "Unknown",
                guildId = SanitizeFiniteGid(sk.guildId),
                guildName = isOpen and "None (Open Spot)" or tostring(sk.guildName or "Unknown"),
                timestamp = ts,
                isOpen = isOpen,
                isCurrentWeek = isRelayCur,
                isSheetCurrentWeek = isCur and isSheet,
                isSpreadsheetFallback = isSheet,
                isPriorWeek = (ts > 0 and not isCur),
                isUnverified = (ts == 0) or (isCur and isSheet),
                source = rowSrc,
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
                local ts = SanitizeFiniteTs(k.timestamp)
                local existingIsSheet = existing and (existing.isSpreadsheetFallback == true or IsSpreadsheetSource(existing.source))
                if not existing or ts >= (existing.timestamp or 0) or (ts >= curWeekStart and curWeekStart > 0 and existingIsSheet) then
                    local isCur = (ts >= curWeekStart and curWeekStart > 0)
                    local effGuildName = tostring(k.guildName or "None")
                    if not isOpen and string.lower(effGuildName) == "vacant" then
                        effGuildName = "Available Trader Kiosk"
                    end
                    reconMap[traderKey] = {
                        trader = canonicalName,
                        city = (resolved and resolved.city) or k.city or (existing and existing.city) or "?",
                        zone = (resolved and resolved.zone) or k.zone or (existing and existing.zone) or "?",
                        guildId = SanitizeFiniteGid(k.guildId),
                        guildName = isOpen and "None (Open Spot)" or effGuildName,
                        timestamp = ts,
                        isOpen = isOpen,
                        isCurrentWeek = isCur,
                        isSheetCurrentWeek = false,
                        isSpreadsheetFallback = false,
                        isPriorWeek = (ts > 0 and not isCur),
                        isUnverified = (ts == 0),
                        source = k.source or "Scouted",
                        notes = PreserveOutlawNotes(existing, k.notes),
                    }
                end
            end
        end
    end

    local vacSummary = self.GetCurrentWeekVacancySummary and self:GetCurrentWeekVacancySummary() or nil
    local vacByTrader = (vacSummary and vacSummary.byTrader) or {}

    local masterRows = {}
    local verifiedThisWeekCount = 0
    local sheetFallbackCount = 0
    local vacantCount = 0
    local postFlipTotalCount = 0
    local postFlipClaimedCount = 0
    local unverifiedCount = 0

    for _, k in pairs(reconMap) do
        if self.StripVacancyProvenanceTag and k.source then
            k.source = self.StripVacancyProvenanceTag(k.source)
        end
        local vacRec = vacByTrader[k.trader]
        local priorGuild = (vacRec and vacRec.priorGuildName)
            or (self.LookupPriorWeekHolderForTrader and self:LookupPriorWeekHolderForTrader(k.trader, curWeekStart))
            or ""
        k.priorGuildName = priorGuild
        k.postFlipRec = vacRec
        k.wasPostFlipVacant = (vacRec ~= nil) or (k.isCurrentWeek and k.isOpen)
        k.isPostFlipClaimed = (vacRec ~= nil and vacRec.status == "claimed") or (vacRec ~= nil and k.isCurrentWeek and not k.isOpen)
        if k.wasPostFlipVacant then
            postFlipTotalCount = postFlipTotalCount + 1
            if k.isPostFlipClaimed then
                postFlipClaimedCount = postFlipClaimedCount + 1
            end
        end

        if k.isCurrentWeek then
            verifiedThisWeekCount = verifiedThisWeekCount + 1
            if k.isOpen then
                vacantCount = vacantCount + 1
            end
        else
            if k.isSheetCurrentWeek then
                sheetFallbackCount = sheetFallbackCount + 1
            end
            if k.isUnverified then
                unverifiedCount = unverifiedCount + 1
            end
        end

        local lowerNotes = string.lower(tostring(k.notes or ""))
        local lowerCity = string.lower(tostring(k.city or ""))
        k._isOutlaw = (string.find(lowerNotes, "outlaw", 1, true) ~= nil) or (string.find(lowerCity, "refuge", 1, true) ~= nil)
        k._sortTrader = string.lower(tostring(k.trader or ""))
        k._sortLoc = lowerCity .. " " .. string.lower(tostring(k.zone or ""))
        k._sortGuild = string.lower(tostring(k.guildName or ""))
        k._sortSource = string.lower(tostring(k.source or ""))
        k._searchHay = string.lower(string.format("%s %s %s %s %s %s %s",
            tostring(k.trader or ""),
            tostring(k.city or ""),
            tostring(k.zone or ""),
            tostring(k.guildName or ""),
            tostring(k.source or ""),
            tostring(k.notes or ""),
            tostring(priorGuild or "")))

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
        sheetFallbackCount = sheetFallbackCount,
        vacantCount = vacantCount,
        postFlipTotalCount = postFlipTotalCount,
        postFlipClaimedCount = postFlipClaimedCount,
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
    self.reconPostFlipTotalCount = cache.postFlipTotalCount or 0
    self.reconPostFlipClaimedCount = cache.postFlipClaimedCount or 0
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
        elseif statusFilt == "POSTFLIP" then
            passStatus = (k.wasPostFlipVacant == true)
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
        local aClaimedOpen = a.isPostFlipClaimed and 1 or 0
        local bClaimedOpen = b.isPostFlipClaimed and 1 or 0
        if aClaimedOpen ~= bClaimedOpen then
            return aClaimedOpen > bClaimedOpen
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
        if item.isOpen and item.isCurrentWeek then return 6 end
        if item.isPostFlipClaimed then return 5 end
        if item.isCurrentWeek then return 4 end
        if item.isSheetCurrentWeek then return 3 end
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

    -- 2. Sub-View Switcher Bar (Bids Ledger | Ground Recon | Flip Speedrun | Bid Planner)
    local bidsBtn = wm:CreateControl("$(parent)_BidsBtn", card, CT_BUTTON)
    bidsBtn:SetAnchor(TOPLEFT, card, TOPLEFT, 12, 6)
    bidsBtn:SetDimensions(116, 24)
    bidsBtn:SetFont("ZoFontGameBold")
    bidsBtn:SetText("Bids Ledger")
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
    reconBtn:SetAnchor(LEFT, bidsBtn, RIGHT, 6, 0)
    reconBtn:SetDimensions(116, 24)
    reconBtn:SetFont("ZoFontGameBold")
    reconBtn:SetText("Recon Vault")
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
    speedrunBtn:SetAnchor(LEFT, reconBtn, RIGHT, 6, 0)
    speedrunBtn:SetDimensions(118, 24)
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

    local bidPlanTabBtn = wm:CreateControl("$(parent)_BidPlanTabBtn", card, CT_BUTTON)
    bidPlanTabBtn:SetAnchor(LEFT, speedrunBtn, RIGHT, 6, 0)
    bidPlanTabBtn:SetDimensions(130, 24)
    bidPlanTabBtn:SetFont("ZoFontGameBold")
    bidPlanTabBtn:SetText("Bid Planner")
    self:StyleTactileButton(bidPlanTabBtn, {
        normalBg = { 0.06, 0.06, 0.09, 0.85 },
        hoverBg = { 0.20, 0.12, 0.04, 0.95 },
        normalEdge = { 0.45, 0.32, 0.16, 0.65 },
        hoverEdge = { 1.0, 0.70, 0.20, 1.0 },
        normalTextColor = { 0.85, 0.75, 0.58, 1 },
        hoverTextColor = { 1, 0.92, 0.55, 1 },
        tooltipTitle = "In-Game Bid Planner & Auto-Bid Trail",
        tooltipText = "Build weekly trader bids via Zone -> Trader dropdowns (or load Fissal's list) and launch the 3D Auto-Port & Auto-Bid Navigator.",
    })
    bidPlanTabBtn:SetHandler("OnClicked", function()
        self.bidsSubView = "bidplan"
        self:UpdateBidsUI()
    end)
    self.bidPlanTabBtn = bidPlanTabBtn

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
        { id = "ALL", label = string.format("All (%d)", dirTotal), width = 74, tip = string.format("Show all %d canonical Tamriel guild traders.", dirTotal) },
        { id = "VERIFIED", label = "Verified", width = 68, tip = "Show only kiosks verified for the current Tuesday trade week." },
        { id = "UNVERIFIED", label = "Unverified", width = 78, tip = "Show only kiosks not yet verified this trade week (ideal for targeted scouting!)." },
        { id = "VACANT", label = "Vacant *", width = 74, tip = "Show only verified Vacant / Open Spot kiosks currently unclaimed." },
        { id = "POSTFLIP", label = "Flip Empty", width = 80, tip = "Show ALL stalls confirmed empty after this week's trader flip - both still open right now AND those later claimed by guilds (proving those guilds lost their Tuesday auction bids)." },
        { id = "OUTLAW", label = "Refuges", width = 64, tip = "Show only Outlaws Refuge traders across Tamriel." },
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
    clearSearchBtn:SetText("X")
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
    searchBg:SetDimensions(196, 22)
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
                if self.bidsSubView ~= "recon" then return end
                self:CollectReconData()
                if self.bidsRibbonLbl then
                    local verifiedWk = self.reconVerifiedThisWeekCount or 0
                    local vacantCnt = self.reconVacantCount or 0
                    local unverifiedCnt = self.reconUnverifiedCount or 0
                    local totalDir = self.reconTotalDirectoryCount or self.KIOSK_DIRECTORY_COUNT or 288
                    self.bidsRibbonLbl:SetText(string.format(
                        "|c00FFCCGround Recon:|r Verified This Week: |c59E08A%d / %d|r  |  Vacant: |cFFD700%d|r  |  Unverified: |c888888%d|r  |  Showing: |cFFFFFF%d|r",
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
        { id = "LIKELY",  label = "High-Yield",  width = 88, tip = "High-Yield Recon: skip confirmed-owned AND entrenched multi-week low-churn stalls (<30% churn, 3+ wk tenure, 75+ presence). Use 'All Hubs' for a full 280-stall sweep." },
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
    srHideRefugesBtn:SetAnchor(LEFT, prevSrBtn, RIGHT, 6, 0)
    srHideRefugesBtn:SetDimensions(84, 22)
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

    local srModeToggleBtn = wm:CreateControl("$(parent)_SrModeToggle", speedrunFilterBar, CT_BUTTON)
    srModeToggleBtn:SetAnchor(LEFT, srHideRefugesBtn, RIGHT, 6, 0)
    srModeToggleBtn:SetDimensions(88, 22)
    srModeToggleBtn:SetFont("ZoFontGameSmall")
    srModeToggleBtn:SetText("Goal: Scout")
    self:StyleTactileButton(srModeToggleBtn, {
        normalBg = { 0.04, 0.16, 0.16, 0.92 },
        hoverBg = { 0.06, 0.24, 0.24, 0.98 },
        normalEdge = { 0.0, 0.88, 0.80, 0.90 },
        hoverEdge = { 0.30, 1.0, 0.95, 1.0 },
        normalTextColor = { 0.35, 1.0, 0.90, 1 },
        hoverTextColor = { 1, 1, 1, 1 },
        tooltipTitle = "Flip Recon Goal: Scout vs Open Hunt (Post-Flip Only)",
        tooltipText = "SCOUT (default): Post-flip database recon! Logs confirmed empty spots, guides 3D trail across unscouted stalls, & auto-advances when a hub is scouted.\n\nOPEN HUNT: Post-flip vacant-stall hunting! Pins empty 100g kiosks to #1 and pauses Flip Recon shrine auto-port so you can claim them.\n\nDoes NOT affect Weekly Bid Trail.",
    })
    srModeToggleBtn:SetHandler("OnClicked", function()
        if self.ToggleSpeedrunMode then
            self:ToggleSpeedrunMode()
        end
    end)
    self.srModeToggleBtn = srModeToggleBtn

    local srHudBtn = wm:CreateControl("$(parent)_SrMiniHud", speedrunFilterBar, CT_BUTTON)
    srHudBtn:SetAnchor(RIGHT, speedrunFilterBar, RIGHT, 0, 0)
    srHudBtn:SetDimensions(104, 22)
    srHudBtn:SetFont("ZoFontGameBold")
    srHudBtn:SetText("Mini HUD: OFF")
    self:StyleTactileButton(srHudBtn, {
        normalBg = { 0.06, 0.07, 0.10, 0.90 },
        hoverBg = { 0.09, 0.14, 0.16, 0.98 },
        normalEdge = { 0.35, 0.38, 0.44, 0.75 },
        hoverEdge = { 0.30, 1.0, 0.70, 1.0 },
        normalTextColor = { 0.72, 0.76, 0.80, 1 },
        hoverTextColor = { 1, 1, 1, 1 },
        tooltipTitle = "Toggle Floating Wayfinder / Mini HUD",
        tooltipText = function()
            local isOn = (self.savedVars and self.savedVars.settings and self.savedVars.settings.showHud == true)
                and (self.wayfinderMode ~= nil and self.wayfinderMode ~= "status")
            local consoleOpen = (self.consoleWindow and not self.consoleWindow:IsHidden()) == true
            if isOn and consoleOpen then
                return "|c59E08AStatus: ENABLED|r (temporarily hidden while Command Console is open).\n- Left-click: Turn OFF.\n- Close Console to view immediately, or |c00FFCCRight-click|r to close Console & reveal HUD now."
            elseif isOn then
                return "|c59E08AStatus: ON|r - Visible outside Console.\n- Left-click: Hide Mini HUD."
            end
            return "|c888888Status: OFF|r\n- Left-click: Enable Mini HUD (appears as soon as Console closes).\n- |c00FFCCRight-click|r: Close Console & open Mini HUD immediately."
        end,
    })
    srHudBtn:SetHandler("OnClicked", function()
        if self.ToggleSpeedrunHUD then
            self:ToggleSpeedrunHUD(nil, "speedrun")
        end
    end)
    srHudBtn:SetHandler("OnMouseUp", function(_, button, upInside)
        if upInside and button == MOUSE_BUTTON_INDEX_RIGHT then
            if self.ToggleSpeedrunHUD then
                self:ToggleSpeedrunHUD(true, "speedrun")
            end
            if self.ToggleConsole then
                self:ToggleConsole(false)
            end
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
    srClearBtn:SetText("X")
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
    srSearchBg:SetDimensions(116, 22)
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

    -- 3D. Interactive In-Game Bid Planner Control Bar (Isolated Row 1 & Row 2 containers so dropdowns and buttons never collide)
    local bidPlanBar = wm:CreateControl("$(parent)_BidPlanBar", card, CT_CONTROL)
    bidPlanBar:SetAnchor(TOPLEFT, card, TOPLEFT, 12, 36)
    bidPlanBar:SetAnchor(TOPRIGHT, card, TOPRIGHT, -12, 36)
    bidPlanBar:SetHeight(72)
    bidPlanBar:SetHidden(true)
    self.bidPlanBar = bidPlanBar

    -- Row 1 Container (y = 0..32): Guild DD -> Zone DD -> Trader DD -> Gold Box -> [+ Add Bid] (strictly TOPLEFT-aligned inline!)
    local bpRow1 = wm:CreateControl("$(parent)_BpRow1", bidPlanBar, CT_CONTROL)
    bpRow1:SetAnchor(TOPLEFT, bidPlanBar, TOPLEFT, 0, 0)
    bpRow1:SetAnchor(TOPRIGHT, bidPlanBar, TOPRIGHT, 0, 0)
    bpRow1:SetHeight(32)

    local bpGuildCtrl = wm:CreateControlFromVirtual("$(parent)_BpGuildDD", bpRow1, "ZO_ComboBox")
    bpGuildCtrl:SetAnchor(TOPLEFT, bpRow1, TOPLEFT, 0, 1)
    bpGuildCtrl:SetDimensions(134, 30)
    local bpGuildCb = ZO_ComboBox_ObjectFromContainer(bpGuildCtrl)
    bpGuildCb:SetSortsItems(false)
    bpGuildCb:SetSpacing(3)
    self.bpGuildComboBox = bpGuildCb
    self._bpSelectedGuild = "post"

    local bpZoneCtrl = wm:CreateControlFromVirtual("$(parent)_BpZoneDD", bpRow1, "ZO_ComboBox")
    bpZoneCtrl:SetAnchor(TOPLEFT, bpGuildCtrl, TOPRIGHT, 6, 0)
    bpZoneCtrl:SetDimensions(156, 30)
    local bpZoneCb = ZO_ComboBox_ObjectFromContainer(bpZoneCtrl)
    bpZoneCb:SetSortsItems(false)
    bpZoneCb:SetSpacing(2)
    self.bpZoneComboBox = bpZoneCb
    self._bpSelectedZone = "DESHAAN"

    local bpTraderCtrl = wm:CreateControlFromVirtual("$(parent)_BpTraderDD", bpRow1, "ZO_ComboBox")
    bpTraderCtrl:SetAnchor(TOPLEFT, bpZoneCtrl, TOPRIGHT, 6, 0)
    bpTraderCtrl:SetDimensions(342, 30)
    local bpTraderCb = ZO_ComboBox_ObjectFromContainer(bpTraderCtrl)
    bpTraderCb:SetSortsItems(false)
    bpTraderCb:SetSpacing(2)
    self.bpTraderComboBox = bpTraderCb
    self._bpSelectedTrader = nil

    local bpAmtBg = wm:CreateControl("$(parent)_BpAmtBg", bpRow1, CT_BACKDROP)
    bpAmtBg:SetAnchor(TOPLEFT, bpTraderCtrl, TOPRIGHT, 6, 0)
    bpAmtBg:SetDimensions(110, 30)
    bpAmtBg:SetCenterColor(0.03, 0.04, 0.06, 0.94)
    bpAmtBg:SetEdgeColor(0.85, 0.65, 0.16, 0.85)
    bpAmtBg:SetEdgeTexture("", 8, 1, 0)

    local bpAmtHint = wm:CreateControl("$(parent)_BpAmtHint", bpAmtBg, CT_LABEL)
    bpAmtHint:SetAnchor(LEFT, bpAmtBg, LEFT, 6, 0)
    bpAmtHint:SetFont("ZoFontGameSmall")
    bpAmtHint:SetColor(0.95, 0.78, 0.25, 0.95)
    bpAmtHint:SetText("g:")

    local bpAmtEdit = wm:CreateControl("$(parent)_BpAmtEdit", bpAmtBg, CT_EDITBOX)
    bpAmtEdit:SetAnchor(LEFT, bpAmtHint, RIGHT, 4, 0)
    bpAmtEdit:SetAnchor(RIGHT, bpAmtBg, RIGHT, -6, 0)
    bpAmtEdit:SetHeight(22)
    bpAmtEdit:SetFont("ZoFontGameSmall")
    bpAmtEdit:SetMaxInputChars(16)
    bpAmtEdit:SetMouseEnabled(true)
    bpAmtEdit:SetText("250k")
    bpAmtEdit:SetHandler("OnEscape", function(eb) eb:LoseFocus() end)
    self.bpAmtEdit = bpAmtEdit

    local bpAddBtn = wm:CreateControl("$(parent)_BpAddBtn", bpRow1, CT_BUTTON)
    bpAddBtn:SetAnchor(TOPLEFT, bpAmtBg, TOPRIGHT, 6, 0)
    bpAddBtn:SetAnchor(TOPRIGHT, bpRow1, TOPRIGHT, 0, 1)
    bpAddBtn:SetHeight(30)
    bpAddBtn:SetFont("ZoFontGameBold")
    bpAddBtn:SetText("+ Add Bid")
    self:StyleTactileButton(bpAddBtn, {
        normalBg = { 0.04, 0.18, 0.12, 0.95 },
        hoverBg = { 0.07, 0.28, 0.18, 1.0 },
        normalEdge = { 0.22, 0.92, 0.55, 0.95 },
        hoverEdge = { 0.42, 1.0, 0.72, 1.0 },
        normalTextColor = { 0.45, 1.0, 0.72, 1 },
        hoverTextColor = { 1, 1, 1, 1 },
        tooltipTitle = "Add Planned Bid",
        tooltipText = "Add the selected Guild + Trader + Gold amount (supports 250k, 1.25m, or raw gold) to your Bid Trail.",
    })
    local function CommitAddPlannedBid()
        if not self.AddBidPlanEntry then return end
        local ok, res, replaced = self:AddBidPlanEntry(self._bpSelectedGuild, self._bpSelectedTrader, bpAmtEdit:GetText(), "")
        if ok then
            bpAmtEdit:LoseFocus()
            self.PrintChat(string.format("|c59E08A%s Bid Stop:|r |c00FFCC%s|r -> |cFFD700%sg|r on |cFFFFFF%s|r (%s)",
                replaced and "Updated" or "Added",
                res.guildShort, ZO_LocalizeDecimalNumber(res.amount), res.trader, res.city))
            self:UpdateBidsUI()
        else
            self.PrintChat("|cFF5555Bid Planner:|r " .. tostring(res))
        end
    end
    bpAddBtn:SetHandler("OnClicked", CommitAddPlannedBid)
    bpAmtEdit:SetHandler("OnEnter", CommitAddPlannedBid)

    -- Populate cascading Zone -> Trader dropdowns
    local function PopulateBpTradersForZone(zoneUpper)
        if not self.bpTraderComboBox or not self.GetZoneTradersForDropdown then return end
        self.bpTraderComboBox:ClearItems()
        local list = self:GetZoneTradersForDropdown(zoneUpper)
        local firstEntry = nil
        for _, item in ipairs(list) do
            local entry = self.bpTraderComboBox:CreateItemEntry(item.label, function(_, _, sel)
                self._bpSelectedTrader = sel.traderName
            end)
            entry.traderName = item.trader
            self.bpTraderComboBox:AddItem(entry)
            if not firstEntry then firstEntry = entry end
        end
        if firstEntry then
            self.bpTraderComboBox:SelectItem(firstEntry)
            self._bpSelectedTrader = firstEntry.traderName
        else
            self._bpSelectedTrader = nil
        end
    end
    self.PopulateBpTradersForZone = PopulateBpTradersForZone

    function FR:RefreshBidPlannerDropdowns()
        if not self.bpGuildComboBox or not self.bpZoneComboBox then return end
        -- Guild dropdown (player's guilds first, fallback to Redfur 3)
        self.bpGuildComboBox:ClearItems()
        local addedGuilds = {}
        local firstG = nil
        local function AddGuildOpt(label, spec)
            local entry = self.bpGuildComboBox:CreateItemEntry(label, function(_, _, sel)
                self._bpSelectedGuild = sel.guildSpec
            end)
            entry.guildSpec = spec
            self.bpGuildComboBox:AddItem(entry)
            if not firstG then firstG = entry end
            if self._bpSelectedGuild == spec then firstG = entry end
        end
        if GetNumGuilds and GetGuildId and GetGuildName then
            for i = 1, GetNumGuilds() do
                local gId = GetGuildId(i)
                local gName = GetGuildName(gId) or ""
                if gId and gId > 0 and gName ~= "" then
                    local low = string.lower(gName)
                    local short = string.find(low, "post", 1, true) and "Redfur Post"
                        or (string.find(low, "caravan", 1, true) and "Redfur Caravan"
                        or (string.find(low, "dealer", 1, true) and "Redfur Dealers" or gName:sub(1, 18)))
                    AddGuildOpt(short, gId)
                    addedGuilds[gId] = true
                end
            end
        end
        if not firstG then
            AddGuildOpt("Redfur Post", "post")
            AddGuildOpt("Redfur Caravan", "caravan")
            AddGuildOpt("Redfur Dealers", "dealers")
        end
        if firstG then
            self.bpGuildComboBox:SelectItem(firstG)
            self._bpSelectedGuild = firstG.guildSpec
        end

        -- Zone dropdown (all canonical Tamriel zones alphabetically; auto-selects current zone if not yet chosen)
        if not self._bpZonesPopulated and self.GetSortedZonesList then
            self._bpZonesPopulated = true
            self.bpZoneComboBox:ClearItems()
            local curZone = self.DetectCurrentCanonicalZone and self:DetectCurrentCanonicalZone() or "DESHAAN"
            local zones = self:GetSortedZonesList()
            local defaultEntry = nil
            for _, z in ipairs(zones) do
                local entry = self.bpZoneComboBox:CreateItemEntry(z.zoneDisplay, function(_, _, sel)
                    self._bpSelectedZone = sel.zoneUpper
                    PopulateBpTradersForZone(sel.zoneUpper)
                end)
                entry.zoneUpper = z.zone
                self.bpZoneComboBox:AddItem(entry)
                if not defaultEntry or z.zone == curZone or (not curZone and z.zone == "DESHAAN") then
                    defaultEntry = entry
                end
            end
            if defaultEntry then
                self.bpZoneComboBox:SelectItem(defaultEntry)
                self._bpSelectedZone = defaultEntry.zoneUpper
                PopulateBpTradersForZone(defaultEntry.zoneUpper)
            end
        end
    end

    -- Row 2 Container (y = 40..68, clean 8px gap below Row 1 dropdowns): Navigator & Plan Controls
    local bpRow2 = wm:CreateControl("$(parent)_BpRow2", bidPlanBar, CT_CONTROL)
    bpRow2:SetAnchor(TOPLEFT, bidPlanBar, TOPLEFT, 0, 40)
    bpRow2:SetAnchor(TOPRIGHT, bidPlanBar, TOPRIGHT, 0, 40)
    bpRow2:SetHeight(28)

    local bpNavBtn = wm:CreateControl("$(parent)_BpNavBtn", bpRow2, CT_BUTTON)
    bpNavBtn:SetAnchor(LEFT, bpRow2, LEFT, 0, 0)
    bpNavBtn:SetDimensions(120, 24)
    bpNavBtn:SetFont("ZoFontGameBold")
    bpNavBtn:SetText("Navigator >>")
    self:StyleTactileButton(bpNavBtn, {
        normalBg = { 0.05, 0.20, 0.13, 0.96 },
        hoverBg = { 0.08, 0.30, 0.19, 1.0 },
        normalEdge = { 0.25, 0.95, 0.55, 0.95 },
        hoverEdge = { 0.45, 1.0, 0.75, 1.0 },
        normalTextColor = { 0.45, 1.0, 0.72, 1 },
        hoverTextColor = { 1, 1, 1, 1 },
        tooltipTitle = "Enable 3D Bid Navigator",
        tooltipText = "Left-click: Launch Wayfinder HUD in Bid Trail mode & port to Stop #1.\nRight-click: Launch Wayfinder HUD without porting immediately.",
    })
    bpNavBtn:SetHandler("OnClicked", function()
        if self.EnableBidNavigator then self:EnableBidNavigator(true) end
    end)
    bpNavBtn:SetHandler("OnMouseUp", function(_, button, upInside)
        if button == 2 and upInside and self.EnableBidNavigator then
            self:EnableBidNavigator(false)
        end
    end)
    self.bpNavBtn = bpNavBtn

    local bpLoadFissalBtn = wm:CreateControl("$(parent)_BpLoadFissalBtn", bpRow2, CT_BUTTON)
    bpLoadFissalBtn:SetAnchor(LEFT, bpNavBtn, RIGHT, 5, 0)
    bpLoadFissalBtn:SetDimensions(96, 24)
    bpLoadFissalBtn:SetFont("ZoFontGameSmall")
    bpLoadFissalBtn:SetText("Fissal Plan")
    self:StyleTactileButton(bpLoadFissalBtn, {
        normalBg = { 0.04, 0.13, 0.16, 0.94 },
        hoverBg = { 0.07, 0.22, 0.26, 1.0 },
        normalEdge = { 0.0, 0.82, 0.88, 0.88 },
        hoverEdge = { 0.28, 1.0, 1.0, 1.0 },
        normalTextColor = { 0.35, 1.0, 0.95, 1 },
        hoverTextColor = { 1, 1, 1, 1 },
        tooltipTitle = "Load Fissal's Synced Bid Set",
        tooltipText = "Load the weekly Bid Set synced by Fissal into FissalRelay_BidPlan.lua.",
    })
    bpLoadFissalBtn:SetHandler("OnClicked", function()
        if self.LoadFissalBidPlan then
            self:LoadFissalBidPlan(true, false)
            self:UpdateBidsUI()
        end
    end)

    local bpImportBtn = wm:CreateControl("$(parent)_BpImportBtn", bpRow2, CT_BUTTON)
    bpImportBtn:SetAnchor(LEFT, bpLoadFissalBtn, RIGHT, 5, 0)
    bpImportBtn:SetDimensions(58, 24)
    bpImportBtn:SetFont("ZoFontGameSmall")
    bpImportBtn:SetText("Import")
    self:StyleTactileButton(bpImportBtn, {
        normalBg = { 0.13, 0.10, 0.04, 0.92 },
        hoverBg = { 0.22, 0.16, 0.06, 0.98 },
        normalEdge = { 0.82, 0.62, 0.18, 0.82 },
        hoverEdge = { 1.0, 0.85, 0.28, 1.0 },
        normalTextColor = { 1.0, 0.86, 0.42, 1 },
        hoverTextColor = { 1, 1, 1, 1 },
        tooltipTitle = "Paste / Quick-Import Bid Set",
        tooltipText = "Paste a Markdown bid table, FBP1 string, or pipe list directly into the planner without reloading UI.",
    })
    bpImportBtn:SetHandler("OnClicked", function()
        if self.ShowBidPlanImportModal then self:ShowBidPlanImportModal() end
    end)

    local bpTemplatesBtn = wm:CreateControl("$(parent)_BpTemplatesBtn", bpRow2, CT_BUTTON)
    bpTemplatesBtn:SetAnchor(LEFT, bpImportBtn, RIGHT, 5, 0)
    bpTemplatesBtn:SetDimensions(122, 24)
    bpTemplatesBtn:SetFont("ZoFontGameBold")
    bpTemplatesBtn:SetText("Templates / MD")
    self:StyleTactileButton(bpTemplatesBtn, {
        normalBg = { 0.11, 0.07, 0.18, 0.94 },
        hoverBg = { 0.18, 0.11, 0.30, 1.0 },
        normalEdge = { 0.72, 0.45, 0.95, 0.88 },
        hoverEdge = { 0.88, 0.65, 1.0, 1.0 },
        normalTextColor = { 0.86, 0.72, 1.0, 1 },
        hoverTextColor = { 1, 1, 1, 1 },
        tooltipTitle = "Saved Bid Templates & Markdown Export",
        tooltipText = "Save your favorite bid lists permanently across Tuesday resets, load/append saved templates, and copy clean Discord Markdown or FBP1 codes to discuss with Fissal!",
    })
    bpTemplatesBtn:SetHandler("OnClicked", function()
        if self.ShowBidTemplatesModal then self:ShowBidTemplatesModal("markdown") end
    end)
    self.bpTemplatesBtn = bpTemplatesBtn

    local bpOrderBtn = wm:CreateControl("$(parent)_BpOrderBtn", bpRow2, CT_BUTTON)
    bpOrderBtn:SetAnchor(LEFT, bpTemplatesBtn, RIGHT, 5, 0)
    bpOrderBtn:SetDimensions(108, 24)
    bpOrderBtn:SetFont("ZoFontGameSmall")
    bpOrderBtn:SetText("Order: Hub Prio")
    self:StyleTactileButton(bpOrderBtn, {
        normalBg = { 0.08, 0.08, 0.12, 0.90 },
        hoverBg = { 0.14, 0.16, 0.22, 0.98 },
        normalEdge = { 0.42, 0.45, 0.55, 0.78 },
        hoverEdge = { 0.0, 0.88, 0.88, 1.0 },
        tooltipTitle = "Route Ordering Mode",
        tooltipText = "Cycle between Hub Priority (visits cities in War-Room Stop #1..N priority order with strict intra-hub priority), Strict Priority (exact #1..N stop order), and By Guild (Post -> Caravan -> Dealers).",
    })
    bpOrderBtn:SetHandler("OnClicked", function()
        local bt = self.EnsureBidTrailState and self:EnsureBidTrailState() or nil
        if bt then
            local cur = bt.routeOrder or "hub_priority"
            if cur == "zone" or cur == "hub_priority" then
                bt.routeOrder = "strict_priority"
            elseif cur == "strict_priority" then
                bt.routeOrder = "guild"
            else
                bt.routeOrder = "hub_priority"
            end
            self.bidPlanRouteOrder = bt.routeOrder
            self:UpdateBidsUI()
            if self.UpdateWayfinderHUD then self:UpdateWayfinderHUD(true) end
        end
    end)
    self.bpOrderBtn = bpOrderBtn

    local bpModeBtn = wm:CreateControl("$(parent)_BpModeBtn", bpRow2, CT_BUTTON)
    bpModeBtn:SetAnchor(LEFT, bpOrderBtn, RIGHT, 5, 0)
    bpModeBtn:SetDimensions(104, 24)
    bpModeBtn:SetFont("ZoFontGameSmall")
    bpModeBtn:SetText("Bid: AUTO")
    self:StyleTactileButton(bpModeBtn, {
        normalBg = { 0.04, 0.14, 0.16, 0.92 },
        hoverBg = { 0.08, 0.24, 0.26, 0.98 },
        normalEdge = { 0.0, 0.85, 0.90, 0.88 },
        hoverEdge = { 0.30, 1.0, 1.0, 1.0 },
        tooltipTitle = "Bid Mode: AUTO / 1-Click / Dry-Run (0g)",
        tooltipText = "Cycle between AUTO (clicking 'Bid on Trader' submits matched planned bid automatically; pauses on existing bids or alerts), 1-Click (pre-fills Guild & Gold and waits for click), and Dry-Run (0g practice).",
    })
    bpModeBtn:SetHandler("OnClicked", function()
        if self.CycleBidTrailMode then
            self:CycleBidTrailMode()
        end
    end)
    self.bpModeBtn = bpModeBtn

    local bpClearBtn = wm:CreateControl("$(parent)_BpClearBtn", bpRow2, CT_BUTTON)
    bpClearBtn:SetAnchor(RIGHT, bpRow2, RIGHT, 0, 0)
    bpClearBtn:SetDimensions(48, 24)
    bpClearBtn:SetFont("ZoFontGameSmall")
    bpClearBtn:SetText("Clear")
    self:StyleTactileButton(bpClearBtn, {
        normalBg = { 0.15, 0.05, 0.05, 0.90 },
        hoverBg = { 0.28, 0.08, 0.08, 0.98 },
        normalEdge = { 0.65, 0.22, 0.22, 0.80 },
        hoverEdge = { 1.0, 0.35, 0.35, 1.0 },
        normalTextColor = { 1.0, 0.60, 0.60, 1 },
        hoverTextColor = { 1, 1, 1, 1 },
        tooltipTitle = "Clear Bid Plan",
        tooltipText = "Remove all entries from the active Bid Planner list.",
    })
    bpClearBtn:SetHandler("OnClicked", function()
        if self.ClearBidPlanEntries then self:ClearBidPlanEntries() end
    end)

    local bpResetBtn = wm:CreateControl("$(parent)_BpResetBtn", bpRow2, CT_BUTTON)
    bpResetBtn:SetAnchor(RIGHT, bpClearBtn, LEFT, -5, 0)
    bpResetBtn:SetDimensions(54, 24)
    bpResetBtn:SetFont("ZoFontGameSmall")
    bpResetBtn:SetText("Reset")
    self:StyleTactileButton(bpResetBtn, {
        normalBg = { 0.12, 0.09, 0.04, 0.90 },
        hoverBg = { 0.22, 0.14, 0.06, 0.98 },
        normalEdge = { 0.68, 0.45, 0.16, 0.78 },
        hoverEdge = { 1.0, 0.75, 0.25, 1.0 },
        normalTextColor = { 1.0, 0.82, 0.45, 1 },
        hoverTextColor = { 1, 1, 1, 1 },
        tooltipTitle = "Reset Bid Checkmarks",
        tooltipText = "Reset Dry-Run / manual placed checkmarks (confirmed live ESO bids remain checked).",
    })
    bpResetBtn:SetHandler("OnClicked", function()
        if self.ResetBidPlanProgress then self:ResetBidPlanProgress() end
    end)

    local bpZoneNavBtn = wm:CreateControl("$(parent)_BpZoneNavBtn", bpRow2, CT_BUTTON)
    bpZoneNavBtn:SetAnchor(RIGHT, bpResetBtn, LEFT, -5, 0)
    bpZoneNavBtn:SetDimensions(94, 24)
    bpZoneNavBtn:SetFont("ZoFontGameSmall")
    bpZoneNavBtn:SetText("Zone Traders")
    self:StyleTactileButton(bpZoneNavBtn, {
        normalBg = { 0.04, 0.12, 0.16, 0.92 },
        hoverBg = { 0.07, 0.22, 0.26, 0.98 },
        normalEdge = { 0.0, 0.78, 0.86, 0.82 },
        hoverEdge = { 0.25, 1.0, 1.0, 1.0 },
        normalTextColor = { 0.35, 1.0, 0.95, 1 },
        hoverTextColor = { 1, 1, 1, 1 },
        tooltipTitle = "Current-Zone Traders Quick-Nav",
        tooltipText = "Navigate to Town, Overland, or Outlaw traders in your current zone.",
    })
    bpZoneNavBtn:SetHandler("OnClicked", function(ctrl)
        if self.ShowZoneTradersMenu then self:ShowZoneTradersMenu(ctrl) end
    end)

    -- 4. Financial & Recon Telemetry Ribbon + 4px Brass Sweep Progress Bar
    local ribbon = wm:CreateControl("$(parent)_Ribbon", card, CT_BACKDROP)
    ribbon:SetAnchor(TOPLEFT, card, TOPLEFT, 10, 64)
    ribbon:SetAnchor(TOPRIGHT, card, TOPRIGHT, -10, 64)
    ribbon:SetHeight(32)
    ribbon:SetCenterColor(0.08, 0.07, 0.05, 0.80)
    ribbon:SetEdgeColor(0.40, 0.30, 0.15, 0.50)
    ribbon:SetEdgeTexture("", 8, 1, 0)
    self.bidsRibbon = ribbon
    self.bidsCard = card

    local ribLbl = wm:CreateControl("$(parent)_RibLbl", ribbon, CT_LABEL)
    ribLbl:SetAnchor(TOPLEFT, ribbon, TOPLEFT, 8, 5)
    ribLbl:SetAnchor(TOPRIGHT, ribbon, TOPRIGHT, -8, 5)
    ribLbl:SetHeight(20)
    ribLbl:SetMaxLineCount(1)
    ribLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    ribLbl:SetFont("ZoFontGameSmall")
    ribLbl:SetText("Bids: --  |  Committed: --  |  Won: --  |  Refunded: --")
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
    local headerY = 98
    local colHeader = wm:CreateControl("$(parent)_Header", card, CT_BACKDROP)
    colHeader:SetAnchor(TOPLEFT, card, TOPLEFT, 10, headerY)
    colHeader:SetAnchor(TOPRIGHT, card, TOPRIGHT, -26, headerY)
    colHeader:SetHeight(24)
    colHeader:SetCenterColor(0.10, 0.10, 0.14, 0.95)
    colHeader:SetEdgeColor(0.25, 0.20, 0.15, 0.65)
    colHeader:SetEdgeTexture("", 8, 1, 0)
    self.bidsColHeader = colHeader

    local function MakeSortHeader(name, anchorCtrl, anchorPoint, toPoint, x, width, text, sortKey)
        local btn = wm:CreateControl("$(parent)_" .. name, colHeader, CT_BUTTON)
        btn:SetAnchor(anchorPoint, anchorCtrl, toPoint, x, 0)
        btn:SetDimensions(width, 22)
        btn:SetFont("ZoFontGameBold")
        btn:SetHorizontalAlignment(TEXT_ALIGN_LEFT)
        btn:SetVerticalAlignment(TEXT_ALIGN_CENTER)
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
            elseif self.bidsSubView == "bidplan" then
                if self.CollectBidTrailData then self:CollectBidTrailData() end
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

    self.bidsH1 = MakeSortHeader("H1", colHeader, LEFT, LEFT, 8, 140, "GUILD ^", "guild")
    self.bidsH2 = MakeSortHeader("H2", self.bidsH1, LEFT, RIGHT, 8, 236, "KIOSK TRADER & LOCATION", "kiosk")
    self.bidsH3 = MakeSortHeader("H3", self.bidsH2, LEFT, RIGHT, 8, 120, "BIDDER", "bidder")
    self.bidsH4 = MakeSortHeader("H4", self.bidsH3, LEFT, RIGHT, 8, 150, "AMOUNT", "amount")
    self.bidsH5 = MakeSortHeader("H5", self.bidsH4, LEFT, RIGHT, 8, 120, "STATUS", "status")
    self.bidsH6 = MakeSortHeader("H6", self.bidsH5, LEFT, RIGHT, 2, 66, "DATE / AGE", "timestamp")

    local h7Del = wm:CreateControl("$(parent)_H7Del", colHeader, CT_LABEL)
    h7Del:SetAnchor(RIGHT, colHeader, RIGHT, -4, 0)
    h7Del:SetDimensions(28, 22)
    h7Del:SetFont("ZoFontGameBold")
    h7Del:SetHorizontalAlignment(TEXT_ALIGN_RIGHT)
    h7Del:SetVerticalAlignment(TEXT_ALIGN_CENTER)
    h7Del:SetColor(0.8, 0.75, 0.65, 1)
    h7Del:SetText("DEL")
    h7Del:SetHidden(true)
    self.bidsH7Del = h7Del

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
            col1:SetMaxLineCount(1)
            col1:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
            row.col1 = col1

            local col2 = wm:CreateControl("$(parent)_Col2", row, CT_LABEL)
            col2:SetAnchor(LEFT, col1, RIGHT, 8, 0)
            col2:SetDimensions(236, 20)
            col2:SetFont("ZoFontGameSmall")
            col2:SetVerticalAlignment(TEXT_ALIGN_CENTER)
            col2:SetMaxLineCount(1)
            col2:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
            row.col2 = col2

            local col3 = wm:CreateControl("$(parent)_Col3", row, CT_LABEL)
            col3:SetAnchor(LEFT, col2, RIGHT, 8, 0)
            col3:SetDimensions(120, 20)
            col3:SetFont("ZoFontGameSmall")
            col3:SetVerticalAlignment(TEXT_ALIGN_CENTER)
            col3:SetMaxLineCount(1)
            col3:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
            row.col3 = col3

            local col4 = wm:CreateControl("$(parent)_Col4", row, CT_LABEL)
            col4:SetAnchor(LEFT, col3, RIGHT, 8, 0)
            col4:SetDimensions(150, 20)
            col4:SetFont("ZoFontGameBold")
            col4:SetVerticalAlignment(TEXT_ALIGN_CENTER)
            col4:SetMaxLineCount(1)
            col4:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
            row.col4 = col4

            local col5 = wm:CreateControl("$(parent)_Col5", row, CT_LABEL)
            col5:SetAnchor(LEFT, col4, RIGHT, 8, 0)
            col5:SetDimensions(120, 20)
            col5:SetFont("ZoFontGameSmall")
            col5:SetVerticalAlignment(TEXT_ALIGN_CENTER)
            col5:SetMaxLineCount(1)
            col5:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
            row.col5 = col5

            local col6 = wm:CreateControl("$(parent)_Col6", row, CT_LABEL)
            col6:SetAnchor(LEFT, col5, RIGHT, 8, 0)
            col6:SetAnchor(RIGHT, row, RIGHT, -8, 0)
            col6:SetHeight(20)
            col6:SetFont("ZoFontGameSmall")
            col6:SetVerticalAlignment(TEXT_ALIGN_CENTER)
            col6:SetMaxLineCount(1)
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
                tooltipTitle = function()
                    local bp = row.bidPlanData
                    if bp then
                        return string.format("Port -> %s (%s)", bp.city or "Hub", bp.zoneDisplay or bp.zone or "?")
                    end
                    local h = row.speedrunData
                    return h and string.format("Port -> %s (%s)", h.city or "Hub", h.zone or "?") or "Speedrun Teleport"
                end,
                tooltipText = function()
                    local item = row.bidPlanData or row.speedrunData
                    if not item or not item.teleport then return "Click to teleport to this hub." end
                    local tp = item.teleport
                    local costStr = (tp.cost and tp.cost > 0) and (ZO_LocalizeDecimalNumber(tp.cost) .. "g") or "Free (0g)"
                    return string.format("Route: %s [%s]\n%s\n\nLeft-click: Teleport immediately\nRight-click: Choose alternate route",
                        tp.label or "None", costStr, tp.hint or "")
                end,
            })
            srPortBtn:SetHidden(true)
            srPortBtn:SetHandler("OnClicked", function()
                if row.bidPlanData and self.PortToBidStop then
                    self:PortToBidStop(row.bidPlanData)
                elseif row.speedrunData and self.ExecuteHubTeleport then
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
                tooltipTitle = function()
                    if row.bidPlanData then
                        return row.bidPlanData.isPlaced and "Uncheck Bid Stop" or "Mark Bid Stop Placed"
                    end
                    local h = row.speedrunData
                    return (h and h.checked) and "Re-open Speedrun Stop" or "Check Off Speedrun Stop"
                end,
                tooltipText = function()
                    if row.bidPlanData then
                        return "Toggle placed state for this planned bid stop (right-click row to remove or pick alternate port)."
                    end
                    local h = row.speedrunData
                    if h and h.checked then
                        return "Uncheck this hub to put it back in your active speedrun queue."
                    end
                    return "Mark this hub checked off for the current trade week."
                end,
            })
            srCheckBtn:SetHidden(true)
            srCheckBtn:SetHandler("OnClicked", function()
                if row.bidPlanData and self.ToggleBidStopPlaced then
                    self:ToggleBidStopPlaced(row.bidPlanData.key)
                elseif row.speedrunData and self.ToggleHubChecked then
                    self:ToggleHubChecked(row.speedrunData.hubKey)
                end
            end)
            row.srCheckBtn = srCheckBtn

            local bpDelBtn = wm:CreateControl("$(parent)_BpDelBtn", row, CT_BUTTON)
            bpDelBtn:SetAnchor(RIGHT, row, RIGHT, -4, 0)
            bpDelBtn:SetDimensions(22, 22)
            bpDelBtn:SetFont("ZoFontGameBold")
            bpDelBtn:SetText("X")
            self:StyleTactileButton(bpDelBtn, {
                normalBg = { 0.14, 0.05, 0.05, 0.90 },
                hoverBg = { 0.28, 0.08, 0.08, 0.98 },
                normalEdge = { 0.55, 0.20, 0.20, 0.75 },
                hoverEdge = { 1.0, 0.35, 0.35, 1.0 },
                normalTextColor = { 1.0, 0.55, 0.55, 1 },
                hoverTextColor = { 1, 1, 1, 1 },
                tooltipTitle = "Remove Planned Bid",
                tooltipText = "Delete this bid stop from your Bid Planner list.",
            })
            bpDelBtn:SetHidden(true)
            bpDelBtn:SetHandler("OnClicked", function()
                if row.bidPlanData and self.RemoveBidPlanEntry then
                    self:RemoveBidPlanEntry(row.bidPlanData.key)
                end
            end)
            row.bpDelBtn = bpDelBtn

            local function AddPinPortMenuItems(hubKey, cityLabel, methods)
                if not hubKey or hubKey == "" or not self.PinPreferredHubPort then return end
                local cityDisp = cityLabel or "Hub"
                local pinnedAdded = 0
                for mIdx = 1, #(methods or {}) do
                    local m = methods[mIdx]
                    if m and (m.kind == "house_out" or m.kind == "wayshrine") and pinnedAdded < 4 then
                        pinnedAdded = pinnedAdded + 1
                        local routeName = m.shortLabel or m.name or m.displayName or "Route"
                        AddMenuItem("|cFFD700* Pin as Preferred Port for " .. cityDisp .. ":|r " .. routeName, function()
                            self:PinPreferredHubPort(hubKey, m, cityDisp)
                        end)
                    end
                end
                if self.savedVars and self.savedVars.preferredHubPorts and self.savedVars.preferredHubPorts[hubKey] and self.ClearPreferredHubPort then
                    AddMenuItem("|cCCCCCCx Clear Pinned Port for " .. cityDisp .. "|r", function()
                        self:ClearPreferredHubPort(hubKey, cityDisp)
                    end)
                end
            end

            local function ShowRowContextMenu(control)
                if not ClearMenu or not AddMenuItem or not ShowMenu then return end
                if control.bidPlanData then
                    local bp = control.bidPlanData
                    ClearMenu()
                    local methods = bp.altMethods or {}
                    for mIdx = 1, #methods do
                        local m = methods[mIdx]
                        local costTxt = (m.cost and m.cost > 0) and (" (" .. ZO_LocalizeDecimalNumber(m.cost) .. "g)") or " (Free)"
                        AddMenuItem("Port -> " .. (bp.city or "Hub") .. ": " .. (m.label or m.shortLabel or m.name or "Route") .. costTxt, function()
                            if self.PortToBidStop then self:PortToBidStop(bp, m) end
                        end)
                    end
                    AddPinPortMenuItems(bp.hubKey, bp.city, methods)
                    AddMenuItem(bp.isPlaced and "Uncheck Placed Status" or "Mark Bid Stop Placed OK", function()
                        if self.ToggleBidStopPlaced then self:ToggleBidStopPlaced(bp.key) end
                    end)
                    AddMenuItem("|cFF5555Remove from Bid Plan|r", function()
                        if self.RemoveBidPlanEntry then self:RemoveBidPlanEntry(bp.key) end
                    end)
                    ShowMenu(control)
                elseif control.speedrunData then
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
                    else
                        AddPinPortMenuItems(h.hubKey, h.city, methods)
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
                    else
                        AddPinPortMenuItems(hKey, rData.city, methods)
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
                    InformationTooltip:AddLine(string.format("- Guild: |cFFFFFF%s|r", b.guildName), "ZoFontGameSmall")
                    InformationTooltip:AddLine(string.format("- Bid Amount: |cFFD700%s gold|r", ZO_LocalizeDecimalNumber(b.amount)), "ZoFontGameSmall")
                    InformationTooltip:AddLine(string.format("- Bidder: |cFFFFFF%s|r", b.bidder), "ZoFontGameSmall")
                    InformationTooltip:AddLine(string.format("- Status: |c%s%s|r", b.statusColor or "FFFFFF", b.statusText or "Pending"), "ZoFontGameSmall")
                    if b.refundTime and b.refundTime > 0 and b.refundTime < math.huge then
                        local refAgo = ZO_FormatDurationAgo(math.max(0, GetTimeStamp() - b.refundTime))
                        InformationTooltip:AddLine(string.format("- Refunded: |c888888%s ago|r", refAgo), "ZoFontGameSmall")
                    end
                    InformationTooltip:AddLine(string.format("- Timestamp: |c888888%s|r", FormatTimestampESO(b.timestamp)), "ZoFontGameSmall")
                elseif control.reconData then
                    local rData = control.reconData
                    InitializeTooltip(InformationTooltip, control, RIGHT, 5, 0)
                    InformationTooltip:AddLine(string.format("|c00FFCC%s|r", rData.trader or "Trader"), "ZoFontGameBold")
                    InformationTooltip:AddLine(string.format("- Location: |cFFFFFF%s, %s|r", rData.city or "?", rData.zone or "?"), "ZoFontGameSmall")
                    InformationTooltip:AddLine(string.format("- Controlling Guild: |cFFD700%s|r", rData.guildName or "Unverified"), "ZoFontGameSmall")
                    if rData.priorGuildName and rData.priorGuildName ~= "" then
                        InformationTooltip:AddLine(string.format("- Prior-Week Holder: |cCCCCCC%s|r", rData.priorGuildName), "ZoFontGameSmall")
                    end
                    if rData.postFlipRec then
                        local pf = rData.postFlipRec
                        if pf.firstVacantAt and pf.firstVacantAt > 0 then
                            InformationTooltip:AddLine(string.format("- Post-Flip Confirmed Empty: |c59E08A%s|r (%s)",
                                FormatTimestampESO(pf.firstVacantAt), pf.vacantSource or "Recon"), "ZoFontGameSmall")
                        end
                        if pf.status == "claimed" then
                            local durStr = (self.FormatVacancyDurationShort and self.FormatVacancyDurationShort(pf.vacancyDurationSec)) or "later"
                            InformationTooltip:AddLine(string.format("- Claimed Post-Flip By: |cFF9900%s|r (after %s open)",
                                pf.claimedByGuildName or rData.guildName or "Guild", durStr), "ZoFontGameSmall")
                            local dispNote = (pf.displacedFromTrader and pf.displacedFromTrader ~= "")
                                and string.format(" - displaced from %s (%s)", pf.displacedFromTrader, pf.displacedFromCity or "?")
                                or ""
                            InformationTooltip:AddLine("|cFFAA33- Intel: Confirms claiming guild LOST their Tuesday auction bids" .. dispNote .. "!|r", "ZoFontGameSmall")
                        end
                    end
                    InformationTooltip:AddLine(string.format("- Source: |c59E08A%s|r", rData.source or "Directory"), "ZoFontGameSmall")
                    if rData.notes and rData.notes ~= "" then
                        InformationTooltip:AddLine(string.format("- Notes: |cCCCCCC%s|r", rData.notes), "ZoFontGameSmall")
                    end
                    if rData.timestamp and rData.timestamp > 0 then
                        InformationTooltip:AddLine(string.format("- Scouted: |c888888%s|r", FormatTimestampESO(rData.timestamp)), "ZoFontGameSmall")
                    else
                        InformationTooltip:AddLine("- Scouted: |c888888Unverified this week|r", "ZoFontGameSmall")
                    end
                    InformationTooltip:AddLine("- Right-click row to teleport to this hub", "ZoFontGameSmall")
                elseif control.bidPlanData then
                    local bp = control.bidPlanData
                    local reqGold = (bp.requiredBankGold ~= nil) and bp.requiredBankGold or (bp.amount or 0)
                    InitializeTooltip(InformationTooltip, control, RIGHT, 5, 0)
                    InformationTooltip:AddLine(string.format("|cFFD700#%d %s|r |c00FFCC[%s]|r", bp.routeRank or 1, bp.trader or "?", bp.guildName or "Guild"), "ZoFontGameBold")
                    InformationTooltip:AddLine(string.format("- Location: |cFFFFFF%s, %s|r%s", bp.city or "?", bp.zoneDisplay or bp.zone or "?", bp.isOutlaw and " |cFF66CC(Outlaw)|r" or ""), "ZoFontGameSmall")
                    InformationTooltip:AddLine(string.format("- Planned Bid: |cFFD700%s gold|r", ZO_LocalizeDecimalNumber(bp.amount or 0)), "ZoFontGameSmall")
                    if bp.isBidRaise and (bp.escrowedBidAmount or 0) > 0 and not bp.isPlaced then
                        InformationTooltip:AddLine(string.format("- Raise Escrow: |c00FFCC%s gold escrowed|r (need |cFFD700%s gold|r bank delta)",
                            ZO_LocalizeDecimalNumber(bp.escrowedBidAmount), ZO_LocalizeDecimalNumber(reqGold)), "ZoFontGameSmall")
                    end
                    if bp.bankGold then
                        local bColor = (bp.bankGold >= reqGold) and "59E08A" or "FF5555"
                        if bp.isBidRaise and (bp.escrowedBidAmount or 0) > 0 and not bp.isPlaced then
                            InformationTooltip:AddLine(string.format("- Guild Bank: |c%s%s gold|r (delta needed: %sg)",
                                bColor, ZO_LocalizeDecimalNumber(bp.bankGold), ZO_LocalizeDecimalNumber(reqGold)), "ZoFontGameSmall")
                        else
                            InformationTooltip:AddLine(string.format("- Guild Bank: |c%s%s gold|r", bColor, ZO_LocalizeDecimalNumber(bp.bankGold)), "ZoFontGameSmall")
                        end
                    end
                    local statusText = bp.isPlaced and ("|c59E08AOK " .. (bp.placedSource or "Placed") .. "|r")
                        or (bp.isGuildCapped and string.format("|cFF6633[!] Guild Full (%d/%d)|r", bp.guildActiveBids or 10, bp.guildMaxBids or 10))
                        or (bp.isBidRaise and "|c00FFCC^ Raise Pending|r")
                        or "|cFFD700o Pending|r"
                    InformationTooltip:AddLine(string.format("- Status: %s", statusText), "ZoFontGameSmall")
                    if type(bp.warRoomWarnings) == "table" and #bp.warRoomWarnings > 0 then
                        for _, w in ipairs(bp.warRoomWarnings) do
                            local wColor = (w.severity == "danger") and "FF66AA" or "FFBB33"
                            InformationTooltip:AddLine(string.format("- |c%s[!] %s|r", wColor, tostring(w.message or "")), "ZoFontGameSmall")
                        end
                    end
                    if bp.notes and bp.notes ~= "" then
                        InformationTooltip:AddLine(string.format("- Notes: |cCCCCCC%s|r", bp.notes), "ZoFontGameSmall")
                    end
                    if bp.teleport then
                        local costStr = (bp.teleport.cost and bp.teleport.cost > 0) and (ZO_LocalizeDecimalNumber(bp.teleport.cost) .. "g") or "Free (0g)"
                        InformationTooltip:AddLine(string.format("- Best Port: %s |cAAAAAA[%s]|r", bp.teleport.label or "None", costStr), "ZoFontGameSmall")
                    end
                    if bp.hubKey and self.GetHubPathingStatus then
                        local ps = self:GetHubPathingStatus(bp.hubKey)
                        if ps then
                            InformationTooltip:AddLine(string.format("- 3D Pathing: %s |cAAAAAA%s|r", ps.shortBadge or "", ps.detail or ""), "ZoFontGameSmall")
                        end
                    end
                    InformationTooltip:AddLine("- Right-click row for alternate ports or removal", "ZoFontGameSmall")
                elseif control.speedrunData then
                    local h = control.speedrunData
                    InitializeTooltip(InformationTooltip, control, RIGHT, 5, 0)
                    InformationTooltip:AddLine(string.format("|c00FFCC#%d %s|r |cAAAAAA(%s)|r", h.rank or 1, h.city or "?", h.zone or "?"), "ZoFontGameBold")
                    InformationTooltip:AddLine(string.format("- Candidate Stalls: |cFFFFFF%d / %d|r  (Vacant: |c59E08A%d|r, Vacated: |cFF9900%d|r, Owned: |c888888%d|r)",
                        #(h.candidates or {}), h.totalStalls or 0, h.vacantStalls or 0, h.vacatedStalls or 0, h.ownedStalls or 0), "ZoFontGameSmall")
                    for cIdx = 1, math.min(6, #(h.candidates or {})) do
                        local c = h.candidates[cIdx]
                        InformationTooltip:AddLine(string.format("  - |cFFD700%s|r (%s): |cCCCCCC%s|r",
                            c.trader or "?", c.reasonTag or "", c.reasonDetail or ""), "ZoFontGameSmall")
                    end
                    if h.teleport then
                        local costStr = (h.teleport.cost and h.teleport.cost > 0) and (ZO_LocalizeDecimalNumber(h.teleport.cost) .. "g") or "Free (0g)"
                        InformationTooltip:AddLine(string.format("- Best Port: %s |cAAAAAA[%s]|r", h.teleport.label or "None", costStr), "ZoFontGameSmall")
                        if h.teleport.hint and h.teleport.hint ~= "" then
                            InformationTooltip:AddLine(string.format("  |c59E08A%s|r", h.teleport.hint), "ZoFontGameSmall")
                        end
                    end
                    if h.hubKey and self.GetHubPathingStatus then
                        local ps = self:GetHubPathingStatus(h.hubKey)
                        if ps then
                            InformationTooltip:AddLine(string.format("- 3D Pathing: %s |cAAAAAA%s|r", ps.shortBadge or "", ps.detail or ""), "ZoFontGameSmall")
                        end
                    end
                    if h.altMethods and #h.altMethods > 1 then
                        InformationTooltip:AddLine(string.format("- %d Teleport Options (Right-click row to choose)", #h.altMethods), "ZoFontGameSmall")
                    else
                        InformationTooltip:AddLine("- Right-click row for travel & check options", "ZoFontGameSmall")
                    end
                    if h.tipNote and h.tipNote ~= "" then
                        InformationTooltip:AddLine(string.format("- |cE6C387%s|r", h.tipNote), "ZoFontGameSmall")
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

    -- 7. Footer Status Bar (bounded right-anchor before pageLbl + single-line ellipsis)
    local footerY = -8
    local pageLbl = wm:CreateControl("$(parent)_PageLbl", card, CT_LABEL)
    pageLbl:SetAnchor(BOTTOMRIGHT, card, BOTTOMRIGHT, -14, footerY)
    pageLbl:SetFont("ZoFontGameSmall")
    pageLbl:SetText("0 records")
    self.bidsPageLbl = pageLbl

    local statLbl = wm:CreateControl("$(parent)_StatLbl", card, CT_LABEL)
    statLbl:SetAnchor(BOTTOMLEFT, card, BOTTOMLEFT, 12, footerY)
    statLbl:SetAnchor(BOTTOMRIGHT, pageLbl, BOTTOMLEFT, -12, 0)
    statLbl:SetMaxLineCount(1)
    statLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    statLbl:SetFont("ZoFontGameSmall")
    statLbl:SetText("Bids Ledger: Initializing...")
    self.bidsStatLbl = statLbl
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

    if self.srModeToggleBtn and self.srModeToggleBtn.bg then
        local isRecon = (not self.IsSpeedrunReconMode) or self:IsSpeedrunReconMode()
        self.srModeToggleBtn:SetText(isRecon and "Goal: Scout" or "Goal: Open")
        self.srModeToggleBtn.isCustomActive = true
        if isRecon then
            self.srModeToggleBtn.bg:SetCenterColor(0.04, 0.17, 0.16, 0.95)
            self.srModeToggleBtn.bg:SetEdgeColor(0.0, 0.90, 0.80, 1.0)
            self.srModeToggleBtn:SetNormalFontColor(0.30, 1.0, 0.90, 1)
        else
            self.srModeToggleBtn.bg:SetCenterColor(0.20, 0.12, 0.04, 0.95)
            self.srModeToggleBtn.bg:SetEdgeColor(1.0, 0.72, 0.18, 1.0)
            self.srModeToggleBtn:SetNormalFontColor(1.0, 0.88, 0.35, 1)
        end
    end
end

function FR:UpdateHeaderArrows()
    local isBidPlan = (self.bidsSubView == "bidplan")
    local isSpeedrun = (self.bidsSubView == "speedrun")
    if self.bidsH6 and self.bidsH5 then
        self.bidsH6:ClearAnchors()
        if isBidPlan then
            self.bidsH6:SetAnchor(LEFT, self.bidsH5, RIGHT, 2, 0)
            self.bidsH6:SetDimensions(56, 22)
        elseif isSpeedrun then
            self.bidsH6:SetAnchor(LEFT, self.bidsH5, RIGHT, 2, 0)
            self.bidsH6:SetDimensions(74, 22)
        else
            self.bidsH6:SetAnchor(LEFT, self.bidsH5, RIGHT, 8, 0)
            self.bidsH6:SetDimensions(78, 22)
        end
    end
    if self.bidsH7Del then
        self.bidsH7Del:SetHidden(not isBidPlan)
    end

    if self.bidsSubView == "recon" then
        local arrow = self.reconSortAsc and " ^" or " v"
        local col = self.reconSortCol
        if self.bidsH1 then self.bidsH1:SetText("TRADER NPC" .. (col == "guild" and arrow or "")) end
        if self.bidsH2 then self.bidsH2:SetText("CITY / ZONE" .. (col == "kiosk" and arrow or "")) end
        if self.bidsH3 then self.bidsH3:SetText("STATUS" .. (col == "bidder" and arrow or "")) end
        if self.bidsH4 then self.bidsH4:SetText("CONTROLLING GUILD" .. (col == "amount" and arrow or "")) end
        if self.bidsH5 then self.bidsH5:SetText("SOURCE" .. (col == "status" and arrow or "")) end
        if self.bidsH6 then self.bidsH6:SetText("SCOUTED" .. (col == "timestamp" and arrow or "")) end
    elseif isBidPlan then
        if self.bidsH1 then self.bidsH1:SetText("#  GUILD") end
        if self.bidsH2 then self.bidsH2:SetText("TRADER & LOCATION") end
        if self.bidsH3 then self.bidsH3:SetText("BID AMOUNT") end
        if self.bidsH4 then self.bidsH4:SetText("STATUS & PORT") end
        if self.bidsH5 then self.bidsH5:SetText("TELEPORT") end
        if self.bidsH6 then self.bidsH6:SetText("DONE") end
    elseif isSpeedrun then
        if self.bidsH1 then self.bidsH1:SetText("#  HUB CITY") end
        if self.bidsH2 then self.bidsH2:SetText("ZONE & CANDIDATES") end
        if self.bidsH3 then self.bidsH3:SetText("OPENNESS SIGNAL") end
        if self.bidsH4 then self.bidsH4:SetText("BEST TELEPORT") end
        if self.bidsH5 then self.bidsH5:SetText("TELEPORT") end
        if self.bidsH6 then self.bidsH6:SetText("CHECK") end
    else
        local arrow = self.bidsSortAsc and " ^" or " v"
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

function FR:UpdateReconSweepProgressBar()
    if not self.reconProgressFill or not self.reconProgressTrack then return end
    local pct = 0
    local st = self.kioskSweepState
    local totalDir = self.reconTotalDirectoryCount or self.KIOSK_DIRECTORY_COUNT or 288

    if st and st.active then
        if st.phase == "guild_finder" then
            local totalPasses = tonumber(st.totalPasses) or 9
            if totalPasses ~= totalPasses or totalPasses == math.huge or totalPasses < 1 then totalPasses = 9 end
            local passIdx = tonumber(st.passIndex) or 1
            if passIdx ~= passIdx or passIdx == math.huge or passIdx < 1 then passIdx = 1 end
            pct = math.min(1, math.max(0.03, (passIdx / totalPasses) * 0.35))
        elseif st.phase == "guild_probe" then
            local totalProbes = tonumber(st.totalProbes) or 1
            if totalProbes ~= totalProbes or totalProbes == math.huge or totalProbes < 1 then totalProbes = 1 end
            local probeIdx = tonumber(st.probeIndex) or 0
            if probeIdx ~= probeIdx or probeIdx == math.huge or probeIdx < 0 then probeIdx = 0 end
            pct = math.min(1, 0.35 + ((probeIdx / totalProbes) * 0.65))
        else
            pct = 0.05
        end
        self.reconProgressFill:SetColor(0.95, 0.72, 0.22, 0.98)
    elseif totalDir and totalDir == totalDir and totalDir > 0 and totalDir < math.huge then
        local verifiedWk = tonumber((self.bidsSubView == "speedrun" and self.speedrunStats and self.speedrunStats.verifiedWeekCount)
            or self.reconVerifiedThisWeekCount
            or (self.GetCurrentWeekKioskCount and self:GetCurrentWeekKioskCount())
            or 0) or 0
        if verifiedWk ~= verifiedWk or verifiedWk == math.huge or verifiedWk < 0 then
            verifiedWk = 0
        end
        pct = math.max(0, math.min(1, verifiedWk / totalDir))
        self.reconProgressFill:SetColor(0.35, 0.88, 0.54, 0.92)
    end

    local trackW = math.max(0, (self.reconProgressTrack:GetWidth() or 900) - 2)
    self.reconProgressFill:SetWidth(math.floor(trackW * pct))
end

function FR:UpdateMiniHudButtonState()
    if not self.srMiniHudBtn then return end
    local isOn = (self.savedVars and self.savedVars.settings and self.savedVars.settings.showHud == true)
        and (self.wayfinderMode ~= nil and self.wayfinderMode ~= "status")
    if isOn then
        self.srMiniHudBtn:SetText("Mini HUD: ON")
        if self.UpdateTactileTheme then
            self:UpdateTactileTheme(self.srMiniHudBtn, {
                normalBg = { 0.04, 0.18, 0.13, 0.96 },
                hoverBg = { 0.07, 0.26, 0.19, 1.0 },
                normalEdge = { 0.22, 0.92, 0.58, 0.95 },
                hoverEdge = { 0.40, 1.0, 0.72, 1.0 },
                normalTextColor = { 0.42, 1.0, 0.68, 1 },
                hoverTextColor = { 1, 1, 1, 1 },
            })
        end
    else
        self.srMiniHudBtn:SetText("Mini HUD: OFF")
        if self.UpdateTactileTheme then
            self:UpdateTactileTheme(self.srMiniHudBtn, {
                normalBg = { 0.06, 0.07, 0.10, 0.90 },
                hoverBg = { 0.09, 0.14, 0.16, 0.98 },
                normalEdge = { 0.35, 0.38, 0.44, 0.75 },
                hoverEdge = { 0.30, 1.0, 0.70, 1.0 },
                normalTextColor = { 0.72, 0.76, 0.80, 1 },
                hoverTextColor = { 1, 1, 1, 1 },
            })
        end
    end
end

function FR:UpdateBidsUI()
    self:RefreshBidsGuildFilterBar()
    if self.UpdateMiniHudButtonState then self:UpdateMiniHudButtonState() end
    local isBids = (self.bidsSubView == "bids")
    local isSpeedrun = (self.bidsSubView == "speedrun")
    local isBidPlan = (self.bidsSubView == "bidplan")
    local isRecon = (not isBids and not isSpeedrun and not isBidPlan)

    if isBids then
        self:CollectBidsData()
    elseif isBidPlan then
        if self.RefreshBidPlannerDropdowns then self:RefreshBidPlannerDropdowns() end
        if self.CollectBidTrailData then self:CollectBidTrailData() end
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
    if self.bidPlanTabBtn and self.bidPlanTabBtn.bg then
        if isBidPlan then
            self.bidPlanTabBtn.isCustomActive = true
            self.bidPlanTabBtn.bg:SetCenterColor(0.20, 0.11, 0.04, 0.96)
            self.bidPlanTabBtn.bg:SetEdgeColor(1.0, 0.72, 0.18, 1.0)
            self.bidPlanTabBtn:SetNormalFontColor(1.0, 0.88, 0.35, 1)
        else
            self.bidPlanTabBtn.isCustomActive = false
            self.bidPlanTabBtn.bg:SetCenterColor(0.06, 0.06, 0.09, 0.85)
            self.bidPlanTabBtn.bg:SetEdgeColor(0.40, 0.28, 0.16, 0.60)
            self.bidPlanTabBtn:SetNormalFontColor(0.75, 0.68, 0.55, 1)
        end
    end

    -- Toggle filter/builder bars & adjust list anchors cleanly for 2-row Bid Planner builder bar
    if self.bidsFilterBar then self.bidsFilterBar:SetHidden(not isBids) end
    if self.reconFilterBar then self.reconFilterBar:SetHidden(not isRecon) end
    if self.speedrunFilterBar then self.speedrunFilterBar:SetHidden(not isSpeedrun) end
    if self.bidPlanBar then self.bidPlanBar:SetHidden(not isBidPlan) end
    if self.bidsRibbon then self.bidsRibbon:SetHidden(false) end
    if self.reconProgressTrack then self.reconProgressTrack:SetHidden(isBids or isBidPlan) end

    if self.bidsCard and self.bidsRibbon and self.bidsColHeader and self.bidsScrollList then
        local ribY = isBidPlan and 112 or 64
        local hdrY = isBidPlan and 148 or 98
        self.bidsRibbon:ClearAnchors()
        self.bidsRibbon:SetAnchor(TOPLEFT, self.bidsCard, TOPLEFT, 10, ribY)
        self.bidsRibbon:SetAnchor(TOPRIGHT, self.bidsCard, TOPRIGHT, -10, ribY)
        self.bidsColHeader:ClearAnchors()
        self.bidsColHeader:SetAnchor(TOPLEFT, self.bidsCard, TOPLEFT, 10, hdrY)
        self.bidsColHeader:SetAnchor(TOPRIGHT, self.bidsCard, TOPRIGHT, -26, hdrY)
        self.bidsScrollList:ClearAnchors()
        self.bidsScrollList:SetAnchor(TOPLEFT, self.bidsCard, TOPLEFT, 10, hdrY + 26)
        self.bidsScrollList:SetAnchor(BOTTOMRIGHT, self.bidsCard, BOTTOMRIGHT, -10, -34)
    end

    if isBidPlan then
        local bt = self.EnsureBidTrailState and self:EnsureBidTrailState() or nil
        local s = (self.savedVars and self.savedVars.settings) or {}
        if self.bpOrderBtn then
            local mode = (bt and bt.routeOrder) or "hub_priority"
            if mode == "guild" then
                self.bpOrderBtn:SetText("Order: By Guild")
            elseif mode == "strict_priority" then
                self.bpOrderBtn:SetText("Order: Strict Prio")
            else
                self.bpOrderBtn:SetText("Order: Hub Prio")
            end
        end
        if self.bpModeBtn then
            local bMode = self.GetBidTrailMode and self:GetBidTrailMode() or (s.bidTrailDryRun == true and "dryrun" or "auto")
            if bMode == "dryrun" then
                self.bpModeBtn:SetText("Dry-Run (0g)")
            elseif bMode == "confirm" then
                self.bpModeBtn:SetText("Bid: 1-Click")
            else
                self.bpModeBtn:SetText("Bid: AUTO")
            end
        end
    end

    -- Financial, Recon, Speedrun & Bid Planner Telemetry calculation
    if self.bidsRibbonLbl then
        if isBidPlan then
            local stats = self.bidTrailStats or { total = 0, placed = 0, remaining = 0, capped = 0, totalGold = 0, remainingGold = 0, byGuild = {} }
            local bt = self.EnsureBidTrailState and self:EnsureBidTrailState() or {}
            local gParts = {}
            for _, gs in pairs(stats.byGuild or {}) do
                local capBadge = gs.isCapped and string.format(" |cFF6633[FULL %d/%d]|r", gs.activeBids or 10, gs.maxBids or 10)
                    or ((gs.activeBids and gs.activeBids > 0) and string.format(" [%d/%d]", gs.activeBids, gs.maxBids or 10) or "")
                local warn = (not gs.isCapped and gs.bankGold and gs.bankGold < gs.remainingGold) and "|cFF5555!|r" or ""
                table.insert(gParts, string.format("%s: %d (%s)%s%s", gs.guildShort or "?", gs.count, self.FormatBidGoldShort and self.FormatBidGoldShort(gs.gold) or tostring(gs.gold), capBadge, warn))
            end
            table.sort(gParts)
            local guildBreak = (#gParts > 0) and ("  |  " .. table.concat(gParts, " | ")) or ""
            local capSummary = ((stats.capped or 0) > 0) and string.format(", |cFF6633%d full|r", stats.capped) or ""
            local warnSummary = ((stats.warRoomWarningCount or 0) > 0) and string.format("  |  |cFF8833[!] %d warn|r", stats.warRoomWarningCount) or ""
            self.bidsRibbonLbl:SetText(string.format(
                "|cFFD700%s:|r |cFFFFFF%d|r stops (|c59E08A%d placed|r, |cFFD700%d left|r%s)  |  Total: |cFFD700%sg|r%s%s",
                bt.planLabel or "Bid Plan", stats.total or 0, stats.placed or 0, stats.remaining or 0, capSummary,
                ZO_LocalizeDecimalNumber(stats.totalGold or 0), guildBreak, warnSummary
            ))
        elseif isBids then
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
                "|cE6C387%s:|r |cFFFFFF%d|r bids  |  Committed: |cFFD700%sg|r  |  Won: |c59E08A%s|r  |  Refunded: |c888888%sg|r",
                roundLabel, totalBids, ZO_LocalizeDecimalNumber(totalCommitted), wonSummary, ZO_LocalizeDecimalNumber(totalRefunded)
            ))
        elseif isSpeedrun then
            local isRecon = (not self.IsSpeedrunReconMode) or self:IsSpeedrunReconMode()
            local stats = self.speedrunStats or {}
            local verifiedWk = stats.verifiedWeekCount or 0
            local vacantCnt = stats.vacantTotal or 0
            local claimedCnt = stats.claimedVacancyTotal or 0
            local totalEmpty = stats.postFlipTotalLogged or (vacantCnt + claimedCnt)
            local vacatedCnt = stats.vacatedTotal or 0
            local totalDir = self.reconTotalDirectoryCount or self.KIOSK_DIRECTORY_COUNT or 288

            if isRecon then
                self.bidsRibbonLbl:SetText(string.format(
                    "|c00FFCCData Recon:|r Verified: |c59E08A%d/%d|r  |  Post-Flip Empty: |c59E08A%d|r (|cFFD700%d open|r, |cFF9900%d claimed|r)  |  Vacated: |cFFD700%d|r  |  Unscouted Stops: |cFFFFFF%d|r",
                    verifiedWk, totalDir, totalEmpty, vacantCnt, claimedCnt, vacatedCnt, stats.hubCount or 0
                ))
            else
                local missingGuilds = (self.GetMissingKioskGuilds and self:GetMissingKioskGuilds()) or {}
                local missStr = "|cFFD700Open Hunt|r"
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
                self.bidsRibbonLbl:SetText(string.format(
                    "|cFF9900Flip Speedrun:|r %s  |  Scan: |c00FFCC%d/%d|r  |  Vacant: |c59E08A%d|r  |  Vacated: |cFFD700%d|r  |  Stops: |cFFFFFF%d|r",
                    missStr, verifiedWk, totalDir, vacantCnt, vacatedCnt, stats.hubCount or 0
                ))
            end

            self:UpdateReconSweepProgressBar()
        else
            local verifiedWk = self.reconVerifiedThisWeekCount or 0
            local vacantCnt = self.reconVacantCount or 0
            local pfTotal = self.reconPostFlipTotalCount or vacantCnt
            local pfClaimed = self.reconPostFlipClaimedCount or 0
            local unverifiedCnt = self.reconUnverifiedCount or 0
            local totalDir = self.reconTotalDirectoryCount or self.KIOSK_DIRECTORY_COUNT or 288
            self.bidsRibbonLbl:SetText(string.format(
                "|c00FFCCGround Recon:|r Verified: |c59E08A%d / %d|r  |  Open Now: |cFFD700%d|r  |  Post-Flip Empty: |c59E08A%d|r (|cFF9900%d Claimed|r)  |  Unverified: |c888888%d|r",
                verifiedWk, totalDir, vacantCnt, pfTotal, pfClaimed, unverifiedCnt
            ))

            self:UpdateReconSweepProgressBar()
        end
    end

    self:RenderBidsRows(false)
end

function FR:BindBidsReconRow(row, item, idx)
    local isBids = (self.bidsSubView == "bids")
    local isSpeedrun = (self.bidsSubView == "speedrun")
    local isBidPlan = (self.bidsSubView == "bidplan")
    local useActionBtns = (isSpeedrun or isBidPlan)
    row.rowIndex = idx
    row.bidData = isBids and item or nil
    row.reconData = (not isBids and not isSpeedrun and not isBidPlan) and item or nil
    row.speedrunData = isSpeedrun and item or nil
    row.bidPlanData = isBidPlan and item or nil
    row._isVacantHighlight = false
    row._isVacatedHighlight = false
    row._isCheckedDim = false

    if row.col5 then row.col5:SetHidden(useActionBtns) end
    if row.col6 then row.col6:SetHidden(useActionBtns) end
    if row.srPortBtn then row.srPortBtn:SetHidden(not useActionBtns) end
    if row.srCheckBtn then
        row.srCheckBtn:SetHidden(not useActionBtns)
        row.srCheckBtn:SetWidth(isBidPlan and 52 or 72)
    end
    if row.bpDelBtn then row.bpDelBtn:SetHidden(not isBidPlan) end

    if row.rowBg then
        if idx % 2 == 0 then
            row.rowBg:SetCenterColor(0.065, 0.062, 0.085, 0.78)
        else
            row.rowBg:SetCenterColor(0.045, 0.045, 0.065, 0.70)
        end
    end

    if isBidPlan then
        local isPlaced = (item.isPlaced == true)
        local isCapped = (not isPlaced) and (item.isGuildCapped == true)
        local reqGold = (item.requiredBankGold ~= nil) and item.requiredBankGold or (item.amount or 0)
        local lowFunds = (not isPlaced) and (not isCapped) and (item.bankGold ~= nil) and (item.bankGold < reqGold)
        local hasWarWarn = (item.hasWarRoomWarning == true)
        local warnPrefix = (hasWarWarn and item.warRoomPrimaryTag) and (item.warRoomPrimaryTag .. " ") or ""
        if row.rowBg then
            if isPlaced then
                row._isCheckedDim = true
                row.rowBg:SetCenterColor(0.03, 0.05, 0.04, 0.60)
            elseif isCapped then
                row._isCheckedDim = true
                row.rowBg:SetCenterColor(0.11, 0.06, 0.04, 0.68)
            elseif lowFunds then
                row._isVacatedHighlight = true
                row.rowBg:SetCenterColor(0.18, 0.06, 0.05, 0.78)
            elseif hasWarWarn then
                row._isVacatedHighlight = true
                row.rowBg:SetCenterColor(0.16, 0.10, 0.03, 0.78)
            end
        end

        if isPlaced then
            row.col1:SetText(string.format("|c59E08AOK #%d %s|r", item.routeRank or idx, item.guildShort or "Guild"))
        elseif isCapped then
            row.col1:SetText(string.format("|cFF6633[%d/%d] #%d %s|r", item.guildActiveBids or 10, item.guildMaxBids or 10, item.routeRank or idx, item.guildShort or "Guild"))
        else
            row.col1:SetText(string.format("|c00FFCC#%d %s|r", item.routeRank or idx, item.guildShort or "Guild"))
        end

        local outlawTag = item.isOutlaw and " |cFF66CC(Outlaw)|r" or ""
        if isPlaced then
            row.col2:SetText(string.format("|c778877%s - %s (%s)|r%s", item.trader or "?", item.city or "?", item.zoneDisplay or item.zone or "?", outlawTag))
            row.col3:SetText(string.format("|c779977%sg|r", ZO_LocalizeDecimalNumber(item.amount or 0)))
            row.col4:SetText(string.format("%s|c59E08A* %s|r", warnPrefix, item.placedSource or "Placed"))
        elseif isCapped then
            row.col2:SetText(string.format("|c887777%s - %s (%s)|r%s", item.trader or "?", item.city or "?", item.zoneDisplay or item.zone or "?", outlawTag))
            row.col3:SetText(string.format("|c887777%sg|r", ZO_LocalizeDecimalNumber(item.amount or 0)))
            row.col4:SetText(string.format("%s|cFF6633[!] Guild Full (%d/%d)|r", warnPrefix, item.guildActiveBids or 10, item.guildMaxBids or 10))
        else
            row.col2:SetText(string.format("|cFFFFFF%s|r |cAAAAAA- %s (%s)|r%s", item.trader or "?", item.city or "?", item.zoneDisplay or item.zone or "?", outlawTag))
            if item.isBidRaise and (item.escrowedBidAmount or 0) > 0 then
                row.col3:SetText(string.format("|c00FFCC^|r |cFFD700%sg|r", ZO_LocalizeDecimalNumber(item.amount or 0)))
            else
                row.col3:SetText(string.format("|cFFD700%sg|r", ZO_LocalizeDecimalNumber(item.amount or 0)))
            end
            local tp = item.teleport or {}
            local statusStr = lowFunds and "|cFF5555! Low Bank|r" or (tp.label or "|cFFD700o Pending|r")
            row.col4:SetText(warnPrefix .. statusStr)
        end

        if row.srPortBtn then
            local tp = item.teleport or {}
            local locked = isCapped or (not tp or tp.kind == "locked")
            row.srPortBtn:SetEnabled(not locked)
            row.srPortBtn:SetText(isCapped and "Full 10/10" or (locked and "No Port" or (tp.kind == "house_out" and "[Home] Port" or (tp.kind == "player" and "Port Player" or "Port Shrine"))))
            if self.UpdateTactileTheme then
                if locked then
                    self:UpdateTactileTheme(row.srPortBtn, {
                        normalBg = { 0.06, 0.06, 0.08, 0.70 }, hoverBg = { 0.08, 0.08, 0.10, 0.75 },
                        normalEdge = { 0.25, 0.25, 0.30, 0.50 }, hoverEdge = { 0.35, 0.35, 0.40, 0.60 },
                        normalTextColor = { 0.5, 0.5, 0.5, 1 }, hoverTextColor = { 0.6, 0.6, 0.6, 1 },
                    })
                else
                    self:UpdateTactileTheme(row.srPortBtn, {
                        normalBg = { 0.15, 0.11, 0.03, 0.94 }, hoverBg = { 0.24, 0.17, 0.05, 1.0 },
                        normalEdge = { 0.92, 0.68, 0.16, 0.92 }, hoverEdge = { 1.0, 0.85, 0.28, 1.0 },
                        normalTextColor = { 1.0, 0.88, 0.38, 1 }, hoverTextColor = { 1, 1, 1, 1 },
                    })
                end
            end
        end

        if row.srCheckBtn then
            row.srCheckBtn:SetText(isPlaced and "Undo" or "Done")
            if self.UpdateTactileTheme then
                if isPlaced then
                    self:UpdateTactileTheme(row.srCheckBtn, {
                        normalBg = { 0.05, 0.16, 0.10, 0.92 }, hoverBg = { 0.08, 0.24, 0.15, 1.0 },
                        normalEdge = { 0.25, 0.90, 0.50, 0.85 }, hoverEdge = { 0.45, 1.0, 0.68, 1.0 },
                        normalTextColor = { 0.45, 1.0, 0.70, 1 }, hoverTextColor = { 1, 1, 1, 1 },
                    })
                else
                    self:UpdateTactileTheme(row.srCheckBtn, {
                        normalBg = { 0.08, 0.08, 0.12, 0.90 }, hoverBg = { 0.14, 0.16, 0.22, 0.98 },
                        normalEdge = { 0.45, 0.45, 0.55, 0.75 }, hoverEdge = { 0.85, 0.70, 0.25, 1.0 },
                        normalTextColor = { 0.85, 0.85, 0.85, 1 }, hoverTextColor = { 1, 1, 1, 1 },
                    })
                end
            end
        end
    elseif isBids then
        row.col1:SetText(string.format("|c00FFCC%s|r", item.guildName or "Guild"))
        row.col2:SetText(item.kioskName or "Unknown Kiosk")
        row.col3:SetText(string.format("|cCCCCCC%s|r", item.bidder or "Staff"))
        row.col4:SetText(string.format("|cFFD700%sg|r", ZO_LocalizeDecimalNumber(item.amount or 0)))
        row.col5:SetText(string.format("|c%s* %s|r", item.statusColor or "FFFFFF", item.statusText or "Pending"))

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
            row.col1:SetText(string.format("|c666666OK #%d %s|r", item.rank or idx, item.city or "?"))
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
            row.col1:SetText(string.format("|cFFD700* %s|r", item.trader or "Trader"))
            row.col2:SetText(string.format("%s, %s", item.city or "?", item.zone or "?"))
            row.col3:SetText("|c59E08A* VACANT / OPEN|r")
            local openDetail = (item.priorGuildName and item.priorGuildName ~= "")
                and string.format("|c00FFCC(Open | Prior: %s)|r", item.priorGuildName)
                or "|c00FFCC(No Guild Claimed)|r"
            row.col4:SetText(openDetail)
            row.col5:SetText(string.format("|c00FFCC%s|r", item.source or "Recon"))
            row.col6:SetText(timeAgo)
        elseif item.isPostFlipClaimed and item.isCurrentWeek then
            row._isVacatedHighlight = true
            if row.rowBg then
                row.rowBg:SetCenterColor(0.16, 0.10, 0.03, 0.78)
            end
            local pf = item.postFlipRec
            local durTxt = (pf and pf.vacancyDurationSec and self.FormatVacancyDurationShort)
                and (" | " .. self.FormatVacancyDurationShort(pf.vacancyDurationSec) .. " open")
                or ""
            row.col1:SetText(string.format("|cFF9900[F] %s|r", item.trader or "Trader"))
            row.col2:SetText(string.format("%s, %s", item.city or "?", item.zone or "?"))
            row.col3:SetText("|cFF9900[F] CLAIMED EMPTY|r")
            row.col4:SetText(string.format("|c00FFCC%s|r |cFFAA33(Lost Bids%s)|r", item.guildName or "Guild", durTxt))
            row.col5:SetText(string.format("|cFFBB44%s|r", item.source or "Scouted"))
            row.col6:SetText(timeAgo)
        elseif item.isCurrentWeek then
            row.col1:SetText(string.format("|cFFFFFF%s|r", item.trader or "Trader"))
            row.col2:SetText(string.format("%s, %s", item.city or "?", item.zone or "?"))
            row.col3:SetText("|c59E08A* Verified (Week)|r")
            row.col4:SetText(string.format("|c00FFCC%s|r", item.guildName or "None"))
            row.col5:SetText(string.format("|c59E08A%s|r", item.source or "Scouted"))
            row.col6:SetText(timeAgo)
        elseif item.isSheetCurrentWeek then
            row.col1:SetText(string.format("|cE6C387%s|r", item.trader or "Trader"))
            row.col2:SetText(string.format("%s, %s", item.city or "?", item.zone or "?"))
            row.col3:SetText("|cFFAA33o Sheet Only|r")
            row.col4:SetText(string.format("|cCCCCCC%s|r", item.guildName or "None"))
            row.col5:SetText("|cFFAA33Spreadsheet|r")
            row.col6:SetText(timeAgo)
        elseif item.isPriorWeek then
            row.col1:SetText(string.format("|cCCCCCC%s|r", item.trader or "Trader"))
            row.col2:SetText(string.format("%s, %s", item.city or "?", item.zone or "?"))
            row.col3:SetText("|cE6C387o Prior Week|r")
            row.col4:SetText(string.format("|c888888%s|r", item.guildName or "None"))
            row.col5:SetText(string.format("|c888888%s|r", item.source or "Prior"))
            row.col6:SetText(timeAgo)
        else
            row.col1:SetText(string.format("|c777777%s|r", item.trader or "Trader"))
            row.col2:SetText(string.format("|c777777%s, %s|r", item.city or "?", item.zone or "?"))
            row.col3:SetText("|c666666o Unscavenged|r")
            row.col4:SetText("|c555555Unverified|r")
            row.col5:SetText("|c555555Directory|r")
            row.col6:SetText("--")
        end
    end
end

function FR:RenderBidsRows(keepScrollPos)
    local isBids = (self.bidsSubView == "bids")
    local isSpeedrun = (self.bidsSubView == "speedrun")
    local isBidPlan = (self.bidsSubView == "bidplan")
    local list = isBidPlan and (self.bidTrailList or {})
        or (isBids and (self.bidsList or {})
        or (isSpeedrun and (self.speedrunList or {}) or (self.reconList or {})))
    local total = #list

    if self.bidsScrollList and self.CommitBrassScrollList then
        self:CommitBrassScrollList(self.bidsScrollList, list, keepScrollPos == true)
    end

    if self.bidsPageLbl then
        self.bidsPageLbl:SetText(string.format("|cE6C387%d|r |c888888records|r", total))
    end

    if self.bidsStatLbl then
        if isBidPlan then
            local stats = self.bidTrailStats or { total = 0, placed = 0, remaining = 0, capped = 0 }
            local capNote = ((stats.capped or 0) > 0) and string.format(", %d guild-full", stats.capped) or ""
            self.bidsStatLbl:SetText(string.format("Bid Planner: %d planned (%d placed, %d remaining%s)  |  Right-click row to pin preferred port",
                stats.total or 0, stats.placed or 0, stats.remaining or 0, capNote))
        elseif isBids then
            self.bidsStatLbl:SetText(string.format("Bids Ledger: %d records  |  Mouse-wheel or drag brass scrollbar", total))
        elseif isSpeedrun then
            local stats = self.speedrunStats or {}
            self.bidsStatLbl:SetText(string.format("Flip Speedrun: %d hubs (%d candidate stalls, %d confirmed open)  |  Right-click row for alternate ports",
                total, stats.candidateTotal or 0, stats.vacantTotal or 0))
        else
            local verifiedWk = self.reconVerifiedThisWeekCount or 0
            local totalDir = self.reconTotalDirectoryCount or self.KIOSK_DIRECTORY_COUNT or 288
            local knownGuilds = self.reconKnownGuildsCount or 0
            self.bidsStatLbl:SetText(string.format("Ground Recon: %d/%d Tamriel kiosks verified this week  |  %d trading guilds indexed", verifiedWk, totalDir, knownGuilds))
        end
    end
end
