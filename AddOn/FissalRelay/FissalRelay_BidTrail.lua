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

local FRIENDLY_IKIIA_GUILD_IDS = {
    [759181] = "I'kiia Home Goods",
    [610555] = "I'kiia Home Furnishing",
    [876787] = "I'kiia Home and Hearth",
}

local REDFUR_DEALERS_ID = 865409
local REDFUR_POST_ID    = 788815
local REDFUR_CARAVAN_ID = 822467

local REDFUR_TIER_RANK = {
    [865409] = 3, -- Dealers (HIGH)
    [788815] = 2, -- Post (MID)
    [822467] = 1, -- Caravan (LOW)
}

local REDFUR_SHORT_BY_ID = {
    [865409] = "Dealers",
    [788815] = "Post",
    [822467] = "Caravan",
}

local WAR_ROOM_CODE_PRIORITY = {
    IKIIA_FRIENDLY        = 1,
    REDFUR_TIER_INVERSION = 2,
    REDFUR_COLLISION      = 3,
    TIE_BREAK_TRAP        = 4,
}

FR.bidPlanGuildFilter = FR.bidPlanGuildFilter or "ALL"
FR.bidPlanRouteOrder  = FR.bidPlanRouteOrder  or "hub_priority" -- "hub_priority" (default), "strict_priority", or "guild"
FR.bidTrailList       = FR.bidTrailList       or {}
FR._bidNavigatorActive = FR._bidNavigatorActive or false
FR._liveWeeklyBidsMade = FR._liveWeeklyBidsMade or {}
FR._liveWeeklyBidsWeek = FR._liveWeeklyBidsWeek or 0

function FR:GetMaxGuildKioskBids()
    local maxB = (GetMaxKioskBidsPerGuild and tonumber(GetMaxKioskBidsPerGuild()))
        or (GetMaxKioskBids and tonumber(GetMaxKioskBids()))
        or MAX_GUILD_KIOSK_BIDS or 10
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
    local n = tonumber(val)
    if not n or n ~= n or n == math.huge or n == -math.huge or n < 0 then
        return 0
    end
    if n > 100000000000 then
        n = math.floor(n / 1000)
    end
    return math.floor(n)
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

local function StripEsoMarkup(s)
    if not s or type(s) ~= "string" then return "" end
    return (s:gsub("|H%d+:[^|]-|h(.-)|h", "%1"):gsub("|[tT][%d%.%%]+:[%d%.%%]+:[^|]-|[tT]", ""):gsub("|[cC]%x%x%x%x%x%x", ""):gsub("|[rR]", ""))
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
        if raw ~= raw or raw == math.huge or raw == -math.huge or raw <= 0 or raw > 1e11 then return nil end
        local n = math.floor(raw + 0.5)
        return (n >= 100 and n <= 1e11) and n or nil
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
    if not val or val ~= val or val == math.huge or val == -math.huge or val <= 0 then return nil end
    local scaled = val * mult
    if scaled ~= scaled or scaled == math.huge or scaled > 1e11 then return nil end
    local gold = math.floor(scaled + 0.5)
    if gold < 100 or gold > 1e11 then return nil end
    return gold
end

function FR:ResolveBidGuildInfo(rawGuild, strict)
    if type(rawGuild) == "number" and (rawGuild ~= rawGuild or rawGuild == math.huge or rawGuild == -math.huge or rawGuild <= 0 or rawGuild ~= math.floor(rawGuild)) then
        return nil
    end
    local numId = tonumber(rawGuild)
    if numId and numId == numId and numId > 0 and numId < math.huge and numId == math.floor(numId) then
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
        if strict then return nil end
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

        -- Match player's real guilds (exact name, then exact short tag) BEFORE generic keyword checks
        if GetNumGuilds and GetGuildId and GetGuildName then
            local realGuilds = {}
            for i = 1, GetNumGuilds() do
                local gId = GetGuildId(i)
                local gName = GetGuildName(gId) or ""
                if gId and gId > 0 and gName ~= "" then
                    local gLow = string.lower(CleanStr(gName))
                    if gLow == lower then
                        return self:ResolveBidGuildInfo(gId)
                    end
                    table.insert(realGuilds, { id = gId, name = gName, low = gLow })
                end
            end
            for _, rg in ipairs(realGuilds) do
                local shortTag = rg.low:sub(1, 9)
                for _, meta in pairs(CANONICAL_GUILD_ALIASES) do
                    if meta.guildId == rg.id then
                        shortTag = string.lower(meta.shortName)
                        break
                    end
                end
                if shortTag == lower then
                    return self:ResolveBidGuildInfo(rg.id)
                end
            end
        end

        if lower:match("%f[%a]post%f[%A]") then return self:ResolveBidGuildInfo("post") end
        if lower:match("%f[%a]caravan%f[%A]") then return self:ResolveBidGuildInfo("caravan") end
        if lower:match("%f[%a]dealers?%f[%A]") then return self:ResolveBidGuildInfo("dealers") end

        if GetNumGuilds and GetGuildId and GetGuildName then
            local subMatch = nil
            local subMatchCount = 0
            for i = 1, GetNumGuilds() do
                local gId = GetGuildId(i)
                local gName = GetGuildName(gId) or ""
                if gName ~= "" and string.find(string.lower(gName), lower, 1, true) then
                    local hit = {
                        guildKey = tostring(gId),
                        guildId = gId,
                        guildName = gName,
                        shortName = gName:sub(1, 9),
                    }
                    if not strict then
                        return hit
                    end
                    subMatch = hit
                    subMatchCount = subMatchCount + 1
                end
            end
            if strict and subMatchCount == 1 then
                return subMatch
            end
        end
    end

    if strict then return nil end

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
        if self.CancelPendingBidAutoPort then self:CancelPendingBidAutoPort() end
        if self.HideBidCopilotBanner then self:HideBidCopilotBanner() end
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
        if self.savedVars.settings.bidTrailDryRun == nil then
            self.savedVars.settings.bidTrailDryRun = true
        end
        -- Unified 3-state Bid Mode: "auto" (submits on 'Bid on Trader' click), "confirm" (1-Click pre-fill), "dryrun" (0g)
        if self.savedVars.settings.bidTrailDryRun == true then
            self.savedVars.settings.bidTrailMode = "dryrun"
            self.savedVars.settings.bidTrailAutoBid = false
        elseif self.savedVars.settings.bidTrailMode == "confirm" then
            self.savedVars.settings.bidTrailAutoBid = false
        else
            self.savedVars.settings.bidTrailMode = "auto"
            self.savedVars.settings.bidTrailAutoBid = true
        end
    end

    return bt, curWeekStart, curWeekEnd
end

function FR:GetBidTrailMode()
    local s = self.savedVars and self.savedVars.settings
    if not s then return "dryrun" end
    if s.bidTrailDryRun == true or s.bidTrailMode == "dryrun" then
        return "dryrun"
    end
    if s.bidTrailMode == "confirm" then
        return "confirm"
    end
    return "auto"
end

function FR:SetBidTrailMode(mode)
    if not self.savedVars then return "dryrun" end
    if not self.savedVars.settings then self.savedVars.settings = {} end
    local s = self.savedVars.settings
    if mode == "dryrun" then
        s.bidTrailMode = "dryrun"
        s.bidTrailDryRun = true
        s.bidTrailAutoBid = false
    elseif mode == "confirm" then
        s.bidTrailMode = "confirm"
        s.bidTrailDryRun = false
        s.bidTrailAutoBid = false
    else
        mode = "auto"
        s.bidTrailMode = "auto"
        s.bidTrailDryRun = false
        s.bidTrailAutoBid = true
    end
    if self.UpdateWayfinderHUD then self:UpdateWayfinderHUD(true) end
    if self.UpdateBidsUI and self.consoleWindow and not self.consoleWindow:IsHidden() and self.bidsSubView == "bidplan" then
        self:UpdateBidsUI()
    end
    return mode
end

function FR:CycleBidTrailMode()
    local cur = self:GetBidTrailMode()
    local nxt
    if cur == "auto" then
        nxt = "confirm"
    elseif cur == "confirm" then
        nxt = "dryrun"
    else
        nxt = "auto"
    end
    self:SetBidTrailMode(nxt)
    if nxt == "auto" then
        self.PrintChat("Bid Mode: |c59E08AAUTO-BID|r (Clicking 'Bid on Trader' on an exact matched stall automatically places the planned bid; pauses on existing bids or War-Room alerts).")
    elseif nxt == "confirm" then
        self.PrintChat("Bid Mode: |cFFD7001-CLICK CO-PILOT|r (Pre-fills Guild & Gold in ESO's Bid dialog and waits for your click on Place Bid / [Bid]).")
    else
        self.PrintChat("Bid Mode: |c00FFCCDRY-RUN (0g)|r (Practice mode - zero gold spent; safe trail & auto-port testing).")
    end
    return nxt
end

