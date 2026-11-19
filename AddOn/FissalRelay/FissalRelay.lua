--[[
    Fissal's Cogwork Relay (FissalRelay)
    Crafted by Echo & Fissal for Fissal Relay and the Redfur Guilds.
    
    Unified high-fidelity LibHistoire event capture, In-Person Kiosk Ground Recon,
    and All-Guild Staff Management Utilities.
]]--

FissalRelay = FissalRelay or {}
local FR = FissalRelay

FR.name = "FissalRelay"
FR.version = "1.9.10"
FR.author = "Echo & Fissal"

-- Native ESO Keybind Labels (referenced by Bindings.xml)
if ZO_CreateStringId then
    ZO_CreateStringId("SI_BINDING_NAME_FISSAL_TOGGLE_CONSOLE", "Toggle Fissal Command Console")
    ZO_CreateStringId("SI_BINDING_NAME_FISSAL_SWEEP_KIOSKS",   "Start / Stop Tamriel Kiosk Sweep")
    ZO_CreateStringId("SI_BINDING_NAME_FISSAL_TOGGLE_HUD",     "Toggle Floating Telemetry HUD")
    ZO_CreateStringId("SI_BINDING_NAME_FISSAL_START_BUMP",     "Start TTC Guild Store Bump")
    ZO_CreateStringId("SI_BINDING_NAME_FISSAL_SPEEDRUN_PORT",  "Port Next Flip Speedrun Stop")
    ZO_CreateStringId("SI_BINDING_NAME_FISSAL_TOGGLE_SPEEDRUN","Toggle Flip Speedrun Checklist HUD")
end

-- Defaults for SavedVariables
local DEFAULT_SAVED_VARS = {
    version = 3,
    historyDepthDays = 30,
    lastSeenEventId = {},
    lastLinkedEventTs = {},
    sales = {},
    kiosks = {},
    knownTradingGuilds = {},
    nextSeq = 0,
    auditExclusions = {},
    autoWelcome = {
        welcomed = {},
        pending = {},
        guildSettings = {},
        autoSendWhenMailOpen = false,
        initialized = false,
        mailDelay = 2500,
    },
    audit = {
        schemaVersion = 3,
        domains = {
            sales = { counter = 0, watermark = 0, generation = 0, valid = false },
            deposits = { counter = 0, watermark = 0, generation = 0, valid = false },
        },
        fingerprint = nil,
    },
    staff = {
        bankDeposits = {},
        rosterSnapshots = {},
        inactivityAudits = {},
        bids = {},
        bidRefunds = {},
        categorySync = {},
    },
    raffle = {
        allowedOfficers = { all = {}, post = {}, dealers = {}, caravan = {} },
        voided = { users = {}, entries = {} },
    },
    rafflePayouts = {},
    settings = {
        chatAnnouncements = true,
        soundEffects = false,
        trackAllGuilds = true,
        autoRosterSnapshotOnLogin = true,
        autoSweepKiosksOnReset = true,
        announceKioskRecon = true,
        showHud = false,
        showHudConfigured = false,
        hudCollapsed = false,
        hudPos = { x = 0, y = 0 },
        bumpGuilds = {},
        bumperPos = { x = 0, y = 0 },
        motdPos = { x = 0, y = 0 },
        showBumper = true,
        bumperAutoReload = false,
        bumperWaitForLibHistoire = true,
        bumperBorderlessMode = true,
        bumperBorderlessConfigured = false,
        autoTrickleKioskProbes = true,
        bankGuilds = {},
        raffleMail = {
            autoShowOnMail = true,
            soundEffects = true,
        },
        raffleMailPos = { x = 0, y = 0 },
        speedrunHideRefuges = true,
        speedrunHudPos = { x = 0, y = 0 },
    },
    speedrun = { weekStart = 0, checkedHubs = {} },
    lastBumpTime = 0,
}

FR.processors = {}
FR.isReady = false
FR.bumpQueue = {}
FR.currentBumpIndex = 0
FR.isBumping = false
FR.bumpCurrentPage = 0
FR.bumpItemsScannedInGuild = 0
FR.bumpTotalItemsScanned = 0

local function ColorText(text, colorHex)
    return string.format("|c%s%s|r", colorHex or "FF9900", text)
end
FR.ColorText = ColorText

local function PrintChat(msg)
    if not FR.savedVars or FR.savedVars.settings.chatAnnouncements then
        local tag = ColorText("[Fissal]", "FF9900")
        df("%s %s", tag, msg)
    end
end
FR.PrintChat = PrintChat

local function PlayFissalSound()
    if FR.savedVars and FR.savedVars.settings and FR.savedVars.settings.soundEffects == true then
        PlaySound(SOUNDS.LOCKPICKING_UNLOCKED)
    end
end
FR.PlayFissalSound = PlayFissalSound

