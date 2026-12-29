--[[
    FissalRelay_Nav3D.lua
    Shared 3D Glowing Breadcrumb Trail, Arrival Beacon, Current-Zone Trader Quick-Nav,
    and Unified Fissal Wayfinder HUD (Speedrun | Bid Trail | Zone Nav)
    Crafted by Echo & Fissal for Fissal Relay and the Redfur Guilds.
]]--

FissalRelay = FissalRelay or {}
local FR = FissalRelay

local FENCE_PIN_ICON   = "/esoui/art/icons/servicemappins/servicepin_fence.dds"
local THIEVES_PIN_ICON = "/esoui/art/icons/servicemappins/servicepin_thievesguild.dds"
local KIOSK_PIN_ICON   = "/esoui/art/icons/servicemappins/servicepin_guildkiosk.dds"
local KIOSK_TIP_ICON   = "/esoui/art/icons/servicetooltipicons/servicetooltipicon_guildkiosk.dds"

local TRAIL_CHEVRON_COUNT = 5
local TRAIL_SPACING_M = { 2.0, 3.6, 5.4, 7.4, 9.6 }
local TRAIL_SCALE_M   = { 0.86, 0.78, 0.70, 0.62, 0.54 }
local ARRIVAL_DIST_M  = 3.5

-- Active Unified HUD Mode: "status", "speedrun", "bidtrail", or "zonenav"
FR.wayfinderMode = FR.wayfinderMode or "status"
FR.zoneNavTarget = FR.zoneNavTarget or nil

local function CleanEsoStr(str)
    if not str or type(str) ~= "string" then return "" end
    return str:gsub("%^[A-Za-z]+", ""):gsub("^%s+", ""):gsub("%s+$", "")
end

local function NormKey(str)
    if not str or type(str) ~= "string" then return "" end
    local s = CleanEsoStr(str):lower()
    s = s:gsub("['\226\128\153`%-]", "")
    s = s:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    return s
end

local function SanitizeMapPinTooltipName(raw)
    local s = CleanEsoStr(raw or "")
    s = s:gsub("|[cC]%x%x%x%x%x%x", ""):gsub("|[rR]", "")
    s = s:gsub("%s*%b()", "")
    s = s:gsub("^%s+", ""):gsub("%s+$", "")
    return s
end

local function TruncateLabel(str, maxLen)
    str = tostring(str or "")
    if #str <= maxLen then return str end
    return str:sub(1, math.max(1, maxLen - 2)) .. ".."
end

local function TitleCaseZone(rawZone)
    local s = tostring(rawZone or ""):lower()
    if s == "reapers march" then return "Reaper's March" end
    if s == "hews bane" then return "Hew's Bane" end
    if s == "alik'r desert" then return "Alik'r Desert" end
    if s == "khenarthi's roost" then return "Khenarthi's Roost" end
    if s == "stros m'kai" then return "Stros M'Kai" end
    return (s:gsub("(%a)([%w']*)", function(first, rest)
        return first:upper() .. rest
    end))
end
FR.FormatZoneDisplayName = TitleCaseZone

-- Curated fallback closest-to-wayshrine markers for major multi-stall hubs
-- (empirically superseded whenever live wayshrine & stall map coords are available)
FR.CURATED_CLOSEST_TO_WAYSHRINE = {
    ["Gals Fendyn"] = true,         -- Mournhold (Deshaan)
    ["Atin"] = true,                -- Wayrest (Stormhaven)
    ["Bols Thirandus"] = true,      -- Elden Root (Grahtwood)
    ["Lorthodaer"] = true,          -- Vivec City (Vvardenfell)
    ["Canda"] = true,               -- Rawl'kha (Reaper's March)
    ["Donnaelain"] = true,          -- Belkarth (Craglorn)
    ["Huzzin"] = true,              -- Alinor (Summerset)
    ["Adiblargo"] = true,           -- Rimmen (Northern Elsweyr)
    ["Amirudda"] = true,            -- Leyawiin (Blackwood)
    ["Bezaiq"] = true,              -- Skingrad (West Weald)
    ["Alvura Thenim"] = true,       -- Necrom (Telvanni Peninsula)
    ["Innryk"] = true,              -- Gonfalon Bay (High Isle)
    ["Laknar"] = true,              -- Sentinel (Alik'r Desert)
    ["Brara Hlaalo"] = true,        -- Daggerfall (Glenumbra)
    ["Gananith"] = true,            -- Ebonheart (Stonefalls)
    ["Arnyeana"] = true,            -- Riften (The Rift)
    ["Alisewen"] = true,            -- Windhelm (Eastmarch)
    ["Frenidela"] = true,           -- Shornhelm (Rivenspire)
    ["Emuin"] = true,               -- Stormhold (Shadowfen)
    ["Arver Falos"] = true,         -- Evermore (Bangkorai)
    ["Camyaale"] = true,            -- Marbruk (Greenshade)
    ["Jalaima"] = true,             -- Baandari Trading Post (Malabal Tor)
    ["Balver Sarvani"] = true,      -- Hollow City (Coldharbour)
    ["Jee-Ma"] = true,              -- Orsinium (Wrothgar)
    ["Bredromathor"] = true,        -- Solitude (Western Skyrim)
    ["Bodfira"] = true,             -- Markarth (The Reach)
    ["Glaetaldo"] = true,           -- Senchal (Southern Elsweyr)
    ["Aki-Osheeja"] = true,         -- Lilmoth (Murkmire)
    ["Commerce Delegate"] = true,   -- Brass Fortress (Clockwork City)
    ["Bodsa Manas"] = true,         -- Fargrave City District
    ["Arzalaya"] = true,            -- Vastyr (Galen)
    ["Florentina Verus"] = true,    -- Sunport (Solstice)
    ["Farvyn Rethan"] = true,       -- Abah's Landing (Hew's Bane)
    ["Cerweriell"] = true,          -- Skywatch (Auridon)
    ["Daynas Sadrano"] = true,      -- Anvil (Gold Coast)
    ["Erluramur"] = true,           -- Kvatch (Gold Coast)
}

--[[ =========================================================================
     ZONE / HUB CLASSIFICATION & WAYSHRINE PROXIMITY ENGINE
========================================================================= ]]--

