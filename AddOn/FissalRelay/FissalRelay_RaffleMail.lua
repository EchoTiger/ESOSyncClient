--[[
    FissalRelay_RaffleMail.lua
    Raffle Mail Payout Assistant for Fissal's Cogwork Relay
    Crafted by Echo & Fissal for Fissal Relay and the Redfur Guilds.

    Features:
      • Docks alongside ZO_MailSend via ZO_SimpleSceneFragment
      • Dual-Guild selector tabs (Redfur Trading Post & Redfur Dealers)
      • Source Mode Toggle:
          - "Official Ledger" (default): Synchronized with Discord announcements and database
          - "Local Addon Roll": Live inspection of in-game RaffleGold.db SavedVariables
      • One-click auto-fill: sets recipient, subject, authentic ESO color markup body,
        and safely queues attached prize gold (with collision reset and balance check)
      • Subscribes to EVENT_MAIL_SEND_SUCCESS to idempotently record payout in SavedVariables
      • Visual locks ([PAID ✓]) preventing accidental duplicate gold payouts
      • Manual toggle capability and slash commands (/fissal raffle, /fr raffle)
]]--

FissalRelay = FissalRelay or {}
local FR = FissalRelay

local ESO_MAIL_BODY_LIMIT = 700

-- Default verified official data (matching Discord #raffle-announcements & message 908420248607260712)
-- Policy: Only Redfur Trading Post (30/20/10/40) and Redfur Dealers (25/15/10/50) run raffles.
local DEFAULT_RAFFLE_CACHE = {
    post = {
        guildKey = "post",
        guildLabel = "Redfur Trading Post",
        weekLabel = "Sep 20 - Sep 27",
        weekStart = 1789945200,
        pot = 1552000,
        tickets = 1552,
        entrantCount = 44,
        entrants = {},
        prizes = { first = 465600, second = 310400, third = 155200, guild = 620800 },
        winners = {
            { place = 1, name = "@taskibeowolf", ticket = 576, prize = 465600, entries = 1, tickets = 150, gold = 150000 },
            { place = 2, name = "@dragonmorning3228", ticket = 752, prize = 310400, entries = 1, tickets = 90, gold = 90000 },
            { place = 3, name = "@rpjunkie", ticket = 923, prize = 155200, entries = 1, tickets = 50, gold = 50000 },
        }
    },
    dealers = {
        guildKey = "dealers",
        guildLabel = "Redfur Dealers",
        weekLabel = "Sep 20 - Sep 27",
        weekStart = 1789945200,
        pot = 1905000,
        tickets = 1905,
        entrantCount = 34,
        entrants = {},
        prizes = { first = 476250, second = 285750, third = 190500, guild = 952500 },
        winners = {
            { place = 1, name = "@ghrothbot", ticket = 1315, prize = 476250, entries = 1, tickets = 50, gold = 50000 },
            { place = 2, name = "@isthisappropriate", ticket = 397, prize = 285750, entries = 1, tickets = 500, gold = 500000 },
            { place = 3, name = "@mightyjoemoon", ticket = 1518, prize = 190500, entries = 1, tickets = 30, gold = 30000 },
        }
    },
}
FR.DEFAULT_RAFFLE_CACHE = DEFAULT_RAFFLE_CACHE
FR.currentRaffleWeekIdxByGuild = FR.currentRaffleWeekIdxByGuild or {}

local function IsRaffleGuildSafe(guildKeyOrId)
    if FR.IsRaffleGuild then
        return FR:IsRaffleGuild(guildKeyOrId)
    end
    local k = guildKeyOrId
    if type(k) == "number" and FR.GetGuildKey then
        k = FR:GetGuildKey(k)
    end
    return k == "post" or k == "dealers"
end

local function GetRaffleSplitsSafe(guildKeyOrId)
    if FR.GetRaffleSplits then
        return FR:GetRaffleSplits(guildKeyOrId)
    end
    local k = guildKeyOrId
    if type(k) == "number" and FR.GetGuildKey then
        k = FR:GetGuildKey(k)
    end
    if k == "post" then
        return { first = 0.30, second = 0.20, third = 0.10, guild = 0.40 }
    elseif k == "dealers" then
        return { first = 0.25, second = 0.15, third = 0.10, guild = 0.50 }
    end
    return nil
end

local function ResolveGuildLabel(guildKey)
    if guildKey == "post" then return "Redfur Trading Post" end
    if guildKey == "dealers" then return "Redfur Dealers" end
    return "Redfur Trading"
end

--[[ =========================================================================
     DATA PROVIDER & PAYOUT STATE
========================================================================= ]]--

function FR:EnsureRaffleState()
    if not self.savedVars then return end
    if not self.savedVars.rafflePayouts then
        self.savedVars.rafflePayouts = {
            post = {},
            dealers = {},
        }
    end
    if not self.savedVars.rafflePayouts.post then
        self.savedVars.rafflePayouts.post = {}
    end
    if not self.savedVars.rafflePayouts.dealers then
        self.savedVars.rafflePayouts.dealers = {}
    end
    -- Prune legacy cloned OfficialRaffleLedger bloat from SavedVariables (GetRaffleWeeks reads OfficialRaffleLedger directly in-memory)
    local officialStart = (FR.OfficialRaffleLedger and FR.OfficialRaffleLedger.weekStart) or 1789945200
    if self.savedVars.raffleData then
        local svPostStart = self.savedVars.raffleData.post and tonumber(self.savedVars.raffleData.post.weekStart) or 0
        if svPostStart <= officialStart then
            self.savedVars.raffleData = nil
        end
    end
    -- Seed compact multi-week raffleHistory (without bulky entrants maps) from recentDraws
    if FR.OfficialRaffleLedger and type(FR.OfficialRaffleLedger.recentDraws) == "table" then
        self.savedVars.raffleHistory = self.savedVars.raffleHistory or {}
        for _, gKey in ipairs({ "post", "dealers" }) do
            local hist = self.savedVars.raffleHistory[gKey] or {}
            local seenWs = {}
            for _, h in ipairs(hist) do
                if h and h.weekStart then seenWs[tostring(h.weekStart)] = true end
            end
            for _, bundle in ipairs(FR.OfficialRaffleLedger.recentDraws) do
                local gObj = bundle and bundle[gKey]
                if gObj and gObj.winners and #gObj.winners > 0 then
                    local wsKey = tostring(gObj.weekStart or gObj.weekLabel or "")
                    if wsKey ~= "" and not seenWs[wsKey] then
                        table.insert(hist, {
                            guildKey = gKey,
                            guildLabel = gObj.guildLabel or ResolveGuildLabel(gKey),
                            weekLabel = gObj.weekLabel or bundle.weekLabel or "Sealed Draw",
                            weekStart = gObj.weekStart or bundle.weekStart,
                            pot = gObj.pot or 0,
                            tickets = gObj.tickets or 0,
                            entrantCount = tonumber(gObj.entrantCount) or 0,
                            announceMessageId = gObj.announceMessageId,
                            prizes = gObj.prizes or {},
                            winners = gObj.winners or {},
                        })
                        seenWs[wsKey] = true
                    end
                end
            end
            table.sort(hist, function(a, b) return (tonumber(a.weekStart) or 0) > (tonumber(b.weekStart) or 0) end)
            while #hist > 6 do table.remove(hist) end
            self.savedVars.raffleHistory[gKey] = hist
        end
    end
    if not self.savedVars.settings then
        self.savedVars.settings = {}
    end
    if not self.savedVars.settings.raffleMail then
        self.savedVars.settings.raffleMail = {
            autoShowOnMail = true,
            soundEffects = true,
            sourceMode = "official",
            onlyShowIfPending = true,
        }
    end
    if self.savedVars.settings.raffleMail.onlyShowIfPending == nil then
        self.savedVars.settings.raffleMail.onlyShowIfPending = true
    end
    self.raffleSourceMode = self.raffleSourceMode or self.savedVars.settings.raffleMail.sourceMode or "official"
end

-- Query available raffle weeks for navigation (Live, Discord Synced, and Archives)
function FR:GetRaffleWeeks(guildKey)
    if not IsRaffleGuildSafe(guildKey) then
        return {}
    end
    if self._inGetRaffleWeeks then
        return DEFAULT_RAFFLE_CACHE[guildKey] and { DEFAULT_RAFFLE_CACHE[guildKey] } or {}
    end
    self._inGetRaffleWeeks = true

    local ok, weeksOrErr = pcall(function()
        self:EnsureRaffleState()
        local weeks = {}
        local seenKeys = {}
        local splits = GetRaffleSplitsSafe(guildKey) or { first = 0.30, second = 0.20, third = 0.10, guild = 0.40 }

        local function SanitizeFiniteNonNeg(raw, maxVal)
            local n = tonumber(raw)
            if not n or n ~= n or n == math.huge or n == -math.huge or n < 0 then
                return 0
            end
            if maxVal and n > maxVal then
                return maxVal
            end
            return n
        end

        local function ResolveEntrantCount(tbl)
            if not tbl then return 0 end
            if type(tbl.entrantCount) == "number" then return SanitizeFiniteNonNeg(tbl.entrantCount, 1e7) end
            if type(tbl.entrants) == "table" then
                return NonContiguousCount and NonContiguousCount(tbl.entrants) or 0
            end
            return SanitizeFiniteNonNeg(tbl.entrants, 1e7)
        end

        -- 1. Official Sealed Draw Manifest (Authoritative, up to 4 recent sealed weeks synced from Discord bot)
        local function AppendOfficialDraw(off, entrantsFallback)
            if not off or not off.winners or #off.winners == 0 then return end
            local offKey = tostring(off.weekStart or off.weekLabel or "official")
            if seenKeys[offKey] then return end
            local entCnt = ResolveEntrantCount(off)
            local entMap = (type(off.entrants) == "table" and off.entrants) or (type(entrantsFallback) == "table" and entrantsFallback) or nil
            table.insert(weeks, {
                guildKey = guildKey,
                guildLabel = off.guildLabel or ResolveGuildLabel(guildKey),
                weekLabel = off.weekLabel or "Official Draw",
                weekKey = offKey,
                weekStart = off.weekStart,
                isSealedDraw = true,
                isSynced = true,
                syncBadge = "|c59E08A[SYNCED OK]|r",
                syncTooltip = "Sealed and verified with #raffle-announcements on Discord.",
                pot = SanitizeFiniteNonNeg(off.pot, 1e11),
                tickets = SanitizeFiniteNonNeg(off.tickets, 1e9),
                entrants = entCnt,
                entrantCount = entCnt,
                entrantsMap = entMap,
                announceMessageId = off.announceMessageId,
                prizes = off.prizes or {},
                winners = off.winners or {},
            })
            seenKeys[offKey] = true
        end

        if FR.OfficialRaffleLedger then
            local latestTop = FR.OfficialRaffleLedger[guildKey]
            if type(FR.OfficialRaffleLedger.recentDraws) == "table" then
                for _, bundle in ipairs(FR.OfficialRaffleLedger.recentDraws) do
                    local gDraw = bundle and bundle[guildKey]
                    local sameAsTop = latestTop and gDraw and tostring(gDraw.weekStart or "") == tostring(latestTop.weekStart or "")
                    AppendOfficialDraw(gDraw, sameAsTop and latestTop.entrants or nil)
                end
            end
            if latestTop then
                AppendOfficialDraw(latestTop, latestTop.entrants)
            end
        end

        -- 2. Live Active Cycle (from current bank deposits & metrics)
        local guildId = self.ResolveGuildId and self:ResolveGuildId(guildKey)
        local dateInfo = self.GetRaffleDateInfo and self:GetRaffleDateInfo(guildId)
        local splitFirst = SanitizeFiniteNonNeg(splits.first, 1)
        local splitSecond = SanitizeFiniteNonNeg(splits.second, 1)
        local splitThird = SanitizeFiniteNonNeg(splits.third, 1)
        local splitGuild = SanitizeFiniteNonNeg(splits.guild, 1)

        local liveMetrics = (guildId and self.CalculateRaffleMetrics) and self:CalculateRaffleMetrics(guildId, 7, 1000)
        local curLabel = dateInfo and dateInfo.currentRange or "Active Cycle"
        if not seenKeys[curLabel] then
            local livePot = SanitizeFiniteNonNeg(liveMetrics and liveMetrics.totalGold, 1e11)
            local liveTickets = SanitizeFiniteNonNeg(liveMetrics and liveMetrics.totalTickets, 1e9)
            local liveEntrants = SanitizeFiniteNonNeg(liveMetrics and liveMetrics.entrants, 1e7)
            table.insert(weeks, {
                guildKey = guildKey,
                guildLabel = ResolveGuildLabel(guildKey),
                weekLabel = curLabel .. " (Live)",
                weekKey = "live_" .. curLabel,
                weekStart = "live",
                isSynced = false,
                syncBadge = "|cFFD700[LIVE]|r",
                syncTooltip = "Live in-progress raffle cycle. Drawing scheduled for Sunday 7:00 PM ET.",
                pot = livePot,
                tickets = liveTickets,
                entrants = liveEntrants,
                entrantCount = liveEntrants,
                prizes = {
                    first = math.floor(livePot * splitFirst),
                    second = math.floor(livePot * splitSecond),
                    third = math.floor(livePot * splitThird),
                    guild = math.floor(livePot * splitGuild),
                },
                winners = {} -- Active cycle not yet drawn
            })
            seenKeys[curLabel] = true
        end

        -- 3. Live In-Game Addon Roll (available in debug mode or when sourceMode is "local")
        local isDebug = self.savedVars and self.savedVars.settings and self.savedVars.settings.debugMode
        if (isDebug or self.raffleSourceMode == "local") and RaffleGold and RaffleGold.db and RaffleGold.db.prizes then
            local p = RaffleGold.db.prizes
            local rgGuild = string.lower(tostring(RaffleGold.db.guild or ""))
            local isPost = string.find(rgGuild, "post", 1, true) ~= nil
            local isDealers = string.find(rgGuild, "dealer", 1, true) ~= nil
            local targetMatches = (guildKey == "post" and isPost) or (guildKey == "dealers" and isDealers)
            local amtFrt = SanitizeFiniteNonNeg(p.amtFrt, 1e11)
            if targetMatches and amtFrt > 0 and type(p.nameFrt) == "string" and p.nameFrt ~= "" then
                local label = ResolveGuildLabel(guildKey) .. " (Local Roll)"
                local weekLbl = RaffleGold.db.dateStart and string.format("%s - %s", RaffleGold.db.dateStart, RaffleGold.db.dateEnd or "") or "Local Roll"
                local localPot = SanitizeFiniteNonNeg(p.tAmt, 1e11)
                local localTickets = SanitizeFiniteNonNeg(p.eAmt, 1e9)
                local localEntrants = SanitizeFiniteNonNeg(RaffleGold.db.totalEntries, 1e7)
                local amtScd = SanitizeFiniteNonNeg(p.amtScd, 1e11)
                local amtTrd = SanitizeFiniteNonNeg(p.amtTrd, 1e11)
                local localEntry = {
                    guildKey = guildKey,
                    guildLabel = label,
                    weekLabel = weekLbl,
                    weekKey = "local",
                    weekStart = "local",
                    isSynced = false,
                    syncBadge = "|c00FFCC[LOCAL ROLL]|r",
                    syncTooltip = "Live in-game roll read directly from RaffleGold.db SavedVariables.",
                    pot = localPot,
                    tickets = localTickets,
                    entrants = localEntrants,
                    entrantCount = localEntrants,
                    prizes = {
                        first = amtFrt,
                        second = amtScd,
                        third = amtTrd,
                        guild = math.floor(localPot * splitGuild),
                    },
                    winners = {
                        { place = 1, name = p.nameFrt, ticket = SanitizeFiniteNonNeg(p.numFrt, 1e9), prize = amtFrt },
                        { place = 2, name = p.nameScd, ticket = SanitizeFiniteNonNeg(p.numScd, 1e9), prize = amtScd },
                        { place = 3, name = p.nameTrd, ticket = SanitizeFiniteNonNeg(p.numTrd, 1e9), prize = amtTrd },
                    }
                }
                if self.raffleSourceMode == "local" then
                    table.insert(weeks, 1, localEntry)
                else
                    table.insert(weeks, localEntry)
                end
                seenKeys["local"] = true
            end
        end

        -- 4. SavedVariables data
        if self.savedVars and self.savedVars.raffleData and self.savedVars.raffleData[guildKey] then
            local sv = self.savedVars.raffleData[guildKey]
            local svKey = tostring(sv.weekStart or sv.weekLabel or "saved")
            if not seenKeys[svKey] then
                table.insert(weeks, {
                    guildKey = guildKey,
                    guildLabel = sv.guildLabel or ResolveGuildLabel(guildKey),
                    weekLabel = sv.weekLabel or "Saved Draw",
                    weekKey = svKey,
                    weekStart = sv.weekStart,
                    isSynced = true,
                    syncBadge = "|c59E08A[SYNCED OK]|r",
                    syncTooltip = "Sealed draw synced from Discord relay.",
                    pot = SanitizeFiniteNonNeg(sv.pot, 1e11),
                    tickets = SanitizeFiniteNonNeg(sv.tickets, 1e9),
                    entrants = ResolveEntrantCount(sv),
                    entrantCount = ResolveEntrantCount(sv),
                    entrantsMap = type(sv.entrants) == "table" and sv.entrants or nil,
                    announceMessageId = sv.announceMessageId,
                    prizes = sv.prizes or {},
                    winners = sv.winners or {},
                })
                seenKeys[svKey] = true
            end
        end

        -- 5. SavedVariables historical weeks
        if self.savedVars and self.savedVars.raffleHistory and self.savedVars.raffleHistory[guildKey] then
            for _, hist in ipairs(self.savedVars.raffleHistory[guildKey]) do
                local hKey = tostring(hist.weekStart or hist.weekLabel or "")
                if hKey ~= "" and not seenKeys[hKey] then
                    table.insert(weeks, {
                        guildKey = guildKey,
                        guildLabel = hist.guildLabel or ResolveGuildLabel(guildKey),
                        weekLabel = hist.weekLabel or "Archived Draw",
                        weekKey = hKey,
                        weekStart = hist.weekStart,
                        isSynced = true,
                        syncBadge = "|c00CCFF[ARCHIVE]|r",
                        syncTooltip = "Historical archive stored in SavedVariables.",
                        pot = SanitizeFiniteNonNeg(hist.pot, 1e11),
                        tickets = SanitizeFiniteNonNeg(hist.tickets, 1e9),
                        entrants = ResolveEntrantCount(hist),
                        entrantCount = ResolveEntrantCount(hist),
                        entrantsMap = type(hist.entrants) == "table" and hist.entrants or nil,
                        prizes = hist.prizes or {},
                        winners = hist.winners or {},
                    })
                    seenKeys[hKey] = true
                end
            end
        end

        -- 6. Default Verified Cache (Archive)
        if DEFAULT_RAFFLE_CACHE and DEFAULT_RAFFLE_CACHE[guildKey] then
            local def = DEFAULT_RAFFLE_CACHE[guildKey]
            local defKey = tostring(def.weekStart or def.weekLabel or "default")
            if not seenKeys[defKey] then
                table.insert(weeks, {
                    guildKey = guildKey,
                    guildLabel = def.guildLabel or ResolveGuildLabel(guildKey),
                    weekLabel = def.weekLabel or "Archive Draw",
                    weekKey = defKey,
                    weekStart = def.weekStart,
                    isSynced = true,
                    syncBadge = "|c00CCFF[ARCHIVE]|r",
                    syncTooltip = "Archived draw preserved in Fissal Relay ledger.",
                    pot = SanitizeFiniteNonNeg(def.pot, 1e11),
                    tickets = SanitizeFiniteNonNeg(def.tickets, 1e9),
                    entrants = ResolveEntrantCount(def),
                    entrantCount = ResolveEntrantCount(def),
                    entrantsMap = type(def.entrants) == "table" and def.entrants or nil,
                    prizes = def.prizes or {},
                    winners = def.winners or {},
                })
                seenKeys[defKey] = true
            end
        end

        return weeks
    end)

    self._inGetRaffleWeeks = false
    if not ok then
        return DEFAULT_RAFFLE_CACHE[guildKey] and { DEFAULT_RAFFLE_CACHE[guildKey] } or {}
    end
    return weeksOrErr
end

-- Query active raffle data for a guild (defaults to weekIdx = 1 so UI browsing never leaks into MotD / pending checks)
function FR:GetRaffleData(guildKey, weekIdx)
    if not IsRaffleGuildSafe(guildKey) then
        return nil
    end
    local weeks = self:GetRaffleWeeks(guildKey)
    if #weeks == 0 then
        return DEFAULT_RAFFLE_CACHE[guildKey]
    end

    local idx = tonumber(weekIdx) or 1
    if idx > #weeks then idx = #weeks end
    if idx < 1 then idx = 1 end
    return weeks[idx] or DEFAULT_RAFFLE_CACHE[guildKey]
end

local function RegisterMotDConfirmDialog()
    if ESO_Dialogs and not ESO_Dialogs["FISSAL_CONFIRM_UPDATE_MOTD"] then
        ESO_Dialogs["FISSAL_CONFIRM_UPDATE_MOTD"] = {
            title = { text = "Confirm MotD Update" },
            mainText = { text = "Update Message of the Day for |c00FFCC<<1>>|r with active raffle data (pot, tickets, dates)?\n\n|c888888Existing text and links are preserved.|r\n\n|cCCCCCCPreview:|r\n|cFFFFFF<<2>>|r" },
            buttons = {
                {
                    text = SI_DIALOG_CONFIRM,
                    callback = function(dialog)
                        if dialog.data and dialog.data.onConfirm then
                            dialog.data.onConfirm()
                        end
                    end,
                },
                {
                    text = SI_DIALOG_CANCEL,
                },
            },
        }
    end
end

-- Non-Destructive Update MotD with Active Raffle Data & Confirmation Alert
function FR:PushRaffleToMotD(guildKey, skipConfirm, verifiedResolved)
    if not IsRaffleGuildSafe(guildKey) then
        self.PrintChat("|cFF5555Error:|r Raffle MotD updates are only supported for Redfur Trading Post and Redfur Dealers.")
        return false
    end

    local guildId = self:ResolveGuildId(guildKey)
    if not guildId or guildId == 0 then
        self.PrintChat("|cFF5555Error:|r Could not resolve guild ID for " .. tostring(guildKey))
        return false
    end

    local guildName = GetGuildName(guildId)
    local hasPermission = DoesPlayerHaveGuildPermission and DoesPlayerHaveGuildPermission(guildId, GUILD_PERMISSION_SET_MOTD)
    local isGM = IsPlayerGuildMaster and IsPlayerGuildMaster(guildId)

    if not (isGM or hasPermission) then
        self.PrintChat(string.format("|cFF5555Permission Denied:|r You do not have permission to edit the MotD for %s.", guildName))
        if self.raffleMailStatusLabel then
            self.raffleMailStatusLabel:SetText(string.format("|cFF5555Permission Denied for %s|r", guildName))
        end
        return false
    end

    local currentMotD = GetGuildMotD(guildId) or ""
    local MAX_CHARS = (type(MAX_GUILD_MOTD_LENGTH) == "number" and MAX_GUILD_MOTD_LENGTH > 0 and MAX_GUILD_MOTD_LENGTH < math.huge)
        and math.floor(MAX_GUILD_MOTD_LENGTH) or 2048
    local resolved = verifiedResolved

    if not (skipConfirm and type(resolved) == "string" and resolved ~= "") then
        -- Surgical Non-Destructive Base:
        -- Prefer the live currentMotD directly so existing text, rules, and links are preserved!
        local baseText = currentMotD
        if not baseText or baseText == "" then
            baseText = self.GetGuildMotDTemplate and self:GetGuildMotDTemplate(guildId)
        end
        if not baseText or baseText == "" then
            self.PrintChat(string.format("|cFF5555Error:|r No MotD found for %s! Please draft one in MotD Studio (/fr motd).", guildName))
            if self.raffleMailStatusLabel then
                self.raffleMailStatusLabel:SetText("|cFF5555Empty MotD - Open /fr motd|r")
            end
            return false
        end

        -- Force "live" cycle while resolving raffle MotD tokens so archived browsing never leaks into live MotD
        local prevCycle = self.selectedMotDWeekCycle
        self.selectedMotDWeekCycle = "live"
        local okRes, resVal = pcall(function()
            return self:ResolveMotDTokens(baseText, guildId)
        end)
        self.selectedMotDWeekCycle = prevCycle
        if not okRes or not resVal then
            self.PrintChat(string.format("|cFF5555Error:|r Failed to resolve MotD tokens for %s.", guildName))
            return false
        end
        resolved = resVal

        -- Auto-balance non-nested ESO color tags (at most 1 trailing |r)
        if self.BalanceEsoColorTags then
            resolved = self.BalanceEsoColorTags(resolved)
        else
            local inColor = false
            local i, len = 1, #resolved
            while i <= len do
                if string.sub(resolved, i, i) == "|" then
                    local nxt = string.sub(resolved, i + 1, i + 1)
                    if nxt == "|" then
                        i = i + 2
                    elseif (nxt == "c" or nxt == "C") and string.match(string.sub(resolved, i + 2, i + 7), "^%x%x%x%x%x%x$") then
                        inColor = true
                        i = i + 8
                    elseif nxt == "r" or nxt == "R" then
                        inColor = false
                        i = i + 2
                    else
                        i = i + 1
                    end
                else
                    i = i + 1
                end
            end
            local trailing = #(string.match(resolved, "|*$") or "")
            if trailing % 2 == 1 then
                resolved = string.sub(resolved, 1, -2)
            end
            if inColor then
                resolved = resolved .. "|r"
            end
        end
    end

    local charCount = (zo_strlen and zo_strlen(resolved))
        or (self.CountUtf8Chars and self:CountUtf8Chars(resolved))
        or #resolved
    local byteCount = #resolved

    if charCount > MAX_CHARS then
        local overBy = charCount - MAX_CHARS
        self.PrintChat(string.format(
            "|cFF5555Error:|r Resulting MotD for %s exceeds ESO limit (%d / %d chars, +%d over, %d bytes). Push aborted to avoid truncating your live MotD - trim in /fr motd first.",
            tostring(guildName or "Guild"), charCount, MAX_CHARS, overBy, byteCount
        ))
        if self.raffleMailStatusLabel then
            self.raffleMailStatusLabel:SetText(string.format(
                "|cFF5555MotD too long (%d / %d chars) - trim in /fr motd|r",
                charCount, MAX_CHARS
            ))
        end
        if self.PlayFissalSound then
            self:PlayFissalSound(SOUNDS and SOUNDS.GENERAL_ALERT_ERROR)
        end
        return false
    end

    -- Idempotency Guard: Compare against live MotD to prevent unneeded writes
    if resolved == currentMotD then
        self.PrintChat(string.format("|c59E08A[MotD]|r %s Message of the Day is already up to date with active raffle data.", guildName))
        if self.raffleMailStatusLabel then
            self.raffleMailStatusLabel:SetText(string.format("|c59E08AMotD already up to date for %s!|r", guildName))
        end
        return true
    end

    -- Confirmation Guard: Prompt user with preview before applying live change
    if not skipConfirm then
        local previewSnippet = resolved
        if #previewSnippet > 220 then
            previewSnippet = (self.TruncateUtf8 and self:TruncateUtf8(previewSnippet, 220) or string.sub(previewSnippet, 1, 220)) .. "..."
        end
        if self.ShowConfirmModal then
            self:ShowConfirmModal({
                title = "CONFIRM MOTD RAFFLE UPDATE",
                subtitle = string.format("Update Message of the Day for |c00FFCC%s|r with active raffle data?", guildName),
                body = string.format("|c888888Existing text and links are preserved.|r\n\n|cE6C387Preview:|r\n|cFFFFFF%s|r", previewSnippet),
                warning = "Updates live Guild Message of the Day immediately.",
                confirmText = "Update MotD",
                cancelText = "Cancel",
                onConfirm = function()
                    FR:PushRaffleToMotD(guildKey, true, resolved)
                end,
            })
        else
            RegisterMotDConfirmDialog()
            ZO_Dialogs_ShowDialog("FISSAL_CONFIRM_UPDATE_MOTD", {
                onConfirm = function()
                    FR:PushRaffleToMotD(guildKey, true, resolved)
                end,
            }, {
                mainTextParams = { guildName, previewSnippet }
            })
        end
        return true
    end

    SetGuildMotD(guildId, resolved)
    if self.PlayFissalSound then
        self:PlayFissalSound(SOUNDS and (SOUNDS.GUILD_ROSTER_ADDED or SOUNDS.NOTE_SAVED))
    end
    self.PrintChat(string.format("[OK] |c59E08AMotD updated for %s!|r (%d chars, %d bytes)", guildName, charCount, byteCount))
    if self.raffleMailStatusLabel then
        self.raffleMailStatusLabel:SetText(string.format("|c59E08AMotD updated for %s!|r", guildName))
    end
    return true
end

-- Check if a specific winner payout has already been sent
function FR:IsPayoutSent(guildKey, weekKey, place)
    self:EnsureRaffleState()
    local payouts = self.savedVars.rafflePayouts
    if not payouts or not payouts[guildKey] then return false end

    local gPayouts = payouts[guildKey]
    local wKey = tostring(weekKey or "latest")
    if gPayouts[wKey] and gPayouts[wKey][place] and gPayouts[wKey][place].sent then
        return true, gPayouts[wKey][place]
    end
    return false, nil
end

-- Compute whether ESO's in-RAM OfficialRaffleLedger is behind the latest concluded Sunday 7 PM ET draw
function FR:GetExpectedLatestConcludedRaffleWeekStart()
    local nowTs = GetTimeStamp and GetTimeStamp() or 0
    if nowTs <= 0 then return 0, 0, "" end
    local curCycleStart = self.GetCurrentRaffleWeekStart and self:GetCurrentRaffleWeekStart(nowTs)
        or (1789945200 + math.floor((nowTs - 1789945200) / 604800) * 604800)
    -- Give Discord 15 min after Sunday 7:00 PM ET to complete the draw before flagging missing
    if (nowTs - curCycleStart) < 900 then
        return 0, 0, ""
    end
    local expectedConcludedStart = self.GetCurrentRaffleWeekStart and self:GetCurrentRaffleWeekStart(curCycleStart - 3600) or (curCycleStart - 604800)

    local latestLoaded = 0
    if FR.OfficialRaffleLedger then
        local topWs = tonumber(FR.OfficialRaffleLedger.weekStart) or 0
        if topWs > latestLoaded then latestLoaded = topWs end
        if type(FR.OfficialRaffleLedger.recentDraws) == "table" then
            for _, bundle in ipairs(FR.OfficialRaffleLedger.recentDraws) do
                local bWs = tonumber(bundle and bundle.weekStart) or 0
                if bWs > latestLoaded then latestLoaded = bWs end
            end
        end
    end

    if latestLoaded <= 0 or expectedConcludedStart <= (latestLoaded + 3600) then
        return expectedConcludedStart, 0, ""
    end

    local missingCount = math.max(1, math.floor((expectedConcludedStart - latestLoaded) / 604800 + 0.5))
    local expectedLabel = ""
    if os and os.date then
        local offA = (self.IsUsEasternDstAtAfternoonUtc and self:IsUsEasternDstAtAfternoonUtc(expectedConcludedStart)) and 14400 or 18000
        local offB = (self.IsUsEasternDstAtAfternoonUtc and self:IsUsEasternDstAtAfternoonUtc(curCycleStart)) and 14400 or 18000
        local ok1, s1 = pcall(os.date, "!%b %d", expectedConcludedStart - offA)
        local ok2, s2 = pcall(os.date, "!%b %d", curCycleStart - offB)
        if ok1 and ok2 and s1 and s2 then
            expectedLabel = string.format("%s - %s", s1, s2)
        end
    end
    return expectedConcludedStart, missingCount, expectedLabel
end

-- Scan ALL sealed weeks (not just index 1!) for unpaid winners and check if RAM manifest is stale
function FR:GetPendingRaffleBacklog()
    self:EnsureRaffleState()
    local _, missingDraws, missingLabel = self:GetExpectedLatestConcludedRaffleWeekStart()
    local backlog = {
        totalUnpaidWinners = 0,
        totalUnpaidWeeks = 0,
        missingDraws = missingDraws,
        missingLabel = missingLabel,
        byGuild = {
            post = { unpaidWeeks = 0, unpaidWinners = 0, oldestUnpaidWeekIdx = nil },
            dealers = { unpaidWeeks = 0, unpaidWinners = 0, oldestUnpaidWeekIdx = nil },
        },
    }

    for _, gKey in ipairs({ "post", "dealers" }) do
        if IsRaffleGuildSafe(gKey) then
            local weeks = self:GetRaffleWeeks(gKey)
            local gStats = backlog.byGuild[gKey]
            local maxPaidWs = 0
            local gPayouts = self.savedVars and self.savedVars.rafflePayouts and self.savedVars.rafflePayouts[gKey]
            if type(gPayouts) == "table" then
                for wKey, entries in pairs(gPayouts) do
                    local wsNum = tonumber(wKey)
                    if wsNum and wsNum > maxPaidWs and type(entries) == "table" then
                        for _, p in pairs(entries) do
                            if type(p) == "table" and p.sent == true then
                                maxPaidWs = wsNum
                                break
                            end
                        end
                    end
                end
            end
            local newestSealedWs = 0
            for _, w in ipairs(weeks) do
                if w and w.isSealedDraw and w.winners and #w.winners > 0 then
                    local wWs = tonumber(w.weekStart) or 0
                    if wWs > newestSealedWs then
                        newestSealedWs = wWs
                    end
                end
            end
            for idx, w in ipairs(weeks) do
                if w and w.isSealedDraw and w.winners and #w.winners > 0 then
                    local wWs = tonumber(w.weekStart) or 0
                    local inBacklogScope = (maxPaidWs > 0 and (wWs == 0 or wWs >= maxPaidWs))
                        or (maxPaidWs == 0 and (wWs == 0 or wWs >= newestSealedWs))
                    if inBacklogScope then
                        local weekKey = w.weekStart or w.weekLabel or "latest"
                        local weekUnpaid = 0
                        for placeIdx = 1, #w.winners do
                            local isPaid = self:IsPayoutSent(gKey, weekKey, placeIdx)
                            if not isPaid then
                                weekUnpaid = weekUnpaid + 1
                            end
                        end
                        if weekUnpaid > 0 then
                            gStats.unpaidWeeks = gStats.unpaidWeeks + 1
                            gStats.unpaidWinners = gStats.unpaidWinners + weekUnpaid
                            -- weeks[] is newest-first, so the highest matching index is the oldest unpaid draw
                            gStats.oldestUnpaidWeekIdx = idx
                            backlog.totalUnpaidWeeks = backlog.totalUnpaidWeeks + 1
                            backlog.totalUnpaidWinners = backlog.totalUnpaidWinners + weekUnpaid
                        end
                    end
                end
            end
        end
    end

    return backlog
end

-- Check if there are any unpaid sealed winners across ALL weeks or a newly concluded draw awaiting /reloadui
function FR:HasPendingRafflePayouts()
    local backlog = self:GetPendingRaffleBacklog()
    return (backlog.totalUnpaidWinners > 0) or (backlog.missingDraws > 0)
end

-- Mark a winner as paid or unpaid
function FR:SetPayoutSent(guildKey, weekKey, place, sent, metadata)
    self:EnsureRaffleState()
    local payouts = self.savedVars.rafflePayouts
    if not payouts[guildKey] then payouts[guildKey] = {} end

    local wKey = tostring(weekKey or "latest")
    if not payouts[guildKey][wKey] then payouts[guildKey][wKey] = {} end

    if sent then
        payouts[guildKey][wKey][place] = {
            sent = true,
            sentAt = GetTimeStamp(),
            recipient = metadata and metadata.recipient or "",
            amount = metadata and metadata.amount or 0,
            ticket = metadata and metadata.ticket or 0,
        }
    else
        payouts[guildKey][wKey][place] = nil
    end

    if self.RefreshRaffleMailUI then
        self:RefreshRaffleMailUI()
    end

    -- When marking a payout PAID finishes the current week, guide staff to the next unpaid sealed week (or /reloadui)
    if sent and self.GetPendingRaffleBacklog then
        local backlog = self:GetPendingRaffleBacklog()
        local gStats = backlog.byGuild and backlog.byGuild[guildKey]
        if gStats and gStats.unpaidWeeks > 0 and gStats.oldestUnpaidWeekIdx then
            local curIdx = self.currentRaffleWeekIdxByGuild and self.currentRaffleWeekIdxByGuild[guildKey] or 1
            if curIdx ~= gStats.oldestUnpaidWeekIdx then
                self.currentRaffleWeekIdxByGuild[guildKey] = gStats.oldestUnpaidWeekIdx
                self.PrintChat(string.format("|c00FFCC[Raffle Backlog]|r Week complete for %s - switched to next unpaid draw (%d unpaid week(s) left).",
                    ResolveGuildLabel(guildKey), gStats.unpaidWeeks))
                if self.RefreshRaffleMailUI then
                    self:RefreshRaffleMailUI()
                end
            end
        elseif backlog.missingDraws > 0 then
            self.PrintChat(string.format("|cFFD700[New Draw Ready]|r Behind by %d draw(s)%s - click |c00FFCC[Reload UI]|r or type /reloadui to load the latest Discord draw!",
                backlog.missingDraws, (backlog.missingLabel ~= "" and (" (e.g. " .. backlog.missingLabel .. ")") or "")))
        end
    end
end

--[[ =========================================================================
     ESO MAIL FORMATTING
========================================================================= ]]--

local PLACE_NAMES = { "First", "Second", "Third" }

function FR:BuildMailSubject(guildLabel)
    local cleanLabel = string.gsub(guildLabel, "%s*%(Local Roll%)", "")
    return string.format("%s - Raffle Winner!", cleanLabel)
end

function FR:BuildMailBody(winner, guildLabel, placeIndex)
    local cleanLabel = string.gsub(guildLabel, "%s*%(Local Roll%)", "")
    local placeStr = PLACE_NAMES[placeIndex] or "Winning"
    local prizeStr = ZO_CommaDelimitNumber(winner.prize or 0)
    local ticketStr = winner.ticket and tostring(winner.ticket) or "--"
    local depStr = winner.gold and string.format("%sg", ZO_CommaDelimitNumber(winner.gold)) or ""
    local entriesStr = winner.entries and tostring(winner.entries) or "1"
    local tixStr = winner.tickets and tostring(winner.tickets) or ""

    local depLine = ""
    if winner.gold then
        depLine = string.format("\n|cB7C1C9Dep:|r |cFF7A2E%s|r  |cB7C1C9Ent:|r |c58E08A%s|r  |cB7C1C9Tix:|r |c58E08A%s|r", depStr, entriesStr, tixStr)
    end

    local body = string.format(
        "|t22:22:/esoui/art/currency/currency_eventticket.dds|t |cF2F6F8Weekly Raffle Winner|r\n" ..
        "|cB7C1C9%s|r\n\n" ..
        "|t22:22:/esoui/art/currency/currency_gold.dds|t |cF2F6F8Winner & Payout|r\n" ..
        "|cB7C1C9Fissal gives a pleased chirr, %s - your ticket landed |cFF7A2E%s|r.|r\n" ..
        "|cB7C1C9Prize:|r |cFF7A2E%sg|r  |cB7C1C9Ticket:|r |c58E08A#%s|r%s\n\n" ..
        "|cB7C1C9Fissal says: the ledger smiled on you this week.|r\n" ..
        "|cB7C1C9Results:|r https://redfur.ech-o.net\n\n" ..
        "|cFF521FRedfur|r |cB7C1C9and Fissal applaud your luck.|r",
        cleanLabel,
        winner.name,
        placeStr,
        prizeStr,
        ticketStr,
        depLine
    )

    if #body > ESO_MAIL_BODY_LIMIT then
        body = self.TruncateUtf8 and self:TruncateUtf8(body, ESO_MAIL_BODY_LIMIT) or string.sub(body, 1, ESO_MAIL_BODY_LIMIT)
    end
    return body
end

--[[ =========================================================================
     SHARED MAIL COMPOSE RESET & AUTO-FILL EXECUTION
========================================================================= ]]--

function FR:ResetMailComposeForm()
    if ClearQueuedMail then
        pcall(ClearQueuedMail)
    end
    if QueueMoneyAttachment then
        pcall(QueueMoneyAttachment, 0)
    end
    if QueueCOD then
        pcall(QueueCOD, 0)
    end
    if MAIL_SEND then
        if MAIL_SEND.SetMoneyAttachmentMode then
            pcall(function() MAIL_SEND:SetMoneyAttachmentMode() end)
        end
        if MAIL_SEND.ClearFields then
            pcall(function() MAIL_SEND:ClearFields() end)
        end
    end
    if ZO_MailSendToField and ZO_MailSendToField.SetText then
        ZO_MailSendToField:SetText("")
    end
    if ZO_MailSendSubjectField and ZO_MailSendSubjectField.SetText then
        ZO_MailSendSubjectField:SetText("")
    end
    if ZO_MailSendBodyField and ZO_MailSendBodyField.SetText then
        ZO_MailSendBodyField:SetText("")
    end
    self.stagedRaffleWinner = nil
    self._lastOutgoingMailTo = nil
    self._lastQueuedMailGold = 0
    self._lastQueuedMailCOD = 0
end

function FR:AutoFillRaffleMail(guildKey, winner, weekData, _retryCount)
    if not winner or not winner.name or not winner.prize then return end
    if not IsRaffleGuildSafe(guildKey) then
        self.PrintChat("|cFF5555[Error]|r Raffle payouts are only enabled for Redfur Trading Post and Redfur Dealers.")
        return
    end
    if IsInGamepadPreferredMode and IsInGamepadPreferredMode() then
        self.PrintChat("|cFFCC00[Mail Notice]|r Switch out of Gamepad UI mode before auto-filling raffle payouts.")
        return
    end

    -- Verify ESO's native mailSend scene is open BEFORE clearing or queuing gold attachments
    if SCENE_MANAGER and not SCENE_MANAGER:IsShowing("mailSend") then
        local retries = tonumber(_retryCount) or 0
        if retries < 1 then
            SCENE_MANAGER:Show("mailSend")
            zo_callLater(function()
                self:AutoFillRaffleMail(guildKey, winner, weekData, retries + 1)
            end, 180)
            return
        else
            self.PrintChat("|cFF5555[Blocked]|r Mail Send window could not be opened - open ESO Mail first before staging prize gold.")
            if self.raffleMailStatusLabel then
                self.raffleMailStatusLabel:SetText("|cFF5555Blocked:|r Open ESO Mail Send tab first")
            end
            if self.PlayFissalSound then self:PlayFissalSound(SOUNDS and SOUNDS.GENERAL_ALERT_ERROR) end
            return
        end
    end

    local rawPrize = tonumber(winner.prize)
    if not rawPrize or rawPrize ~= rawPrize or rawPrize == math.huge or rawPrize == -math.huge or rawPrize > 1e11 then
        self.PrintChat("|cFF5555[Error]|r Invalid raffle prize amount (must be a finite positive gold value). Aborting auto-fill.")
        if self.PlayFissalSound then self:PlayFissalSound(SOUNDS and SOUNDS.GENERAL_ALERT_ERROR) end
        return
    end
    local prize = math.floor(rawPrize)
    if prize <= 0 then
        self.PrintChat("|cFF5555[Error]|r Invalid raffle prize amount (must be > 0g). Aborting auto-fill.")
        if self.PlayFissalSound then self:PlayFissalSound(SOUNDS and SOUNDS.GENERAL_ALERT_ERROR) end
        return
    end

    local browseIdx = self.currentRaffleWeekIdxByGuild and self.currentRaffleWeekIdxByGuild[guildKey] or 1
    local gData = weekData or self:GetRaffleData(guildKey, browseIdx)
    if not gData then return end
    local guildLabel = gData.guildLabel or ResolveGuildLabel(guildKey)
    local weekKey = gData.weekStart or gData.weekLabel or "latest"

    -- 1. Collision guard: ALWAYS clear existing items, gold, COD, mode, and text fields first
    self:ResetMailComposeForm()

    -- 2. Pre-attach carried gold + base postage check (hard abort if insufficient!)
    local carriedGold = (GetCarriedCurrencyAmount and GetCarriedCurrencyAmount(CURT_MONEY)) or 0
    local minPostage = (GetQueuedMailPostage and GetQueuedMailPostage()) or 10
    if minPostage < 10 then minPostage = 10 end
    if carriedGold < (prize + minPostage) then
        self.PrintChat(string.format(
            "|cFF5555[Blocked]|r Insufficient carried gold (%sg) for prize (%sg) + postage (%sg)! Withdraw gold from bank first.",
            ZO_CommaDelimitNumber(carriedGold),
            ZO_CommaDelimitNumber(prize),
            ZO_CommaDelimitNumber(minPostage)
        ))
        if self.raffleMailStatusLabel then
            self.raffleMailStatusLabel:SetText(string.format(
                "|cFF5555Blocked:|r Need %sg + postage (carrying %sg)",
                ZO_CommaDelimitNumber(prize), ZO_CommaDelimitNumber(carriedGold)
            ))
        end
        if self.PlayFissalSound then self:PlayFissalSound(SOUNDS and SOUNDS.GENERAL_ALERT_ERROR) end
        return
    end

    -- 3. Populate Native Mail Fields
    local subject = self:BuildMailSubject(guildLabel)
    local body = self:BuildMailBody(winner, guildLabel, winner.place)
    if self.TruncateUtf8 then
        subject = self:TruncateUtf8(subject, 50)
        body = self:TruncateUtf8(body, ESO_MAIL_BODY_LIMIT)
    end

    if ZO_MailSendToField then
        ZO_MailSendToField:SetText(winner.name)
    end

    if ZO_MailSendSubjectField then
        ZO_MailSendSubjectField:SetText(subject)
    end

    if ZO_MailSendBodyField then
        ZO_MailSendBodyField:SetText(body)
    end

    -- 4. Attach Prize Gold
    -- Ensure currency box edit session is terminated so focus/blue-border is cleared
    if ZO_MailSendSendCurrency and ZO_MailSendSendCurrency.OnEndInput then
        pcall(function() ZO_MailSendSendCurrency:OnEndInput() end)
    end

    local attachedViaMailSend = false
    if MAIL_SEND then
        if MAIL_SEND.SetMoneyAttachmentMode then
            pcall(function() MAIL_SEND:SetMoneyAttachmentMode() end)
        end
        if MAIL_SEND.AttachMoney then
            attachedViaMailSend = pcall(function() MAIL_SEND:AttachMoney(0, prize) end)
        end
    end

    if not attachedViaMailSend and QueueMoneyAttachment then
        QueueMoneyAttachment(prize)
    end

    -- 5. Post-attach verification: verify true C++ engine gold attachment, zero COD, and full postage coverage
    local actualAttached = (GetQueuedMoneyAttachment and GetQueuedMoneyAttachment()) or 0
    local actualCOD = (GetQueuedCOD and GetQueuedCOD()) or 0
    local actualPostage = (GetQueuedMailPostage and GetQueuedMailPostage()) or minPostage
    if actualAttached ~= prize or actualCOD ~= 0 or carriedGold < (prize + actualPostage) then
        self:ResetMailComposeForm()
        if carriedGold < (prize + actualPostage) then
            self.PrintChat(string.format(
                "|cFF5555[Blocked]|r Carried gold (%sg) does not cover prize (%sg) + exact postage (%sg)! Mail cleared.",
                ZO_CommaDelimitNumber(carriedGold),
                ZO_CommaDelimitNumber(prize),
                ZO_CommaDelimitNumber(actualPostage)
            ))
        else
            self.PrintChat(string.format(
                "|cFF5555[Blocked]|r Mail gold verification failed (attached=%sg, expected=%sg, COD=%sg). Mail cleared for safety.",
                ZO_CommaDelimitNumber(actualAttached),
                ZO_CommaDelimitNumber(prize),
                ZO_CommaDelimitNumber(actualCOD)
            ))
        end
        if self.raffleMailStatusLabel then
            self.raffleMailStatusLabel:SetText("|cFF5555Gold verification failed - mail cleared!|r")
        end
        if self.PlayFissalSound then self:PlayFissalSound(SOUNDS and SOUNDS.GENERAL_ALERT_ERROR) end
        return
    end

    if ZO_MailSendBodyField then
        ZO_MailSendBodyField:TakeFocus()
    end

    -- 6. Set in-flight staging anchor for EVENT_MAIL_SEND_SUCCESS
    -- (True outgoing recipient, gold, and COD are always snapshotted right at SendMail via ZO_PreHook)
    self._lastOutgoingMailTo = winner.name
    self.stagedRaffleWinner = {
        guild = guildKey,
        week = weekKey,
        place = winner.place,
        name = winner.name,
        prize = prize,
        ticket = winner.ticket,
        stagedAt = GetTimeStamp(),
    }

    if self.raffleMailStatusLabel then
        self.raffleMailStatusLabel:SetText(string.format(
            "|c00FFCCStaged:|r |cFFFFFF%s|r (%s) | |cFF9900%sg|r",
            winner.name, PLACE_NAMES[winner.place] or "Winner", ZO_CommaDelimitNumber(prize)
        ))
    end

    if self.savedVars and self.savedVars.settings and self.savedVars.settings.raffleMail and self.savedVars.settings.raffleMail.soundEffects then
        if self.PlayFissalSound then self:PlayFissalSound(SOUNDS and SOUNDS.LOCKPICKING_UNLOCKED) end
    end

    self.PrintChat(string.format(
        "Auto-filled mail for %s |c00FFCC%s|r (%sg). Ready to review and send!",
        PLACE_NAMES[winner.place] or "Winner", winner.name, ZO_CommaDelimitNumber(prize)
    ))
end

--[[ =========================================================================
     EVENT HANDLERS: SEND SUCCESS & FAILURE
========================================================================= ]]--

local function NormalizeMailRecipient(name)
    if not name or name == "" then return "" end
    local s = string.gsub(tostring(name), "^%s+", "")
    s = string.gsub(s, "%s+$", "")
    return string.gsub(string.lower(s), "^@", "")
end

local function EnsureMailSendHooks()
    if FR._mailSendHooksInstalled then return end
    if ZO_PreHook then
        ZO_PreHook("SendMail", function(to, subject, body)
            FR._lastOutgoingMailTo = to
            FR._lastOutgoingMailSubject = subject
            FR._lastQueuedMailGold = (GetQueuedMoneyAttachment and GetQueuedMoneyAttachment()) or 0
            FR._lastQueuedMailCOD = (GetQueuedCOD and GetQueuedCOD()) or 0
        end)
        FR._mailSendHooksInstalled = true
    end
end

local function OnMailSendSuccess()
    if not FR.stagedRaffleWinner then return end

    local staged = FR.stagedRaffleWinner
    local now = GetTimeStamp()

    -- Staging expiration: don't attribute if the player sent an unrelated mail minutes later
    if staged.stagedAt and (now - staged.stagedAt > 180) then
        FR.stagedRaffleWinner = nil
        return
    end

    -- Verify the sent mail recipient actually matches the staged raffle winner (require non-empty recipient)
    local sentTo = FR._lastOutgoingMailTo
    if (not sentTo or sentTo == "") and ZO_MailSendToField and ZO_MailSendToField.GetText then
        local fieldText = ZO_MailSendToField:GetText()
        if fieldText and fieldText ~= "" then
            sentTo = fieldText
        end
    end

    if not sentTo or sentTo == "" or NormalizeMailRecipient(sentTo) ~= NormalizeMailRecipient(staged.name) then
        FR.stagedRaffleWinner = nil
        return
    end

    -- Require exact gold match and zero COD (snapshotted live in ZO_PreHook("SendMail"))
    local sentGold = tonumber(FR._lastQueuedMailGold) or 0
    local sentCOD = tonumber(FR._lastQueuedMailCOD) or 0
    local expectedPrize = tonumber(staged.prize) or 0
    if sentGold ~= expectedPrize or sentCOD ~= 0 then
        FR.PrintChat(string.format(
            "|cFF5555[Payout NOT Recorded]|r Mail to %s did not match expected payout (sent=%sg, COD=%sg, expected=%sg). Status remains [PENDING].",
            staged.name, ZO_CommaDelimitNumber(sentGold), ZO_CommaDelimitNumber(sentCOD), ZO_CommaDelimitNumber(expectedPrize)
        ))
        FR.stagedRaffleWinner = nil
        FR._lastQueuedMailGold = 0
        FR._lastQueuedMailCOD = 0
        return
    end

    -- Idempotently mark as paid in SavedVariables (SetPayoutSent refreshes the UI once)
    FR.stagedRaffleWinner = nil
    FR._lastQueuedMailGold = 0
    FR._lastQueuedMailCOD = 0
    FR._lastOutgoingMailTo = nil

    FR:SetPayoutSent(staged.guild, staged.week, staged.place, true, {
        recipient = staged.name,
        amount = staged.prize,
        ticket = staged.ticket,
        sentAt = now,
    })

    FR.PrintChat(string.format(
        "|c58E08A[PAID]|r Recorded payout for |cFFFFFF%s|r (%s place, %sg). Ledger synchronized!",
        staged.name, PLACE_NAMES[staged.place] or "", ZO_CommaDelimitNumber(staged.prize)
    ))

    if FR.raffleMailStatusLabel then
        FR.raffleMailStatusLabel:SetText(string.format(
            "|c58E08APaid|r %s (%sg sent)", staged.name, ZO_CommaDelimitNumber(staged.prize)
        ))
    end

    if FR.PlayFissalSound then
        FR:PlayFissalSound(SOUNDS and SOUNDS.MAIL_SENT)
    end
end

local function OnMailSendFailed()
    if FR.stagedRaffleWinner then
        FR.PrintChat("|cFF5555[Notice]|r Mail send canceled or failed. Payout not marked in ledger.")
        FR.stagedRaffleWinner = nil
    end
    FR._lastQueuedMailGold = 0
    FR._lastQueuedMailCOD = 0
end

--[[ =========================================================================
     STAFF DISPATCH & MAIL STAGING HELPERS
========================================================================= ]]--

function FR:StageInactivityWarning(memberName, guildName, daysOffline)
    if not memberName or memberName == "" then return end
    if IsInGamepadPreferredMode and IsInGamepadPreferredMode() then
        self.PrintChat("|cFFCC00[Mail Notice]|r Switch out of Gamepad UI mode before staging inactivity warning mail.")
        return
    end
    self._auditMailDispatchActive = true
    if self.consoleWindow and not self.consoleWindow:IsHidden() and self.ToggleConsole then
        self:ToggleConsole(false)
    end
    if self.raffleMailWindow and not self.raffleMailWindow:IsHidden() then
        self.raffleMailWindow:SetHidden(true)
    end
    self.stagedRaffleWinner = nil
    self._lastOutgoingMailTo = memberName
    self._lastQueuedMailGold = 0
    self._lastQueuedMailCOD = 0
    guildName = guildName or "Redfur Trading Post"
    daysOffline = tonumber(daysOffline) or 14

    if SCENE_MANAGER and not SCENE_MANAGER:IsShowing("mailSend") then
        SCENE_MANAGER:Show("mailSend")
    end

    zo_callLater(function()
        if not SCENE_MANAGER or not SCENE_MANAGER:IsShowing("mailSend") then
            self._auditMailDispatchActive = false
        end
    end, 4000)

    zo_callLater(function()
        if IsInGamepadPreferredMode and IsInGamepadPreferredMode() then return end
        if not SCENE_MANAGER or not SCENE_MANAGER:IsShowing("mailSend") then return end

        self:ResetMailComposeForm()

        local subject = string.format("[%s] Roster Check-in", guildName)
        local body = string.format(
            "|cF2F6F8Greetings %s,|r\n\n" ..
            "|cB7C1C9This is a friendly check-in from the staff of %s!|r\n" ..
            "|cB7C1C9We noticed you haven't been online in |cFF7A2E%d days|r.|r\n\n" ..
            "|cB7C1C9If you're taking a temporary break or need an LOA, please send a quick reply to let an officer know so we can safeguard your guild membership.|r\n\n" ..
            "|cFF521FRedfur|r |cB7C1C9wishes you safe travels!|r",
            memberName, guildName, daysOffline
        )
        if self.TruncateUtf8 then
            subject = self:TruncateUtf8(subject, 50)
            body = self:TruncateUtf8(body, ESO_MAIL_BODY_LIMIT)
        end

        if ZO_MailSendToField then ZO_MailSendToField:SetText(memberName) end
        if ZO_MailSendSubjectField then ZO_MailSendSubjectField:SetText(subject) end
        if ZO_MailSendBodyField then
            ZO_MailSendBodyField:SetText(body)
            ZO_MailSendBodyField:TakeFocus()
        end

        if self.raffleMailStatusLabel then
            self.raffleMailStatusLabel:SetText(string.format("|c59E08AStaged warning mail for %s (%d days offline)|r", memberName, daysOffline))
        end
    end, 150)
end

--[[ =========================================================================
     UI CONSTRUCTION & SCENE DOCKING
========================================================================= ]]--

function FR:CreateRaffleMailUI()
    if self.raffleMailWindow then return end

    local wm = WINDOW_MANAGER
    self.currentRaffleGuild = "post"
    self:EnsureRaffleState()

    -- 1. Main TopLevelWindow (DL_CONTROLS so InformationTooltip always renders above)
    local win = wm:CreateTopLevelWindow("FissalRelay_RaffleMailWindow")
    win:SetDimensions(520, 500)
    win:SetClampedToScreen(true)
    win:SetMouseEnabled(true)
    win:SetMovable(true)
    win:SetDrawLayer(DL_CONTROLS)
    win:SetDrawTier(DT_HIGH)
    win:SetDrawLevel((self.POPUP_DRAW_LEVELS and self.POPUP_DRAW_LEVELS.raffleMailWindow) or 8000)
    win:SetHidden(true)
    if self.EnsureEscCloseHook then self:EnsureEscCloseHook() end

    -- Anchor restoration or default docking next to ZO_MailSend
    local pos = self.savedVars and self.savedVars.settings and self.savedVars.settings.raffleMailPos
    win:ClearAnchors()
    if pos and pos.x and pos.y and (pos.x ~= 0 or pos.y ~= 0) then
        win:SetAnchor(TOPLEFT, GuiRoot, TOPLEFT, pos.x, pos.y)
    elseif ZO_MailSend then
        win:SetAnchor(TOPRIGHT, ZO_MailSend, TOPLEFT, -12, 0)
    else
        win:SetAnchor(CENTER, GuiRoot, CENTER, -200, 0)
    end

    win:SetHandler("OnMoveStop", function(ctrl)
        if self.savedVars and self.savedVars.settings then
            self.savedVars.settings.raffleMailPos = {
                x = ctrl:GetLeft(),
                y = ctrl:GetTop(),
            }
        end
    end)

    -- 2. Dark Tinted Backdrop
    local backdrop = wm:CreateControl("$(parent)_Backdrop", win, CT_BACKDROP)
    backdrop:SetAnchorFill()
    backdrop:SetCenterColor(0.04, 0.04, 0.06, 0.94)
    backdrop:SetEdgeColor(0.75, 0.50, 0.10, 0.95)
    backdrop:SetEdgeTexture("", 8, 1, 0)

    -- 3. Clock Addon Status Meter Munge Texture
    local munge = wm:CreateControl("$(parent)_Munge", win, CT_TEXTURE)
    munge:SetAnchorFill()
    munge:SetTexture("EsoUI/Art/Performance/StatusMeterMunge.dds")
    munge:SetAlpha(0.65)

    -- 4. Header Icon & Title
    local icon = wm:CreateControl("$(parent)_Icon", win, CT_TEXTURE)
    icon:SetAnchor(TOPLEFT, win, TOPLEFT, 12, 10)
    icon:SetDimensions(22, 22)
    icon:SetTexture("/esoui/art/mainmenu/menubar_guilds_up.dds")

    local title = wm:CreateControl("$(parent)_Title", win, CT_LABEL)
    title:SetAnchor(LEFT, icon, RIGHT, 8, 0)
    title:SetFont("ZoFontGameBold")
    title:SetText("|cFF9900FISSAL|r |c00FFCCRAFFLE PAYOUTS|r")

    -- 5. Close Button [×]
    local closeBtn = wm:CreateControl("$(parent)_Close", win, CT_BUTTON)
    closeBtn:SetAnchor(TOPRIGHT, win, TOPRIGHT, -8, 8)
    closeBtn:SetDimensions(20, 20)
    closeBtn:SetFont("ZoFontGameBold")
    closeBtn:SetNormalFontColor(0.6, 0.6, 0.6, 1)
    closeBtn:SetMouseOverFontColor(1, 0.3, 0.3, 1)
    closeBtn:SetText("x")
    closeBtn:SetHandler("OnClicked", function()
        win:SetHidden(true)
    end)

    -- 6. Header Divider
    local divider = wm:CreateControl("$(parent)_Div1", win, CT_TEXTURE)
    divider:SetAnchor(TOPLEFT, win, TOPLEFT, 8, 36)
    divider:SetAnchor(TOPRIGHT, win, TOPRIGHT, -8, 36)
    divider:SetHeight(1)
    divider:SetColor(0.8, 0.5, 0.1, 0.4)

    -- 7. Guild Selector Tabs (Redfur Trading Post & Redfur Dealers only; Caravan has no raffle)
    local tabPost = wm:CreateControl("$(parent)_TabPost", win, CT_BUTTON)
    tabPost:SetAnchor(TOPLEFT, win, TOPLEFT, 12, 44)
    tabPost:SetDimensions(242, 26)
    tabPost:SetFont("ZoFontGameBold")
    tabPost:SetText("Redfur Trading Post")

    local tabPostBg = wm:CreateControl("$(parent)_Bg", tabPost, CT_BACKDROP)
    tabPostBg:SetAnchorFill()
    tabPostBg:SetCenterColor(0.20, 0.12, 0.04, 0.90)
    tabPostBg:SetEdgeColor(0.90, 0.60, 0.10, 1.0)
    tabPostBg:SetEdgeTexture("", 1, 1, 0)

    local tabDealers = wm:CreateControl("$(parent)_TabDealers", win, CT_BUTTON)
    tabDealers:SetAnchor(TOPRIGHT, win, TOPRIGHT, -12, 44)
    tabDealers:SetDimensions(242, 26)
    tabDealers:SetFont("ZoFontGameBold")
    tabDealers:SetText("Redfur Dealers")

    local tabDealersBg = wm:CreateControl("$(parent)_Bg", tabDealers, CT_BACKDROP)
    tabDealersBg:SetAnchorFill()
    tabDealersBg:SetCenterColor(0.04, 0.04, 0.06, 0.60)
    tabDealersBg:SetEdgeColor(0.25, 0.25, 0.25, 0.50)
    tabDealersBg:SetEdgeTexture("", 1, 1, 0)

    local function UpdateTabs()
        tabPostBg:SetCenterColor(0.04, 0.04, 0.06, 0.60)
        tabPostBg:SetEdgeColor(0.25, 0.25, 0.25, 0.50)
        tabPost:SetNormalFontColor(0.5, 0.5, 0.5, 1)

        tabDealersBg:SetCenterColor(0.04, 0.04, 0.06, 0.60)
        tabDealersBg:SetEdgeColor(0.25, 0.25, 0.25, 0.50)
        tabDealers:SetNormalFontColor(0.5, 0.5, 0.5, 1)

        if self.currentRaffleGuild == "dealers" then
            tabDealersBg:SetCenterColor(0.02, 0.16, 0.14, 0.90)
            tabDealersBg:SetEdgeColor(0, 0.90, 0.80, 1.0)
            tabDealers:SetNormalFontColor(0, 1, 0.8, 1)
        else
            self.currentRaffleGuild = "post"
            tabPostBg:SetCenterColor(0.20, 0.12, 0.04, 0.90)
            tabPostBg:SetEdgeColor(0.90, 0.60, 0.10, 1.0)
            tabPost:SetNormalFontColor(1, 0.8, 0.2, 1)
        end
    end

    tabPost:SetHandler("OnClicked", function()
        self.currentRaffleGuild = "post"
        UpdateTabs()
        self:RefreshRaffleMailUI()
    end)

    tabDealers:SetHandler("OnClicked", function()
        self.currentRaffleGuild = "dealers"
        UpdateTabs()
        self:RefreshRaffleMailUI()
    end)

    -- 8. Pot & Week Summary Banner
    local summaryBanner = wm:CreateControl("$(parent)_Summary", win, CT_CONTROL)
    summaryBanner:SetAnchor(TOPLEFT, win, TOPLEFT, 12, 76)
    summaryBanner:SetAnchor(TOPRIGHT, win, TOPRIGHT, -12, 76)
    summaryBanner:SetHeight(68)

    local sumBg = wm:CreateControl("$(parent)_Bg", summaryBanner, CT_BACKDROP)
    sumBg:SetAnchorFill()
    sumBg:SetCenterColor(0.06, 0.06, 0.10, 0.80)
    sumBg:SetEdgeColor(0.40, 0.30, 0.12, 0.65)
    sumBg:SetEdgeTexture("", 1, 1, 0)

    -- Week navigation controls: < (older) and > (newer)
    local prevWeekBtn = wm:CreateControl("$(parent)_PrevWeek", summaryBanner, CT_BUTTON)
    prevWeekBtn:SetAnchor(TOPLEFT, summaryBanner, TOPLEFT, 8, 8)
    prevWeekBtn:SetDimensions(20, 20)
    prevWeekBtn:SetFont("ZoFontGameBold")
    prevWeekBtn:SetText("<")
    prevWeekBtn:SetNormalFontColor(0.9, 0.7, 0.2, 1)
    prevWeekBtn:SetMouseOverFontColor(1, 0.9, 0.4, 1)
    prevWeekBtn:SetDisabledFontColor(0.35, 0.35, 0.35, 1)

    local sumWeekLbl = wm:CreateControl("$(parent)_Week", summaryBanner, CT_LABEL)
    sumWeekLbl:SetAnchor(LEFT, prevWeekBtn, RIGHT, 6, 0)
    sumWeekLbl:SetWidth(148)
    sumWeekLbl:SetMaxLineCount(1)
    sumWeekLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    sumWeekLbl:SetFont("ZoFontGameBold")
    sumWeekLbl:SetText("|c00FFCCWeek:|r |cFFFFFF--|r")

    local nextWeekBtn = wm:CreateControl("$(parent)_NextWeek", summaryBanner, CT_BUTTON)
    nextWeekBtn:SetAnchor(LEFT, sumWeekLbl, RIGHT, 6, 0)
    nextWeekBtn:SetDimensions(20, 20)
    nextWeekBtn:SetFont("ZoFontGameBold")
    nextWeekBtn:SetText(">")
    nextWeekBtn:SetNormalFontColor(0.9, 0.7, 0.2, 1)
    nextWeekBtn:SetMouseOverFontColor(1, 0.9, 0.4, 1)
    nextWeekBtn:SetDisabledFontColor(0.35, 0.35, 0.35, 1)

    -- Mode toggle button: Official Discord vs Local Addon Roll (created before sumSyncLbl so sumSyncLbl right-bounds cleanly)
    local sourceBtn = wm:CreateControl("$(parent)_SourceBtn", summaryBanner, CT_BUTTON)
    sourceBtn:SetAnchor(TOPRIGHT, summaryBanner, TOPRIGHT, -8, 8)
    sourceBtn:SetDimensions(116, 22)
    sourceBtn:SetFont("ZoFontGameSmall")
    sourceBtn:SetText("[Official Ledger]")

    local sumSyncLbl = wm:CreateControl("$(parent)_SyncBadge", summaryBanner, CT_LABEL)
    sumSyncLbl:SetAnchor(LEFT, nextWeekBtn, RIGHT, 6, 0)
    sumSyncLbl:SetAnchor(RIGHT, sourceBtn, LEFT, -6, 0)
    sumSyncLbl:SetMaxLineCount(1)
    sumSyncLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    sumSyncLbl:SetFont("ZoFontGameSmall")
    sumSyncLbl:SetText("|c59E08A[SYNCED OK]|r")
    sumSyncLbl:SetMouseEnabled(true)

    prevWeekBtn:SetHandler("OnClicked", function()
        local gKey = (self.currentRaffleGuild == "dealers") and "dealers" or "post"
        local weeks = self:GetRaffleWeeks(gKey)
        self.currentRaffleWeekIdxByGuild = self.currentRaffleWeekIdxByGuild or {}
        local curIdx = self.currentRaffleWeekIdxByGuild[gKey] or 1
        self.currentRaffleWeekIdxByGuild[gKey] = math.min(curIdx + 1, math.max(1, #weeks))
        self:RefreshRaffleMailUI()
    end)
    prevWeekBtn:SetHandler("OnMouseEnter", function(c)
        InitializeTooltip(InformationTooltip, c, TOP, 0, -4)
        SetTooltipText(InformationTooltip, "Step backward to prior raffle week archive.")
    end)
    prevWeekBtn:SetHandler("OnMouseExit", function() ClearTooltip(InformationTooltip) end)

    nextWeekBtn:SetHandler("OnClicked", function()
        local gKey = (self.currentRaffleGuild == "dealers") and "dealers" or "post"
        self.currentRaffleWeekIdxByGuild = self.currentRaffleWeekIdxByGuild or {}
        local curIdx = self.currentRaffleWeekIdxByGuild[gKey] or 1
        self.currentRaffleWeekIdxByGuild[gKey] = math.max(curIdx - 1, 1)
        self:RefreshRaffleMailUI()
    end)
    nextWeekBtn:SetHandler("OnMouseEnter", function(c)
        InitializeTooltip(InformationTooltip, c, TOP, 0, -4)
        SetTooltipText(InformationTooltip, "Step forward toward current live raffle week.")
    end)
    nextWeekBtn:SetHandler("OnMouseExit", function() ClearTooltip(InformationTooltip) end)

    local sourceBtnBg = wm:CreateControl("$(parent)_Bg", sourceBtn, CT_BACKDROP)
    sourceBtnBg:SetAnchorFill()
    sourceBtnBg:SetCenterColor(0.04, 0.04, 0.08, 0.80)
    sourceBtnBg:SetEdgeColor(0.65, 0.45, 0.10, 0.65)
    sourceBtnBg:SetEdgeTexture("", 1, 1, 0)

    local function UpdateSourceBtn()
        local isDebug = self.savedVars and self.savedVars.settings and self.savedVars.settings.debugMode
        sourceBtn:SetHidden(not isDebug)
        if self.raffleSourceMode == "local" then
            sourceBtn:SetText("|c00FFCC[Local Addon Roll]|r")
            sourceBtnBg:SetEdgeColor(0, 0.85, 0.75, 0.8)
        else
            sourceBtn:SetText("|cFFD700[Official Ledger]|r")
            sourceBtnBg:SetEdgeColor(0.85, 0.60, 0.10, 0.8)
        end
    end

    sourceBtn:SetHandler("OnClicked", function()
        if self.raffleSourceMode == "local" then
            self.raffleSourceMode = "official"
        else
            self.raffleSourceMode = "local"
        end
        if self.savedVars and self.savedVars.settings and self.savedVars.settings.raffleMail then
            self.savedVars.settings.raffleMail.sourceMode = self.raffleSourceMode
        end
        UpdateSourceBtn()
        self:RefreshRaffleMailUI()
        self.PrintChat(string.format("Switched raffle data source to: %s",
            self.raffleSourceMode == "local" and "|c00FFCCLocal Addon Roll|r" or "|cFFD700Official Ledger|r"))
    end)
    sourceBtn:SetHandler("OnMouseEnter", function(c)
        InitializeTooltip(InformationTooltip, c, TOP, 0, -4)
        SetTooltipText(InformationTooltip, "Toggle between:\n- Official Ledger: Synchronized with #raffle-announcements & bot database.\n- Local Addon Roll: Reads live RaffleGold in-game SavedVariables.")
    end)
    sourceBtn:SetHandler("OnMouseExit", function() ClearTooltip(InformationTooltip) end)

    -- Row 2: Pot, Tickets, and 1-Click Update MotD Button
    local sumPotLbl = wm:CreateControl("$(parent)_Pot", summaryBanner, CT_LABEL)
    sumPotLbl:SetAnchor(TOPLEFT, summaryBanner, TOPLEFT, 8, 38)
    sumPotLbl:SetWidth(190)
    sumPotLbl:SetMaxLineCount(1)
    sumPotLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    sumPotLbl:SetFont("ZoFontGameSmall")
    sumPotLbl:SetText("Pot: --")

    local updateMotdBtn = wm:CreateControl("$(parent)_UpdateMotdBtn", summaryBanner, CT_BUTTON)
    updateMotdBtn:SetAnchor(TOPRIGHT, summaryBanner, TOPRIGHT, -8, 36)
    updateMotdBtn:SetDimensions(98, 22)
    updateMotdBtn:SetFont("ZoFontGameSmall")
    updateMotdBtn:SetText("|cFFD700Update MotD|r")

    local motdBg = wm:CreateControl("$(parent)_Bg", updateMotdBtn, CT_BACKDROP)
    motdBg:SetAnchorFill()
    motdBg:SetCenterColor(0.18, 0.10, 0.02, 0.90)
    motdBg:SetEdgeColor(0.95, 0.65, 0.15, 0.90)
    motdBg:SetEdgeTexture("", 1, 1, 0)

    updateMotdBtn:SetHandler("OnMouseEnter", function()
        motdBg:SetCenterColor(0.28, 0.16, 0.04, 1.0)
        motdBg:SetEdgeColor(1.0, 0.85, 0.3, 1.0)
        InitializeTooltip(InformationTooltip, updateMotdBtn, TOP, 0, -4)
        SetTooltipText(InformationTooltip, "Interpolate this guild's MotD with active raffle data (pot, tickets, entrants, dates).\nRequires MotD edit permissions and valid template tokens or raffle fields.")
    end)
    updateMotdBtn:SetHandler("OnMouseExit", function()
        motdBg:SetCenterColor(0.18, 0.10, 0.02, 0.90)
        motdBg:SetEdgeColor(0.95, 0.65, 0.15, 0.90)
        ClearTooltip(InformationTooltip)
    end)
    updateMotdBtn:SetHandler("OnClicked", function()
        self:PushRaffleToMotD(self.currentRaffleGuild or "post")
    end)

    local sumTicketsLbl = wm:CreateControl("$(parent)_Tickets", summaryBanner, CT_LABEL)
    sumTicketsLbl:SetAnchor(RIGHT, updateMotdBtn, LEFT, -10, 0)
    sumTicketsLbl:SetWidth(172)
    sumTicketsLbl:SetMaxLineCount(1)
    sumTicketsLbl:SetHorizontalAlignment(TEXT_ALIGN_RIGHT)
    sumTicketsLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    sumTicketsLbl:SetFont("ZoFontGameSmall")
    sumTicketsLbl:SetText("Tickets: --")

    self.raffleMailWeekLbl = sumWeekLbl
    self.raffleMailPotLbl = sumPotLbl
    self.raffleMailTicketsLbl = sumTicketsLbl
    self.raffleMailSyncLbl = sumSyncLbl
    self.raffleMailPrevWeekBtn = prevWeekBtn
    self.raffleMailNextWeekBtn = nextWeekBtn
    self.raffleMailSourceBtn = sourceBtn
    UpdateSourceBtn()

    -- 9. Winner Cards (1st, 2nd, 3rd)
    self.winnerControls = {}
    local rankTitles = {
        "|t18:18:/esoui/art/compass/groupleader.dds|t |cFFD7001st Place|r",
        "|cCCCCCC[2] 2nd Place|r",
        "|cCD7F32[3] 3rd Place|r",
    }
    local rankBorderColors = {
        { 0.75, 0.55, 0.10, 0.75 }, -- Gold
        { 0.60, 0.60, 0.65, 0.60 }, -- Silver
        { 0.65, 0.45, 0.25, 0.60 }, -- Bronze
    }

    for i = 1, 3 do
        local card = wm:CreateControl("$(parent)_WinnerCard" .. i, win, CT_CONTROL)
        card:SetAnchor(TOPLEFT, win, TOPLEFT, 12, 150 + (i - 1) * 88)
        card:SetAnchor(TOPRIGHT, win, TOPRIGHT, -12, 150 + (i - 1) * 88)
        card:SetHeight(84)

        local cardBg = wm:CreateControl("$(parent)_Bg", card, CT_BACKDROP)
        cardBg:SetAnchorFill()
        cardBg:SetCenterColor(0.04, 0.04, 0.07, 0.88)
        cardBg:SetEdgeColor(unpack(rankBorderColors[i]))
        cardBg:SetEdgeTexture("", 1, 1, 0)

        local cardRank = wm:CreateControl("$(parent)_Rank", card, CT_LABEL)
        cardRank:SetAnchor(TOPLEFT, card, TOPLEFT, 12, 8)
        cardRank:SetFont("ZoFontGameBold")
        cardRank:SetText(rankTitles[i])

        local cardStatus = wm:CreateControl("$(parent)_Status", card, CT_BUTTON)
        cardStatus:SetAnchor(TOPRIGHT, card, TOPRIGHT, -12, 8)
        cardStatus:SetDimensions(90, 20)
        cardStatus:SetFont("ZoFontGameBold")
        cardStatus:SetText("|cFF9900[PENDING]|r")

        local cardName = wm:CreateControl("$(parent)_Name", card, CT_LABEL)
        cardName:SetAnchor(TOPLEFT, cardRank, BOTTOMLEFT, 0, 3)
        cardName:SetAnchor(RIGHT, card, RIGHT, -110, 0)
        cardName:SetMaxLineCount(1)
        cardName:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
        cardName:SetFont("ZoFontGameBold")
        cardName:SetText("|cFFFFFF@username|r")

        local fillBtn = wm:CreateControl("$(parent)_FillBtn", card, CT_BUTTON)
        fillBtn:SetAnchor(BOTTOMRIGHT, card, BOTTOMRIGHT, -12, -8)
        fillBtn:SetDimensions(110, 24)
        fillBtn:SetFont("ZoFontGame")
        fillBtn:SetText("Auto-Fill Mail")

        local fillBg = wm:CreateControl("$(parent)_Bg", fillBtn, CT_BACKDROP)
        fillBg:SetAnchorFill()
        fillBg:SetCenterColor(0.08, 0.16, 0.20, 0.85)
        fillBg:SetEdgeColor(0, 0.8, 0.7, 0.8)
        fillBg:SetEdgeTexture("", 1, 1, 0)

        fillBtn:SetHandler("OnMouseEnter", function()
            fillBg:SetCenterColor(0.12, 0.24, 0.30, 0.95)
            fillBg:SetEdgeColor(0.2, 1.0, 0.9, 1.0)
        end)
        fillBtn:SetHandler("OnMouseExit", function()
            local ctrl = self.winnerControls and self.winnerControls[i]
            if ctrl and ctrl.isPaid then
                fillBg:SetCenterColor(0.04, 0.07, 0.05, 0.6)
                fillBg:SetEdgeColor(0.2, 0.45, 0.25, 0.5)
            else
                fillBg:SetCenterColor(0.08, 0.16, 0.20, 0.85)
                fillBg:SetEdgeColor(0, 0.8, 0.7, 0.8)
            end
        end)

        local cardDetails = wm:CreateControl("$(parent)_Details", card, CT_LABEL)
        cardDetails:SetAnchor(TOPLEFT, cardName, BOTTOMLEFT, 0, 3)
        cardDetails:SetAnchor(RIGHT, fillBtn, LEFT, -12, 0)
        cardDetails:SetMaxLineCount(1)
        cardDetails:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
        cardDetails:SetFont("ZoFontGameSmall")
        cardDetails:SetColor(0.75, 0.75, 0.75, 1)
        cardDetails:SetText("Ticket #-- | Wins --g")

        self.winnerControls[i] = {
            card = card,
            rank = cardRank,
            name = cardName,
            details = cardDetails,
            status = cardStatus,
            fillBtn = fillBtn,
            fillBg = fillBg,
            place = i,
        }
    end

    -- 10. Footer Status & Controls
    local footerDiv = wm:CreateControl("$(parent)_FooterDiv", win, CT_TEXTURE)
    footerDiv:SetAnchor(BOTTOMLEFT, win, BOTTOMLEFT, 8, -42)
    footerDiv:SetAnchor(BOTTOMRIGHT, win, BOTTOMRIGHT, -8, -42)
    footerDiv:SetHeight(1)
    footerDiv:SetColor(0.8, 0.5, 0.1, 0.3)

    local statusLbl = wm:CreateControl("$(parent)_StatusText", win, CT_LABEL)
    statusLbl:SetAnchor(BOTTOMLEFT, win, BOTTOMLEFT, 12, -18)
    statusLbl:SetAnchor(BOTTOMRIGHT, win, BOTTOMRIGHT, -110, -18)
    statusLbl:SetMaxLineCount(1)
    statusLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    statusLbl:SetFont("ZoFontGameSmall")
    statusLbl:SetColor(0.8, 0.8, 0.8, 1)
    statusLbl:SetText("|c59E08A[OK] Ready|r  |  |c888888Auto-attaches prize gold & logs payouts to ledger|r")
    self.raffleMailStatusLabel = statusLbl

    local resetBtn = wm:CreateControl("$(parent)_ResetBtn", win, CT_BUTTON)
    resetBtn:SetAnchor(BOTTOMRIGHT, win, BOTTOMRIGHT, -12, -14)
    resetBtn:SetDimensions(90, 22)
    resetBtn:SetFont("ZoFontGameSmall")
    resetBtn:SetText("Reset Mail")
    if self.StyleTactileButton then
        self:StyleTactileButton(resetBtn, {
            normalBg = { 0.10, 0.06, 0.06, 0.85 },
            hoverBg = { 0.16, 0.08, 0.08, 0.95 },
            normalEdge = { 0.45, 0.25, 0.25, 0.70 },
            hoverEdge = { 0.85, 0.35, 0.35, 0.95 },
            normalTextColor = { 0.85, 0.60, 0.60, 1 },
            hoverTextColor = { 1, 0.8, 0.8, 1 },
            tooltipTitle = "Reset Mail Form",
            tooltipText = "Safely clear recipient, subject, body, and gold attachments in the mail compose window.",
        })
    end
    resetBtn:SetHandler("OnClicked", function()
        self:ResetMailComposeForm()
        statusLbl:SetText("|c59E08A[OK] Ready|r  |  |c888888Mail form, items, gold & COD cleared|r")
    end)

    local reloadBtn = wm:CreateControl("$(parent)_ReloadManifestBtn", win, CT_BUTTON)
    reloadBtn:SetAnchor(RIGHT, resetBtn, LEFT, -8, 0)
    reloadBtn:SetDimensions(84, 22)
    reloadBtn:SetFont("ZoFontGameBold")
    reloadBtn:SetText("Reload UI")
    reloadBtn:SetHidden(true)
    if self.StyleTactileButton then
        self:StyleTactileButton(reloadBtn, {
            normalBg = { 0.20, 0.14, 0.03, 0.96 },
            hoverBg = { 0.30, 0.20, 0.05, 1.0 },
            normalEdge = { 1.0, 0.78, 0.20, 0.95 },
            hoverEdge = { 1.0, 0.92, 0.45, 1.0 },
            normalTextColor = { 1.0, 0.88, 0.35, 1 },
            hoverTextColor = { 1, 1, 1, 1 },
            tooltipTitle = "Load Newly Synced Raffle Draw",
            tooltipText = "Reload ESO's UI to load newly synced raffle draw winners from RedfurSync (FissalRelay_RaffleData.lua).",
        })
    end
    reloadBtn:SetHandler("OnClicked", function()
        if ReloadUI then ReloadUI() end
    end)
    self.raffleMailReloadBtn = reloadBtn
    self.raffleMailResetBtn = resetBtn

    if self.ApplyPopupDrawOrder then
        self:ApplyPopupDrawOrder(win, DT_HIGH, (self.POPUP_DRAW_LEVELS and self.POPUP_DRAW_LEVELS.raffleMailWindow) or 8000)
    end
    self.raffleMailWindow = win
    UpdateTabs()

    -- 11. Docking Scene Fragment (use SetConditional to prevent 1-frame flicker when hidden)
    local mailScene = SCENE_MANAGER:GetScene("mailSend")
    if mailScene then
        local function ShouldAutoShowRaffleMail()
            -- Suppress RaffleMail auto-pop whenever Auto-Welcome batch or Auditor Warn Mail dispatch is active!
            if self._welcomeDispatchInFlight == true or self._auditMailDispatchActive == true then
                return false
            end
            local isRedfurOfficer = (self.IsPlayerRedfurOfficer and self:IsPlayerRedfurOfficer()) or false
            if not isRedfurOfficer then
                return false
            end
            local rmSettings = self.savedVars and self.savedVars.settings and self.savedVars.settings.raffleMail
            if rmSettings then
                if rmSettings.autoShowOnMail == false then
                    return false
                elseif rmSettings.onlyShowIfPending ~= false then
                    return self:HasPendingRafflePayouts()
                end
            end
            return true
        end

        self.raffleMailFragment = ZO_SimpleSceneFragment:New(win)
        if self.raffleMailFragment.SetConditional then
            self.raffleMailFragment:SetConditional(ShouldAutoShowRaffleMail)
        end
        mailScene:AddFragment(self.raffleMailFragment)

        mailScene:RegisterCallback("StateChange", function(oldState, newState)
            if newState == SCENE_SHOWN then
                if ShouldAutoShowRaffleMail() then
                    win:SetHidden(false)
                    if self.ApplyPopupDrawOrder then
                        self:ApplyPopupDrawOrder(win, DT_HIGH, (self.POPUP_DRAW_LEVELS and self.POPUP_DRAW_LEVELS.raffleMailWindow) or 8000)
                    elseif win.BringWindowToTop then
                        win:BringWindowToTop()
                    end
                    self:RefreshRaffleMailUI()
                else
                    win:SetHidden(true)
                end
            elseif newState == SCENE_HIDING then
                self._auditMailDispatchActive = false
                win:SetHidden(true)
            end
        end)
    end

    -- Auto-hide manually opened /fr raffle window when ESO opens full-screen scenes
    if SCENE_MANAGER and SCENE_MANAGER.GetScene then
        for _, sceneName in ipairs({ "worldMap", "inventory", "gameMenuInGame" }) do
            local sc = SCENE_MANAGER:GetScene(sceneName)
            if sc and sc.RegisterCallback then
                sc:RegisterCallback("StateChange", function(_, newState)
                    if newState == SCENE_SHOWING and win and not win:IsHidden() then
                        win:SetHidden(true)
                    end
                end)
            end
        end
    end

    self:RefreshRaffleMailUI()
end

-- Refresh UI contents for currently selected guild
function FR:RefreshRaffleMailUI()
    if not self.raffleMailWindow then return end

    local gKey = (self.currentRaffleGuild == "dealers") and "dealers" or "post"
    self.currentRaffleGuild = gKey
    local weeks = self:GetRaffleWeeks(gKey)
    local backlog = self.GetPendingRaffleBacklog and self:GetPendingRaffleBacklog() or { missingDraws = 0, missingLabel = "", byGuild = {} }
    local gBacklog = backlog.byGuild and backlog.byGuild[gKey] or { unpaidWeeks = 0, unpaidWinners = 0, oldestUnpaidWeekIdx = nil }

    self.currentRaffleWeekIdxByGuild = self.currentRaffleWeekIdxByGuild or {}
    local curIdx = self.currentRaffleWeekIdxByGuild[gKey]

    -- Default to the OLDEST unpaid sealed week when behind, else the newest week with winners, else 1
    if not curIdx then
        if gBacklog.oldestUnpaidWeekIdx then
            curIdx = gBacklog.oldestUnpaidWeekIdx
        else
            curIdx = 1
            for i, w in ipairs(weeks) do
                if w.winners and #w.winners > 0 then
                    curIdx = i
                    break
                end
            end
        end
    end

    if curIdx > #weeks then curIdx = #weeks end
    if curIdx < 1 then curIdx = 1 end
    self.currentRaffleWeekIdxByGuild[gKey] = curIdx

    local data = weeks[curIdx] or DEFAULT_RAFFLE_CACHE[gKey]
    if not data then return end
    local weekKey = data.weekStart or data.weekLabel or "latest"

    if self.raffleMailWeekLbl then
        self.raffleMailWeekLbl:SetText(string.format("|c00FFCCWeek:|r |cFFFFFF%s|r", data.weekLabel or "--"))
    end

    if self.raffleMailSyncLbl then
        local badgeTxt = data.syncBadge or ""
        local badgeTip = data.syncTooltip or "Raffle week status."
        if backlog.missingDraws > 0 then
            badgeTxt = "|cFF9900[NEW DRAW - RELOAD]|r"
            badgeTip = string.format("ESO's in-RAM manifest is behind by %d concluded draw(s)%s.\nIf RedfurSync has already pulled the draw from Discord, click [Reload UI] or type /reloadui to load it!",
                backlog.missingDraws, (backlog.missingLabel ~= "" and (" (latest expected: " .. backlog.missingLabel .. ")") or ""))
        elseif gBacklog.unpaidWeeks >= 2 then
            badgeTxt = string.format("|cFFD700[%d UNPAID WEEKS]|r", gBacklog.unpaidWeeks)
            badgeTip = string.format("%s has %d sealed raffle weeks with %d unpaid winner(s) remaining.\nUse < and > to review weeks.", ResolveGuildLabel(gKey), gBacklog.unpaidWeeks, gBacklog.unpaidWinners)
        end
        self.raffleMailSyncLbl:SetText(badgeTxt)
        self.raffleMailSyncLbl:SetHandler("OnMouseEnter", function(c)
            InitializeTooltip(InformationTooltip, c, TOP, 0, -4)
            SetTooltipText(InformationTooltip, badgeTip)
        end)
        self.raffleMailSyncLbl:SetHandler("OnMouseExit", function() ClearTooltip(InformationTooltip) end)
    end

    if self.raffleMailReloadBtn then
        self.raffleMailReloadBtn:SetHidden(not (backlog.missingDraws > 0))
    end
    if self.raffleMailStatusLabel then
        self.raffleMailStatusLabel:ClearAnchors()
        self.raffleMailStatusLabel:SetAnchor(BOTTOMLEFT, self.raffleMailWindow, BOTTOMLEFT, 12, -18)
        if backlog.missingDraws > 0 and self.raffleMailReloadBtn then
            self.raffleMailStatusLabel:SetAnchor(BOTTOMRIGHT, self.raffleMailReloadBtn, BOTTOMLEFT, -8, -4)
            self.raffleMailStatusLabel:SetText(string.format("|cFFD700[!] Behind %d draw(s)%s - click Reload UI|r",
                backlog.missingDraws, (backlog.missingLabel ~= "" and (" (" .. backlog.missingLabel .. ")") or "")))
        else
            self.raffleMailStatusLabel:SetAnchor(BOTTOMRIGHT, self.raffleMailResetBtn or self.raffleMailWindow, BOTTOMLEFT, -10, -4)
            if gBacklog.unpaidWeeks >= 2 then
                self.raffleMailStatusLabel:SetText(string.format("|cFFD700[-] Backlog:|r %d unpaid week(s) (%d payouts left) in %s",
                    gBacklog.unpaidWeeks, gBacklog.unpaidWinners, ResolveGuildLabel(gKey)))
            end
        end
    end

    if self.raffleMailPrevWeekBtn then
        self.raffleMailPrevWeekBtn:SetEnabled(curIdx < #weeks)
    end
    if self.raffleMailNextWeekBtn then
        self.raffleMailNextWeekBtn:SetEnabled(curIdx > 1)
    end

    if self.raffleMailPotLbl then
        local potStr = ZO_CommaDelimitNumber(data.pot or 0)
        local payStr = data.prizes and ZO_CommaDelimitNumber((data.prizes.first or 0) + (data.prizes.second or 0) + (data.prizes.third or 0)) or "--"
        self.raffleMailPotLbl:SetText(string.format("Pot: |cFFFFFF%s|r |t12:12:/esoui/art/currency/currency_gold.dds|t  |  Payout: |cFF7A2E%s|r |t12:12:/esoui/art/currency/currency_gold.dds|t", potStr, payStr))
    end

    if self.raffleMailTicketsLbl then
        local tixStr = ZO_CommaDelimitNumber(data.tickets or 0)
        local entCount = tonumber(data.entrantCount) or (type(data.entrants) == "number" and data.entrants) or (type(data.entrants) == "table" and NonContiguousCount(data.entrants)) or 0
        self.raffleMailTicketsLbl:SetText(string.format("Tickets: |c58E08A%s|r  |  Entrants: |c00FFCC%d|r", tixStr, entCount))
    end

    local rankTitles = {
        "|t18:18:/esoui/art/compass/groupleader.dds|t |cFFD7001st Place|r",
        "|cCCCCCC[2] 2nd Place|r",
        "|cCD7F32[3] 3rd Place|r",
    }

    local winners = data.winners or {}
    if #winners == 0 then
        -- Empty state: Live cycle in progress before Sunday draw
        local ctrl1 = self.winnerControls[1]
        if ctrl1 then
            ctrl1.card:SetHidden(false)
            ctrl1.rank:SetText("|cFFD700* Active Cycle In Progress|r")
            ctrl1.name:SetText("|cFFFFFFDrawing Pending|r")
            ctrl1.details:SetText("Live bank deposits accumulating. Official draw scheduled for Sunday 7:00 PM ET.")
            ctrl1.status:SetText("|c888888[IN PROGRESS]|r")
            ctrl1.status:SetHandler("OnClicked", nil)
            ctrl1.fillBtn:SetText("|c555555Awaiting Draw|r")
            ctrl1.fillBtn:SetEnabled(false)
            ctrl1.isPaid = false
            if ctrl1.fillBg then
                ctrl1.fillBg:SetCenterColor(0.04, 0.04, 0.06, 0.5)
                ctrl1.fillBg:SetEdgeColor(0.3, 0.3, 0.3, 0.4)
            end
        end
        for i = 2, 3 do
            if self.winnerControls[i] then
                self.winnerControls[i].card:SetHidden(true)
            end
        end
    else
        for i = 1, 3 do
            local ctrl = self.winnerControls[i]
            local w = winners[i]

            if ctrl and w then
                ctrl.card:SetHidden(false)
                ctrl.rank:SetText(rankTitles[i] or ("#" .. i))
                ctrl.name:SetText(string.format("|cFFFFFF%s|r", w.name))
                ctrl.fillBtn:SetEnabled(true)

                local prizeStr = ZO_CommaDelimitNumber(w.prize or 0)
                local ticketStr = w.ticket and tostring(w.ticket) or "--"
                ctrl.details:SetText(string.format("Ticket #|cFFFFFF%s|r  |  Prize: |cFFD700%s|r |t13:13:EsoUI/Art/currency/currency_gold.dds|t", ticketStr, prizeStr))

                local isPaid = self:IsPayoutSent(gKey, weekKey, i)
                ctrl.isPaid = isPaid

                if isPaid then
                    ctrl.status:SetText("|c58E08A[PAID]|r")
                    ctrl.fillBtn:SetText("|c888888Paid|r")
                    if ctrl.fillBg then
                        ctrl.fillBg:SetCenterColor(0.04, 0.07, 0.05, 0.6)
                        ctrl.fillBg:SetEdgeColor(0.2, 0.45, 0.25, 0.5)
                    end
                else
                    ctrl.status:SetText("|cFF9900[PENDING]|r")
                    ctrl.fillBtn:SetText("|c00FFCCAuto-Fill Mail|r")
                    if ctrl.fillBg then
                        ctrl.fillBg:SetCenterColor(0.08, 0.16, 0.20, 0.85)
                        ctrl.fillBg:SetEdgeColor(0, 0.8, 0.7, 0.8)
                    end
                end

                -- Allow clicking status label to toggle paid state manually (SetPayoutSent refreshes UI)
                ctrl.status:SetHandler("OnClicked", function()
                    local newSent = not isPaid
                    self:SetPayoutSent(gKey, weekKey, i, newSent, {
                        recipient = w.name,
                        amount = w.prize,
                        ticket = w.ticket,
                        manual = true,
                        timestamp = GetTimeStamp(),
                    })
                    self.PrintChat(string.format("Toggled %s %s place payout status to: %s", gKey, PLACE_NAMES[i] or "", newSent and "|c58E08APAID|r" or "|cFF9900PENDING|r"))
                end)
                ctrl.status:SetHandler("OnMouseEnter", function(c)
                    InitializeTooltip(InformationTooltip, c, TOP, 0, -4)
                    SetTooltipText(InformationTooltip, "Click to manually toggle Paid / Pending status in ledger.")
                end)
                ctrl.status:SetHandler("OnMouseExit", function() ClearTooltip(InformationTooltip) end)

                -- Auto-Fill button handler with double-pay danger modal lock
                ctrl.fillBtn:SetHandler("OnClicked", function()
                    if isPaid then
                        local confirmMsg = string.format(
                            "|cE6C387Winner:|r |cFFFFFF%s|r (%s Place)\n" ..
                            "|cE6C387Prize:|r |cFFD700%sg|r  |  |cE6C387Week:|r |c00FFCC%s|r\n\n" ..
                            "|cFF6666WARNING: This payout is ALREADY marked [PAID] in the ledger!|r\n" ..
                            "Confirm only if you have verified the gold was never sent.",
                            tostring(w.name or ""), PLACE_NAMES[i] or "", ZO_CommaDelimitNumber(w.prize or 0), tostring(data.weekLabel or "")
                        )
                        if self.ShowConfirmModal then
                            self:ShowConfirmModal({
                                title = "DUPLICATE PAYOUT LOCK",
                                titleColor = "FF5555",
                                danger = true,
                                body = confirmMsg,
                                warning = "Double-check your mail history before staging another gold attachment.",
                                confirmText = "Stage Duplicate Mail",
                                cancelText = "Cancel",
                                onConfirm = function()
                                    self:AutoFillRaffleMail(gKey, w, data)
                                end,
                            })
                        else
                            self.PrintChat(string.format("|cFF5555[Blocked]|r %s is already marked [PAID]. Toggle status to PENDING first to re-fill.", tostring(w.name or "")))
                            if self.PlayFissalSound then self:PlayFissalSound(SOUNDS and SOUNDS.GENERAL_ALERT_ERROR) end
                        end
                        return
                    end
                    self:AutoFillRaffleMail(gKey, w, data)
                end)
            elseif ctrl then
                ctrl.card:SetHidden(true)
            end
        end
    end
end

function FR:ToggleRaffleMailUI(show)
    if not self.raffleMailWindow then
        self:CreateRaffleMailUI()
    end
    if self.EnsureEscCloseHook then self:EnsureEscCloseHook() end
    if show == nil then
        self.raffleMailWindow:SetHidden(not self.raffleMailWindow:IsHidden())
    else
        self.raffleMailWindow:SetHidden(not show)
    end
    if not self.raffleMailWindow:IsHidden() then
        -- Never stack RaffleMailWindow directly over FissalRelay_Console
        if self.consoleWindow and not self.consoleWindow:IsHidden() and self.ToggleConsole then
            self:ToggleConsole(false)
        end
        if self.ApplyPopupDrawOrder then
            self:ApplyPopupDrawOrder(self.raffleMailWindow, DT_HIGH, (self.POPUP_DRAW_LEVELS and self.POPUP_DRAW_LEVELS.raffleMailWindow) or 8000)
        elseif self.raffleMailWindow.BringWindowToTop then
            self.raffleMailWindow:BringWindowToTop()
        end
        self:RefreshRaffleMailUI()
    end
end

--[[ =========================================================================
     INITIALIZATION & EVENT REGISTRATION
========================================================================= ]]--

local function OnPlayerActivated()
    EVENT_MANAGER:UnregisterForEvent("FissalRelay_RaffleMail_Init", EVENT_PLAYER_ACTIVATED)
    EnsureMailSendHooks()
    FR:EnsureRaffleState()
    FR:CreateRaffleMailUI()
    if FR.raffleMailWindow then
        FR.raffleMailWindow:SetHidden(true)
    end
end

EnsureMailSendHooks()
EVENT_MANAGER:RegisterForEvent("FissalRelay_RaffleMail_Init", EVENT_PLAYER_ACTIVATED, OnPlayerActivated)
EVENT_MANAGER:RegisterForEvent("FissalRelay_RaffleMail", EVENT_MAIL_SEND_SUCCESS, OnMailSendSuccess)
EVENT_MANAGER:RegisterForEvent("FissalRelay_RaffleMail", EVENT_MAIL_SEND_FAILED, OnMailSendFailed)

-- Register slash commands
SLASH_COMMANDS["/fissalraffle"] = function() FR:ToggleRaffleMailUI() end
SLASH_COMMANDS["/frraffle"] = function() FR:ToggleRaffleMailUI() end