-- Shared UTF-8 byte-boundary & ESO |c/|r tag-safe string truncation
function FR:TruncateUtf8(str, maxBytes)
    if not str then return "" end
    maxBytes = tonumber(maxBytes) or 2048
    if #str <= maxBytes then return str end

    local budget = math.max(1, maxBytes - 2)
    local cut = budget
    while cut > 0 do
        local nextB = string.byte(str, cut + 1)
        if nextB and nextB >= 0x80 and nextB < 0xC0 then
            cut = cut - 1
        else
            break
        end
    end
    local result = string.sub(str, 1, cut)

    local lastPipeC = string.find(result, "|c[^|]*$")
    if lastPipeC and (#result - lastPipeC) < 8 then
        result = string.sub(result, 1, lastPipeC - 1)
    end

    local trailing = #string.match(result, "|*$")
    if trailing % 2 == 1 then
        result = string.sub(result, 1, -2)
    end

    local unescaped = string.gsub(result, "||", "")
    local _, colorStarts = string.gsub(unescaped, "|c", "")
    local _, colorEnds = string.gsub(unescaped, "|r", "")
    if colorStarts > colorEnds then
        result = result .. "|r"
    end
    return result
end

-- Known bankers, assistants, test dummies, and non-kiosk NPCs
local TRADER_BLACKLIST = {
    ["Kargiz"] = true,                     -- Rimmen Banker NPC
    ["Slera Cinna"] = true,                -- Gold Coast Banker NPC
    ["Shuzug"] = true,                     -- Non-ESO synthetic test entry
    ["Angier Stower"] = true,              -- Wayrest Banker NPC
    ["Tythis Andromo"] = true,             -- Banker Assistant
    ["Ezabi"] = true,                      -- Banker Assistant
    ["Fezez"] = true,                      -- Merchant Assistant
    ["Baron Jangleplume"] = true,          -- Banker Assistant
    ["Factotum Property Steward"] = true,   -- Banker Assistant
    ["Giladil the Ragpicker"] = true,       -- Deconstruction Assistant
    ["Zuqoth"] = true,                     -- Armory Assistant
    ["Pyroclast"] = true,                  -- Armory Assistant
    ["Ghrasharog"] = true,                 -- Armory Assistant
}
FR.TRADER_BLACKLIST = TRADER_BLACKLIST

function FR:IsBlacklistedTrader(name)
    if not name or name == "" then return true end
    return TRADER_BLACKLIST[name] == true
end

-- Monotonic Audit & Counter Invariant (Ruling 4.2 - Claude Fable 5.1)
function FR:OnRecordAppended(domain, record)
    if not self.savedVars or not self.savedVars.audit or not self.savedVars.audit.domains then return end
    local a = self.savedVars.audit.domains[domain]
    if not a then return end

    if a.scan then
        -- A rebuild is in flight. Buffer for post-scan drain.
        if record.seq and a.scan.ceiling and record.seq > a.scan.ceiling then
            a.scan.pending[#a.scan.pending + 1] = record.seq
        end
        return
    end

    if record.seq and record.seq > (a.watermark or 0) then
        -- Watermark assigned FIRST so any transient error under-counts rather than over-counts
        a.watermark = record.seq
        a.counter = (a.counter or 0) + 1
    end
end

function FR:GetCount(domain)
    if not self.savedVars or not self.savedVars.audit or not self.savedVars.audit.domains then
        return 0, false
    end
    local a = self.savedVars.audit.domains[domain]
    if not a then return 0, false end

    if a.valid and a.counter then
        return a.counter, a.scan ~= nil
    end

    -- If not valid and not already scanning, trigger background rebuild
    if not a.scan and self.BeginRebuild then
        self:BeginRebuild(domain)
    end
    return a.counter or 0, true
end

-- Helper: Check if the player holds verified staff authority in a canonical Redfur guild (or any Redfur guild when guildId is nil)
function FR:IsPlayerRedfurOfficer(guildId)
    if not GetNumGuilds then return false end
    local function HasStaffAuthority(gId)
        if not gId or gId == 0 or not self:IsRedfurGuild(gId) then return false end
        if IsPlayerGuildMaster and IsPlayerGuildMaster(gId) then
            return true
        end
        if DoesPlayerHaveGuildPermission then
            if (GUILD_PERMISSION_SET_MOTD and DoesPlayerHaveGuildPermission(gId, GUILD_PERMISSION_SET_MOTD))
                or (GUILD_PERMISSION_PROMOTE and DoesPlayerHaveGuildPermission(gId, GUILD_PERMISSION_PROMOTE))
                or (GUILD_PERMISSION_REMOVE and DoesPlayerHaveGuildPermission(gId, GUILD_PERMISSION_REMOVE))
                or (GUILD_PERMISSION_MANAGE_RANKS and DoesPlayerHaveGuildPermission(gId, GUILD_PERMISSION_MANAGE_RANKS))
            then
                return true
            end
        end
        return false
    end

    if guildId ~= nil then
        return HasStaffAuthority(tonumber(guildId) or 0)
    end

    local numGuilds = GetNumGuilds()
    for i = 1, numGuilds do
        if HasStaffAuthority(GetGuildId(i)) then
            return true
        end
    end
    return false
end

-- Helper: Check if the player holds an officer+ rank in any guild
function FR:IsPlayerOfficerInAnyGuild()
    if self:IsPlayerRedfurOfficer() then
        return true
    end
    local numGuilds = GetNumGuilds()
    for i = 1, numGuilds do
        local guildId = GetGuildId(i)
        if IsPlayerGuildMaster and IsPlayerGuildMaster(guildId) then
            return true
        end
        if DoesPlayerHaveGuildPermission and (
            (GUILD_PERMISSION_SET_MOTD and DoesPlayerHaveGuildPermission(guildId, GUILD_PERMISSION_SET_MOTD))
            or (GUILD_PERMISSION_PROMOTE and DoesPlayerHaveGuildPermission(guildId, GUILD_PERMISSION_PROMOTE))
            or (GUILD_PERMISSION_REMOVE and DoesPlayerHaveGuildPermission(guildId, GUILD_PERMISSION_REMOVE))
            or (GUILD_PERMISSION_MANAGE_RANKS and DoesPlayerHaveGuildPermission(guildId, GUILD_PERMISSION_MANAGE_RANKS))
        ) then
            return true
        end
    end
    return false
end

--[[ =========================================================================
     DUPLICATE CHECKING, PER-GUILD INDEXING & SALES INGEST
========================================================================= ]]--

function FR:MarkHudDirty()
    self._hudDirty = true
    self._hudCachedBidsCount = nil
    self._hudCachedRostersCount = nil
end

function FR:GetSaleItemName(sale)
    if not sale then return "" end
    if sale.itemName and sale.itemName ~= "" then
        return sale.itemName
    end
    local link = sale.itemLink
    if not link or link == "" then return "" end
    local raw = GetItemLinkName and GetItemLinkName(link) or ""
    if raw == "" then return "" end
    return zo_strformat and zo_strformat(SI_TOOLTIP_ITEM_NAME, raw) or raw:gsub("%^.*$", "")
end

function FR:GetGuildMemberLookupSet(guildId)
    self._guildMemberLookupCache = self._guildMemberLookupCache or {}
    local now = GetTimeStamp()
    local entry = self._guildMemberLookupCache[guildId]
    if entry and (now - entry.ts) < 60 then
        return entry.set
    end
    local set = {}
    local count = GetNumGuildMembers and GetNumGuildMembers(guildId) or 0
    for m = 1, count do
        local name = GetGuildMemberInfo(guildId, m)
        if name and name ~= "" then
            set[string.lower(name)] = true
        end
    end
    self._guildMemberLookupCache[guildId] = { ts = now, set = set }
    return set
end

function FR:InvalidateGuildMemberLookup(guildId)
    if not self._guildMemberLookupCache then return end
    if guildId then
        self._guildMemberLookupCache[guildId] = nil
    else
        self._guildMemberLookupCache = {}
    end
end

function FR:GetGuildSalesBucket(guildId)
    if not self._salesByGuild then
        self._salesByGuild = {}
        if self.savedVars and self.savedVars.sales then
            for _, s in pairs(self.savedVars.sales) do
                local gId = s and s.guildId
                if gId then
                    local b = self._salesByGuild[gId]
                    if not b then
                        b = {}
                        self._salesByGuild[gId] = b
                    end
                    b[#b + 1] = s
                end
            end
        end
    end
    return self._salesByGuild[guildId] or {}
end

function FR:GetGuildDepositsBucket(guildId)
    if not self._depositsByGuild then
        self._depositsByGuild = {}
        if self.savedVars and self.savedVars.staff and self.savedVars.staff.bankDeposits then
            for _, d in pairs(self.savedVars.staff.bankDeposits) do
                local gId = d and d.guildId
                if gId then
                    local b = self._depositsByGuild[gId]
                    if not b then
                        b = {}
                        self._depositsByGuild[gId] = b
                    end
                    b[#b + 1] = d
                end
            end
        end
    end
    return self._depositsByGuild[guildId] or {}
end

function FR:IsCategoryLinkedCached(guildId, category)
    local key = tostring(category) .. "_" .. tostring(guildId)
    if self._categoryLinked and self._categoryLinked[key] == true then
        return true
    end
    if LibHistoire and LibHistoire.internal and LibHistoire.internal.historyCache then
        local cache = LibHistoire.internal.historyCache:GetCategoryCache(guildId, category)
        if cache and cache.HasLinked and cache:HasLinked() then
            self._categoryLinked = self._categoryLinked or {}
            self._categoryLinked[key] = true
            return true
        end
    end
    return false
end

function FR:AddSale(event, guildId)
    local info = event:GetEventInfo()
    if not info then return false end

    local eventId = event:GetEventId()
    local eventIdStr = Id64ToString(eventId)
    if self.savedVars.sales[eventIdStr] then
        local isLinked = self:IsCategoryLinkedCached(guildId, GUILD_HISTORY_EVENT_CATEGORY_TRADER)
        if isLinked then
            local evTs = event:GetEventTimestampS() or 0
            local lKey = "trader_" .. tostring(guildId)
            self.savedVars.lastLinkedEventTs = self.savedVars.lastLinkedEventTs or {}
            if evTs > (self.savedVars.lastLinkedEventTs[lKey] or 0) then
                self.savedVars.lastLinkedEventTs[lKey] = evTs
            end
        end
        return false -- Duplicate already saved
    end

    self._guildNameCache = self._guildNameCache or {}
    local guildName = self._guildNameCache[guildId]
    if not guildName or guildName == "" then
        guildName = GetGuildName(guildId)
        self._guildNameCache[guildId] = guildName
    end

    local seller = info.sellerDisplayName or ""
    local buyer = info.buyerDisplayName or ""
    local price = info.price or 0
    local quantity = info.quantity or 1
    local itemLink = info.itemLink or ""
    if itemLink ~= "" and not itemLink:find("[", 1, true) then
        local rawLinkName = GetItemLinkName(itemLink) or ""
        local linkName = rawLinkName:gsub("%^.*$", ""):gsub('["\r\n]', '')
        if linkName ~= "" then
            itemLink = itemLink:gsub("|h|h", "|h[" .. linkName .. "]|h")
        end
    end
    local eventTime = event:GetEventTimestampS() or GetTimeStamp()

    -- Check if buyer was an outsider (kiosk sale) via O(1) cached guild member set
    local wasKiosk = true
    if buyer ~= "" then
        local formattedBuyer = string.lower((buyer:sub(1,1) == "@") and buyer or ("@" .. buyer))
        local memberSet = self:GetGuildMemberLookupSet(guildId)
        if memberSet[formattedBuyer] then
            wasKiosk = false
        end
    end

    self.savedVars.nextSeq = (self.savedVars.nextSeq or 0) + 1
    local seq = self.savedVars.nextSeq

    local saleRecord = {
        id = eventIdStr,
        seq = seq,
        timestamp = eventTime,
        guildId = guildId,
        guildName = guildName,
        seller = seller,
        buyer = buyer,
        itemLink = itemLink,
        price = price,
        quant = quantity,
        wasKiosk = wasKiosk,
    }
    self.savedVars.sales[eventIdStr] = saleRecord
    if self._salesByGuild then
        local bucket = self._salesByGuild[guildId]
        if not bucket then
            bucket = {}
            self._salesByGuild[guildId] = bucket
        end
        bucket[#bucket + 1] = saleRecord
    end
    self:OnRecordAppended("sales", saleRecord)
    self.savedVars.totalSalesGold = (self.savedVars.totalSalesGold or 0) + price

    -- Invalidate bump telemetry and member sales caches
    self._memberSalesCache = nil
    local lastBump = self.savedVars.lastBumpTime or self.savedVars.lastBumpTs or 0
    if lastBump > 0 and eventTime >= lastBump then
        self._bumpTelemetryCache = nil
    end

    -- Keep track of latest event ID and linked cursor timestamp for this guild
    local isTraderLinked = self:IsCategoryLinkedCached(guildId, GUILD_HISTORY_EVENT_CATEGORY_TRADER)
    if isTraderLinked then
        local lKey = "trader_" .. tostring(guildId)
        self.savedVars.lastLinkedEventTs = self.savedVars.lastLinkedEventTs or {}
        if eventTime > (self.savedVars.lastLinkedEventTs[lKey] or 0) then
            self.savedVars.lastLinkedEventTs[lKey] = eventTime
        end
    end

    local currentLast = self.savedVars.lastSeenEventId[tostring(guildId)]
    if isTraderLinked or not currentLast then
        local isNewer = not currentLast
        if not isNewer then
            if LibHistoire and LibHistoire.CompareEventIds then
                isNewer = LibHistoire:CompareEventIds(eventIdStr, currentLast) > 0
            else
                local a, b = tonumber(eventIdStr), tonumber(currentLast)
                isNewer = a and b and a > b
            end
        end
        if isNewer then
            self.savedVars.lastSeenEventId[tostring(guildId)] = eventIdStr
        end
    end

    self:MarkHudDirty()
    if self.MarkSavedVarsDirty then
        self:MarkSavedVarsDirty("sale")
    end

    return true
end

function FR:AddBankDeposit(event, guildId)
    local info = event:GetEventInfo()
    if not info or info.currencyType ~= CURT_MONEY then return false end

    local eventId = event:GetEventId()
    local eventIdStr = Id64ToString(eventId)
    local eventTime = event:GetEventTimestampS() or GetTimeStamp()
    if self:IsCategoryLinkedCached(guildId, GUILD_HISTORY_EVENT_CATEGORY_BANKED_CURRENCY) then
        local lKey = "bank_" .. tostring(guildId)
        self.savedVars.lastLinkedEventTs = self.savedVars.lastLinkedEventTs or {}
        if eventTime > (self.savedVars.lastLinkedEventTs[lKey] or 0) then
            self.savedVars.lastLinkedEventTs[lKey] = eventTime
        end
    end

    if self.savedVars.staff.bankDeposits[eventIdStr] then
        return false
    end

    local guildName = GetGuildName(guildId)

    self.savedVars.nextSeq = (self.savedVars.nextSeq or 0) + 1
    local seq = self.savedVars.nextSeq

    local depRecord = {
        id = eventIdStr,
        seq = seq,
        timestamp = eventTime,
        guildId = guildId,
        guildName = guildName,
        depositor = info.displayName or "",
        amount = info.amount or 0,
        rawType = CURT_MONEY,
    }
    self.savedVars.staff.bankDeposits[eventIdStr] = depRecord
    if self._depositsByGuild then
        local bucket = self._depositsByGuild[guildId]
        if not bucket then
            bucket = {}
            self._depositsByGuild[guildId] = bucket
        end
        bucket[#bucket + 1] = depRecord
    end
    self:OnRecordAppended("deposits", depRecord)
    self._raffleMetricsCache = {}
    self:MarkHudDirty()
    if self.InvalidateDepositCache then self:InvalidateDepositCache(guildId) end
    if self.MarkSavedVarsDirty then self:MarkSavedVarsDirty("deposit") end

    return true
end

function FR:AddKioskBid(event, guildId)
    local info = event:GetEventInfo()
    if not info then return false end

    local eventId = event:GetEventId()
    local eventIdStr = Id64ToString(eventId)
    if not self.savedVars.staff.bids then self.savedVars.staff.bids = {} end
    if self.savedVars.staff.bids[eventIdStr] then
        return false
    end

    local guildName = GetGuildName(guildId)
    local eventTime = event:GetEventTimestampS() or GetTimeStamp()
    local bidder = info.displayName or "Staff"
    local amount = info.amount or 0
    local kioskName = info.kioskName or "Unknown Kiosk"

    -- Remove any synthetic "active_*" bid entry for the same guildId and amount
    if not tostring(eventIdStr):find("^active_") then
        for k, existingBid in pairs(self.savedVars.staff.bids) do
            if tostring(k):find("^active_") and existingBid.guildId == guildId and (tonumber(existingBid.amount) or 0) == (tonumber(amount) or 0) then
                self.savedVars.staff.bids[k] = nil
            end
        end
    end

    self.savedVars.staff.bids[eventIdStr] = {
        id = eventIdStr,
        timestamp = eventTime,
        guildId = guildId,
        guildName = guildName,
        bidder = bidder,
        kioskName = kioskName,
        amount = amount,
        status = "Pending",
    }

    if self.savedVars.settings.chatAnnouncements then
        PrintChat(string.format("Kiosk Bid Logged: %s bid %s gold on %s for %s",
            ColorText(bidder, "FFFFFF"),
            ColorText(ZO_LocalizeDecimalNumber(amount), "FFD700"),
            ColorText(kioskName, "00FFCC"),
            ColorText(guildName, "00FF00")))
        PlayFissalSound()
    end

    if self.MarkSavedVarsDirty then self:MarkSavedVarsDirty("bid") end
    return true
end

function FR:AddKioskBidRefund(event, guildId)
    local info = event:GetEventInfo()
    if not info then return false end

    local eventId = event:GetEventId()
    local eventIdStr = Id64ToString(eventId)
    if not self.savedVars.staff.bidRefunds then self.savedVars.staff.bidRefunds = {} end
    if self.savedVars.staff.bidRefunds[eventIdStr] then
        return false
    end

    local guildName = GetGuildName(guildId)
    local eventTime = event:GetEventTimestampS() or GetTimeStamp()
    local kioskName = info.kioskName or "Unknown Kiosk"
    local amount = info.amount or 0

    self.savedVars.staff.bidRefunds[eventIdStr] = {
        id = eventIdStr,
        timestamp = eventTime,
        guildId = guildId,
        guildName = guildName,
        kioskName = kioskName,
        amount = amount,
    }

    -- Mark matching pending bid as Refunded (Lost)
    if self.savedVars.staff.bids then
        for _, bid in pairs(self.savedVars.staff.bids) do
            if bid.guildId == guildId and bid.kioskName == kioskName and bid.status == "Pending" and bid.timestamp <= eventTime then
                bid.status = "Refunded (Lost)"
                bid.refundTime = eventTime
            end
        end
    end

    if self.MarkSavedVarsDirty then self:MarkSavedVarsDirty("bid_refund") end
    return true
end

function FR:AddKioskPurchase(event, guildId)
    local info = event:GetEventInfo()
    if not info then return false end

    local eventId = event:GetEventId()
    local eventIdStr = Id64ToString(eventId)
    if not self.savedVars.staff.bids then self.savedVars.staff.bids = {} end
    if self.savedVars.staff.bids[eventIdStr] then
        return false
    end

    local guildName = GetGuildName(guildId)
    local eventTime = event:GetEventTimestampS() or GetTimeStamp()
    local buyer = info.displayName or "Staff"
    local amount = info.amount or 0
    local kioskName = info.kioskName or "Unknown Kiosk"

    -- Remove any synthetic "active_*" bid entry for the same guildId and amount
    if not tostring(eventIdStr):find("^active_") then
        for k, existingBid in pairs(self.savedVars.staff.bids) do
            if tostring(k):find("^active_") and existingBid.guildId == guildId and (tonumber(existingBid.amount) or 0) == (tonumber(amount) or 0) then
                self.savedVars.staff.bids[k] = nil
            end
        end
    end

    self.savedVars.staff.bids[eventIdStr] = {
        id = eventIdStr,
        timestamp = eventTime,
        guildId = guildId,
        guildName = guildName,
        bidder = buyer,
        kioskName = kioskName,
        amount = amount,
        status = "Direct Purchase (Won)",
    }

    if self.MarkSavedVarsDirty then self:MarkSavedVarsDirty("kiosk_purchase") end
    return true
end

--[[ =========================================================================
     AUTOMATIC PRUNING ENGINE & DATA RETENTION
========================================================================= ]]--

function FR:PruneExpiredData(isManual)
    if not self.savedVars or not self.savedVars.sales then return 0 end

    local historyDepthDays = tonumber(self.savedVars.historyDepthDays) or 30
    local cutoff = GetTimeStamp() - (historyDepthDays * 86400)
    local prunedSalesCount = 0
    local prunedSalesGold = 0

    for id, sale in pairs(self.savedVars.sales) do
        local ts = tonumber(sale.timestamp)
        if ts and ts < cutoff then
            prunedSalesGold = prunedSalesGold + (tonumber(sale.price) or 0)
            self.savedVars.sales[id] = nil
            prunedSalesCount = prunedSalesCount + 1
        end
    end

    if prunedSalesCount > 0 then
        self._salesByGuild = nil
    end
    if prunedSalesGold > 0 then
        self.savedVars.totalSalesGold = math.max(0, (tonumber(self.savedVars.totalSalesGold) or 0) - prunedSalesGold)
    end

    -- Prune staff bank deposits, bids, and bid refunds with the same cutoff.
    local prunedDepositCount = 0
    local prunedStaffCount = 0
    if self.savedVars.staff and self.savedVars.staff.bankDeposits then
        for id, entry in pairs(self.savedVars.staff.bankDeposits) do
            local ts = tonumber(entry and entry.timestamp)
            if ts and ts < cutoff then
                self.savedVars.staff.bankDeposits[id] = nil
                prunedDepositCount = prunedDepositCount + 1
                prunedStaffCount = prunedStaffCount + 1
            end
        end
        if prunedDepositCount > 0 then
            self._depositsByGuild = nil
        end
    end
    for _, tbl in ipairs({ self.savedVars.staff and self.savedVars.staff.bids, self.savedVars.staff and self.savedVars.staff.bidRefunds }) do
        if tbl then
            for id, entry in pairs(tbl) do
                local ts = tonumber(entry and entry.timestamp)
                if ts and ts < cutoff then
                    tbl[id] = nil
                    prunedStaffCount = prunedStaffCount + 1
                end
            end
        end
    end

    if prunedDepositCount > 0 then
        self._raffleMetricsCache = {}
        if self.InvalidateDepositCache then self:InvalidateDepositCache() end
    end

    if prunedSalesCount > 0 then
        self._memberSalesCache = nil
    end
    local totalPruned = prunedSalesCount + prunedStaffCount
    if totalPruned > 0 then
        if self.MarkSavedVarsDirty then self:MarkSavedVarsDirty("prune") end
        if self.savedVars and self.savedVars.audit and self.savedVars.audit.domains then
            if self.savedVars.audit.domains.sales and prunedSalesCount > 0 then
                local a = self.savedVars.audit.domains.sales
                a.counter = math.max(0, (a.counter or 0) - prunedSalesCount)
                a.generation = (a.generation or 0) + 1
            end
            if self.savedVars.audit.domains.deposits and prunedDepositCount > 0 then
                local d = self.savedVars.audit.domains.deposits
                d.counter = math.max(0, (d.counter or 0) - prunedDepositCount)
                d.generation = (d.generation or 0) + 1
            end
        end

        local msg = string.format("Pruning Engine: Purged %s expired records (> %d days old).",
            ColorText(ZO_LocalizeDecimalNumber(totalPruned), "FFD700"), historyDepthDays)
        if prunedStaffCount > 0 then
            msg = msg .. string.format(" (%d staff/bank entries included)", prunedStaffCount)
        end
        PrintChat(msg)
        PlayFissalSound()
    elseif isManual then
        PrintChat(string.format("Pruning Engine: All records are within the %d-day retention window (0 purged).",
            historyDepthDays))
    end

    if self.UpdateHUD then self:UpdateHUD() end
    return prunedSalesCount
end

--[[ =========================================================================
     IN-PERSON TRADER KIOSK GROUND RECON
========================================================================= ]]--

function FR:RecordKioskObservation()
    -- Kiosk ground recon guard: Never record during active TTC bumper passes
    if self.isBumping then return false end

    -- Interaction type guard: Require true trading house interaction (patch-stable)
    local interactType = GetInteractionType and GetInteractionType()
    if interactType ~= INTERACTION_TRADINGHOUSE then return false end

    -- Scene guard: Require active trading house scene
    if SCENE_MANAGER and SCENE_MANAGER.IsShowing then
        if not SCENE_MANAGER:IsShowing("tradinghouse") then return false end
    end

    -- Native Kiosk Unit Guard: Block Banker NPCs (e.g., Slera Cinna, Kargiz, Angier Stower)
    -- that open the player's own Guild Store via INTERACTION_TRADINGHOUSE.
    if IsUnitGuildKiosk and not IsUnitGuildKiosk("interact") then
        return false
    end

    local traderName = GetUnitName("interact")
    if not traderName or traderName == "" then return false end

    -- Blacklist guard: Exclude known bankers, assistants, test dummies, and synthetic entities
    if self:IsBlacklistedTrader(traderName) then return false end

    local guildId, guildName = GetCurrentTradingHouseGuildDetails()
    if not guildName or guildName == "" then
        guildId, guildName = GetTradingHouseGuildDetails(1)
    end
    if not guildName or guildName == "" then
        guildName = "Vacant"
        guildId = 0
    end

    local x, y = GetMapPlayerPosition("player")

    if self.RecordCanonicalKiosk then
        local ok = self:RecordCanonicalKiosk(traderName, guildId, guildName, "Trading House", x, y, false)
        return ok
    end

    local zoneName = GetUnitZone("player")
    if not zoneName or zoneName == "" then
        zoneName = GetPlayerLocationName() or "Tamriel"
    end
    local locationName = GetPlayerLocationName()
    if not locationName or locationName == "" then
        locationName = zoneName
    end

    local nowTs = GetTimeStamp()
    local account = GetDisplayName()

    local prevObs = self.savedVars.kiosks[traderName]
    local isNewOrChanged = not prevObs or prevObs.guildName ~= guildName

    self.savedVars.kiosks[traderName] = {
        trader = traderName,
        guildId = guildId,
        guildName = guildName,
        zone = zoneName,
        city = locationName,
        x = string.format("%.4f", x or 0),
        y = string.format("%.4f", y or 0),
        timestamp = nowTs,
        observedBy = account,
    }

    if isNewOrChanged and self.savedVars.settings.announceKioskRecon then
        PrintChat(string.format("Kiosk Recon: %s in %s (%s) -> %s",
            ColorText(traderName, "FFFFFF"),
            ColorText(locationName, "00FFCC"),
            zoneName,
            ColorText(guildName, "00FF00")))
        PlayFissalSound()
    end
    if isNewOrChanged and self.MarkSavedVarsDirty then
        self:MarkSavedVarsDirty("kiosk_recon")
    end
    return true
end

function FR:ScanOwnedKiosks()
    local numGuilds = GetNumGuilds()
    local found = 0
    local nowTs = GetTimeStamp()
    for i = 1, numGuilds do
        local guildId = GetGuildId(i)
        local guildName = GetGuildName(guildId)
        local traderName = GetGuildOwnedKioskInfo(guildId)

        if traderName and traderName ~= "" then
            if self.RecordCanonicalKiosk then
                self:RecordCanonicalKiosk(traderName, guildId, guildName, "Owned Guild Stall", nil, nil, true)
            else
                local prevObs = self.savedVars.kiosks[traderName]
                if not prevObs then
                    self.savedVars.kiosks[traderName] = {
                        trader = traderName,
                        guildId = guildId,
                        guildName = guildName,
                        zone = "Owned Guild Stall",
                        city = "Guild Ledger",
                        x = "0.0000",
                        y = "0.0000",
                        timestamp = nowTs,
                        observedBy = GetDisplayName(),
                    }
                else
                    prevObs.guildId = guildId
                    prevObs.guildName = guildName
                    prevObs.timestamp = nowTs
                    prevObs.observedBy = GetDisplayName()
                end
            end

            -- Note: Do NOT prematurely mark pending bids as "Won" here just because we currently
            -- hold the stall from the prior week. Active bids placed during the week remain "Pending"
            -- until the upcoming Tuesday reset actually passes.

            found = found + 1
        end
    end
    return found
end

--[[ =========================================================================
     STAFF TOOLS: ROSTER, INACTIVES & RAFFLES / DUES
========================================================================= ]]--

function FR:SnapshotSingleGuildRoster(guildId)
    if not self.savedVars.staff then self.savedVars.staff = {} end
    if not self.savedVars.staff.rosterSnapshots then self.savedVars.staff.rosterSnapshots = {} end

    local guildName = GetGuildName(guildId) or ("Guild " .. tostring(guildId))
    local memberCount = GetNumGuildMembers(guildId)
    local hiredTrader = GetGuildOwnedKioskInfo(guildId) or "None"
    local members = {}
    local rankNames = {}
    local lookupSet = {}
    local now = GetTimeStamp()

    for m = 1, memberCount do
        local name, note, rankIndex, playerStatus, secsSinceLogoff = GetGuildMemberInfo(guildId, m)
        local isOnline = (playerStatus ~= PLAYER_STATUS_OFFLINE)
        local rankName = rankNames[rankIndex]
        if not rankName then
            rankName = GetGuildRankCustomName(guildId, rankIndex)
            if not rankName or rankName == "" then
                rankName = GetDefaultGuildRankName(guildId, rankIndex)
            end
            rankNames[rankIndex] = rankName or "Member"
        end

        if name and name ~= "" then
            lookupSet[string.lower(name)] = true
            members[name] = {
                rank = rankName,
                rankIndex = rankIndex,
                note = (note or ""):gsub("[{}]", ""):sub(1, 250),
                secsSinceLogoff = isOnline and 0 or (secsSinceLogoff or 0),
                isOnline = isOnline,
            }
        end
    end

    self._guildMemberLookupCache = self._guildMemberLookupCache or {}
    self._guildMemberLookupCache[guildId] = { ts = now, set = lookupSet }

    self.savedVars.staff.rosterSnapshots[guildId] = {
        guildName = guildName,
        hiredTrader = hiredTrader,
        timestamp = now,
        memberCount = memberCount,
        members = members,
    }
end

function FR:TakeRosterSnapshot(targetGuildId, onlyRedfur)
    local numGuilds = GetNumGuilds()
    local snapped = 0

    for i = 1, numGuilds do
        local guildId = GetGuildId(i)
        if (not targetGuildId or targetGuildId == guildId) and (not onlyRedfur or self:IsRedfurGuild(guildId)) then
            self:SnapshotSingleGuildRoster(guildId)
            snapped = snapped + 1
        end
    end

    self.savedVars.staff.lastRosterSnapshotTime = GetTimeStamp()
    self:ScanOwnedKiosks()
    self:MarkHudDirty()
    if snapped > 0 and self.MarkSavedVarsDirty then
        self:MarkSavedVarsDirty("roster")
    end
    return snapped
end

function FR:TakeRosterSnapshotAsync(targetGuildId, onlyRedfur)
    local queue = {}
    local numGuilds = GetNumGuilds()
    for i = 1, numGuilds do
        local guildId = GetGuildId(i)
        if (not targetGuildId or targetGuildId == guildId) and (not onlyRedfur or self:IsRedfurGuild(guildId)) then
            queue[#queue + 1] = guildId
        end
    end
    if #queue == 0 then
        self:ScanOwnedKiosks()
        return
    end

    local idx = 1
    local function StepNext()
        if not self.savedVars then return end
        local gId = queue[idx]
        if gId then
            self:SnapshotSingleGuildRoster(gId)
            idx = idx + 1
            if idx <= #queue then
                zo_callLater(StepNext, 50)
                return
            end
        end
        self.savedVars.staff.lastRosterSnapshotTime = GetTimeStamp()
        self:ScanOwnedKiosks()
        self:MarkHudDirty()
        if self.MarkSavedVarsDirty then
            self:MarkSavedVarsDirty("roster")
        end
    end
    StepNext()
end

function FR:ScheduleRosterSnapshot(delayMs, targetGuildId)
    local evName = FR.name .. "_DebouncedRosterSnap"
    EVENT_MANAGER:UnregisterForUpdate(evName)
    EVENT_MANAGER:RegisterForUpdate(evName, tonumber(delayMs) or 2500, function()
        EVENT_MANAGER:UnregisterForUpdate(evName)
        if FR.savedVars then
            FR:TakeRosterSnapshotAsync(targetGuildId)
        end
    end)
end

function FR:AuditInactives(guildIndex, minDays)
    minDays = tonumber(minDays) or 14
    guildIndex = tonumber(guildIndex) or 1

    local numGuilds = GetNumGuilds()
    if guildIndex < 1 or guildIndex > numGuilds then
        PrintChat(string.format("Invalid guild index %d (you are in %d guilds).", guildIndex, numGuilds))
        return
    end

    local guildId = GetGuildId(guildIndex)
    local guildName = GetGuildName(guildId) or "Guild"
    local memberCount = GetNumGuildMembers(guildId)
    local cutoffSecs = minDays * 86400
    local inactives = {}

    for m = 1, memberCount do
        local name, note, rankIndex, playerStatus, secsSinceLogoff = GetGuildMemberInfo(guildId, m)
        local isOnline = (playerStatus ~= PLAYER_STATUS_OFFLINE)
        if not isOnline and (secsSinceLogoff or 0) >= cutoffSecs then
            local days = math.floor((secsSinceLogoff or 0) / 86400)
            local rankName = GetGuildRankCustomName(guildId, rankIndex)
            table.insert(inactives, { name = name, days = days, rank = rankName, note = note })
        end
    end

    table.sort(inactives, function(a, b) return a.days > b.days end)

    -- Key by guildId (stable) rather than guildName (can change).
    self.savedVars.staff.inactivityAudits[tostring(guildId)] = {
        guildId = guildId,
        guildName = guildName,
        minDays = minDays,
        auditedAt = GetTimeStamp(),
        totalMembers = memberCount,
        inactiveCount = #inactives,
        members = inactives,
    }

    PrintChat(string.format("=== Inactivity Audit: %s (%d+ days) ===", ColorText(guildName, "00FFCC"), minDays))
    PrintChat(string.format("Found %s inactive members out of %d total.", ColorText(tostring(#inactives), "FF5555"), memberCount))

    local showMax = math.min(#inactives, 5)
    for i = 1, showMax do
        local m = inactives[i]
        df("  #%d %s (%d days inactive, %s)", i, ColorText(m.name, "FFFFFF"), m.days, m.rank or "Member")
    end
    if #inactives > showMax then
        df("  ...and %d more. Full audit saved to SavedVariables for export!", #inactives - showMax)
    end
    PlayFissalSound()
end

function FR:AuditBankDues(guildIndex, limitDays)
    limitDays = tonumber(limitDays) or 7
    guildIndex = tonumber(guildIndex) or 1

    local numGuilds = GetNumGuilds()
    if guildIndex < 1 or guildIndex > numGuilds then
        PrintChat(string.format("Invalid guild index %d.", guildIndex))
        return
    end

    local guildId = GetGuildId(guildIndex)
    local guildName = GetGuildName(guildId)

    if not self:CanTrackGuildBank(guildId) then
        PrintChat(string.format("Cannot audit bank dues for %s: You do not have permission to view bank deposits in this guild.",
            ColorText(guildName, "FF5555")))
        return
    end

    local nowTs = GetTimeStamp()
    local cutoffTs = nowTs - (limitDays * 86400)

    local depositsByMember = {}
    local totalGold = 0
    local count = 0

    for _, dep in ipairs(self:GetGuildDepositsBucket(guildId)) do
        if dep.timestamp >= cutoffTs then
            local depositor = dep.depositor
            depositsByMember[depositor] = (depositsByMember[depositor] or 0) + dep.amount
            totalGold = totalGold + dep.amount
            count = count + 1
        end
    end

    local sorted = {}
    for member, amt in pairs(depositsByMember) do
        table.insert(sorted, { member = member, amount = amt })
    end
    table.sort(sorted, function(a, b) return a.amount > b.amount end)

    PrintChat(string.format("=== Weekly Bank Audit: %s (Past %d Days) ===", ColorText(guildName, "00FFCC"), limitDays))
    PrintChat(string.format("Total: %s gold across %d deposits from %d contributors.",
        ColorText(ZO_LocalizeDecimalNumber(totalGold), "FFD700"), count, #sorted))

    local showMax = math.min(#sorted, 5)
    for i = 1, showMax do
        local entry = sorted[i]
        df("  #%d %s: %s gold", i, ColorText(entry.member, "FFFFFF"), ColorText(ZO_LocalizeDecimalNumber(entry.amount), "FFD700"))
    end
    PlayFissalSound()
end

-- Retrieve aggregate member sales for a guild within a lookback window
function FR:GetMemberSales(guildId, lookbackDays)
    lookbackDays = tonumber(lookbackDays) or 14
    local nowTs = GetTimeStamp()
    local cacheKey = tostring(guildId) .. ":" .. tostring(lookbackDays)
    self._memberSalesCache = self._memberSalesCache or {}
    local cached = self._memberSalesCache[cacheKey]
    if cached and (nowTs - cached.ts) < 15 then
        return cached.data
    end
    local cutoffTs = nowTs - (lookbackDays * 86400)
    local salesByMember = {}

    -- 1. Scan FissalRelay native per-guild sales bucket
    if self.savedVars and self.savedVars.sales then
        for _, sale in ipairs(self:GetGuildSalesBucket(guildId)) do
            if (sale.timestamp or 0) >= cutoffTs then
                local seller = sale.seller
                if seller and seller ~= "" then
                    local cleanSeller = (seller:sub(1,1) == "@") and seller:sub(2) or seller
                    local lowerSeller = string.lower(cleanSeller)
                    local rec = salesByMember[lowerSeller]
                    if not rec then
                        rec = { count = 0, gold = 0, lastSaleTs = 0, rawName = "@" .. cleanSeller }
                        salesByMember[lowerSeller] = rec
                    end
                    rec.count = rec.count + 1
                    rec.gold = rec.gold + (sale.price or 0)
                    if (sale.timestamp or 0) > rec.lastSaleTs then
                        rec.lastSaleTs = sale.timestamp
                    end
                end
            end
        end
    end

    -- 2. Fallback & cross-reference with MasterMerchant / LibGuildStore if available
    local MM = _G["LibGuildStore_Internal"]
    if MM and MM.guildSales then
        local guildName = GetGuildName(guildId)
        if MM.guildSales[guildName] and MM.guildSales[guildName].sellers then
            -- MM timeframe index: 3=this week, 4=last week, 6=7day, 7=10day, 8=30day
            local mmTf = (lookbackDays <= 7 and 6) or (lookbackDays <= 10 and 7) or (lookbackDays <= 14 and 3) or 8
            for sellerName, data in pairs(MM.guildSales[guildName].sellers) do
                local cleanSeller = (sellerName:sub(1,1) == "@") and sellerName:sub(2) or sellerName
                local lowerSeller = string.lower(cleanSeller)
                local mmGold = (data.sales and (data.sales[mmTf] or data.sales[3] or data.sales[7])) or 0
                local mmCount = (data.count and (data.count[mmTf] or data.count[3] or data.count[7])) or 0
                if mmGold > 0 or mmCount > 0 then
                    local rec = salesByMember[lowerSeller]
                    if not rec then
                        salesByMember[lowerSeller] = { count = mmCount, gold = mmGold, lastSaleTs = nowTs, rawName = "@" .. cleanSeller }
                    else
                        if mmGold > rec.gold then rec.gold = mmGold end
                        if mmCount > rec.count then rec.count = mmCount end
                    end
                end
            end
        end
    end

    self._memberSalesCache[cacheKey] = { ts = nowTs, data = salesByMember }
    return salesByMember
end

function FR:GetMemberDetailedSales(guildId, memberName)
    local clean = string.gsub(string.lower(memberName or ""), "^@", "")
    local now = GetTimeStamp()
    local thisWeekStart = self.GetTuesdayTradeWeek and self:GetTuesdayTradeWeek(now) or (now - 7 * 86400)
    local priorWeekStart = thisWeekStart - 604800

    local thisWeekCount = 0
    local thisWeekGold = 0
    local priorWeekCount = 0
    local priorWeekGold = 0
    local totalCount = 0
    local totalGold = 0
    local lastSaleTs = 0

    if self.savedVars and self.savedVars.sales then
        for _, sale in ipairs(self:GetGuildSalesBucket(guildId)) do
            if sale.seller then
                local sName = string.gsub(string.lower(sale.seller), "^@", "")
                if sName == clean then
                    local ts = tonumber(sale.timestamp) or 0
                    local price = tonumber(sale.price) or 0
                    totalCount = totalCount + 1
                    totalGold = totalGold + price
                    if ts > lastSaleTs then lastSaleTs = ts end
                    if ts >= thisWeekStart then
                        thisWeekCount = thisWeekCount + 1
                        thisWeekGold = thisWeekGold + price
                    elseif ts >= priorWeekStart and ts < thisWeekStart then
                        priorWeekCount = priorWeekCount + 1
                        priorWeekGold = priorWeekGold + price
                    end
                end
            end
        end
    end

    return {
        thisWeekCount = thisWeekCount,
        thisWeekGold = thisWeekGold,
        priorWeekCount = priorWeekCount,
        priorWeekGold = priorWeekGold,
        totalCount = totalCount,
        totalGold = totalGold,
        lastSaleTs = lastSaleTs,
    }
end

-- Grounded Redfur Dues Rules definition
function FR:GetRedfurDuesRule(guildId)
    local gName = string.lower(GetGuildName(guildId) or "")
    if string.find(gName, "post") then
        return {
            key = "POST",
            label = "Redfur Trading Post",
            windowDays = 10,
            minSales = 1,
            minGold = 0,
            raffleCountsAsSale = true,
            raffleGoldThreshold = 1000,
            description = "≥1 sale OR ≥1,000g bank deposit within 10 days"
        }
    elseif string.find(gName, "caravan") then
        return {
            key = "CARAVAN",
            label = "Redfur Trading Caravan",
            windowDays = 15,
            minSales = 1,
            minGold = 0,
            raffleCountsAsSale = false,
            raffleGoldThreshold = 0,
            description = "≥1 sale within 15 days"
        }
    elseif string.find(gName, "dealer") then
        return {
            key = "DEALERS",
            label = "Redfur Dealers",
            windowDays = 10,
            minSales = 0,
            minGold = 25000,
            raffleCountsAsSale = false,
            raffleGoldThreshold = 25000,
            description = "salesGold + bank deposits ≥ 25,000g within 10 days"
        }
    else
        return {
            key = "CUSTOM",
            label = GetGuildName(guildId),
            windowDays = 14,
            minSales = 1,
            minGold = 0,
            raffleCountsAsSale = true,
            raffleGoldThreshold = 1000,
            description = "≥1 sale OR ≥1,000g deposit within 14 days"
        }
    end
end

-- Evaluates whether a member has met their dues based on Redfur standards
function FR:EvaluateRedfurDues(guildId, rawMemberName, deposits, salesCount, salesGold)
    local rule = self:GetRedfurDuesRule(guildId)
    deposits = tonumber(deposits) or 0
    salesCount = tonumber(salesCount) or 0
    salesGold = tonumber(salesGold) or 0

    local duesMet = false
    local reason = ""

    if rule.key == "POST" then
        if salesCount >= 1 then
            duesMet = true
            reason = string.format("%d sales", salesCount)
        elseif deposits >= (rule.raffleGoldThreshold or 1000) then
            duesMet = true
            reason = string.format("%sg deposit", ZO_LocalizeDecimalNumber(deposits))
        else
            reason = "No sales & no deposits (10d)"
        end
    elseif rule.key == "CARAVAN" then
        if salesCount >= 1 then
            duesMet = true
            reason = string.format("%d sales", salesCount)
        else
            reason = "No sales (15d)"
        end
    elseif rule.key == "DEALERS" then
        local total = salesGold + deposits
        if total >= (rule.minGold or 25000) then
            duesMet = true
            reason = string.format("%sg combined", ZO_LocalizeDecimalNumber(total))
        else
            reason = string.format("%sg / 25kg (10d)", ZO_LocalizeDecimalNumber(total))
        end
    else
        if salesCount >= 1 or deposits >= 1000 then
            duesMet = true
            reason = (salesCount >= 1) and string.format("%d sales", salesCount) or string.format("%sg deposit", ZO_LocalizeDecimalNumber(deposits))
        else
            reason = "Dues unmet"
        end
    end

    return duesMet, reason, rule
end

--[[ =========================================================================
     LIBHISTOIRE PROCESSORS & TURBO PUMP ENGINE
========================================================================= ]]--

function FR:CanTrackGuildTrader(guildId)
    if not guildId or guildId == 0 then return false end

    -- 1. Check user preference override in settings if present
    if self.savedVars and self.savedVars.settings and self.savedVars.settings.traderGuilds then
        local userVal = self.savedVars.settings.traderGuilds[guildId]
        if userVal == false then
            return false
        end
    end

    -- 2. Guild privilege check: Trading House unlocked (50+ members)
    -- In ESO, GUILD_PRIVILEGE_TRADING_HOUSE controls whether a guild has a guild store / kiosk
    if DoesGuildHavePrivilege and not DoesGuildHavePrivilege(guildId, GUILD_PRIVILEGE_TRADING_HOUSE) then
        return false
    end

    return true
end

function FR:CanTrackGuildBank(guildId)
    if not guildId or guildId == 0 then return false end

    -- 1. Check user preference override in settings if present
    if self.savedVars and self.savedVars.settings and self.savedVars.settings.bankGuilds then
        local userVal = self.savedVars.settings.bankGuilds[guildId]
        if userVal == false then
            return false
        end
    end

    -- 2. Guild Master check (always has full rights)
    if IsPlayerGuildMaster and IsPlayerGuildMaster(guildId) then
        return true
    end

    -- 3. Guild privilege check: Bank unlocked (10+ members)
    if DoesGuildHavePrivilege and not DoesGuildHavePrivilege(guildId, GUILD_PRIVILEGE_BANK_DEPOSIT) then
        return false
    end

    -- 4. Player rank permission check: View Guild Bank Gold
    -- In ESO, GUILD_PERMISSION_BANK_VIEW_GOLD controls visibility of bank gold and deposit/withdraw history
    if DoesPlayerHaveGuildPermission and GUILD_PERMISSION_BANK_VIEW_GOLD then
        if not DoesPlayerHaveGuildPermission(guildId, GUILD_PERMISSION_BANK_VIEW_GOLD) then
            return false
        end
    end

    return true
end

function FR:CanTrackCategory(guildId, category)
    if category == GUILD_HISTORY_EVENT_CATEGORY_BANKED_CURRENCY then
        return self:CanTrackGuildBank(guildId)
    elseif category == GUILD_HISTORY_EVENT_CATEGORY_TRADER then
        return self:CanTrackGuildTrader(guildId)
    end
    return false
end

function FR:FixLibHistoire()
    if not LibHistoire or not LibHistoire.internal or not LibHistoire.internal.historyCache then return end

    -- Runtime patch: Ensure GuildHistoryServerRequest:ShouldContinue allows paginated initial requests
    if LibHistoire.internal.class and LibHistoire.internal.class.GuildHistoryServerRequest then
        local GHSR = LibHistoire.internal.class.GuildHistoryServerRequest
        if not GHSR._fissalPatched then
            GHSR.ShouldContinue = function(self)
                if self.cache:IsManagedRangeConnectedToPresent() or not self.cache:IsAutoRequesting() then
                    return false
                end
                if self.request then
                    return self.request:IsValid() and not self.request:IsComplete()
                end
                if self:IsInitialRequest() then
                    return false
                end
                return true
            end
            GHSR._fissalPatched = true
        end
    end

    local cacheManager = LibHistoire.internal.historyCache
    local numGuilds = GetNumGuilds()

    for i = 1, numGuilds do
        local guildId = GetGuildId(i)
        for _, category in ipairs({ GUILD_HISTORY_EVENT_CATEGORY_TRADER, GUILD_HISTORY_EVENT_CATEGORY_BANKED_CURRENCY }) do
            local cache = cacheManager:GetCategoryCache(guildId, category)
            if cache then
                local canTrack = self:CanTrackCategory(guildId, category)

                if canTrack then
                    -- 1. Ensure self.guild exists on the cache object as a runtime fallback for LibHistoire bug
                    cache.guild = guildId
                    cache.guildId = guildId

                    -- 2. Clear initialRequestTime lockout if managed range not established yet (fixes 7-day stall)
                    if cache.saveData and cache.saveData.initialRequestTime and not cache:GetOldestManagedEventInfo() then
                        cache.saveData.initialRequestTime = nil
                    end

                    -- 3. Ensure category is auto
                    if cache.GetRequestMode and cache.SetRequestMode and cache:GetRequestMode() == "off" then
                        cache:SetRequestMode("auto")
                    end
                else
                    -- No permission/privilege for this category: ensure category is OFF so LibHistoire doesn't hammer server
                    if cache.GetRequestMode and cache.SetRequestMode and cache:GetRequestMode() ~= "off" then
                        cache:SetRequestMode("off")
                    end
                    -- Clean up any stuck pending request for this forbidden category
                    if cache.DestroyRequest and cache.request then
                        cache:DestroyRequest()
                    end
                end
            end
        end
    end
end

function FR:GetLibHistoireChannelDetails()
    local details = {}
    if not LibHistoire or not LibHistoire.internal or not LibHistoire.internal.historyCache then
        return details
    end

    local cacheManager = LibHistoire.internal.historyCache
    local numGuilds = GetNumGuilds()

    for i = 1, numGuilds do
        local guildId = GetGuildId(i)
        local guildName = GetGuildName(guildId) or ("Guild " .. tostring(guildId))

        -- Trader cache
        local canTrackTrader = self:CanTrackGuildTrader(guildId)
        local traderCache = cacheManager:GetCategoryCache(guildId, GUILD_HISTORY_EVENT_CATEGORY_TRADER)
        local traderLinked = false
        local traderPending = false
        if canTrackTrader and traderCache then
            traderLinked = traderCache.HasLinked and traderCache:HasLinked() or false
            traderPending = (traderCache.HasPendingRequest and traderCache:HasPendingRequest()) or (traderCache.request ~= nil) or false
        end

        -- Bank cache
        local canTrackBank = self:CanTrackGuildBank(guildId)
        local bankCache = cacheManager:GetCategoryCache(guildId, GUILD_HISTORY_EVENT_CATEGORY_BANKED_CURRENCY)
        local bankLinked = false
        local bankPending = false
        if canTrackBank and bankCache then
            bankLinked = bankCache.HasLinked and bankCache:HasLinked() or false
            bankPending = (bankCache.HasPendingRequest and bankCache:HasPendingRequest()) or (bankCache.request ~= nil) or false
        end

        table.insert(details, {
            guildId = guildId,
            guildName = guildName,
            trader = {
                canTrack = canTrackTrader,
                linked = traderLinked,
                pending = traderPending,
            },
            bank = {
                canTrack = canTrackBank,
                linked = bankLinked,
                pending = bankPending,
            },
        })
    end

    return details
end

--[[ =========================================================================
     TRADE WEEK & BUMP TELEMETRY ENGINES
========================================================================= ]]--

-- Canonical Tuesday 3:00 PM ET (19:00 UTC in EDT / 20:00 UTC in EST) Kiosk Trade Week Boundary
local SECONDS_IN_WEEK = 604800
local DAYS_IN_MONTH_UTC = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }

local function IsUsEasternDstAtAfternoonUtc(utcMidnightTs)
    local totalDays = math.floor((tonumber(utcMidnightTs) or 0) / 86400)
    local wday = (totalDays + 4) % 7 -- 0=Sun, 1=Mon, ..., 6=Sat
    local remDays = totalDays
    local y = 1970
    while true do
        local leap = (y % 4 == 0 and (y % 100 ~= 0 or y % 400 == 0))
        local diy = leap and 366 or 365
        if remDays < diy then break end
        remDays = remDays - diy
        y = y + 1
    end
    local leap = (y % 4 == 0 and (y % 100 ~= 0 or y % 400 == 0))
    local m = 1
    while m <= 12 do
        local dim = DAYS_IN_MONTH_UTC[m]
        if m == 2 and leap then dim = 29 end
        if remDays < dim then break end
        remDays = remDays - dim
        m = m + 1
    end
    local d = remDays + 1

    if m > 3 and m < 11 then return true end
    if m < 3 or m > 11 then return false end

    local firstDayWday = (wday - (d - 1)) % 7
    local firstSunday = 1 + ((7 - firstDayWday) % 7)
    if m == 3 then
        local secondSunday = firstSunday + 7
        return d >= secondSunday
    else
        return d < firstSunday
    end
end

local function GetTuesdayResetForMidnightUtc(tuesdayMidnightUtc)
    local resetHourUtc = IsUsEasternDstAtAfternoonUtc(tuesdayMidnightUtc) and 19 or 20
    return tuesdayMidnightUtc + (resetHourUtc * 3600)
end

function FR:IsUsEasternDstAtAfternoonUtc(utcTs)
    return IsUsEasternDstAtAfternoonUtc(utcTs)
end

function FR:GetTuesdayTradeWeek(ts)
    ts = tonumber(ts) or GetTimeStamp()
    local dayIndex = math.floor(ts / 86400)
    local utcDay = (dayIndex + 4) % 7 -- 0=Sun, 1=Mon, 2=Tue, ..., 6=Sat
    local daysSinceTuesday = (utcDay + 5) % 7
    local lastTuesdayMidnight = (dayIndex - daysSinceTuesday) * 86400
    local lastTuesdayReset = GetTuesdayResetForMidnightUtc(lastTuesdayMidnight)
    local weekStart, startTuesdayMidnight
    if ts >= lastTuesdayReset then
        weekStart = lastTuesdayReset
        startTuesdayMidnight = lastTuesdayMidnight
    else
        startTuesdayMidnight = lastTuesdayMidnight - SECONDS_IN_WEEK
        weekStart = GetTuesdayResetForMidnightUtc(startTuesdayMidnight)
    end
    local weekEnd = GetTuesdayResetForMidnightUtc(startTuesdayMidnight + SECONDS_IN_WEEK)
    return weekStart, weekEnd
end

function FR:GetLastSnapshotTime(guildId)
    if not self.savedVars or not self.savedVars.staff then return 0 end
    if guildId and self.savedVars.staff.rosterSnapshots and self.savedVars.staff.rosterSnapshots[guildId] then
        return self.savedVars.staff.rosterSnapshots[guildId].timestamp or 0
    end
    if self.savedVars.staff.lastRosterSnapshotTime and self.savedVars.staff.lastRosterSnapshotTime > 0 then
        return self.savedVars.staff.lastRosterSnapshotTime
    end
    local latest = 0
    if self.savedVars.staff.rosterSnapshots then
        for _, snap in pairs(self.savedVars.staff.rosterSnapshots) do
            if snap.timestamp and snap.timestamp > latest then
                latest = snap.timestamp
            end
        end
    end
    return latest
end

function FR:GetBumpTelemetryDetails()
    local lastBump = self.savedVars and (self.savedVars.lastBumpTime or self.savedVars.lastBumpTs) or 0
    if not lastBump or lastBump == 0 then
        self._bumpTelemetryCache = nil
        return nil
    end

    local now = GetTimeStamp()
    if self._bumpTelemetryCache and self._bumpTelemetryCache.lastBump == lastBump and (now - (self._bumpTelemetryCache.cachedAt or 0)) < 15 then
        self._bumpTelemetryCache.data.elapsed = math.max(now - lastBump, 60)
        return self._bumpTelemetryCache.data
    end

    local elapsed = math.max(now - lastBump, 60)
    local windowHours = elapsed / 3600
    local baselineDuration = math.min(math.max(elapsed, 6 * 3600), 24 * 3600)
    local baselineHours = baselineDuration / 3600
    local baselineStart = lastBump - baselineDuration

    local guilds = {}
    local totalSalesSince = 0
    local totalGoldSince = 0
    local totalSalesPre = 0
    local totalGoldPre = 0

    local guildNames = {}
    local numGuilds = GetNumGuilds()
    for i = 1, numGuilds do
        local gId = GetGuildId(i)
        guildNames[gId] = GetGuildName(gId)
    end

    if self.savedVars and self.savedVars.sales then
        for _, sale in pairs(self.savedVars.sales) do
            local ts = tonumber(sale.timestamp)
            local gId = sale.guildId
            if ts and gId then
                local price = tonumber(sale.price) or 0
                if ts >= lastBump and ts <= now then
                    totalSalesSince = totalSalesSince + 1
                    totalGoldSince = totalGoldSince + price
                    if not guilds[gId] then
                        guilds[gId] = {
                            name = guildNames[gId] or ("Guild " .. tostring(gId)),
                            salesSince = 0,
                            goldSince = 0,
                            salesPre = 0,
                            goldPre = 0,
                        }
                    end
                    guilds[gId].salesSince = guilds[gId].salesSince + 1
                    guilds[gId].goldSince = guilds[gId].goldSince + price
                elseif ts >= baselineStart and ts < lastBump then
                    totalSalesPre = totalSalesPre + 1
                    totalGoldPre = totalGoldPre + price
                    if not guilds[gId] then
                        guilds[gId] = {
                            name = guildNames[gId] or ("Guild " .. tostring(gId)),
                            salesSince = 0,
                            goldSince = 0,
                            salesPre = 0,
                            goldPre = 0,
                        }
                    end
                    guilds[gId].salesPre = guilds[gId].salesPre + 1
                    guilds[gId].goldPre = guilds[gId].goldPre + price
                end
            end
        end
    end

    local rateSince = totalSalesSince / windowHours
    local ratePre = totalSalesPre / baselineHours
    local pctLift = 0
    if ratePre > 0 then
        pctLift = ((rateSince - ratePre) / ratePre) * 100
    elseif totalSalesSince > 0 then
        pctLift = 100
    end

    local guildList = {}
    for gId, gData in pairs(guilds) do
        local gRateSince = gData.salesSince / windowHours
        local gRatePre = gData.salesPre / baselineHours
        local gLift = 0
        if gRatePre > 0 then
            gLift = ((gRateSince - gRatePre) / gRatePre) * 100
        elseif gData.salesSince > 0 then
            gLift = 100
        end
        gData.guildId = gId
        gData.rateSince = gRateSince
        gData.ratePre = gRatePre
        gData.lift = gLift
        table.insert(guildList, gData)
    end
    table.sort(guildList, function(a, b) return a.salesSince > b.salesSince end)

    local result = {
        lastBump = lastBump,
        elapsed = elapsed,
        salesSince = totalSalesSince,
        goldSince = totalGoldSince,
        salesPre = totalSalesPre,
        rateSince = rateSince,
        ratePre = ratePre,
        pctLift = pctLift,
        guilds = guildList,
    }
    self._bumpTelemetryCache = {
        cachedAt = now,
        lastBump = lastBump,
        data = result,
    }
    return result
end

function FR:ResolveBidStatus(bid)
    if not bid then return "Unknown", "888888" end
    local now = GetTimeStamp()
    local bidTs = tonumber(bid.timestamp) or now
    local weekStart, weekEnd = self:GetTuesdayTradeWeek(bidTs)
    local isPastReset = (now >= weekEnd)

    if bid.status and string.find(bid.status, "Direct Purchase") then
        return "Direct Purchase (Won)", "59E08A"
    end

    local ownedTrader = GetGuildOwnedKioskInfo and GetGuildOwnedKioskInfo(bid.guildId)
    local isMatchingOwned = false
    if ownedTrader and ownedTrader ~= "" and bid.kioskName and bid.kioskName ~= "" then
        local cleanOwned = string.lower(ownedTrader)
        local cleanBid = string.lower(bid.kioskName)
        if cleanBid == cleanOwned or string.find(cleanBid, cleanOwned, 1, true) or string.find(cleanOwned, cleanBid, 1, true) then
            isMatchingOwned = true
        end
    end

    if isPastReset then
        if isMatchingOwned then
            return "Won (Active Trader)", "59E08A"
        elseif bid.status and string.find(bid.status, "Refund") then
            return "Refunded (Outbid)", "888888"
        elseif bid.refundTime then
            return "Refunded (Outbid)", "888888"
        else
            return "Closed (Awaiting Refund)", "FFCC00"
        end
    else
        if bid.status and string.find(bid.status, "Refund") then
            return "Refunded (Outbid)", "888888"
        else
            return "Active Bid (Pending Reset)", "00FFCC"
        end
    end
end

function FR:UpdateCategorySyncTelemetry()
    if not LibHistoire or not LibHistoire.internal or not LibHistoire.internal.historyCache then
        return
    end

    if not self.savedVars then return end
    if not self.savedVars.staff then self.savedVars.staff = {} end
    if not self.savedVars.staff.categorySync then self.savedVars.staff.categorySync = {} end

    local cacheManager = LibHistoire.internal.historyCache
    local numGuilds = GetNumGuilds()
    local now = GetTimeStamp()

    for i = 1, numGuilds do
        local guildId = GetGuildId(i)
        local guildName = GetGuildName(guildId) or ("Guild " .. tostring(guildId))

        -- 1. Bank Category Telemetry (Bank -> Gold)
        local bankCache = cacheManager:GetCategoryCache(guildId, GUILD_HISTORY_EVENT_CATEGORY_BANKED_CURRENCY)
        local canTrackBank = self:CanTrackGuildBank(guildId)
        local bankData = nil

        if bankCache and canTrackBank then
            local hasLinked = bankCache.HasLinked and bankCache:HasLinked() or false
            local isProcessing = bankCache.IsProcessing and bankCache:IsProcessing() or false
            local hasPending = (bankCache.HasPendingRequest and bankCache:HasPendingRequest()) or (bankCache.request ~= nil) or false
            local lastLinked = bankCache.GetLastLinkedTime and bankCache:GetLastLinkedTime() or 0
            if hasLinked and lastLinked == 0 then lastLinked = now end

            local _, oldestEventTime = bankCache.GetOldestManagedEventInfo and bankCache:GetOldestManagedEventInfo() or nil
            local _, newestEventTime = bankCache.GetNewestManagedEventInfo and bankCache:GetNewestManagedEventInfo() or nil
            local isGreenBar = hasLinked and (not isProcessing) and (not hasPending)

            bankData = {
                canTrack = true,
                hasLinked = hasLinked,
                isProcessing = isProcessing,
                hasPendingRequest = hasPending,
                lastLinkedTime = lastLinked,
                oldestManagedEventTime = oldestEventTime or 0,
                newestManagedEventTime = newestEventTime or 0,
                isGreenBar = isGreenBar,
                updatedAt = now,
            }
        else
            bankData = {
                canTrack = canTrackBank,
                hasLinked = false,
                isProcessing = false,
                hasPendingRequest = false,
                lastLinkedTime = 0,
                oldestManagedEventTime = 0,
                newestManagedEventTime = 0,
                isGreenBar = false,
                updatedAt = now,
            }
        end

        -- 2. Trader Category Telemetry (Sales)
        local traderCache = cacheManager:GetCategoryCache(guildId, GUILD_HISTORY_EVENT_CATEGORY_TRADER)
        local canTrackTrader = self:CanTrackGuildTrader(guildId)
        local traderData = nil

        if traderCache and canTrackTrader then
            local hasLinked = traderCache.HasLinked and traderCache:HasLinked() or false
            local isProcessing = traderCache.IsProcessing and traderCache:IsProcessing() or false
            local hasPending = (traderCache.HasPendingRequest and traderCache:HasPendingRequest()) or (traderCache.request ~= nil) or false
            local lastLinked = traderCache.GetLastLinkedTime and traderCache:GetLastLinkedTime() or 0
            if hasLinked and lastLinked == 0 then lastLinked = now end

            local _, oldestEventTime = traderCache.GetOldestManagedEventInfo and traderCache:GetOldestManagedEventInfo() or nil
            local _, newestEventTime = traderCache.GetNewestManagedEventInfo and traderCache:GetNewestManagedEventInfo() or nil
            local isGreenBar = hasLinked and (not isProcessing) and (not hasPending)

            traderData = {
                canTrack = true,
                hasLinked = hasLinked,
                isProcessing = isProcessing,
                hasPendingRequest = hasPending,
                lastLinkedTime = lastLinked,
                oldestManagedEventTime = oldestEventTime or 0,
                newestManagedEventTime = newestEventTime or 0,
                isGreenBar = isGreenBar,
                updatedAt = now,
            }
        else
            traderData = {
                canTrack = canTrackTrader,
                hasLinked = false,
                isProcessing = false,
                hasPendingRequest = false,
                lastLinkedTime = 0,
                oldestManagedEventTime = 0,
                newestManagedEventTime = 0,
                isGreenBar = false,
                updatedAt = now,
            }
        end

        self.savedVars.staff.categorySync[guildId] = {
            guildId = guildId,
            guildName = guildName,
            bank = bankData,
            trader = traderData,
            updatedAt = now,
        }
    end
end

function FR:PumpLibHistoire(isManual)
    if not isManual and (self.autoRankBatchActive or self.isAuditBatchRunning) then
        return 0
    end
    if not LibHistoire or not LibHistoire.internal or not LibHistoire.internal.historyCache then
        if isManual then self.PrintChat("LibHistoire cache not ready.") end
        return 0
    end

    self:FixLibHistoire()
    self.requestWatchdog = self.requestWatchdog or {}

    local cacheManager = LibHistoire.internal.historyCache
    local requestManager = cacheManager.requestManager
    local numGuilds = GetNumGuilds()
    local unlinkedCount = 0
    local requestedCount = 0
    local skippedCount = 0
    local clearedStuckCount = 0
    local now = GetTimeStamp()

    for i = 1, numGuilds do
        local guildId = GetGuildId(i)
        for _, category in ipairs({ GUILD_HISTORY_EVENT_CATEGORY_TRADER, GUILD_HISTORY_EVENT_CATEGORY_BANKED_CURRENCY }) do
            local canTrack = self:CanTrackCategory(guildId, category)
            if not canTrack then
                skippedCount = skippedCount + 1
            else
                local cache = cacheManager:GetCategoryCache(guildId, category)
                if cache then
                    local channelKey = string.format("%d_%d", guildId, category)
                    local currentEvents = GetNumGuildHistoryEvents(guildId, category)

                    if not cache:HasLinked() then
                        unlinkedCount = unlinkedCount + 1

                        local isProcessing = (cache.IsProcessing and cache:IsProcessing())
                        if isProcessing then
                            -- LibHistoire is actively processing events toward index 1 (linking).
                            -- DO NOT call VerifyRequest, RequestMissingData, or OnCategoryUpdated
                            -- because OnCategoryUpdated calls RestartProcessingTask, which cancels
                            -- the active processingTask and creates an infinite cancellation loop!
                            self.requestWatchdog[channelKey] = now
                        else
                            -- 1. Proactively call VerifyRequest to clean up completed/invalid requests and re-queue unqueued ones
                            if cache.VerifyRequest then
                                cache:VerifyRequest()
                            end

                            -- 2. Smart Activity Watchdog: Never kill active in-flight requests!
                            local hasPending = (cache.HasPendingRequest and cache:HasPendingRequest()) or (cache.request ~= nil)
                            local prevEvents = self.lastEventCounts and self.lastEventCounts[channelKey] or 0

                            self.lastEventCounts = self.lastEventCounts or {}
                            if currentEvents > prevEvents then
                                -- Active event stream arriving from server! Refresh watchdog timer
                                self.lastEventCounts[channelKey] = currentEvents
                                self.requestWatchdog[channelKey] = now
                            end

                            if hasPending then
                                if not self.requestWatchdog[channelKey] then
                                    self.requestWatchdog[channelKey] = now
                                    self.lastEventCounts[channelKey] = currentEvents
                                elseif type(self.requestWatchdog[channelKey]) == "number" and (now - self.requestWatchdog[channelKey]) >= 120 then
                                    -- Only destroy if completely frozen with 0 events arriving for >120 seconds
                                    if cache.DestroyRequest and cache.request then
                                        cache:DestroyRequest()
                                        clearedStuckCount = clearedStuckCount + 1
                                    end
                                    self.requestWatchdog[channelKey] = nil
                                    self.lastEventCounts[channelKey] = nil
                                    hasPending = false
                                end
                            else
                                self.requestWatchdog[channelKey] = nil
                                self.lastEventCounts[channelKey] = currentEvents
                            end

                            -- 3. If request is clear, request missing data or trigger event processor
                            if not hasPending then
                                if cache.IsManagedRangeConnectedToPresent and cache:IsManagedRangeConnectedToPresent() then
                                    -- Range reached present: wake up processing task to catch up to index 1 if not already processing
                                    if cache.OnCategoryUpdated and not (cache.IsProcessing and cache:IsProcessing()) then
                                        cache:OnCategoryUpdated()
                                    end
                                elseif not cache:GetOldestManagedEventInfo() then
                                    -- No managed range established yet: queue initial handshake
                                    if cache.QueueInitialRequest then
                                        cache:QueueInitialRequest()
                                        requestedCount = requestedCount + 1
                                        self.requestWatchdog[channelKey] = now
                                    elseif cache.RequestMissingData then
                                        cache:RequestMissingData()
                                        requestedCount = requestedCount + 1
                                        self.requestWatchdog[channelKey] = now
                                    end
                                else
                                    -- Standard missing historical range
                                    if cache.RequestMissingData then
                                        cache:RequestMissingData()
                                        requestedCount = requestedCount + 1
                                        self.requestWatchdog[channelKey] = now
                                    end
                                end
                            end
                        end
                    else
                        self.requestWatchdog[channelKey] = nil
                        if self.lastEventCounts then self.lastEventCounts[channelKey] = currentEvents end
                    end
                end
            end
        end
    end

    if requestManager and requestManager.RequestSendNext then
        requestManager:RequestSendNext()
    end

    if isManual then
        if unlinkedCount == 0 then
            local skippedNote = (skippedCount > 0) and string.format(" (%d bank channel(s) skipped: no permission)", skippedCount) or ""
            self.PrintChat(string.format("All active history channels are |c00FF00100%% linked|r and up-to-date!%s", skippedNote))
        else
            local clearedNote = (clearedStuckCount > 0) and string.format(" (%d stalled request(s) cleared)", clearedStuckCount) or ""
            self.PrintChat(string.format("Turbo Pump: Kicked %s request(s). %s channel(s) linking in progress.%s",
                self.ColorText(tostring(requestedCount), "FFD700"), self.ColorText(tostring(unlinkedCount), "00FFCC"), clearedNote))
        end
        PlayFissalSound()
    end

    self:UpdateCategorySyncTelemetry()
    if self.UpdateHUD then self:UpdateHUD() end
    return unlinkedCount
end

function FR:StartHistoryPumper()
    if self.pumperRegistered then return end
    self.pumperRegistered = true

    local function Heartbeat()
        if not FR.isReady then
            zo_callLater(Heartbeat, 2500)
            return
        end

        local unlinked = FR:PumpLibHistoire(false)
        -- If channels are still unlinked, pump actively every 2.5 seconds (matching server rate limit)
        -- Once all channels are 100% linked, relax to 30 seconds
        local nextDelay = (unlinked and unlinked > 0) and 2500 or 30000
        zo_callLater(Heartbeat, nextDelay)
    end

    zo_callLater(Heartbeat, 3000)
end

function FR:SetupProcessors()
    if not LibHistoire or not LibHistoire.IsReady or not LibHistoire:IsReady() then
        return
    end

    local function EnsureCategoryAuto(guildId, category)
        if LibHistoire.internal and LibHistoire.internal.historyCache then
            local cache = LibHistoire.internal.historyCache:GetCategoryCache(guildId, category)
            if cache and cache.GetRequestMode and cache.SetRequestMode then
                if cache:GetRequestMode() == "off" then
                    cache:SetRequestMode("auto")
                end
            end
        end
    end

    local numGuilds = GetNumGuilds()
    for i = 1, numGuilds do
        local guildId = GetGuildId(i)

        -- 1. Trader Sales Processor
        if self:CanTrackGuildTrader(guildId) then
            EnsureCategoryAuto(guildId, GUILD_HISTORY_EVENT_CATEGORY_TRADER)

            if not self.processors["trader_" .. guildId] then
                local processor = LibHistoire:CreateGuildHistoryProcessor(
                    guildId, GUILD_HISTORY_EVENT_CATEGORY_TRADER, "FissalRelay_Trader"
                )

                if processor then
                    -- Incremental linked-cursor resume: if LibHistoire category cache is ALREADY linked,
                    -- resume from (lastLinkedEventTs - 3600) instead of replaying all 30 days on every /reloadui.
                    -- If unlinked, fall back to full 30-day daysCutoff so unlinked history gaps are never skipped.
                    local daysCutoff = GetTimeStamp() - ((self.savedVars.historyDepthDays or 30) * 86400)
                    local afterTs = daysCutoff
                    if self:IsCategoryLinkedCached(guildId, GUILD_HISTORY_EVENT_CATEGORY_TRADER) then
                        local lastLinkedTs = self.savedVars.lastLinkedEventTs and self.savedVars.lastLinkedEventTs["trader_" .. tostring(guildId)]
                        if lastLinkedTs and lastLinkedTs > daysCutoff then
                            afterTs = math.max(daysCutoff, lastLinkedTs - 3600)
                        end
                    end
                    processor:SetAfterEventTime(afterTs)

                    processor:SetEventCallback(function(event)
                        if event:GetEventType() == GUILD_HISTORY_TRADER_EVENT_ITEM_SOLD then
                            FR:AddSale(event, guildId)
                        end
                    end)

                    processor:Start()
                    self.processors["trader_" .. guildId] = processor
                end
            end
        else
            -- Non-trading guild or trader tracking disabled: clean up processor & turn off LibHistoire cache
            if self.processors["trader_" .. guildId] then
                local proc = self.processors["trader_" .. guildId]
                if proc.Stop then proc:Stop() end
                self.processors["trader_" .. guildId] = nil
            end

            if LibHistoire.internal and LibHistoire.internal.historyCache then
                local cache = LibHistoire.internal.historyCache:GetCategoryCache(guildId, GUILD_HISTORY_EVENT_CATEGORY_TRADER)
                if cache and cache.SetRequestMode then
                    cache:SetRequestMode("off")
                    if cache.DestroyRequest and cache.request then
                        cache:DestroyRequest()
                    end
                end
            end
        end

        -- 2. Bank Currency Processor (for Staff Raffle / Dues tracking)
        if self:CanTrackGuildBank(guildId) then
            EnsureCategoryAuto(guildId, GUILD_HISTORY_EVENT_CATEGORY_BANKED_CURRENCY)

            if not self.processors["bank_" .. guildId] then
                local bankProc = LibHistoire:CreateGuildHistoryProcessor(
                    guildId, GUILD_HISTORY_EVENT_CATEGORY_BANKED_CURRENCY, "FissalRelay_Bank"
                )

                if bankProc then
                    local daysCutoff = GetTimeStamp() - ((self.savedVars.historyDepthDays or 30) * 86400)
                    local afterTs = daysCutoff
                    if self:IsCategoryLinkedCached(guildId, GUILD_HISTORY_EVENT_CATEGORY_BANKED_CURRENCY) then
                        local lastLinkedTs = self.savedVars.lastLinkedEventTs and self.savedVars.lastLinkedEventTs["bank_" .. tostring(guildId)]
                        if lastLinkedTs and lastLinkedTs > daysCutoff then
                            afterTs = math.max(daysCutoff, lastLinkedTs - 3600)
                        end
                    end
                    bankProc:SetAfterEventTime(afterTs)

                    bankProc:SetEventCallback(function(event)
                        local eventType = event:GetEventType()
                        if eventType == GUILD_HISTORY_BANKED_CURRENCY_EVENT_DEPOSITED then
                            FR:AddBankDeposit(event, guildId)
                        elseif eventType == GUILD_HISTORY_BANKED_CURRENCY_EVENT_KIOSK_BID then
                            FR:AddKioskBid(event, guildId)
                        elseif eventType == GUILD_HISTORY_BANKED_CURRENCY_EVENT_KIOSK_BID_REFUND then
                            FR:AddKioskBidRefund(event, guildId)
                        elseif eventType == GUILD_HISTORY_BANKED_CURRENCY_EVENT_KIOSK_PURCHASED then
                            FR:AddKioskPurchase(event, guildId)
                        end
                    end)

                    bankProc:Start()
                    self.processors["bank_" .. guildId] = bankProc
                end
            end
        else
            -- If bank processor was previously active on this guild, stop and clean it up
            if self.processors["bank_" .. guildId] then
                local bankProc = self.processors["bank_" .. guildId]
                if bankProc.Stop then bankProc:Stop() end
                self.processors["bank_" .. guildId] = nil
            end

            -- Ensure request mode is OFF in LibHistoire
            if LibHistoire.internal and LibHistoire.internal.historyCache then
                local cache = LibHistoire.internal.historyCache:GetCategoryCache(guildId, GUILD_HISTORY_EVENT_CATEGORY_BANKED_CURRENCY)
                if cache and cache.SetRequestMode then
                    cache:SetRequestMode("off")
                    if cache.DestroyRequest and cache.request then
                        cache:DestroyRequest()
                    end
                end
            end
        end
    end

    -- Register LibHistoire internal callbacks for live telemetry updates
    if LibHistoire and LibHistoire.internal and LibHistoire.internal.RegisterCallback and LibHistoire.internal.callback then
        if not self._libHistoireCallbacksRegistered then
            self._libHistoireCallbacksRegistered = true
            local cb = LibHistoire.internal.callback
            if cb.CATEGORY_LINKED then
                LibHistoire.internal:RegisterCallback(cb.CATEGORY_LINKED, function(guildId, category)
                    FR._categoryLinked = FR._categoryLinked or {}
                    FR._categoryLinked[tostring(category) .. "_" .. tostring(guildId)] = true
                    FR:MarkHudDirty()
                    FR:UpdateCategorySyncTelemetry()
                end)
            end
            if cb.PROCESS_LINKED_EVENTS_FINISHED then
                LibHistoire.internal:RegisterCallback(cb.PROCESS_LINKED_EVENTS_FINISHED, function(guildId, category)
                    FR:UpdateCategorySyncTelemetry()
                end)
            end
            if cb.PROCESS_MISSED_EVENTS_FINISHED then
                LibHistoire.internal:RegisterCallback(cb.PROCESS_MISSED_EVENTS_FINISHED, function(guildId, category)
                    FR:UpdateCategorySyncTelemetry()
                end)
            end
        end
    end

    self.isReady = true
    self:FixLibHistoire()
    self:UpdateCategorySyncTelemetry()
    self:StartHistoryPumper()
end

--[[ =========================================================================
     TTC GUILD BUMPER SCAN ENGINE
========================================================================= ]]--

function FR:IsGuildBumpSelected(guildId)
    if not self.savedVars or not self.savedVars.settings.bumpGuilds then return true end
    local val = self.savedVars.settings.bumpGuilds[guildId]
    if val == nil then
        local kiosk = GetGuildOwnedKioskInfo and GetGuildOwnedKioskInfo(guildId)
        return kiosk ~= nil
    end
    return val == true
end

function FR:SetGuildBumpSelected(guildId, isSelected)
    if not self.savedVars then return end
    if not self.savedVars.settings.bumpGuilds then
        self.savedVars.settings.bumpGuilds = {}
    end
    self.savedVars.settings.bumpGuilds[guildId] = isSelected
end

function FR:EnsureBorderlessForBump()
    if not self.savedVars or not self.savedVars.settings then return false end
    if self.savedVars.settings.bumperBorderlessMode == false then return false end
    if not GetSetting or not SetSetting or not SETTING_TYPE_GRAPHICS or not GRAPHICS_SETTING_FULLSCREEN then
        return false
    end

    -- ESO enum: FULLSCREEN_MODE_WINDOWED = 0, FULLSCREEN_MODE_FULLSCREEN_WINDOWED = 1, FULLSCREEN_MODE_FULLSCREEN_EXCLUSIVE = 2
    local exclusiveVal = tostring(FULLSCREEN_MODE_FULLSCREEN_EXCLUSIVE ~= nil and FULLSCREEN_MODE_FULLSCREEN_EXCLUSIVE or 2)
    local borderlessVal = tostring(FULLSCREEN_MODE_FULLSCREEN_WINDOWED ~= nil and FULLSCREEN_MODE_FULLSCREEN_WINDOWED or 1)
    local okGet, curMode = pcall(GetSetting, SETTING_TYPE_GRAPHICS, GRAPHICS_SETTING_FULLSCREEN)
    if okGet and tostring(curMode) == exclusiveVal then
        local okSet = pcall(SetSetting, SETTING_TYPE_GRAPHICS, GRAPHICS_SETTING_FULLSCREEN, borderlessVal)
        if okSet then
            if ApplySettings then pcall(ApplySettings) end
            PrintChat("|c59E08AAlt-Tab Safe Mode:|r Switched display from Exclusive Fullscreen to |c00FFCCBorderless Windowed Fullscreen|r so you can freely Alt-Tab while bumping!")
            return true
        end
    end
    return false
end

function FR:StopBumperTicker()
    EVENT_MANAGER:UnregisterForUpdate(self.name .. "_BumperTick")
    self.bumpStepState = "idle"
end

function FR:StartBumperTicker()
    local evName = self.name .. "_BumperTick"
    EVENT_MANAGER:UnregisterForUpdate(evName)
    EVENT_MANAGER:RegisterForUpdate(evName, 250, function()
        self:OnBumperTick()
    end)
end

function FR:OnBumperTick()
    if not self.isBumping then
        self:StopBumperTicker()
        return
    end

    local isStoreOpen = (IsTradingHouseOpen and IsTradingHouseOpen())
        or (TRADING_HOUSE_SCENE and (TRADING_HOUSE_SCENE:GetState() == SCENE_SHOWING or TRADING_HOUSE_SCENE:GetState() == SCENE_SHOWN))
    if not isStoreOpen then
        self:CancelBump("Guild Store closed")
        return
    end

    local nowMs = GetGameTimeMilliseconds and GetGameTimeMilliseconds() or (GetTimeStamp() * 1000)
    local st = self.bumpStepState

    if st == "switching_guild" then
        if nowMs >= (self.bumpNextActionMs or 0) then
            if TRADING_HOUSE_SEARCH and TRADING_HOUSE_SEARCH.ResetAllSearchData then
                pcall(function() TRADING_HOUSE_SEARCH:ResetAllSearchData() end)
            end
            self.bumpPageRetries = 0
            self:ExecuteBumpPage()
        end
    elseif st == "waiting_cooldown" then
        local cdMs = GetTradingHouseCooldownRemaining and GetTradingHouseCooldownRemaining() or 0
        if cdMs <= 0 and nowMs >= (self.bumpNextActionMs or 0) then
            self.bumpStepState = "awaiting_response"
            self.bumpSearchSentMs = nowMs
            ExecuteTradingHouseSearch(self.bumpCurrentPage)
        end
    elseif st == "awaiting_response" then
        -- Watchdog: If Alt-Tab frame throttling or a dropped C++ search packet caused
        -- ExecuteTradingHouseSearch to be ignored, retry the page politely after 6.5s!
        if (nowMs - (self.bumpSearchSentMs or nowMs)) >= 6500 then
            self.bumpPageRetries = (self.bumpPageRetries or 0) + 1
            if self.bumpPageRetries <= 3 then
                local entry = self.bumpQueue and self.bumpQueue[self.currentBumpIndex]
                local gName = entry and entry.name or "Guild"
                if self.UpdateBumperUI then
                    self:UpdateBumperUI(string.format("Resuming %s: Page %d (retry %d/3)...",
                        gName, (self.bumpCurrentPage or 0) + 1, self.bumpPageRetries))
                end
                self.bumpStepState = "waiting_cooldown"
                self.bumpNextActionMs = nowMs + 600
            else
                -- Move to next guild if 3 retries on the same page timed out
                local entry = self.bumpQueue and self.bumpQueue[self.currentBumpIndex]
                local gName = entry and entry.name or "Guild"
                PrintChat(string.format("✓ %s bumped (%d items).", ColorText(gName, "00FFCC"), self.bumpItemsScannedInGuild or 0))
                self.currentBumpIndex = self.currentBumpIndex + 1
                self.bumpStepState = "next_guild_delay"
                self.bumpNextActionMs = nowMs + 1000
            end
        end
    elseif st == "next_guild_delay" then
        if nowMs >= (self.bumpNextActionMs or 0) then
            self:StepNextBumpGuild()
        end
    end
end

function FR:StartBump()
    if self.isBumping then
        PrintChat("Bumping is already active. Click [Cancel] to halt.")
        return
    end

    local isStoreOpen = (IsTradingHouseOpen and IsTradingHouseOpen())
        or (TRADING_HOUSE_SCENE and (TRADING_HOUSE_SCENE:GetState() == SCENE_SHOWING or TRADING_HOUSE_SCENE:GetState() == SCENE_SHOWN))
    if not isStoreOpen then
        PrintChat("Please open the Guild Store at a Banker or Guild Trader first.")
        return
    end

    if not TamrielTradeCentre then
        PrintChat("TamrielTradeCentre addon is required for bumping.")
        return
    end

    if TamrielTradeCentre.Settings then
        TamrielTradeCentre.Settings.EnableAutoRecordStoreEntries = true
    end

    -- Automatically switch Exclusive Fullscreen -> Borderless Windowed Fullscreen if enabled
    self:EnsureBorderlessForBump()

    local queue = {}
    local numTradingGuilds = GetNumTradingHouseGuilds()

    if numTradingGuilds <= 1 then
        local guildId, guildName = GetCurrentTradingHouseGuildDetails()
        if guildId and guildId ~= 0 then
            table.insert(queue, { id = guildId, name = guildName })
        end
    else
        local numGuilds = GetNumGuilds()
        for i = 1, numGuilds do
            local gId = GetGuildId(i)
            local gName = GetGuildName(gId)
            if self:IsGuildBumpSelected(gId) then
                table.insert(queue, { id = gId, name = gName })
            end
        end
    end

    if #queue == 0 then
        PrintChat("No guilds selected to bump. Check at least one guild in the Bumper panel.")
        return
    end

    self.bumpQueue = queue
    self.currentBumpIndex = 1
    self.bumpTotalItemsScanned = 0
    self.bumpPageRetries = 0
    self.isBumping = true

    PrintChat(string.format("Beginning TTC Bump across %s guild(s)...", ColorText(tostring(#queue), "00FFCC")))
    if self.UpdateBumperUI then self:UpdateBumperUI() end
    self:StartBumperTicker()
    self:StepNextBumpGuild()
end

function FR:CancelBump(reason)
    self:StopBumperTicker()
    if self.isBumping or self.isWaitingForLibHistoireReload then
        self.isBumping = false
        self.isWaitingForLibHistoireReload = false
        self.bumpQueue = {}
        local msg = reason and string.format("TTC Bumping halted (%s).", reason) or "TTC Bumping / Auto-reload halted by user."
        PrintChat(msg)
        if self.UpdateBumperUI then self:UpdateBumperUI("Bumping halted.") end
    end
end

function FR:HasPendingLibHistoireRequests()
    if not LibHistoire or not LibHistoire.internal or not LibHistoire.internal.historyCache then
        return false, 0, 0
    end

    local cacheManager = LibHistoire.internal.historyCache
    local numGuilds = GetNumGuilds()
    local pendingRequests = 0

    for i = 1, numGuilds do
        local guildId = GetGuildId(i)
        local guildName = GetGuildName(guildId) or ("Guild " .. tostring(guildId))
        for _, cat in ipairs({ GUILD_HISTORY_EVENT_CATEGORY_TRADER, GUILD_HISTORY_EVENT_CATEGORY_BANKED_CURRENCY }) do
            if self:CanTrackCategory(guildId, cat) then
                local cache = cacheManager:GetCategoryCache(guildId, cat)
                if cache then
                    if cache.HasLinked and not cache:HasLinked() then
                        return true, string.format("%s (unlinked)", guildName), 0
                    end
                    local hasPending = (cache.HasPendingRequest and cache:HasPendingRequest())
                        or (cache.request ~= nil)
                        or (cache.hasPendingRequest == true)
                    if hasPending then
                        pendingRequests = pendingRequests + 1
                    end
                end
            end
        end
    end

    local pendingEvents = 0
    for _, proc in pairs(self.processors or {}) do
        if proc.GetPendingEventMetrics then
            local remaining = proc:GetPendingEventMetrics()
            if remaining and remaining > 0 then
                pendingEvents = pendingEvents + remaining
            end
        end
    end

    local isBusy = (pendingRequests > 0) or (pendingEvents > 0)
    return isBusy, pendingRequests, pendingEvents
end

function FR:TriggerBumperAutoReload()
    local waitForLH = self.savedVars and self.savedVars.settings and self.savedVars.settings.bumperWaitForLibHistoire
    self.isWaitingForLibHistoireReload = true
    self.autoReloadStartTime = GetTimeStamp()

    local function DoReload()
        if not self.isWaitingForLibHistoireReload then return end
        self.isWaitingForLibHistoireReload = false
        PrintChat("|c59E08A[Fissal]|r Reloading UI to upload fresh TTC listings...")
        ReloadUI()
    end

    if not waitForLH then
        PrintChat("|c00FFCC[Fissal]|r Bumping complete! Auto-reloading UI in 2 seconds...")
        if self.UpdateBumperUI then
            self:UpdateBumperUI("|c00FFCCReloading UI in 2s...|r")
        end
        zo_callLater(DoReload, 2000)
        return
    end

    -- Check if LibHistoire has active requests or queued events
    local isBusy, numRequests, numEvents = self:HasPendingLibHistoireRequests()
    if not isBusy then
        PrintChat("|c59E08A[Fissal]|r LibHistoire is fully synchronized. Auto-reloading UI in 2 seconds...")
        if self.UpdateBumperUI then
            self:UpdateBumperUI("|c59E08ALibHistoire idle. Reloading in 2s...|r")
        end
        zo_callLater(DoReload, 2000)
        return
    end

    if type(numRequests) == "string" then
        PrintChat(string.format("|cFF9900[Fissal]|r Bumping complete! Waiting for LibHistoire to finish linking before reload (%s)...",
            numRequests))
        if self.UpdateBumperUI then
            self:UpdateBumperUI(string.format("|cFF9900Waiting for LibHistoire (%s)...|r", numRequests))
        end
    else
        PrintChat(string.format("|cFF9900[Fissal]|r Bumping complete! Waiting for LibHistoire requests to finish before reload (%d active, %d queued events)...",
            numRequests or 0, numEvents or 0))
        if self.UpdateBumperUI then
            self:UpdateBumperUI(string.format("|cFF9900Waiting for LibHistoire (%d req, %d ev)...|r", numRequests or 0, numEvents or 0))
        end
    end

    -- Poll every 1.5s until clear or 45s safety timeout
    local maxWaitSeconds = 45
    local function CheckLHPoll()
        if not self.isWaitingForLibHistoireReload then return end

        local elapsed = GetTimeStamp() - self.autoReloadStartTime
        local busy, reqs, evs = self:HasPendingLibHistoireRequests()

        if not busy then
            PrintChat("|c59E08A[Fissal]|r LibHistoire requests complete! Auto-reloading UI now...")
            if self.UpdateBumperUI then
                self:UpdateBumperUI("|c59E08ALibHistoire finished! Reloading...|r")
            end
            zo_callLater(DoReload, 1000)
        elseif elapsed >= maxWaitSeconds then
            PrintChat(string.format("|cFF9900[Fissal]|r LibHistoire wait timeout (%ds reached). Proceeding with UI reload...", maxWaitSeconds))
            DoReload()
        else
            if self.UpdateBumperUI then
                self:UpdateBumperUI(string.format("|cFF9900Waiting for LibHistoire (%ds elapsed)...|r", elapsed))
            end
            zo_callLater(CheckLHPoll, 1500)
        end
    end

    zo_callLater(CheckLHPoll, 1500)
end

function FR:StepNextBumpGuild()
    if not self.isBumping then
        self:StopBumperTicker()
        return
    end

    if self.currentBumpIndex > #self.bumpQueue then
        self:StopBumperTicker()
        self.isBumping = false
        self.savedVars.lastBumpTime = GetTimeStamp()
        self._bumpTelemetryCache = nil
        local bumpedGuilds = {}
        for _, g in ipairs(self.bumpQueue) do
            bumpedGuilds[g.id] = { name = g.name, time = self.savedVars.lastBumpTime }
        end
        self.savedVars.lastBumpGuilds = bumpedGuilds
        PlayFissalSound()
        PrintChat(string.format("All %d guild(s) successfully bumped! Total %s listings recorded for TTC.",
            #self.bumpQueue, ColorText(ZO_LocalizeDecimalNumber(self.bumpTotalItemsScanned), "FFD700")))
        if self.UpdateBumperUI then self:UpdateBumperUI() end

        local isAutoReload = self.savedVars and self.savedVars.settings and self.savedVars.settings.bumperAutoReload
        if isAutoReload then
            self:TriggerBumperAutoReload()
        else
            PrintChat("Hit [ReloadUI] to upload fresh listings to TamrielTradeCentre.")
        end
        return
    end

    local entry = self.bumpQueue[self.currentBumpIndex]
    self.bumpCurrentPage = 0
    self.bumpItemsScannedInGuild = 0
    self.bumpPageRetries = 0

    PrintChat(string.format("[%d/%d] Switching store to %s...",
        self.currentBumpIndex, #self.bumpQueue, ColorText(entry.name, "00FFCC")))
    if self.UpdateBumperUI then self:UpdateBumperUI() end

    SelectTradingHouseGuildId(entry.id)

    local nowMs = GetGameTimeMilliseconds and GetGameTimeMilliseconds() or (GetTimeStamp() * 1000)
    self.bumpStepState = "switching_guild"
    self.bumpNextActionMs = nowMs + 1500
end

function FR:ExecuteBumpPage()
    if not self.isBumping then return end

    local nowMs = GetGameTimeMilliseconds and GetGameTimeMilliseconds() or (GetTimeStamp() * 1000)
    local cdMs = GetTradingHouseCooldownRemaining and GetTradingHouseCooldownRemaining() or 0
    local delay = math.max(cdMs + 600, 2600)
    self.bumpStepState = "waiting_cooldown"
    self.bumpNextActionMs = nowMs + delay
end

function FR:OnTradingHouseSearchResultsForBump()
    if not self.isBumping then return end

    local numItemsOnPage, currentPage, hasMorePages = GetTradingHouseSearchResultsInfo()
    local entry = self.bumpQueue[self.currentBumpIndex]
    local guildName = entry and entry.name or "Guild"
    self.bumpPageRetries = 0

    if numItemsOnPage and numItemsOnPage > 0 then
        self.bumpItemsScannedInGuild = self.bumpItemsScannedInGuild + numItemsOnPage
        self.bumpTotalItemsScanned = self.bumpTotalItemsScanned + numItemsOnPage

        if self.UpdateBumperUI then
            self:UpdateBumperUI(string.format("Bumping %s: Page %d (%d items)...",
                guildName, currentPage + 1, self.bumpItemsScannedInGuild))
        end

        if hasMorePages then
            self.bumpCurrentPage = currentPage + 1
            self:ExecuteBumpPage()
        else
            PrintChat(string.format("✓ %s bumped (%d items).", ColorText(guildName, "00FFCC"), self.bumpItemsScannedInGuild))
            self.currentBumpIndex = self.currentBumpIndex + 1
            local nowMs = GetGameTimeMilliseconds and GetGameTimeMilliseconds() or (GetTimeStamp() * 1000)
            self.bumpStepState = "next_guild_delay"
            self.bumpNextActionMs = nowMs + 1000
        end
    else
        PrintChat(string.format("✓ %s bumped (%d items).", ColorText(guildName, "00FFCC"), self.bumpItemsScannedInGuild))
        self.currentBumpIndex = self.currentBumpIndex + 1
        local nowMs = GetGameTimeMilliseconds and GetGameTimeMilliseconds() or (GetTimeStamp() * 1000)
        self.bumpStepState = "next_guild_delay"
        self.bumpNextActionMs = nowMs + 1000
    end
end

--[[ =========================================================================
     SURGICAL MOTD RAFFLE UPDATER
========================================================================= ]]--

function FR:ReplaceRaffleField(text, fieldLabel, newVal)
    if not text or text == "" then return text, false, nil end

    -- 1. Check explicit placeholder tags first (e.g. {pot}, [pot], {tickets})
    local tags = {
        ["currently at"] = { "{pot}", "[pot]", "{gold}", "[gold]", "{raffle_pot}" },
        ["tickets in pool"] = { "{tickets}", "[tickets]", "{pool}", "[pool]", "{raffle_tickets}" },
        ["entrants"] = { "{entrants}", "[entrants]", "{members}", "[members]", "{raffle_entrants}" },
        ["entries"] = { "{entries}", "[entries]", "{deposits}", "[deposits]", "{raffle_entries}" },
    }
    local list = tags[fieldLabel]
    if list then
        for _, tag in ipairs(list) do
            local s, e = text:find(tag, 1, true)
            if s and e then
                local updated = text:sub(1, s - 1) .. newVal .. text:sub(e + 1)
                return updated, true, tag
            end
        end
    end

    -- 2. Line-by-line surgical replacement (strictly bounds match to the same line to prevent cross-line bleeding)
    local lowerLabel = string.lower(fieldLabel)
    local lowerText = string.lower(text)
    local pos = 1

    while true do
        local labelStart, labelEnd = lowerText:find(lowerLabel, pos, true)
        if not labelStart then break end

        -- Bound to current line
        local lineEnd = text:find("[\r\n]", labelEnd + 1) or (#text + 1)
        local segment = text:sub(labelEnd + 1, lineEnd - 1)

        -- Match: optional color tags, spaces, colons, then digits with commas
        local prefix, oldVal = segment:match("^([|r%s%:%-=]*|c%x%x%x%x%x%x)([%d,]+)")
        if not oldVal then
            prefix, oldVal = segment:match("^([|r%s%:%-=]*)([%d,]+)")
        end

        if oldVal and #oldVal > 0 then
            local replaceStart = labelEnd + 1 + #prefix
            local replaceEnd = replaceStart + #oldVal - 1
            local updated = text:sub(1, replaceStart - 1) .. newVal .. text:sub(replaceEnd + 1)
            return updated, true, oldVal
        end

        pos = labelEnd + 1
    end

    return text, false, nil
end

local function ReplaceRaffleField(text, fieldLabel, newVal)
    return FR:ReplaceRaffleField(text, fieldLabel, newVal)
end

function FR:ResolveGuildId(guildIndexOrId)
    local numGuilds = GetNumGuilds and GetNumGuilds() or 0
    if numGuilds <= 0 then return 0 end

    local function FallbackSingleGuildId()
        local fallbackIdx = self.lastSingleGuildIndex or 1
        if fallbackIdx < 1 or fallbackIdx > numGuilds then fallbackIdx = 1 end
        return GetGuildId(fallbackIdx) or 0
    end

    if guildIndexOrId == nil then return FallbackSingleGuildId() end

    local n = tonumber(guildIndexOrId)
    if n == 0 then
        return FallbackSingleGuildId()
    end
    if n and n >= 1 and n <= numGuilds then
        return GetGuildId(n) or 0
    end
    if n then
        for i = 1, numGuilds do
            if GetGuildId(i) == n then return n end
        end
    end

    local str = tostring(guildIndexOrId):lower()
    for i = 1, numGuilds do
        local gId = GetGuildId(i)
        local gName = (GetGuildName(gId) or ""):lower()
        if gName ~= "" and (gName:find(str, 1, true) or (str:find("post", 1, true) and gName:find("post", 1, true)) or (str:find("dealer", 1, true) and gName:find("dealer", 1, true)) or (str:find("caravan", 1, true) and gName:find("caravan", 1, true))) then
            return gId
        end
    end

    return FallbackSingleGuildId()
end

function FR:GetGuildKey(guildId)
    local id = tonumber(guildId) or 0
    if id == 788815 then return "post" end
    if id == 865409 then return "dealers" end
    if id == 822467 then return "caravan" end
    local gName = (GetGuildName(id) or ""):lower()
    if gName:find("post", 1, true) then return "post" end
    if gName:find("dealer", 1, true) then return "dealers" end
    if gName:find("caravan", 1, true) then return "caravan" end
    return nil
end

function FR:GetGuildShortTag(guildId)
    local key = self:GetGuildKey(guildId)
    if key == "post" then return "Post" end
    if key == "dealers" then return "Dealers" end
    if key == "caravan" then return "Caravan" end
    local gName = GetGuildName(guildId) or "Guild"
    return string.sub(gName, 1, 10)
end

function FR:GetGuildBadgeColor(guildId)
    local key = self:GetGuildKey(guildId)
    if key == "post" then return "FFD700" end
    if key == "dealers" then return "00FFCC" end
    if key == "caravan" then return "FF9900" end
    return "CCCCCC"
end

function FR:IsRedfurGuild(guildId)
    return self:GetGuildKey(guildId) ~= nil
end

function FR:GetRedfurGuilds()
    local list = {}
    local numGuilds = GetNumGuilds()
    local orderWeight = { post = 1, dealers = 2, caravan = 3 }
    for i = 1, numGuilds do
        local gId = GetGuildId(i)
        local gKey = self:GetGuildKey(gId)
        if gKey then
            table.insert(list, {
                guildId = gId,
                guildIndex = i,
                guildName = GetGuildName(gId) or ("Guild " .. i),
                guildKey = gKey,
                shortTag = self:GetGuildShortTag(gId),
                badgeColor = self:GetGuildBadgeColor(gId),
                order = orderWeight[gKey] or 9,
            })
        end
    end
    if #list == 0 then
        for i = 1, numGuilds do
            local gId = GetGuildId(i)
            table.insert(list, {
                guildId = gId,
                guildIndex = i,
                guildName = GetGuildName(gId) or ("Guild " .. i),
                guildKey = tostring(gId),
                shortTag = self:GetGuildShortTag(gId),
                badgeColor = "CCCCCC",
                order = i,
            })
        end
    end
    table.sort(list, function(a, b)
        if a.order ~= b.order then return a.order < b.order end
        return a.guildIndex < b.guildIndex
    end)
    return list
end

function FR:GetMemberRankIndex(guildId, depositorName)
    if not guildId or not depositorName then return 99 end
    local cleanName = tostring(depositorName):gsub("^@", ""):lower()

    -- 1. Try O(1) ESO API lookup first
    if GetGuildMemberIndexFromDisplayName then
        local memberIdx = GetGuildMemberIndexFromDisplayName(guildId, "@" .. cleanName)
            or GetGuildMemberIndexFromDisplayName(guildId, tostring(depositorName))
        if memberIdx and memberIdx > 0 then
            local _, _, rankIndex = GetGuildMemberInfo(guildId, memberIdx)
            if rankIndex then
                return rankIndex
            end
        end
    end

    -- 2. Try live guild roster scan (case-insensitive fallback)
    local memberCount = GetNumGuildMembers(guildId)
    if memberCount and memberCount > 0 then
        for m = 1, memberCount do
            local name, _, rankIndex = GetGuildMemberInfo(guildId, m)
            if name then
                local c = tostring(name):gsub("^@", ""):lower()
                if c == cleanName then
                    return rankIndex
                end
            end
        end
    end

    -- 3. Fall back to saved roster snapshots
    if self.savedVars and self.savedVars.staff and self.savedVars.staff.rosterSnapshots then
        local snap = self.savedVars.staff.rosterSnapshots[guildId]
        if snap and snap.members then
            for name, info in pairs(snap.members) do
                local c = tostring(name):gsub("^@", ""):lower()
                if c == cleanName then
                    return info.rankIndex or 99
                end
            end
        end
    end

    return 99
end

function FR:InvalidateDepositCache(guildId)
    self._raffleMetricsCache = {}
    if self.depositByGuild then
        if guildId then
            self.depositByGuild[guildId] = nil
        else
            self.depositByGuild = {}
        end
    end
    if self.depositCache then
        if guildId then
            self.depositCache[guildId] = nil
        else
            self.depositCache = {}
        end
    end
end

function FR:IsAllowedOfficer(guildKey, depositorName)
    local clean = tostring(depositorName or ""):gsub("^@", ""):lower()
    if clean == "" then return false end

    -- Check server manifest
    local ledger = FR.OfficialRaffleLedger
    if ledger and ledger.allowedOfficers then
        local ao = ledger.allowedOfficers
        if ao.all and (ao.all[clean] or ao.all["@" .. clean]) then return true end
        if guildKey and ao[guildKey] and (ao[guildKey][clean] or ao[guildKey]["@" .. clean]) then return true end
    end

    -- Check local SavedVariables overrides
    local localAo = self.savedVars and self.savedVars.raffle and self.savedVars.raffle.allowedOfficers
    if localAo then
        if localAo.all and (localAo.all[clean] or localAo.all["@" .. clean]) then return true end
        if guildKey and localAo[guildKey] and (localAo[guildKey][clean] or localAo[guildKey]["@" .. clean]) then return true end
    end

    return false
end

function FR:IsVoided(guildKey, depositorName, entryId)
    local clean = tostring(depositorName or ""):gsub("^@", ""):lower()
    local strId = entryId and tostring(entryId) or nil

    -- Check server manifest
    local ledger = FR.OfficialRaffleLedger
    if ledger and ledger.voided then
        local v = ledger.voided
        if clean ~= "" and v.users and (v.users[clean] or v.users["@" .. clean]) then return true end
        if strId and v.entries and v.entries[strId] then return true end
    end

    -- Check local SavedVariables overrides
    local localVoided = self.savedVars and self.savedVars.raffle and self.savedVars.raffle.voided
    if localVoided then
        if clean ~= "" and localVoided.users and (localVoided.users[clean] or localVoided.users["@" .. clean]) then return true end
        if strId and localVoided.entries and localVoided.entries[strId] then return true end
    end

    return false
end

-- Canonical Sunday 7:00 PM ET (23:00 UTC in EDT / 24:00 UTC in EST) raffle cutoff boundary
function FR:GetCurrentRaffleWeekStart(nowTs)
    nowTs = tonumber(nowTs) or GetTimeStamp()
    local dayIndex = math.floor(nowTs / 86400)
    local utcDay = (dayIndex + 4) % 7 -- 0=Sun, 1=Mon, ..., 6=Sat
    local lastSundayMidnight = (dayIndex - utcDay) * 86400
    local lastSundayCutoff = lastSundayMidnight + ((IsUsEasternDstAtAfternoonUtc(lastSundayMidnight) and 23 or 24) * 3600)
    if nowTs >= lastSundayCutoff then
        return lastSundayCutoff
    end
    local prevSundayMidnight = lastSundayMidnight - SECONDS_IN_WEEK
    return prevSundayMidnight + ((IsUsEasternDstAtAfternoonUtc(prevSundayMidnight) and 23 or 24) * 3600)
end

function FR:CalculateRaffleMetrics(guildId, lookbackDays, ticketPrice)
    ticketPrice = tonumber(ticketPrice) or 1000
    local nowTs = GetTimeStamp()

    if not self._raffleMetricsCache then
        self._raffleMetricsCache = {}
    end
    local cacheKey = string.format("%s_%s_%s", tostring(guildId or 0), tostring(lookbackDays or 7), tostring(ticketPrice))
    local cached = self._raffleMetricsCache[cacheKey]
    if cached and cached.ts and (nowTs - cached.ts) < 10 then
        return cached.data
    end

    local cutoffTs
    if type(lookbackDays) == "number" and lookbackDays ~= 7 then
        cutoffTs = nowTs - (lookbackDays * 86400)
    else
        cutoffTs = self:GetCurrentRaffleWeekStart(nowTs)
    end

    local gName = (GetGuildName(guildId) or ""):lower()
    local gKey = gName:find("post", 1, true) and "post" or (gName:find("dealer", 1, true) and "dealers" or (gName:find("caravan", 1, true) and "caravan" or "all"))

    local totalGold = 0
    local entrantsMap = {}
    local entriesCount = 0
    local officerCount = 0
    local voidedCount = 0

    if self.savedVars and self.savedVars.staff and self.savedVars.staff.bankDeposits then
        for _, dep in ipairs(self:GetGuildDepositsBucket(guildId)) do
            if (dep.timestamp or 0) >= cutoffTs then
                local amount = tonumber(dep.amount) or 0
                -- Rule 1: Strict increment parity. Deposits must be an exact positive multiple of ticketPrice!
                if amount > 0 and (amount % ticketPrice == 0) then
                    local depositor = dep.depositor or ""
                    local entryId = dep.id or dep.eventId

                    -- Rule 2: Void check (user or deposit ID)
                    if self:IsVoided(gKey, depositor, entryId) then
                        voidedCount = voidedCount + 1
                    else
                        -- Rule 3: Officer rank check (ranks 1-3 excluded unless exempted in allowedOfficers)
                        local isAllowed = self:IsAllowedOfficer(gKey, depositor)
                        local rankIdx = self:GetMemberRankIndex(guildId, depositor)

                        if not isAllowed and rankIdx <= 3 then
                            officerCount = officerCount + 1
                        else
                            totalGold = totalGold + amount
                            local tickets = math.floor(amount / ticketPrice)
                            entriesCount = entriesCount + 1
                            if depositor ~= "" then
                                entrantsMap[depositor] = (entrantsMap[depositor] or 0) + tickets
                            end
                        end
                    end
                end
            end
        end
    end

    local entrantsCount = NonContiguousCount(entrantsMap)
    local totalTickets = math.floor(totalGold / ticketPrice)

    local result = {
        totalGold = totalGold,
        totalTickets = totalTickets,
        entrants = entrantsCount,
        entries = entriesCount,
        ticketPrice = ticketPrice,
        lookbackDays = lookbackDays,
        officersExcluded = officerCount,
        entriesVoided = voidedCount,
        entrantsMap = entrantsMap,
    }

    self._raffleMetricsCache[cacheKey] = {
        ts = nowTs,
        data = result,
    }
    return result
end


function FR:GetMyRaffleTickets(guildIndexOrId)
    local guildId = self:ResolveGuildId(guildIndexOrId ~= nil and guildIndexOrId or (self.selectedGuildIndex or 1))
    if not guildId or guildId == 0 then
        return {
            hasEntered = false,
            tickets = 0,
            gold = 0,
            totalTickets = 0,
            odds = 0,
            isLive = false,
        }
    end
    local guildName = GetGuildName(guildId) or ""
    local isPost = string.find(guildName, "Post") ~= nil
    local isDealers = string.find(guildName, "Dealer") ~= nil
    local isCaravan = string.find(guildName, "Caravan") ~= nil
    local gKey = self:GetGuildKey(guildId) or (isPost and "post" or (isDealers and "dealers" or (isCaravan and "caravan" or nil)))

    local myRaw = GetDisplayName() or ""
    local myName = string.lower(string.gsub(myRaw, "^@", ""))
    local raffleData = gKey and self.GetRaffleData and self:GetRaffleData(gKey)
    local liveMetrics = self.CalculateRaffleMetrics and self:CalculateRaffleMetrics(guildId, 7, 1000)

    local tickets = 0
    local gold = 0
    local totalTickets = 0
    local isLive = false

    if liveMetrics and liveMetrics.totalGold > 0 then
        totalTickets = liveMetrics.totalTickets or 0
        if liveMetrics.entrantsMap then
            tickets = liveMetrics.entrantsMap[myRaw] or liveMetrics.entrantsMap["@" .. myName] or liveMetrics.entrantsMap[myName] or 0
            gold = tickets * (liveMetrics.ticketPrice or 1000)
            if tickets > 0 then isLive = true end
        end
    end

    if tickets == 0 and raffleData then
        if totalTickets == 0 then totalTickets = raffleData.tickets or 0 end
        local eMap = raffleData.entrantsMap or (type(raffleData.entrants) == "table" and raffleData.entrants)
        if type(eMap) == "table" then
            local e = eMap[myName] or eMap["@" .. myName] or eMap[myRaw]
            if type(e) == "table" then
                tickets = e.tickets or 0
                gold = e.gold or (tickets * 1000)
            elseif type(e) == "number" then
                tickets = e
                gold = tickets * 1000
            end
        end
    end

    local odds = (totalTickets > 0) and ((tickets / totalTickets) * 100) or 0

    return {
        guildId = guildId,
        guildName = guildName,
        guildKey = gKey,
        tickets = tickets,
        gold = gold,
        totalTickets = totalTickets,
        odds = odds,
        isLive = isLive,
        hasEntered = (tickets > 0),
    }
end

function FR:GetRaffleMotDPreview(guildIndexOrId, lookbackDays, ticketPrice)
    local guildId = self:ResolveGuildId(guildIndexOrId)
    if not guildId or guildId == 0 then return nil end

    local guildName = GetGuildName(guildId)
    local currentMotD = GetGuildMotD(guildId) or ""
    local metrics = self:CalculateRaffleMetrics(guildId, lookbackDays, ticketPrice)
    local goldStr = ZO_LocalizeDecimalNumber(metrics.totalGold)
    local ticketsStr = ZO_LocalizeDecimalNumber(metrics.totalTickets)
    local entrantsStr = tostring(metrics.entrants)
    local entriesStr = tostring(metrics.entries)

    local updatedMotD = currentMotD
    local ok1, oldGold, ok2, oldTickets, ok3, oldEntrants, ok4, oldEntries

    updatedMotD, ok1, oldGold = self:ReplaceRaffleField(updatedMotD, "currently at", goldStr)
    updatedMotD, ok2, oldTickets = self:ReplaceRaffleField(updatedMotD, "tickets in pool", ticketsStr)
    updatedMotD, ok3, oldEntrants = self:ReplaceRaffleField(updatedMotD, "entrants", entrantsStr)
    updatedMotD, ok4, oldEntries = self:ReplaceRaffleField(updatedMotD, "entries", entriesStr)

    -- Surgically update date range & drawing date if date engine is available
    if self.ReplaceMotDDateRange and self.GetRaffleDateInfo then
        local dateInfo = self:GetRaffleDateInfo(guildId)
        updatedMotD = self:ReplaceMotDDateRange(updatedMotD, dateInfo)
    end

    local matchedAny = ok1 or ok2 or ok3 or ok4
    local MAX_MOTD_CHARS = MAX_GUILD_MOTD_LENGTH or 2048
    local charCount = (zo_strlen and zo_strlen(updatedMotD)) or #updatedMotD
    local byteCount = #updatedMotD

    return {
        guildId = guildId,
        guildName = guildName,
        currentMotD = currentMotD,
        updatedMotD = updatedMotD,
        metrics = metrics,
        goldStr = goldStr,
        ticketsStr = ticketsStr,
        entrantsStr = entrantsStr,
        entriesStr = entriesStr,
        matchedAny = matchedAny,
        charCount = charCount,
        byteCount = byteCount,
        isOverLimit = (charCount > MAX_MOTD_CHARS),
        oldGold = oldGold,
        oldTickets = oldTickets,
        oldEntrants = oldEntrants,
        oldEntries = oldEntries,
    }
end

function FR:UpdateGuildMotDRaffle(guildIndexOrId, dryRun, lookbackDays, ticketPrice)
    local preview = self:GetRaffleMotDPreview(guildIndexOrId, lookbackDays, ticketPrice)
    if not preview then
        PrintChat("Invalid guild specified for MotD Raffle Update.")
        return false
    end

    local guildId = preview.guildId
    local guildName = preview.guildName
    local hasPermission = DoesPlayerHaveGuildPermission and DoesPlayerHaveGuildPermission(guildId, GUILD_PERMISSION_SET_MOTD)
    local isGM = IsPlayerGuildMaster and IsPlayerGuildMaster(guildId)
    if not (isGM or hasPermission) then
        PrintChat(string.format("|cFF5555Permission Denied:|r You do not have permission to edit the Message of the Day for %s.", ColorText(guildName, "00FFCC")))
        return false
    end

    if preview.currentMotD == "" then
        PrintChat(string.format("Guild %s has an empty MotD.", ColorText(guildName, "00FFCC")))
        return false
    end

    if not preview.matchedAny then
        PrintChat(string.format("No raffle block found in MotD for %s. Type |cFF9900/fissal motd|r to open the manager and insert the template.", ColorText(guildName, "00FFCC")))
        return false
    end

    local MAX_MOTD_CHARS = MAX_GUILD_MOTD_LENGTH or 2048
    local charCount = preview.charCount
    local byteCount = preview.byteCount
    local charColor = (charCount <= (MAX_MOTD_CHARS - 150) and "00FF00") or (charCount <= MAX_MOTD_CHARS and "FFCC00") or "FF5555"

    if dryRun then
        PrintChat(string.format("=== |cFF9900[Fissal]|r MotD Raffle Preview: %s (Past %d Days) ===", ColorText(guildName, "00FFCC"), preview.metrics.lookbackDays))
        PrintChat(string.format("  Pot:       %s -> %s gold", ColorText(preview.oldGold or "?", "888888"), ColorText(preview.goldStr, "FFD700")))
        PrintChat(string.format("  Tickets:   %s -> %s tickets", ColorText(preview.oldTickets or "?", "888888"), ColorText(preview.ticketsStr, "00FFCC")))
        PrintChat(string.format("  Entrants:  %s -> %s members", ColorText(preview.oldEntrants or "?", "888888"), ColorText(preview.entrantsStr, "FFFFFF")))
        PrintChat(string.format("  Entries:   %s -> %s deposits", ColorText(preview.oldEntries or "?", "888888"), ColorText(preview.entriesStr, "FFFFFF")))
        PrintChat(string.format("  Length:    |c%s%d / %d characters|r (|c888888%s bytes|r)", charColor, charCount, MAX_MOTD_CHARS, ZO_LocalizeDecimalNumber(byteCount)))

        if charCount > MAX_MOTD_CHARS then
            PrintChat(string.format("  |cFF5555Warning:|r Message is %d chars over the %d character limit! Type |cFF9900/fissal motd|r to open the editor and trim it.", charCount - MAX_MOTD_CHARS, MAX_MOTD_CHARS))
        else
            PrintChat("Type |cFF9900/fissal motd update " .. tostring(guildIndexOrId or 1) .. "|r to push live to the guild server.")
        end
        return true
    else
        if charCount > MAX_MOTD_CHARS then
            PrintChat(string.format("|cFF5555Error:|r Resulting MotD length (%d / %d characters, %d bytes) exceeds ESO limit by %d characters. Push aborted.",
                charCount, MAX_MOTD_CHARS, byteCount, charCount - MAX_MOTD_CHARS))
            PrintChat("Type |cFF9900/fissal motd|r to open the visual MotD editor, review the message, and trim it before pushing.")
            return false
        end

        SetGuildMotD(guildId, preview.updatedMotD)
        PrintChat(string.format("✓ |c00FF00MotD Raffle Updated for %s!|r Pot: %s gold (%s tickets, %s entrants, %s deposits) [|c%s%d/%d chars|r].",
            ColorText(guildName, "00FFCC"), ColorText(preview.goldStr, "FFD700"), preview.ticketsStr, preview.entrantsStr, preview.entriesStr, charColor, charCount, MAX_MOTD_CHARS))
        PlayFissalSound()
        return true
    end
end

--[[ =========================================================================
     SLASH COMMANDS & CHAT INTERFACE
========================================================================= ]]--

function FR:HandleSlashCommand(arg)
    local args = {}
    for word in string.gmatch(arg or "", "%S+") do
        table.insert(args, word)
    end

    local cmd = string.lower(args[1] or "")

    if cmd == "" or cmd == "console" or cmd == "c" then
        if self.ToggleConsole then
            self:ToggleConsole()
        else
            PrintChat("Clockwork Console initializing...")
        end
    elseif cmd == "help" then
        PrintChat("=== Fissal Relay Prime: Command Console & Artificer ===")
        PrintChat("/fissal (or /fr)           - Open the Master Command Console.")
        PrintChat("/fissal motd               - Open MotD Broadcast Studio with live tokens.")
        PrintChat("/fissal audit (or /inactives) - Open Inactivity & Dues Auditor table.")
        PrintChat("/fissal bids (or /scout)   - Open Kiosk Recon & Bids Vault.")
        PrintChat("/fissal sweep              - Run automated Tamriel Guild Finder & Guild ID Kiosk Sweep.")
        PrintChat("/fissal speedrun (or /fr flip) - Open Flip Speedrun checklist (or '/fr port' for next stop).")
        PrintChat("/fissal raffle             - Open Raffle Mail Assistant (docked to mail).")
        PrintChat("/fissal ui (or /fissal hud) - Toggle floating Fissal status meter HUD.")
        PrintChat("/fissal bump (or /fissal ttc) - Open TTC guild bumper.")
        PrintChat("/fissal sync                - Turbo pump history, scan kiosks, and snap rosters.")
        PrintChat("/fissal status              - Check active relay listeners and stored records.")
        PrintChat("/fissal prune               - Purge sales older than history depth days.")
    elseif cmd == "sweep" or cmd == "kiosksweep" then
        if self.StartKioskSweep then
            self:StartKioskSweep()
        else
            PrintChat("Kiosk Recon Sweep engine initializing...")
        end
    elseif cmd == "probe" then
        if self.StartKioskSweep then
            self:StartKioskSweep({ probeOnly = true })
        else
            PrintChat("Kiosk Recon Probe engine initializing...")
        end
    elseif cmd == "speedrun" or cmd == "sr" or cmd == "flip" then
        if self.ToggleConsole and self.SelectConsoleTab then
            self.bidsSubView = "speedrun"
            self:ToggleConsole(true)
            self:SelectConsoleTab(4)
        elseif self.ToggleSpeedrunHUD then
            self:ToggleSpeedrunHUD(true)
        else
            PrintChat("Flip Speedrun module not ready.")
        end
    elseif cmd == "port" or cmd == "nextstop" or cmd == "hop" then
        if self.PortNextSpeedrunStop then
            self:PortNextSpeedrunStop()
        else
            PrintChat("Flip Speedrun module not ready.")
        end
    elseif cmd == "speedrunhud" or cmd == "srhud" then
        if self.ToggleSpeedrunHUD then
            self:ToggleSpeedrunHUD()
        else
            PrintChat("Flip Speedrun module not ready.")
        end
    elseif cmd == "ui" or cmd == "hud" then
        if self.ToggleHUD then
            self:ToggleHUD()
        else
            PrintChat("HUD interface module not ready.")
        end
    elseif cmd == "bump" or cmd == "ttc" then
        if self.ToggleConsole then
            self:ToggleConsole(true)
            self:SelectConsoleTab(5)
        elseif self.ToggleBumperUI then
            self:ToggleBumperUI()
        else
            self:StartBump()
        end
    elseif cmd == "status" then
        local saleCount = self:GetCount("sales")
        local depositCount = self:GetCount("deposits")
        local kioskCount = NonContiguousCount(self.savedVars.kiosks or {})
        local bidCount = NonContiguousCount(self.savedVars.staff and self.savedVars.staff.bids or {})
        local rosterCount = NonContiguousCount(self.savedVars.staff and self.savedVars.staff.rosterSnapshots or {})
        local traderPermCount, bankPermCount, numGuilds = 0, 0, GetNumGuilds()
        for i = 1, numGuilds do
            local gId = GetGuildId(i)
            if self:CanTrackGuildTrader(gId) then
                traderPermCount = traderPermCount + 1
            end
            if self:CanTrackGuildBank(gId) then
                bankPermCount = bankPermCount + 1
            end
        end

        PrintChat(string.format("Relay Status: %s Sales • %s Kiosks • %s Bids • %s Rosters • %s Bank Deposits (%d Traders, %d Banks Monitored)",
            ColorText(ZO_LocalizeDecimalNumber(saleCount), "00FFCC"),
            ColorText(tostring(kioskCount), "00FF00"),
            ColorText(tostring(bidCount), "FFD700"),
            ColorText(tostring(rosterCount), "00FFFF"),
            ColorText(ZO_LocalizeDecimalNumber(depositCount), "FFAA00"),
            traderPermCount, bankPermCount))
        if self.UpdateHUD then self:UpdateHUD() end
        PlayFissalSound()
    elseif cmd == "prune" then
        self:PruneExpiredData(true)
    elseif cmd == "scout" or cmd == "kiosks" then
        if self.ToggleConsole and #args <= 1 then
            self:ToggleConsole(true)
            self:SelectConsoleTab(4)
        else
            local kioskCount = NonContiguousCount(self.savedVars.kiosks or {})
            PrintChat(string.format("=== Ground Recon: %s Verified Kiosks ===", ColorText(tostring(kioskCount), "00FF00")))
            local list = {}
            for trader, data in pairs(self.savedVars.kiosks or {}) do
                table.insert(list, data)
            end
            table.sort(list, function(a, b) return a.timestamp > b.timestamp end)
            local showMax = math.min(#list, 6)
            for i = 1, showMax do
                local k = list[i]
                df("  • %s (%s, %s) -> %s", ColorText(k.trader, "FFFFFF"), k.city or "?", k.zone or "?", ColorText(k.guildName, "00FFCC"))
            end
            if #list > showMax then
                df("  ...and %d more scouted kiosks.", #list - showMax)
            end
            if self.UpdateHUD then self:UpdateHUD() end
            PlayFissalSound()
        end
    elseif cmd == "bids" or cmd == "bidding" then
        if self.ToggleConsole and #args <= 1 then
            self:ToggleConsole(true)
            self:SelectConsoleTab(4)
        else
            local bidCount = NonContiguousCount(self.savedVars.staff and self.savedVars.staff.bids or {})
            PrintChat(string.format("=== Guild Kiosk Bids Ledger: %s Recorded ===", ColorText(tostring(bidCount), "FFD700")))
            local list = {}
            for _, b in pairs(self.savedVars.staff and self.savedVars.staff.bids or {}) do
                table.insert(list, b)
            end
            table.sort(list, function(a, b) return a.timestamp > b.timestamp end)
            local showMax = math.min(#list, 8)
            for i = 1, showMax do
                local b = list[i]
                local statusColor = (b.status == "Won" or b.status == "Direct Purchase (Won)") and "00FF00" or (b.status == "Refunded (Lost)" and "FF5555" or "FFD700")
                df("  • [%s] %s: %s gold by %s -> %s (%s)",
                    ColorText(b.guildName or "Guild", "00FFCC"),
                    ColorText(b.kioskName or "Kiosk", "FFFFFF"),
                    ColorText(ZO_LocalizeDecimalNumber(b.amount or 0), "FFD700"),
                    b.bidder or "Staff",
                    ColorText(b.status or "Pending", statusColor),
                    ZO_FormatDurationAgo(GetTimeStamp() - (b.timestamp or GetTimeStamp())))
            end
            if #list > showMax then
                df("  ...and %d more historical bids.", #list - showMax)
            end
            if self.UpdateHUD then self:UpdateHUD() end
            PlayFissalSound()
        end
    elseif cmd == "tickets" or cmd == "mytickets" then
        local myName = GetDisplayName() or "@player"
        PrintChat(string.format("=== Raffle Ticket Status for %s ===", ColorText(myName, "00FFCC")))
        local totalMyTickets = 0
        local foundAny = false
        for g = 1, GetNumGuilds() do
            local gId = GetGuildId(g)
            local gName = GetGuildName(gId) or ""
            if gName ~= "" and (self:IsRedfurGuild(gId) or string.find(gName, "Redfur")) then
                foundAny = true
                local res = self:GetMyRaffleTickets(gId)
                if res.hasEntered then
                    totalMyTickets = totalMyTickets + res.tickets
                    local srcBadge = res.isLive and "|c59E08A[Live Bank]|r" or "|c00FFCC[Sealed Ledger]|r"
                    df("  • [%s] %s: |c00FFCC%s tickets|r (%s gold) — |c59E08A%.1f%% win odds|r %s",
                        ColorText(gName, "00FFCC"),
                        ColorText(myName, "FFFFFF"),
                        ZO_LocalizeDecimalNumber(res.tickets),
                        ZO_LocalizeDecimalNumber(res.gold),
                        res.odds,
                        srcBadge)
                else
                    df("  • [%s] No tickets entered yet this cycle. (1,000g = 1 ticket)", ColorText(gName, "888888"))
                end
            end
        end
        if not foundAny then
            PrintChat("|cFFAA00No Redfur raffle guilds were found in your active guild slots.|r")
        elseif totalMyTickets > 0 then
            PrintChat(string.format("Total across Redfur guilds: |c00FFCC%s tickets|r. Good luck in the draw!", ZO_LocalizeDecimalNumber(totalMyTickets)))
        else
            PrintChat("Deposit gold in the guild bank anytime before Sunday 7 PM ET to enter the raffle!")
        end
        PlayFissalSound()
    elseif cmd == "inactives" or cmd == "audit" then
        if self.ToggleConsole and #args <= 1 then
            self:ToggleConsole(true)
            self:SelectConsoleTab(3)
        else
            local gIdx = tonumber(args[2]) or 1
            local days = tonumber(args[3]) or 14
            self:AuditInactives(gIdx, days)
        end
    elseif cmd == "ranks" or cmd == "autoranks" or cmd == "autorank" or cmd == "ar" then
        if self.ToggleConsole then
            self:ToggleConsole(true)
            self:SelectConsoleTab(6)
        else
            PrintChat("Auto-Ranks module initializing...")
        end
    elseif cmd == "dues" or cmd == "bank" then
        local gIdx = tonumber(args[2]) or 1
        local days = tonumber(args[3]) or 7
        self:AuditBankDues(gIdx, days)
    elseif cmd == "motd" then
        local subCmd = string.lower(args[2] or "")
        if subCmd == "" or subCmd == "ui" or subCmd == "menu" or subCmd == "window" or subCmd == "open" then
            if self.ToggleConsole then
                self:ToggleConsole(true)
                self:SelectConsoleTab(2)
            elseif self.ToggleMotDUI then
                self:ToggleMotDUI(true)
            else
                PrintChat("MotD Interface module initializing...")
            end
        else
            local gIndex = tonumber(args[3]) or 1
            local days = tonumber(args[4]) or 7

            if subCmd == "update" or subCmd == "push" or subCmd == "set" then
                self:UpdateGuildMotDRaffle(gIndex, false, days)
            else
                self:UpdateGuildMotDRaffle(gIndex, true, days)
            end
        end
    elseif cmd == "raffle" or cmd == "payout" or cmd == "payouts" then
        local subCmd = (cmd == "raffle") and string.lower(args[2] or "") or "mail"
        if subCmd == "allow" then
            local tag = args[3]
            local guild = string.lower(args[4] or "all")
            if not tag or tag == "" then
                PrintChat("Usage: |cFF9900/fissal raffle allow @handle [guild]|r")
            else
                local clean = tag:gsub("^@", ""):lower()
                if not self.savedVars.raffle then self.savedVars.raffle = {} end
                if not self.savedVars.raffle.allowedOfficers then self.savedVars.raffle.allowedOfficers = { all = {}, post = {}, dealers = {}, caravan = {} } end
                if not self.savedVars.raffle.allowedOfficers[guild] then self.savedVars.raffle.allowedOfficers[guild] = {} end
                self.savedVars.raffle.allowedOfficers[guild][clean] = true
                self._raffleMetricsCache = {}
                PrintChat(string.format("Allowed officer exemption added for |c00FFCC@%s|r in |cFFD700%s|r.", clean, guild))
                PlayFissalSound()
            end
        elseif subCmd == "disallow" then
            local tag = args[3]
            local guild = string.lower(args[4] or "all")
            if not tag or tag == "" then
                PrintChat("Usage: |cFF9900/fissal raffle disallow @handle [guild]|r")
            else
                local clean = tag:gsub("^@", ""):lower()
                if self.savedVars.raffle and self.savedVars.raffle.allowedOfficers and self.savedVars.raffle.allowedOfficers[guild] then
                    self.savedVars.raffle.allowedOfficers[guild][clean] = nil
                end
                self._raffleMetricsCache = {}
                PrintChat(string.format("Officer exemption removed for |c00FFCC@%s|r in |cFFD700%s|r.", clean, guild))
                PlayFissalSound()
            end
        elseif subCmd == "void" then
            local target = args[3]
            if not target or target == "" then
                PrintChat("Usage: |cFF9900/fissal raffle void <@handle|depositId>|r")
            else
                if not self.savedVars.raffle then self.savedVars.raffle = {} end
                if not self.savedVars.raffle.voided then self.savedVars.raffle.voided = { users = {}, entries = {} } end
                if target:sub(1, 1) == "@" or tonumber(target) == nil then
                    local clean = target:gsub("^@", ""):lower()
                    self.savedVars.raffle.voided.users[clean] = true
                    PrintChat(string.format("Voided user |cFF5555@%s|r across raffle ledger.", clean))
                else
                    self.savedVars.raffle.voided.entries[tostring(target)] = true
                    PrintChat(string.format("Voided deposit entry #|cFF5555%s|r across raffle ledger.", target))
                end
                self._raffleMetricsCache = {}
                PlayFissalSound()
            end
        elseif subCmd == "unvoid" then
            local target = args[3]
            if not target or target == "" then
                PrintChat("Usage: |cFF9900/fissal raffle unvoid <@handle|depositId>|r")
            else
                if self.savedVars.raffle and self.savedVars.raffle.voided then
                    local clean = target:gsub("^@", ""):lower()
                    self.savedVars.raffle.voided.users[clean] = nil
                    self.savedVars.raffle.voided.entries[tostring(target)] = nil
                end
                self._raffleMetricsCache = {}
                PrintChat(string.format("Unvoided target |c59E08A%s|r.", target))
                PlayFissalSound()
            end
        elseif subCmd == "status" or subCmd == "list" or subCmd == "overrides" then
            PrintChat("=== Fissal Relay: Active Raffle Overrides ===")
            local aoList = {}
            if FR.OfficialRaffleLedger and FR.OfficialRaffleLedger.allowedOfficers then
                for g, map in pairs(FR.OfficialRaffleLedger.allowedOfficers) do
                    for u in pairs(map) do table.insert(aoList, string.format("@%s (%s - Server)", u, g)) end
                end
            end
            if self.savedVars.raffle and self.savedVars.raffle.allowedOfficers then
                for g, map in pairs(self.savedVars.raffle.allowedOfficers) do
                    for u in pairs(map) do table.insert(aoList, string.format("@%s (%s - Local)", u, g)) end
                end
            end
            if #aoList > 0 then
                PrintChat("Allowed Officers: " .. table.concat(aoList, ", "))
            else
                PrintChat("Allowed Officers: None (all ranks <= 3 excluded).")
            end

            local vList = {}
            if FR.OfficialRaffleLedger and FR.OfficialRaffleLedger.voided then
                if FR.OfficialRaffleLedger.voided.users then
                    for u in pairs(FR.OfficialRaffleLedger.voided.users) do table.insert(vList, "@" .. u) end
                end
                if FR.OfficialRaffleLedger.voided.entries then
                    for e in pairs(FR.OfficialRaffleLedger.voided.entries) do table.insert(vList, "#" .. e) end
                end
            end
            if self.savedVars.raffle and self.savedVars.raffle.voided then
                if self.savedVars.raffle.voided.users then
                    for u in pairs(self.savedVars.raffle.voided.users) do table.insert(vList, "@" .. u .. " (Local)") end
                end
                if self.savedVars.raffle.voided.entries then
                    for e in pairs(self.savedVars.raffle.voided.entries) do table.insert(vList, "#" .. e .. " (Local)") end
                end
            end
            if #vList > 0 then
                PrintChat("Voided Targets: " .. table.concat(vList, ", "))
            else
                PrintChat("Voided Targets: None.")
            end
            PlayFissalSound()
        elseif subCmd == "" or subCmd == "payout" or subCmd == "payouts" or subCmd == "mail" then
            if self.ToggleRaffleMailUI then
                self:ToggleRaffleMailUI(true)
            else
                PrintChat("Raffle Mail Assistant module initializing...")
            end
            PlayFissalSound()
        else
            if self.ToggleConsole then
                self:ToggleConsole(true)
                self:SelectConsoleTab(2)
            elseif self.ToggleRaffleMailUI then
                self:ToggleRaffleMailUI(true)
            end
        end
    elseif cmd == "turbo" or cmd == "pump" then
        PrintChat("Activating Fissal Clockwork Turbo Pumper...")
        self:PumpLibHistoire(true)
    elseif cmd == "sync" then
        PrintChat("Aligning clockwork dials and history pipelines...")
        self:SetupProcessors()
        self:PumpLibHistoire(true)
        local snapped = self:TakeRosterSnapshot()
        local kiosksFound = self:ScanOwnedKiosks()
        if self.PollActiveGuildBids then self:PollActiveGuildBids() end
        local bidCount = NonContiguousCount(self.savedVars.staff and self.savedVars.staff.bids or {})
        local saleCount = self:GetCount("sales")
        PrintChat(string.format("All listeners aligned. %d rosters snapped, %d kiosks, %d bids recorded. %s sales ready for courier dispatch.",
            snapped, kiosksFound, bidCount, ColorText(tostring(saleCount), "00FFCC")))
        if self.UpdateHUD then self:UpdateHUD() end
        PlayFissalSound()
    elseif cmd == "roster" then
        local snapped = self:TakeRosterSnapshot()
        PrintChat(string.format("Roster snapshot captured for %d guild(s)! Saved for courier sync.", snapped))
        if self.UpdateHUD then self:UpdateHUD() end
        PlayFissalSound()
    else
        PrintChat(string.format("Unknown command '%s'. Type /fissal for assistance.", cmd))
    end
end

--[[ =========================================================================
     INITIALIZATION & EVENTS
========================================================================= ]]--

local function OnOpenTradingHouse(eventCode)
    FR._kioskRecordedThisVisit = false
    if FR:RecordKioskObservation() then
        FR._kioskRecordedThisVisit = true
    end
end

local function OnCloseTradingHouse(eventCode)
    FR._kioskRecordedThisVisit = false
    if FR.isBumping then
        FR:CancelBump("Guild Store closed")
    end
    if FR.bumperWindow and not FR.isWaitingForLibHistoireReload then
        FR.bumperWindow:SetHidden(true)
    end
end

local function OnTradingHouseResponse(eventCode, responseType, result)
    if not FR._kioskRecordedThisVisit then
        if FR:RecordKioskObservation() then
            FR._kioskRecordedThisVisit = true
        end
    end
    if responseType == TRADING_HOUSE_RESULT_SEARCH_PENDING and FR.isBumping then
        local isSuccess = (TRADING_HOUSE_RESULT_SUCCESS == nil) or (result == TRADING_HOUSE_RESULT_SUCCESS)
        if isSuccess then
            FR:OnTradingHouseSearchResultsForBump()
        else
            -- Search failed (e.g. rate-limit / cooldown jitter while Alt-Tabbed); retry same page instead of skipping guild!
            FR.bumpPageRetries = (FR.bumpPageRetries or 0) + 1
            local nowMs = GetGameTimeMilliseconds and GetGameTimeMilliseconds() or (GetTimeStamp() * 1000)
            if FR.bumpPageRetries <= 3 then
                local entry = FR.bumpQueue and FR.bumpQueue[FR.currentBumpIndex]
                local gName = entry and entry.name or "Guild"
                local cdMs = GetTradingHouseCooldownRemaining and GetTradingHouseCooldownRemaining() or 0
                if FR.UpdateBumperUI then
                    FR:UpdateBumperUI(string.format("Cooldown retry %s: Page %d (%d/3)...",
                        gName, (FR.bumpCurrentPage or 0) + 1, FR.bumpPageRetries))
                end
                FR.bumpStepState = "waiting_cooldown"
                FR.bumpNextActionMs = nowMs + math.max(cdMs + 800, 2000)
            else
                local entry = FR.bumpQueue and FR.bumpQueue[FR.currentBumpIndex]
                local gName = entry and entry.name or "Guild"
                PrintChat(string.format("✓ %s bumped (%d items).", ColorText(gName, "00FFCC"), FR.bumpItemsScannedInGuild or 0))
                FR.currentBumpIndex = FR.currentBumpIndex + 1
                FR.bumpStepState = "next_guild_delay"
                FR.bumpNextActionMs = nowMs + 1000
            end
        end
    end
end

--[[ =========================================================================
     WAYSHRINE & LOADING-SCREEN MICRO-SYNC (PRIORITY SAVEDVARIABLES FLUSH)
========================================================================= ]]--
-- ESO API 101033+ exposes GetAddOnManager():RequestAddOnSavedVariablesPrioritySave(addOnName).
-- When flagged, ESO writes FissalRelay.lua to SavedVariables/ during wayshrine / zone loading
-- screens (EVENT_PLAYER_DEACTIVATED) or periodic priority-save checkpoints without needing /reloadui,
-- which immediately triggers RedfurSync.exe's FileWatcherService micro-sync in the background.

local PRIORITY_SAVE_DEBOUNCE_MS = 30000
local PRIORITY_SAVE_MIN_INTERVAL_S = 45

function FR:RequestPrioritySave(forceImmediate)
    if not GetAddOnManager then return false end
    local mgr = GetAddOnManager()
    if not mgr or not mgr.RequestAddOnSavedVariablesPrioritySave then return false end

    local now = GetTimeStamp()
    local evName = self.name .. "_DeferredPrioritySave"
    if not forceImmediate and self._lastPrioritySaveTs and (now - self._lastPrioritySaveTs) < PRIORITY_SAVE_MIN_INTERVAL_S then
        if self._svDirty and not self._svDirtyTimerPending then
            local remainingMs = math.max(5000, (PRIORITY_SAVE_MIN_INTERVAL_S - (now - self._lastPrioritySaveTs)) * 1000)
            self._svDirtyTimerPending = true
            EVENT_MANAGER:UnregisterForUpdate(evName)
            EVENT_MANAGER:RegisterForUpdate(evName, remainingMs, function()
                EVENT_MANAGER:UnregisterForUpdate(evName)
                self._svDirtyTimerPending = false
                if self._svDirty then
                    self:RequestPrioritySave(false)
                end
            end)
        end
        return false
    end

    EVENT_MANAGER:UnregisterForUpdate(evName)
    self._svDirtyTimerPending = false
    self._svDirty = false
    self._lastPrioritySaveTs = now
    if self.savedVars then
        self.savedVars.lastPrioritySaveTs = now
    end

    pcall(function()
        mgr:RequestAddOnSavedVariablesPrioritySave(self.name)
    end)
    return true
end

function FR:MarkSavedVarsDirty(reason)
    self._svDirty = true
    self._lastDirtyReason = reason or "update"
    if self._svDirtyTimerPending then
        return
    end
    self._svDirtyTimerPending = true
    local evName = self.name .. "_DeferredPrioritySave"
    EVENT_MANAGER:UnregisterForUpdate(evName)
    EVENT_MANAGER:RegisterForUpdate(evName, PRIORITY_SAVE_DEBOUNCE_MS, function()
        EVENT_MANAGER:UnregisterForUpdate(evName)
        self._svDirtyTimerPending = false
        if self._svDirty then
            self:RequestPrioritySave(false)
        end
    end)
end

local function OnPlayerActivated(eventCode, initial)
    -- Run pruning safely delayed via zo_callLater so login/zoning remains buttery smooth
    zo_callLater(function()
        local function SafeRunPrune()
            if IsUnitInCombat and IsUnitInCombat("player") then
                -- Player is in combat, retry in 10 seconds
                zo_callLater(SafeRunPrune, 10000)
                return
            end
            local now = GetTimeStamp()
            if not FR.lastPruneTime or (now - FR.lastPruneTime) >= 3600 then
                FR.lastPruneTime = now
                FR:PruneExpiredData(false)
            end
        end
        SafeRunPrune()
    end, 15000)

    zo_callLater(function()
        if FR.UpdateCategorySyncTelemetry then FR:UpdateCategorySyncTelemetry() end
    end, 8000)

    -- Wayshrine / Zone load kiosk & micro-sync reconciliation
    zo_callLater(function()
        if FR.ReconcileOfficialStaffConfig then
            FR:ReconcileOfficialStaffConfig()
        end
        if not initial then
            if FR.ScanOwnedKiosks then FR:ScanOwnedKiosks() end
            if FR.SyncFromAwesomeGuildStore then FR:SyncFromAwesomeGuildStore() end
        end
        if FR.consoleWindow and not FR.consoleWindow:IsHidden() and FR.activeConsoleTab == 4 and FR.CollectReconData then
            FR:CollectReconData()
            if FR.bidsSubView == "recon" and FR.RenderBidsRows then
                FR:RenderBidsRows()
            end
        end
        if FR._svDirty and FR.RequestPrioritySave then
            FR:RequestPrioritySave(false)
        end
    end, 2500)
end

local function OnAddOnLoaded(eventCode, addOnName)
    if addOnName ~= FR.name then return end
    EVENT_MANAGER:UnregisterForEvent(FR.name, EVENT_ADD_ON_LOADED)

    -- Initialize SavedVariables
    FR.savedVars = ZO_SavedVars:NewAccountWide(
        "FissalRelay_SavedVariables", 3, nil, DEFAULT_SAVED_VARS
    )
    if not FR.savedVars.lastLinkedEventTs then FR.savedVars.lastLinkedEventTs = {} end
    if not FR.savedVars.kiosks then FR.savedVars.kiosks = {} end
    if not FR.savedVars.knownTradingGuilds then FR.savedVars.knownTradingGuilds = {} end
    if not FR.savedVars.staff then FR.savedVars.staff = {} end
    if not FR.savedVars.staff.bankDeposits then FR.savedVars.staff.bankDeposits = {} end
    if not FR.savedVars.staff.bids then FR.savedVars.staff.bids = {} end
    if not FR.savedVars.staff.bidRefunds then FR.savedVars.staff.bidRefunds = {} end
    if not FR.savedVars.staff.rosterSnapshots then FR.savedVars.staff.rosterSnapshots = {} end
    if not FR.savedVars.staff.inactivityAudits then FR.savedVars.staff.inactivityAudits = {} end
    if not FR.savedVars.staff.categorySync then FR.savedVars.staff.categorySync = {} end
    if not FR.savedVars.nextSeq then FR.savedVars.nextSeq = 0 end
    if not FR.savedVars.raffle then FR.savedVars.raffle = {} end
    if not FR.savedVars.raffle.allowedOfficers then FR.savedVars.raffle.allowedOfficers = { all = {}, post = {}, dealers = {}, caravan = {} } end
    if not FR.savedVars.raffle.allowedOfficers.caravan then FR.savedVars.raffle.allowedOfficers.caravan = {} end
    if not FR.savedVars.raffle.voided then FR.savedVars.raffle.voided = { users = {}, entries = {} } end
    if not FR.savedVars.settings then FR.savedVars.settings = {} end
    if FR.savedVars.settings.bumperAutoReload == nil then FR.savedVars.settings.bumperAutoReload = false end
    if FR.savedVars.settings.bumperWaitForLibHistoire == nil then FR.savedVars.settings.bumperWaitForLibHistoire = true end
    if not FR.savedVars.settings.bumperBorderlessConfigured then
        FR.savedVars.settings.bumperBorderlessMode = true
        FR.savedVars.settings.bumperBorderlessConfigured = true
    end
    if FR.savedVars.settings.autoSweepKiosksOnReset == nil then FR.savedVars.settings.autoSweepKiosksOnReset = true end
    if FR.savedVars.settings.speedrunHideRefuges == nil then FR.savedVars.settings.speedrunHideRefuges = true end
    if not FR.savedVars.settings.speedrunHudPos then FR.savedVars.settings.speedrunHudPos = { x = 0, y = 0 } end
    if not FR.savedVars.auditExclusions then FR.savedVars.auditExclusions = {} end
    if not FR.savedVars.speedrun then FR.savedVars.speedrun = { weekStart = 0, checkedHubs = {} } end
    if not FR.savedVars.autoWelcome then
        FR.savedVars.autoWelcome = {
            welcomed = {},
            pending = {},
            guildSettings = {},
            autoSendWhenMailOpen = false,
            initialized = false,
            mailDelay = 2500,
        }
    end
    if FR.ReconcileOfficialStaffConfig then
        FR:ReconcileOfficialStaffConfig()
    end

    -- Ground Recon Quarantine Purge (Ruling 4.2 & Fable 5.1): Remove Kargiz, Shuzug, and assistant bankers
    if FR.savedVars.kiosks then
        for bName in pairs(FR.TRADER_BLACKLIST) do
            if FR.savedVars.kiosks[bName] then
                FR.savedVars.kiosks[bName] = nil
            end
        end
    end

    -- Initialize 3-Tier Autonomous Kiosk Recon Engine (Guild Finder Sweep + GuildId Prober + Passive Reticle/Chatter)
    if FR.InitializeKioskReconEngine then
        FR:InitializeKioskReconEngine()
    end

    -- Initialize Flip Speedrun Open-Spot Scorer & Fast-Travel Checklist HUD
    if FR.InitializeSpeedrunEngine then
        FR:InitializeSpeedrunEngine()
    end

    -- Wrap InvalidateDepositCache so any deposit cache invalidation also clears _raffleMetricsCache
    local origInvalidateDepositCache = FR.InvalidateDepositCache
    FR.InvalidateDepositCache = function(self, guildId)
        self._raffleMetricsCache = {}
        if origInvalidateDepositCache then
            return origInvalidateDepositCache(self, guildId)
        end
    end

    -- Wrap auto-rank promotion completion hooks to schedule a fresh roster snapshot
    if FR.CleanupAutoRankBatch then
        local origCleanupAutoRankBatch = FR.CleanupAutoRankBatch
        FR.CleanupAutoRankBatch = function(self, ...)
            local res = origCleanupAutoRankBatch(self, ...)
            self:ScheduleRosterSnapshot(1500)
            return res
        end
    end
    if FR.ExecuteAutoRankPromotions then
        local origExecuteAutoRankPromotions = FR.ExecuteAutoRankPromotions
        FR.ExecuteAutoRankPromotions = function(self, ...)
            local res = origExecuteAutoRankPromotions(self, ...)
            self:ScheduleRosterSnapshot(1500)
            return res
        end
    end

    -- Initialize & Validate Monotonic Audit Domains
    if not FR.savedVars.audit then
        FR.savedVars.audit = {
            schemaVersion = 3,
            domains = {
                sales = { counter = 0, watermark = 0, generation = 0, valid = false },
                deposits = { counter = 0, watermark = 0, generation = 0, valid = false },
            },
            fingerprint = nil,
        }
    end

    local guildList = {}
    for i = 1, GetNumGuilds() do table.insert(guildList, tostring(GetGuildId(i))) end
    local currentFingerprint = string.format("3:%s:%s", GetDisplayName() or "player", table.concat(guildList, ","))
    local auditState = FR.savedVars.audit

    if auditState.fingerprint ~= currentFingerprint or auditState.schemaVersion ~= 3 or not auditState.domains.sales.valid or not auditState.domains.deposits.valid then
        auditState.fingerprint = currentFingerprint
        auditState.schemaVersion = 3
        auditState.domains.sales.valid = false
        auditState.domains.deposits.valid = false
        zo_callLater(function()
            if FR.BeginRebuild then
                FR:BeginRebuild("sales")
                FR:BeginRebuild("deposits")
            end
        end, 3000)
    end

    -- Schedule background shadow reconciliation at 60s post-login
    zo_callLater(function()
        if FR.ScheduleShadowReconciliation then
            FR:ScheduleShadowReconciliation()
        end
    end, 60000)

    -- Register automatic pruning on player activation (safe, delayed, combat-guarded)
    EVENT_MANAGER:RegisterForEvent(FR.name .. "_Prune", EVENT_PLAYER_ACTIVATED, OnPlayerActivated)

    -- Flush category sync telemetry and request priority SavedVariables save on wayshrine / zone loading screen / logout
    if EVENT_PLAYER_DEACTIVATED then
        EVENT_MANAGER:RegisterForEvent(FR.name .. "_Deactivate", EVENT_PLAYER_DEACTIVATED, function()
            if FR.UpdateCategorySyncTelemetry then
                FR:UpdateCategorySyncTelemetry()
            end
            if FR.RequestPrioritySave then
                FR:RequestPrioritySave(FR._svDirty == true)
            end
        end)
    end

    -- Register trading house kiosk recon events
    EVENT_MANAGER:RegisterForEvent(FR.name .. "_Kiosk", EVENT_OPEN_TRADING_HOUSE, OnOpenTradingHouse)
    if EVENT_CLOSE_TRADING_HOUSE then
        EVENT_MANAGER:RegisterForEvent(FR.name .. "_KioskClose", EVENT_CLOSE_TRADING_HOUSE, OnCloseTradingHouse)
    end
    EVENT_MANAGER:RegisterForEvent(FR.name .. "_KioskResp", EVENT_TRADING_HOUSE_RESPONSE_RECEIVED, OnTradingHouseResponse)

    -- Register guild rank update events to dynamically re-evaluate bank permissions and refresh roster snapshots
    EVENT_MANAGER:RegisterForEvent(FR.name .. "_RankUpdate", EVENT_GUILD_RANKS_UPDATED, function()
        if FR.isReady then FR:SetupProcessors() end
    end)
    EVENT_MANAGER:RegisterForEvent(FR.name .. "_MemberRank", EVENT_GUILD_MEMBER_RANK_CHANGED, function(_, guildId)
        if FR.autoRankBatchActive or FR.isAuditBatchRunning then return end
        if FR.isReady then FR:SetupProcessors() end
        FR:ScheduleRosterSnapshot(2500, guildId)
    end)

    -- Register slash commands
    SLASH_COMMANDS["/fissal"] = function(arg) FR:HandleSlashCommand(arg) end
    SLASH_COMMANDS["/fissalrelay"] = function(arg) FR:HandleSlashCommand(arg) end
    SLASH_COMMANDS["/fr"] = function(arg) FR:HandleSlashCommand(arg) end
    if not SLASH_COMMANDS["/ar"] then
        SLASH_COMMANDS["/ar"] = function(arg) FR:HandleSlashCommand("ranks " .. (arg or "")) end
    end

    -- Setup LibHistoire integration when ready
    if LibHistoire and LibHistoire.OnReady then
        LibHistoire:OnReady(function()
            FR:SetupProcessors()
            PrintChat("Clockwork courier active. All guild trader lines monitored.")
        end)
    else
        zo_callLater(function()
            if LibHistoire and LibHistoire.IsReady and LibHistoire:IsReady() then
                FR:SetupProcessors()
            end
        end, 5000)
    end

    if EVENT_GUILD_MEMBER_ADDED then
        EVENT_MANAGER:RegisterForEvent(FR.name .. "_MemberAdd", EVENT_GUILD_MEMBER_ADDED, function(_, guildId)
            FR:InvalidateGuildMemberLookup(guildId)
        end)
    end
    if EVENT_GUILD_MEMBER_REMOVED then
        EVENT_MANAGER:RegisterForEvent(FR.name .. "_MemberRem", EVENT_GUILD_MEMBER_REMOVED, function(_, guildId)
            FR:InvalidateGuildMemberLookup(guildId)
        end)
    end

    -- Auto roster snapshot and kiosk scan on login (chunked 1 guild per 50ms to prevent frame hitches)
    if FR.savedVars.settings.autoRosterSnapshotOnLogin then
        zo_callLater(function()
            local onlyRedfur = not FR:IsPlayerRedfurOfficer()
            FR:TakeRosterSnapshotAsync(nil, onlyRedfur)
        end, 10000)
    end
end

EVENT_MANAGER:RegisterForEvent(FR.name, EVENT_ADD_ON_LOADED, OnAddOnLoaded)
