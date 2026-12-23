--[[
    FissalRelay_BidTrail.lua
    In-Game Guild Trader Bid Planner, Fissal Plan Loader, Auto-Port Chain,
    and ToS-Safe Auto-Bid / Co-Pilot Engine for Fissal Relay Prime.
    Crafted by Echo & Fissal for Fissal Relay and the Redfur Guilds.
]]--

FissalRelay = FissalRelay or {}
local FR = FissalRelay

local CANONICAL_GUILD_ALIASES = {
    ["post"]    = { guildKey = "post",    guildId = 788815, guildName = "Redfur Trading Post",    shortName = "Post" },
    ["rtp"]     = { guildKey = "post",    guildId = 788815, guildName = "Redfur Trading Post",    shortName = "Post" },
    ["caravan"] = { guildKey = "caravan", guildId = 822467, guildName = "Redfur Trading Caravan", shortName = "Caravan" },
    ["rtc"]     = { guildKey = "caravan", guildId = 822467, guildName = "Redfur Trading Caravan", shortName = "Caravan" },
    ["dealers"] = { guildKey = "dealers", guildId = 865409, guildName = "Redfur Dealers",         shortName = "Dealers" },
    ["rd"]      = { guildKey = "dealers", guildId = 865409, guildName = "Redfur Dealers",         shortName = "Dealers" },
}

FR.bidPlanGuildFilter = FR.bidPlanGuildFilter or "ALL"
FR.bidPlanRouteOrder  = FR.bidPlanRouteOrder  or "hub_priority" -- "hub_priority" (default), "strict_priority", or "guild"
FR.bidTrailList       = FR.bidTrailList       or {}
FR._bidNavigatorActive = FR._bidNavigatorActive or false
FR._liveWeeklyBidsMade = FR._liveWeeklyBidsMade or {}
FR._liveWeeklyBidsWeek = FR._liveWeeklyBidsWeek or 0

function FR:GetMaxGuildKioskBids()
    local maxB = (GetMaxKioskBids and tonumber(GetMaxKioskBids())) or MAX_GUILD_KIOSK_BIDS or 10
    if not maxB or maxB <= 0 then maxB = 10 end
    return maxB
end

function FR:GetCurrentTradeWeekBounds(ts)
    local now = ts or (GetTimeStamp and GetTimeStamp()) or 0
    if self.GetTuesdayTradeWeek then
        local ws, we = self:GetTuesdayTradeWeek(now)
        ws = tonumber(ws) or 0
        we = tonumber(we) or (ws > 0 and (ws + 604800) or 0)
        return ws, we
    end
    return 0, 0
end

local function NormalizeTimestampSec(val)
    local n = tonumber(val) or 0
    if n > 100000000000 then
        n = math.floor(n / 1000)
    end
    return n
end

function FR:ResolveManifestTargetFlipTs(manifest)
    if type(manifest) ~= "table" then return 0 end
    local tf = NormalizeTimestampSec(manifest.targetFlipTs)
    if tf > 0 then return tf end
    local ws = NormalizeTimestampSec(manifest.weekStart)
    if ws > 0 then return ws + 604800 end
    local ua = NormalizeTimestampSec(manifest.updatedAt)
    if ua > 0 and self.GetTuesdayTradeWeek then
        local _, we = self:GetTuesdayTradeWeek(ua)
        return tonumber(we) or 0
    end
    return 0
end

function FR:RecordLiveWeeklyBidsMade(guildId, count, isFloor)
    local gId = tonumber(guildId) or 0
    local cnt = tonumber(count)
    if gId <= 0 or cnt == nil or cnt < 0 then return end
    local curWeekStart = self:GetCurrentTradeWeekBounds()
    if self._liveWeeklyBidsWeek ~= curWeekStart then
        self._liveWeeklyBidsMade = {}
        self._liveWeeklyBidsWeek = curWeekStart
    end
    local prev = tonumber(self._liveWeeklyBidsMade[gId]) or 0
    if isFloor then
        self._liveWeeklyBidsMade[gId] = math.max(prev, cnt)
    else
        self._liveWeeklyBidsMade[gId] = cnt
    end
end

local function CleanStr(s)
    if not s or type(s) ~= "string" then return "" end
    return s:gsub("%^[A-Za-z]+", ""):gsub("^%s+", ""):gsub("%s+$", "")
end

local function KioskNamesMatch(a, b)
    if FR.KioskNamesMatch then
        return FR.KioskNamesMatch(a, b)
    end
    if not a or a == "" or not b or b == "" then return false end
    local ca = string.lower(CleanStr(tostring(a)))
    local cb = string.lower(CleanStr(tostring(b)))
    if ca == cb then return true end
    local ta = ca:match("^(.-)%s+in%s+.+$") or ca
    local tb = cb:match("^(.-)%s+in%s+.+$") or cb
    return ta == tb
end

local function TruncateStr(str, maxLen)
    str = tostring(str or "")
    if #str <= maxLen then return str end
    return str:sub(1, math.max(1, maxLen - 2)) .. ".."
end

local function FormatGoldShort(amt)
    local n = tonumber(amt) or 0
    if n >= 1000000 then
        local m = n / 1000000
        if math.abs(m - math.floor(m + 0.5)) < 0.005 then
            return string.format("%dM", math.floor(m + 0.5))
        end
        return string.format("%.2fM", m):gsub("0M$", "M")
    elseif n >= 1000 then
        local k = n / 1000
        if math.abs(k - math.floor(k + 0.5)) < 0.05 then
            return string.format("%dk", math.floor(k + 0.5))
        end
        return string.format("%.1fk", k)
    end
    return tostring(math.floor(n))
end
FR.FormatBidGoldShort = FormatGoldShort

function FR:ParseGoldAmount(raw)
    if type(raw) == "number" then
        local n = math.floor(raw + 0.5)
        return (n >= 100) and n or nil
    end
    local s = tostring(raw or ""):lower():gsub(",", ""):gsub("%s+", ""):gsub("gold$", ""):gsub("g$", "")
    if s == "" then return nil end
    local mult = 1
    if s:sub(-1) == "m" then
        mult = 1000000
        s = s:sub(1, -2)
    elseif s:sub(-1) == "k" then
        mult = 1000
        s = s:sub(1, -2)
    end
    local val = tonumber(s)
    if not val or val <= 0 then return nil end
    local gold = math.floor((val * mult) + 0.5)
    if gold < 100 then return nil end
    return gold
end

function FR:ResolveBidGuildInfo(rawGuild)
    local numId = tonumber(rawGuild)
    if numId and numId > 0 then
        local gName = (GetGuildName and GetGuildName(numId)) or nil
        for _, meta in pairs(CANONICAL_GUILD_ALIASES) do
            if meta.guildId == numId then
                return {
                    guildKey = meta.guildKey,
                    guildId = numId,
                    guildName = (gName and gName ~= "" and gName) or meta.guildName,
                    shortName = meta.shortName,
                }
            end
        end
        if gName and gName ~= "" then
            return { guildKey = tostring(numId), guildId = numId, guildName = gName, shortName = gName:sub(1, 9) }
        end
    end

    local lower = string.lower(CleanStr(tostring(rawGuild or "")))
    if lower ~= "" then
        if CANONICAL_GUILD_ALIASES[lower] then
            local m = CANONICAL_GUILD_ALIASES[lower]
            local liveName = (GetGuildName and GetGuildName(m.guildId)) or ""
            return {
                guildKey = m.guildKey,
                guildId = m.guildId,
                guildName = (liveName ~= "" and liveName) or m.guildName,
                shortName = m.shortName,
            }
        end
        if string.find(lower, "post", 1, true) then return self:ResolveBidGuildInfo("post") end
        if string.find(lower, "caravan", 1, true) then return self:ResolveBidGuildInfo("caravan") end
        if string.find(lower, "dealer", 1, true) then return self:ResolveBidGuildInfo("dealers") end

        if GetNumGuilds and GetGuildId and GetGuildName then
            for i = 1, GetNumGuilds() do
                local gId = GetGuildId(i)
                local gName = GetGuildName(gId) or ""
                if gName ~= "" and string.find(string.lower(gName), lower, 1, true) then
                    return {
                        guildKey = tostring(gId),
                        guildId = gId,
                        guildName = gName,
                        shortName = gName:sub(1, 9),
                    }
                end
            end
        end
    end

    -- Fallback to first guild with bid permission or Post
    if GetNumGuilds and GetGuildId then
        for i = 1, GetNumGuilds() do
            local gId = GetGuildId(i)
            if gId and gId > 0 and (not DoesPlayerHaveGuildPermission or DoesPlayerHaveGuildPermission(gId, GUILD_PERMISSION_GUILD_KIOSK_BID)) then
                return self:ResolveBidGuildInfo(gId)
            end
        end
    end
    return self:ResolveBidGuildInfo("post")
end

function FR:MakeBidStopKey(guildId, traderName)
    return tostring(tonumber(guildId) or 0) .. "|" .. string.lower(CleanStr(traderName or ""))
end

--[[ =========================================================================
     STATE MANAGEMENT & FISSAL BID PLAN LOADING
========================================================================= ]]--

local function PurgeExpiredBidEntries(bt, curWeekStart, now)
    if not bt or type(bt.entries) ~= "table" then return 0 end
    local purged = 0
    for i = #bt.entries, 1, -1 do
        local e = bt.entries[i]
        local eFlip = NormalizeTimestampSec(e and e.targetFlipTs)
        local eWeek = NormalizeTimestampSec(e and e.weekStart)
        local expired = (eFlip > 0 and now >= eFlip)
            or (curWeekStart > 0 and eWeek > 0 and eWeek ~= curWeekStart)
        if expired then
            if e and e.key and bt.placedKeys then
                bt.placedKeys[e.key] = nil
            end
            table.remove(bt.entries, i)
            purged = purged + 1
        end
    end
    return purged
end