function FR:EnsureZoneTraderCatalog()
    if self._zoneTraderCatalog then return self._zoneTraderCatalog end

    local hubsByKey = {}
    local zonesMap = {}

    for traderName, dir in pairs(self.KIOSK_DIRECTORY or {}) do
        local zUpper = string.upper(dir.zone or "TAMRIEL")
        local city = dir.city or "Tamriel"
        local isOutlaw = (dir.isOutlaw == true)
        local hKey = string.lower(zUpper) .. "|" .. string.lower(city)

        if not hubsByKey[hKey] then
            hubsByKey[hKey] = {
                hubKey = hKey,
                zone = zUpper,
                zoneDisplay = TitleCaseZone(zUpper),
                city = city,
                isOutlaw = isOutlaw,
                traders = {},
                stallCount = 0,
            }
        end
        local hub = hubsByKey[hKey]
        hub.stallCount = hub.stallCount + 1

        local rIntel = (self.KioskResetIntel and self.KioskResetIntel[traderName]) or {}
        local sIntel = (self.STATIC_KIOSK_INTEL and self.STATIC_KIOSK_INTEL[traderName]) or {}
        local tier = rIntel.tier or sIntel.tier or (isOutlaw and "outlaw_refuge" or "minor_town")
        local pres = tonumber(rIntel.pres) or tonumber(sIntel.pres) or 50

        table.insert(hub.traders, {
            trader = traderName,
            city = city,
            zone = zUpper,
            zoneDisplay = TitleCaseZone(zUpper),
            hubKey = hKey,
            isOutlaw = isOutlaw,
            tier = tier,
            prestige = pres,
        })

        if not zonesMap[zUpper] then
            zonesMap[zUpper] = {
                zone = zUpper,
                zoneDisplay = TitleCaseZone(zUpper),
                townHubs = {},
                overlandHubs = {},
                outlawHubs = {},
                allTraders = {},
            }
        end
    end

    -- Classify each hub cleanly into Town vs Overland vs Outlaw
    for _, hub in pairs(hubsByKey) do
        table.sort(hub.traders, function(a, b) return a.trader < b.trader end)
        local zEntry = zonesMap[hub.zone]
        local primaryTier = hub.traders[1] and hub.traders[1].tier or "minor_town"

        -- Outlaw traders: Refuge / Thieves Den
        -- Town traders: >= 2 stalls OR capital/major/chapter/starter main settlement
        -- Overland traders: 1-stall rural outposts / crossroads / secondary settlements
        local category = "overland"
        if hub.isOutlaw then
            category = "outlaw"
        elseif hub.stallCount >= 2
            or primaryTier == "capital_hub"
            or primaryTier == "major_city"
            or primaryTier == "chapter_hub"
            or primaryTier == "starter_island"
        then
            category = "town"
        else
            category = "overland"
        end
        hub.category = category

        for _, t in ipairs(hub.traders) do
            t.category = category
            t.hubStallCount = hub.stallCount
            table.insert(zEntry.allTraders, t)
        end

        if category == "outlaw" then
            table.insert(zEntry.outlawHubs, hub)
        elseif category == "town" then
            table.insert(zEntry.townHubs, hub)
        else
            table.insert(zEntry.overlandHubs, hub)
        end
    end

    -- Edge case: Zones with zero "town" hubs (only 1-stall towns like Bal Foyen / Betnikh / Stros M'Kai / Bleakrock)
    -- promote the single non-outlaw settlement to Town so "Town Traders" is never empty in starter zones.
    for _, zEntry in pairs(zonesMap) do
        if #zEntry.townHubs == 0 and #zEntry.overlandHubs == 1 then
            local promoted = table.remove(zEntry.overlandHubs, 1)
            promoted.category = "town"
            for _, t in ipairs(promoted.traders) do t.category = "town" end
            table.insert(zEntry.townHubs, promoted)
        end
        table.sort(zEntry.townHubs, function(a, b)
            if a.stallCount ~= b.stallCount then return a.stallCount > b.stallCount end
            return a.city < b.city
        end)
        table.sort(zEntry.overlandHubs, function(a, b) return a.city < b.city end)
        table.sort(zEntry.outlawHubs, function(a, b) return a.city < b.city end)
    end

    local sortedZones = {}
    for _, zEntry in pairs(zonesMap) do
        table.insert(sortedZones, zEntry)
    end
    table.sort(sortedZones, function(a, b) return a.zoneDisplay < b.zoneDisplay end)

    self._zoneTraderCatalog = {
        byZone = zonesMap,
        hubsByKey = hubsByKey,
        sortedZones = sortedZones,
    }
    return self._zoneTraderCatalog
end

function FR:ComputeClosestToWayshrineForHub(hub)
    if not hub or hub.isOutlaw or #(hub.traders or {}) == 0 then return nil end
    if #hub.traders == 1 then
        return hub.traders[1].trader
    end

    if not self._closestShrineCache then self._closestShrineCache = {} end
    if self._closestShrineCache[hub.hubKey] ~= nil then
        return self._closestShrineCache[hub.hubKey] or nil
    end

    -- Attempt empirical map-coordinate distance to the hub's wayshrine via GetFastTravelNodeInfo
    local route = self.HUB_SPEEDRUN_ROUTES and self.HUB_SPEEDRUN_ROUTES[hub.hubKey]
    local sx, sy = nil, nil
    if route and route.wayshrines and GetNumFastTravelNodes and GetFastTravelNodeInfo then
        local total = GetNumFastTravelNodes() or 0
        for _, targetShrine in ipairs(route.wayshrines) do
            local targetNorm = NormKey(targetShrine)
            for nodeIdx = 1, total do
                local _, name, nx, ny = GetFastTravelNodeInfo(nodeIdx)
                if name and name ~= "" and nx and ny and nx > 0 and ny > 0 then
                    local nNorm = NormKey(name)
                    if nNorm == targetNorm or string.find(nNorm, targetNorm, 1, true) then
                        sx, sy = nx, ny
                        break
                    end
                end
            end
            if sx then break end
        end
    end

    local bestTrader, bestDist = nil, 999
    if sx and sy then
        local serverCoords = self.KioskCoords or {}
        local localKiosks = (self.savedVars and self.savedVars.kiosks) or {}
        local matchedCount = 0
        for _, t in ipairs(hub.traders) do
            local wc = self.GetKioskWorldCoord and self:GetKioskWorldCoord(t.trader) or nil
            local sc = serverCoords[t.trader]
            local lk = localKiosks[t.trader]
            local tx = tonumber((wc and wc.mx) or (sc and sc.x) or (lk and lk.x)) or 0
            local ty = tonumber((wc and wc.my) or (sc and sc.y) or (lk and lk.y)) or 0
            if tx > 0 and tx <= 1 and ty > 0 and ty <= 1 then
                matchedCount = matchedCount + 1
                local d = ((sx - tx)^2 + (sy - ty)^2)^0.5
                if d < bestDist then
                    bestDist = d
                    bestTrader = t.trader
                end
            end
        end
        if matchedCount < 2 then
            bestTrader = nil
        end
    end

    -- Fallback to curated closest-to-wayshrine lookup
    if not bestTrader then
        for _, t in ipairs(hub.traders) do
            if self.CURATED_CLOSEST_TO_WAYSHRINE[t.trader] then
                bestTrader = t.trader
                break
            end
        end
    end

    self._closestShrineCache[hub.hubKey] = bestTrader or false
    return bestTrader
end

function FR:GetTraderIndicatorTags(traderEntry, hub)
    if not traderEntry then return "", false end
    if traderEntry.isOutlaw then
        return "Outlaw", false
    end
    local route = self.HUB_SPEEDRUN_ROUTES and self.HUB_SPEEDRUN_ROUTES[traderEntry.hubKey]
    local hintLower = string.lower((route and route.shrineHint) or "")
    local isCloseToShrine = false

    if traderEntry.category == "town" then
        local closest = hub and self:ComputeClosestToWayshrineForHub(hub) or nil
        if closest and closest == traderEntry.trader then
            isCloseToShrine = true
            return "Town | Closest to Wayshrine", true
        end
        return "Town", false
    else
        if string.find(hintLower, "steps from", 1, true)
            or string.find(hintLower, "beside", 1, true)
            or string.find(hintLower, "right by", 1, true)
            or string.find(hintLower, "near", 1, true)
            or string.find(hintLower, "outside", 1, true)
        then
            isCloseToShrine = true
            return "Overland | Near Wayshrine", true
        end
        return "Overland", false
    end
end

function FR:GetSortedZonesList()
    local cat = self:EnsureZoneTraderCatalog()
    return cat.sortedZones or {}
end

function FR:GetZoneTradersForDropdown(zoneUpper)
    local cat = self:EnsureZoneTraderCatalog()
    local zEntry = cat.byZone[string.upper(zoneUpper or "")]
    if not zEntry then return {} end

    local items = {}
    local function AppendHubs(hubList)
        for _, hub in ipairs(hubList) do
            local closest = self:ComputeClosestToWayshrineForHub(hub)
            local ordered = {}
            for _, t in ipairs(hub.traders) do table.insert(ordered, t) end
            table.sort(ordered, function(a, b)
                local ac = (closest and a.trader == closest) and 0 or 1
                local bc = (closest and b.trader == closest) and 0 or 1
                if ac ~= bc then return ac < bc end
                return a.trader < b.trader
            end)
            for _, t in ipairs(ordered) do
                local tag, isClosest = self:GetTraderIndicatorTags(t, hub)
                local label
                if t.isOutlaw then
                    label = string.format("%s - %s (Outlaw)", t.trader, hub.city)
                elseif t.category == "town" then
                    if isClosest then
                        label = string.format("%s - %s (Closest to Wayshrine)", t.trader, hub.city)
                    else
                        label = string.format("%s - %s (Town)", t.trader, hub.city)
                    end
                else
                    label = string.format("%s - %s (%s)", t.trader, hub.city, tag)
                end
                table.insert(items, {
                    trader = t.trader,
                    city = hub.city,
                    zone = zEntry.zone,
                    zoneDisplay = zEntry.zoneDisplay,
                    hubKey = hub.hubKey,
                    category = t.category,
                    isOutlaw = t.isOutlaw,
                    isClosestToShrine = isClosest,
                    indicator = tag,
                    label = label,
                })
            end
        end
    end

    AppendHubs(zEntry.townHubs)
    AppendHubs(zEntry.overlandHubs)
    AppendHubs(zEntry.outlawHubs)
    return items
end

-- Explicit trader-less overland / alliance-war / cavern zones so stale map names or aliases
-- never leak the previous zone's traders (Coldharbour IS excluded here because Hollow City has traders!)
local TRADERLESS_OVERLAND_ZONES = {
    ["apocrypha"] = true,
    ["the deadlands"] = true,
    ["deadlands"] = true,
    ["artaeum"] = true,
    ["eyevea"] = true,
    ["cyrodiil"] = true,
    ["imperial city"] = true,
    ["imperial sewers"] = true,
    ["blackreach greymoor caverns"] = true,
    ["blackreach arkthzand cavern"] = true,
    ["blackreach darkmoon grotto"] = true,
}

function FR:DetectCurrentCanonicalZone()
    local cat = self:EnsureZoneTraderCatalog()
    local curZoneId = 0
    if GetUnitRawWorldPosition then
        curZoneId = GetUnitRawWorldPosition("player") or 0
    elseif GetUnitWorldPosition then
        curZoneId = GetUnitWorldPosition("player") or 0
    end
    local curMapId = GetCurrentMapId and GetCurrentMapId() or 0

    local cc = self._canonZoneCache
    if cc and (curZoneId ~= 0 or curMapId ~= 0) and cc.zoneId == curZoneId and cc.mapId == curMapId then
        return cc.zoneUpper, cc.zoneUpper and cat.byZone[cc.zoneUpper] or nil
    end

    local unitZone = GetUnitZone and CleanEsoStr(GetUnitZone("player") or "") or ""
    local unitZoneNorm = NormKey(unitZone)
    if unitZoneNorm ~= "" and TRADERLESS_OVERLAND_ZONES[unitZoneNorm] then
        if curZoneId ~= 0 or curMapId ~= 0 then
            self._canonZoneCache = {
                zoneId = curZoneId,
                mapId = curMapId,
                zoneUpper = nil,
            }
        end
        return nil, nil
    end

    local mapName = GetMapName and CleanEsoStr(GetMapName() or "") or ""
    local mapMatchesPlayerZone = true
    if GetCurrentMapZoneIndex and GetUnitZoneIndex then
        local mapZIdx = GetCurrentMapZoneIndex()
        local plrZIdx = GetUnitZoneIndex("player")
        if mapZIdx and plrZIdx and mapZIdx > 0 and plrZIdx > 0 and mapZIdx ~= plrZIdx then
            mapMatchesPlayerZone = false
        end
    end
    local parentZoneName = ""
    if curZoneId and curZoneId > 0 and GetParentZoneId and GetZoneNameById then
        local pId = GetParentZoneId(curZoneId) or 0
        if pId > 0 then
            parentZoneName = CleanEsoStr(GetZoneNameById(pId) or "")
        end
    end

    local candidates = { unitZoneNorm, NormKey(parentZoneName) }
    if mapMatchesPlayerZone then
        local mNorm = NormKey(mapName)
        if mNorm ~= "" and not TRADERLESS_OVERLAND_ZONES[mNorm] then
            table.insert(candidates, mNorm)
        end
    end
    local matchedZone = nil

    -- 1. Check exact / alias match against ZONE_ESO_ALIASES
    for _, cand in ipairs(candidates) do
        if cand ~= "" then
            for zUpper, aliases in pairs(self.ZONE_ESO_ALIASES or {}) do
                if NormKey(zUpper) == cand then
                    matchedZone = zUpper
                    break
                end
                for _, al in ipairs(aliases) do
                    if NormKey(al) == cand then
                        matchedZone = zUpper
                        break
                    end
                end
                if matchedZone then break end
            end
        end
        if matchedZone then break end
    end

    -- 2. Substring match on hub city names (catches Outlaws Refuges like "Mournhold Outlaws Refuge" or city submaps)
    if not matchedZone then
        for _, cand in ipairs(candidates) do
            if cand ~= "" then
                for _, hub in pairs(cat.hubsByKey) do
                    local baseCity = string.lower(hub.city or ""):gsub("%s*%-*%s*refuge$", ""):gsub("%s*%-*%s*thieves den$", "")
                    local cNorm = NormKey(baseCity)
                    if cNorm ~= "" and #cNorm >= 4 and string.find(cand, cNorm, 1, true) then
                        matchedZone = hub.zone
                        break
                    end
                end
            end
            if matchedZone then break end
        end
    end

    -- 3. Fallback: match learned or static baked kioskWorldCoords zoneId
    if not matchedZone and curZoneId and curZoneId > 0 then
        local function MatchFromCoordTable(tbl)
            if type(tbl) ~= "table" then return nil end
            for traderName, wc in pairs(tbl) do
                if wc and wc.z == curZoneId then
                    local dir = self.KIOSK_DIRECTORY and self.KIOSK_DIRECTORY[traderName]
                    if dir and dir.zone then
                        return string.upper(dir.zone)
                    end
                end
            end
            return nil
        end
        matchedZone = MatchFromCoordTable(self.savedVars and self.savedVars.kioskWorldCoords)
            or MatchFromCoordTable(self.STATIC_KIOSK_WORLD_COORDS)
    end

    -- 4. Substring match on zone aliases
    if not matchedZone then
        for _, cand in ipairs(candidates) do
            if cand ~= "" then
                for zUpper, aliases in pairs(self.ZONE_ESO_ALIASES or {}) do
                    for _, al in ipairs(aliases) do
                        local aNorm = NormKey(al)
                        if aNorm ~= "" and #aNorm >= 5 and string.find(cand, aNorm, 1, true) then
                            matchedZone = zUpper
                            break
                        end
                    end
                    if matchedZone then break end
                end
            end
            if matchedZone then break end
        end
    end

    if curZoneId ~= 0 or curMapId ~= 0 then
        self._canonZoneCache = {
            zoneId = curZoneId,
            mapId = curMapId,
            zoneUpper = matchedZone,
        }
    end
    if matchedZone then
        return matchedZone, cat.byZone[matchedZone]
    end
    return nil, nil
end

--[[ =========================================================================
     CURRENT-ZONE TRADER QUICK-NAV MENU & TARGET SELECTION
========================================================================= ]]--

function FR:LookupTraderCurrentOwner(traderName)
    if not traderName then return "Unverified" end
    if self.EnsureReconMasterCache then
        local cache = self:EnsureReconMasterCache()
        if cache and cache.rows then
            local tLower = string.lower(traderName)
            for i = 1, #cache.rows do
                local r = cache.rows[i]
                if string.lower(r.trader or "") == tLower then
                    if r.isCurrentWeek and r.isOpen then return "|c59E08AVacant (Open)|r" end
                    if r.isCurrentWeek then return r.guildName or "Owned" end
                    return r.guildName or "Unverified"
                end
            end
        end
    end
    return "Unverified"
end

local IsPlayerInsideTargetZoneOrRefuge

function FR:SetZoneNavTarget(spec)
    self._wayfinderGpsLastState = nil
    self._navZoneMatchCache = nil
    if not spec then
        self.zoneNavTarget = nil
        self._zoneNavArrivedNotified = false
        self._zoneNavArrivedSinceMs = nil
        if self.wayfinderMode == "zonenav" then
            self:HideWayfinder3DNav()
            self:UpdateWayfinderHUD(true)
        end
        return
    end

    local cat = self:EnsureZoneTraderCatalog()
    local hub = cat.hubsByKey[spec.hubKey]
    local candidates = {}
    if spec.trader then
        table.insert(candidates, { trader = spec.trader })
    elseif hub and hub.traders then
        for _, t in ipairs(hub.traders) do
            table.insert(candidates, { trader = t.trader })
        end
    end

    local navHub = {
        hubKey = spec.hubKey,
        zone = spec.zone,
        zoneDisplay = TitleCaseZone(spec.zone),
        city = spec.city,
        isOutlaw = spec.isOutlaw == true,
        category = spec.category or (spec.isOutlaw and "outlaw" or "town"),
        trader = spec.trader, -- nil means navigate to nearest stall in the hub cluster
        label = spec.trader and string.format("%s (%s)", spec.trader, spec.city) or string.format("%s (%d Stalls)", spec.city, #candidates),
        candidates = candidates,
        totalStalls = hub and hub.stallCount or #candidates,
        indicator = spec.indicator or "",
    }
    if self.ResolveBestHubTeleport then
        local primary, alts = self:ResolveBestHubTeleport(navHub)
        navHub.teleport = primary
        navHub.altMethods = alts
    end

    self.zoneNavTarget = navHub
    self._zoneNavArrivedNotified = false
    self._zoneNavArrivedSinceMs = nil
    self:SetWayfinderMode("zonenav", true)

    local recStarted = false
    if not navHub.isOutlaw and self.StartNavCorridorRecording then
        local curZoneId = 0
        if GetUnitRawWorldPosition then
            curZoneId = tonumber((GetUnitRawWorldPosition("player"))) or 0
        elseif GetUnitWorldPosition then
            curZoneId = tonumber((GetUnitWorldPosition("player"))) or 0
        end
        local inZone, isInsideRefuge = IsPlayerInsideTargetZoneOrRefuge(self, navHub, curZoneId)
        if not isInsideRefuge then
            recStarted = self:StartNavCorridorRecording(navHub.hubKey, nil, navHub.city, inZone == true)
        end
    end

    local catLabel = (navHub.category == "outlaw" and "|cFF66CC[Outlaw]|r")
        or (navHub.category == "overland" and "|cFFD700[Overland]|r")
        or "|c00FFCC[Town]|r"
    local recNote = recStarted and " |c59E08ARecording 3D path - run to any stall to auto-save!|r" or ""
    self.PrintChat(string.format("3D Trail locked -> %s |cFFFFFF%s|r in %s. Follow the glowing trail (or click Port Closer in Wayfinder HUD).%s",
        catLabel, navHub.label, navHub.zoneDisplay, recNote))
    if self.PlayFissalSound then self.PlayFissalSound() end
end

function FR:ShowZoneTradersMenu(anchorControl)
    if not ClearMenu or not AddMenuItem or not ShowMenu then
        self.PrintChat("|cFFAA00ESO context menu API unavailable.|r")
        return
    end

    local zUpper, zEntry = self:DetectCurrentCanonicalZone()
    ClearMenu()

    if not zEntry then
        local curZoneName = GetUnitZone and CleanEsoStr(GetUnitZone("player") or "Current Zone") or "Current Zone"
        AddMenuItem(string.format("|cFF9900%s|r - No Guild Traders in this Zone", curZoneName), function() end)
        AddMenuItem("|c00FFCCOpen Fissal Bid Planner / All Tamriel Zones...|r", function()
            if self.ToggleConsole and self.SelectConsoleTab then
                self.bidsSubView = "bidplan"
                self:ToggleConsole(true)
                self:SelectConsoleTab(4)
            end
        end)
        ShowMenu(anchorControl)
        return
    end

    local zSummary = (self.GetZonePathingSummary and zUpper) and self:GetZonePathingSummary(zUpper) or nil
    local hdrExtra = ""
    if zSummary then
        local sParts = {}
        if zSummary.sessionUpdatedHubs > 0 then
            table.insert(sParts, string.format("%d Updated", zSummary.sessionUpdatedHubs))
        elseif zSummary.updatedHubs > 0 then
            table.insert(sParts, string.format("%d Local", zSummary.updatedHubs))
        end
        if zSummary.needsCoordsHubs > 0 then
            table.insert(sParts, string.format("%d Need 3D", zSummary.needsCoordsHubs))
        end
        if zSummary.needsPathHubs > 0 then
            table.insert(sParts, string.format("%d Need Path", zSummary.needsPathHubs))
        end
        if #sParts > 0 then
            hdrExtra = " | " .. table.concat(sParts, ", ")
        end
    end
    AddMenuItem(string.format("|cFF9900=== %s TRADERS%s ===|r", string.upper(zEntry.zoneDisplay), hdrExtra), function() end)

    -- 1. TOWN TRADERS
    if #zEntry.townHubs > 0 then
        for _, hub in ipairs(zEntry.townHubs) do
            local closest = self:ComputeClosestToWayshrineForHub(hub)
            local pSt = self.GetHubPathingStatus and self:GetHubPathingStatus(hub.hubKey) or nil
            local pTag = (pSt and pSt.menuBadge) and (" " .. pSt.menuBadge) or ""
            if #hub.traders == 1 then
                local t = hub.traders[1]
                local owner = self:LookupTraderCurrentOwner(t.trader)
                AddMenuItem(string.format("|c00FFCC[Town]|r %s - %s |c888888(%s)|r%s", hub.city, t.trader, owner, pTag), function()
                    self:SetZoneNavTarget({
                        hubKey = hub.hubKey, zone = zEntry.zone, city = hub.city,
                        trader = t.trader, isOutlaw = false, category = "town", indicator = "Town",
                    })
                end)
            else
                -- Submenu if AddCustomSubMenuItem exists (LibCustomMenu) OR flat clickable cluster + closest stall
                local subEntries = {}
                table.insert(subEntries, {
                    label = string.format("|c59E08A* Guide to %s Stalls (Nearest of %d)|r%s", hub.city, #hub.traders, pTag),
                    callback = function()
                        self:SetZoneNavTarget({
                            hubKey = hub.hubKey, zone = zEntry.zone, city = hub.city,
                            trader = nil, isOutlaw = false, category = "town", indicator = "Town Cluster",
                        })
                    end,
                })
                local ordered = {}
                for _, t in ipairs(hub.traders) do table.insert(ordered, t) end
                table.sort(ordered, function(a, b)
                    local ac = (closest and a.trader == closest) and 0 or 1
                    local bc = (closest and b.trader == closest) and 0 or 1
                    if ac ~= bc then return ac < bc end
                    return a.trader < b.trader
                end)
                for _, t in ipairs(ordered) do
                    local isClosest = (closest and t.trader == closest)
                    local badge = isClosest and " |c59E08A(Closest to Wayshrine)|r" or ""
                    local owner = self:LookupTraderCurrentOwner(t.trader)
                    table.insert(subEntries, {
                        label = string.format("%s%s |c888888| %s|r", t.trader, badge, owner),
                        callback = function()
                            self:SetZoneNavTarget({
                                hubKey = hub.hubKey, zone = zEntry.zone, city = hub.city,
                                trader = t.trader, isOutlaw = false, category = "town",
                                indicator = isClosest and "Town | Closest to Wayshrine" or "Town",
                            })
                        end,
                    })
                end

                if AddCustomSubMenuItem then
                    AddCustomSubMenuItem(
                        string.format("|c00FFCC[Town]|r %s (%d Stalls)%s", hub.city, #hub.traders, pTag),
                        subEntries
                    )
                else
                    AddMenuItem(string.format("|c00FFCC[Town]|r %s (%d Stalls - Nearest)%s", hub.city, #hub.traders, pTag), function()
                        self:SetZoneNavTarget({
                            hubKey = hub.hubKey, zone = zEntry.zone, city = hub.city,
                            trader = nil, isOutlaw = false, category = "town", indicator = "Town Cluster",
                        })
                    end)
                    if closest then
                        AddMenuItem(string.format("   -> %s |c59E08A(Closest to Wayshrine)|r", closest), function()
                            self:SetZoneNavTarget({
                                hubKey = hub.hubKey, zone = zEntry.zone, city = hub.city,
                                trader = closest, isOutlaw = false, category = "town", indicator = "Town | Closest to Wayshrine",
                            })
                        end)
                    end
                end
            end
        end
    end

    -- 2. OVERLAND TRADERS (individually clickable — zones typically have 2+)
    if #zEntry.overlandHubs > 0 then
        for _, hub in ipairs(zEntry.overlandHubs) do
            local t = hub.traders[1]
            if t then
                local tag = self:GetTraderIndicatorTags(t, hub)
                local owner = self:LookupTraderCurrentOwner(t.trader)
                local pSt = self.GetHubPathingStatus and self:GetHubPathingStatus(hub.hubKey) or nil
                local pTag = (pSt and pSt.menuBadge) and (" " .. pSt.menuBadge) or ""
                AddMenuItem(string.format("|cFFD700[Overland]|r %s - %s |c888888(%s)|r%s", hub.city, t.trader, owner, pTag), function()
                    self:SetZoneNavTarget({
                        hubKey = hub.hubKey, zone = zEntry.zone, city = hub.city,
                        trader = t.trader, isOutlaw = false, category = "overland", indicator = tag,
                    })
                end)
            end
        end
    end

    -- 3. OUTLAW TRADERS
    if #zEntry.outlawHubs > 0 then
        for _, hub in ipairs(zEntry.outlawHubs) do
            local t = hub.traders[1]
            if t then
                local owner = self:LookupTraderCurrentOwner(t.trader)
                AddMenuItem(string.format("|cFF66CC[Outlaw]|r %s - %s |c888888(%s)|r", hub.city, t.trader, owner), function()
                    self:SetZoneNavTarget({
                        hubKey = hub.hubKey, zone = zEntry.zone, city = hub.city,
                        trader = t.trader, isOutlaw = true, category = "outlaw", indicator = "Outlaw",
                    })
                end)
            end
        end
    end

    if self.zoneNavTarget then
        AddMenuItem("|cFF5555x Clear Active Zone Trail|r", function()
            self:SetZoneNavTarget(nil)
        end)
    end
    local autoClrOn = (self.savedVars and self.savedVars.settings and self.savedVars.settings.navAutoClearOnArrival == true)
    AddMenuItem(string.format("Auto-Clear Waypoint on Arrival: %s", autoClrOn and "|c59E08AON|r" or "|c888888OFF|r"), function()
        if self.savedVars and self.savedVars.settings then
            local nxt = not (self.savedVars.settings.navAutoClearOnArrival == true)
            self.savedVars.settings.navAutoClearOnArrival = nxt
            self.PrintChat("Zone Nav Auto-Clear on Arrival: " .. (nxt and "|c59E08AON|r" or "|c888888OFF|r"))
        end
    end)

    ShowMenu(anchorControl)
end

--[[ =========================================================================
     SHARED 3D MULTI-CHEVRON GLOWING TRAIL & OVERHEAD BEACON ENGINE
========================================================================= ]]--

local function RefreshCurrentMapPinCache(self)
    local mapId = GetCurrentMapId and GetCurrentMapId() or 0
    if self._wayfinderMapPinCache and self._wayfinderMapPinCache.mapId == mapId then
        return self._wayfinderMapPinCache
    end
    local cache = {
        mapId = mapId,
        refugePins = {},
        kioskByTrader = {},
        genericKioskPins = {},
    }
    if GetNumMapLocations and GetMapLocationIcon then
        local totalLoc = GetNumMapLocations() or 0
        for locIdx = 1, totalLoc do
            local icon, lx, ly = GetMapLocationIcon(locIdx)
            if lx and ly and lx > 0 and ly > 0 then
                local locName = GetMapLocationName and CleanEsoStr(GetMapLocationName(locIdx) or "") or ""
                local lowerLoc = string.lower(locName)
                if icon == FENCE_PIN_ICON or icon == THIEVES_PIN_ICON
                    or string.find(lowerLoc, "outlaws refuge", 1, true)
                    or string.find(lowerLoc, "thieves den", 1, true)
                then
                    table.insert(cache.refugePins, { name = locName, x = lx, y = ly })
                end
                local isKiosk = (icon == KIOSK_PIN_ICON)
                if GetNumMapLocationTooltipLines and GetMapLocationTooltipLineInfo and IsMapLocationTooltipLineVisible then
                    local numLines = GetNumMapLocationTooltipLines(locIdx) or 0
                    for lineIdx = 1, numLines do
                        if IsMapLocationTooltipLineVisible(locIdx, lineIdx) then
                            local tipIcon, tipText = GetMapLocationTooltipLineInfo(locIdx, lineIdx)
                            if tipIcon == KIOSK_TIP_ICON then
                                isKiosk = true
                                local cleanTrader = SanitizeMapPinTooltipName(tipText)
                                local res = (cleanTrader ~= "" and self.ResolveCanonicalKiosk) and self:ResolveCanonicalKiosk(cleanTrader) or nil
                                local keyName = (res and res.matchedDirectory and res.trader) or cleanTrader
                                if keyName ~= "" then
                                    cache.kioskByTrader[string.lower(keyName)] = { trader = keyName, x = lx, y = ly }
                                end
                            end
                        end
                    end
                end
                if isKiosk then
                    table.insert(cache.genericKioskPins, { name = locName, x = lx, y = ly })
                end
            end
        end
    end
    self._wayfinderMapPinCache = cache
    return cache
end

IsPlayerInsideTargetZoneOrRefuge = function(self, hub, curZoneId)
    if not hub then return false, false end
    local curMapId = GetCurrentMapId and GetCurrentMapId() or 0
    local hubKey = hub.hubKey or ((hub.zone or "") .. "|" .. (hub.city or ""))
    local zc = self._navZoneMatchCache
    if zc
        and (curZoneId ~= 0 or curMapId ~= 0)
        and zc.zoneId == curZoneId
        and zc.mapId == curMapId
        and zc.hubKey == hubKey
    then
        return zc.inZone, zc.isInsideRefuge
    end

    local mapName = GetMapName and CleanEsoStr(GetMapName() or "") or ""
    local mapMatchesPlayerZone = true
    if GetCurrentMapZoneIndex and GetUnitZoneIndex then
        local mapZIdx = GetCurrentMapZoneIndex()
        local plrZIdx = GetUnitZoneIndex("player")
        if mapZIdx and plrZIdx and mapZIdx > 0 and plrZIdx > 0 and mapZIdx ~= plrZIdx then
            mapMatchesPlayerZone = false
        end
    end
    local mapNorm = mapMatchesPlayerZone and NormKey(mapName) or ""
    local unitZone = GetUnitZone and CleanEsoStr(GetUnitZone("player") or "") or ""
    local unitZoneNorm = NormKey(unitZone)

    local mapContentDungeon = mapMatchesPlayerZone and ((GetMapContentType and MAP_CONTENT_DUNGEON and GetMapContentType() == MAP_CONTENT_DUNGEON) or false) or false
    local isInsideRefuge = mapContentDungeon
        or (mapNorm ~= "" and ((string.find(mapNorm, "refuge", 1, true) ~= nil) or (string.find(mapNorm, "thieves den", 1, true) ~= nil)))
        or (unitZoneNorm ~= "" and ((string.find(unitZoneNorm, "refuge", 1, true) ~= nil) or (string.find(unitZoneNorm, "thieves den", 1, true) ~= nil)))

    local inZone = false
    if curZoneId and curZoneId > 0 then
        for _, cand in ipairs(hub.candidates or {}) do
            local wc = self.GetKioskWorldCoord and self:GetKioskWorldCoord(cand.trader) or nil
            if wc and wc.z == curZoneId then
                inZone = true
                break
            end
        end
    end

    if not inZone then
        local hubBaseCity = string.lower(hub.city or ""):gsub("%s*%-*%s*refuge$", ""):gsub("%s*%-*%s*thieves den$", ""):gsub("^%s+", ""):gsub("%s+$", "")
        local cityNorm = NormKey(hubBaseCity)
        if cityNorm ~= "" and (string.find(mapNorm, cityNorm, 1, true) or string.find(unitZoneNorm, cityNorm, 1, true)) then
            inZone = true
        end
    end

    if not inZone then
        local aliases = self.ZONE_ESO_ALIASES and self.ZONE_ESO_ALIASES[string.upper(hub.zone or "")] or { hub.zone or "" }
        for _, al in ipairs(aliases) do
            local aNorm = NormKey(al)
            if aNorm ~= "" and (mapNorm == aNorm or unitZoneNorm == aNorm or string.find(mapNorm, aNorm, 1, true) or string.find(unitZoneNorm, aNorm, 1, true)) then
                inZone = true
                break
            end
        end
    end

    if curZoneId ~= 0 or curMapId ~= 0 then
        self._navZoneMatchCache = {
            zoneId = curZoneId,
            mapId = curMapId,
            hubKey = hubKey,
            inZone = inZone,
            isInsideRefuge = isInsideRefuge,
        }
    end
    return inZone, isInsideRefuge
end

-- Preallocated scratch tables for zero-GC 20 Hz UpdateWayfinderGPS / ResolveNavTargetForHub ticks
local _navTargetScratch = {}
local _singleCandScratch = { { trader = "" } }
local _gpsLastState = {}
local _gpsTextCache = { dist = nil, target = nil }

local function ResetNavTargetScratch()
    local t = _navTargetScratch
    t.inZone = false
    t.mode = nil
    t.noCoords = false
    t.isRefugeDoor = false
    t.isVacant = false
    t.label = nil
    t.wx = nil
    t.wy = nil
    t.wz = nil
    t.pwx = nil
    t.pwy = nil
    t.pwz = nil
    t.curZoneId = nil
    t.tx = nil
    t.ty = nil
    t.px = nil
    t.py = nil
    return t
end

function FR:ResolveNavTargetForHub(hub, curZoneId, pwx, pwy, pwz)
    if not hub then return nil end
    if curZoneId == nil then
        curZoneId, pwx, pwy, pwz = 0, 0, 0, 0
        if GetUnitRawWorldPosition then
            curZoneId, pwx, pwy, pwz = GetUnitRawWorldPosition("player")
        elseif GetUnitWorldPosition then
            curZoneId, pwx, pwy, pwz = GetUnitWorldPosition("player")
        end
    end
    local px, py = 0, 0
    if GetMapPlayerPosition then
        px, py = GetMapPlayerPosition("player")
    end
    px = tonumber(px) or 0
    py = tonumber(py) or 0

    local out = ResetNavTargetScratch()
    local inZone, isInsideRefuge = IsPlayerInsideTargetZoneOrRefuge(self, hub, curZoneId)
    if not inZone then
        out.inZone = false
        out.label = hub.city or "Off-Zone"
        return out
    end

    local pinCache = RefreshCurrentMapPinCache(self)
    local candidates = hub.candidates
    if (not candidates or #candidates == 0) and hub.trader then
        _singleCandScratch[1].trader = hub.trader
        candidates = _singleCandScratch
    elseif not candidates then
        return out
    end

    -- Priority 1: Outlaw trader while player is still overland -> closest Outlaws Refuge entrance pin
    if hub.isOutlaw and not isInsideRefuge and #(pinCache.refugePins or {}) > 0 then
        local bestPin, bestDist = nil, 999
        for _, pin in ipairs(pinCache.refugePins) do
            local d = ((px - pin.x)^2 + (py - pin.y)^2)^0.5
            if d < bestDist then
                bestDist = d
                bestPin = pin
            end
        end
        if bestPin then
            out.inZone = true
            out.mode = "2d"
            out.isRefugeDoor = true
            out.label = "Refuge Door"
            out.tx = bestPin.x
            out.ty = bestPin.y
            out.px = px
            out.py = py
            return out
        end
    end

    -- Priority 2: Exact learned or baked static 3D world coords in current zone
    if curZoneId and curZoneId > 0 then
        local bestCand, bestWc, bestDistCm = nil, nil, 1e18
        for _, cand in ipairs(candidates) do
            local wc = self.GetKioskWorldCoord and self:GetKioskWorldCoord(cand.trader) or nil
            if wc and wc.z == curZoneId and wc.wx and wc.wz then
                local dx = pwx - wc.wx
                local dz = pwz - wc.wz
                local dy = pwy - (wc.wy or pwy)
                local distSq = dx * dx + dy * dy + dz * dz
                if distSq < bestDistCm then
                    bestDistCm = distSq
                    bestCand = cand
                    bestWc = wc
                end
            end
        end
        if bestCand and bestWc then
            out.inZone = true
            out.mode = "3d"
            out.label = bestCand.trader
            out.isVacant = bestCand.isConfirmedOpen == true
            out.wx = bestWc.wx
            out.wy = bestWc.wy or pwy
            out.wz = bestWc.wz
            out.coordQuality = bestWc.q or "interact"
            out.pwx = pwx
            out.pwy = pwy
            out.pwz = pwz
            out.curZoneId = curZoneId
            return out
        end
    end

    -- Priority 3: Native ESO map pins for specific candidate trader(s)
    if pinCache.kioskByTrader then
        local bestCand, bestPin, bestDist = nil, nil, 999
        for _, cand in ipairs(candidates) do
            local pin = pinCache.kioskByTrader[string.lower(cand.trader or "")]
            if pin then
                local d = ((px - pin.x)^2 + (py - pin.y)^2)^0.5
                if d < bestDist then
                    bestDist = d
                    bestCand = cand
                    bestPin = pin
                end
            end
        end
        if bestPin then
            out.inZone = true
            out.mode = "2d"
            out.label = (bestCand and bestCand.trader) or bestPin.trader
            out.isVacant = bestCand and bestCand.isConfirmedOpen == true
            out.tx = bestPin.x
            out.ty = bestPin.y
            out.px = px
            out.py = py
            return out
        end
    end

    -- Priority 4: SavedVars / Static / Server KioskCoords 2D map coordinates (strictly mapId-guarded)
    local localKiosks = (self.savedVars and self.savedVars.kiosks) or {}
    local serverCoords = self.KioskCoords or {}
    local curMapId = GetCurrentMapId and GetCurrentMapId() or 0
    local bestCand, bestX, bestY, bestDist = nil, nil, nil, 999
    for _, cand in ipairs(candidates) do
        local wc = self.GetKioskWorldCoord and self:GetKioskWorldCoord(cand.trader) or nil
        local sx, sy = 0, 0
        local allowSaved = true
        local wcMapId = wc and tonumber(wc.mapId) or 0
        if wc and wc.mx and wc.mx > 0 and wc.my and wc.my > 0 then
            if curMapId > 0 and wcMapId > 0 and wcMapId == curMapId then
                sx, sy = wc.mx, wc.my
            elseif curMapId == 0 and wcMapId == 0 then
                sx, sy = wc.mx, wc.my
            else
                -- Stall belongs to a different mapId (city sub-map vs overland) — block mismatched 2D fallback
                allowSaved = false
            end
        else
            local lk = localKiosks[cand.trader]
            local sc = serverCoords[cand.trader]
            sx = tonumber((lk and lk.x) or (sc and sc.x)) or 0
            sy = tonumber((lk and lk.y) or (sc and sc.y)) or 0
            if hub.isOutlaw and not isInsideRefuge then
                allowSaved = false
            end
        end
        if allowSaved and sx > 0 and sx <= 1 and sy > 0 and sy <= 1 then
            local d = ((px - sx)^2 + (py - sy)^2)^0.5
            if d < bestDist then
                bestDist = d
                bestCand = cand
                bestX = sx
                bestY = sy
            end
        end
    end
    if bestX and bestY then
        out.inZone = true
        out.mode = "2d"
        out.label = (bestCand and bestCand.trader) or hub.city
        out.isVacant = bestCand and bestCand.isConfirmedOpen == true
        out.tx = bestX
        out.ty = bestY
        out.px = px
        out.py = py
        return out
    end

    -- Priority 5: Generic guild kiosk pin on current map (only when not looking for a distant overland stall)
    if #(pinCache.genericKioskPins or {}) > 0 and (not hub.isOutlaw or isInsideRefuge) then
        local bestPin, bestDist = nil, 999
        for _, pin in ipairs(pinCache.genericKioskPins) do
            local d = ((px - pin.x)^2 + (py - pin.y)^2)^0.5
            if d < bestDist then
                bestDist = d
                bestPin = pin
            end
        end
        if bestPin then
            out.inZone = true
            out.mode = "2d"
            out.label = (hub.city or "Town") .. " Stalls"
            out.tx = bestPin.x
            out.ty = bestPin.y
            out.px = px
            out.py = py
            return out
        end
    end

    out.inZone = true
    out.noCoords = true
    out.label = "Walk / Open Map"
    return out
end

function FR:CreateWayfinder3DNav()
    if self._wayfinder3dNav or not WINDOW_MANAGER then return end
    local ok, container = pcall(function()
        local root = WINDOW_MANAGER:CreateTopLevelWindow("FissalRelay_Wayfinder3DNav")
        root:SetDimensions(1, 1)
        root:SetAnchor(TOPLEFT, GuiRoot, TOPLEFT, 0, 0)
        root:SetMouseEnabled(false)
        root:SetHidden(true)

        -- Multi-chevron glowing 3D breadcrumb trail (5 pulsing floor chevrons)
        local chevrons = {}
        for i = 1, TRAIL_CHEVRON_COUNT do
            local ch = WINDOW_MANAGER:CreateControl("$(parent)_Chevron" .. i, root, CT_TEXTURE)
            ch:Create3DRenderSpace()
            ch:SetTexture("EsoUI/Art/MapPins/UI-WorldMapPlayerPip.dds")
            local dim = TRAIL_SCALE_M[i] or 0.65
            ch:Set3DLocalDimensions(dim, dim)
            ch:Set3DRenderSpaceUsesDepthBuffer(false)
            ch:SetHidden(true)
            chevrons[i] = ch
        end

        -- Overhead pulsing accent halo behind World Trader Pin
        local beacon = WINDOW_MANAGER:CreateControl("$(parent)_Beacon", root, CT_TEXTURE)
        beacon:Create3DRenderSpace()
        beacon:SetTexture("EsoUI/Art/Compass/compass_waypoint.dds")
        beacon:Set3DLocalDimensions(1.25, 1.25)
        beacon:Set3DRenderSpaceUsesDepthBuffer(false)
        beacon:SetHidden(true)

        -- Persistent 3D Overhead Guild Kiosk Emblem Pin at (trader.wx, trader.wy + 280, trader.wz)
        local pinEmblem = WINDOW_MANAGER:CreateControl("$(parent)_PinEmblem", root, CT_TEXTURE)
        pinEmblem:Create3DRenderSpace()
        pinEmblem:SetTexture(KIOSK_PIN_ICON)
        pinEmblem:Set3DLocalDimensions(1.10, 1.10)
        pinEmblem:Set3DRenderSpaceUsesDepthBuffer(false)
        pinEmblem:SetHidden(true)

        -- Vertical Light Pillar (soft outer sheath + crisp inner core rising 2.8m from ground to emblem)
        local pillarGlow = WINDOW_MANAGER:CreateControl("$(parent)_PillarGlow", root, CT_TEXTURE)
        pillarGlow:Create3DRenderSpace()
        pillarGlow:Set3DLocalDimensions(0.36, 2.75)
        pillarGlow:Set3DRenderSpaceUsesDepthBuffer(false)
        pillarGlow:SetHidden(true)

        local pillarCore = WINDOW_MANAGER:CreateControl("$(parent)_PillarCore", root, CT_TEXTURE)
        pillarCore:Create3DRenderSpace()
        pillarCore:Set3DLocalDimensions(0.12, 2.75)
        pillarCore:Set3DRenderSpaceUsesDepthBuffer(false)
        pillarCore:SetHidden(true)

        -- Ground halo ring beneath target trader
        local halo = WINDOW_MANAGER:CreateControl("$(parent)_Halo", root, CT_TEXTURE)
        halo:Create3DRenderSpace()
        halo:SetTexture("/esoui/art/mappins/maprallypoint.dds")
        halo:Set3DLocalDimensions(1.65, 1.65)
        halo:Set3DRenderSpaceUsesDepthBuffer(false)
        halo:SetHidden(true)

        root.chevrons = chevrons
        root.beacon = beacon
        root.pinEmblem = pinEmblem
        root.pillarGlow = pillarGlow
        root.pillarCore = pillarCore
        root.halo = halo

        if ZO_SimpleSceneFragment then
            local frag = ZO_SimpleSceneFragment:New(root)
            if frag.SetConditional then
                frag:SetConditional(function()
                    return not (self._inCombatHudHidden == true)
                end)
            end
            self._wayfinder3dFragment = frag
            if HUD_SCENE then HUD_SCENE:AddFragment(frag) end
            if HUD_UI_SCENE then HUD_UI_SCENE:AddFragment(frag) end
        end
        return root
    end)
    if ok then
        self._wayfinder3dNav = container
    end
end

function FR:HideWayfinder3DNav()
    local nav = self._wayfinder3dNav
    if nav then
        if nav.chevrons then
            for i = 1, #nav.chevrons do
                nav.chevrons[i]:SetHidden(true)
            end
        end
        if nav.beacon then nav.beacon:SetHidden(true) end
        if nav.pinEmblem then nav.pinEmblem:SetHidden(true) end
        if nav.pillarGlow then nav.pillarGlow:SetHidden(true) end
        if nav.pillarCore then nav.pillarCore:SetHidden(true) end
        if nav.halo then nav.halo:SetHidden(true) end
        nav:SetHidden(true)
    end
end
FR.HideSpeedrun3DNav = FR.HideWayfinder3DNav

function FR:GetActiveWayfinderHub()
    local mode = self.wayfinderMode or "speedrun"
    if mode == "bidtrail" and self.GetDisplayBidTrailHub then
        return self:GetDisplayBidTrailHub()
    elseif mode == "zonenav" then
        return self.zoneNavTarget, (self.zoneNavTarget ~= nil)
    end
    if self.GetDisplaySpeedrunHub then
        return self:GetDisplaySpeedrunHub()
    end
    return nil, false
end

local function GetModeTrailPalette(mode, absRel, isVacant, isArrived)
    if isArrived then
        return 0.25, 1.00, 0.55 -- Bright arrival emerald
    end
    if isVacant then
        return 0.30, 1.00, 0.55
    end
    if mode == "bidtrail" then
        if absRel < 0.35 then
            return 1.00, 0.84, 0.22 -- Aligned Royal Redfur Gold
        elseif absRel > 1.85 then
            return 1.00, 0.32, 0.22 -- Off-heading Masser Crimson
        end
        return 1.00, 0.58, 0.18 -- Warm Ember-Gold
    elseif mode == "zonenav" then
        if absRel < 0.35 then
            return 0.25, 1.00, 0.72 -- Aligned Secunda Mint-Cyan
        elseif absRel > 1.85 then
            return 1.00, 0.45, 0.25 -- Behind player
        end
        return 0.00, 0.90, 0.95 -- Arcane Cyan
    else
        if absRel < 0.35 then
            return 0.25, 1.00, 0.55
        elseif absRel > 1.85 then
            return 1.00, 0.40, 0.25
        end
        return 1.00, 0.82, 0.20
    end
end

function FR:UpdateWayfinderGPS()
    local hud = self.hud or self.speedrunHud
    local mode = self.wayfinderMode or "status"
    local inCombat = (self._inCombatHudHidden == true) or ((IsUnitInCombat and IsUnitInCombat("player")) == true)
    if mode == "status" or inCombat or not hud or hud:IsHidden() then
        self._wayfinderGpsLastState = nil
        self._zoneNavArrivedSinceMs = nil
        _gpsTextCache.dist = nil
        _gpsTextCache.target = nil
        self:HideWayfinder3DNav()
        return
    end

    local hub = self:GetActiveWayfinderHub()
    local curZoneId, pwx, pwy, pwz = 0, 0, 0, 0
    if GetUnitRawWorldPosition then
        curZoneId, pwx, pwy, pwz = GetUnitRawWorldPosition("player")
    elseif GetUnitWorldPosition then
        curZoneId, pwx, pwy, pwz = GetUnitWorldPosition("player")
    end
    curZoneId = curZoneId or 0
    pwx, pwy, pwz = pwx or 0, pwy or 0, pwz or 0
    local curMapId = GetCurrentMapId and GetCurrentMapId() or 0
    local nx, ny = 0, 0
    if GetMapPlayerPosition then
        nx, ny = GetMapPlayerPosition("player")
    end
    nx = tonumber(nx) or 0
    ny = tonumber(ny) or 0
    local playerHeading = GetPlayerCameraHeading and GetPlayerCameraHeading() or 0
    local isMapShowing = (SCENE_MANAGER and SCENE_MANAGER.IsShowing
        and (SCENE_MANAGER:IsShowing("worldMap") or SCENE_MANAGER:IsShowing("gamepad_worldMap"))) == true
    local use3d = (not self.savedVars or not self.savedVars.settings or self.savedVars.settings.speedrun3dNav ~= false)
    local isDead = (IsUnitDead and IsUnitDead("player")) == true
    local hasHub = (hub ~= nil)
    local hubRawKey = (hasHub and (hub.key or hub.hubKey)) or ""
    local hubTrader = (hasHub and hub.trader) or ""
    local hubCity = (hasHub and hub.city) or ""
    local candHead = (hasHub and hub.candidates and hub.candidates[1] and hub.candidates[1].trader) or ""
    local candCnt = (hasHub and hub.candidates and #hub.candidates) or 0

    local prev = self._wayfinderGpsLastState
    if prev
        and self._zoneNavArrivedSinceMs == nil
        and prev.mode == mode
        and prev.hasHub == hasHub
        and prev.hubRawKey == hubRawKey
        and prev.hubTrader == hubTrader
        and prev.hubCity == hubCity
        and prev.candHead == candHead
        and prev.candCnt == candCnt
        and prev.zoneId == curZoneId
        and prev.mapId == curMapId
        and prev.isMapShowing == isMapShowing
        and prev.use3d == use3d
        and prev.isDead == isDead
    then
        local dHeading = math.abs(playerHeading - prev.heading)
        if dHeading > math.pi then
            dHeading = math.abs(dHeading - (2 * math.pi))
        end
        if math.abs(nx - prev.nx) < 0.00005
            and math.abs(ny - prev.ny) < 0.00005
            and math.abs(pwy - prev.pwy) < 25
            and dHeading < 0.005
        then
            return
        end
    end
    local st = _gpsLastState
    st.mode = mode
    st.hasHub = hasHub
    st.hubRawKey = hubRawKey
    st.hubTrader = hubTrader
    st.hubCity = hubCity
    st.candHead = candHead
    st.candCnt = candCnt
    st.zoneId = curZoneId
    st.mapId = curMapId
    st.nx = nx
    st.ny = ny
    st.pwy = pwy
    st.heading = playerHeading
    st.isMapShowing = isMapShowing
    st.use3d = use3d
    st.isDead = isDead
    self._wayfinderGpsLastState = st

    local target = self:ResolveNavTargetForHub(hub, curZoneId, pwx, pwy, pwz)

    if not hub or not target or not target.inZone or target.noCoords then
        self._zoneNavArrivedSinceMs = nil
        if hud.gpsArrow then
            hud.gpsArrow:SetTextureRotation(0, 0.5, 0.5)
            hud.gpsArrow:SetColor(0.35, 0.38, 0.44, 0.45)
        end
        if hud.gpsDistLbl then
            local noCoordTxt = (target and target.noCoords) and "NO COORD" or "--"
            if _gpsTextCache.dist ~= noCoordTxt then
                _gpsTextCache.dist = noCoordTxt
                hud.gpsDistLbl:SetText(noCoordTxt)
            end
            hud.gpsDistLbl:SetColor(0.65, 0.68, 0.74, 1)
        end
        if hud.gpsTargetLbl then
            local noTargetTxt = (not hub and (mode == "zonenav" and "Pick One" or "Complete"))
                or (target and target.inZone and "Walk/Map" or "Off-Zone")
            if _gpsTextCache.target ~= noTargetTxt then
                _gpsTextCache.target = noTargetTxt
                hud.gpsTargetLbl:SetText(noTargetTxt)
            end
        end
        self:HideWayfinder3DNav()
        return
    end

    local worldAngle, relAngle = 0, 0
    local distText = "--"
    local distMeters = nil
    local directDistMeters = nil
    local isArrived = false
    local activePolyline = nil
    local corridorMeta = nil

    if target.mode == "3d" then
        local pwx = target.pwx or 0
        local pwy = target.pwy or 0
        local pwz = target.pwz or 0
        local dxDirect = pwx - (target.wx or 0)
        local dzDirect = pwz - (target.wz or 0)
        local dy = (target.wy or pwy) - pwy
        directDistMeters = ((dxDirect * dxDirect + dzDirect * dzDirect) ^ 0.5) / 100
        distMeters = directDistMeters

        if self.BuildActiveNavPolyline then
            activePolyline, corridorMeta = self:BuildActiveNavPolyline(hub, target, pwx, pwy, pwz)
        end
        if corridorMeta and corridorMeta.pathLengthM then
            distMeters = corridorMeta.pathLengthM
        end

        local vertM = math.floor(math.abs(dy) / 100 + 0.5)
        local vertTag = ""
        if vertM >= 2 then
            vertTag = (dy > 0) and string.format(" ^%dm", vertM) or string.format(" v%dm", vertM)
        end
        isArrived = (directDistMeters <= ARRIVAL_DIST_M and vertM <= 3)
        distText = isArrived and "HERE!" or string.format("%dm%s", math.floor(distMeters + 0.5), vertTag)

        -- Steer HUD compass arrow toward immediate look-ahead corridor node (poly[2]) around walls/bridges!
        local steerWx = (activePolyline and activePolyline[2] and activePolyline[2][1]) or (target.wx or 0)
        local steerWz = (activePolyline and activePolyline[2] and activePolyline[2][3]) or (target.wz or 0)
        worldAngle, relAngle = self:ComputeSpeedrunBearing(pwx - steerWx, pwz - steerWz, playerHeading)
    else
        local dx = (target.px or 0) - (target.tx or 0)
        local dy = (target.py or 0) - (target.ty or 0)
        local distPct = ((dx * dx + dy * dy) ^ 0.5) * 100
        isArrived = (distPct <= 0.35)
        distText = isArrived and "NEAR!" or string.format("%.1f%%", distPct)
        worldAngle, relAngle = self:ComputeSpeedrunBearing(dx, dy, playerHeading)
    end

    -- Soft arrival chime + optional dwell-guarded Auto-Clear for confirmed accurate 3D Zone Nav targets
    if mode == "zonenav" and self.zoneNavTarget ~= nil then
        local autoClear = (self.savedVars and self.savedVars.settings and self.savedVars.settings.navAutoClearOnArrival == true)
        local isConfirmedAccurate = (target.mode == "3d") and (not target.isRefugeDoor) and (target.coordQuality ~= "reticle")
        local vertCheckM = (target.mode == "3d") and (math.abs((target.wy or pwy) - pwy) / 100) or 999
        local isFullyApproached = isConfirmedAccurate and directDistMeters and (directDistMeters <= 3.8) and (vertCheckM <= 2.0)

        if isArrived and not self._zoneNavArrivedNotified then
            self._zoneNavArrivedNotified = true
            if self.PlayFissalSound then
                self:PlayFissalSound(SOUNDS and SOUNDS.POSITIVE_CLICK)
            end
        end

        if autoClear and isFullyApproached then
            local nowMs = GetGameTimeMilliseconds and GetGameTimeMilliseconds() or 0
            local sinceMs = self._zoneNavArrivedSinceMs
            if not sinceMs or nowMs < sinceMs then
                self._zoneNavArrivedSinceMs = nowMs
            elseif (nowMs - sinceMs) >= 800 and not (self._navRecorder and self._navRecorder.active) then
                local arrivedLabel = self.zoneNavTarget.trader or self.zoneNavTarget.city or "Trader"
                self._zoneNavArrivedSinceMs = nil
                self:SetZoneNavTarget(nil)
                self.PrintChat(string.format("OK |c59E08AArrived at %s|r - Waypoint auto-cleared.", arrivedLabel))
                return
            end
        else
            self._zoneNavArrivedSinceMs = nil
        end
    else
        self._zoneNavArrivedSinceMs = nil
    end

    local absRel = math.abs(relAngle)
    local r, g, b = GetModeTrailPalette(mode, absRel, target.isVacant, isArrived)

    if hud.gpsArrow then
        hud.gpsArrow:SetTextureRotation(-relAngle, 0.5, 0.5)
        hud.gpsArrow:SetColor(r, g, b, 1.0)
    end
    if hud.gpsDistLbl then
        if _gpsTextCache.dist ~= distText then
            _gpsTextCache.dist = distText
            hud.gpsDistLbl:SetText(distText)
        end
        hud.gpsDistLbl:SetColor(r, g, b, 1.0)
    end
    if hud.gpsTargetLbl then
        local prefix = target.isRefugeDoor and "> " or (corridorMeta and "~" or "")
        local tText = prefix .. TruncateLabel(target.label, 11)
        if _gpsTextCache.target ~= tText then
            _gpsTextCache.target = tText
            hud.gpsTargetLbl:SetText(tText)
        end
    end

    if not use3d or isMapShowing or isDead or not WorldPositionToGuiRender3DPosition then
        self:HideWayfinder3DNav()
        return
    end

    self:CreateWayfinder3DNav()
    local nav = self._wayfinder3dNav
    if not nav then return end

    local pX, pY, pZ = WorldPositionToGuiRender3DPosition(pwx, pwy, pwz)
    if not (pX and pY and pZ) then
        self:HideWayfinder3DNav()
        return
    end

    nav:SetHidden(false)
    local tSec = (GetGameTimeMilliseconds and (GetGameTimeMilliseconds() / 1000)) or 0
    local sinA = math.sin(worldAngle)
    local cosA = math.cos(worldAngle)

    -- 1. Multi-Segment Look-Ahead Polyline Chevron Steering (curves around walls, bridges & stairs in 3D!)
    if nav.chevrons then
        local maxSpanM = distMeters and math.max(0, distMeters - 1.5) or 12.0
        local usePolyline = (target.mode == "3d") and activePolyline and (#activePolyline >= 2) and (self.SampleNavPolylineAtDistance ~= nil)
        for i = 1, #nav.chevrons do
            local ch = nav.chevrons[i]
            local stepM = TRAIL_SPACING_M[i] or (i * 2.0)
            if not isArrived and stepM <= maxSpanM then
                -- Flowing travelling wave pulse: brightest wave sweeps 1 -> 5 every ~1.25s
                local phase = (tSec * 4.2) - (i * 0.85)
                local pulse = 0.5 + 0.5 * math.sin(phase)
                local baseAlpha = math.max(0.28, 0.92 - ((i - 1) * 0.13))
                local alpha = math.min(1.0, baseAlpha * (0.68 + 0.38 * pulse))
                local hoverY = 0.30 + (0.08 * pulse) + ((i - 1) * 0.03)
                local scale = (TRAIL_SCALE_M[i] or 0.65) * (0.94 + 0.10 * pulse)

                local placed = false
                if usePolyline then
                    local cwx, cwy, cwz, segAngle = self:SampleNavPolylineAtDistance(activePolyline, stepM * 100)
                    if cwx and cwy and cwz and segAngle then
                        local cX, cY, cZ = WorldPositionToGuiRender3DPosition(cwx, cwy, cwz)
                        if cX and cY and cZ then
                            ch:Set3DLocalDimensions(scale, scale)
                            ch:Set3DRenderSpaceOrigin(cX, cY + hoverY, cZ)
                            ch:Set3DRenderSpaceOrientation(-math.pi * 0.44, segAngle, 0)
                            ch:SetColor(r, g, b, alpha)
                            ch:SetHidden(false)
                            placed = true
                        end
                    end
                end
                if not placed then
                    ch:Set3DLocalDimensions(scale, scale)
                    ch:Set3DRenderSpaceOrigin(
                        pX - sinA * stepM,
                        pY + hoverY,
                        pZ - cosA * stepM
                    )
                    ch:Set3DRenderSpaceOrientation(-math.pi * 0.44, worldAngle, 0)
                    ch:SetColor(r, g, b, alpha)
                    ch:SetHidden(false)
                end
            else
                ch:SetHidden(true)
            end
        end
    end

    -- 2. Persistent 3D Overhead World Trader Pin + Vertical Light Pillar at (trader.wx, trader.wy + 280, trader.wz)
    -- Color coding: Emerald Green (Vacant), Royal Gold (Bid Target), Arcane Cyan (Zone Nav), Amber-Gold (Recon)
    if target.mode == "3d" and directDistMeters then
        local baseWy = target.wy or pwy or 0
        local tX, tY, tZ = WorldPositionToGuiRender3DPosition(target.wx, baseWy, target.wz)
        local pinX, pinY, pinZ = WorldPositionToGuiRender3DPosition(target.wx, baseWy + 280, target.wz)
        if tX and tY and tZ and pinX and pinY and pinZ then
            local pr, pg, pb
            if target.isVacant then
                pr, pg, pb = 0.22, 1.00, 0.52 -- Emerald Green: Vacant stall
            elseif mode == "bidtrail" then
                pr, pg, pb = 1.00, 0.82, 0.18 -- Royal Gold: Planned Bid Target
            elseif mode == "zonenav" then
                pr, pg, pb = 0.05, 0.95, 0.98 -- Arcane Cyan: Zone Nav target
            else
                pr, pg, pb = 1.00, 0.78, 0.24 -- Warm Amber-Gold: Unscouted Recon
            end

            local bob = 0.18 * math.sin(tSec * 3.2)
            -- Distance-scaled sizing: crisp and legible from 150m on hub arrival, compact up close
            local distClamped = math.max(2.0, math.min(180.0, directDistMeters))
            local pinScale = math.max(0.90, math.min(2.85, 0.82 + distClamped * 0.015))
            local closeFade = (directDistMeters < 2.4) and math.max(0.18, (directDistMeters - 1.0) / 1.4) or 1.0

            -- Glowing Vertical Light Pillar from stall base (wy) up to emblem (wy + 280)
            local pillarHeight = math.max(2.65, math.min(7.5, 2.75 + math.max(0, distClamped - 25) * 0.032))
            local pillarCenterY = tY + (pillarHeight * 0.5)
            local coreW = math.max(0.10, math.min(0.42, 0.09 + distClamped * 0.0022))
            local glowW = coreW * 2.8
            local pillarPulse = 0.82 + 0.18 * math.sin(tSec * 3.8)

            if nav.pillarGlow then
                nav.pillarGlow:Set3DLocalDimensions(glowW, pillarHeight)
                nav.pillarGlow:Set3DRenderSpaceOrigin(tX, pillarCenterY, tZ)
                nav.pillarGlow:Set3DRenderSpaceOrientation(0, playerHeading, 0)
                nav.pillarGlow:SetColor(pr, pg, pb, 0.20 * pillarPulse * closeFade)
                nav.pillarGlow:SetHidden(directDistMeters < 1.6)
            end
            if nav.pillarCore then
                nav.pillarCore:Set3DLocalDimensions(coreW, pillarHeight)
                nav.pillarCore:Set3DRenderSpaceOrigin(tX, pillarCenterY, tZ)
                nav.pillarCore:Set3DRenderSpaceOrientation(0, playerHeading, 0)
                nav.pillarCore:SetColor(pr, pg, pb, 0.58 * pillarPulse * closeFade)
                nav.pillarCore:SetHidden(directDistMeters < 1.6)
            end

            -- Overhead pulsing diamond backing + crisp Guild Kiosk emblem at (wx, wy + 280, wz)
            local emblemY = math.max(pinY, tY + pillarHeight) + bob
            if nav.beacon then
                local bScale = pinScale * 1.18
                nav.beacon:Set3DLocalDimensions(bScale, bScale)
                nav.beacon:Set3DRenderSpaceOrigin(pinX, emblemY, pinZ)
                nav.beacon:Set3DRenderSpaceOrientation(0, playerHeading, 0)
                nav.beacon:SetColor(pr, pg, pb, 0.52 * pillarPulse * closeFade)
                nav.beacon:SetHidden(false)
            end
            if nav.pinEmblem then
                nav.pinEmblem:Set3DLocalDimensions(pinScale, pinScale)
                nav.pinEmblem:Set3DRenderSpaceOrigin(pinX, emblemY, pinZ)
                nav.pinEmblem:Set3DRenderSpaceOrientation(0, playerHeading, 0)
                nav.pinEmblem:SetColor(
                    math.min(1.0, pr + 0.18),
                    math.min(1.0, pg + 0.18),
                    math.min(1.0, pb + 0.18),
                    0.98 * closeFade
                )
                nav.pinEmblem:SetHidden(false)
            end

            -- Ground halo ring beneath target trader
            if nav.halo then
                if directDistMeters <= 60 then
                    local hScale = 1.50 + 0.18 * math.sin(tSec * 3.0)
                    nav.halo:Set3DLocalDimensions(hScale, hScale)
                    nav.halo:Set3DRenderSpaceOrigin(tX, tY + 0.18, tZ)
                    nav.halo:Set3DRenderSpaceOrientation(-math.pi * 0.5, tSec * 0.8, 0)
                    nav.halo:SetColor(pr, pg, pb, 0.65 * closeFade)
                    nav.halo:SetHidden(false)
                else
                    nav.halo:SetHidden(true)
                end
            end
        else
            if nav.beacon then nav.beacon:SetHidden(true) end
            if nav.pinEmblem then nav.pinEmblem:SetHidden(true) end
            if nav.pillarGlow then nav.pillarGlow:SetHidden(true) end
            if nav.pillarCore then nav.pillarCore:SetHidden(true) end
            if nav.halo then nav.halo:SetHidden(true) end
        end
    else
        if nav.beacon then nav.beacon:SetHidden(true) end
        if nav.pinEmblem then nav.pinEmblem:SetHidden(true) end
        if nav.pillarGlow then nav.pillarGlow:SetHidden(true) end
        if nav.pillarCore then nav.pillarCore:SetHidden(true) end
        if nav.halo then nav.halo:SetHidden(true) end
    end
end
FR.UpdateSpeedrunGPS = FR.UpdateWayfinderGPS

--[[ =========================================================================
     UNIFIED FISSAL WAYFINDER HUD (Speedrun | Bid Trail | Zone Nav)
========================================================================= ]]--

local function StyleWayfinderToggleBtn(self, btn, isOn, onColorRgb)
    if not btn or not self.UpdateTactileTheme then return end
    if isOn then
        self:UpdateTactileTheme(btn, {
            normalBg = { onColorRgb[1] * 0.16, onColorRgb[2] * 0.16, onColorRgb[3] * 0.16, 0.95 },
            hoverBg = { onColorRgb[1] * 0.26, onColorRgb[2] * 0.26, onColorRgb[3] * 0.26, 1.0 },
            normalEdge = { onColorRgb[1], onColorRgb[2], onColorRgb[3], 0.95 },
            hoverEdge = { math.min(1, onColorRgb[1] + 0.15), math.min(1, onColorRgb[2] + 0.15), math.min(1, onColorRgb[3] + 0.15), 1.0 },
            normalTextColor = { math.min(1, onColorRgb[1] + 0.25), math.min(1, onColorRgb[2] + 0.25), math.min(1, onColorRgb[3] + 0.25), 1 },
            hoverTextColor = { 1, 1, 1, 1 },
        })
    else
        self:UpdateTactileTheme(btn, {
            normalBg = { 0.06, 0.06, 0.09, 0.88 },
            hoverBg = { 0.11, 0.12, 0.16, 0.95 },
            normalEdge = { 0.28, 0.28, 0.34, 0.65 },
            hoverEdge = { 0.55, 0.55, 0.65, 0.90 },
            normalTextColor = { 0.65, 0.68, 0.72, 1 },
            hoverTextColor = { 1, 1, 1, 1 },
        })
    end
end

function FR:SetWayfinderMode(mode, forceShow)
    if mode ~= "status" and mode ~= "speedrun" and mode ~= "bidtrail" and mode ~= "zonenav" then
        mode = "status"
    end
    local prevMode = self.wayfinderMode or "status"
    if mode ~= "zonenav" then
        self._zoneNavArrivedSinceMs = nil
    end
    if prevMode == "bidtrail" and mode ~= "bidtrail" then
        self._bidNavigatorActive = false
        if self.CancelPendingBidAutoPort then
            self:CancelPendingBidAutoPort(true)
        end
        if not self._inKioskBidWindow and self.HideBidCopilotBanner then
            self:HideBidCopilotBanner()
        end
    end
    if mode == "bidtrail" then
        self._bidNavigatorActive = true
        -- Pause silent background Recon Co-op probes while actively placing weekly bids
        if self.kioskSweepState and self.kioskSweepState.active and self.kioskSweepState.isSilent and self.StopKioskSweep then
            self:StopKioskSweep("paused for Bid Trail")
        end
    elseif mode == "speedrun" then
        self._bidNavigatorActive = false
        if self.CancelPendingBidAutoPort then
            self:CancelPendingBidAutoPort(true)
        end
    end

    self.wayfinderMode = mode
    self._speedrunHudEnabled = (mode ~= "status")

    if self.savedVars and self.savedVars.settings then
        self.savedVars.settings.wayfinderMode = mode
        if mode ~= "status" then
            self.savedVars.settings.lastActiveWayfinderMode = mode
        end
    end

    if self.CreateHUD then self:CreateHUD() end
    local hud = self.hud
    if not hud then return end
    if mode ~= "status" then
        self:BuildUnifiedWayfinderPane(hud)
    end

    if forceShow and self.savedVars and self.savedVars.settings then
        self.savedVars.settings.showHud = true
        self.savedVars.settings.showHudConfigured = true
        self.savedVars.settings.hudCollapsed = false
    end

    if self.ApplyHudCollapsedState then
        self:ApplyHudCollapsedState()
    end
    if self.RefreshUnifiedHudFragment then
        self:RefreshUnifiedHudFragment()
    end

    if mode == "status" then
        if self.StopSpeedrunGPSLoop then self:StopSpeedrunGPSLoop() end
        self:HideWayfinder3DNav()
        if self.UpdateHUD then self:UpdateHUD() end
    else
        if mode == "speedrun" and self.EnsureCoopSpeedrunProbe then
            self:EnsureCoopSpeedrunProbe()
        end
        if not hud:IsHidden() then
            self:UpdateWayfinderHUD()
            if not self._inCombatHudHidden and self.StartSpeedrunGPSLoop then
                self:StartSpeedrunGPSLoop()
            end
        end
    end
end

function FR:BuildUnifiedWayfinderPane(hud)
    hud = hud or self.hud
    if not hud or not hud.wayfinderPane or hud._wayfinderBuilt then return end
    hud._wayfinderBuilt = true

    local wm = WINDOW_MANAGER
    local pane = hud.wayfinderPane

    local statusLbl = wm:CreateControl("$(parent)_WFStatus", pane, CT_LABEL)
    statusLbl:SetAnchor(TOPLEFT, pane, TOPLEFT, 10, 2)
    statusLbl:SetAnchor(TOPRIGHT, pane, TOPRIGHT, -10, 2)
    statusLbl:SetMaxLineCount(1)
    statusLbl:SetFont("ZoFontGameSmall")
    statusLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    hud.statusLbl = statusLbl

    local coopLbl = wm:CreateControl("$(parent)_WFCoopStatus", pane, CT_LABEL)
    coopLbl:SetAnchor(TOPLEFT, pane, TOPLEFT, 10, 18)
    coopLbl:SetAnchor(TOPRIGHT, pane, TOPRIGHT, -10, 18)
    coopLbl:SetMaxLineCount(1)
    coopLbl:SetFont("ZoFontGameSmall")
    coopLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    hud.coopLbl = coopLbl

    local stopBox = wm:CreateControl("$(parent)_WFStopBox", pane, CT_BACKDROP)
    stopBox:SetAnchor(TOPLEFT, pane, TOPLEFT, 10, 36)
    stopBox:SetAnchor(BOTTOMRIGHT, pane, BOTTOMRIGHT, -10, -68)
    stopBox:SetCenterColor(0.06, 0.07, 0.10, 0.92)
    stopBox:SetEdgeColor(0.35, 0.28, 0.16, 0.75)
    stopBox:SetEdgeTexture("", 1, 1, 0)
    hud.stopBox = stopBox

    local gpsBox = wm:CreateControl("$(parent)_WFGpsBox", stopBox, CT_BACKDROP)
    gpsBox:SetAnchor(TOPRIGHT, stopBox, TOPRIGHT, -5, 5)
    gpsBox:SetAnchor(BOTTOMRIGHT, stopBox, BOTTOMRIGHT, -5, -5)
    gpsBox:SetWidth(72)
    gpsBox:SetCenterColor(0.03, 0.04, 0.06, 0.85)
    gpsBox:SetEdgeColor(0.22, 0.28, 0.34, 0.70)
    gpsBox:SetEdgeTexture("", 1, 1, 0)
    hud.gpsBox = gpsBox

    local gpsArrow = wm:CreateControl("$(parent)_WFGpsArrow", gpsBox, CT_TEXTURE)
    gpsArrow:SetAnchor(TOP, gpsBox, TOP, 0, 6)
    gpsArrow:SetDimensions(32, 32)
    gpsArrow:SetTexture("EsoUI/Art/MapPins/UI-WorldMapPlayerPip.dds")
    gpsArrow:SetColor(0.35, 0.38, 0.44, 0.5)
    hud.gpsArrow = gpsArrow

    local gpsDistLbl = wm:CreateControl("$(parent)_WFGpsDist", gpsBox, CT_LABEL)
    gpsDistLbl:SetAnchor(TOPLEFT, gpsBox, TOPLEFT, 2, 42)
    gpsDistLbl:SetAnchor(TOPRIGHT, gpsBox, TOPRIGHT, -2, 42)
    gpsDistLbl:SetMaxLineCount(1)
    gpsDistLbl:SetHorizontalAlignment(TEXT_ALIGN_CENTER)
    gpsDistLbl:SetFont("ZoFontGameSmall")
    gpsDistLbl:SetText("--")
    hud.gpsDistLbl = gpsDistLbl

    local gpsTargetLbl = wm:CreateControl("$(parent)_WFGpsTarget", gpsBox, CT_LABEL)
    gpsTargetLbl:SetAnchor(TOPLEFT, gpsDistLbl, BOTTOMLEFT, 0, 1)
    gpsTargetLbl:SetAnchor(TOPRIGHT, gpsDistLbl, BOTTOMRIGHT, 0, 1)
    gpsTargetLbl:SetMaxLineCount(1)
    gpsTargetLbl:SetHorizontalAlignment(TEXT_ALIGN_CENTER)
    gpsTargetLbl:SetFont("ZoFontGameSmall")
    gpsTargetLbl:SetColor(0.75, 0.85, 0.90, 1)
    gpsTargetLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    gpsTargetLbl:SetText("GPS")
    hud.gpsTargetLbl = gpsTargetLbl

    local hubTitle = wm:CreateControl("$(parent)_WFHubTitle", stopBox, CT_LABEL)
    hubTitle:SetAnchor(TOPLEFT, stopBox, TOPLEFT, 7, 5)
    hubTitle:SetAnchor(TOPRIGHT, gpsBox, TOPLEFT, -6, 0)
    hubTitle:SetHeight(19)
    hubTitle:SetMaxLineCount(1)
    hubTitle:SetFont("ZoFontGameBold")
    hubTitle:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    hud.hubTitle = hubTitle

    local stallsLbl = wm:CreateControl("$(parent)_WFStalls", stopBox, CT_LABEL)
    stallsLbl:SetAnchor(TOPLEFT, hubTitle, BOTTOMLEFT, 0, 2)
    stallsLbl:SetAnchor(TOPRIGHT, hubTitle, BOTTOMRIGHT, 0, 2)
    stallsLbl:SetHeight(17)
    stallsLbl:SetMaxLineCount(1)
    stallsLbl:SetFont("ZoFontGameSmall")
    stallsLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    hud.stallsLbl = stallsLbl

    local routeLbl = wm:CreateControl("$(parent)_WFRoute", stopBox, CT_LABEL)
    routeLbl:SetAnchor(TOPLEFT, stallsLbl, BOTTOMLEFT, 0, 2)
    routeLbl:SetAnchor(TOPRIGHT, stallsLbl, BOTTOMRIGHT, 0, 2)
    routeLbl:SetHeight(17)
    routeLbl:SetMaxLineCount(1)
    routeLbl:SetFont("ZoFontGameSmall")
    routeLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    hud.routeLbl = routeLbl

    local hintLbl = wm:CreateControl("$(parent)_WFHint", stopBox, CT_LABEL)
    hintLbl:SetAnchor(TOPLEFT, routeLbl, BOTTOMLEFT, 0, 3)
    hintLbl:SetAnchor(BOTTOMRIGHT, gpsBox, BOTTOMLEFT, -6, -4)
    hintLbl:SetMaxLineCount(2)
    hintLbl:SetFont("ZoFontGameSmall")
    hintLbl:SetColor(0.80, 0.85, 0.90, 1)
    hintLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    hud.hintLbl = hintLbl

    -- Action Row 1 (376px span: 166 + 5 + 104 + 5 + 96)
    local portBtn = wm:CreateControl("$(parent)_WFPortBtn", pane, CT_BUTTON)
    portBtn:SetAnchor(BOTTOMLEFT, pane, BOTTOMLEFT, 10, -36)
    portBtn:SetDimensions(166, 24)
    portBtn:SetFont("ZoFontGameBold")
    portBtn:SetText("Port Next Stop")
    if self.StyleTactileButton then
        self:StyleTactileButton(portBtn, {
            normalBg = { 0.04, 0.16, 0.12, 0.95 },
            hoverBg = { 0.06, 0.24, 0.18, 1.0 },
            normalEdge = { 0.15, 0.85, 0.55, 0.90 },
            hoverEdge = { 0.30, 1.00, 0.70, 1.0 },
            normalTextColor = { 0.35, 1.0, 0.65, 1 },
            hoverTextColor = { 1, 1, 1, 1 },
            tooltipTitle = "Wayfinder Teleport",
            tooltipText = "Left-click: Port to active stop.\nRight-click: Choose alternate port or pin Preferred Port for this city.",
        })
    end
    portBtn:SetHandler("OnClicked", function()
        local m = self.wayfinderMode or "speedrun"
        if m == "bidtrail" and self.PortNextBidTrailStop then
            self:PortNextBidTrailStop()
        elseif m == "zonenav" then
            if self.zoneNavTarget and self.ExecuteHubTeleport then
                self:ExecuteHubTeleport(self.zoneNavTarget)
            else
                self:ShowZoneTradersMenu(portBtn)
            end
        elseif self.PortNextSpeedrunStop then
            self:PortNextSpeedrunStop()
        end
    end)
    portBtn:SetHandler("OnMouseUp", function(ctrl, button, upInside)
        if button == 2 and upInside and ClearMenu and AddMenuItem and ShowMenu then
            local hub = self:GetActiveWayfinderHub()
            if not hub then return end
            ClearMenu()
            local methods = hub.altMethods or {}
            for mIdx = 1, #methods do
                local m = methods[mIdx]
                local costTxt = (m.cost and m.cost > 0) and (" (" .. ZO_LocalizeDecimalNumber(m.cost) .. "g)") or " (Free)"
                AddMenuItem("Port " .. (hub.city or "Hub") .. ": " .. (m.label or m.shortLabel or m.name or "Route") .. costTxt, function()
                    self:ExecuteHubTeleport(hub, m)
                end)
                if hub.hubKey and m.kind ~= "locked" and not m.isPinned and self.PinPreferredHubPort then
                    AddMenuItem("|cFFD700* Pin as Preferred Port for " .. (hub.city or "City") .. ":|r " .. (m.shortLabel or m.name or m.displayName or "Route"), function()
                        self:PinPreferredHubPort(hub.hubKey, m, hub.city)
                    end)
                end
            end
            if #methods == 0 then
                AddMenuItem("|c888888No unlocked teleport available|r", function() end)
            end
            if hub.hubKey and self.savedVars and self.savedVars.preferredHubPorts and self.savedVars.preferredHubPorts[hub.hubKey] and self.ClearPreferredHubPort then
                AddMenuItem("|cAAAAAAx Clear Pinned Port for " .. (hub.city or "City") .. "|r", function()
                    self:ClearPreferredHubPort(hub.hubKey, hub.city)
                end)
            end
            if self.wayfinderMode == "bidtrail" and hub.bidEntry and self.ToggleBidStopPlaced then
                AddMenuItem("Mark Bid Stop Placed / Done", function()
                    self:ToggleBidStopPlaced(hub.bidEntry.key, true)
                end)
            elseif self.wayfinderMode == "zonenav" then
                AddMenuItem("Clear Zone Nav Target", function()
                    self:SetZoneNavTarget(nil)
                end)
            elseif hub.hubKey and self.ToggleHubChecked then
                AddMenuItem("Mark " .. (hub.city or "Stop") .. " Checked / Done", function()
                    self:ToggleHubChecked(hub.hubKey, true)
                end)
            end
            ShowMenu(ctrl)
        end
    end)
    hud.portBtn = portBtn

    local checkBtn = wm:CreateControl("$(parent)_WFCheckBtn", pane, CT_BUTTON)
    checkBtn:SetAnchor(LEFT, portBtn, RIGHT, 5, 0)
    checkBtn:SetDimensions(104, 24)
    checkBtn:SetFont("ZoFontGameSmall")
    checkBtn:SetText("Mark Scouted")
    if self.StyleTactileButton then
        self:StyleTactileButton(checkBtn, {
            normalBg = { 0.14, 0.10, 0.04, 0.92 },
            hoverBg = { 0.22, 0.16, 0.06, 0.98 },
            normalEdge = { 0.85, 0.65, 0.15, 0.85 },
            hoverEdge = { 1.0, 0.85, 0.25, 1.0 },
            normalTextColor = { 1.0, 0.88, 0.40, 1 },
            hoverTextColor = { 1, 1, 1, 1 },
            tooltipTitle = "Complete / Skip Stop",
            tooltipText = "Mark the current stop done/placed, cancel pending auto-port, or pick a Zone Trader.",
        })
    end
    checkBtn:SetHandler("OnClicked", function()
        local m = self.wayfinderMode or "speedrun"
        if m == "bidtrail" then
            if self._bidAutoPortPending and self.CancelPendingBidAutoPort then
                self:CancelPendingBidAutoPort()
                return
            end
            local hub = self:GetActiveWayfinderHub()
            if hub and hub.bidEntry and self.ToggleBidStopPlaced then
                self:ToggleBidStopPlaced(hub.bidEntry.key, true)
            end
        elseif m == "zonenav" then
            self:ShowZoneTradersMenu(checkBtn)
        else
            local cur = self:GetDisplaySpeedrunHub()
            if cur then self:ToggleHubChecked(cur.hubKey, true) end
        end
    end)
    hud.checkBtn = checkBtn

    local sweepBtn = wm:CreateControl("$(parent)_WFSweepBtn", pane, CT_BUTTON)
    sweepBtn:SetAnchor(BOTTOMRIGHT, pane, BOTTOMRIGHT, -10, -36)
    sweepBtn:SetDimensions(96, 24)
    sweepBtn:SetFont("ZoFontGameSmall")
    sweepBtn:SetText("Sweep")
    if self.StyleTactileButton then
        self:StyleTactileButton(sweepBtn, {
            normalBg = { 0.08, 0.08, 0.14, 0.92 },
            hoverBg = { 0.12, 0.16, 0.24, 0.98 },
            normalEdge = { 0.30, 0.60, 0.85, 0.80 },
            hoverEdge = { 0.40, 0.85, 1.00, 1.0 },
            normalTextColor = { 0.75, 0.90, 1.0, 1 },
            hoverTextColor = { 1, 1, 1, 1 },
            tooltipTitle = "Action / Sweep",
            tooltipText = "Start/stop Tamriel Kiosk Sweep (Recon), open Bid Planner (Bid Trail), or clear Zone Nav trail.",
        })
    end
    sweepBtn:SetHandler("OnClicked", function()
        local m = self.wayfinderMode or "speedrun"
        if m == "bidtrail" then
            if self.ToggleConsole and self.SelectConsoleTab then
                self.bidsSubView = "bidplan"
                self:ToggleConsole(true)
                self:SelectConsoleTab(4)
            end
        elseif m == "zonenav" then
            self:SetZoneNavTarget(nil)
        else
            if self.StartKioskSweep then self:StartKioskSweep() end
        end
    end)
    hud.sweepBtn = sweepBtn

    -- Action Row 2 (376px span: 4 buttons in Flip Recon or 3 buttons in Bid Trail / Zone Nav)
    local srModeBtn = wm:CreateControl("$(parent)_WFSrModeBtn", pane, CT_BUTTON)
    srModeBtn:SetAnchor(BOTTOMLEFT, pane, BOTTOMLEFT, 10, -8)
    srModeBtn:SetDimensions(90, 22)
    srModeBtn:SetFont("ZoFontGameSmall")
    srModeBtn:SetText("Scout")
    if self.StyleTactileButton then
        self:StyleTactileButton(srModeBtn, {
            tooltipTitle = "Flip Recon Goal: Scout vs Open Hunt (Post-Flip Only)",
            tooltipText = "SCOUT: Post-flip recon! Logs empty stalls and auto-advances when a hub is fully scouted.\nOPEN HUNT: Post-flip vacant-stall hunting! Pins empty 100g stalls to #1 and pauses Flip Recon shrine auto-port so you can claim them.\n\nDoes NOT affect Weekly Bid Trail.",
        })
    end
    srModeBtn:SetHandler("OnClicked", function()
        if self.ToggleSpeedrunMode then self:ToggleSpeedrunMode() end
    end)
    hud.srModeBtn = srModeBtn

    local autoPortBtn = wm:CreateControl("$(parent)_WFAutoPortBtn", pane, CT_BUTTON)
    autoPortBtn:SetAnchor(LEFT, srModeBtn, RIGHT, 4, 0)
    autoPortBtn:SetDimensions(92, 22)
    autoPortBtn:SetFont("ZoFontGameSmall")
    autoPortBtn:SetText("Shrine: OFF")
    if self.StyleTactileButton then
        self:StyleTactileButton(autoPortBtn, {
            tooltipTitle = "Wayfinder Auto-Port",
            tooltipText = function()
                local m = self.wayfinderMode or "speedrun"
                if m == "bidtrail" then
                    return "Bid Trail Auto-Port (Bid Trail mode only):\n- At any Wayshrine: Free-ports (0g) straight to your next Bid Trail stop.\n- After finishing a city's bids: Starts a smooth 2s auto-port to the next hub (waits if moving)."
                elseif m == "zonenav" then
                    return "Open the Current-Zone Traders quick-navigation menu."
                end
                return "Flip Recon Wayshrine Auto-Port (Flip Recon mode only):\nAutomatically free-ports to the next Flip Recon stop when you interact with any Wayshrine.\nDoes NOT affect Weekly Bid Trail."
            end,
        })
    end
    autoPortBtn:SetHandler("OnClicked", function()
        if not self.savedVars.settings then self.savedVars.settings = {} end
        local m = self.wayfinderMode or "speedrun"
        if m == "bidtrail" then
            local nxt = not (self.savedVars.settings.bidTrailAutoPort ~= false)
            self.savedVars.settings.bidTrailAutoPort = nxt
            if not nxt and self.CancelPendingBidAutoPort then
                self:CancelPendingBidAutoPort(true)
            end
            self.PrintChat("Bid Trail Auto-Port (Wayshrine 0g + Post-Bid): " .. (nxt and "|c59E08AON|r" or "|c888888OFF|r"))
            self:UpdateWayfinderHUD(true)
        elseif m == "zonenav" then
            self:ShowZoneTradersMenu(autoPortBtn)
        else
            local nxt = not (self.savedVars.settings.speedrunAutoPortOnShrine == true)
            self.savedVars.settings.speedrunAutoPortOnShrine = nxt
            self.PrintChat("Flip Recon Shrine Auto-Port: " .. (nxt and "|c59E08AON|r" or "|c888888OFF|r"))
            self:UpdateWayfinderHUD(true)
        end
    end)
    hud.autoPortBtn = autoPortBtn

    local coopBtn = wm:CreateControl("$(parent)_WFCoopBtn", pane, CT_BUTTON)
    coopBtn:SetAnchor(LEFT, autoPortBtn, RIGHT, 4, 0)
    coopBtn:SetDimensions(90, 22)
    coopBtn:SetFont("ZoFontGameSmall")
    coopBtn:SetText("Co-op: ON")
    if self.StyleTactileButton then
        self:StyleTactileButton(coopBtn, {
            tooltipTitle = function()
                local m = self.wayfinderMode or "speedrun"
                if m == "bidtrail" then return "Bid Mode: LIVE vs Dry-Run (0g)" end
                if m == "zonenav" then return "Open Bid Planner" end
                return "Flip Recon Co-op Prober"
            end,
            tooltipText = function()
                local m = self.wayfinderMode or "speedrun"
                if m == "bidtrail" then
                    return "LIVE: Auto-selects the exact planned Guild and fills the exact Gold amount in ESO's native Bid dialog, ready for 1-click Place Bid (E) or [Bid].\nDRY-RUN (0g): Practice mode with zero gold spent."
                elseif m == "zonenav" then
                    return "Open the Fissal Bid Planner tab in the Command Console."
                end
                return "Toggle background Guild ID look-ahead probing during Flip Recon."
            end,
        })
    end
    coopBtn:SetHandler("OnClicked", function()
        if not self.savedVars.settings then self.savedVars.settings = {} end
        local m = self.wayfinderMode or "speedrun"
        if m == "bidtrail" then
            local curDry = (self.savedVars.settings.bidTrailDryRun == true)
            self.savedVars.settings.bidTrailAutoBid = false
            if curDry then
                self.savedVars.settings.bidTrailDryRun = false
                self.PrintChat("Bid Trail: |c59E08ABID MODE LIVE|r (Auto-selects guild & fills gold in ESO's Bid dialog for 1-click submit).")
            else
                self.savedVars.settings.bidTrailDryRun = true
                self.PrintChat("Bid Trail: |c00FFCCDRY-RUN PRACTICE (0g)|r (Zero gold spent; safe trail & auto-port testing).")
            end
            self:UpdateWayfinderHUD(true)
            if self.UpdateBidsUI and self.consoleWindow and not self.consoleWindow:IsHidden() and self.bidsSubView == "bidplan" then
                self:UpdateBidsUI()
            end
        elseif m == "zonenav" then
            if self.ToggleConsole and self.SelectConsoleTab then
                self.bidsSubView = "bidplan"
                self:ToggleConsole(true)
                self:SelectConsoleTab(4)
            end
        else
            local cur = (self.savedVars.settings.speedrunCoopProbe ~= false)
            local nxt = not cur
            self.savedVars.settings.speedrunCoopProbe = nxt
            if nxt then
                self:EnsureCoopSpeedrunProbe()
            elseif self.kioskSweepState and self.kioskSweepState.active and self.kioskSweepState.isSilent and self.StopKioskSweep then
                self:StopKioskSweep("paused by Co-op toggle")
            end
            self:UpdateWayfinderHUD(true)
        end
    end)
    hud.coopBtn = coopBtn

    local nav3dBtn = wm:CreateControl("$(parent)_WFNav3dBtn", pane, CT_BUTTON)
    nav3dBtn:SetAnchor(BOTTOMRIGHT, pane, BOTTOMRIGHT, -10, -8)
    nav3dBtn:SetDimensions(92, 22)
    nav3dBtn:SetFont("ZoFontGameSmall")
    nav3dBtn:SetText("3D: ON")
    if self.StyleTactileButton then
        self:StyleTactileButton(nav3dBtn, {
            tooltipTitle = "In-World 3D Breadcrumb Trail (Nav3D v2)",
            tooltipText = "Toggle the obstacle-aware 3D chevron corridor, overhead World Trader Pin, and vertical light pillar.\nAuto-learns sprint paths from Wayshrines/Houses (type /fr exportnav to export).",
        })
    end
    nav3dBtn:SetHandler("OnClicked", function()
        if not self.savedVars.settings then self.savedVars.settings = {} end
        local cur = (self.savedVars.settings.speedrun3dNav ~= false)
        self.savedVars.settings.speedrun3dNav = not cur
        if not self.savedVars.settings.speedrun3dNav then
            self:HideWayfinder3DNav()
        else
            self:UpdateWayfinderGPS()
        end
        self:UpdateWayfinderHUD(true)
    end)
    hud.nav3dBtn = nav3dBtn
end

function FR:EnsureWayfinderHudExtensions()
    if self.CreateHUD then self:CreateHUD() end
    if self.hud then
        self:BuildUnifiedWayfinderPane(self.hud)
    end
end

function FR:UpdateWayfinderHUD(skipCollect)
    self:EnsureWayfinderHudExtensions()
    local hud = self.hud or self.speedrunHud
    if not hud or hud:IsHidden() then return end

    local mode = self.wayfinderMode or "status"
    local settings = (self.savedVars and self.savedVars.settings) or {}
    if self.UpdateUnifiedModeTabStyles then
        self:UpdateUnifiedModeTabStyles()
    end

    if mode == "status" then
        if self.UpdateHUD then self:UpdateHUD() end
        return
    end

    -- Dynamic 4-button bottom row in Flip Recon (90+4+92+4+90+4+92=376) vs 3-button in Bid Trail / Zone Nav (122+5+122+5+122=376)
    local pane = hud.wayfinderPane or hud
    if mode == "speedrun" then
        local isRecon = (not self.IsSpeedrunReconMode) or self:IsSpeedrunReconMode()
        if hud.srModeBtn then
            hud.srModeBtn:SetHidden(false)
            hud.srModeBtn:SetDimensions(90, 22)
            hud.srModeBtn:SetText(isRecon and "Scout" or "Open Hunt")
            StyleWayfinderToggleBtn(self, hud.srModeBtn, true, isRecon and { 0.15, 0.92, 0.80 } or { 1.00, 0.72, 0.18 })
        end
        if hud.autoPortBtn and hud.srModeBtn then
            hud.autoPortBtn:ClearAnchors()
            hud.autoPortBtn:SetAnchor(LEFT, hud.srModeBtn, RIGHT, 4, 0)
            hud.autoPortBtn:SetDimensions(92, 22)
        end
        if hud.coopBtn and hud.autoPortBtn then
            hud.coopBtn:ClearAnchors()
            hud.coopBtn:SetAnchor(LEFT, hud.autoPortBtn, RIGHT, 4, 0)
            hud.coopBtn:SetDimensions(90, 22)
        end
        if hud.nav3dBtn then
            hud.nav3dBtn:SetDimensions(92, 22)
        end
    else
        if hud.srModeBtn then
            hud.srModeBtn:SetHidden(true)
        end
        if hud.autoPortBtn then
            hud.autoPortBtn:ClearAnchors()
            hud.autoPortBtn:SetAnchor(BOTTOMLEFT, pane, BOTTOMLEFT, 10, -8)
            hud.autoPortBtn:SetDimensions(122, 22)
        end
        if hud.coopBtn and hud.autoPortBtn then
            hud.coopBtn:ClearAnchors()
            hud.coopBtn:SetAnchor(LEFT, hud.autoPortBtn, RIGHT, 5, 0)
            hud.coopBtn:SetDimensions(122, 22)
        end
        if hud.nav3dBtn then
            hud.nav3dBtn:SetDimensions(122, 22)
        end
    end

    -- Always sync 3D Nav toggle button
    if hud.nav3dBtn then
        local on = (settings.speedrun3dNav ~= false)
        hud.nav3dBtn:SetText((mode == "speedrun") and (on and "3D: ON" or "3D: OFF") or (on and "3D Trail: ON" or "3D Trail: OFF"))
        StyleWayfinderToggleBtn(self, hud.nav3dBtn, on, { 0.95, 0.72, 0.20 })
    end

    if mode == "speedrun" then
        if hud.bg then hud.bg:SetEdgeColor(0.85, 0.62, 0.16, 0.95) end
        if self.RenderSpeedrunWayfinderContent then
            self:RenderSpeedrunWayfinderContent(skipCollect)
        end
        return
    end

    if mode == "bidtrail" then
        if hud.bg then hud.bg:SetEdgeColor(0.95, 0.58, 0.14, 0.98) end
        if self.RenderBidTrailWayfinderHUD then
            self:RenderBidTrailWayfinderHUD(hud, skipCollect, StyleWayfinderToggleBtn)
        end
        self:UpdateWayfinderGPS()
        return
    end

    -- mode == "zonenav"
    if hud.bg then hud.bg:SetEdgeColor(0.00, 0.85, 0.90, 0.95) end
    local zUpper, zEntry = self:DetectCurrentCanonicalZone()
    local zName = (zEntry and zEntry.zoneDisplay) or (GetUnitZone and CleanEsoStr(GetUnitZone("player") or "Tamriel")) or "Tamriel"
    local zSummary = (zUpper and self.GetZonePathingSummary) and self:GetZonePathingSummary(zUpper) or nil
    if zEntry then
        local townCnt = #zEntry.townHubs
        local overCnt = #zEntry.overlandHubs
        local outCnt  = #zEntry.outlawHubs
        hud.statusLbl:SetText(string.format("|c00FFCCZone:|r |cFFFFFF%s|r  |  Town: %d | Over: %d | Outlaw: %d",
            zName, townCnt, overCnt, outCnt))
    else
        hud.statusLbl:SetText(string.format("|c00FFCCZone:|r |cFFFFFF%s|r  |  |c888888No Guild Traders|r", zName))
    end
    if self._navRecorder and self._navRecorder.active then
        hud.coopLbl:SetText("|c00FFCC* Recording 3D path...|r  |  Run to any stall (auto-saves on arrival)")
    elseif zSummary then
        hud.coopLbl:SetText(zSummary.summaryText)
    else
        hud.coopLbl:SetText("|c88AACCQuick-Nav:|r No Guild Traders in this zone")
    end

    local tgt = self.zoneNavTarget
    if not tgt then
        hud.stopBox:SetEdgeColor(0.15, 0.45, 0.52, 0.80)
        hud.hubTitle:SetText(zEntry and "|c00FFCCNo Zone Trader Selected|r" or "|cAAAAAANo Guild Traders Here|r")
        hud.stallsLbl:SetText(zEntry
            and ("Click |cFFFFFFPick Trader|r below to pick a trader in " .. zName .. ".")
            or (string.format("|cAAAAAA%s has no Guild Traders.|r Open Bid Planner or travel to a trade zone.", zName)))
        hud.routeLbl:SetText("Supports Town clusters, Overland outposts & Outlaw Refuges.")
        hud.hintLbl:SetText("3D trail starts immediately with optional 1-click Port Closer.")
        hud.portBtn:SetEnabled(true)
        hud.portBtn:SetText("Pick Zone Trader")
        hud.checkBtn:SetText("Pick Trader")
        hud.sweepBtn:SetText("Clear")
        hud.autoPortBtn:SetText("Zone Picker")
        StyleWayfinderToggleBtn(self, hud.autoPortBtn, true, { 0.0, 0.88, 0.92 })
        hud.coopBtn:SetText("Bid Planner")
        StyleWayfinderToggleBtn(self, hud.coopBtn, false, { 0.95, 0.72, 0.20 })
        self:UpdateWayfinderGPS()
        return
    end

    local catTag = (tgt.category == "outlaw" and "|cFF66CC[OUTLAW]|r")
        or (tgt.category == "overland" and "|cFFD700[OVERLAND]|r")
        or "|c00FFCC[TOWN]|r"
    hud.stopBox:SetEdgeColor(0.0, 0.85, 0.90, 0.95)
    hud.hubTitle:SetText(string.format("%s |cFFFFFF%s|r", catTag, tgt.trader or tgt.city or "?"))

    local ownerTxt = tgt.trader and self:LookupTraderCurrentOwner(tgt.trader) or string.format("%d stalls in %s", tgt.totalStalls or 1, tgt.city or "?")
    hud.stallsLbl:SetText(string.format("Hub: |cFFD700%s|r (%s) | %s", tgt.city or "?", tgt.zoneDisplay or tgt.zone or "?", ownerTxt))

    local tp = tgt.teleport or {}
    local canPort = (tp.kind ~= nil and tp.kind ~= "locked")
    local costTag = (tp.cost and tp.cost > 0) and string.format(" |cAAAAAA(%sg)|r", ZO_LocalizeDecimalNumber(tp.cost)) or ""
    local pathStatus = (tgt.hubKey and self.GetHubPathingStatus) and self:GetHubPathingStatus(tgt.hubKey) or nil
    local pathBadge = (pathStatus and pathStatus.shortBadge and pathStatus.shortBadge ~= "") and ("  " .. pathStatus.shortBadge) or ""
    hud.routeLbl:SetText(string.format("Port: %s%s%s", tp.label or "Walk/Ride", costTag, pathBadge))
    if self._navRecorder and self._navRecorder.active then
        hud.hintLbl:SetText("|c00FFCCRecording 3D trail:|r Run to any stall - auto-saves on arrival!")
    elseif pathStatus and pathStatus.state == "needs_path" then
        if canPort then
            hud.hintLbl:SetText(string.format("|cFFAA00Needs Path:|r Click Port -> %s & run to any stall to auto-save", TruncateLabel(tgt.city or "Hub", 12)))
        else
            hud.hintLbl:SetText("|cFFAA00Needs Path:|r Run from Wayshrine to any stall (/fr navlearn) to save")
        end
    else
        hud.hintLbl:SetText(tp.hint or (tgt.isOutlaw and "Follow 3D trail to Refuge entrance, then to trader inside" or "Follow glowing 3D chevrons straight to stall"))
    end

    hud.portBtn:SetEnabled(canPort)
    hud.portBtn:SetText(canPort and string.format("Port -> %s", TruncateLabel(tgt.city or "Hub", 12)) or "Walk / Ride")
    hud.checkBtn:SetText("Pick Trader")
    hud.sweepBtn:SetText("Clear Trail")
    hud.autoPortBtn:SetText("Zone Picker")
    StyleWayfinderToggleBtn(self, hud.autoPortBtn, true, { 0.0, 0.88, 0.92 })
    hud.coopBtn:SetText("Bid Planner")
    StyleWayfinderToggleBtn(self, hud.coopBtn, false, { 0.95, 0.72, 0.20 })
    self:UpdateWayfinderGPS()
end
FR.UpdateSpeedrunHUD = FR.UpdateWayfinderHUD

-- Clear map pin & zone caches on zone/map transitions
local function ClearNavZoneCachesAndRefresh()
    FR._wayfinderMapPinCache = nil
    FR._closestShrineCache = nil
    FR._navZoneMatchCache = nil
    FR._canonZoneCache = nil
    FR._wayfinderGpsLastState = nil
    if FR.wayfinderMode == "zonenav" and FR.hud and not FR.hud:IsHidden() and FR.UpdateWayfinderHUD then
        FR:UpdateWayfinderHUD(true)
    end
end

EVENT_MANAGER:RegisterForEvent("FissalRelay_Nav3DZoneLeave", EVENT_PLAYER_DEACTIVATED, function()
    ClearNavZoneCachesAndRefresh()
    FR:HideWayfinder3DNav()
end)

EVENT_MANAGER:RegisterForEvent("FissalRelay_Nav3DZoneActivated", EVENT_PLAYER_ACTIVATED, function()
    ClearNavZoneCachesAndRefresh()
end)

if EVENT_ZONE_CHANGED then
    EVENT_MANAGER:RegisterForEvent("FissalRelay_Nav3DZoneChanged", EVENT_ZONE_CHANGED, function()
        ClearNavZoneCachesAndRefresh()
    end)
end

if CALLBACK_MANAGER and CALLBACK_MANAGER.RegisterCallback then
    CALLBACK_MANAGER:RegisterCallback("OnWorldMapChanged", function()
        FR._wayfinderMapPinCache = nil
        FR._navZoneMatchCache = nil
        FR._canonZoneCache = nil
        FR._wayfinderGpsLastState = nil
        if FR._speedrunHudEnabled then
            FR:UpdateWayfinderGPS()
        end
    end)
end