function FR:NormalizeBidPlanEntry(raw, idxFallback, targetFlipOverride, weekStartOverride, strictGuild)
    if type(raw) ~= "table" then return nil end
    local traderRaw = CleanStr(raw.trader or raw.kioskName or raw.kiosk or "")
    if traderRaw == "" then return nil end

    local resolved = self.ResolveCanonicalKiosk and self:ResolveCanonicalKiosk(traderRaw, raw.city, raw.zone) or nil
    local trader = (resolved and resolved.matchedDirectory and resolved.trader) or traderRaw
    local dirInfo = (self.KIOSK_DIRECTORY and self.KIOSK_DIRECTORY[trader]) or {}
    local city = dirInfo.city or (resolved and resolved.city) or raw.city or "Tamriel"
    local zone = string.upper(dirInfo.zone or (resolved and resolved.zone) or raw.zone or "TAMRIEL")
    local isOutlaw = (dirInfo.isOutlaw == true) or (raw.isOutlaw == true)

    local rawGuildSpec = raw.guildId or raw.guildKey or raw.guildName or raw.guild
    local gInfo = self:ResolveBidGuildInfo(rawGuildSpec, strictGuild)
    if not gInfo then
        return nil, "Unrecognized guild: " .. tostring(rawGuildSpec or "")
    end
    local amount = self:ParseGoldAmount(raw.amount or raw.bidAmount or raw.bid) or 0
    if amount < 100 then return nil end

    local curWeekStart, curWeekEnd = self:GetCurrentTradeWeekBounds()
    local entryWeekStart = NormalizeTimestampSec(weekStartOverride or raw.weekStart)
    if entryWeekStart <= 0 then entryWeekStart = curWeekStart end
    local entryTargetFlip = NormalizeTimestampSec(targetFlipOverride or raw.targetFlipTs)
    if entryTargetFlip <= 0 then entryTargetFlip = curWeekEnd end

    local placedAmount = self:ParseGoldAmount(raw.placedAmount)
    if placedAmount == nil then
        local rawPlacedNum = tonumber(raw.placedAmount)
        if rawPlacedNum and rawPlacedNum == rawPlacedNum and rawPlacedNum ~= math.huge and rawPlacedNum >= 0 then
            placedAmount = math.floor(rawPlacedNum + 0.5)
        elseif raw.alreadyPlaced == true then
            placedAmount = amount
        end
    end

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
        placedAmount = placedAmount,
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
                titleColor = "FF5940",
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
    if manifest.dryRunDefault ~= nil and self.savedVars and self.savedVars.settings then
        if manifest.dryRunDefault == true then
            self:SetBidTrailMode("dryrun")
        elseif self:GetBidTrailMode() == "dryrun" then
            self:SetBidTrailMode("auto")
        end
    end
    if self.MarkSavedVarsDirty then self:MarkSavedVarsDirty("bid_plan_load") end

    self:CollectBidTrailData()
    if self.UpdateBidsUI and self.consoleWindow and not self.consoleWindow:IsHidden() and self.bidsSubView == "bidplan" then
        self:UpdateBidsUI()
    end
    if self.UpdateWayfinderHUD then self:UpdateWayfinderHUD(true) end

    if not silent then
        self.PrintChat(string.format("|cFFD700Fissal Bid Plan Loaded:|r %s - |c00FFCC%d bid stops|r ready! Open |cFF9900/fr bidplan|r or toggle Wayfinder -> Bid Trail.",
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

    local norm, normErr = self:NormalizeBidPlanEntry({
        guild = guildSpec,
        trader = traderName,
        amount = amount,
        notes = notes or "",
        priority = #bt.entries + 1,
        source = "manual",
    }, #bt.entries + 1, nil, nil, true)

    if not norm then
        return false, normErr or "Could not resolve trader name or guild."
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

    -- 1. Support single-line OR embedded FBP1 compact string inside a Markdown export block
    local trimmed = txt:gsub("^%s+", ""):gsub("%s+$", "")
    local embeddedFbp1 = nil
    if trimmed:sub(1, 5) == "FBP1|" then
        embeddedFbp1 = trimmed:match("^([^\n]+)")
    else
        for rawLine in string.gmatch(txt, "[^\n]+") do
            local cl = rawLine:gsub("^%s+", ""):gsub("%s+$", "")
            if cl:sub(1, 5) == "FBP1|" then
                embeddedFbp1 = cl
                break
            end
        end
    end

    if embeddedFbp1 then
        local body = embeddedFbp1:sub(6)
        for seg in string.gmatch(body, "[^;]+") do
            local gPart, rest = seg:match("^([^:]+):(.+)$")
            if gPart and rest then
                local tPart, aPart, nPart = rest:match("^([^=]+)=([^@]+)@?(.*)$")
                if tPart and aPart then
                    table.insert(lines, {
                        guild = StripEsoMarkup(gPart),
                        trader = StripEsoMarkup(tPart),
                        amount = StripEsoMarkup(aPart),
                        notes = StripEsoMarkup(nPart or ""),
                    })
                end
            end
        end
    else
        local function StripMdCell(rawCell)
            local s = CleanStr(StripEsoMarkup(rawCell))
            -- Strip outer Markdown bold/italic/code wrappers (e.g. **Post**, __1.25M__, `Atazha`)
            s = s:gsub("^%*%*(.-)%*%*$", "%1"):gsub("^__(.-)__$", "%1"):gsub("^`(.-)`$", "%1")
            return (CleanStr(s))
        end

        local function SplitPipeCells(str)
            local cells = {}
            local startPos = 1
            while true do
                local sep = string.find(str, "|", startPos, true)
                if not sep then
                    table.insert(cells, StripMdCell(str:sub(startPos)))
                    break
                end
                table.insert(cells, StripMdCell(str:sub(startPos, sep - 1)))
                startPos = sep + 1
            end
            return cells
        end

        local function ExtractBidCellAmount(cell)
            local c = StripMdCell(cell)
            -- Prefer exact integer gold in parens (e.g. "1.23M (1,234,567g)") before rounded shorthand
            local parenGold = c:match("%(%s*([%d,]+)%s*[gG]?%s*%)")
            if parenGold and self:ParseGoldAmount(parenGold) then
                return CleanStr(parenGold)
            end
            local lead = c:match("^([^%(]+)") or c
            return CleanStr(lead)
        end

        for line in string.gmatch(txt, "[^\n]+") do
            local cleanLine = StripEsoMarkup(line:gsub("^%s+", ""):gsub("%s+$", ""))
            local isItalicOrBullet = (cleanLine:sub(1, 1) == "*" and cleanLine:sub(1, 2) ~= "**")
            if cleanLine ~= "" and cleanLine:sub(1, 1) ~= "#" and cleanLine:sub(1, 2) ~= "--"
                and cleanLine:sub(1, 3) ~= "```" and not isItalicOrBullet
            then
                local parts = {}
                if string.find(cleanLine, "|", 1, true) then
                    -- Strip outer Markdown table pipes ("| col1 | col2 |") and preserve empty cells
                    local stripped = cleanLine:gsub("^|", ""):gsub("|$", "")
                    local rawCells = SplitPipeCells(stripped)
                    local isSep = (#rawCells > 0)
                    for _, cell in ipairs(rawCells) do
                        if cell ~= "" and not cell:match("^[:%-%s]+$") then
                            isSep = false
                        end
                        table.insert(parts, cell)
                    end
                    -- Skip Markdown separator rows ("|---:|---|---|") and header rows ("Guild | Trader")
                    if isSep then
                        parts = {}
                    elseif #parts >= 3 then
                        local p1Low = string.lower(parts[1] or "")
                        local p2Low = string.lower(parts[2] or "")
                        if (p1Low == "#" and p2Low == "guild") or (p1Low == "guild" and (p2Low == "trader" or p2Low == "kiosk")) then
                            parts = {}
                        elseif parts[1]:match("^%d+$") and #parts >= 5 then
                            -- 5-6 col Markdown table: | # | Guild | Trader | City (Zone) | Bid | Notes |
                            parts = { parts[2], parts[3], ExtractBidCellAmount(parts[5]), parts[6] or "" }
                        elseif #parts >= 5 and not self:ParseGoldAmount(ExtractBidCellAmount(parts[3])) and self:ParseGoldAmount(ExtractBidCellAmount(parts[4])) then
                            -- 5-col Markdown table without #: | Guild | Trader | City (Zone) | Bid | Notes |
                            parts = { parts[1], parts[2], ExtractBidCellAmount(parts[4]), parts[5] or "" }
                        elseif #parts >= 3 then
                            -- Standard 3-4 col pipe row: Post | Gals Fendyn | 1.25m | Notes
                            parts = { parts[1], parts[2], ExtractBidCellAmount(parts[3]), parts[4] or "" }
                        end
                    end
                elseif string.find(cleanLine, ",", 1, true) and not cleanLine:match("%d,%d%d%d") then
                    for p in string.gmatch(cleanLine, "[^,]+") do
                        table.insert(parts, StripMdCell(p))
                    end
                else
                    local gPart, tPart, aPart, nPart = cleanLine:match("^([^:]+):%s*([^=]+)=%s*([^%s]+)%s*(.*)$")
                    if gPart and tPart and aPart then
                        parts = { StripMdCell(gPart), StripMdCell(tPart), StripMdCell(aPart), StripMdCell(nPart or "") }
                    end
                end
                if #parts >= 3 and parts[1] ~= "" and parts[2] ~= "" then
                    local noteOut = parts[4] or ""
                    if noteOut == "-" then noteOut = "" end
                    table.insert(lines, {
                        guild = parts[1],
                        trader = parts[2],
                        amount = parts[3],
                        notes = noteOut,
                    })
                end
            end
        end
    end

    if #lines == 0 then
        return false, "No valid bid rows parsed. Paste a Markdown table, 'Post | Gals Fendyn | 1.25m | Notes', or FBP1|... string."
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
    local badGuilds = {}
    local badGuildSeen = {}
    for i, item in ipairs(lines) do
        local norm, normErr = self:NormalizeBidPlanEntry({
            guild = item.guild,
            trader = item.trader,
            amount = item.amount,
            notes = item.notes,
            priority = #imported + 1,
            source = "import",
        }, #imported + 1, nil, nil, true)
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
        elseif normErr then
            local gLabel = tostring(item.guild or "?")
            if not badGuildSeen[gLabel] then
                badGuildSeen[gLabel] = true
                table.insert(badGuilds, gLabel)
            end
        end
    end

    if addedCount == 0 then
        if #badGuilds > 0 then
            return false, "Unrecognized guild(s): " .. table.concat(badGuilds, ", ")
        end
        return false, "Parsed lines had invalid trader names or gold amounts (< 100g)."
    end

    if #badGuilds > 0 then
        self.PrintChat("|cFF5555Import Skipped Unrecognized Guild(s):|r " .. table.concat(badGuilds, ", "))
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

local function FormatGoldNum(n)
    local num = tonumber(n) or 0
    if num ~= num or num == math.huge or num == -math.huge then num = 0 end
    if ZO_LocalizeDecimalNumber then
        return ZO_LocalizeDecimalNumber(math.floor(num))
    end
    return tostring(math.floor(num))
end

local function IsFriendlyIkiiaGuild(guildId, guildName)
    local gId = tonumber(guildId)
    if gId and gId == gId and gId > 0 and gId < math.huge and FRIENDLY_IKIIA_GUILD_IDS[math.floor(gId)] then
        return true
    end
    local gLow = string.lower(CleanStr(tostring(guildName or "")))
    if gLow ~= "" and gLow:match("^i'kiia%f[%A]") then
        return true
    end
    return false
end

local function BuildCurrentKioskHoldersMap(self, curWeekStart)
    local minTs = tonumber(curWeekStart) or 0
    if minTs ~= minTs or minTs < 0 or minTs == math.huge then minTs = 0 end
    local holders = {}
    local function IngestTable(tbl, isLocal)
        if type(tbl) ~= "table" then return end
        for kName, rec in pairs(tbl) do
            if type(rec) == "table" then
                local rawName = CleanStr(rec.trader or kName or "")
                if rawName ~= "" then
                    local ts = NormalizeTimestampSec(rec.timestamp or rec.updatedAt)
                    if minTs <= 0 or ts >= minTs then
                        local res = self.ResolveCanonicalKiosk and self:ResolveCanonicalKiosk(rawName, rec.city, rec.zone) or nil
                        local canon = (res and res.matchedDirectory and res.trader) or rawName
                        local key = string.lower(canon)
                        local prev = holders[key]
                        local shouldUse = (not prev)
                            or (ts > prev.ts)
                            or (ts == prev.ts and isLocal and not prev.isLocal)
                        if shouldUse then
                            local gId = tonumber(rec.guildId) or 0
                            if gId ~= gId or gId == math.huge or gId < 0 then gId = 0 else gId = math.floor(gId) end
                            local gName = CleanStr(tostring(rec.guildName or ""))
                            local gLow = string.lower(gName)
                            local isVacant = (rec.isVacant == true) or (rec.isOpen == true)
                                or (gId == 0 and (gLow == "" or gLow == "none" or gLow == "empty" or gLow == "open"
                                    or gLow == "vacant" or gLow == "unhired" or gLow == "unclaimed"
                                    or gLow == "open spot" or gLow == "none (open spot)"))
                            holders[key] = {
                                guildId = isVacant and 0 or gId,
                                guildName = isVacant and "" or gName,
                                ts = ts,
                                isLocal = (isLocal == true),
                                isVacant = isVacant,
                            }
                        end
                    end
                end
            end
        end
    end
    IngestTable(self.SpreadsheetKiosks or (self.savedVars and self.savedVars.spreadsheetKiosks), false)
    IngestTable(self.savedVars and self.savedVars.kiosks, true)
    return holders
end

local function ResolveEscrowedBidOnKiosk(kioskInfo, isInteractedTrader, liveMatch, localMark, entry)
    local cExisting = (isInteractedTrader and kioskInfo and kioskInfo.existingBidIsOnThisKiosk == true)
        and (tonumber(kioskInfo.existingBidAmount) or 0) or 0
    if cExisting ~= cExisting or cExisting == math.huge or cExisting < 0 then cExisting = 0 end
    local liveAmt = (liveMatch and tonumber(liveMatch.amount)) or 0
    if liveAmt ~= liveAmt or liveAmt == math.huge or liveAmt < 0 then liveAmt = 0 end
    local localAmt = (type(localMark) == "table" and localMark.simulated ~= true and tonumber(localMark.amount)) or 0
    if localAmt ~= localAmt or localAmt == math.huge or localAmt < 0 then localAmt = 0 end
    local manifestAmt = 0
    if type(entry) == "table" then
        local mRaw = tonumber(entry.placedAmount)
        if mRaw and mRaw == mRaw and mRaw ~= math.huge and mRaw > 0 then
            manifestAmt = mRaw
        end
    end
    return math.floor(math.max(cExisting, liveAmt, localAmt, manifestAmt))
end

local function AddWarRoomWarning(row, code, severity, shortTag, message)
    if not row then return end
    row.warRoomWarnings = row.warRoomWarnings or {}
    table.insert(row.warRoomWarnings, {
        code = code,
        severity = severity,
        shortTag = shortTag,
        message = message,
    })
    row.hasWarRoomWarning = true
    local newPrio = WAR_ROOM_CODE_PRIORITY[code] or 99
    if not row._warRoomBestPrio or newPrio < row._warRoomBestPrio then
        row._warRoomBestPrio = newPrio
        row.warRoomPrimaryTag = shortTag
        row.warRoomPrimaryCode = code
        row.warRoomSummary = message
    end
    row._warRoomSeenCodes = row._warRoomSeenCodes or {}
    if not row._warRoomSeenCodes[code] then
        row._warRoomSeenCodes[code] = true
        row._warRoomTagList = row._warRoomTagList or {}
        table.insert(row._warRoomTagList, { prio = newPrio, tag = shortTag })
        table.sort(row._warRoomTagList, function(a, b) return a.prio < b.prio end)
        local tags = {}
        for _, item in ipairs(row._warRoomTagList) do
            table.insert(tags, item.tag)
        end
        row.warRoomBadgeStrip = table.concat(tags, " ")
    end
end

local function BuildWarRoomContext(self, bt, liveBids, curWeekStart)
    local ctx = {
        kioskHolders = BuildCurrentKioskHoldersMap(self, curWeekStart),
        redfurByTrader = {},
        redfurMaxByGuild = {},
        redfurInPlan = {},
        guildStallsByAmount = {},
        stallMetaByKey = {},
    }

    local function UpsertStall(gId, trader, amount, firstObservedTs, priority, isOutlaw, isPlanned)
        gId = tonumber(gId) or 0
        if gId <= 0 then return end
        local cleanTrader = CleanStr(trader or "")
        local traderLow = string.lower(cleanTrader)
        if traderLow == "" then return end
        local amt = tonumber(amount) or 0
        if amt ~= amt or amt == math.huge or amt < 0 then amt = 0 end
        amt = math.floor(amt)

        local key = self:MakeBidStopKey(gId, cleanTrader)
        local prev = ctx.stallMetaByKey[key]
        if not prev then
            prev = {
                key = key,
                guildId = gId,
                trader = cleanTrader,
                traderLower = traderLow,
                amount = amt,
                firstObservedTs = (firstObservedTs and firstObservedTs > 0) and firstObservedTs or 0,
                priority = priority,
                isOutlaw = (isOutlaw == true),
                isPlanned = (isPlanned == true),
            }
            ctx.stallMetaByKey[key] = prev
        else
            if amt > prev.amount then prev.amount = amt end
            if firstObservedTs and firstObservedTs > 0 then
                if prev.firstObservedTs <= 0 or firstObservedTs < prev.firstObservedTs then
                    prev.firstObservedTs = firstObservedTs
                end
            end
            if priority ~= nil and (prev.priority == nil or priority < prev.priority) then
                prev.priority = priority
            end
            if isOutlaw == true then prev.isOutlaw = true end
            if isPlanned == true then prev.isPlanned = true end
        end

        if REDFUR_TIER_RANK[gId] then
            if isPlanned then
                ctx.redfurInPlan[gId] = true
            end
            if prev.amount > (ctx.redfurMaxByGuild[gId] or 0) then
                ctx.redfurMaxByGuild[gId] = prev.amount
            end
            ctx.redfurByTrader[traderLow] = ctx.redfurByTrader[traderLow] or {}
            ctx.redfurByTrader[traderLow][gId] = {
                guildId = gId,
                guildShort = REDFUR_SHORT_BY_ID[gId] or tostring(gId),
                trader = prev.trader,
                amount = prev.amount,
            }
        end
    end

    if type(liveBids) == "table" then
        for _, lb in pairs(liveBids) do
            if type(lb) == "table" and lb.guildId and lb.trader then
                local dirInfo = (self.KIOSK_DIRECTORY and self.KIOSK_DIRECTORY[lb.trader]) or {}
                UpsertStall(lb.guildId, lb.trader, lb.amount, lb.firstObservedTs or lb.timestamp or 0, nil, dirInfo.isOutlaw == true, false)
            end
        end
    end

    if bt and type(bt.entries) == "table" then
        for idx, e in ipairs(bt.entries) do
            if type(e) == "table" then
                UpsertStall(e.guildId, e.trader, e.amount, 0, tonumber(e.priority) or idx, e.isOutlaw == true, true)
            end
        end
    end

    for _, meta in pairs(ctx.stallMetaByKey) do
        if meta.amount > 0 then
            ctx.guildStallsByAmount[meta.guildId] = ctx.guildStallsByAmount[meta.guildId] or {}
            local bucket = ctx.guildStallsByAmount[meta.guildId][meta.amount]
            if not bucket then
                bucket = {}
                ctx.guildStallsByAmount[meta.guildId][meta.amount] = bucket
            end
            table.insert(bucket, meta)
        end
    end

    for _, byAmt in pairs(ctx.guildStallsByAmount) do
        for _, bucket in pairs(byAmt) do
            if #bucket > 1 then
                table.sort(bucket, function(a, b)
                    local ta = (a.firstObservedTs > 0) and a.firstObservedTs or math.huge
                    local tb = (b.firstObservedTs > 0) and b.firstObservedTs or math.huge
                    if ta ~= tb then return ta < tb end
                    return a.traderLower < b.traderLower
                end)
            end
        end
    end

    return ctx
end

local function EvaluateRowWarRoomWarnings(row, ctx)
    if not row or not ctx then return end
    local traderLow = string.lower(CleanStr(row.trader or ""))
    if traderLow == "" then return end
    local gId = tonumber(row.guildId) or 0
    local meta = ctx.stallMetaByKey[row.key]
    local effectiveAmt = (meta and meta.amount) or (tonumber(row.amount) or 0)
    local myFirstTs = (meta and meta.firstObservedTs) or 0
    row.firstObservedTs = myFirstTs

    -- 1. Friendly I'kiia Shield (non-blocking)
    local holder = ctx.kioskHolders[traderLow]
    if holder and not holder.isVacant and holder.guildId ~= gId and IsFriendlyIkiiaGuild(holder.guildId, holder.guildName) then
        local hName = (holder.guildName ~= "" and holder.guildName) or FRIENDLY_IKIIA_GUILD_IDS[holder.guildId] or "I'kiia"
        AddWarRoomWarning(
            row,
            "IKIIA_FRIENDLY",
            "danger",
            "|cFF66CC[I'KIIA]|r",
            string.format("Friendly Shield: %s holds %s - avoid bidding against I'kiia!", hName, row.trader or "?")
        )
    end

    -- 2. Redfur Self-Collision & Tier Inversion (865409 Dealers > 788815 Post > 822467 Caravan)
    local myRank = REDFUR_TIER_RANK[gId]
    if myRank then
        local sameStallInversionWith = {}
        local stallMap = ctx.redfurByTrader[traderLow]
        if stallMap then
            local otherGuilds = {}
            for oGid, oInfo in pairs(stallMap) do
                if oGid ~= gId then
                    table.insert(otherGuilds, oInfo)
                end
            end
            table.sort(otherGuilds, function(a, b)
                return (REDFUR_TIER_RANK[a.guildId] or 0) > (REDFUR_TIER_RANK[b.guildId] or 0)
            end)
            for _, other in ipairs(otherGuilds) do
                local otherRank = REDFUR_TIER_RANK[other.guildId] or 0
                local myShort = REDFUR_SHORT_BY_ID[gId] or row.guildShort or "Redfur"
                if myRank < otherRank and effectiveAmt >= other.amount then
                    sameStallInversionWith[other.guildId] = true
                    AddWarRoomWarning(
                        row,
                        "REDFUR_TIER_INVERSION",
                        "danger",
                        "|cFF5555[TIER!]|r",
                        string.format("Tier Inversion + Collision: %s (%sg) >= %s (%sg) on %s (Dealers > Post > Caravan)!",
                            myShort, FormatGoldNum(effectiveAmt), other.guildShort, FormatGoldNum(other.amount), row.trader or "?")
                    )
                elseif myRank > otherRank and other.amount >= effectiveAmt then
                    sameStallInversionWith[other.guildId] = true
                    AddWarRoomWarning(
                        row,
                        "REDFUR_TIER_INVERSION",
                        "danger",
                        "|cFF5555[TIER!]|r",
                        string.format("Tier Inversion + Collision: %s (%sg) >= %s (%sg) on %s (Dealers > Post > Caravan)!",
                            other.guildShort, FormatGoldNum(other.amount), myShort, FormatGoldNum(effectiveAmt), row.trader or "?")
                    )
                else
                    AddWarRoomWarning(
                        row,
                        "REDFUR_COLLISION",
                        "warn",
                        "|cFF8833[COLLIDE]|r",
                        string.format("Redfur Self-Collision: %s (%sg) and %s (%sg) both target %s!",
                            myShort, FormatGoldNum(effectiveAmt), other.guildShort, FormatGoldNum(other.amount), row.trader or "?")
                    )
                end
            end
        end

        -- Cross-stall tier inversion (Caravan >= Post top tier, or lower tier >= planned higher tier)
        if gId == REDFUR_CARAVAN_ID and not sameStallInversionWith[REDFUR_POST_ID] then
            local postMax = ctx.redfurMaxByGuild[REDFUR_POST_ID] or 0
            if postMax > 0 and (ctx.redfurInPlan[REDFUR_POST_ID] or postMax > 10000) and effectiveAmt >= postMax then
                AddWarRoomWarning(
                    row,
                    "REDFUR_TIER_INVERSION",
                    "danger",
                    "|cFF5555[TIER!]|r",
                    string.format("Tier Inversion: Caravan (%sg) >= Post top bid (%sg) - Post outranks Caravan!",
                        FormatGoldNum(effectiveAmt), FormatGoldNum(postMax))
                )
            end
        end
        if gId == REDFUR_CARAVAN_ID and not sameStallInversionWith[REDFUR_DEALERS_ID] then
            local dealersMax = ctx.redfurMaxByGuild[REDFUR_DEALERS_ID] or 0
            if dealersMax > 0 and ctx.redfurInPlan[REDFUR_DEALERS_ID] and effectiveAmt >= dealersMax then
                AddWarRoomWarning(
                    row,
                    "REDFUR_TIER_INVERSION",
                    "danger",
                    "|cFF5555[TIER!]|r",
                    string.format("Tier Inversion: Caravan (%sg) >= Dealers top bid (%sg) - Dealers outranks Caravan!",
                        FormatGoldNum(effectiveAmt), FormatGoldNum(dealersMax))
                )
            end
        end
        if gId == REDFUR_POST_ID and not sameStallInversionWith[REDFUR_DEALERS_ID] then
            local dealersMax = ctx.redfurMaxByGuild[REDFUR_DEALERS_ID] or 0
            if dealersMax > 0 and ctx.redfurInPlan[REDFUR_DEALERS_ID] and effectiveAmt >= dealersMax then
                AddWarRoomWarning(
                    row,
                    "REDFUR_TIER_INVERSION",
                    "danger",
                    "|cFF5555[TIER!]|r",
                    string.format("Tier Inversion: Post (%sg) >= Dealers top bid (%sg) - Dealers outranks Post!",
                        FormatGoldNum(effectiveAmt), FormatGoldNum(dealersMax))
                )
            end
        end
    end

    -- 3. Chronological Tie-Break Trap (exact gold ties across stalls for the same guild)
    local byAmt = ctx.guildStallsByAmount[gId]
    local bucket = byAmt and effectiveAmt > 0 and byAmt[effectiveAmt] or nil
    if bucket and #bucket > 1 then
        local seenTieKey = {}
        for _, other in ipairs(bucket) do
            if other.traderLower ~= traderLow and not seenTieKey[other.traderLower] then
                seenTieKey[other.traderLower] = true
                if other.firstObservedTs > 0 and (myFirstTs == 0 or other.firstObservedTs < myFirstTs) then
                    AddWarRoomWarning(
                        row,
                        "TIE_BREAK_TRAP",
                        "warn",
                        "|cFFCC33[TIE]|r",
                        string.format("Tie-Break Trap (%sg): Earlier bid on %s beats %s chronologically - offset gold to protect order!",
                            FormatGoldNum(effectiveAmt), other.trader, row.trader or "?")
                    )
                elseif myFirstTs > 0 and (other.firstObservedTs == 0 or myFirstTs < other.firstObservedTs) then
                    AddWarRoomWarning(
                        row,
                        "TIE_BREAK_TRAP",
                        "warn",
                        "|cFFCC33[TIE]|r",
                        string.format("Tie-Break Trap (%sg): Earlier bid on %s jumps ahead of %s on exact gold ties!",
                            FormatGoldNum(effectiveAmt), row.trader or "?", other.trader)
                    )
                elseif myFirstTs > 0 and other.firstObservedTs > 0 and myFirstTs == other.firstObservedTs then
                    AddWarRoomWarning(
                        row,
                        "TIE_BREAK_TRAP",
                        "warn",
                        "|cFFCC33[TIE]|r",
                        string.format("Chrono Tie (%sg): Exact gold tie with %s - verify tie-break order or offset gold.",
                            FormatGoldNum(effectiveAmt), other.trader)
                    )
                end
            end
        end
    end
end

local function EvaluateRouteOrderTieBreakTraps(allRows, stats)
    if type(allRows) ~= "table" or #allRows < 2 then return end
    for i = 1, #allRows - 1 do
        local r1 = allRows[i]
        if r1 and not r1.isPlaced and (r1.firstObservedTs or 0) == 0 and (r1.amount or 0) > 0 then
            for j = i + 1, #allRows do
                local r2 = allRows[j]
                if r2 and not r2.isPlaced and (r2.firstObservedTs or 0) == 0
                    and r1.guildId == r2.guildId and r1.amount == r2.amount
                    and string.lower(CleanStr(r1.trader or "")) ~= string.lower(CleanStr(r2.trader or ""))
                then
                    local prioInverted = (tonumber(r2.priority) or j) < (tonumber(r1.priority) or i)
                    local outlawBeforeOverland = (r1.isOutlaw == true) and (r2.isOutlaw ~= true)
                    if prioInverted or outlawBeforeOverland then
                        local had1 = r1.hasWarRoomWarning == true
                        local had2 = r2.hasWarRoomWarning == true
                        AddWarRoomWarning(
                            r1,
                            "TIE_BREAK_TRAP",
                            "warn",
                            "|cFFCC33[TIE]|r",
                            string.format("Tie-Break Order (%sg): Route visits %s before higher-priority %s - offset gold or bid %s first!",
                                FormatGoldNum(r1.amount), r1.trader or "?", r2.trader or "?", r2.trader or "?")
                        )
                        AddWarRoomWarning(
                            r2,
                            "TIE_BREAK_TRAP",
                            "warn",
                            "|cFFCC33[TIE]|r",
                            string.format("Tie-Break Order (%sg): Route visits %s earlier - it will win ties over %s unless gold is offset!",
                                FormatGoldNum(r2.amount), r1.trader or "?", r2.trader or "?")
                        )
                        if stats then
                            if not had1 then stats.warRoomWarningCount = (stats.warRoomWarningCount or 0) + 1 end
                            if not had2 then stats.warRoomWarningCount = (stats.warRoomWarningCount or 0) + 1 end
                        end
                    end
                end
            end
        end
    end
end

function FR:BuildCurrentWeekLiveBidsLookup()
    local liveMap = {}
    local curWeekStart = self.GetTuesdayTradeWeek and self:GetTuesdayTradeWeek(GetTimeStamp()) or 0
    if not self.savedVars or not self.savedVars.staff or not self.savedVars.staff.bids then
        return liveMap
    end
    for _, b in pairs(self.savedVars.staff.bids) do
        if type(b) == "table" then
            local ts = NormalizeTimestampSec(b.timestamp)
            if ts >= curWeekStart then
                local statusStr = string.lower(tostring(b.status or ""))
                if not string.find(statusStr, "refund", 1, true) then
                    local rawKiosk = CleanStr(b.kioskName or "")
                    local res = self.ResolveCanonicalKiosk and self:ResolveCanonicalKiosk(rawKiosk) or nil
                    local canonTrader = (res and res.matchedDirectory and res.trader) or rawKiosk
                    local gId = tonumber(b.guildId)
                    if canonTrader ~= "" and gId and gId == gId and gId > 0 and gId < math.huge then
                        gId = math.floor(gId)
                        local rawAmt = tonumber(b.amount)
                        local amt = (rawAmt and rawAmt == rawAmt and rawAmt > 0 and rawAmt < math.huge) and math.floor(rawAmt) or 0
                        local bidder = CleanStr(tostring(b.bidder or "Officer"))
                        if bidder == "" then bidder = "Officer" end
                        local key = self:MakeBidStopKey(gId, canonTrader)
                        local prev = liveMap[key]
                        if not prev then
                            liveMap[key] = {
                                guildId = gId,
                                trader = canonTrader,
                                amount = amt,
                                timestamp = ts,
                                firstObservedTs = ts,
                                bidder = bidder,
                            }
                        else
                            local firstTs = prev.firstObservedTs or prev.timestamp or 0
                            if ts > 0 and (firstTs <= 0 or ts < firstTs) then
                                firstTs = ts
                            end
                            local shouldReplace = (amt > prev.amount)
                                or (amt == prev.amount and ts > prev.timestamp)
                                or (amt == prev.amount and ts == prev.timestamp and bidder < (prev.bidder or ""))
                            if shouldReplace then
                                prev.amount = amt
                                prev.timestamp = ts
                                prev.bidder = bidder
                            end
                            prev.firstObservedTs = firstTs
                        end
                    end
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
            local ex = tonumber(existingBidAmount) or 0
            if ex ~= ex or ex == math.huge or ex < 0 then ex = 0 end
            info.existingBidAmount = ex
            if type(ret3) == "boolean" then
                info.existingBidIsOnThisKiosk = ret3
                if type(ret4) == "string" and info.existingBidKioskName == "" then
                    info.existingBidKioskName = CleanStr(ret4)
                elseif type(ret4) == "number" and ret4 == ret4 and ret4 >= 0 and ret4 < math.huge then
                    info.weeklyBidsMade = math.floor(ret4)
                end
                if type(ret5) == "number" and info.weeklyBidsMade == nil and ret5 == ret5 and ret5 >= 0 and ret5 < math.huge then
                    info.weeklyBidsMade = math.floor(ret5)
                end
            elseif type(ret3) == "number" then
                -- Native ESO C++ signature: GetKioskGuildInfo(guildId) -> bankedMoney, existingBidOnThisKiosk, numTotalBids, queryResult
                if ret3 == ret3 and ret3 >= 0 and ret3 < math.huge then
                    info.weeklyBidsMade = math.floor(ret3)
                end
                if ex > 0 then
                    info.existingBidIsOnThisKiosk = true
                end
            elseif type(ret3) == "string" then
                info.existingBidKioskName = CleanStr(ret3)
                if type(ret4) == "number" and ret4 == ret4 and ret4 >= 0 and ret4 < math.huge then
                    info.weeklyBidsMade = math.floor(ret4)
                end
            elseif ex > 0 then
                info.existingBidIsOnThisKiosk = true
            end
            if info.weeklyBidsMade ~= nil and info.weeklyBidsMade > 0 then
                self:RecordLiveWeeklyBidsMade(guildId, info.weeklyBidsMade, true)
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
            if e and e.guildId == gId then
                local mPlacedAmt = tonumber(e.placedAmount)
                local hasManifestBid = (e.alreadyPlaced == true and (mPlacedAmt == nil or mPlacedAmt > 0))
                    or (mPlacedAmt ~= nil and mPlacedAmt == mPlacedAmt and mPlacedAmt < math.huge and mPlacedAmt > 0)
                if hasManifestBid then
                    AddTrader(e.trader)
                end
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
    local warRoomCtx = BuildWarRoomContext(self, bt, liveBids, curWeekStart)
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
        warRoomWarningCount = 0,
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
        local entryAmt = tonumber(entry.amount) or 0
        local liveMatch = liveBids[entry.key]
        local liveAmt = (liveMatch and tonumber(liveMatch.amount)) or 0
        local liveCovers = (liveMatch ~= nil) and (liveAmt >= entryAmt)

        local localMark = bt.placedKeys[entry.key]
        local localCovers = false
        if type(localMark) == "table" then
            if localMark.manual == true then
                localCovers = true
            else
                local localAmt = tonumber(localMark.amount)
                if localAmt ~= nil and localAmt == localAmt and localAmt ~= math.huge then
                    localCovers = (localAmt >= entryAmt)
                else
                    localCovers = true
                end
            end
        end

        local manifestPlacedAmt = tonumber(entry.placedAmount)
        if not manifestPlacedAmt or manifestPlacedAmt ~= manifestPlacedAmt or manifestPlacedAmt == math.huge or manifestPlacedAmt < 0 then
            manifestPlacedAmt = nil
        end
        local manifestCovers = (entry.alreadyPlaced == true) and (manifestPlacedAmt == nil or manifestPlacedAmt >= entryAmt)

        local isPlaced = liveCovers or localCovers or manifestCovers
        local placedSource = nil
        if liveCovers then
            placedSource = "Live (" .. (liveMatch.bidder or "ESO") .. ")"
        elseif manifestCovers then
            placedSource = "Placed (" .. ((entry.placedBy ~= "" and entry.placedBy) or "Relay") .. ")"
        elseif localCovers then
            placedSource = localMark.simulated and "Dry-Run OK"
                or (localMark.manual and "Marked Done" or "Co-Pilot OK")
        end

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
        local traderLow = string.lower(CleanStr(entry.trader or ""))
        local inKnownTraders = (traderLow ~= "" and capMeta.knownTraders and capMeta.knownTraders[traderLow] == true) or false
        local isLiveRaise = (liveMatch ~= nil) and (liveAmt > 0) and (liveAmt < entryAmt)
        local isManifestRaise = (not isPlaced) and (manifestPlacedAmt ~= nil and manifestPlacedAmt > 0 and manifestPlacedAmt < entryAmt)
        local isBidRaise = (existingBidIsOnThisKiosk == true)
            or isLiveRaise
            or isManifestRaise
            or ((not isPlaced) and inKnownTraders)
        local isGuildCapped = (not isPlaced) and (activeBids >= maxBids) and (not isBidRaise)

        local escrowedBidAmount = ResolveEscrowedBidOnKiosk(kioskInfo, isInteractedTrader, liveMatch, localMark, entry)
        local requiredBankGold = (isBidRaise and escrowedBidAmount > 0)
            and math.max(0, entryAmt - escrowedBidAmount)
            or entryAmt
        local displayExistingBid = (escrowedBidAmount > 0) and escrowedBidAmount or existingBidAmount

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
            amount = entryAmt,
            priority = tonumber(entry.priority) or i,
            notes = entry.notes or "",
            source = entry.source or "manual",
            isPlaced = isPlaced,
            isBidRaise = isBidRaise,
            isGuildCapped = isGuildCapped,
            guildActiveBids = activeBids,
            guildMaxBids = maxBids,
            isLiveConfirmed = liveCovers,
            placedSource = placedSource,
            liveAmount = liveMatch and liveMatch.amount or nil,
            firstObservedTs = liveMatch and liveMatch.firstObservedTs or 0,
            escrowedBidAmount = escrowedBidAmount,
            requiredBankGold = requiredBankGold,
            teleport = primaryTp,
            altMethods = altMethods,
            bankGold = bankGold,
            existingBidAmount = displayExistingBid,
            existingBidKioskName = existingBidKioskName,
            existingBidIsOnThisKiosk = existingBidIsOnThisKiosk,
            hasBidPerm = hasPerm,
            candidates = hubSpec.candidates,
            bidEntry = entry,
            warRoomWarnings = {},
            hasWarRoomWarning = false,
            warRoomPrimaryTag = nil,
            warRoomBadgeStrip = nil,
            warRoomSummary = nil,
        }

        EvaluateRowWarRoomWarnings(row, warRoomCtx)

        stats.total = stats.total + 1
        stats.totalGold = stats.totalGold + row.amount
        if row.hasWarRoomWarning then
            stats.warRoomWarningCount = stats.warRoomWarningCount + 1
        end
        if isPlaced then
            stats.placed = stats.placed + 1
        elseif isGuildCapped then
            stats.capped = stats.capped + 1
        else
            stats.remaining = stats.remaining + 1
            stats.remainingGold = stats.remainingGold + row.requiredBankGold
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
            gs.remainingGold = gs.remainingGold + row.requiredBankGold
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

    EvaluateRouteOrderTieBreakTraps(allRows, stats)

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

    local prevTargetKey = self._bidTrailTargetKey
    local prevNavActive = self._bidNavigatorActive
    local prevWayfinderMode = self.wayfinderMode
    local prevHudEnabled = self._speedrunHudEnabled
    local settings = self.savedVars and self.savedVars.settings
    local prevShowHud = settings and settings.showHud
    local prevShowHudConfigured = settings and settings.showHudConfigured
    local prevHudCollapsed = settings and settings.hudCollapsed

    self._bidPortSeq = (self._bidPortSeq or 0) + 1
    local portSeq = self._bidPortSeq
    local rolledBack = false
    local modeApplied = false

    local function RollbackWayfinderState()
        if rolledBack or self._bidPortSeq ~= portSeq then
            return
        end
        rolledBack = true
        self._bidTrailTargetKey = prevTargetKey
        self._bidNavigatorActive = prevNavActive
        self._speedrunHudEnabled = prevHudEnabled
        self.wayfinderMode = prevWayfinderMode
        if modeApplied then
            if settings then
                settings.showHud = prevShowHud
                settings.showHudConfigured = prevShowHudConfigured
                settings.hudCollapsed = prevHudCollapsed
            end
            if self.SetWayfinderMode then
                self:SetWayfinderMode(prevWayfinderMode or "status", false)
                if prevWayfinderMode == nil then
                    self.wayfinderMode = nil
                end
            elseif self.UpdateWayfinderHUD then
                self:UpdateWayfinderHUD(true)
            end
        end
    end

    self._bidTrailTargetKey = stopRow.key
    self._bidNavigatorActive = true
    self.wayfinderMode = "bidtrail"

    local ok = self:ExecuteHubTeleport(stopRow, chosenMethod, {
        onAbort = function(reason)
            RollbackWayfinderState(reason)
        end,
    })
    if ok then
        if not rolledBack and self._bidPortSeq == portSeq then
            modeApplied = true
            if self.SetWayfinderMode then
                self:SetWayfinderMode("bidtrail", true)
            end
        end
    else
        RollbackWayfinderState("sync_failed")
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

function FR:CancelPendingBidAutoPort(silent)
    EVENT_MANAGER:UnregisterForUpdate(BID_AUTOPORT_TIMER)
    if self._bidAutoPortPending then
        self._bidAutoPortPending = nil
        self._bidAutoPortRemaining = nil
        self._bidAutoPortWaitingMove = nil
        self._bidAutoPortWaitSec = nil
        if not silent then
            self.PrintChat("|cFFAA00Bid Navigator:|r Auto-port cancelled.")
        end
        if self.UpdateWayfinderHUD then self:UpdateWayfinderHUD(true) end
    end
end

function FR:ScheduleBidAutoPortToNext(nextStop)
    if not nextStop then return end
    local settings = (self.savedVars and self.savedVars.settings) or {}
    if settings.bidTrailAutoPort == false then return end

    self:CancelPendingBidAutoPort(true)
    self._bidAutoPortPending = nextStop
    self._bidAutoPortRemaining = 2.0
    self._bidAutoPortWaitingMove = false
    self._bidAutoPortWaitSec = 0
    self.PrintChat(string.format("|c00FFCCBid Navigator:|r Next stop -> |cFFD700%s (%s)|r for |cFFFFFF%s|r. Auto-porting in 2s (stand still, touch any Wayshrine for 0g, or click Cancel)...",
        nextStop.trader, nextStop.city, nextStop.guildShort))
    if self.UpdateWayfinderHUD then self:UpdateWayfinderHUD(true) end

    EVENT_MANAGER:RegisterForUpdate(BID_AUTOPORT_TIMER, 250, function()
        if not self._bidAutoPortPending then
            EVENT_MANAGER:UnregisterForUpdate(BID_AUTOPORT_TIMER)
            return
        end
        if (self.wayfinderMode or "status") ~= "bidtrail" then
            self:CancelPendingBidAutoPort(true)
            return
        end
        self._bidAutoPortRemaining = (self._bidAutoPortRemaining or 0) - 0.25
        if self._bidAutoPortRemaining <= 0 then
            if IsUnitInCombat and IsUnitInCombat("player") then
                self._bidAutoPortPending = nil
                self._bidAutoPortRemaining = nil
                self._bidAutoPortWaitingMove = nil
                self._bidAutoPortWaitSec = nil
                EVENT_MANAGER:UnregisterForUpdate(BID_AUTOPORT_TIMER)
                self.PrintChat("|cFFAA00Bid Navigator:|r In combat - auto-port paused. Click Port in Wayfinder HUD or use a Wayshrine when clear.")
                if self.UpdateWayfinderHUD then self:UpdateWayfinderHUD(true) end
                return
            end
            if IsPlayerMoving and IsPlayerMoving() then
                -- Hold smoothly while player walks away from the stall instead of aborting on the first step!
                self._bidAutoPortWaitingMove = true
                self._bidAutoPortWaitSec = (self._bidAutoPortWaitSec or 0) + 0.25
                if self._bidAutoPortWaitSec >= 10.0 then
                    self._bidAutoPortPending = nil
                    self._bidAutoPortRemaining = nil
                    self._bidAutoPortWaitingMove = nil
                    self._bidAutoPortWaitSec = nil
                    EVENT_MANAGER:UnregisterForUpdate(BID_AUTOPORT_TIMER)
                    self.PrintChat("|cFFAA00Bid Navigator:|r Auto-port paused while moving - click Port on HUD or touch any Wayshrine for 0g travel.")
                    if self.UpdateWayfinderHUD then self:UpdateWayfinderHUD(true) end
                    return
                end
                if self.UpdateWayfinderHUD then self:UpdateWayfinderHUD(true) end
                return
            end
            local targetStop = self._bidAutoPortPending
            self._bidAutoPortPending = nil
            self._bidAutoPortRemaining = nil
            self._bidAutoPortWaitingMove = nil
            self._bidAutoPortWaitSec = nil
            EVENT_MANAGER:UnregisterForUpdate(BID_AUTOPORT_TIMER)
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

local function GetNativeBidDialogObject()
    if BID_ON_KIOSK_DIALOG then return BID_ON_KIOSK_DIALOG end
    if SYSTEMS and SYSTEMS.GetKeyboardObject then
        local ok, obj = pcall(SYSTEMS.GetKeyboardObject, SYSTEMS, "guildKioskBid")
        if ok and obj then return obj end
    end
    if GUILD_KIOSK_BID_WINDOW then return GUILD_KIOSK_BID_WINDOW end
    return nil
end

function FR:AnchorBidCopilotBanner(isBidWindowOpen)
    local ban = self.bidCopilotBanner
    if not ban then return end
    ban:ClearAnchors()
    if isBidWindowOpen then
        local nativeObj = GetNativeBidDialogObject()
        local dlg = ZO_GuildKioskBidDialog or (nativeObj and nativeObj.control)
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
    closeBtn:SetText("X")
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

    if self.ApplyPopupDrawOrder then
        self:ApplyPopupDrawOrder(ban, DT_HIGH, (self.POPUP_DRAW_LEVELS and self.POPUP_DRAW_LEVELS.bidCopilotBanner) or 5000)
    else
        if ban.SetDrawTier and DT_HIGH then ban:SetDrawTier(DT_HIGH) end
        if ban.SetDrawLayer and DL_CONTROLS then ban:SetDrawLayer(DL_CONTROLS) end
        if ban.SetDrawLevel then ban:SetDrawLevel(5000) end
    end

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

    local tag = isSimulated and "|c00FFCC[DRY-RUN OK]|r" or "|c59E08A[BID PLACED OK]|r"
    self.PrintChat(string.format("%s |cFFFFFF%s|r -> |cFFD700%sg|r on |c00FFCC%s|r (%s)",
        tag, stop.guildName, ZO_LocalizeDecimalNumber(stop.amount), stop.trader, stop.city))

    -- Check if another guild has a planned bid at this SAME trader NPC (fallback to stop.trader if native Accept already closed interaction)
    local interactName = GetUnitName and GetUnitName("interact") or ""
    local checkTraderName = (interactName ~= "" and interactName) or (stop.trader or "")
    local sameTraderMatches = self:FindMatchingUnplacedBidsForTrader(checkTraderName)
    if #sameTraderMatches > 0 then
        if interactName ~= "" then
            self:UpdateBidCopilotBannerForInteract(interactName, self._inKioskBidWindow == true)
        else
            self:HideBidCopilotBanner()
            local nxtSame = sameTraderMatches[1]
            self.PrintChat(string.format("|cFFD700Another guild planned on %s:|r Talk to |c00FFCC%s|r again for |cFFFFFF%s|r (%sg)!",
                checkTraderName, nxtSame.trader or checkTraderName, nxtSame.guildShort or "Guild", ZO_LocalizeDecimalNumber(nxtSame.amount or 0)))
        end
        return
    end

    -- If submitted via Fissal's 1-Click [Bid] button (native dialog still open), cleanly close ESO's bid dialog
    if not isSimulated and self._inKioskBidWindow then
        if ZO_Dialogs_ReleaseDialog then
            pcall(ZO_Dialogs_ReleaseDialog, "BID_ON_KIOSK")
        end
        if INTERACT_WINDOW and INTERACT_WINDOW.EndInteraction and ZO_BID_ON_KIOSK_INTERACTION then
            pcall(INTERACT_WINDOW.EndInteraction, INTERACT_WINDOW, ZO_BID_ON_KIOSK_INTERACTION)
        end
    end

    self:HideBidCopilotBanner()

    -- Find next unplaced stop across the plan
    local nextStop = self:GetNextUnplacedBidStop(stop.key)
    if not nextStop then
        self.PrintChat("|c59E08A* ALL PLANNED BIDS COMPLETE!|r Every stop on your Bid Trail is checked off.")
        if self.UpdateWayfinderHUD then self:UpdateWayfinderHUD(true) end
        return
    end

    self._bidTrailTargetKey = nextStop.key
    if self.UpdateWayfinderHUD then self:UpdateWayfinderHUD(true) end

    -- Avoid paid recall to the exact same city's wayshrine when moving from town -> same city's Outlaws Refuge
    local function BaseCityKey(hubKeyStr)
        local s = tostring(hubKeyStr or "")
        s = s:gsub("%s*%-+%s*refuge$", ""):gsub("%s*%-+%s*thieves den$", "")
        return s
    end
    local sameCityRefugeWalk = (nextStop.hubKey ~= stop.hubKey)
        and (BaseCityKey(nextStop.hubKey) == BaseCityKey(stop.hubKey))
        and (nextStop.teleport and nextStop.teleport.kind == "wayshrine")

    -- If next stop is in a DIFFERENT hub/city (and not a same-city walk to Refuge) and Auto-Port is ON, schedule smooth 2s auto-port!
    if nextStop.hubKey ~= stop.hubKey and not sameCityRefugeWalk then
        self:ScheduleBidAutoPortToNext(nextStop)
    else
        self.PrintChat(string.format("|c00FFCCNext Local Stall:|r Follow 3D trail to |cFFD700%s|r (%s) for |cFFFFFF%s|r (%sg)!",
            nextStop.trader, nextStop.city or "?", nextStop.guildShort, ZO_LocalizeDecimalNumber(nextStop.amount)))
    end
end

function FR:SubmitPlannedGuildKioskBid(stop)
    if not stop then return false end
    if self._bidSubmitInFlight then return false end
    if not self._inKioskBidWindow then
        self.PrintChat("|cFFAA00Open the trader's 'Bid on Trader' window first before submitting!|r")
        return false
    end

    local nowTs = GetTimeStamp and GetTimeStamp() or 0
    local stopFlipTs = NormalizeTimestampSec(stop.targetFlipTs)
    if stopFlipTs > 0 and nowTs >= stopFlipTs then
        self.PrintChat("|cFF5555Blocked Expired Bid Stop:|r This planned bid targeted a Tuesday flip that has already passed.")
        self:HideBidCopilotBanner()
        return false
    end

    local settings = (self.savedVars and self.savedVars.settings) or {}
    if settings.bidTrailDryRun == true then
        self.PrintChat("|c00FFCCDry-Run mode is ON - no live gold bid was submitted.|r")
        return false
    end

    if not stop.guildId or stop.guildId <= 0 then
        self.PrintChat("|cFF5555Cannot bid: Guild ID could not be resolved.|r")
        return false
    end
    local bidAmt = tonumber(stop.amount)
    if not bidAmt or bidAmt ~= bidAmt or bidAmt == math.huge or bidAmt == -math.huge or bidAmt < 100 or bidAmt > 1e11 then
        self.PrintChat("|cFF5555Cannot bid: Invalid bid amount.|r")
        return false
    end
    bidAmt = math.floor(bidAmt)
    stop.amount = bidAmt
    if DoesPlayerHaveGuildPermission and not DoesPlayerHaveGuildPermission(stop.guildId, GUILD_PERMISSION_GUILD_KIOSK_BID) then
        self.PrintChat(string.format("|cFF5555Permission Denied:|r You do not have kiosk bidding permission in %s.", stop.guildName))
        return false
    end

    local kioskInfo = self:GetVerifiedGuildKioskInfo(stop.guildId)
    local bt, curWeekStart = self:EnsureBidTrailState()
    local liveBids = self:BuildCurrentWeekLiveBidsLookup()
    local activeBids, maxBids, knownTraders = self:GetGuildActiveBidCount(stop.guildId, curWeekStart, liveBids, bt)
    if kioskInfo and kioskInfo.weeklyBidsMade ~= nil then
        activeBids = math.max(activeBids, tonumber(kioskInfo.weeklyBidsMade) or 0)
    end
    local stopKey = stop.key or self:MakeBidStopKey(stop.guildId, stop.trader)
    local liveMatch = liveBids[stopKey]
    local liveAmt = (liveMatch and tonumber(liveMatch.amount)) or 0
    local traderLow = string.lower(CleanStr(stop.trader or ""))
    local inKnownTraders = (traderLow ~= "" and knownTraders and knownTraders[traderLow] == true) or false
    local existingBidIsOnThisKiosk = (kioskInfo and kioskInfo.existingBidIsOnThisKiosk == true)
        or (stop.existingBidIsOnThisKiosk == true)
    local isBidRaise = existingBidIsOnThisKiosk
        or (stop.isBidRaise == true)
        or (liveAmt > 0 and liveAmt < bidAmt)
        or inKnownTraders

    if activeBids >= maxBids and not isBidRaise then
        self:RecordLiveWeeklyBidsMade(stop.guildId, maxBids, true)
        self.PrintChat(string.format("|cFF5555Guild Full (%d/%d):|r %s has already reached ESO's weekly bid cap - skipping %s!",
            activeBids, maxBids, stop.guildName, stop.trader))
        self:CollectBidTrailData()
        if self.UpdateBidsUI and self.consoleWindow and not self.consoleWindow:IsHidden() and self.bidsSubView == "bidplan" then
            self:UpdateBidsUI()
        end
        if self.UpdateWayfinderHUD then self:UpdateWayfinderHUD(true) end
        return false
    end

    local localMark = (bt and bt.placedKeys and stopKey) and bt.placedKeys[stopKey] or nil
    local escrowedOnThisKiosk = ResolveEscrowedBidOnKiosk(kioskInfo, true, liveMatch, localMark, stop.bidEntry)
    if escrowedOnThisKiosk <= 0 and isBidRaise then
        local stopEscrow = tonumber(stop.escrowedBidAmount) or 0
        if stopEscrow > 0 then
            escrowedOnThisKiosk = math.floor(stopEscrow)
        elseif stop.existingBidIsOnThisKiosk == true and (tonumber(stop.existingBidAmount) or 0) > 0 then
            escrowedOnThisKiosk = math.floor(tonumber(stop.existingBidAmount))
        end
    end
    local requiredBankGold = (isBidRaise and escrowedOnThisKiosk > 0)
        and math.max(0, bidAmt - escrowedOnThisKiosk)
        or bidAmt

    local bankGold = (kioskInfo and kioskInfo.bankGold) or self:GetVerifiedGuildBankGold(stop.guildId)
    if bankGold ~= nil and bankGold < requiredBankGold then
        if isBidRaise and escrowedOnThisKiosk > 0 then
            self.PrintChat(string.format("|cFF5555Insufficient Guild Bank Gold:|r %s has %sg, need %sg delta (raise %sg -> %sg) for %s!",
                stop.guildName, ZO_LocalizeDecimalNumber(bankGold), ZO_LocalizeDecimalNumber(requiredBankGold),
                ZO_LocalizeDecimalNumber(escrowedOnThisKiosk), ZO_LocalizeDecimalNumber(bidAmt), stop.trader))
        else
            self.PrintChat(string.format("|cFF5555Insufficient Guild Bank Gold:|r %s has %sg, need %sg for %s!",
                stop.guildName, ZO_LocalizeDecimalNumber(bankGold), ZO_LocalizeDecimalNumber(bidAmt), stop.trader))
        end
        return false
    end

    if not GuildKioskBid then
        self.PrintChat("|cFFAA00GuildKioskBid API unavailable in this client context - please submit manually in ESO's bid dialog.|r")
        return false
    end

    local inFlightReq = {
        stop = stop,
        submittedAt = GetTimeStamp(),
        wasRaise = isBidRaise,
    }
    self._bidSubmitInFlight = inFlightReq
    self.PrintChat(string.format("|cFFD700Submitting Bid:|r |cFFFFFF%s|r -> |cFFD700%sg|r on |c00FFCC%s|r...",
        stop.guildName, ZO_LocalizeDecimalNumber(stop.amount), stop.trader))

    local ok, err = pcall(GuildKioskBid, stop.guildId, stop.amount)
    if not ok then
        if self._bidSubmitInFlight == inFlightReq then
            self._bidSubmitInFlight = nil
        end
        self.PrintChat("|cFF5555Bid submission error:|r " .. tostring(err))
        return false
    end

    -- Safety timeout to release only this request's in-flight lock if ESO swallows result event
    zo_callLater(function()
        if self._bidSubmitInFlight == inFlightReq then
            self._bidSubmitInFlight = nil
        end
    end, 6000)

    return true
end

function FR:TryPrefillNativeBidDialog(stop)
    if not stop or not stop.guildId then return false, nil, "no_stop" end
    local verified = false
    local selectedGuildName = nil
    local failReason = nil

    pcall(function()
        local win = GetNativeBidDialogObject()
        if not win then
            failReason = "no_dialog"
            return
        end

        local selDlg = win.dialog
        local targetGid = tonumber(stop.guildId) or 0
        local targetNameLower = string.lower(CleanStr(stop.guildName or ""))

        -- 1. Select exact planned guild in ESO's native ZO_SelectGuildDialog (BID_ON_KIOSK_DIALOG.dialog)
        local matchedGuild = false
        if selDlg and type(selDlg.entries) == "table" and selDlg.SelectGuildById then
            if not selDlg.entries[targetGid] then
                failReason = "guild_not_in_dropdown"
                local curGid = selDlg.GetSelectedGuildId and tonumber(selDlg:GetSelectedGuildId()) or tonumber(selDlg.selectedGuildId) or 0
                if curGid > 0 and GetGuildName then
                    selectedGuildName = CleanStr(GetGuildName(curGid) or "")
                end
                return
            end
            selDlg:SelectGuildById(targetGid)
            matchedGuild = true
        else
            local combo = (selDlg and selDlg.guildComboBox) or win.guildComboBox
            if not combo and ZO_ComboBox_ObjectFromContainer then
                local container = ZO_GuildKioskBidDialogGuild or win.guildDropdown or ZO_GuildKioskBidDialogGuildDropdown
                if container then
                    combo = ZO_ComboBox_ObjectFromContainer(container)
                end
            end

            if combo and combo.GetItems and combo.SelectItem then
                local items = combo:GetItems() or {}
                for _, item in ipairs(items) do
                    local itemGid = tonumber(item.guildId or item.id or (item.data and item.data.guildId)) or 0
                    local itemName = string.lower(CleanStr(StripEsoMarkup(item.name or item.guildText or "")))
                    if (itemGid > 0 and itemGid == targetGid)
                        or (itemGid == 0 and targetNameLower ~= "" and itemName == targetNameLower)
                    then
                        combo:SelectItem(item, false)
                        matchedGuild = true
                        break
                    end
                end
                if not matchedGuild then
                    failReason = "guild_not_in_dropdown"
                    return
                end
            elseif win.SetGuildId then
                win:SetGuildId(targetGid)
                matchedGuild = true
            end
        end

        -- 2. Strict post-selection verification: NEVER prefill gold if ESO's dialog points at a different guild!
        local activeGid = 0
        if selDlg and selDlg.GetSelectedGuildId then
            activeGid = tonumber(selDlg:GetSelectedGuildId()) or 0
        elseif selDlg and selDlg.selectedGuildId then
            activeGid = tonumber(selDlg.selectedGuildId) or 0
        end
        if activeGid <= 0 then
            activeGid = tonumber(win.guildId) or 0
        end

        local combo = (selDlg and selDlg.guildComboBox) or win.guildComboBox
        local hasSelGetter = (combo and combo.GetSelectedItemData) ~= nil
        local sel = hasSelGetter and combo:GetSelectedItemData() or nil
        if sel then
            selectedGuildName = CleanStr(StripEsoMarkup(sel.name or sel.guildText or ""))
            local selGid = tonumber(sel.guildId or sel.id or (sel.data and sel.data.guildId)) or 0
            if selGid > 0 then activeGid = selGid end
        elseif activeGid > 0 and GetGuildName then
            selectedGuildName = CleanStr(GetGuildName(activeGid) or "")
        end

        local nameMismatch = (selectedGuildName and selectedGuildName ~= "" and targetNameLower ~= "" and string.lower(selectedGuildName) ~= targetNameLower)
        local guildMatches = (activeGid == targetGid)
            or (activeGid == 0 and selectedGuildName and targetNameLower ~= "" and string.lower(selectedGuildName) == targetNameLower)

        if not guildMatches or nameMismatch then
            failReason = "guild_mismatch"
            return
        end

        -- 3. Populate ESO's native ZO_DefaultCurrencyInputField (BID_ON_KIOSK_DIALOG.newBidInput)
        local bidInput = win.newBidInput or ZO_GuildKioskBidDialogBidControlsNewBid
        if bidInput and ZO_DefaultCurrencyInputField_SetCurrencyAmount then
            ZO_DefaultCurrencyInputField_SetCurrencyAmount(bidInput, stop.amount)
            if win.RefreshUpdateBidEnabled then
                win:RefreshUpdateBidEnabled(stop.amount)
            end
            if ZO_DefaultCurrencyInputField_GetCurrency then
                local readBack = tonumber(ZO_DefaultCurrencyInputField_GetCurrency(bidInput))
                if readBack ~= nil and readBack ~= stop.amount then
                    failReason = "amount_clamped"
                    return
                end
            end
            verified = true
        elseif win.SetBidAmount or (ZO_GuildKioskBidDialogMoneyInput and ZO_GuildKioskBidDialogMoneyInput.SetText) then
            if win.SetBidAmount then
                win:SetBidAmount(stop.amount)
            end
            if ZO_GuildKioskBidDialogMoneyInput and ZO_GuildKioskBidDialogMoneyInput.SetText then
                ZO_GuildKioskBidDialogMoneyInput:SetText(tostring(stop.amount))
            end
            verified = true
        else
            failReason = "no_input_field"
        end
    end)

    self._lastNativeBidPrefillOk = verified
    return verified, selectedGuildName, failReason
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
    local bidMode = self:GetBidTrailMode()
    local isDryRun = (bidMode == "dryrun")
    local isAutoBid = (bidMode == "auto") and (self.wayfinderMode == "bidtrail")

    self:CreateBidCopilotBanner()
    local ban = self.bidCopilotBanner
    if not ban then return end

    if #matches > 0 then
        local stop = matches[1]
        ban._activeStop = stop
        local kioskInfo = isBidWindowOpen and self:GetVerifiedGuildKioskInfo(stop.guildId) or nil
        local liveBankGold = (kioskInfo and kioskInfo.bankGold) or stop.bankGold
        local cExistingAmt = (kioskInfo and tonumber(kioskInfo.existingBidAmount)) or 0
        local existingBidKioskName = (kioskInfo and kioskInfo.existingBidKioskName) or stop.existingBidKioskName or ""
        local existingBidIsOnThisKiosk = (kioskInfo and kioskInfo.existingBidIsOnThisKiosk == true) or (stop.existingBidIsOnThisKiosk == true)
        local isBidRaise = existingBidIsOnThisKiosk or (stop.isBidRaise == true)
        local escrowedOnThisKiosk = 0
        if isBidRaise then
            local cOnThis = (existingBidIsOnThisKiosk and cExistingAmt > 0) and cExistingAmt or 0
            escrowedOnThisKiosk = math.floor(math.max(cOnThis, tonumber(stop.escrowedBidAmount) or 0, tonumber(stop.liveAmount) or 0))
        end
        local existingBidAmount = (escrowedOnThisKiosk > 0) and escrowedOnThisKiosk
            or ((cExistingAmt > 0) and math.floor(cExistingAmt) or (tonumber(stop.existingBidAmount) or 0))
        local hasExistingBid = (existingBidAmount > 0)
        local requiredBankGold = (isBidRaise and escrowedOnThisKiosk > 0)
            and math.max(0, (stop.amount or 0) - escrowedOnThisKiosk)
            or (stop.amount or 0)

        local activeBids = tonumber(stop.guildActiveBids) or 0
        local maxBids = tonumber(stop.guildMaxBids) or self:GetMaxGuildKioskBids()
        if kioskInfo and kioskInfo.weeklyBidsMade ~= nil then
            activeBids = math.max(activeBids, tonumber(kioskInfo.weeklyBidsMade) or 0)
        end
        local isCappedNow = (activeBids >= maxBids) and (not isBidRaise)

        local bankTxt = liveBankGold and (ZO_LocalizeDecimalNumber(liveBankGold) .. "g") or "--"
        local lowFunds = (liveBankGold ~= nil and liveBankGold < requiredBankGold)
        local extraTxt = (#matches > 1) and string.format(" (+%d more guild here)", #matches - 1) or ""
        local hasWarWarn = (stop.hasWarRoomWarning == true)
        local hasDangerWarWarn = false
        if hasWarWarn and type(stop.warRoomWarnings) == "table" then
            for _, w in ipairs(stop.warRoomWarnings) do
                if w and w.severity == "danger" then
                    hasDangerWarWarn = true
                    break
                end
            end
        end
        local warTagPrefix = (hasWarWarn and stop.warRoomPrimaryTag) and (stop.warRoomPrimaryTag .. " ") or ""
        local warNoteLine = (hasWarWarn and stop.warRoomSummary and stop.warRoomSummary ~= "")
            and ("|cFFAA33[!] " .. stop.warRoomSummary .. "|r")
            or nil

        if isDryRun then
            ban.bg:SetEdgeColor(0.0, 0.90, 0.95, 1.0)
            ban.titleLbl:SetText(string.format("%s|c00FFCC[OK] EXACT MATCH [DRY-RUN 0g]:|r |cFFFFFF%s|r (%s)%s", warTagPrefix, stop.trader, stop.city, extraTxt))
            ban.detailLbl:SetText(string.format("Guild: |c00FFCC%s|r (%d/%d)  |  Planned: |cFFD700%sg|r  |  Bank: %s",
                stop.guildName, activeBids, maxBids, ZO_LocalizeDecimalNumber(stop.amount), bankTxt))
            ban.subLbl:SetText(warNoteLine
                and (warNoteLine .. "\n|c88CCDDPractice mode active (0g spent). Click Simulate Bid to test!|r")
                or "|c88CCDDPractice mode active (0g spent). Click Simulate Bid to test trail & auto-port!|r")
            ban.actionBtn:SetHidden(false)
            ban.actionBtn:SetEnabled(true)
            ban.actionBtn:SetText("Simulate Bid OK")
        elseif isCappedNow then
            ban.bg:SetEdgeColor(1.0, 0.45, 0.15, 1.0)
            ban.titleLbl:SetText(string.format("|cFF6633[!] GUILD FULL (%d/%d):|r |cFFFFFF%s|r (%s)", activeBids, maxBids, stop.trader, stop.city))
            ban.detailLbl:SetText(string.format("Guild: |c00FFCC%s|r  |  All %d weekly bid slots are full!", stop.guildName, maxBids))
            ban.subLbl:SetText("|cFFAA66New bids blocked to protect against ESO 10-bid cap error (existing kiosk raises still allowed).|r")
            ban.actionBtn:SetHidden(true)
        elseif lowFunds or not stop.hasBidPerm then
            ban.bg:SetEdgeColor(1.0, 0.30, 0.25, 1.0)
            ban.titleLbl:SetText(string.format("|cFF5555[!] BID GUARD BLOCKED:|r |cFFFFFF%s|r (%s)", stop.trader, stop.city))
            if isBidRaise and escrowedOnThisKiosk > 0 then
                ban.detailLbl:SetText(string.format("Guild: |c00FFCC%s|r  |  Raise: |cFFD700%sg|r (Delta: |cFFD700%sg|r)  |  Bank: |cFF5555%s|r",
                    stop.guildName, ZO_LocalizeDecimalNumber(stop.amount), ZO_LocalizeDecimalNumber(requiredBankGold), bankTxt))
            else
                ban.detailLbl:SetText(string.format("Guild: |c00FFCC%s|r  |  Planned Bid: |cFFD700%sg|r  |  Bank: |cFF5555%s|r",
                    stop.guildName, ZO_LocalizeDecimalNumber(stop.amount), bankTxt))
            end
            local blockReason = lowFunds
                and ((isBidRaise and escrowedOnThisKiosk > 0)
                    and string.format("|cFF7777Need %sg delta (raise %sg -> %sg) from guild bank!|r",
                        ZO_LocalizeDecimalNumber(requiredBankGold), ZO_LocalizeDecimalNumber(escrowedOnThisKiosk), ZO_LocalizeDecimalNumber(stop.amount))
                    or "|cFF7777Insufficient guild bank gold for planned bid!|r")
                or "|cFF7777Missing guild kiosk bid permission!|r"
            ban.subLbl:SetText(blockReason)
            ban.actionBtn:SetHidden(true)
        elseif isBidWindowOpen then
            -- Always sync ESO's native BID_ON_KIOSK_DIALOG (guild dropdown + NewBid gold input)
            local nativeSynced, selName, failReason = self:TryPrefillNativeBidDialog(stop)
            ban.actionBtn:SetHidden(false)
            ban.actionBtn:SetEnabled(true)
            ban.actionBtn:SetText("Bid " .. FormatGoldShort(stop.amount))

            -- Safety-guarded Auto-Bid: when the user explicitly clicks 'Bid on Trader' in Bid Trail mode with Bid: AUTO,
            -- submit 1 fresh exact-matched planned bid automatically (1 click = 1 bid; pauses on existing bids or danger alerts).
            self._lastAutoBidStopTs = self._lastAutoBidStopTs or {}
            local nowMs = (GetGameTimeMilliseconds and GetGameTimeMilliseconds()) or 0
            local lastAutoMs = self._lastAutoBidStopTs[stop.key] or 0
            local autoCooldownOk = (lastAutoMs == 0) or (nowMs <= 0) or ((nowMs - lastAutoMs) >= 5000)
            local bankVerifiedOk = (liveBankGold ~= nil and liveBankGold >= requiredBankGold)
            local canAutoSubmitNow = isAutoBid
                and (not self._autoBidConsumedThisOpen)
                and (not self._bidSubmitInFlight)
                and bankVerifiedOk
                and (not hasExistingBid)
                and (not hasDangerWarWarn)
                and autoCooldownOk

            if canAutoSubmitNow then
                self._autoBidConsumedThisOpen = true
                self._lastAutoBidStopTs[stop.key] = nowMs
                ban.bg:SetEdgeColor(0.25, 0.98, 0.55, 1.0)
                ban.titleLbl:SetText(string.format("%s|c59E08A[AUTO-BID] PLACING:|r |cFFFFFF%s|r (%s)%s", warTagPrefix, stop.trader, stop.city, extraTxt))
                ban.detailLbl:SetText(string.format("Guild: |c00FFCC%s|r (%d/%d)  |  Bid: |cFFD700%sg|r  |  Bank: |c59E08A%s|r",
                    stop.guildName, activeBids, maxBids, ZO_LocalizeDecimalNumber(stop.amount), bankTxt))
                ban.subLbl:SetText("|c59E08ASubmitting verified planned bid automatically...|r")
                ban.actionBtn:SetEnabled(false)
                ban.actionBtn:SetText("Bidding...")
                SyncBidBannerSubLayout(ban, false)
                self:AnchorBidCopilotBanner(true)
                ban:SetHidden(false)
                local submitted = self:SubmitPlannedGuildKioskBid(stop)
                if not submitted then
                    self._autoBidConsumedThisOpen = false
                    ban.actionBtn:SetEnabled(true)
                    ban.actionBtn:SetText("Bid " .. FormatGoldShort(stop.amount))
                end
                return
            end

            if not nativeSynced then
                local selNote = (selName and selName ~= "") and (" (" .. selName .. ")") or ""
                ban.bg:SetEdgeColor(1.0, 0.35, 0.18, 1.0)
                if failReason == "amount_clamped" then
                    ban.titleLbl:SetText(string.format("%s|cFF6633[!] BID AMOUNT CLAMPED:|r |cFFFFFF%s|r (%s)%s", warTagPrefix, stop.trader, stop.city, extraTxt))
                    ban.detailLbl:SetText(string.format("Guild: |c00FFCC%s|r (%d/%d)  |  Planned: |cFFD700%sg|r  |  Bank: %s",
                        stop.guildName, activeBids, maxBids, ZO_LocalizeDecimalNumber(stop.amount), bankTxt))
                    ban.subLbl:SetText(warNoteLine
                        and (warNoteLine .. "\n|cFF8866Native gold box clamped your bid (check guild bank / min bid) - verify before submitting!|r")
                        or "|cFF8866Native gold box clamped your bid (check guild bank balance or min bid) - verify before submitting!|r")
                else
                    ban.titleLbl:SetText(string.format("%s|cFF6633[!] NATIVE DROPDOWN MISMATCH:|r |cFFFFFF%s|r (%s)%s", warTagPrefix, stop.trader, stop.city, extraTxt))
                    local deltaNote = (isBidRaise and escrowedOnThisKiosk > 0)
                        and string.format(" (Delta: |c59E08A%sg|r)", ZO_LocalizeDecimalNumber(requiredBankGold))
                        or ""
                    ban.detailLbl:SetText(string.format("Target: |c00FFCC%s|r (%d/%d) -> |cFFD700%sg|r%s  |  Native UI%s NOT prefilled!",
                        stop.guildName, activeBids, maxBids, ZO_LocalizeDecimalNumber(stop.amount), deltaNote, selNote))
                    ban.subLbl:SetText(warNoteLine
                        and (warNoteLine .. "\n|cFF8866Click Fissal [Bid] ONLY (targets exact Guild ID) - NOT native Confirm!|r")
                        or "|cFF8866Click Fissal [Bid] button ONLY (targets exact Guild ID) - do NOT press native Confirm!|r")
                end
            elseif hasExistingBid then
                local existingLoc = (existingBidKioskName ~= "") and (" on " .. existingBidKioskName) or ""
                ban.bg:SetEdgeColor(1.0, 0.72, 0.12, 1.0)
                ban.titleLbl:SetText(string.format("%s|cFFBB22[!] EXISTING BID (%sg):|r |cFFFFFF%s|r (%s)%s",
                    warTagPrefix, ZO_LocalizeDecimalNumber(existingBidAmount), stop.trader, stop.city, extraTxt))
                if isBidRaise and escrowedOnThisKiosk > 0 then
                    ban.detailLbl:SetText(string.format("Guild: |c00FFCC%s|r (%d/%d)  |  Raise: |cFFD700%sg|r (Delta: |c59E08A%sg|r)  |  Bank: %s",
                        stop.guildName, activeBids, maxBids, ZO_LocalizeDecimalNumber(stop.amount), ZO_LocalizeDecimalNumber(requiredBankGold), bankTxt))
                else
                    ban.detailLbl:SetText(string.format("Guild: |c00FFCC%s|r (%d/%d)  |  Planned: |cFFD700%sg|r  |  Existing: |cFFAA22%sg%s|r  |  Bank: %s",
                        stop.guildName, activeBids, maxBids, ZO_LocalizeDecimalNumber(stop.amount), ZO_LocalizeDecimalNumber(existingBidAmount), existingLoc, bankTxt))
                end
                ban.subLbl:SetText(warNoteLine
                    and (warNoteLine .. "\n|cFFBB33Auto-Bid paused for safety - click [Bid] or native Update Bid to raise.|r")
                    or "|cFFBB33Auto-Bid paused on existing bid - click [Bid] or native Update Bid to confirm raise.|r")
            else
                if hasWarWarn then
                    if stop.warRoomPrimaryCode == "IKIIA_FRIENDLY" then
                        ban.bg:SetEdgeColor(1.0, 0.35, 0.75, 1.0)
                    else
                        ban.bg:SetEdgeColor(1.0, 0.62, 0.14, 1.0)
                    end
                else
                    ban.bg:SetEdgeColor(0.25, 0.98, 0.55, 1.0)
                end
                ban.titleLbl:SetText(string.format("%s|c59E08A[OK] PRE-FILLED [1-CLICK]:|r |cFFFFFF%s|r (%s)%s", warTagPrefix, stop.trader, stop.city, extraTxt))
                ban.detailLbl:SetText(string.format("Guild: |c00FFCC%s|r (%d/%d)  |  Bid: |cFFD700%sg|r  |  Bank: |c59E08A%s|r",
                    stop.guildName, activeBids, maxBids, ZO_LocalizeDecimalNumber(stop.amount), bankTxt))
                if warNoteLine then
                    ban.subLbl:SetText(warNoteLine .. "\n|cFFD700Paused for review:|r Click [Bid] or native Place Bid (E) to proceed.")
                elseif isAutoBid and self._autoBidConsumedThisOpen then
                    ban.subLbl:SetText("|cFFD7002nd Guild Ready (1 click = 1 bid):|r Click [Bid] or native Place Bid (E) to place!")
                else
                    ban.subLbl:SetText("|cFFD700Guild & Gold Pre-Filled:|r Click [Bid] or native Place Bid (E) to submit!" .. (stop.notes ~= "" and ("  |  " .. stop.notes) or ""))
                end
            end
        else
            -- In NPC chatter before clicking "Bid on Trader"
            local autoReadyOnClick = isAutoBid and (not hasExistingBid) and (not hasDangerWarWarn)
            if hasWarWarn and stop.warRoomPrimaryCode == "IKIIA_FRIENDLY" then
                ban.bg:SetEdgeColor(1.0, 0.35, 0.75, 1.0)
            elseif autoReadyOnClick then
                ban.bg:SetEdgeColor(0.25, 0.95, 0.55, 1.0)
            else
                ban.bg:SetEdgeColor(0.95, 0.72, 0.16, 1.0)
            end
            if autoReadyOnClick then
                ban.titleLbl:SetText(string.format("%s|c59E08A[OK] AUTO-BID ARMED:|r |cFFFFFF%s|r (%s)%s", warTagPrefix, stop.trader, stop.city, extraTxt))
            else
                ban.titleLbl:SetText(string.format("%s|c59E08A[OK] MATCHED TARGET:|r |cFFFFFF%s|r (%s)%s", warTagPrefix, stop.trader, stop.city, extraTxt))
            end
            if isBidRaise and escrowedOnThisKiosk > 0 then
                ban.detailLbl:SetText(string.format("Guild: |c00FFCC%s|r (%d/%d)  |  Raise: |cFFD700%sg|r (Delta: |c59E08A%sg|r)  |  Bank: %s",
                    stop.guildName, activeBids, maxBids, ZO_LocalizeDecimalNumber(stop.amount), ZO_LocalizeDecimalNumber(requiredBankGold), bankTxt))
            else
                ban.detailLbl:SetText(string.format("Guild: |c00FFCC%s|r (%d/%d)  |  Planned Bid: |cFFD700%sg|r  |  Bank: %s",
                    stop.guildName, activeBids, maxBids, ZO_LocalizeDecimalNumber(stop.amount), bankTxt))
            end
            if autoReadyOnClick then
                ban.subLbl:SetText(warNoteLine
                    and (warNoteLine .. "\n|c59E08AClick 'Bid on Trader' to place this bid automatically!|r")
                    or "|c59E08AClick 'Bid on Trader' to place this planned bid automatically!|r")
            else
                ban.subLbl:SetText(warNoteLine
                    and (warNoteLine .. "\n|cE6C387Click 'Bid on Trader' to pre-fill & review your planned bid.|r")
                    or "|cE6C387Click 'Bid on Trader' to open the bid window & verify your planned bid.|r")
            end
            ban.actionBtn:SetHidden(true)
        end

        SyncBidBannerSubLayout(ban, false)
        self:AnchorBidCopilotBanner(isBidWindowOpen)
        ban:SetHidden(false)
    elseif #cappedMatches > 0 then
        local cStop = cappedMatches[1]
        ban._activeStop = nil
        ban.bg:SetEdgeColor(1.0, 0.45, 0.15, 1.0)
        ban.titleLbl:SetText(string.format("|cFF6633[!] GUILD FULL (%d/%d):|r |cFFFFFF%s|r (%s)",
            cStop.guildActiveBids or 10, cStop.guildMaxBids or 10, cStop.trader, cStop.city))
        ban.detailLbl:SetText(string.format("Guild: |c00FFCC%s|r already used all %d weekly bids - stop suppressed!",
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
                ban.titleLbl:SetText(string.format("|cFF5555[!] WRONG TRADER:|r %s  |  Target: |cFFD700%s|r (%s, %s)",
                    canonNpc, nextStop.trader, nextStop.city, nextStop.guildShort))
                SyncBidBannerSubLayout(ban, true)
            else
                ban.titleLbl:SetText(string.format("|cFF5555[!] WRONG TRADER:|r Talking to |cFFFFFF%s|r", canonNpc))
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
    local bidMode = self:GetBidTrailMode()
    local isDryRun = (bidMode == "dryrun")
    local isAutoBid = (bidMode == "auto")
    local isAutoPort = (settings.bidTrailAutoPort ~= false)
    local rOrder = (bt and bt.routeOrder) or "hub_priority"
    local orderLabel = (rOrder == "guild" and "By Guild")
        or (rOrder == "strict_priority" and "Strict Priority")
        or "Hub Priority"

    local modeBadge = isDryRun and "|c00FFCC[DRY-RUN 0g]|r"
        or (isAutoBid and "|c59E08A[AUTO-BID]|r" or "|cFFD700[1-CLICK]|r")
    local cappedTag = ((stats.capped or 0) > 0) and string.format("  |  |cFF6633%d capped|r", stats.capped) or ""
    hud.statusLbl:SetText(string.format("%s  |  Placed: |c59E08A%d/%d|r  |  Left: |cFFD700%sg|r%s",
        modeBadge, stats.placed or 0, stats.total or 0, FormatGoldShort(stats.remainingGold or 0), cappedTag))

    if self._bidAutoPortPending then
        if self._bidAutoPortWaitingMove then
            hud.coopLbl:SetText(string.format("|cFFD700Auto-Port ready -> %s|r (stop moving or use Wayshrine for 0g)",
                self._bidAutoPortPending.city or "?"))
        else
            hud.coopLbl:SetText(string.format("|c59E08AAuto-Porting -> %s in %.1fs...|r  (Cancel or touch Wayshrine for 0g)",
                self._bidAutoPortPending.city or "?", math.max(0, self._bidAutoPortRemaining or 0)))
        end
    else
        hud.coopLbl:SetText(string.format("|cE6C387Plan:|r %s  |  Order: %s",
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
        elseif isAutoBid then
            hud.coopBtn:SetText("Bid: AUTO")
            if styleToggleFn then styleToggleFn(self, hud.coopBtn, true, { 0.25, 0.92, 0.55 }) end
        else
            hud.coopBtn:SetText("Bid: 1-Click")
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
            hud.hubTitle:SetText("|c59E08A* All Planned Bids Complete!|r")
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
    hud.stallsLbl:SetText(string.format("Bid: |cFFD700%sg|r  |  %s |cAAAAAA(%s)|r",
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
    hud.checkBtn:SetText(self._bidAutoPortPending and "Cancel Port" or (isDryRun and "Sim Bid OK" or "Mark Placed"))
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
        closeBtn:SetText("X")
        closeBtn:SetHandler("OnClicked", function() modal:SetHidden(true) end)

        local hint = wm:CreateControl("$(parent)_Hint", modal, CT_LABEL)
        hint:SetAnchor(TOPLEFT, modal, TOPLEFT, 14, 34)
        hint:SetAnchor(TOPRIGHT, modal, TOPRIGHT, -14, 34)
        hint:SetFont("ZoFontGameSmall")
        hint:SetColor(0.78, 0.82, 0.88, 1)
        hint:SetText("Paste a Markdown table, FBP1|... code, or pipe lines (FBP1 overrides edited table rows if present):\n|cFFD700Post | Gals Fendyn | 1.25m | Mournhold Primary|r")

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
        eb:SetMaxInputChars(24000)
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
    local impLvl = (self.POPUP_DRAW_LEVELS and self.POPUP_DRAW_LEVELS.bidImportModal) or 11000
    if self.ApplyPopupDrawOrder then
        self:ApplyPopupDrawOrder(self.bidImportModal, DT_HIGH, impLvl)
    end
    local blockedByHigher = (self.IsHigherPopupOpen and self:IsHigherPopupOpen(impLvl, self.bidImportModal))
        or (self.confirmModal and (not self.confirmModal:IsHidden()))
    if self.bidImportModal.editBox and not blockedByHigher then
        self.bidImportModal.editBox:TakeFocus()
    end
end

--[[ =========================================================================
     SAVED BID TEMPLATES VAULT & DISCORD MARKDOWN / FBP1 EXPORTER
========================================================================= ]]--

local MAX_BID_TEMPLATES = 30
local MAX_TEMPLATE_ENTRIES = 50
local TEMPLATE_TOMBSTONE_DAYS = 90
local TEMPLATE_ROWS_PER_PAGE = 9

local function SanitizeTemplateName(rawName)
    local s = CleanStr(StripEsoMarkup(tostring(rawName or ""))):gsub("[{}\r\n|;]+", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if #s > 48 then s = s:sub(1, 48):gsub("%s+$", "") end
    return s
end

function FR:SanitizeTemplateSlug(rawName)
    local s = string.lower(SanitizeTemplateName(rawName))
    s = s:gsub("[^a-z0-9]+", "_"):gsub("^_+", ""):gsub("_+$", "")
    if #s > 40 then s = s:sub(1, 40):gsub("_+$", "") end
    return s
end

local function EscapeMarkdownCell(val)
    local s = CleanStr(StripEsoMarkup(tostring(val or ""))):gsub("[\r\n]+", " "):gsub("|", "/")
    return s
end

local function SanitizeFbp1Notes(val)
    local s = CleanStr(StripEsoMarkup(tostring(val or ""))):gsub("[:;|=@\r\n]+", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if #s > 100 then s = s:sub(1, 100) end
    return s
end

local function NormalizeTemplateEntriesList(rawEntries)
    local out = {}
    if type(rawEntries) ~= "table" then return out end
    local seen = {}
    for i, raw in ipairs(rawEntries) do
        if #out >= MAX_TEMPLATE_ENTRIES then break end
        if type(raw) == "table" then
            local norm = FR:NormalizeBidPlanEntry(raw, i, 0, 0)
            if norm and not seen[norm.key] then
                seen[norm.key] = true
                table.insert(out, {
                    guildKey = norm.guildKey,
                    guildId = norm.guildId,
                    guildName = norm.guildName,
                    guildShort = norm.guildShort,
                    trader = norm.trader,
                    city = norm.city,
                    zone = norm.zone,
                    isOutlaw = norm.isOutlaw == true,
                    amount = norm.amount,
                    priority = tonumber(raw.priority) or (#out + 1),
                    notes = CleanStr(norm.notes or ""):gsub("[{}\r\n]+", " "):sub(1, 140),
                })
            end
        end
    end
    return out
end

function FR:EnsureBidTemplatesState()
    if not self.savedVars then return nil, nil end
    if type(self.savedVars.bidTemplates) ~= "table" then
        self.savedVars.bidTemplates = {}
    end
    if type(self.savedVars.bidTemplateDeleted) ~= "table" then
        self.savedVars.bidTemplateDeleted = {}
    end
    -- Prune expired delete tombstones (>90 days)
    local now = GetTimeStamp and GetTimeStamp() or 0
    local cutoff = now - (TEMPLATE_TOMBSTONE_DAYS * 86400)
    for slug, ts in pairs(self.savedVars.bidTemplateDeleted) do
        local nTs = tonumber(ts) or 0
        if nTs ~= nTs or nTs == math.huge or nTs <= 0 or nTs < cutoff then
            self.savedVars.bidTemplateDeleted[slug] = nil
        end
    end
    return self.savedVars.bidTemplates, self.savedVars.bidTemplateDeleted
end

function FR:ReconcileSyncedBidTemplates()
    local localTpls, deletedMap = self:EnsureBidTemplatesState()
    if not localTpls then return 0 end
    local synced = self.SyncedBidTemplates
    if type(synced) ~= "table" then return 0 end

    local merged = 0
    for slugKey, sTpl in pairs(synced) do
        if type(sTpl) == "table" then
            local slug = self:SanitizeTemplateSlug(sTpl.id or slugKey or sTpl.name)
            if slug ~= "" then
                local sUpdated = NormalizeTimestampSec(sTpl.updatedAt)
                local sDeleted = NormalizeTimestampSec(sTpl.deletedAt)
                local localDelTs = NormalizeTimestampSec(deletedMap[slug])
                local existing = localTpls[slug]
                local existingTs = existing and NormalizeTimestampSec(existing.updatedAt) or 0

                if sDeleted > 0 then
                    -- Server tombstone deletes older or same-second local copy
                    if sDeleted >= existingTs then
                        if existing then
                            localTpls[slug] = nil
                            merged = merged + 1
                        end
                        if sDeleted > localDelTs then
                            deletedMap[slug] = sDeleted
                        end
                    end
                elseif sUpdated > localDelTs then
                    if not existing or sUpdated > existingTs then
                        local normEntries = NormalizeTemplateEntriesList(sTpl.entries)
                        if #normEntries > 0 then
                            localTpls[slug] = {
                                id = slug,
                                name = SanitizeTemplateName(sTpl.name or slug),
                                routeOrder = sTpl.routeOrder or "hub_priority",
                                updatedAt = sUpdated,
                                updatedBy = CleanStr(tostring(sTpl.updatedBy or "Owner")):sub(1, 48),
                                synced = true,
                                entries = normEntries,
                            }
                            if deletedMap[slug] then deletedMap[slug] = nil end
                            merged = merged + 1
                        end
                    elseif existing and sUpdated == existingTs and not existing.synced then
                        existing.synced = true
                        merged = merged + 1
                    end
                end
            end
        end
    end

    -- Enforce MAX_BID_TEMPLATES cap after merge by evicting oldest entries if exceeded
    local keys = {}
    for k, v in pairs(localTpls) do
        table.insert(keys, { id = k, ts = tonumber(v and v.updatedAt) or 0 })
    end
    if #keys > MAX_BID_TEMPLATES then
        table.sort(keys, function(a, b) return a.ts > b.ts end)
        for i = MAX_BID_TEMPLATES + 1, #keys do
            localTpls[keys[i].id] = nil
            merged = merged + 1
        end
    end

    if merged > 0 and self.MarkSavedVarsDirty then
        self:MarkSavedVarsDirty("bid_templates_reconcile")
    end
    return merged
end

function FR:GetSortedBidTemplates()
    local tpls = self:EnsureBidTemplatesState()
    local list = {}
    if not tpls then return list end

    for slug, t in pairs(tpls) do
        if type(t) == "table" and type(t.entries) == "table" and #t.entries > 0 then
            local totalGold = 0
            for _, e in ipairs(t.entries) do
                totalGold = totalGold + (tonumber(e.amount) or 0)
            end
            table.insert(list, {
                id = slug,
                name = t.name or slug,
                routeOrder = t.routeOrder or "hub_priority",
                updatedAt = tonumber(t.updatedAt) or 0,
                updatedBy = t.updatedBy or "",
                synced = (t.synced == true),
                entryCount = #t.entries,
                totalGold = totalGold,
                entries = t.entries,
            })
        end
    end

    table.sort(list, function(a, b)
        if a.updatedAt ~= b.updatedAt then return a.updatedAt > b.updatedAt end
        return string.lower(a.name) < string.lower(b.name)
    end)
    return list
end

function FR:SaveCurrentBidPlanAsTemplate(rawName)
    local bt = self:EnsureBidTrailState()
    local tpls, deletedMap = self:EnsureBidTemplatesState()
    if not bt or not tpls then return false, "SavedVariables not ready." end

    local name = SanitizeTemplateName(rawName)
    if name == "" then
        return false, "Enter a template name (e.g. Caravan Favorites)."
    end

    local baseSlug = self:SanitizeTemplateSlug(name)
    if baseSlug == "" then
        return false, "Template name must contain letters or numbers."
    end

    -- Avoid silent clobber when punctuation differs (e.g. "Caravan (Main)" vs "Caravan - Main")
    local slug = baseSlug
    local existingAtSlug = tpls[slug]
    if existingAtSlug and string.lower(existingAtSlug.name or "") ~= string.lower(name) then
        local resolved = nil
        for suffix = 2, 20 do
            local cand = baseSlug:sub(1, 36) .. "_" .. suffix
            local candEx = tpls[cand]
            if not candEx or string.lower(candEx.name or "") == string.lower(name) then
                resolved = cand
                break
            end
        end
        if resolved then
            slug = resolved
        else
            return false, "Too many similarly named templates. Pick a more distinct name."
        end
    end

    local normEntries = NormalizeTemplateEntriesList(bt.entries)
    if #normEntries == 0 then
        return false, "Active Bid Planner has 0 stops. Add or import bids first."
    end

    local isOverwrite = (tpls[slug] ~= nil)
    if not isOverwrite then
        local count = 0
        for _ in pairs(tpls) do count = count + 1 end
        if count >= MAX_BID_TEMPLATES then
            return false, string.format("Template vault full (%d max). Delete an older template first.", MAX_BID_TEMPLATES)
        end
    end

    local now = GetTimeStamp and GetTimeStamp() or 0
    local prevUpdatedAt = (tpls[slug] and NormalizeTimestampSec(tpls[slug].updatedAt)) or 0
    local prevDeletedAt = (deletedMap and NormalizeTimestampSec(deletedMap[slug])) or 0
    if prevUpdatedAt > 0 or prevDeletedAt > 0 then
        now = math.max(now, prevUpdatedAt + 1, prevDeletedAt + 1)
    end
    local who = (GetDisplayName and GetDisplayName()) or "Officer"
    tpls[slug] = {
        id = slug,
        name = name,
        routeOrder = bt.routeOrder or self.bidPlanRouteOrder or "hub_priority",
        updatedAt = now,
        updatedBy = CleanStr(who):sub(1, 48),
        synced = false,
        entries = normEntries,
    }
    if deletedMap then deletedMap[slug] = nil end

    if self.MarkSavedVarsDirty then self:MarkSavedVarsDirty("bid_template_save") end
    if self.PlayFissalSound then self:PlayFissalSound(SOUNDS and SOUNDS.LOCKPICKING_UNLOCKED) end
    return true, tpls[slug], isOverwrite
end

function FR:LoadBidTemplate(slug, appendMode)
    local bt, curWeekStart, curWeekEnd = self:EnsureBidTrailState()
    local tpls = self:EnsureBidTemplatesState()
    if not bt or not tpls then return false, "SavedVariables not ready." end

    local tpl = tpls[slug]
    if type(tpl) ~= "table" or type(tpl.entries) ~= "table" or #tpl.entries == 0 then
        return false, "Saved template not found or empty."
    end

    local now = GetTimeStamp and GetTimeStamp() or 0
    PurgeExpiredBidEntries(bt, curWeekStart, now)

    local loaded = {}
    if appendMode then
        for _, existing in ipairs(bt.entries) do
            table.insert(loaded, existing)
        end
    end

    local seen = {}
    for _, existing in ipairs(loaded) do seen[existing.key] = true end

    local addedCount = 0
    for i, raw in ipairs(tpl.entries) do
        local norm = self:NormalizeBidPlanEntry({
            guildId = raw.guildId,
            guildKey = raw.guildKey,
            guildName = raw.guildName,
            trader = raw.trader,
            city = raw.city,
            zone = raw.zone,
            isOutlaw = raw.isOutlaw,
            amount = raw.amount,
            priority = appendMode and (#loaded + 1) or (tonumber(raw.priority) or i),
            notes = raw.notes or "",
            source = "template",
        }, #loaded + 1, curWeekEnd, curWeekStart)
        if norm then
            if seen[norm.key] then
                for idx, ex in ipairs(loaded) do
                    if ex.key == norm.key then
                        norm.priority = ex.priority or norm.priority
                        loaded[idx] = norm
                        bt.placedKeys[norm.key] = nil
                        break
                    end
                end
            else
                seen[norm.key] = true
                table.insert(loaded, norm)
            end
            addedCount = addedCount + 1
        end
    end

    if addedCount == 0 then
        return false, "Template contained no valid bid entries."
    end

    bt.entries = loaded
    bt.weekStart = curWeekStart
    bt.targetFlipTs = curWeekEnd
    if not appendMode then
        bt.planLabel = "Template: " .. (tpl.name or slug)
        bt.placedKeys = {}
        if tpl.routeOrder then
            bt.routeOrder = tpl.routeOrder
            self.bidPlanRouteOrder = tpl.routeOrder
        end
    end

    if self.MarkSavedVarsDirty then self:MarkSavedVarsDirty("bid_template_load") end
    self:CollectBidTrailData()
    if self.UpdateBidsUI and self.consoleWindow and not self.consoleWindow:IsHidden() and self.bidsSubView == "bidplan" then
        self:UpdateBidsUI()
    end
    if self.UpdateWayfinderHUD then self:UpdateWayfinderHUD(true) end
    if self.PlayFissalSound then self:PlayFissalSound(SOUNDS and SOUNDS.CLICK) end
    return true, addedCount, tpl.name or slug
end

function FR:DeleteBidTemplate(slug)
    local tpls, deletedMap = self:EnsureBidTemplatesState()
    if not tpls or not slug or not tpls[slug] then
        return false, "Template not found."
    end
    local oldName = tpls[slug].name or slug
    local prevUpdatedAt = NormalizeTimestampSec(tpls[slug].updatedAt)
    tpls[slug] = nil
    if deletedMap then
        local prevDeletedAt = NormalizeTimestampSec(deletedMap[slug])
        local now = GetTimeStamp and GetTimeStamp() or 0
        deletedMap[slug] = math.max(now, prevUpdatedAt, prevDeletedAt)
    end
    if self.MarkSavedVarsDirty then self:MarkSavedVarsDirty("bid_template_delete") end
    return true, oldName
end

function FR:BuildBidPlanExportText(entries, title, formatMode)
    local list = NormalizeTemplateEntriesList(entries or {})
    local mode = string.lower(tostring(formatMode or "markdown"))
    local cleanTitle = SanitizeTemplateName(title or "Redfur Bid Plan")
    if cleanTitle == "" then cleanTitle = "Redfur Bid Plan" end

    if #list == 0 then
        return "(No bid stops in this list yet. Add stops in the Bid Planner first!)"
    end

    -- Build compact FBP1 string (shared by both 'fbp1' and trailing 'markdown' round-trip block)
    local fbpSegs = {}
    local totalGold = 0
    local guildOrder = {}
    local guildTotals = {}
    for _, e in ipairs(list) do
        local rawAmt = tonumber(e.amount)
        local amt = (rawAmt and rawAmt == rawAmt and rawAmt > 0 and rawAmt <= 1e11) and math.floor(rawAmt) or 0
        totalGold = totalGold + amt
        local gShort = e.guildShort or "Post"
        if not guildTotals[gShort] then
            guildTotals[gShort] = { gold = 0, count = 0 }
            table.insert(guildOrder, gShort)
        end
        guildTotals[gShort].gold = guildTotals[gShort].gold + amt
        guildTotals[gShort].count = guildTotals[gShort].count + 1

        local safeGuild = SanitizeFbp1Notes(gShort)
        local safeTrader = SanitizeFbp1Notes(e.trader)
        local safeNote = SanitizeFbp1Notes(e.notes)
        local notePart = (safeNote ~= "") and ("@" .. safeNote) or ""
        table.insert(fbpSegs, string.format("%s:%s=%d%s", safeGuild, safeTrader, amt, notePart))
    end
    local fbp1Line = "FBP1|" .. table.concat(fbpSegs, ";")

    if mode == "fbp1" then
        return fbp1Line
    end

    if mode == "pipe" then
        local out = { "# " .. cleanTitle .. string.format(" (%d stops, %s gold)", #list, FormatGoldShort(totalGold)) }
        for _, e in ipairs(list) do
            local rawAmt = tonumber(e.amount)
            local amt = (rawAmt and rawAmt == rawAmt and rawAmt > 0 and rawAmt <= 1e11) and math.floor(rawAmt) or 0
            local shortAmt = FormatGoldShort(amt):lower()
            local amtStr = (self:ParseGoldAmount(shortAmt) == amt) and shortAmt or tostring(amt)
            local noteStr = EscapeMarkdownCell(e.notes)
            if noteStr ~= "" then
                table.insert(out, string.format("%s | %s | %s | %s", EscapeMarkdownCell(e.guildShort or "Post"), EscapeMarkdownCell(e.trader), amtStr, noteStr))
            else
                table.insert(out, string.format("%s | %s | %s", EscapeMarkdownCell(e.guildShort or "Post"), EscapeMarkdownCell(e.trader), amtStr))
            end
        end
        return table.concat(out, "\n")
    end

    -- Default: Discord-ready Markdown Table + per-guild totals + round-trip FBP1 code block
    local guildSummaryParts = {}
    for _, gShort in ipairs(guildOrder) do
        local gt = guildTotals[gShort]
        table.insert(guildSummaryParts, string.format("%s %s (%d)", gShort, FormatGoldShort(gt.gold), gt.count))
    end

    local md = {
        string.format("### %s (%d stops - %s gold)", cleanTitle, #list, FormatGoldShort(totalGold)),
        string.format("*Totals: %s*", table.concat(guildSummaryParts, " | ")),
        "",
        "| # | Guild | Trader | City (Zone) | Bid | Notes |",
        "|---:|---|---|---|---:|---|",
    }

    for i, e in ipairs(list) do
        local loc = string.format("%s (%s)", EscapeMarkdownCell(e.city or "Tamriel"), EscapeMarkdownCell(e.zone or "TAMRIEL"))
        local rawAmt = tonumber(e.amount)
        local safeAmt = (rawAmt and rawAmt == rawAmt and rawAmt > 0 and rawAmt <= 1e11) and math.floor(rawAmt) or 0
        local bidFormatted = string.format("%s (%sg)", FormatGoldShort(safeAmt), ZO_LocalizeDecimalNumber(safeAmt))
        local noteCell = EscapeMarkdownCell(e.notes)
        if noteCell == "" then noteCell = "-" end
        table.insert(md, string.format("| %d | %s | %s | %s | %s | %s |",
            i,
            EscapeMarkdownCell(e.guildShort or "Post"),
            EscapeMarkdownCell(e.trader),
            loc,
            bidFormatted,
            noteCell))
    end

    table.insert(md, "")
    table.insert(md, "```text")
    table.insert(md, fbp1Line)
    table.insert(md, "```")

    return table.concat(md, "\n")
end

function FR:ShowBidTemplatesModal(initialMode)
    self:EnsureBidTrailState()
    self:EnsureBidTemplatesState()

    local wm = WINDOW_MANAGER
    if not self.bidTemplatesModal then
        local modal = wm:CreateTopLevelWindow("FissalRelay_BidTemplatesModal")
        modal:SetDimensions(748, 486)
        modal:SetAnchor(CENTER, GuiRoot, CENTER, 0, -16)
        modal:SetClampedToScreen(true)
        modal:SetMouseEnabled(true)
        modal:SetMovable(true)
        modal:SetHidden(true)

        local bg = wm:CreateControl("$(parent)_Bg", modal, CT_BACKDROP)
        bg:SetAnchorFill()
        bg:SetCenterColor(0.04, 0.04, 0.07, 0.98)
        bg:SetEdgeColor(0.92, 0.68, 0.16, 1.0)
        bg:SetEdgeTexture("", 8, 2, 0)

        local title = wm:CreateControl("$(parent)_Title", modal, CT_LABEL)
        title:SetAnchor(TOPLEFT, modal, TOPLEFT, 14, 10)
        title:SetFont("ZoFontGameBold")
        title:SetText("|cFF9900BID TEMPLATES|r |c00FFCC& MARKDOWN EXPORT|r")

        local closeBtn = wm:CreateControl("$(parent)_Close", modal, CT_BUTTON)
        closeBtn:SetAnchor(TOPRIGHT, modal, TOPRIGHT, -10, 8)
        closeBtn:SetDimensions(22, 22)
        closeBtn:SetFont("ZoFontGameBold")
        closeBtn:SetNormalFontColor(0.75, 0.75, 0.75, 1)
        closeBtn:SetMouseOverFontColor(1, 0.35, 0.35, 1)
        closeBtn:SetText("X")
        closeBtn:SetHandler("OnClicked", function() modal:SetHidden(true) end)

        -- Top Save Current Plan Strip
        local saveBar = wm:CreateControl("$(parent)_SaveBar", modal, CT_BACKDROP)
        saveBar:SetAnchor(TOPLEFT, modal, TOPLEFT, 14, 34)
        saveBar:SetAnchor(TOPRIGHT, modal, TOPRIGHT, -14, 34)
        saveBar:SetHeight(36)
        saveBar:SetCenterColor(0.07, 0.07, 0.10, 0.94)
        saveBar:SetEdgeColor(0.45, 0.36, 0.16, 0.80)
        saveBar:SetEdgeTexture("", 8, 1, 0)

        local saveLbl = wm:CreateControl("$(parent)_SaveLbl", saveBar, CT_LABEL)
        saveLbl:SetAnchor(LEFT, saveBar, LEFT, 10, 0)
        saveLbl:SetFont("ZoFontGameSmall")
        saveLbl:SetColor(0.95, 0.82, 0.40, 1)
        saveLbl:SetText("Save Active Plan As:")

        local nameBg = wm:CreateControl("$(parent)_NameBg", saveBar, CT_BACKDROP)
        nameBg:SetAnchor(LEFT, saveLbl, RIGHT, 8, 0)
        nameBg:SetDimensions(340, 24)
        nameBg:SetCenterColor(0.03, 0.03, 0.05, 0.96)
        nameBg:SetEdgeColor(0.55, 0.44, 0.18, 0.85)
        nameBg:SetEdgeTexture("", 8, 1, 0)

        local nameEb = wm:CreateControl("$(parent)_NameEdit", nameBg, CT_EDITBOX)
        nameEb:SetAnchor(TOPLEFT, nameBg, TOPLEFT, 6, 2)
        nameEb:SetAnchor(BOTTOMRIGHT, nameBg, BOTTOMRIGHT, -6, -2)
        nameEb:SetFont("ZoFontGameSmall")
        nameEb:SetMaxInputChars(48)
        nameEb:SetMouseEnabled(true)
        nameEb:SetHandler("OnEscape", function(ctrl) ctrl:LoseFocus() end)
        modal.nameEdit = nameEb

        local saveBtn = wm:CreateControl("$(parent)_SaveBtn", saveBar, CT_BUTTON)
        saveBtn:SetAnchor(LEFT, nameBg, RIGHT, 8, 0)
        saveBtn:SetAnchor(RIGHT, saveBar, RIGHT, -8, 0)
        saveBtn:SetHeight(24)
        saveBtn:SetFont("ZoFontGameBold")
        saveBtn:SetText("Save Template")
        if self.StyleTactileButton then
            self:StyleTactileButton(saveBtn, {
                normalBg = { 0.04, 0.18, 0.12, 0.96 },
                hoverBg = { 0.07, 0.28, 0.18, 1.0 },
                normalEdge = { 0.22, 0.92, 0.55, 0.95 },
                hoverEdge = { 0.42, 1.0, 0.72, 1.0 },
                normalTextColor = { 0.45, 1.0, 0.72, 1 },
                hoverTextColor = { 1, 1, 1, 1 },
                tooltipTitle = "Save Active Bid Plan as Reusable Template",
                tooltipText = "Persists across Tuesday resets and automatically syncs between authorized Redfur Owners via FissalRelay_BidPlan.lua.",
            })
        end

        local function CommitSaveTemplate()
            local ok, res, overwrote = self:SaveCurrentBidPlanAsTemplate(nameEb:GetText())
            if ok then
                nameEb:LoseFocus()
                modal.selectedSlug = res.id
                self.PrintChat(string.format("|c59E08A%s Bid Template:|r |cFFD700%s|r (%d stops). Saved safely across resets!",
                    overwrote and "Updated" or "Saved", res.name, #res.entries))
                self:RefreshBidTemplatesModal()
            else
                self.PrintChat("|cFF5555Bid Templates:|r " .. tostring(res))
            end
        end
        saveBtn:SetHandler("OnClicked", CommitSaveTemplate)
        nameEb:SetHandler("OnEnter", CommitSaveTemplate)

        -- Left Pane: Saved Templates Vault (244px wide)
        local leftPane = wm:CreateControl("$(parent)_LeftPane", modal, CT_BACKDROP)
        leftPane:SetAnchor(TOPLEFT, saveBar, BOTTOMLEFT, 0, 10)
        leftPane:SetAnchor(BOTTOMLEFT, modal, BOTTOMLEFT, 14, -14)
        leftPane:SetWidth(244)
        leftPane:SetCenterColor(0.05, 0.05, 0.08, 0.92)
        leftPane:SetEdgeColor(0.32, 0.28, 0.18, 0.80)
        leftPane:SetEdgeTexture("", 8, 1, 0)

        local leftHdr = wm:CreateControl("$(parent)_LeftHdr", leftPane, CT_LABEL)
        leftHdr:SetAnchor(TOPLEFT, leftPane, TOPLEFT, 10, 7)
        leftHdr:SetAnchor(TOPRIGHT, leftPane, TOPRIGHT, -10, 7)
        leftHdr:SetMaxLineCount(1)
        leftHdr:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
        leftHdr:SetFont("ZoFontGameBold")
        leftHdr:SetText("|cFFD700SAVED TEMPLATES|r")
        modal.leftHdr = leftHdr

        -- Pinned row 0: Active Bid Plan
        local activeBtn = wm:CreateControl("$(parent)_ActiveRow", leftPane, CT_BUTTON)
        activeBtn:SetAnchor(TOPLEFT, leftPane, TOPLEFT, 6, 28)
        activeBtn:SetAnchor(TOPRIGHT, leftPane, TOPRIGHT, -6, 28)
        activeBtn:SetHeight(28)
        local actBg = wm:CreateControl("$(parent)_Bg", activeBtn, CT_BACKDROP)
        actBg:SetAnchorFill()
        actBg:SetCenterColor(0.05, 0.12, 0.16, 0.90)
        actBg:SetEdgeColor(0.00, 0.80, 0.85, 0.80)
        actBg:SetEdgeTexture("", 1, 1, 0)
        activeBtn.bg = actBg
        local actLbl = wm:CreateControl("$(parent)_Lbl", activeBtn, CT_LABEL)
        actLbl:SetAnchor(LEFT, activeBtn, LEFT, 6, 0)
        actLbl:SetAnchor(RIGHT, activeBtn, RIGHT, -6, 0)
        actLbl:SetMaxLineCount(1)
        actLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
        actLbl:SetFont("ZoFontGameSmall")
        activeBtn.lbl = actLbl
        activeBtn:SetHandler("OnClicked", function()
            modal.selectedSlug = "__ACTIVE__"
            self:RefreshBidTemplatesModal()
        end)
        modal.activeBtn = activeBtn

        modal.tplRows = {}
        for r = 1, TEMPLATE_ROWS_PER_PAGE do
            local rBtn = wm:CreateControl("$(parent)_TplRow" .. r, leftPane, CT_BUTTON)
            rBtn:SetAnchor(TOPLEFT, leftPane, TOPLEFT, 6, 60 + (r - 1) * 30)
            rBtn:SetAnchor(TOPRIGHT, leftPane, TOPRIGHT, -6, 60 + (r - 1) * 30)
            rBtn:SetHeight(27)
            rBtn:SetHidden(true)

            local rBg = wm:CreateControl("$(parent)_Bg", rBtn, CT_BACKDROP)
            rBg:SetAnchorFill()
            rBg:SetCenterColor(0.07, 0.07, 0.10, 0.85)
            rBg:SetEdgeColor(0.28, 0.25, 0.18, 0.55)
            rBg:SetEdgeTexture("", 1, 1, 0)
            rBtn.bg = rBg

            local rLbl = wm:CreateControl("$(parent)_Lbl", rBtn, CT_LABEL)
            rLbl:SetAnchor(LEFT, rBtn, LEFT, 6, 0)
            rLbl:SetAnchor(RIGHT, rBtn, RIGHT, -6, 0)
            rLbl:SetMaxLineCount(1)
            rLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
            rLbl:SetFont("ZoFontGameSmall")
            rBtn.lbl = rLbl

            rBtn:SetHandler("OnClicked", function(ctrl)
                if ctrl._tplData then
                    modal.selectedSlug = ctrl._tplData.id
                    if modal.nameEdit then modal.nameEdit:SetText(ctrl._tplData.name or "") end
                    self:RefreshBidTemplatesModal()
                end
            end)
            modal.tplRows[r] = rBtn
        end

        -- Page controls + Load/Append/Delete buttons at bottom of left pane
        local prevPgBtn = wm:CreateControl("$(parent)_PrevPg", leftPane, CT_BUTTON)
        prevPgBtn:SetAnchor(BOTTOMLEFT, leftPane, BOTTOMLEFT, 6, -40)
        prevPgBtn:SetDimensions(52, 20)
        prevPgBtn:SetFont("ZoFontGameSmall")
        prevPgBtn:SetText("< Prev")
        prevPgBtn:SetHandler("OnClicked", function()
            modal.page = math.max(1, (modal.page or 1) - 1)
            self:RefreshBidTemplatesModal()
        end)
        modal.prevPgBtn = prevPgBtn

        local pgLbl = wm:CreateControl("$(parent)_PgLbl", leftPane, CT_LABEL)
        pgLbl:SetAnchor(BOTTOM, leftPane, BOTTOM, 0, -42)
        pgLbl:SetFont("ZoFontGameSmall")
        pgLbl:SetColor(0.68, 0.72, 0.78, 1)
        pgLbl:SetText("1/1")
        modal.pgLbl = pgLbl

        local nextPgBtn = wm:CreateControl("$(parent)_NextPg", leftPane, CT_BUTTON)
        nextPgBtn:SetAnchor(BOTTOMRIGHT, leftPane, BOTTOMRIGHT, -6, -40)
        nextPgBtn:SetDimensions(52, 20)
        nextPgBtn:SetFont("ZoFontGameSmall")
        nextPgBtn:SetText("Next >")
        nextPgBtn:SetHandler("OnClicked", function()
            modal.page = (modal.page or 1) + 1
            self:RefreshBidTemplatesModal()
        end)
        modal.nextPgBtn = nextPgBtn

        local loadRepBtn = wm:CreateControl("$(parent)_LoadRepBtn", leftPane, CT_BUTTON)
        loadRepBtn:SetAnchor(BOTTOMLEFT, leftPane, BOTTOMLEFT, 6, -8)
        loadRepBtn:SetDimensions(96, 26)
        loadRepBtn:SetFont("ZoFontGameBold")
        loadRepBtn:SetText("Load Plan")
        if self.StyleTactileButton then
            self:StyleTactileButton(loadRepBtn, {
                normalBg = { 0.04, 0.16, 0.12, 0.95 },
                hoverBg = { 0.07, 0.26, 0.18, 1.0 },
                normalEdge = { 0.20, 0.90, 0.55, 0.92 },
                hoverEdge = { 0.40, 1.0, 0.70, 1.0 },
                normalTextColor = { 0.42, 1.0, 0.70, 1 },
                hoverTextColor = { 1, 1, 1, 1 },
                tooltipTitle = "Load Template (Replace Active Plan)",
                tooltipText = "Loads this template into the current trade week's Bid Planner, replacing existing stops.",
            })
        end
        loadRepBtn:SetHandler("OnClicked", function()
            if not modal.selectedSlug or modal.selectedSlug == "__ACTIVE__" then return end
            local ok, cnt, tName = self:LoadBidTemplate(modal.selectedSlug, false)
            if ok then
                self.PrintChat(string.format("|c59E08ALoaded Template:|r |cFFD700%s|r (%d stops ready for this week).", tostring(tName), tonumber(cnt) or 0))
                modal:SetHidden(true)
            else
                self.PrintChat("|cFF5555Bid Templates:|r " .. tostring(cnt))
            end
        end)
        modal.loadRepBtn = loadRepBtn

        local loadAppBtn = wm:CreateControl("$(parent)_LoadAppBtn", leftPane, CT_BUTTON)
        loadAppBtn:SetAnchor(LEFT, loadRepBtn, RIGHT, 4, 0)
        loadAppBtn:SetDimensions(68, 26)
        loadAppBtn:SetFont("ZoFontGameSmall")
        loadAppBtn:SetText("Append")
        if self.StyleTactileButton then
            self:StyleTactileButton(loadAppBtn, {
                normalBg = { 0.12, 0.09, 0.04, 0.92 },
                hoverBg = { 0.22, 0.16, 0.06, 0.98 },
                normalEdge = { 0.82, 0.62, 0.18, 0.85 },
                hoverEdge = { 1.0, 0.85, 0.28, 1.0 },
                normalTextColor = { 1.0, 0.86, 0.42, 1 },
                hoverTextColor = { 1, 1, 1, 1 },
                tooltipTitle = "Append Template Stops",
                tooltipText = "Adds this template's stops into your active Bid Planner without wiping existing stops.",
            })
        end
        loadAppBtn:SetHandler("OnClicked", function()
            if not modal.selectedSlug or modal.selectedSlug == "__ACTIVE__" then return end
            local ok, cnt, tName = self:LoadBidTemplate(modal.selectedSlug, true)
            if ok then
                self.PrintChat(string.format("|c59E08AAppended Template:|r |cFFD700%s|r (+%d stops).", tostring(tName), tonumber(cnt) or 0))
                self:RefreshBidTemplatesModal()
            else
                self.PrintChat("|cFF5555Bid Templates:|r " .. tostring(cnt))
            end
        end)
        modal.loadAppBtn = loadAppBtn

        local delBtn = wm:CreateControl("$(parent)_DelBtn", leftPane, CT_BUTTON)
        delBtn:SetAnchor(LEFT, loadAppBtn, RIGHT, 4, 0)
        delBtn:SetAnchor(RIGHT, leftPane, RIGHT, -6, 0)
        delBtn:SetHeight(26)
        delBtn:SetFont("ZoFontGameSmall")
        delBtn:SetText("Del")
        if self.StyleTactileButton then
            self:StyleTactileButton(delBtn, {
                normalBg = { 0.16, 0.05, 0.05, 0.90 },
                hoverBg = { 0.28, 0.08, 0.08, 0.98 },
                normalEdge = { 0.68, 0.22, 0.22, 0.82 },
                hoverEdge = { 1.0, 0.35, 0.35, 1.0 },
                normalTextColor = { 1.0, 0.60, 0.60, 1 },
                hoverTextColor = { 1, 1, 1, 1 },
                tooltipTitle = "Delete Saved Template",
                tooltipText = "Permanently deletes the selected template (and removes it from synced Owner templates).",
            })
        end
        delBtn:SetHandler("OnClicked", function()
            local slug = modal.selectedSlug
            if not slug or slug == "__ACTIVE__" then return end
            local tpls = self:EnsureBidTemplatesState()
            local tName = (tpls and tpls[slug] and tpls[slug].name) or slug
            local function DoDelete()
                local ok, deletedName = self:DeleteBidTemplate(slug)
                if ok then
                    modal.selectedSlug = "__ACTIVE__"
                    self.PrintChat("|cFFAA00Deleted Bid Template:|r " .. tostring(deletedName))
                    self:RefreshBidTemplatesModal()
                end
            end
            if self.ShowConfirmModal then
                self:ShowConfirmModal({
                    title = "DELETE BID TEMPLATE?",
                    titleColor = "FF5940",
                    body = string.format("Delete saved bid template |cFFD700%s|r?", tName),
                    warning = "This removes the template from your vault (and shared Owner sync on next upload).",
                    confirmText = "Delete Template",
                    danger = true,
                    onConfirm = DoDelete,
                })
            else
                DoDelete()
            end
        end)
        modal.delBtn = delBtn

        -- Right Pane: Copyable Export Box (Discord Markdown | FBP1 | Pipe List)
        local rightPane = wm:CreateControl("$(parent)_RightPane", modal, CT_BACKDROP)
        rightPane:SetAnchor(TOPLEFT, leftPane, TOPRIGHT, 10, 0)
        rightPane:SetAnchor(BOTTOMRIGHT, modal, BOTTOMRIGHT, -14, -14)
        rightPane:SetCenterColor(0.05, 0.05, 0.08, 0.92)
        rightPane:SetEdgeColor(0.32, 0.28, 0.18, 0.80)
        rightPane:SetEdgeTexture("", 8, 1, 0)

        local function MakeFormatBtn(name, label, anchorPrev, width, modeKey)
            local btn = wm:CreateControl("$(parent)_" .. name, rightPane, CT_BUTTON)
            if anchorPrev then
                btn:SetAnchor(LEFT, anchorPrev, RIGHT, 5, 0)
            else
                btn:SetAnchor(TOPLEFT, rightPane, TOPLEFT, 8, 7)
            end
            btn:SetDimensions(width, 24)
            btn:SetFont("ZoFontGameSmall")
            btn:SetText(label)
            if self.StyleTactileButton then
                self:StyleTactileButton(btn, {
                    normalBg = { 0.08, 0.08, 0.12, 0.90 },
                    hoverBg = { 0.14, 0.16, 0.22, 0.98 },
                    normalEdge = { 0.42, 0.45, 0.55, 0.78 },
                    hoverEdge = { 0.0, 0.88, 0.88, 1.0 },
                })
            end
            btn:SetHandler("OnClicked", function()
                modal.exportMode = modeKey
                self:RefreshBidTemplatesModal()
            end)
            return btn
        end

        modal.fmtMdBtn   = MakeFormatBtn("FmtMd",   "Discord Markdown", nil,             120, "markdown")
        modal.fmtFbpBtn  = MakeFormatBtn("FmtFbp",  "FBP1 Code",        modal.fmtMdBtn,   78, "fbp1")
        modal.fmtPipeBtn = MakeFormatBtn("FmtPipe", "Pipe List",        modal.fmtFbpBtn,  70, "pipe")

        local selAllBtn = wm:CreateControl("$(parent)_SelAllBtn", rightPane, CT_BUTTON)
        selAllBtn:SetAnchor(TOPRIGHT, rightPane, TOPRIGHT, -8, 7)
        selAllBtn:SetDimensions(122, 24)
        selAllBtn:SetFont("ZoFontGameBold")
        selAllBtn:SetText("Select All (Ctrl+C)")
        if self.StyleTactileButton then
            self:StyleTactileButton(selAllBtn, {
                normalBg = { 0.04, 0.14, 0.18, 0.95 },
                hoverBg = { 0.07, 0.24, 0.30, 1.0 },
                normalEdge = { 0.00, 0.84, 0.92, 0.90 },
                hoverEdge = { 0.35, 1.0, 1.0, 1.0 },
                normalTextColor = { 0.38, 1.0, 0.96, 1 },
                hoverTextColor = { 1, 1, 1, 1 },
                tooltipTitle = "Select Export Text",
                tooltipText = "Highlights the entire export block so you can press Ctrl+C and paste directly into Discord to discuss with Fissal!",
            })
        end

        local expBg = wm:CreateControl("$(parent)_ExpBg", rightPane, CT_BACKDROP)
        expBg:SetAnchor(TOPLEFT, rightPane, TOPLEFT, 8, 36)
        expBg:SetAnchor(BOTTOMRIGHT, rightPane, BOTTOMRIGHT, -8, -32)
        expBg:SetCenterColor(0.02, 0.02, 0.04, 0.97)
        expBg:SetEdgeColor(0.45, 0.36, 0.16, 0.82)
        expBg:SetEdgeTexture("", 8, 1, 0)

        local expEb = wm:CreateControl("$(parent)_ExpEdit", expBg, CT_EDITBOX)
        expEb:SetAnchor(TOPLEFT, expBg, TOPLEFT, 8, 6)
        expEb:SetAnchor(BOTTOMRIGHT, expBg, BOTTOMRIGHT, -8, -6)
        expEb:SetFont("ZoFontGameSmall")
        expEb:SetMultiLine(true)
        expEb:SetMaxInputChars(24000)
        expEb:SetMouseEnabled(true)
        expEb:SetHandler("OnTextChanged", function(ctrl)
            -- Guard against accidental backspace/typing while preserving SelectAll + Ctrl+C focus
            if not modal._settingExportText and modal._lastExportText and ctrl:GetText() ~= modal._lastExportText then
                modal._settingExportText = true
                ctrl:SetText(modal._lastExportText)
                modal._settingExportText = false
            end
        end)
        expEb:SetHandler("OnEscape", function(ctrl)
            ctrl:LoseFocus()
            modal:SetHidden(true)
        end)
        modal.exportEdit = expEb

        local statusLbl = wm:CreateControl("$(parent)_StatusLbl", rightPane, CT_LABEL)
        statusLbl:SetAnchor(BOTTOMLEFT, rightPane, BOTTOMLEFT, 10, -8)
        statusLbl:SetAnchor(BOTTOMRIGHT, rightPane, BOTTOMRIGHT, -10, -8)
        statusLbl:SetMaxLineCount(1)
        statusLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
        statusLbl:SetFont("ZoFontGameSmall")
        statusLbl:SetColor(0.75, 0.80, 0.86, 1)
        statusLbl:SetText("Click Select All -> press Ctrl+C -> paste straight into Discord!")
        modal.statusLbl = statusLbl

        selAllBtn:SetHandler("OnClicked", function()
            expEb:TakeFocus()
            if expEb.SelectAll then
                expEb:SelectAll()
            end
            statusLbl:SetText("|c59E08A[OK] Highlighted! Press Ctrl+C now to copy -> paste to Fissal in Discord.|r")
            if self.PlayFissalSound then self:PlayFissalSound(SOUNDS and SOUNDS.CLICK) end
        end)

        modal.selectedSlug = "__ACTIVE__"
        modal.exportMode = "markdown"
        modal.page = 1
        self.bidTemplatesModal = modal
    end

    if initialMode and initialMode ~= "" then
        self.bidTemplatesModal.exportMode = string.lower(tostring(initialMode))
    end
    if self.EnsureEscCloseHook then self:EnsureEscCloseHook() end
    self.bidTemplatesModal:SetHidden(false)
    if self.ApplyPopupDrawOrder then
        self:ApplyPopupDrawOrder(self.bidTemplatesModal, DT_HIGH, (self.POPUP_DRAW_LEVELS and self.POPUP_DRAW_LEVELS.bidTemplatesModal) or 12000)
    end
    self:RefreshBidTemplatesModal()
end

function FR:RefreshBidTemplatesModal()
    local modal = self.bidTemplatesModal
    if not modal or modal:IsHidden() then return end

    local bt = self:EnsureBidTrailState()
    local sorted = self:GetSortedBidTemplates()
    local activeEntries = (bt and bt.entries) or {}
    local activeGold = 0
    for _, e in ipairs(activeEntries) do activeGold = activeGold + (tonumber(e.amount) or 0) end

    modal.leftHdr:SetText(string.format("|cFFD700SAVED TEMPLATES|r |c888888(%d/%d)|r", #sorted, MAX_BID_TEMPLATES))

    -- Validate selection
    local selectedTpl = nil
    if modal.selectedSlug and modal.selectedSlug ~= "__ACTIVE__" then
        for _, t in ipairs(sorted) do
            if t.id == modal.selectedSlug then
                selectedTpl = t
                break
            end
        end
        if not selectedTpl then
            modal.selectedSlug = "__ACTIVE__"
        end
    end

    -- Active plan pinned row styling
    local isActiveSel = (modal.selectedSlug == "__ACTIVE__")
    modal.activeBtn.lbl:SetText(string.format("|c00FFCC[Active Plan]|r %d stops |cFFD700(%s)|r", #activeEntries, FormatGoldShort(activeGold)))
    if isActiveSel then
        modal.activeBtn.bg:SetCenterColor(0.08, 0.18, 0.22, 0.96)
        modal.activeBtn.bg:SetEdgeColor(0.00, 0.92, 0.96, 0.98)
    else
        modal.activeBtn.bg:SetCenterColor(0.05, 0.10, 0.13, 0.80)
        modal.activeBtn.bg:SetEdgeColor(0.24, 0.42, 0.46, 0.60)
    end

    -- Paginate saved templates
    local totalPages = math.max(1, math.ceil(#sorted / TEMPLATE_ROWS_PER_PAGE))
    modal.page = math.max(1, math.min(modal.page or 1, totalPages))
    local startIdx = ((modal.page - 1) * TEMPLATE_ROWS_PER_PAGE) + 1

    for r = 1, TEMPLATE_ROWS_PER_PAGE do
        local rowBtn = modal.tplRows[r]
        local t = sorted[startIdx + r - 1]
        if t then
            rowBtn._tplData = t
            rowBtn:SetHidden(false)
            local tag = t.synced and "|c59E08A[S]|r " or ""
            rowBtn.lbl:SetText(string.format("%s|cFFFFFF%s|r |c888888(%d | %s)|r",
                tag, TruncateStr(t.name, 19), t.entryCount, FormatGoldShort(t.totalGold)))
            if modal.selectedSlug == t.id then
                rowBtn.bg:SetCenterColor(0.16, 0.12, 0.04, 0.96)
                rowBtn.bg:SetEdgeColor(0.98, 0.76, 0.18, 0.98)
            else
                rowBtn.bg:SetCenterColor(0.07, 0.07, 0.10, 0.85)
                rowBtn.bg:SetEdgeColor(0.28, 0.25, 0.18, 0.55)
            end
        else
            rowBtn._tplData = nil
            rowBtn:SetHidden(true)
        end
    end

    modal.pgLbl:SetText(string.format("%d/%d", modal.page, totalPages))
    modal.prevPgBtn:SetEnabled(modal.page > 1)
    modal.nextPgBtn:SetEnabled(modal.page < totalPages)

    local hasTplSel = (selectedTpl ~= nil)
    modal.loadRepBtn:SetEnabled(hasTplSel)
    modal.loadAppBtn:SetEnabled(hasTplSel)
    modal.delBtn:SetEnabled(hasTplSel)
    modal.loadRepBtn:SetAlpha(hasTplSel and 1.0 or 0.40)
    modal.loadAppBtn:SetAlpha(hasTplSel and 1.0 or 0.40)
    modal.delBtn:SetAlpha(hasTplSel and 1.0 or 0.40)

    -- Format tab visual highlights
    local mode = modal.exportMode or "markdown"
    local function StyleTab(btn, active)
        if not btn then return end
        if btn.bg then
            if active then
                btn.bg:SetCenterColor(0.16, 0.12, 0.04, 0.98)
                btn.bg:SetEdgeColor(0.98, 0.78, 0.22, 1.0)
            else
                btn.bg:SetCenterColor(0.07, 0.07, 0.11, 0.85)
                btn.bg:SetEdgeColor(0.32, 0.34, 0.42, 0.65)
            end
        end
    end
    StyleTab(modal.fmtMdBtn,   mode == "markdown")
    StyleTab(modal.fmtFbpBtn,  mode == "fbp1")
    StyleTab(modal.fmtPipeBtn, mode == "pipe")

    -- Build live export text for selected source
    local srcEntries = selectedTpl and selectedTpl.entries or activeEntries
    local srcTitle = selectedTpl and ("Redfur Bid Template: " .. selectedTpl.name) or (bt and bt.planLabel) or "Redfur Active Bid Plan"
    local exportTxt = self:BuildBidPlanExportText(srcEntries, srcTitle, mode)
    modal._lastExportText = exportTxt
    modal._settingExportText = true
    modal.exportEdit:SetText(exportTxt)
    modal._settingExportText = false

    local charLen = #exportTxt
    local maxChars = (modal.exportEdit.GetMaxInputChars and modal.exportEdit:GetMaxInputChars()) or 24000
    if #srcEntries == 0 then
        modal.statusLbl:SetText("|c888888Add stops in the Bid Planner, then Save Template or copy Markdown here.|r")
    elseif charLen > maxChars then
        modal.statusLbl:SetText(string.format("|cFF5555[TRUNCATED - use FBP1 Code]|r |cAAAAAA(%d/%d chars; switch to FBP1 Code)|r", charLen, maxChars))
    elseif charLen <= 1950 then
        modal.statusLbl:SetText(string.format("|c59E08A[OK] %d chars|r |cAAAAAA(1 Discord msg) - Select All -> Ctrl+C to share with Fissal!|r", charLen))
    else
        modal.statusLbl:SetText(string.format("|cFFD700[!] %d chars|r |cAAAAAA(>2000 Discord limit; paste in 2 parts or use FBP1 Code)|r", charLen))
    end
end

--[[ =========================================================================
     INITIALIZATION & EVENT REGISTRATION
========================================================================= ]]--

function FR:InitializeBidTrailEngine()
    self:EnsureBidTrailState()
    self:EnsureBidTemplatesState()
    self:ReconcileSyncedBidTemplates()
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

    -- Shared reader for ESO's native BID_ON_KIOSK_DIALOG state (used on both close snapshot and result arrival)
    local function ResolveNativeBidDialogState(selfRef)
        local win = GetNativeBidDialogObject()
        local winGid = 0
        local winGuildName = ""
        local nativeAmt = nil
        if type(win) == "table" then
            local selDlg = win.dialog
            if selDlg and selDlg.GetSelectedGuildId then
                local okG, rawG = pcall(selDlg.GetSelectedGuildId, selDlg)
                local nG = okG and tonumber(rawG) or nil
                if nG and nG == nG and nG > 0 and nG < math.huge then
                    winGid = math.floor(nG)
                end
            elseif selDlg and selDlg.selectedGuildId then
                local nG = tonumber(selDlg.selectedGuildId)
                if nG and nG == nG and nG > 0 and nG < math.huge then
                    winGid = math.floor(nG)
                end
            end
            local combo = (selDlg and selDlg.guildComboBox) or win.guildComboBox
            if not combo and ZO_ComboBox_ObjectFromContainer then
                local container = ZO_GuildKioskBidDialogGuild or win.guildDropdown or ZO_GuildKioskBidDialogGuildDropdown
                if container then
                    local okCb, cb = pcall(ZO_ComboBox_ObjectFromContainer, container)
                    if okCb then combo = cb end
                end
            end
            if combo and combo.GetSelectedItemData then
                local okSel, sel = pcall(combo.GetSelectedItemData, combo)
                if okSel and type(sel) == "table" then
                    winGuildName = CleanStr(StripEsoMarkup(tostring(sel.name or sel.guildText or "")))
                    if winGid <= 0 then
                        local rawSelGid = tonumber(sel.guildId or sel.id or (type(sel.data) == "table" and sel.data.guildId))
                        if rawSelGid and rawSelGid == rawSelGid and rawSelGid > 0 and rawSelGid < math.huge then
                            winGid = math.floor(rawSelGid)
                        end
                    end
                end
            end
            if winGid <= 0 then
                local rawWinGid = tonumber(win.guildId)
                if rawWinGid and rawWinGid == rawWinGid and rawWinGid > 0 and rawWinGid < math.huge then
                    winGid = math.floor(rawWinGid)
                end
            end
            if winGuildName == "" and winGid > 0 and GetGuildName then
                winGuildName = CleanStr(GetGuildName(winGid) or "")
            end
            local bidInput = win.newBidInput or ZO_GuildKioskBidDialogBidControlsNewBid
            if bidInput and ZO_DefaultCurrencyInputField_GetCurrency then
                local okAmt, rawCurr = pcall(ZO_DefaultCurrencyInputField_GetCurrency, bidInput)
                local nCurr = okAmt and tonumber(rawCurr) or nil
                if nCurr and nCurr == nCurr and nCurr >= 100 and nCurr <= 1e11 then
                    nativeAmt = math.floor(nCurr)
                end
            end
            if not nativeAmt then
                local rawWinAmt = tonumber(win.bidAmount)
                if rawWinAmt and rawWinAmt == rawWinAmt and rawWinAmt >= 100 and rawWinAmt <= 1e11 then
                    nativeAmt = math.floor(rawWinAmt)
                end
            end
        end
        if not nativeAmt and ZO_GuildKioskBidDialogMoneyInput and ZO_GuildKioskBidDialogMoneyInput.GetText and selfRef.ParseGoldAmount then
            local okTxt, rawTxt = pcall(ZO_GuildKioskBidDialogMoneyInput.GetText, ZO_GuildKioskBidDialogMoneyInput)
            if okTxt and type(rawTxt) == "string" and rawTxt ~= "" then
                local parsed = selfRef:ParseGoldAmount(rawTxt)
                if parsed and parsed >= 100 and parsed <= 1e11 then
                    nativeAmt = math.floor(parsed)
                end
            end
        end
        return winGid, winGuildName, nativeAmt
    end

    -- Native ESO Guild Kiosk Bid Window Opened / Closed
    if EVENT_GUILD_KIOSK_CONSIDER_BID_START then
        EVENT_MANAGER:RegisterForEvent(self.name .. "_BidConsiderStart", EVENT_GUILD_KIOSK_CONSIDER_BID_START, function()
            self._inKioskBidWindow = true
            self._lastNativeBidPrefillOk = false
            self._autoBidConsumedThisOpen = false
            self._recentClosedBidContext = nil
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
            self._activeBidDialogNpc = npc
            self:UpdateBidCopilotBannerForInteract(npc, true)
            -- Deferred re-sync if ZO_Dialogs_ShowDialog("BID_ON_KIOSK") or C++ guild bank info finished hydrating after tick 0
            local needDeferredCheck = (not self._lastNativeBidPrefillOk)
                or (self:GetBidTrailMode() == "auto" and self.wayfinderMode == "bidtrail" and (not self._autoBidConsumedThisOpen) and (not self._bidSubmitInFlight))
            if needDeferredCheck and zo_callLater then
                zo_callLater(function()
                    if self._inKioskBidWindow and (not self._bidSubmitInFlight)
                        and ((not self._lastNativeBidPrefillOk) or (self:GetBidTrailMode() == "auto" and self.wayfinderMode == "bidtrail" and not self._autoBidConsumedThisOpen))
                    then
                        local liveNpc = GetUnitName and GetUnitName("interact") or npc
                        self._activeBidDialogNpc = liveNpc
                        self:UpdateBidCopilotBannerForInteract(liveNpc, true)
                    end
                end, 50)
            end
        end)
    end
    if EVENT_GUILD_KIOSK_CONSIDER_BID_STOP then
        EVENT_MANAGER:RegisterForEvent(self.name .. "_BidConsiderStop", EVENT_GUILD_KIOSK_CONSIDER_BID_STOP, function()
            -- Snapshot native dialog guild/amount/trader BEFORE closing banner, because ESO's native Place Bid
            -- calls EndInteraction() immediately while EVENT_GUILD_KIOSK_RESULT arrives ~50-300ms later!
            local snapGid, snapGuildName, snapAmt = ResolveNativeBidDialogState(self)
            local liveNpc = GetUnitName and GetUnitName("interact") or ""
            local snapNpc = (liveNpc ~= "" and liveNpc) or (self._activeBidDialogNpc or "")
            local activeStop = (self.bidCopilotBanner and self.bidCopilotBanner._activeStop) or nil
            self._recentClosedBidContext = {
                npc = snapNpc,
                guildId = snapGid,
                guildName = snapGuildName,
                amount = snapAmt,
                stop = activeStop,
                closedMs = (GetGameTimeMilliseconds and GetGameTimeMilliseconds()) or 0,
            }
            self._inKioskBidWindow = false
            self._lastNativeBidPrefillOk = false
            self._autoBidConsumedThisOpen = false
            self:HideBidCopilotBanner()
        end)
    end

    -- Native ESO Guild Kiosk Result (Bid Confirmed or Error with SI_GUILDKIOSKRESULT translation)
    if EVENT_GUILD_KIOSK_RESULT then
        EVENT_MANAGER:RegisterForEvent(self.name .. "_BidKioskResult", EVENT_GUILD_KIOSK_RESULT, function(_, response)
            local isSuccess = (GUILD_KIOSK_BID_SUCCESSFUL ~= nil and response == GUILD_KIOSK_BID_SUCCESSFUL)
            local inFlight = self._bidSubmitInFlight
            self._bidSubmitInFlight = nil

            local recentCtx = self._recentClosedBidContext
            if recentCtx then
                local nowMs = (GetGameTimeMilliseconds and GetGameTimeMilliseconds()) or 0
                if recentCtx.closedMs and nowMs > 0 and (nowMs - recentCtx.closedMs) > 8000 then
                    recentCtx = nil
                end
            end
            self._recentClosedBidContext = nil

            local winGid, winGuildName, nativeAmt = 0, "", nil
            if not inFlight then
                winGid, winGuildName, nativeAmt = ResolveNativeBidDialogState(self)
                if recentCtx then
                    if winGid <= 0 and (recentCtx.guildId or 0) > 0 then winGid = recentCtx.guildId end
                    if winGuildName == "" and (recentCtx.guildName or "") ~= "" then winGuildName = recentCtx.guildName end
                    if not nativeAmt and recentCtx.amount then nativeAmt = recentCtx.amount end
                end
            end
            local winGuildLower = string.lower(winGuildName or "")

            local function StopMatchesNativeGuild(cand)
                if not cand then return false end
                if winGid > 0 then
                    return tonumber(cand.guildId) == winGid
                end
                if winGuildLower ~= "" then
                    return string.lower(CleanStr(cand.guildName or "")) == winGuildLower
                end
                return true
            end

            local bannerStop = (self.bidCopilotBanner and self.bidCopilotBanner._activeStop)
                or (recentCtx and recentCtx.stop)
                or nil
            if bannerStop and not inFlight and not StopMatchesNativeGuild(bannerStop) then
                bannerStop = nil
            end

            local function ResolveTargetStop(includeCapped)
                if inFlight and inFlight.stop then
                    return inFlight.stop
                end
                if bannerStop then
                    return bannerStop
                end
                local liveNpc = GetUnitName and GetUnitName("interact") or ""
                local npc = (liveNpc ~= "" and liveNpc) or (recentCtx and recentCtx.npc) or (self._activeBidDialogNpc or "")
                local matches = self:FindMatchingUnplacedBidsForTrader(npc, includeCapped)
                for _, m in ipairs(matches) do
                    if StopMatchesNativeGuild(m) then
                        return m
                    end
                end
                return nil
            end

            if isSuccess then
                local stop = ResolveTargetStop(true)
                if stop then
                    local wasRaise = (inFlight and inFlight.wasRaise == true)
                        or (stop.isBidRaise == true)
                        or (stop.existingBidIsOnThisKiosk == true)
                    if not wasRaise and stop.guildId and stop.guildId > 0 then
                        local prevLive = (self._liveWeeklyBidsWeek == select(1, self:GetCurrentTradeWeekBounds())
                            and tonumber(self._liveWeeklyBidsMade[stop.guildId])) or (tonumber(stop.guildActiveBids) or 0)
                        self:RecordLiveWeeklyBidsMade(stop.guildId, prevLive + 1, true)
                    end
                    local placedAmt = (not inFlight and nativeAmt) or stop.amount
                    if self.RecordPlacedBid then
                        self:RecordPlacedBid(stop.guildId, stop.trader, placedAmt)
                    end
                    if not inFlight and nativeAmt and stop.amount and nativeAmt < stop.amount then
                        -- Partial manual raise below planned target: record live escrow and refresh delta without falsely checking off stop
                        self:CollectBidTrailData()
                        if self.UpdateBidsUI and self.consoleWindow and not self.consoleWindow:IsHidden() and self.bidsSubView == "bidplan" then
                            self:UpdateBidsUI()
                        end
                        if self.UpdateWayfinderHUD then self:UpdateWayfinderHUD(true) end
                        local npc = GetUnitName and GetUnitName("interact") or ""
                        if npc ~= "" then
                            self:UpdateBidCopilotBannerForInteract(npc, self._inKioskBidWindow == true)
                        end
                    else
                        if placedAmt and stop.amount and placedAmt > stop.amount then
                            stop.amount = placedAmt
                        end
                        self:CompleteBidStopAndAdvance(stop, false)
                    end
                end
            else
                local reasonText = (GetString and response ~= nil and GetString("SI_GUILDKIOSKRESULT", response)) or ""
                if reasonText == "" then
                    reasonText = "Code " .. tostring(response)
                end
                local targetStop = ResolveTargetStop(true)
                local lowerReason = string.lower(reasonText)
                local isTooMany = (GUILD_KIOSK_TOO_MANY_BIDS ~= nil and response == GUILD_KIOSK_TOO_MANY_BIDS)
                    or string.find(lowerReason, "maximum number of", 1, true) ~= nil
                    or string.find(lowerReason, "too many", 1, true) ~= nil

                local capGuildId = (targetStop and targetStop.guildId) or (not inFlight and winGid) or 0
                if isTooMany and capGuildId and capGuildId > 0 then
                    local maxBids = self:GetMaxGuildKioskBids()
                    local capGuildName = (targetStop and targetStop.guildName)
                        or (winGuildName ~= "" and winGuildName)
                        or (GetGuildName and GetGuildName(capGuildId))
                        or "Guild"
                    self:RecordLiveWeeklyBidsMade(capGuildId, maxBids, true)
                    self.PrintChat(string.format("|cFF6633Guild Kiosk Bid Blocked (%s):|r %s reached |cFFD700%d/%d weekly bids|r - suppressing remaining stops for this guild!",
                        reasonText, capGuildName, maxBids, maxBids))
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
        self:CancelPendingBidAutoPort(true)
        if self.wayfinderMode == "bidtrail" or self.wayfinderMode == "zonenav" then
            if self.speedrunHud and not self.speedrunHud:IsHidden() and self.UpdateWayfinderHUD then
                self:UpdateWayfinderHUD()
            end
        end
    end)
end