function FR:EnsureBidTrailState()
    if not self.savedVars then return nil, 0, 0 end
    local now = GetTimeStamp and GetTimeStamp() or 0
    local curWeekStart, curWeekEnd = self:GetCurrentTradeWeekBounds(now)

    if self._liveWeeklyBidsWeek ~= curWeekStart then
        self._liveWeeklyBidsMade = {}
        self._liveWeeklyBidsWeek = curWeekStart
    end

    if not self.savedVars.bidTrail then
        self.savedVars.bidTrail = {
            weekStart = curWeekStart,
            targetFlipTs = curWeekEnd,
            entries = {},
            placedKeys = {},
            lastManifestTs = 0,
            planLabel = "Custom Bid Plan",
            routeOrder = "hub_priority",
        }
    end
    local bt = self.savedVars.bidTrail
    local planFlipTs = NormalizeTimestampSec(bt.targetFlipTs)
    local isRolledOver = (curWeekStart > 0 and bt.weekStart ~= curWeekStart)
        or (planFlipTs > 0 and now >= planFlipTs)

    if isRolledOver then
        local hadOldEntries = (type(bt.entries) == "table" and #bt.entries > 0)
        bt.weekStart = curWeekStart
        bt.targetFlipTs = curWeekEnd
        bt.entries = {}
        bt.placedKeys = {}
        bt.planLabel = "Custom Bid Plan"
        self._bidTrailTargetKey = nil
        if hadOldEntries and self.MarkSavedVarsDirty then
            self:MarkSavedVarsDirty("bid_plan_rollover_purge")
        end
    else
        if planFlipTs <= 0 and curWeekEnd > 0 then
            bt.targetFlipTs = curWeekEnd
        end
        local purged = PurgeExpiredBidEntries(bt, curWeekStart, now)
        if purged > 0 and self.MarkSavedVarsDirty then
            self:MarkSavedVarsDirty("bid_plan_expired_entries")
        end
    end

    if not bt.entries then bt.entries = {} end
    if not bt.placedKeys then bt.placedKeys = {} end
    if not bt.routeOrder or bt.routeOrder == "zone" then
        bt.routeOrder = "hub_priority"
    end
    self.bidPlanRouteOrder = bt.routeOrder

    if self.savedVars.settings then
        if self.savedVars.settings.bidTrailAutoPort == nil then
            self.savedVars.settings.bidTrailAutoPort = true
        end
        -- Honest 1-Click Co-Pilot invariant: never silently auto-submit without user click
        self.savedVars.settings.bidTrailAutoBid = false
        if self.savedVars.settings.bidTrailDryRun == nil then
            self.savedVars.settings.bidTrailDryRun = true
        end
    end

    return bt, curWeekStart, curWeekEnd
end

function FR:NormalizeBidPlanEntry(raw, idxFallback, targetFlipOverride, weekStartOverride)
    if type(raw) ~= "table" then return nil end
    local traderRaw = CleanStr(raw.trader or raw.kioskName or raw.kiosk or "")
    if traderRaw == "" then return nil end

    local resolved = self.ResolveCanonicalKiosk and self:ResolveCanonicalKiosk(traderRaw, raw.city, raw.zone) or nil
    local trader = (resolved and resolved.matchedDirectory and resolved.trader) or traderRaw
    local dirInfo = (self.KIOSK_DIRECTORY and self.KIOSK_DIRECTORY[trader]) or {}
    local city = dirInfo.city or (resolved and resolved.city) or raw.city or "Tamriel"
    local zone = string.upper(dirInfo.zone or (resolved and resolved.zone) or raw.zone or "TAMRIEL")
    local isOutlaw = (dirInfo.isOutlaw == true) or (raw.isOutlaw == true)

    local gInfo = self:ResolveBidGuildInfo(raw.guildId or raw.guildKey or raw.guildName or raw.guild)
    local amount = self:ParseGoldAmount(raw.amount or raw.bidAmount or raw.bid) or 0
    if amount < 100 then return nil end

    local curWeekStart, curWeekEnd = self:GetCurrentTradeWeekBounds()
    local entryWeekStart = NormalizeTimestampSec(weekStartOverride or raw.weekStart)
    if entryWeekStart <= 0 then entryWeekStart = curWeekStart end
    local entryTargetFlip = NormalizeTimestampSec(targetFlipOverride or raw.targetFlipTs)
    if entryTargetFlip <= 0 then entryTargetFlip = curWeekEnd end

    local key = self:MakeBidStopKey(gInfo.guildId, trader)
    return {
        key = key,
        guildKey = gInfo.guildKey,
        guildId = gInfo.guildId,
        guildName = gInfo.guildName,
        guildShort = gInfo.shortName,
        trader = trader,
        city = city,
        zone = zone,
        zoneDisplay = self.FormatZoneDisplayName and self.FormatZoneDisplayName(zone) or zone,
        hubKey = string.lower(zone) .. "|" .. string.lower(city),
        isOutlaw = isOutlaw,
        amount = amount,
        priority = tonumber(raw.priority) or idxFallback or 1,
        notes = CleanStr(raw.notes or raw.note or ""),
        source = raw.source or "manual",
        alreadyPlaced = (raw.alreadyPlaced == true),
        placedBy = CleanStr(raw.placedBy or ""),
        weekStart = entryWeekStart,
        targetFlipTs = entryTargetFlip,
    }
end

function FR:LoadFissalBidPlan(forceReload, silent, allowExpiredOverride)
    local bt, curWeekStart, curWeekEnd = self:EnsureBidTrailState()
    if not bt then return false, 0 end

    local manifest = self.ActiveBidPlan
    if type(manifest) ~= "table" or type(manifest.entries) ~= "table" or #manifest.entries == 0 then
        if not silent then
            self.PrintChat("|cFFAA00No server-synced Fissal Bid Plan is loaded in FissalRelay_BidPlan.lua yet.|r Ask Fissal for a bid set or add stops in the Bid Planner.")
        end
        return false, 0
    end

    local now = GetTimeStamp and GetTimeStamp() or 0
    local manifestFlipTs = self:ResolveManifestTargetFlipTs(manifest)
    local isExpiredManifest = (manifestFlipTs > 0 and now >= manifestFlipTs)
    if isExpiredManifest and not allowExpiredOverride then
        local staleAge = (ZO_FormatDurationAgo and ZO_FormatDurationAgo(math.max(0, now - manifestFlipTs))) or "past reset"
        if silent then
            -- Never silently auto-import an expired prior-reset manifest on login or /reloadui!
            return false, 0
        end
        if self.ShowConfirmModal then
            self:ShowConfirmModal({
                title = "EXPIRED BID PLAN WARNING",
                titleColor = { 1.0, 0.35, 0.25 },
                subtitle = CleanStr(manifest.label or "Fissal Weekly Bid Set"),
                body = string.format("The bid plan on disk (FissalRelay_BidPlan.lua) targeted a Tuesday auction horn that passed |cFFD700%s|r ago.\n\nLoading prior-week bids risks placing outdated gold amounts on the wrong kiosks.", staleAge),
                warning = "Wait for RedfurSync to sync this week's new plan (or paste a fresh FBP1 code), unless you intentionally want to inspect the old set.",
                confirmText = "Load Expired Plan Anyway",
                cancelText = "Cancel (Safe)",
                danger = true,
                onConfirm = function()
                    self:LoadFissalBidPlan(true, false, true)
                end,
            })
        else
            self.PrintChat(string.format("|cFF5555Blocked Expired Bid Plan:|r Manifest '%s' expired %s ago. Sync a fresh plan or paste an FBP1 code.",
                CleanStr(manifest.label or "Bid Plan"), staleAge))
        end
        return false, 0
    end

    local mTs = NormalizeTimestampSec(manifest.updatedAt)
    if mTs <= 0 then mTs = 1 end
    if not forceReload and bt.lastManifestTs and bt.lastManifestTs >= mTs and #bt.entries > 0 then
        return false, #bt.entries
    end
    if not forceReload and bt.clearedManifestTs and bt.clearedManifestTs >= mTs then
        return false, 0
    end

    local effectiveFlipTs = (manifestFlipTs > now) and manifestFlipTs or curWeekEnd
    local loaded = {}
    local seen = {}
    for i, raw in ipairs(manifest.entries) do
        local norm = self:NormalizeBidPlanEntry(raw, i, effectiveFlipTs, curWeekStart)
        if norm then
            norm.source = "fissal"
            if not seen[norm.key] then
                seen[norm.key] = true
                table.insert(loaded, norm)
            end
        end
    end

    if #loaded == 0 then
        return false, 0
    end

    bt.entries = loaded
    bt.placedKeys = {}
    bt.weekStart = curWeekStart
    bt.targetFlipTs = effectiveFlipTs
    bt.lastManifestTs = mTs
    bt.clearedManifestTs = nil
    bt.planLabel = CleanStr(manifest.label or "Fissal Weekly Bid Set")
    if manifest.dryRunDefault ~= nil and self.savedVars and self.savedVars.settings and forceReload then
        self.savedVars.settings.bidTrailDryRun = (manifest.dryRunDefault == true)
    end
    if self.MarkSavedVarsDirty then self:MarkSavedVarsDirty("bid_plan_load") end

    self:CollectBidTrailData()
    if self.UpdateBidsUI and self.consoleWindow and not self.consoleWindow:IsHidden() and self.bidsSubView == "bidplan" then
        self:UpdateBidsUI()
    end
    if self.UpdateWayfinderHUD then self:UpdateWayfinderHUD(true) end

    if not silent then
        self.PrintChat(string.format("|cFFD700Fissal Bid Plan Loaded:|r %s — |c00FFCC%d bid stops|r ready! Open |cFF9900/fr bidplan|r or toggle Wayfinder -> Bid Trail.",
            bt.planLabel, #loaded))
    end
    return true, #loaded
end

function FR:AddBidPlanEntry(guildSpec, traderName, amountRaw, notes)
    local bt = self:EnsureBidTrailState()
    if not bt then return false, "SavedVariables not ready" end

    local amount = self:ParseGoldAmount(amountRaw)
    if not amount then
        return false, "Enter a valid bid amount (e.g. 250k, 1.25m, or 500000)."
    end

    local norm = self:NormalizeBidPlanEntry({
        guild = guildSpec,
        trader = traderName,
        amount = amount,
        notes = notes or "",
        priority = #bt.entries + 1,
        source = "manual",
    }, #bt.entries + 1)

    if not norm then
        return false, "Could not resolve trader name or guild."
    end

    -- Replace existing entry for same guild+trader or append
    local replaced = false
    local guildCount = 0
    for i, e in ipairs(bt.entries) do
        if e.guildId == norm.guildId then guildCount = guildCount + 1 end
        if e.key == norm.key then
            norm.priority = e.priority or i
            bt.entries[i] = norm
            replaced = true
            break
        end
    end

    if not replaced then
        if guildCount >= 10 then
            self.PrintChat(string.format("|cFFAA00Note:|r %s already has %d bids in this plan (ESO allows max 10 active bids per guild).", norm.guildName, guildCount))
        end
        table.insert(bt.entries, norm)
    end

    -- If re-adding or editing an entry, ensure it isn't stuck manually/dry-run checked off unless live ESO bid exists
    if bt.placedKeys[norm.key] and (bt.placedKeys[norm.key].manual or bt.placedKeys[norm.key].simulated) then
        bt.placedKeys[norm.key] = nil
    end

    if self.MarkSavedVarsDirty then self:MarkSavedVarsDirty("bid_plan_add") end
    self:CollectBidTrailData()
    if self.UpdateBidsUI and self.consoleWindow and not self.consoleWindow:IsHidden() and self.bidsSubView == "bidplan" then
        self:UpdateBidsUI()
    end
    if self.UpdateWayfinderHUD then self:UpdateWayfinderHUD(true) end
    return true, norm, replaced
end

function FR:RemoveBidPlanEntry(stopKey)
    local bt = self:EnsureBidTrailState()
    if not bt or not stopKey then return false end
    for i = #bt.entries, 1, -1 do
        if bt.entries[i].key == stopKey then
            table.remove(bt.entries, i)
            bt.placedKeys[stopKey] = nil
            if self.MarkSavedVarsDirty then self:MarkSavedVarsDirty("bid_plan_remove") end
            self:CollectBidTrailData()
            if self.UpdateBidsUI and self.consoleWindow and not self.consoleWindow:IsHidden() and self.bidsSubView == "bidplan" then
                self:UpdateBidsUI()
            end
            if self.UpdateWayfinderHUD then self:UpdateWayfinderHUD(true) end
            return true
        end
    end
    return false
end

function FR:ClearBidPlanEntries()
    local bt = self:EnsureBidTrailState()
    if not bt then return end
    bt.entries = {}
    bt.placedKeys = {}
    bt.clearedManifestTs = bt.lastManifestTs or 0
    bt.planLabel = "Custom Bid Plan"
    self._bidTrailTargetKey = nil
    if self.MarkSavedVarsDirty then self:MarkSavedVarsDirty("bid_plan_clear") end
    self:CollectBidTrailData()
    if self.UpdateBidsUI and self.consoleWindow and not self.consoleWindow:IsHidden() and self.bidsSubView == "bidplan" then
        self:UpdateBidsUI()
    end
    if self.UpdateWayfinderHUD then self:UpdateWayfinderHUD(true) end
    self.PrintChat("Bid Planner list cleared.")
end

function FR:ResetBidPlanProgress()
    local bt = self:EnsureBidTrailState()
    if not bt then return end
    bt.placedKeys = {}
    self._bidTrailTargetKey = nil
    if self.MarkSavedVarsDirty then self:MarkSavedVarsDirty("bid_plan_reset_progress") end
    self:CollectBidTrailData()
    if self.UpdateBidsUI and self.consoleWindow and not self.consoleWindow:IsHidden() and self.bidsSubView == "bidplan" then
        self:UpdateBidsUI()
    end
    if self.UpdateWayfinderHUD then self:UpdateWayfinderHUD(true) end
    self.PrintChat("Bid Trail checkmarks reset (live ESO active bids remain detected automatically).")
end

function FR:ImportBidPlanFromText(rawText, appendMode)
    local bt, curWeekStart, curWeekEnd = self:EnsureBidTrailState()
    if not bt then return false, "SavedVariables not ready" end

    -- Always purge any stale prior-reset entries BEFORE appending so Append mode can never inherit last week's bids
    local now = GetTimeStamp and GetTimeStamp() or 0
    PurgeExpiredBidEntries(bt, curWeekStart, now)

    local txt = tostring(rawText or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
    local lines = {}

    -- Support single-line FBP1 compact string: FBP1|Post:Gals Fendyn=1.25m;Caravan:Atazha=450k
    local trimmed = txt:gsub("^%s+", ""):gsub("%s+$", "")
    if trimmed:sub(1, 5) == "FBP1|" then
        local body = trimmed:sub(6)
        for seg in string.gmatch(body, "[^;]+") do
            local gPart, rest = seg:match("^([^:]+):(.+)$")
            if gPart and rest then
                local tPart, aPart, nPart = rest:match("^([^=]+)=([^@]+)@?(.*)$")
                if tPart and aPart then
                    table.insert(lines, { guild = gPart, trader = tPart, amount = aPart, notes = nPart or "" })
                end
            end
        end
    else
        for line in string.gmatch(txt, "[^\n]+") do
            local cleanLine = line:gsub("^%s+", ""):gsub("%s+$", "")
            if cleanLine ~= "" and cleanLine:sub(1, 1) ~= "#" and cleanLine:sub(1, 2) ~= "--" then
                local parts = {}
                if string.find(cleanLine, "|", 1, true) then
                    for p in string.gmatch(cleanLine, "[^|]+") do
                        table.insert(parts, CleanStr(p))
                    end
                elseif string.find(cleanLine, ",", 1, true) and not cleanLine:match("%d,%d%d%d") then
                    for p in string.gmatch(cleanLine, "[^,]+") do
                        table.insert(parts, CleanStr(p))
                    end
                else
                    local gPart, tPart, aPart, nPart = cleanLine:match("^([^:]+):%s*([^=]+)=%s*([^%s]+)%s*(.*)$")
                    if gPart and tPart and aPart then
                        parts = { CleanStr(gPart), CleanStr(tPart), CleanStr(aPart), CleanStr(nPart or "") }
                    end
                end
                if #parts >= 3 then
                    table.insert(lines, {
                        guild = parts[1],
                        trader = parts[2],
                        amount = parts[3],
                        notes = parts[4] or "",
                    })
                end
            end
        end
    end

    if #lines == 0 then
        return false, "No valid bid rows parsed. Use 'Post | Gals Fendyn | 1.25m | Notes' or FBP1|... format."
    end

    local imported = {}
    if appendMode then
        for _, existing in ipairs(bt.entries) do
            table.insert(imported, existing)
        end
    end

    local seen = {}
    for _, existing in ipairs(imported) do seen[existing.key] = true end

    local addedCount = 0
    for i, item in ipairs(lines) do
        local norm = self:NormalizeBidPlanEntry({
            guild = item.guild,
            trader = item.trader,
            amount = item.amount,
            notes = item.notes,
            priority = #imported + 1,
            source = "import",
        }, #imported + 1)
        if norm then
            if seen[norm.key] then
                for idx, ex in ipairs(imported) do
                    if ex.key == norm.key then
                        norm.priority = ex.priority or norm.priority
                        imported[idx] = norm
                        bt.placedKeys[norm.key] = nil
                        break
                    end
                end
            else
                seen[norm.key] = true
                table.insert(imported, norm)
            end
            addedCount = addedCount + 1
        end
    end

    if addedCount == 0 then
        return false, "Parsed lines had invalid trader names or gold amounts (< 100g)."
    end

    bt.entries = imported
    bt.weekStart = curWeekStart
    bt.targetFlipTs = curWeekEnd
    if not appendMode then
        bt.planLabel = "Imported Bid Set"
        bt.placedKeys = {}
    end
    if self.MarkSavedVarsDirty then self:MarkSavedVarsDirty("bid_plan_import") end
    self:CollectBidTrailData()
    if self.UpdateBidsUI and self.consoleWindow and not self.consoleWindow:IsHidden() and self.bidsSubView == "bidplan" then
        self:UpdateBidsUI()
    end
    if self.UpdateWayfinderHUD then self:UpdateWayfinderHUD(true) end
    return true, addedCount
end

--[[ =========================================================================
     COLLECTION, LIVE BID DETECTION & ROUTE ORDERING
========================================================================= ]]--

function FR:BuildCurrentWeekLiveBidsLookup()
    local liveMap = {}
    local curWeekStart = self.GetTuesdayTradeWeek and self:GetTuesdayTradeWeek(GetTimeStamp()) or 0
    if not self.savedVars or not self.savedVars.staff or not self.savedVars.staff.bids then
        return liveMap
    end
    for _, b in pairs(self.savedVars.staff.bids) do
        local ts = tonumber(b.timestamp) or 0
        if ts >= curWeekStart then
            local statusStr = string.lower(tostring(b.status or ""))
            if not string.find(statusStr, "refund", 1, true) then
                local rawKiosk = CleanStr(b.kioskName or "")
                local res = self.ResolveCanonicalKiosk and self:ResolveCanonicalKiosk(rawKiosk) or nil
                local canonTrader = (res and res.matchedDirectory and res.trader) or rawKiosk
                if canonTrader ~= "" and b.guildId then
                    local key = self:MakeBidStopKey(b.guildId, canonTrader)
                    liveMap[key] = {
                        amount = tonumber(b.amount) or 0,
                        timestamp = ts,
                        bidder = b.bidder or "Officer",
                    }
                end
            end
        end
    end
    return liveMap
end

function FR:GetVerifiedGuildKioskInfo(guildId)
    if not guildId or guildId <= 0 then return nil end
    local info = {
        bankGold = nil,
        existingBidAmount = 0,
        existingBidIsOnThisKiosk = false,
        existingBidKioskName = "",
        weeklyBidsMade = nil,
    }
    -- In ESO, GetGuildBankedMoney() takes 0 args and returns 0 unless that guild bank is actively open,
    -- and GetKioskGuildInfo(guildId) can transiently return 0 before client bank data loads.
    -- Only treat a strictly positive (> 0) reported balance as verified so we never false-flag Low Bank.
    if self._inKioskBidWindow and GetKioskGuildInfo then
        local ok, bankedMoney, existingBidAmount, ret3, ret4, ret5 = pcall(GetKioskGuildInfo, guildId)
        if ok then
            local bm = tonumber(bankedMoney) or 0
            if bm > 0 then
                info.bankGold = bm
            end
            info.existingBidAmount = tonumber(existingBidAmount) or 0
            if type(ret3) == "boolean" then
                info.existingBidIsOnThisKiosk = ret3
            elseif type(ret3) == "string" then
                info.existingBidKioskName = CleanStr(ret3)
            elseif type(ret3) == "number" then
                info.weeklyBidsMade = ret3
            end
            if type(ret4) == "string" and info.existingBidKioskName == "" then
                info.existingBidKioskName = CleanStr(ret4)
            elseif type(ret4) == "number" and info.weeklyBidsMade == nil then
                info.weeklyBidsMade = ret4
            end
            if type(ret5) == "number" and info.weeklyBidsMade == nil then
                info.weeklyBidsMade = ret5
            end
            if info.weeklyBidsMade ~= nil then
                self:RecordLiveWeeklyBidsMade(guildId, info.weeklyBidsMade, false)
            end
        end
    end
    if info.bankGold == nil and GetSelectedGuildBankId and GetGuildBankedMoney then
        local selId = GetSelectedGuildBankId()
        if selId and selId == guildId then
            local g = tonumber(GetGuildBankedMoney()) or 0
            if g > 0 then
                info.bankGold = g
            end
        end
    end
    return info
end

function FR:GetVerifiedGuildBankGold(guildId)
    local info = self:GetVerifiedGuildKioskInfo(guildId)
    if not info then return nil, 0, "", false end
    return info.bankGold, info.existingBidAmount, info.existingBidKioskName, info.existingBidIsOnThisKiosk
end

function FR:GetGuildActiveBidCount(guildId, curWeekStart, liveBidsMap, bt)
    local gId = tonumber(guildId) or 0
    local maxBids = self:GetMaxGuildKioskBids()
    if gId <= 0 then return 0, maxBids, {} end

    -- Source 1: Cached C++ GetKioskGuildInfo weeklyBidsMade (reset automatically on Tuesday rollover)
    local liveCacheCount = 0
    if self._liveWeeklyBidsWeek == curWeekStart and self._liveWeeklyBidsMade then
        liveCacheCount = tonumber(self._liveWeeklyBidsMade[gId]) or 0
    end

    -- Source 2: Saved active bids snapshot from EVENT_GUILD_KIOSK_ACTIVE_BIDS_RESPONSE
    local snapshotCount = 0
    local snaps = self.savedVars and self.savedVars.staff and self.savedVars.staff.kioskBidSnapshots
    local snap = snaps and snaps[gId]
    if type(snap) == "table" and tonumber(snap.weekStart) == curWeekStart then
        snapshotCount = tonumber(snap.count) or 0
    end

    -- Source 3: Unioned distinct kiosks across current-week staff.bids (incl. off-plan), non-simulated placedKeys, and alreadyPlaced plan stops
    local uniqueTraders = {}
    local uniqueCount = 0
    local function AddTrader(tName)
        local tLow = string.lower(CleanStr(tName or ""))
        if tLow ~= "" and not uniqueTraders[tLow] then
            uniqueTraders[tLow] = true
            uniqueCount = uniqueCount + 1
        end
    end

    if liveBidsMap then
        local prefix = tostring(gId) .. "|"
        for k, _ in pairs(liveBidsMap) do
            if string.sub(k, 1, #prefix) == prefix then
                AddTrader(string.sub(k, #prefix + 1))
            end
        end
    end

    if bt and type(bt.placedKeys) == "table" then
        local prefix = tostring(gId) .. "|"
        for k, meta in pairs(bt.placedKeys) do
            if type(meta) == "table" and meta.simulated ~= true and string.sub(k, 1, #prefix) == prefix then
                AddTrader(string.sub(k, #prefix + 1))
            end
        end
    end

    if bt and type(bt.entries) == "table" then
        for _, e in ipairs(bt.entries) do
            if e and e.guildId == gId and e.alreadyPlaced == true then
                AddTrader(e.trader)
            end
        end
    end

    local effectiveCount = math.max(liveCacheCount, snapshotCount, uniqueCount)
    return effectiveCount, maxBids, uniqueTraders
end

function FR:CollectBidTrailData()
    local bt, curWeekStart = self:EnsureBidTrailState()
    if not bt then
        self.bidTrailList = {}
        self.bidTrailStats = { total = 0, placed = 0, remaining = 0, capped = 0, totalGold = 0, remainingGold = 0 }
        return self.bidTrailList
    end

    local liveBids = self:BuildCurrentWeekLiveBidsLookup()
    local travelCache = self.RefreshTravelCaches and self:RefreshTravelCaches(false) or nil
    local guildFilt = self.bidPlanGuildFilter or "ALL"
    local orderMode = bt.routeOrder or self.bidPlanRouteOrder or "hub_priority"
    if orderMode == "zone" then orderMode = "hub_priority" end

    -- Precompute 3-source active bid cap status per guild
    local guildCapInfo = {}
    for _, entry in ipairs(bt.entries) do
        local gId = tonumber(entry.guildId) or 0
        if gId > 0 and not guildCapInfo[gId] then
            local cnt, maxB, knownTraders = self:GetGuildActiveBidCount(gId, curWeekStart, liveBids, bt)
            guildCapInfo[gId] = { activeBids = cnt, maxBids = maxB, knownTraders = knownTraders }
        end
    end

    local allRows = {}
    local stats = {
        total = 0,
        placed = 0,
        remaining = 0,
        capped = 0,
        totalGold = 0,
        remainingGold = 0,
        byGuild = {},
    }

    local activeInteractNpc = ""
    if self._inKioskBidWindow == true and GetUnitName then
        local rawNpc = CleanStr(GetUnitName("interact") or "")
        if rawNpc ~= "" then
            local npcRes = self.ResolveCanonicalKiosk and self:ResolveCanonicalKiosk(rawNpc) or nil
            activeInteractNpc = (npcRes and npcRes.matchedDirectory and npcRes.trader) or rawNpc
        end
    end

    for i, entry in ipairs(bt.entries) do
        local liveMatch = liveBids[entry.key]
        local localMark = bt.placedKeys[entry.key]
        local manifestPlaced = (entry.alreadyPlaced == true)
        local isPlaced = (liveMatch ~= nil) or (localMark ~= nil) or manifestPlaced
        local placedSource = liveMatch and ("Live (" .. (liveMatch.bidder or "ESO") .. ")")
            or (manifestPlaced and ("Placed (" .. ((entry.placedBy ~= "" and entry.placedBy) or "Relay") .. ")")
            or (localMark and (localMark.simulated and "Dry-Run ✓" or (localMark.manual and "Marked Done" or "Co-Pilot ✓")) or nil))

        local hubSpec = {
            hubKey = entry.hubKey,
            zone = entry.zone,
            zoneDisplay = entry.zoneDisplay or (self.FormatZoneDisplayName and self.FormatZoneDisplayName(entry.zone)) or entry.zone,
            city = entry.city,
            isOutlaw = entry.isOutlaw == true,
            trader = entry.trader,
            candidates = { { trader = entry.trader } },
        }
        local primaryTp, altMethods = nil, {}
        if self.ResolveBestHubTeleport then
            primaryTp, altMethods = self:ResolveBestHubTeleport(hubSpec, travelCache)
        end

        local kioskInfo = self:GetVerifiedGuildKioskInfo(entry.guildId)
        local isInteractedTrader = (activeInteractNpc ~= "" and KioskNamesMatch(entry.trader, activeInteractNpc))
        local bankGold = kioskInfo and kioskInfo.bankGold or nil
        local existingBidAmount = (isInteractedTrader and kioskInfo and kioskInfo.existingBidAmount) or 0
        local existingBidKioskName = (isInteractedTrader and kioskInfo and kioskInfo.existingBidKioskName) or ""
        local existingBidIsOnThisKiosk = (isInteractedTrader and kioskInfo and kioskInfo.existingBidIsOnThisKiosk == true) or false
        local hasPerm = (not DoesPlayerHaveGuildPermission or not entry.guildId)
            or DoesPlayerHaveGuildPermission(entry.guildId, GUILD_PERMISSION_GUILD_KIOSK_BID)

        local capMeta = guildCapInfo[tonumber(entry.guildId) or 0] or { activeBids = 0, maxBids = self:GetMaxGuildKioskBids(), knownTraders = {} }
        local activeBids = capMeta.activeBids
        local maxBids = capMeta.maxBids
        if kioskInfo and kioskInfo.weeklyBidsMade ~= nil then
            activeBids = math.max(activeBids, tonumber(kioskInfo.weeklyBidsMade) or 0)
            capMeta.activeBids = activeBids
        end
        local isBidRaise = (existingBidIsOnThisKiosk == true)
        local isGuildCapped = (not isPlaced) and (activeBids >= maxBids) and (not isBidRaise)

        local row = {
            key = entry.key,
            index = i,
            guildKey = entry.guildKey,
            guildId = entry.guildId,
            guildName = entry.guildName,
            guildShort = entry.guildShort or entry.guildName,
            trader = entry.trader,
            city = entry.city,
            zone = entry.zone,
            zoneDisplay = hubSpec.zoneDisplay,
            hubKey = entry.hubKey,
            isOutlaw = entry.isOutlaw == true,
            amount = tonumber(entry.amount) or 0,
            priority = tonumber(entry.priority) or i,
            notes = entry.notes or "",
            source = entry.source or "manual",
            isPlaced = isPlaced,
            isGuildCapped = isGuildCapped,
            guildActiveBids = activeBids,
            guildMaxBids = maxBids,
            isLiveConfirmed = (liveMatch ~= nil),
            placedSource = placedSource,
            liveAmount = liveMatch and liveMatch.amount or nil,
            teleport = primaryTp,
            altMethods = altMethods,
            bankGold = bankGold,
            existingBidAmount = existingBidAmount,
            existingBidKioskName = existingBidKioskName,
            existingBidIsOnThisKiosk = existingBidIsOnThisKiosk,
            hasBidPerm = hasPerm,
            candidates = hubSpec.candidates,
            bidEntry = entry,
        }

        stats.total = stats.total + 1
        stats.totalGold = stats.totalGold + row.amount
        if isPlaced then
            stats.placed = stats.placed + 1
        elseif isGuildCapped then
            stats.capped = stats.capped + 1
        else
            stats.remaining = stats.remaining + 1
            stats.remainingGold = stats.remainingGold + row.amount
        end

        if not stats.byGuild[row.guildId] then
            stats.byGuild[row.guildId] = {
                guildId = row.guildId,
                guildName = row.guildName,
                guildShort = row.guildShort,
                count = 0,
                placed = 0,
                capped = 0,
                activeBids = activeBids,
                maxBids = maxBids,
                isCapped = (activeBids >= maxBids),
                gold = 0,
                remainingGold = 0,
                bankGold = bankGold,
            }
        end
        local gs = stats.byGuild[row.guildId]
        gs.count = gs.count + 1
        gs.gold = gs.gold + row.amount
        gs.activeBids = activeBids
        gs.maxBids = maxBids
        gs.isCapped = (activeBids >= maxBids)
        if isPlaced then
            gs.placed = gs.placed + 1
        elseif isGuildCapped then
            gs.capped = gs.capped + 1
        else
            gs.remainingGold = gs.remainingGold + row.amount
        end

        if guildFilt == "ALL" or row.guildId == guildFilt then
            table.insert(allRows, row)
        end
    end

    -- Compute hub minimum priority (among unplaced, non-capped stops first; fallback to all stops in hub)
    local hubMinPriority = {}
    local hubMinPriorityAll = {}
    for _, r in ipairs(allRows) do
        local hk = r.hubKey or ""
        local prio = tonumber(r.priority) or 9999
        if not hubMinPriorityAll[hk] or prio < hubMinPriorityAll[hk] then
            hubMinPriorityAll[hk] = prio
        end
        if not r.isPlaced and not r.isGuildCapped then
            if not hubMinPriority[hk] or prio < hubMinPriority[hk] then
                hubMinPriority[hk] = prio
            end
        end
    end
    for hk, allPrio in pairs(hubMinPriorityAll) do
        if not hubMinPriority[hk] then
            hubMinPriority[hk] = allPrio
        end
    end

    -- Priority-driven route ordering:
    --   "hub_priority" (default): Hubs ordered by highest-priority (lowest number) unplaced stop,
    --                             intra-hub ordered strictly by priority (never alphabetical!).
    --   "strict_priority":        Pure global priority 1 -> N across Tamriel.
    --   "guild":                  Grouped by guild (Post -> Caravan -> Dealers), then strict priority.
    local guildOrderWeight = { post = 1, caravan = 2, dealers = 3 }
    table.sort(allRows, function(a, b)
        local ap = a.isPlaced and 1 or 0
        local bp = b.isPlaced and 1 or 0
        if ap ~= bp then return ap < bp end

        local ac = a.isGuildCapped and 1 or 0
        local bc = b.isGuildCapped and 1 or 0
        if ac ~= bc then return ac < bc end

        if orderMode == "strict_priority" then
            if a.priority ~= b.priority then return a.priority < b.priority end
            if a.hubKey ~= b.hubKey then return a.hubKey < b.hubKey end
            return a.trader < b.trader
        elseif orderMode == "guild" then
            local ga = guildOrderWeight[a.guildKey] or 9
            local gb = guildOrderWeight[b.guildKey] or 9
            if ga ~= gb then return ga < gb end
            if a.guildName ~= b.guildName then return a.guildName < b.guildName end
            if a.priority ~= b.priority then return a.priority < b.priority end
            if a.hubKey ~= b.hubKey then return a.hubKey < b.hubKey end
            return a.trader < b.trader
        else
            -- Hub-Clustered Priority: minimize ports while strictly honoring priority!
            local ha = hubMinPriority[a.hubKey or ""] or 9999
            local hb = hubMinPriority[b.hubKey or ""] or 9999
            if ha ~= hb then return ha < hb end
            if a.hubKey ~= b.hubKey then return a.hubKey < b.hubKey end
            if a.priority ~= b.priority then return a.priority < b.priority end
            if a.trader ~= b.trader then return a.trader < b.trader end
            local ga = guildOrderWeight[a.guildKey] or 9
            local gb = guildOrderWeight[b.guildKey] or 9
            return ga < gb
        end
    end)

    for idx, r in ipairs(allRows) do
        r.routeRank = idx
    end

    self.bidTrailList = allRows
    self.bidTrailStats = stats
    return allRows
end

function FR:GetNextUnplacedBidStop(excludeKey)
    if not self.bidTrailList then self:CollectBidTrailData() end
    -- Prefer actionable (non-capped) stops in the player's CURRENT zone/hub first so we never port away while local bids remain!
    local curZoneUpper = self.DetectCurrentCanonicalZone and self:DetectCurrentCanonicalZone() or nil
    local firstAny = nil
    for _, row in ipairs(self.bidTrailList or {}) do
        if not row.isPlaced and not row.isGuildCapped and row.key ~= excludeKey then
            if not firstAny then firstAny = row end
            if curZoneUpper and row.zone == curZoneUpper then
                return row
            end
        end
    end
    return firstAny
end

function FR:GetDisplayBidTrailHub()
    if not self.bidTrailList then self:CollectBidTrailData() end

    if self._bidTrailTargetKey then
        for _, row in ipairs(self.bidTrailList or {}) do
            if row.key == self._bidTrailTargetKey and not row.isPlaced and not row.isGuildCapped then
                return row, true
            end
        end
        self._bidTrailTargetKey = nil
    end

    local nxt = self:GetNextUnplacedBidStop()
    return nxt, (nxt ~= nil)
end

function FR:ToggleBidStopPlaced(stopKey, forcePlaced, meta)
    local bt = self:EnsureBidTrailState()
    if not bt or not stopKey then return end
    local cur = bt.placedKeys[stopKey] ~= nil
    local nxt = (forcePlaced ~= nil) and (forcePlaced == true) or (not cur)
    if nxt then
        bt.placedKeys[stopKey] = meta or { placedAt = GetTimeStamp(), manual = true }
        if self._bidTrailTargetKey == stopKey then
            self._bidTrailTargetKey = nil
        end
    else
        bt.placedKeys[stopKey] = nil
    end
    if self.MarkSavedVarsDirty then self:MarkSavedVarsDirty("bid_stop_toggle") end
    self:CollectBidTrailData()
    if self.UpdateBidsUI and self.consoleWindow and not self.consoleWindow:IsHidden() and self.bidsSubView == "bidplan" then
        self:UpdateBidsUI()
    end
    if self.UpdateWayfinderHUD then self:UpdateWayfinderHUD(true) end
end

function FR:PortToBidStop(stopRow, chosenMethod)
    self:CancelPendingBidAutoPort()
    if not stopRow then
        self.PrintChat("Bid Trail: All planned bids are complete! No remaining stops.")
        return false
    end
    self._bidTrailTargetKey = stopRow.key
    self._bidNavigatorActive = true
    self.wayfinderMode = "bidtrail"
    local ok = self:ExecuteHubTeleport(stopRow, chosenMethod)
    if ok then
        self:SetWayfinderMode("bidtrail", true)
    end
    return ok
end

function FR:PortNextBidTrailStop()
    self:CancelPendingBidAutoPort()
    self:CollectBidTrailData()
    local stop = self:GetDisplayBidTrailHub()
    if not stop then
        self.PrintChat("|c59E08ABid Trail Complete!|r Every planned bid stop is placed.")
        return false
    end
    return self:PortToBidStop(stop)
end

function FR:EnableBidNavigator(portImmediately)
    self:CollectBidTrailData()
    local nxt = self:GetDisplayBidTrailHub()
    if not nxt then
        self.PrintChat("|cFFAA00Bid Navigator:|r No unplaced bids in your Bid Plan! Add stops or click Load Fissal's Plan first.")
        return false
    end
    self._bidNavigatorActive = true
    self:SetWayfinderMode("bidtrail", true)
    if portImmediately then
        return self:PortToBidStop(nxt)
    end
    return true
end

--[[ =========================================================================
     AUTO-PORT COUNTDOWN AFTER BID COMPLETION
========================================================================= ]]--

local BID_AUTOPORT_TIMER = "FissalRelay_BidAutoPortCountdown"

function FR:CancelPendingBidAutoPort()
    EVENT_MANAGER:UnregisterForUpdate(BID_AUTOPORT_TIMER)
    if self._bidAutoPortPending then
        self._bidAutoPortPending = nil
        self._bidAutoPortRemaining = nil
        self.PrintChat("|cFFAA00Bid Navigator:|r Auto-port cancelled.")
        if self.UpdateWayfinderHUD then self:UpdateWayfinderHUD(true) end
    end
end

function FR:ScheduleBidAutoPortToNext(nextStop)
    if not nextStop then return end
    local settings = (self.savedVars and self.savedVars.settings) or {}
    if settings.bidTrailAutoPort == false then return end

    self:CancelPendingBidAutoPort()
    self._bidAutoPortPending = nextStop
    self._bidAutoPortRemaining = 2.0
    self.PrintChat(string.format("|c00FFCCBid Navigator:|r Next stop -> |cFFD700%s (%s)|r for |cFFFFFF%s|r. Auto-porting in 2s (click Cancel on HUD to stay)...",
        nextStop.trader, nextStop.city, nextStop.guildShort))
    if self.UpdateWayfinderHUD then self:UpdateWayfinderHUD(true) end

    EVENT_MANAGER:RegisterForUpdate(BID_AUTOPORT_TIMER, 250, function()
        if not self._bidAutoPortPending then
            EVENT_MANAGER:UnregisterForUpdate(BID_AUTOPORT_TIMER)
            return
        end
        self._bidAutoPortRemaining = (self._bidAutoPortRemaining or 0) - 0.25
        if self._bidAutoPortRemaining <= 0 then
            local targetStop = self._bidAutoPortPending
            self._bidAutoPortPending = nil
            self._bidAutoPortRemaining = nil
            EVENT_MANAGER:UnregisterForUpdate(BID_AUTOPORT_TIMER)
            if IsUnitInCombat and IsUnitInCombat("player") then
                self.PrintChat("|cFFAA00Bid Navigator:|r In combat — auto-port paused. Click Port in Wayfinder HUD when clear.")
                if self.UpdateWayfinderHUD then self:UpdateWayfinderHUD(true) end
                return
            end
            self:PortToBidStop(targetStop)
        else
            if self.UpdateWayfinderHUD then self:UpdateWayfinderHUD(true) end
        end
    end)
end

--[[ =========================================================================
     BID CO-PILOT BANNER & AUTO-BID ENGINE (TRADER WINDOW HOOKS)
========================================================================= ]]--

function FR:FindMatchingUnplacedBidsForTrader(rawNpcName, includeCapped)
    local cleanNpc = CleanStr(rawNpcName or "")
    if cleanNpc == "" then return {}, "" end
    local res = self.ResolveCanonicalKiosk and self:ResolveCanonicalKiosk(cleanNpc) or nil
    local canon = (res and res.matchedDirectory and res.trader) or cleanNpc
    local canonLower = string.lower(canon)

    self:CollectBidTrailData()
    local matches = {}
    for _, row in ipairs(self.bidTrailList or {}) do
        if not row.isPlaced and (includeCapped == true or not row.isGuildCapped) and string.lower(row.trader or "") == canonLower then
            table.insert(matches, row)
        end
    end
    return matches, canon
end

function FR:AnchorBidCopilotBanner(isBidWindowOpen)
    local ban = self.bidCopilotBanner
    if not ban then return end
    ban:ClearAnchors()
    if isBidWindowOpen then
        local dlg = ZO_GuildKioskBidDialog or (GUILD_KIOSK_BID_WINDOW and GUILD_KIOSK_BID_WINDOW.control)
        if dlg and dlg.GetTop then
            local top = dlg:GetTop() or 0
            local banH = ban:GetHeight() or 94
            if top <= 0 or top >= (banH + 24) then
                ban:SetAnchor(BOTTOM, dlg, TOP, 0, -12)
            else
                ban:SetAnchor(TOP, dlg, BOTTOM, 0, 12)
            end
            if top <= 0 and zo_callLater and not self._bidBannerReanchorPending then
                self._bidBannerReanchorPending = true
                zo_callLater(function()
                    self._bidBannerReanchorPending = false
                    if self._inKioskBidWindow and self.bidCopilotBanner and not self.bidCopilotBanner:IsHidden() then
                        self:AnchorBidCopilotBanner(true)
                    end
                end, 50)
            end
            return
        end
    end
    -- Unobtrusive lower-center placement: never covers ESO's top-center compass or right-side NPC chatter
    ban:SetAnchor(BOTTOM, GuiRoot, BOTTOM, 0, -225)
end

local function SyncBidBannerSubLayout(ban, compactMode)
    if not ban then return end
    if compactMode then
        ban:SetDimensions(520, 36)
        if ban.detailLbl then ban.detailLbl:SetHidden(true) end
        if ban.subLbl then ban.subLbl:SetHidden(true) end
        if ban.actionBtn then ban.actionBtn:SetHidden(true) end
        return
    end
    ban:SetDimensions(520, 94)
    if ban.detailLbl then ban.detailLbl:SetHidden(false) end
    if ban.subLbl then
        ban.subLbl:SetHidden(false)
        ban.subLbl:ClearAnchors()
        ban.subLbl:SetAnchor(TOPLEFT, ban, TOPLEFT, 12, 48)
        local rightPad = (ban.actionBtn and not ban.actionBtn:IsHidden()) and -196 or -12
        ban.subLbl:SetAnchor(TOPRIGHT, ban, TOPRIGHT, rightPad, 48)
    end
end

function FR:CreateBidCopilotBanner()
    if self.bidCopilotBanner or not WINDOW_MANAGER then return end
    local wm = WINDOW_MANAGER

    local ban = wm:CreateTopLevelWindow("FissalRelay_BidCopilotBanner")
    ban:SetDimensions(520, 94)
    ban:SetAnchor(BOTTOM, GuiRoot, BOTTOM, 0, -225)
    ban:SetClampedToScreen(true)
    ban:SetMouseEnabled(true)
    ban:SetMovable(true)
    if self.ApplyPopupDrawOrder then
        self:ApplyPopupDrawOrder(ban, DT_HIGH, 90)
    else
        if ban.SetDrawTier and DT_HIGH then ban:SetDrawTier(DT_HIGH) end
        if ban.SetDrawLayer and DL_CONTROLS then ban:SetDrawLayer(DL_CONTROLS) end
        if ban.SetDrawLevel then ban:SetDrawLevel(90) end
    end
    ban:SetHidden(true)

    local bg = wm:CreateControl("$(parent)_Bg", ban, CT_BACKDROP)
    bg:SetAnchorFill()
    bg:SetCenterColor(0.05, 0.04, 0.07, 0.96)
    bg:SetEdgeColor(0.95, 0.72, 0.16, 1.0)
    bg:SetEdgeTexture("", 8, 2, 0)
    ban.bg = bg

    local titleLbl = wm:CreateControl("$(parent)_Title", ban, CT_LABEL)
    titleLbl:SetAnchor(TOPLEFT, ban, TOPLEFT, 12, 8)
    titleLbl:SetAnchor(TOPRIGHT, ban, TOPRIGHT, -32, 8)
    titleLbl:SetFont("ZoFontGameBold")
    titleLbl:SetMaxLineCount(1)
    titleLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    ban.titleLbl = titleLbl

    local closeBtn = wm:CreateControl("$(parent)_Close", ban, CT_BUTTON)
    closeBtn:SetAnchor(TOPRIGHT, ban, TOPRIGHT, -8, 6)
    closeBtn:SetDimensions(20, 20)
    closeBtn:SetFont("ZoFontGameBold")
    closeBtn:SetNormalFontColor(0.7, 0.7, 0.7, 1)
    closeBtn:SetMouseOverFontColor(1, 0.35, 0.35, 1)
    closeBtn:SetText("×")
    closeBtn:SetHandler("OnClicked", function()
        ban._activeStop = nil
        ban:SetHidden(true)
    end)

    local detailLbl = wm:CreateControl("$(parent)_Detail", ban, CT_LABEL)
    detailLbl:SetAnchor(TOPLEFT, ban, TOPLEFT, 12, 30)
    detailLbl:SetAnchor(TOPRIGHT, ban, TOPRIGHT, -12, 30)
    detailLbl:SetFont("ZoFontGameSmall")
    detailLbl:SetMaxLineCount(1)
    detailLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    ban.detailLbl = detailLbl

    local subLbl = wm:CreateControl("$(parent)_Sub", ban, CT_LABEL)
    subLbl:SetAnchor(TOPLEFT, ban, TOPLEFT, 12, 48)
    subLbl:SetAnchor(TOPRIGHT, ban, TOPRIGHT, -12, 48)
    subLbl:SetFont("ZoFontGameSmall")
    subLbl:SetMaxLineCount(2)
    subLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    ban.subLbl = subLbl

    local actionBtn = wm:CreateControl("$(parent)_ActionBtn", ban, CT_BUTTON)
    actionBtn:SetAnchor(BOTTOMRIGHT, ban, BOTTOMRIGHT, -10, -8)
    actionBtn:SetDimensions(176, 28)
    actionBtn:SetFont("ZoFontGameBold")
    actionBtn:SetText("Submit Planned Bid")
    if self.StyleTactileButton then
        self:StyleTactileButton(actionBtn, {
            normalBg = { 0.05, 0.20, 0.12, 0.96 },
            hoverBg = { 0.08, 0.30, 0.18, 1.0 },
            normalEdge = { 0.25, 0.95, 0.55, 0.95 },
            hoverEdge = { 0.45, 1.0, 0.72, 1.0 },
            normalTextColor = { 0.45, 1.0, 0.72, 1 },
            hoverTextColor = { 1, 1, 1, 1 },
        })
    end
    actionBtn:SetHandler("OnClicked", function()
        local stop = ban._activeStop
        if not stop then return end
        local settings = (self.savedVars and self.savedVars.settings) or {}
        if settings.bidTrailDryRun == true then
            self:CompleteBidStopAndAdvance(stop, true)
        else
            self:SubmitPlannedGuildKioskBid(stop)
        end
    end)
    ban.actionBtn = actionBtn

    self.bidCopilotBanner = ban
end

function FR:HideBidCopilotBanner()
    if self.bidCopilotBanner then
        self.bidCopilotBanner._activeStop = nil
        self.bidCopilotBanner:SetHidden(true)
    end
end

function FR:CompleteBidStopAndAdvance(stop, isSimulated)
    if not stop then return end
    self._bidSubmitInFlight = nil

    self:ToggleBidStopPlaced(stop.key, true, {
        placedAt = GetTimeStamp(),
        amount = stop.amount,
        simulated = isSimulated == true,
        auto = (not isSimulated),
    })

    if self.PlayFissalSound then
        self:PlayFissalSound(SOUNDS and SOUNDS.LEVEL_UP)
    end

    local tag = isSimulated and "|c00FFCC[DRY-RUN ✓]|r" or "|c59E08A[BID PLACED ✓]|r"
    self.PrintChat(string.format("%s |cFFFFFF%s|r -> |cFFD700%sg|r on |c00FFCC%s|r (%s)",
        tag, stop.guildName, ZO_LocalizeDecimalNumber(stop.amount), stop.trader, stop.city))

    -- Check if another guild has a planned bid at this SAME trader NPC
    local interactName = GetUnitName and GetUnitName("interact") or ""
    local sameTraderMatches = self:FindMatchingUnplacedBidsForTrader(interactName)
    if #sameTraderMatches > 0 then
        self:UpdateBidCopilotBannerForInteract(interactName, self._inKioskBidWindow == true)
        return
    end

    self:HideBidCopilotBanner()

    -- Find next unplaced stop across the plan
    local nextStop = self:GetNextUnplacedBidStop(stop.key)
    if not nextStop then
        self.PrintChat("|c59E08A★ ALL PLANNED BIDS COMPLETE!|r Every stop on your Bid Trail is checked off.")
        if self.UpdateWayfinderHUD then self:UpdateWayfinderHUD(true) end
        return
    end

    self._bidTrailTargetKey = nextStop.key
    if self.UpdateWayfinderHUD then self:UpdateWayfinderHUD(true) end

    -- If next stop is in a DIFFERENT hub/city and Auto-Port is ON, schedule smooth 2s auto-port!
    if nextStop.hubKey ~= stop.hubKey then
        self:ScheduleBidAutoPortToNext(nextStop)
    else
        self.PrintChat(string.format("|c00FFCCNext Local Stall:|r Follow 3D trail to |cFFD700%s|r for |cFFFFFF%s|r (%sg)!",
            nextStop.trader, nextStop.guildShort, ZO_LocalizeDecimalNumber(nextStop.amount)))
    end
end

function FR:SubmitPlannedGuildKioskBid(stop)
    if not stop then return false end
    if self._bidSubmitInFlight then return false end
    if not self._inKioskBidWindow then
        self.PrintChat("|cFFAA00Open the trader's 'Bid on Trader' window first before submitting!|r")
        return false
    end

    local settings = (self.savedVars and self.savedVars.settings) or {}
    if settings.bidTrailDryRun == true then
        self.PrintChat("|c00FFCCDry-Run mode is ON — no live gold bid was submitted.|r")
        return false
    end

    if not stop.guildId or stop.guildId <= 0 then
        self.PrintChat("|cFF5555Cannot bid: Guild ID could not be resolved.|r")
        return false
    end
    if DoesPlayerHaveGuildPermission and not DoesPlayerHaveGuildPermission(stop.guildId, GUILD_PERMISSION_GUILD_KIOSK_BID) then
        self.PrintChat(string.format("|cFF5555Permission Denied:|r You do not have kiosk bidding permission in %s.", stop.guildName))
        return false
    end

    local kioskInfo = self:GetVerifiedGuildKioskInfo(stop.guildId)
    local existingBidIsOnThisKiosk = (kioskInfo and kioskInfo.existingBidIsOnThisKiosk == true) or (stop.existingBidIsOnThisKiosk == true)
    local bt, curWeekStart = self:EnsureBidTrailState()
    local liveBids = self:BuildCurrentWeekLiveBidsLookup()
    local activeBids, maxBids = self:GetGuildActiveBidCount(stop.guildId, curWeekStart, liveBids, bt)
    if kioskInfo and kioskInfo.weeklyBidsMade ~= nil then
        activeBids = math.max(activeBids, tonumber(kioskInfo.weeklyBidsMade) or 0)
    end
    if activeBids >= maxBids and not existingBidIsOnThisKiosk then
        self:RecordLiveWeeklyBidsMade(stop.guildId, maxBids, true)
        self.PrintChat(string.format("|cFF5555Guild Full (%d/%d):|r %s has already reached ESO's weekly bid cap — skipping %s!",
            activeBids, maxBids, stop.guildName, stop.trader))
        self:CollectBidTrailData()
        if self.UpdateBidsUI and self.consoleWindow and not self.consoleWindow:IsHidden() and self.bidsSubView == "bidplan" then
            self:UpdateBidsUI()
        end
        if self.UpdateWayfinderHUD then self:UpdateWayfinderHUD(true) end
        return false
    end

    local bankGold = (kioskInfo and kioskInfo.bankGold) or self:GetVerifiedGuildBankGold(stop.guildId)
    if bankGold ~= nil and bankGold < stop.amount then
        self.PrintChat(string.format("|cFF5555Insufficient Guild Bank Gold:|r %s has %sg, need %sg for %s!",
            stop.guildName, ZO_LocalizeDecimalNumber(bankGold), ZO_LocalizeDecimalNumber(stop.amount), stop.trader))
        return false
    end

    if not GuildKioskBid then
        self.PrintChat("|cFFAA00GuildKioskBid API unavailable in this client context — please submit manually in ESO's bid dialog.|r")
        return false
    end

    self._bidSubmitInFlight = {
        stop = stop,
        submittedAt = GetTimeStamp(),
        wasRaise = existingBidIsOnThisKiosk,
    }
    self.PrintChat(string.format("|cFFD700Submitting Bid:|r |cFFFFFF%s|r -> |cFFD700%sg|r on |c00FFCC%s|r...",
        stop.guildName, ZO_LocalizeDecimalNumber(stop.amount), stop.trader))

    local ok, err = pcall(GuildKioskBid, stop.guildId, stop.amount)
    if not ok then
        self._bidSubmitInFlight = nil
        self.PrintChat("|cFF5555Bid submission error:|r " .. tostring(err))
        return false
    end

    -- Safety timeout to release in-flight lock if ESO swallows result event
    zo_callLater(function()
        if self._bidSubmitInFlight and self._bidSubmitInFlight.stop and self._bidSubmitInFlight.stop.key == stop.key then
            self._bidSubmitInFlight = nil
        end
    end, 6000)

    return true
end

function FR:TryPrefillNativeBidDialog(stop)
    if not stop or not stop.guildId then return false, "no_stop" end
    local verified = false
    local selectedGuildName = nil

    pcall(function()
        local win = GUILD_KIOSK_BID_WINDOW
        if not win then return end

        local combo = win.guildComboBox
        if not combo and ZO_ComboBox_ObjectFromContainer then
            local container = win.guildDropdown or ZO_GuildKioskBidDialogGuildDropdown
            if container then
                combo = ZO_ComboBox_ObjectFromContainer(container)
            end
        end

        local targetNameLower = string.lower(CleanStr(stop.guildName or ""))
        if combo and combo.GetItems and combo.SelectItem then
            local items = combo:GetItems() or {}
            for _, item in ipairs(items) do
                local itemGid = tonumber(item.guildId or item.id or (item.data and item.data.guildId)) or 0
                local itemName = string.lower(CleanStr(item.name or ""))
                if (itemGid > 0 and itemGid == stop.guildId)
                    or (targetNameLower ~= "" and itemName == targetNameLower)
                then
                    combo:SelectItem(item, false)
                    break
                end
            end
        elseif win.SetGuildId then
            win:SetGuildId(stop.guildId)
        end

        -- Strict post-selection verification: NEVER prefill gold if ESO's dialog is pointing at a different guild!
        local activeGid = tonumber(win.guildId) or 0
        if combo and combo.GetSelectedItemData then
            local sel = combo:GetSelectedItemData()
            if sel then
                selectedGuildName = CleanStr(sel.name or "")
                local selGid = tonumber(sel.guildId or sel.id or (sel.data and sel.data.guildId)) or 0
                if selGid > 0 then activeGid = selGid end
            end
        end

        local nameMismatch = (selectedGuildName and selectedGuildName ~= "" and targetNameLower ~= "" and string.lower(selectedGuildName) ~= targetNameLower)
        if not nameMismatch and (activeGid == stop.guildId
            or (activeGid == 0 and selectedGuildName and targetNameLower ~= "" and string.lower(selectedGuildName) == targetNameLower))
        then
            verified = true
            if win.SetBidAmount then
                win:SetBidAmount(stop.amount)
            end
            if ZO_GuildKioskBidDialogMoneyInput and ZO_GuildKioskBidDialogMoneyInput.SetText then
                ZO_GuildKioskBidDialogMoneyInput:SetText(tostring(stop.amount))
            end
        end
    end)

    return verified, selectedGuildName
end

function FR:UpdateBidCopilotBannerForInteract(npcName, isBidWindowOpen)
    -- Never float Bid Co-Pilot during casual Guild Store shopping
    if not isBidWindowOpen and SCENE_MANAGER and SCENE_MANAGER:IsShowing("tradinghouse") then
        self:HideBidCopilotBanner()
        return
    end

    local bt = self:EnsureBidTrailState()
    if not bt or #bt.entries == 0 then
        self:HideBidCopilotBanner()
        return
    end

    local matches, canonNpc = self:FindMatchingUnplacedBidsForTrader(npcName, false)
    local cappedMatches = (#matches == 0) and self:FindMatchingUnplacedBidsForTrader(npcName, true) or {}
    local settings = (self.savedVars and self.savedVars.settings) or {}
    local isDryRun = (settings.bidTrailDryRun == true)

    self:CreateBidCopilotBanner()
    local ban = self.bidCopilotBanner
    if not ban then return end

    if #matches > 0 then
        local stop = matches[1]
        ban._activeStop = stop
        local kioskInfo = isBidWindowOpen and self:GetVerifiedGuildKioskInfo(stop.guildId) or nil
        local liveBankGold = (kioskInfo and kioskInfo.bankGold) or stop.bankGold
        local existingBidAmount = (kioskInfo and kioskInfo.existingBidAmount) or stop.existingBidAmount or 0
        local existingBidKioskName = (kioskInfo and kioskInfo.existingBidKioskName) or stop.existingBidKioskName or ""
        local existingBidIsOnThisKiosk = (kioskInfo and kioskInfo.existingBidIsOnThisKiosk == true) or (stop.existingBidIsOnThisKiosk == true)
        local hasExistingBid = (existingBidAmount > 0)

        local activeBids = tonumber(stop.guildActiveBids) or 0
        local maxBids = tonumber(stop.guildMaxBids) or self:GetMaxGuildKioskBids()
        if kioskInfo and kioskInfo.weeklyBidsMade ~= nil then
            activeBids = math.max(activeBids, tonumber(kioskInfo.weeklyBidsMade) or 0)
        end
        local isCappedNow = (activeBids >= maxBids) and (not existingBidIsOnThisKiosk)

        local bankTxt = liveBankGold and (ZO_LocalizeDecimalNumber(liveBankGold) .. "g") or "--"
        local lowFunds = (liveBankGold ~= nil and liveBankGold < stop.amount)
        local extraTxt = (#matches > 1) and string.format(" (+%d more guild here)", #matches - 1) or ""

        if isDryRun then
            ban.bg:SetEdgeColor(0.0, 0.90, 0.95, 1.0)
            ban.titleLbl:SetText(string.format("|c00FFCC✓ EXACT MATCH [DRY-RUN 0g]:|r |cFFFFFF%s|r (%s)%s", stop.trader, stop.city, extraTxt))
            ban.detailLbl:SetText(string.format("Guild: |c00FFCC%s|r (%d/%d)  •  Planned: |cFFD700%sg|r  •  Bank: %s",
                stop.guildName, activeBids, maxBids, ZO_LocalizeDecimalNumber(stop.amount), bankTxt))
            ban.subLbl:SetText("|c88CCDDPractice mode active (0g spent). Click Simulate Bid to test trail & auto-port!|r")
            ban.actionBtn:SetHidden(false)
            ban.actionBtn:SetEnabled(true)
            ban.actionBtn:SetText("Simulate Bid ✓")
        elseif isCappedNow then
            ban.bg:SetEdgeColor(1.0, 0.45, 0.15, 1.0)
            ban.titleLbl:SetText(string.format("|cFF6633⚠ GUILD FULL (%d/%d):|r |cFFFFFF%s|r (%s)", activeBids, maxBids, stop.trader, stop.city))
            ban.detailLbl:SetText(string.format("Guild: |c00FFCC%s|r  •  All %d weekly bid slots are full!", stop.guildName, maxBids))
            ban.subLbl:SetText("|cFFAA66New bids blocked to protect against ESO 10-bid cap error (existing kiosk raises still allowed).|r")
            ban.actionBtn:SetHidden(true)
        elseif lowFunds or not stop.hasBidPerm then
            ban.bg:SetEdgeColor(1.0, 0.30, 0.25, 1.0)
            ban.titleLbl:SetText(string.format("|cFF5555⚠ BID GUARD BLOCKED:|r |cFFFFFF%s|r (%s)", stop.trader, stop.city))
            ban.detailLbl:SetText(string.format("Guild: |c00FFCC%s|r  •  Planned Bid: |cFFD700%sg|r  •  Bank: |cFF5555%s|r",
                stop.guildName, ZO_LocalizeDecimalNumber(stop.amount), bankTxt))
            ban.subLbl:SetText(lowFunds and "|cFF7777Insufficient guild bank gold for planned bid!|r" or "|cFF7777Missing guild kiosk bid permission!|r")
            ban.actionBtn:SetHidden(true)
        elseif isBidWindowOpen then
            -- Never auto-submit GuildKioskBid without a direct user hardware click:
            -- verify native dropdown guild before prefilling gold, and keep 1-click Fissal button armed.
            local nativeSynced, selName = self:TryPrefillNativeBidDialog(stop)
            ban.actionBtn:SetHidden(false)
            ban.actionBtn:SetEnabled(true)
            ban.actionBtn:SetText("Bid " .. FormatGoldShort(stop.amount))

            if not nativeSynced then
                local selNote = (selName and selName ~= "") and (" (" .. selName .. ")") or ""
                ban.bg:SetEdgeColor(1.0, 0.35, 0.18, 1.0)
                ban.titleLbl:SetText(string.format("|cFF6633⚠ NATIVE DROPDOWN MISMATCH:|r |cFFFFFF%s|r (%s)%s", stop.trader, stop.city, extraTxt))
                ban.detailLbl:SetText(string.format("Target: |c00FFCC%s|r (%d/%d) -> |cFFD700%sg|r  •  Native UI%s NOT prefilled!",
                    stop.guildName, activeBids, maxBids, ZO_LocalizeDecimalNumber(stop.amount), selNote))
                ban.subLbl:SetText("|cFF8866Click Fissal [Bid] button ONLY (targets exact Guild ID) — do NOT press native Confirm!|r")
            elseif hasExistingBid then
                local existingLoc = (existingBidKioskName ~= "") and (" on " .. existingBidKioskName) or ""
                ban.bg:SetEdgeColor(1.0, 0.72, 0.12, 1.0)
                ban.titleLbl:SetText(string.format("|cFFBB22⚠ EXISTING BID (%sg):|r |cFFFFFF%s|r (%s)%s",
                    ZO_LocalizeDecimalNumber(existingBidAmount), stop.trader, stop.city, extraTxt))
                ban.detailLbl:SetText(string.format("Guild: |c00FFCC%s|r (%d/%d)  •  Planned: |cFFD700%sg|r  •  Existing: |cFFAA22%sg%s|r  •  Bank: %s",
                    stop.guildName, activeBids, maxBids, ZO_LocalizeDecimalNumber(stop.amount), ZO_LocalizeDecimalNumber(existingBidAmount), existingLoc, bankTxt))
                ban.subLbl:SetText("|cFFBB33Notice: Guild already has an existing bid! Click Fissal [Bid] button only to raise/overwrite.|r")
            else
                ban.bg:SetEdgeColor(0.25, 0.98, 0.55, 1.0)
                ban.titleLbl:SetText(string.format("|c59E08A✓ EXACT TRADER MATCH [1-CLICK]:|r |cFFFFFF%s|r (%s)%s", stop.trader, stop.city, extraTxt))
                ban.detailLbl:SetText(string.format("Guild: |c00FFCC%s|r (%d/%d)  •  Bid: |cFFD700%sg|r  •  Bank: |c59E08A%s|r",
                    stop.guildName, activeBids, maxBids, ZO_LocalizeDecimalNumber(stop.amount), bankTxt))
                ban.subLbl:SetText("|cFFD7001-Click Co-Pilot Armed:|r Click [Bid] button (or native Confirm) to submit!" .. (stop.notes ~= "" and ("  •  " .. stop.notes) or ""))
            end
        else
            -- In NPC chatter before clicking "Bid on Trader"
            ban.bg:SetEdgeColor(0.95, 0.72, 0.16, 1.0)
            ban.titleLbl:SetText(string.format("|c59E08A✓ MATCHED TARGET:|r |cFFFFFF%s|r (%s)%s", stop.trader, stop.city, extraTxt))
            ban.detailLbl:SetText(string.format("Guild: |c00FFCC%s|r (%d/%d)  •  Planned Bid: |cFFD700%sg|r  •  Bank: %s",
                stop.guildName, activeBids, maxBids, ZO_LocalizeDecimalNumber(stop.amount), bankTxt))
            ban.subLbl:SetText("|cE6C387Click 'Bid on Trader' to open the bid window & verify your planned bid.|r")
            ban.actionBtn:SetHidden(true)
        end

        SyncBidBannerSubLayout(ban, false)
        self:AnchorBidCopilotBanner(isBidWindowOpen)
        ban:SetHidden(false)
    elseif #cappedMatches > 0 then
        local cStop = cappedMatches[1]
        ban._activeStop = nil
        ban.bg:SetEdgeColor(1.0, 0.45, 0.15, 1.0)
        ban.titleLbl:SetText(string.format("|cFF6633⚠ GUILD FULL (%d/%d):|r |cFFFFFF%s|r (%s)",
            cStop.guildActiveBids or 10, cStop.guildMaxBids or 10, cStop.trader, cStop.city))
        ban.detailLbl:SetText(string.format("Guild: |c00FFCC%s|r already used all %d weekly bids — stop suppressed!",
            cStop.guildName, cStop.guildMaxBids or 10))
        ban.subLbl:SetText("|cFFAA66Move to next non-capped guild stop via Wayfinder HUD.|r")
        ban.actionBtn:SetHidden(true)
        SyncBidBannerSubLayout(ban, false)
        self:AnchorBidCopilotBanner(isBidWindowOpen)
        ban:SetHidden(false)
    elseif self._bidNavigatorActive == true or (isBidWindowOpen and self.wayfinderMode == "bidtrail") then
        -- Wrong trader safety guard: compact 1-line unobtrusive bar during NPC chatter, full guard inside bid dialog
        local nextStop = self:GetDisplayBidTrailHub()
        if nextStop and canonNpc ~= "" then
            ban._activeStop = nil
            ban.bg:SetEdgeColor(1.0, 0.30, 0.22, 1.0)
            if not isBidWindowOpen then
                ban.titleLbl:SetText(string.format("|cFF5555⚠ WRONG TRADER:|r %s  •  Target: |cFFD700%s|r (%s, %s)",
                    canonNpc, nextStop.trader, nextStop.city, nextStop.guildShort))
                SyncBidBannerSubLayout(ban, true)
            else
                ban.titleLbl:SetText(string.format("|cFF5555⚠ WRONG TRADER:|r Talking to |cFFFFFF%s|r", canonNpc))
                ban.detailLbl:SetText(string.format("Planned target is |cFFD700%s|r (%s) for |c00FFCC%s|r (%sg)",
                    nextStop.trader, nextStop.city, nextStop.guildShort, ZO_LocalizeDecimalNumber(nextStop.amount)))
                ban.subLbl:SetText("|cFF9988Co-Pilot is locked on non-matching kiosks to protect your guild bank.|r")
                ban.actionBtn:SetHidden(true)
                SyncBidBannerSubLayout(ban, false)
            end
            self:AnchorBidCopilotBanner(isBidWindowOpen)
            ban:SetHidden(false)
        else
            self:HideBidCopilotBanner()
        end
    else
        self:HideBidCopilotBanner()
    end
end

--[[ =========================================================================
     WAYFINDER HUD RENDERING (BID TRAIL MODE)
========================================================================= ]]--

function FR:RenderBidTrailWayfinderHUD(hud, skipCollect, styleToggleFn)
    if not skipCollect then
        self:CollectBidTrailData()
    end

    local bt = self:EnsureBidTrailState()
    local settings = (self.savedVars and self.savedVars.settings) or {}
    local stats = self.bidTrailStats or { total = 0, placed = 0, remaining = 0, capped = 0, remainingGold = 0 }
    local isDryRun = (settings.bidTrailDryRun == true)
    local isAutoPort = (settings.bidTrailAutoPort ~= false)
    local rOrder = (bt and bt.routeOrder) or "hub_priority"
    local orderLabel = (rOrder == "guild" and "By Guild")
        or (rOrder == "strict_priority" and "Strict Priority")
        or "Hub Priority"

    local modeBadge = isDryRun and "|c00FFCC[DRY-RUN 0g]|r" or "|cFFD700[1-CLICK CO-PILOT]|r"
    local cappedTag = ((stats.capped or 0) > 0) and string.format("  |  |cFF6633%d capped|r", stats.capped) or ""
    hud.statusLbl:SetText(string.format("%s  |  Placed: |c59E08A%d/%d|r  |  Left: |cFFD700%sg|r%s",
        modeBadge, stats.placed or 0, stats.total or 0, FormatGoldShort(stats.remainingGold or 0), cappedTag))

    if self._bidAutoPortPending then
        hud.coopLbl:SetText(string.format("|c59E08AAuto-Porting -> %s in %.1fs...|r  (click Cancel button below to stay)",
            self._bidAutoPortPending.city or "?", math.max(0, self._bidAutoPortRemaining or 0)))
    else
        hud.coopLbl:SetText(string.format("|cE6C387Plan:|r %s  •  Order: %s",
            TruncateStr((bt and bt.planLabel) or "Custom", 22), orderLabel))
    end

    -- Row 2 toggles
    if hud.autoPortBtn then
        hud.autoPortBtn:SetText(isAutoPort and "Auto-Port: ON" or "Auto-Port: OFF")
        if styleToggleFn then styleToggleFn(self, hud.autoPortBtn, isAutoPort, { 0.25, 0.92, 0.55 }) end
    end
    if hud.coopBtn then
        if isDryRun then
            hud.coopBtn:SetText("Dry-Run (0g)")
            if styleToggleFn then styleToggleFn(self, hud.coopBtn, true, { 0.0, 0.90, 0.95 }) end
        else
            hud.coopBtn:SetText("Co-Pilot: ARMED")
            if styleToggleFn then styleToggleFn(self, hud.coopBtn, true, { 0.95, 0.72, 0.20 }) end
        end
    end

    local stop = self:GetDisplayBidTrailHub()
    if not stop then
        hud.stopBox:SetEdgeColor(0.25, 0.90, 0.50, 0.90)
        if stats.total == 0 then
            hud.hubTitle:SetText("|cFFD700No Bids Planned Yet|r")
            hud.stallsLbl:SetText("Open |cFFFFFF[Planner]|r to pick Zone + Trader + Gold, or load Fissal's list.")
            hud.routeLbl:SetText("Type |c00FFCC/fr bidplan|r to open the in-game Bid Planner.")
            hud.hintLbl:SetText("")
        else
            hud.hubTitle:SetText("|c59E08A★ All Planned Bids Complete!|r")
            hud.stallsLbl:SetText(string.format("All %d planned bids placed (%sg total).", stats.total, ZO_LocalizeDecimalNumber(stats.totalGold or 0)))
            hud.routeLbl:SetText("Open Planner to review ledger or edit next week's set.")
            hud.hintLbl:SetText("")
        end
        hud.portBtn:SetEnabled(false)
        hud.portBtn:SetText("No Stops Left")
        hud.checkBtn:SetText("Mark Placed")
        hud.sweepBtn:SetText("Bid Planner")
        return
    end

    local curZone = self.DetectCurrentCanonicalZone and self:DetectCurrentCanonicalZone() or nil
    local inZone = (curZone and curZone == stop.zone)
    hud.stopBox:SetEdgeColor(inZone and 0.25 or 0.95, inZone and 0.95 or 0.65, inZone and 0.55 or 0.15, 0.95)

    local outlawTag = stop.isOutlaw and " |cFF66CC[Outlaw]|r" or ""
    hud.hubTitle:SetText(string.format("|cFFD700#%d %s|r |c00FFCC[%s]|r%s",
        stop.routeRank or 1, stop.trader or "?", stop.guildShort or "Guild", outlawTag))
    hud.stallsLbl:SetText(string.format("Bid: |cFFD700%sg|r  •  %s |cAAAAAA(%s)|r",
        ZO_LocalizeDecimalNumber(stop.amount or 0), stop.city or "?", stop.zoneDisplay or stop.zone or "?"))

    local tp = stop.teleport or {}
    local costTag = (tp.cost and tp.cost > 0) and string.format(" |cAAAAAA(%sg)|r", ZO_LocalizeDecimalNumber(tp.cost)) or ""
    local pathStatus = (stop.hubKey and self.GetHubPathingStatus) and self:GetHubPathingStatus(stop.hubKey) or nil
    local pathBadge = (pathStatus and pathStatus.shortBadge and pathStatus.shortBadge ~= "") and ("  " .. pathStatus.shortBadge) or ""
    hud.routeLbl:SetText(string.format("Port: %s%s%s", tp.label or "None", costTag, pathBadge))
    hud.hintLbl:SetText((stop.notes and stop.notes ~= "" and stop.notes) or tp.hint or "Follow glowing 3D chevrons straight to stall")

    local canPort = (tp.kind ~= nil and tp.kind ~= "locked")
    hud.portBtn:SetEnabled(canPort)
    hud.portBtn:SetText(canPort and string.format("Port -> %s", TruncateStr(stop.city or "Stop", 13)) or "Port Locked")
    hud.checkBtn:SetText(self._bidAutoPortPending and "Cancel Port" or (isDryRun and "Sim Bid ✓" or "Mark Placed"))
    hud.sweepBtn:SetText("Bid Planner")
end

--[[ =========================================================================
     QUICK-IMPORT PASTE MODAL (AD-HOC BID SETS)
========================================================================= ]]--

function FR:ShowBidPlanImportModal()
    local wm = WINDOW_MANAGER
    if not self.bidImportModal then
        local modal = wm:CreateTopLevelWindow("FissalRelay_BidImportModal")
        modal:SetDimensions(560, 320)
        modal:SetAnchor(CENTER, GuiRoot, CENTER, 0, -20)
        modal:SetClampedToScreen(true)
        modal:SetMouseEnabled(true)
        modal:SetMovable(true)
        if self.ApplyPopupDrawOrder then
            self:ApplyPopupDrawOrder(modal, DT_HIGH, 95)
        else
            if modal.SetDrawTier and DT_HIGH then modal:SetDrawTier(DT_HIGH) end
            if modal.SetDrawLayer and DL_CONTROLS then modal:SetDrawLayer(DL_CONTROLS) end
            if modal.SetDrawLevel then modal:SetDrawLevel(95) end
        end
        modal:SetHidden(true)

        local bg = wm:CreateControl("$(parent)_Bg", modal, CT_BACKDROP)
        bg:SetAnchorFill()
        bg:SetCenterColor(0.05, 0.05, 0.08, 0.97)
        bg:SetEdgeColor(0.95, 0.72, 0.16, 1.0)
        bg:SetEdgeTexture("", 8, 2, 0)

        local title = wm:CreateControl("$(parent)_Title", modal, CT_LABEL)
        title:SetAnchor(TOPLEFT, modal, TOPLEFT, 14, 10)
        title:SetFont("ZoFontGameBold")
        title:SetText("|cFF9900QUICK-IMPORT|r |c00FFCCBID SET|r")

        local closeBtn = wm:CreateControl("$(parent)_Close", modal, CT_BUTTON)
        closeBtn:SetAnchor(TOPRIGHT, modal, TOPRIGHT, -10, 8)
        closeBtn:SetDimensions(22, 22)
        closeBtn:SetFont("ZoFontGameBold")
        closeBtn:SetNormalFontColor(0.75, 0.75, 0.75, 1)
        closeBtn:SetMouseOverFontColor(1, 0.35, 0.35, 1)
        closeBtn:SetText("×")
        closeBtn:SetHandler("OnClicked", function() modal:SetHidden(true) end)

        local hint = wm:CreateControl("$(parent)_Hint", modal, CT_LABEL)
        hint:SetAnchor(TOPLEFT, modal, TOPLEFT, 14, 34)
        hint:SetAnchor(TOPRIGHT, modal, TOPRIGHT, -14, 34)
        hint:SetFont("ZoFontGameSmall")
        hint:SetColor(0.78, 0.82, 0.88, 1)
        hint:SetText("Paste Fissal's compact string (FBP1|...) or one line per bid:\n|cFFD700Post | Gals Fendyn | 1.25m | Mournhold Primary|r")

        local editBg = wm:CreateControl("$(parent)_EditBg", modal, CT_BACKDROP)
        editBg:SetAnchor(TOPLEFT, modal, TOPLEFT, 14, 70)
        editBg:SetAnchor(BOTTOMRIGHT, modal, BOTTOMRIGHT, -14, -52)
        editBg:SetCenterColor(0.03, 0.03, 0.05, 0.96)
        editBg:SetEdgeColor(0.40, 0.32, 0.16, 0.85)
        editBg:SetEdgeTexture("", 8, 1, 0)

        local eb = wm:CreateControl("$(parent)_EditBox", editBg, CT_EDITBOX)
        eb:SetAnchor(TOPLEFT, editBg, TOPLEFT, 8, 6)
        eb:SetAnchor(BOTTOMRIGHT, editBg, BOTTOMRIGHT, -8, -6)
        eb:SetFont("ZoFontGameSmall")
        eb:SetMultiLine(true)
        eb:SetMaxInputChars(3000)
        eb:SetMouseEnabled(true)
        eb:SetHandler("OnEscape", function(ctrl)
            ctrl:LoseFocus()
            modal:SetHidden(true)
        end)
        modal.editBox = eb

        local replaceBtn = wm:CreateControl("$(parent)_ReplaceBtn", modal, CT_BUTTON)
        replaceBtn:SetAnchor(BOTTOMRIGHT, modal, BOTTOMRIGHT, -14, -12)
        replaceBtn:SetDimensions(156, 28)
        replaceBtn:SetFont("ZoFontGameBold")
        replaceBtn:SetText("Replace Bid Plan")
        if self.StyleTactileButton then
            self:StyleTactileButton(replaceBtn, {
                normalBg = { 0.04, 0.16, 0.12, 0.95 },
                hoverBg = { 0.07, 0.26, 0.18, 1.0 },
                normalEdge = { 0.20, 0.92, 0.55, 0.95 },
                hoverEdge = { 0.40, 1.0, 0.70, 1.0 },
                normalTextColor = { 0.40, 1.0, 0.70, 1 },
                hoverTextColor = { 1, 1, 1, 1 },
            })
        end
        replaceBtn:SetHandler("OnClicked", function()
            local ok, res = self:ImportBidPlanFromText(eb:GetText(), false)
            if ok then
                self.PrintChat(string.format("|c59E08AImported %d bid stops!|r Ready to launch Bid Navigator.", res))
                modal:SetHidden(true)
            else
                self.PrintChat("|cFF5555Import Failed:|r " .. tostring(res))
            end
        end)

        local appendBtn = wm:CreateControl("$(parent)_AppendBtn", modal, CT_BUTTON)
        appendBtn:SetAnchor(RIGHT, replaceBtn, LEFT, -10, 0)
        appendBtn:SetDimensions(142, 28)
        appendBtn:SetFont("ZoFontGameSmall")
        appendBtn:SetText("Append to Plan")
        if self.StyleTactileButton then
            self:StyleTactileButton(appendBtn, {
                normalBg = { 0.12, 0.09, 0.04, 0.92 },
                hoverBg = { 0.22, 0.16, 0.06, 0.98 },
                normalEdge = { 0.85, 0.65, 0.18, 0.85 },
                hoverEdge = { 1.0, 0.85, 0.28, 1.0 },
                normalTextColor = { 1.0, 0.88, 0.45, 1 },
                hoverTextColor = { 1, 1, 1, 1 },
            })
        end
        appendBtn:SetHandler("OnClicked", function()
            local ok, res = self:ImportBidPlanFromText(eb:GetText(), true)
            if ok then
                self.PrintChat(string.format("|c59E08AAppended %d bid stops!|r", res))
                modal:SetHidden(true)
            else
                self.PrintChat("|cFF5555Import Failed:|r " .. tostring(res))
            end
        end)

        local loadFissalBtn = wm:CreateControl("$(parent)_LoadFissalBtn", modal, CT_BUTTON)
        loadFissalBtn:SetAnchor(BOTTOMLEFT, modal, BOTTOMLEFT, 14, -12)
        loadFissalBtn:SetDimensions(158, 28)
        loadFissalBtn:SetFont("ZoFontGameSmall")
        loadFissalBtn:SetText("Load Fissal's Plan")
        if self.StyleTactileButton then
            self:StyleTactileButton(loadFissalBtn, {
                normalBg = { 0.05, 0.12, 0.16, 0.92 },
                hoverBg = { 0.08, 0.20, 0.26, 0.98 },
                normalEdge = { 0.0, 0.80, 0.85, 0.85 },
                hoverEdge = { 0.25, 1.0, 1.0, 1.0 },
                normalTextColor = { 0.35, 1.0, 0.95, 1 },
                hoverTextColor = { 1, 1, 1, 1 },
            })
        end
        loadFissalBtn:SetHandler("OnClicked", function()
            local ok = self:LoadFissalBidPlan(true, false)
            if ok then modal:SetHidden(true) end
        end)

        self.bidImportModal = modal
    end

    if self.EnsureEscCloseHook then self:EnsureEscCloseHook() end
    self.bidImportModal:SetHidden(false)
    if self.bidImportModal.editBox then
        self.bidImportModal.editBox:TakeFocus()
    end
end

--[[ =========================================================================
     INITIALIZATION & EVENT REGISTRATION
========================================================================= ]]--

function FR:InitializeBidTrailEngine()
    self:EnsureBidTrailState()
    -- Auto-ingest any newer Fissal Bid Plan pushed to FissalRelay_BidPlan.lua
    self:LoadFissalBidPlan(false, true)

    -- Chatter begin on trader NPC -> show match / wrong-trader guard banner
    if EVENT_CHATTER_BEGIN then
        EVENT_MANAGER:RegisterForEvent(self.name .. "_BidTrailChatter", EVENT_CHATTER_BEGIN, function()
            if IsUnitGuildKiosk and IsUnitGuildKiosk("interact") then
                local npc = GetUnitName and GetUnitName("interact") or ""
                self:UpdateBidCopilotBannerForInteract(npc, false)
            else
                self:HideBidCopilotBanner()
            end
        end)
    end
    if EVENT_CHATTER_END then
        EVENT_MANAGER:RegisterForEvent(self.name .. "_BidTrailChatterEnd", EVENT_CHATTER_END, function()
            if not self._inKioskBidWindow then
                self:HideBidCopilotBanner()
            end
        end)
    end

    -- Native ESO Guild Kiosk Bid Window Opened / Closed
    if EVENT_GUILD_KIOSK_CONSIDER_BID_START then
        EVENT_MANAGER:RegisterForEvent(self.name .. "_BidConsiderStart", EVENT_GUILD_KIOSK_CONSIDER_BID_START, function()
            self._inKioskBidWindow = true
            -- Refresh live weeklyBidsMade counts from C++ GetKioskGuildInfo for all planned guilds while bid window is open
            local bt = self:EnsureBidTrailState()
            if bt and type(bt.entries) == "table" then
                local probedGids = {}
                for _, e in ipairs(bt.entries) do
                    local gId = tonumber(e.guildId) or 0
                    if gId > 0 and not probedGids[gId] then
                        probedGids[gId] = true
                        self:GetVerifiedGuildKioskInfo(gId)
                    end
                end
            end
            local npc = GetUnitName and GetUnitName("interact") or ""
            self:UpdateBidCopilotBannerForInteract(npc, true)
        end)
    end
    if EVENT_GUILD_KIOSK_CONSIDER_BID_STOP then
        EVENT_MANAGER:RegisterForEvent(self.name .. "_BidConsiderStop", EVENT_GUILD_KIOSK_CONSIDER_BID_STOP, function()
            self._inKioskBidWindow = false
            self:HideBidCopilotBanner()
        end)
    end

    -- Native ESO Guild Kiosk Result (Bid Confirmed or Error with SI_GUILDKIOSKRESULT translation)
    if EVENT_GUILD_KIOSK_RESULT then
        EVENT_MANAGER:RegisterForEvent(self.name .. "_BidKioskResult", EVENT_GUILD_KIOSK_RESULT, function(_, response)
            local isSuccess = (GUILD_KIOSK_BID_SUCCESSFUL ~= nil and response == GUILD_KIOSK_BID_SUCCESSFUL)
            local inFlight = self._bidSubmitInFlight
            self._bidSubmitInFlight = nil

            local bannerStop = (self.bidCopilotBanner and self.bidCopilotBanner._activeStop) or nil
            if bannerStop and not inFlight then
                local winGid = (GUILD_KIOSK_BID_WINDOW and tonumber(GUILD_KIOSK_BID_WINDOW.guildId)) or 0
                if winGid > 0 and bannerStop.guildId and winGid ~= bannerStop.guildId then
                    bannerStop = nil
                end
            end

            if isSuccess then
                local stop = (inFlight and inFlight.stop) or bannerStop
                if not stop then
                    local npc = GetUnitName and GetUnitName("interact") or ""
                    local matches = self:FindMatchingUnplacedBidsForTrader(npc, false)
                    stop = matches[1]
                end
                if stop then
                    local wasRaise = (inFlight and inFlight.wasRaise == true) or (stop.existingBidIsOnThisKiosk == true)
                    if not wasRaise and stop.guildId and stop.guildId > 0 then
                        local prevLive = (self._liveWeeklyBidsWeek == select(1, self:GetCurrentTradeWeekBounds())
                            and tonumber(self._liveWeeklyBidsMade[stop.guildId])) or (tonumber(stop.guildActiveBids) or 0)
                        self:RecordLiveWeeklyBidsMade(stop.guildId, prevLive + 1, true)
                    end
                    if self.RecordPlacedBid then
                        self:RecordPlacedBid(stop.guildId, stop.trader, stop.amount)
                    end
                    self:CompleteBidStopAndAdvance(stop, false)
                end
            else
                local reasonText = (GetString and response ~= nil and GetString("SI_GUILDKIOSKRESULT", response)) or ""
                if reasonText == "" then
                    reasonText = "Code " .. tostring(response)
                end
                local targetStop = (inFlight and inFlight.stop) or bannerStop
                local lowerReason = string.lower(reasonText)
                local isTooMany = (GUILD_KIOSK_TOO_MANY_BIDS ~= nil and response == GUILD_KIOSK_TOO_MANY_BIDS)
                    or string.find(lowerReason, "maximum number of", 1, true) ~= nil
                    or string.find(lowerReason, "too many", 1, true) ~= nil

                if isTooMany and targetStop and targetStop.guildId and targetStop.guildId > 0 then
                    local maxBids = self:GetMaxGuildKioskBids()
                    self:RecordLiveWeeklyBidsMade(targetStop.guildId, maxBids, true)
                    self.PrintChat(string.format("|cFF6633Guild Kiosk Bid Blocked (%s):|r %s reached |cFFD700%d/%d weekly bids|r — suppressing remaining stops for this guild!",
                        reasonText, targetStop.guildName or "Guild", maxBids, maxBids))
                    self:CollectBidTrailData()
                    if self.UpdateBidsUI and self.consoleWindow and not self.consoleWindow:IsHidden() and self.bidsSubView == "bidplan" then
                        self:UpdateBidsUI()
                    end
                    if self.UpdateWayfinderHUD then self:UpdateWayfinderHUD(true) end
                    local npc = GetUnitName and GetUnitName("interact") or ""
                    if npc ~= "" then
                        self:UpdateBidCopilotBannerForInteract(npc, self._inKioskBidWindow == true)
                    end
                elseif targetStop then
                    self.PrintChat(string.format("|cFF5555Guild Kiosk Bid Failed (%s):|r %s on %s was not confirmed.",
                        reasonText, targetStop.guildName or "Guild", targetStop.trader or "?"))
                end
            end
        end)
    end

    -- Immediately hide Bid Co-Pilot Banner if player opens Guild Store shopping
    if TRADING_HOUSE_SCENE and TRADING_HOUSE_SCENE.RegisterCallback then
        TRADING_HOUSE_SCENE:RegisterCallback("StateChange", function(_, newState)
            if newState == SCENE_SHOWING or newState == SCENE_SHOWN then
                self:HideBidCopilotBanner()
            end
        end)
    end

    -- Refresh Bid Trail HUD when arriving in a new zone
    EVENT_MANAGER:RegisterForEvent(self.name .. "_BidTrailActivate", EVENT_PLAYER_ACTIVATED, function()
        self:CancelPendingBidAutoPort()
        if self.wayfinderMode == "bidtrail" or self.wayfinderMode == "zonenav" then
            if self.speedrunHud and not self.speedrunHud:IsHidden() and self.UpdateWayfinderHUD then
                self:UpdateWayfinderHUD()
            end
        end
    end)
end
