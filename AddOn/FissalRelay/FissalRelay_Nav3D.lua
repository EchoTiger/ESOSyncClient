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

-- Active Wayfinder Mode: "speedrun", "bidtrail", or "zonenav"
FR.wayfinderMode = FR.wayfinderMode or "speedrun"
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
            return "Town • Closest to Wayshrine", true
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
            return "Overland • Near Wayshrine", true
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
                    label = string.format("%s — %s (Outlaw)", t.trader, hub.city)
                elseif t.category == "town" then
                    if isClosest then
                        label = string.format("%s — %s (Closest to Wayshrine)", t.trader, hub.city)
                    else
                        label = string.format("%s — %s (Town)", t.trader, hub.city)
                    end
                else
                    label = string.format("%s — %s (%s)", t.trader, hub.city, tag)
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
    local mapName = GetMapName and CleanEsoStr(GetMapName() or "") or ""
    local parentZoneName = ""
    if curZoneId and curZoneId > 0 and GetParentZoneId and GetZoneNameById then
        local pId = GetParentZoneId(curZoneId) or 0
        if pId > 0 then
            parentZoneName = CleanEsoStr(GetZoneNameById(pId) or "")
        end
    end

    local candidates = { NormKey(unitZone), NormKey(parentZoneName), NormKey(mapName) }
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
                        if aNorm ~= "" and #aNorm >= 4 and (string.find(cand, aNorm, 1, true) or string.find(aNorm, cand, 1, true)) then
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

function FR:SetZoneNavTarget(spec)
    self._wayfinderGpsLastState = nil
    self._navZoneMatchCache = nil
    if not spec then
        self.zoneNavTarget = nil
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
    self:SetWayfinderMode("zonenav", true)

    local catLabel = (navHub.category == "outlaw" and "|cFF66CC[Outlaw]|r")
        or (navHub.category == "overland" and "|cFFD700[Overland]|r")
        or "|c00FFCC[Town]|r"
    self.PrintChat(string.format("3D Trail locked -> %s |cFFFFFF%s|r in %s. Follow the glowing trail (or click Port Closer in Wayfinder HUD).",
        catLabel, navHub.label, navHub.zoneDisplay))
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
        AddMenuItem(string.format("|cFF9900%s|r — No Guild Traders in this Zone", curZoneName), function() end)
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

    AddMenuItem(string.format("|cFF9900=== %s TRADERS ===|r", string.upper(zEntry.zoneDisplay)), function() end)

    -- 1. TOWN TRADERS
    if #zEntry.townHubs > 0 then
        for _, hub in ipairs(zEntry.townHubs) do
            local closest = self:ComputeClosestToWayshrineForHub(hub)
            if #hub.traders == 1 then
                local t = hub.traders[1]
                local owner = self:LookupTraderCurrentOwner(t.trader)
                AddMenuItem(string.format("|c00FFCC[Town]|r %s — %s |c888888(%s)|r", hub.city, t.trader, owner), function()
                    self:SetZoneNavTarget({
                        hubKey = hub.hubKey, zone = zEntry.zone, city = hub.city,
                        trader = t.trader, isOutlaw = false, category = "town", indicator = "Town",
                    })
                end)
            else
                -- Submenu if AddCustomSubMenuItem exists (LibCustomMenu) OR flat clickable cluster + closest stall
                local subEntries = {}
                table.insert(subEntries, {
                    label = string.format("|c59E08A★ Guide to %s Stalls (Nearest of %d)|r", hub.city, #hub.traders),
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
                        label = string.format("%s%s |c888888• %s|r", t.trader, badge, owner),
                        callback = function()
                            self:SetZoneNavTarget({
                                hubKey = hub.hubKey, zone = zEntry.zone, city = hub.city,
                                trader = t.trader, isOutlaw = false, category = "town",
                                indicator = isClosest and "Town • Closest to Wayshrine" or "Town",
                            })
                        end,
                    })
                end

                if AddCustomSubMenuItem then
                    AddCustomSubMenuItem(
                        string.format("|c00FFCC[Town]|r %s (%d Stalls)", hub.city, #hub.traders),
                        subEntries
                    )
                else
                    AddMenuItem(string.format("|c00FFCC[Town]|r %s (%d Stalls — Nearest)", hub.city, #hub.traders), function()
                        self:SetZoneNavTarget({
                            hubKey = hub.hubKey, zone = zEntry.zone, city = hub.city,
                            trader = nil, isOutlaw = false, category = "town", indicator = "Town Cluster",
                        })
                    end)
                    if closest then
                        AddMenuItem(string.format("   ↳ %s |c59E08A(Closest to Wayshrine)|r", closest), function()
                            self:SetZoneNavTarget({
                                hubKey = hub.hubKey, zone = zEntry.zone, city = hub.city,
                                trader = closest, isOutlaw = false, category = "town", indicator = "Town • Closest to Wayshrine",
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
                AddMenuItem(string.format("|cFFD700[Overland]|r %s — %s |c888888(%s)|r", hub.city, t.trader, owner), function()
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
                AddMenuItem(string.format("|cFF66CC[Outlaw]|r %s — %s |c888888(%s)|r", hub.city, t.trader, owner), function()
                    self:SetZoneNavTarget({
                        hubKey = hub.hubKey, zone = zEntry.zone, city = hub.city,
                        trader = t.trader, isOutlaw = true, category = "outlaw", indicator = "Outlaw",
                    })
                end)
            end
        end
    end

    if self.zoneNavTarget then
        AddMenuItem("|cFF5555× Clear Active Zone Trail|r", function()
            self:SetZoneNavTarget(nil)
        end)
    end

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

local function IsPlayerInsideTargetZoneOrRefuge(self, hub, curZoneId)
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
    local mapNorm = NormKey(mapName)
    local unitZone = GetUnitZone and CleanEsoStr(GetUnitZone("player") or "") or ""
    local unitZoneNorm = NormKey(unitZone)

    local mapContentDungeon = (GetMapContentType and MAP_CONTENT_DUNGEON and GetMapContentType() == MAP_CONTENT_DUNGEON) or false
    local isInsideRefuge = mapContentDungeon
        or (string.find(mapNorm, "refuge", 1, true) ~= nil)
        or (string.find(mapNorm, "thieves den", 1, true) ~= nil)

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

function FR:ResolveNavTargetForHub(hub)
    if not hub then return nil end
    local curZoneId, pwx, pwy, pwz = 0, 0, 0, 0
    if GetUnitRawWorldPosition then
        curZoneId, pwx, pwy, pwz = GetUnitRawWorldPosition("player")
    elseif GetUnitWorldPosition then
        curZoneId, pwx, pwy, pwz = GetUnitWorldPosition("player")
    end
    local px, py = 0, 0
    if GetMapPlayerPosition then
        px, py = GetMapPlayerPosition("player")
    end
    px = tonumber(px) or 0
    py = tonumber(py) or 0

    local inZone, isInsideRefuge = IsPlayerInsideTargetZoneOrRefuge(self, hub, curZoneId)
    if not inZone then
        return { inZone = false, label = hub.city or "Off-Zone" }
    end

    local pinCache = RefreshCurrentMapPinCache(self)
    local candidates = hub.candidates or {}
    if #candidates == 0 and hub.trader then
        candidates = { { trader = hub.trader } }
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
            return {
                inZone = true,
                mode = "2d",
                isRefugeDoor = true,
                label = "Refuge Door",
                tx = bestPin.x,
                ty = bestPin.y,
                px = px,
                py = py,
            }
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
            return {
                inZone = true,
                mode = "3d",
                label = bestCand.trader,
                isVacant = bestCand.isConfirmedOpen == true,
                wx = bestWc.wx,
                wy = bestWc.wy or pwy,
                wz = bestWc.wz,
                pwx = pwx,
                pwy = pwy,
                pwz = pwz,
                curZoneId = curZoneId,
            }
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
            return {
                inZone = true,
                mode = "2d",
                label = (bestCand and bestCand.trader) or bestPin.trader,
                isVacant = bestCand and bestCand.isConfirmedOpen == true,
                tx = bestPin.x,
                ty = bestPin.y,
                px = px,
                py = py,
            }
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
        return {
            inZone = true,
            mode = "2d",
            label = (bestCand and bestCand.trader) or hub.city,
            isVacant = bestCand and bestCand.isConfirmedOpen == true,
            tx = bestX,
            ty = bestY,
            px = px,
            py = py,
        }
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
            return {
                inZone = true,
                mode = "2d",
                label = (hub.city or "Town") .. " Stalls",
                tx = bestPin.x,
                ty = bestPin.y,
                px = px,
                py = py,
            }
        end
    end

    return { inZone = true, noCoords = true, label = "Walk / Open Map" }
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

        -- Overhead pulsing target arrival beacon
        local beacon = WINDOW_MANAGER:CreateControl("$(parent)_Beacon", root, CT_TEXTURE)
        beacon:Create3DRenderSpace()
        beacon:SetTexture("EsoUI/Art/Compass/compass_waypoint.dds")
        beacon:Set3DLocalDimensions(1.25, 1.25)
        beacon:Set3DRenderSpaceUsesDepthBuffer(false)
        beacon:SetHidden(true)

        -- Ground halo ring beneath target trader when within 35m
        local halo = WINDOW_MANAGER:CreateControl("$(parent)_Halo", root, CT_TEXTURE)
        halo:Create3DRenderSpace()
        halo:SetTexture("EsoUI/Art/MapPins/mapPin_rallyPoint.dds")
        halo:Set3DLocalDimensions(1.65, 1.65)
        halo:Set3DRenderSpaceUsesDepthBuffer(false)
        halo:SetHidden(true)

        root.chevrons = chevrons
        root.beacon = beacon
        root.halo = halo

        if ZO_SimpleSceneFragment then
            local frag = ZO_SimpleSceneFragment:New(root)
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
        if nav.halo then nav.halo:SetHidden(true) end
        nav:SetHidden(true)
    end
    -- Also hide legacy speedrun 3D window if it was ever instantiated
    if self._speedrun3dNav then
        if self._speedrun3dNav.arrow then self._speedrun3dNav.arrow:SetHidden(true) end
        if self._speedrun3dNav.beacon then self._speedrun3dNav.beacon:SetHidden(true) end
        self._speedrun3dNav:SetHidden(true)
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
    local hud = self.speedrunHud
    if not self._speedrunHudEnabled or not hud or hud:IsHidden() then
        self._wayfinderGpsLastState = nil
        self:HideWayfinder3DNav()
        return
    end

    local mode = self.wayfinderMode or "speedrun"
    local hub = self:GetActiveWayfinderHub()
    local curZoneId = 0
    if GetUnitRawWorldPosition then
        curZoneId = GetUnitRawWorldPosition("player") or 0
    elseif GetUnitWorldPosition then
        curZoneId = GetUnitWorldPosition("player") or 0
    end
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
    local candHead = (hub and hub.candidates and hub.candidates[1] and hub.candidates[1].trader) or ""
    local candCnt = (hub and hub.candidates and #hub.candidates) or 0
    local targetKey = hub and string.format("%s|%s|%s|%s|%d",
        hub.key or hub.hubKey or "", hub.trader or "", hub.city or "", candHead, candCnt) or "__none__"

    local prev = self._wayfinderGpsLastState
    if prev
        and prev.mode == mode
        and prev.hubKey == targetKey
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
            and dHeading < 0.005
        then
            return
        end
    end
    self._wayfinderGpsLastState = {
        mode = mode,
        hubKey = targetKey,
        zoneId = curZoneId,
        mapId = curMapId,
        nx = nx,
        ny = ny,
        heading = playerHeading,
        isMapShowing = isMapShowing,
        use3d = use3d,
        isDead = isDead,
    }

    local target = self:ResolveNavTargetForHub(hub)

    if not hub or not target or not target.inZone or target.noCoords then
        if hud.gpsArrow then
            hud.gpsArrow:SetTextureRotation(0, 0.5, 0.5)
            hud.gpsArrow:SetColor(0.35, 0.38, 0.44, 0.45)
        end
        if hud.gpsDistLbl then
            hud.gpsDistLbl:SetText((target and target.noCoords) and "NO COORD" or "--")
            hud.gpsDistLbl:SetColor(0.65, 0.68, 0.74, 1)
        end
        if hud.gpsTargetLbl then
            hud.gpsTargetLbl:SetText((not hub and (mode == "zonenav" and "Pick One" or "Complete"))
                or (target and target.inZone and "Walk/Map" or "Off-Zone"))
        end
        self:HideWayfinder3DNav()
        return
    end

    local worldAngle, relAngle = 0, 0
    local distText = "--"
    local distMeters = nil
    local isArrived = false

    if target.mode == "3d" then
        local dx = (target.pwx or 0) - (target.wx or 0)
        local dz = (target.pwz or 0) - (target.wz or 0)
        local dy = (target.wy or 0) - (target.pwy or 0)
        distMeters = ((dx * dx + dz * dz) ^ 0.5) / 100
        local vertM = math.floor(math.abs(dy) / 100 + 0.5)
        local vertTag = ""
        if vertM >= 2 then
            vertTag = (dy > 0) and string.format(" ^%dm", vertM) or string.format(" v%dm", vertM)
        end
        isArrived = (distMeters <= ARRIVAL_DIST_M and vertM <= 3)
        distText = isArrived and "HERE!" or string.format("%dm%s", math.floor(distMeters + 0.5), vertTag)
        worldAngle, relAngle = self:ComputeSpeedrunBearing(dx, dz, playerHeading)
    else
        local dx = (target.px or 0) - (target.tx or 0)
        local dy = (target.py or 0) - (target.ty or 0)
        local distPct = ((dx * dx + dy * dy) ^ 0.5) * 100
        isArrived = (distPct <= 0.35)
        distText = isArrived and "NEAR!" or string.format("%.1f%%", distPct)
        worldAngle, relAngle = self:ComputeSpeedrunBearing(dx, dy, playerHeading)
    end

    -- Soft arrival chime for Zone Nav
    if mode == "zonenav" and isArrived and not self._zoneNavArrivedNotified then
        self._zoneNavArrivedNotified = true
        if PlaySound and SOUNDS and SOUNDS.POSITIVE_CLICK then
            pcall(PlaySound, SOUNDS.POSITIVE_CLICK)
        end
    end

    local absRel = math.abs(relAngle)
    local r, g, b = GetModeTrailPalette(mode, absRel, target.isVacant, isArrived)

    if hud.gpsArrow then
        hud.gpsArrow:SetTextureRotation(-relAngle, 0.5, 0.5)
        hud.gpsArrow:SetColor(r, g, b, 1.0)
    end
    if hud.gpsDistLbl then
        hud.gpsDistLbl:SetText(distText)
        hud.gpsDistLbl:SetColor(r, g, b, 1.0)
    end
    if hud.gpsTargetLbl then
        local prefix = target.isRefugeDoor and "> " or ""
        hud.gpsTargetLbl:SetText(prefix .. TruncateLabel(target.label, 11))
    end

    local use3d = (not self.savedVars or not self.savedVars.settings or self.savedVars.settings.speedrun3dNav ~= false)
    if not use3d or isMapShowing or (IsUnitDead and IsUnitDead("player")) or not WorldPositionToGuiRender3DPosition then
        self:HideWayfinder3DNav()
        return
    end

    self:CreateWayfinder3DNav()
    local nav = self._wayfinder3dNav
    if not nav then return end

    local _, pwx, pwy, pwz = 0, 0, 0, 0
    if GetUnitRawWorldPosition then
        _, pwx, pwy, pwz = GetUnitRawWorldPosition("player")
    elseif GetUnitWorldPosition then
        _, pwx, pwy, pwz = GetUnitWorldPosition("player")
    end
    local pX, pY, pZ = WorldPositionToGuiRender3DPosition(pwx or 0, pwy or 0, pwz or 0)
    if not (pX and pY and pZ) then
        self:HideWayfinder3DNav()
        return
    end

    nav:SetHidden(false)
    local tSec = (GetGameTimeMilliseconds and (GetGameTimeMilliseconds() / 1000)) or 0
    local sinA = math.sin(worldAngle)
    local cosA = math.cos(worldAngle)

    -- 1. Render glowing flowing multi-chevron breadcrumb trail along bearing
    if nav.chevrons then
        local maxSpanM = distMeters and math.max(0, distMeters - 1.5) or 12.0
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

                ch:Set3DLocalDimensions(scale, scale)
                ch:Set3DRenderSpaceOrigin(
                    pX - sinA * stepM,
                    pY + hoverY,
                    pZ - cosA * stepM
                )
                ch:Set3DRenderSpaceOrientation(-math.pi * 0.44, worldAngle, 0)
                ch:SetColor(r, g, b, alpha)
                ch:SetHidden(false)
            else
                ch:SetHidden(true)
            end
        end
    end

    -- 2. Overhead arrival beacon & ground halo at exact 3D trader coordinates
    if target.mode == "3d" and distMeters and distMeters > 1.8 then
        local tX, tY, tZ = WorldPositionToGuiRender3DPosition(target.wx, target.wy or pwy, target.wz)
        if tX and tY and tZ then
            local bob = 0.22 * math.sin(tSec * 3.5)
            if nav.beacon then
                local bScale = distMeters > 20 and 1.45 or 1.15
                nav.beacon:Set3DLocalDimensions(bScale, bScale)
                nav.beacon:Set3DRenderSpaceOrigin(tX, tY + 2.9 + bob, tZ)
                nav.beacon:Set3DRenderSpaceOrientation(0, playerHeading, 0)
                if mode == "bidtrail" then
                    nav.beacon:SetColor(1.0, 0.82, 0.20, 0.96)
                elseif mode == "zonenav" then
                    nav.beacon:SetColor(0.0, 0.95, 0.95, 0.95)
                elseif target.isVacant then
                    nav.beacon:SetColor(0.25, 1.0, 0.55, 0.96)
                else
                    nav.beacon:SetColor(1.0, 0.85, 0.25, 0.92)
                end
                nav.beacon:SetHidden(false)
            end
            if nav.halo then
                if distMeters <= 40 then
                    local hScale = 1.50 + 0.18 * math.sin(tSec * 3.0)
                    nav.halo:Set3DLocalDimensions(hScale, hScale)
                    nav.halo:Set3DRenderSpaceOrigin(tX, tY + 0.18, tZ)
                    nav.halo:Set3DRenderSpaceOrientation(-math.pi * 0.5, tSec * 0.8, 0)
                    nav.halo:SetColor(r, g, b, 0.65)
                    nav.halo:SetHidden(false)
                else
                    nav.halo:SetHidden(true)
                end
            end
        else
            if nav.beacon then nav.beacon:SetHidden(true) end
            if nav.halo then nav.halo:SetHidden(true) end
        end
    else
        if nav.beacon then nav.beacon:SetHidden(true) end
        if nav.halo then nav.halo:SetHidden(true) end
    end
end
FR.UpdateSpeedrunGPS = FR.UpdateWayfinderGPS

--[[ =========================================================================
     UNIFIED FISSAL WAYFINDER HUD (Speedrun | Bid Trail | Zone Nav)
========================================================================= ]]--

local function StyleModeTabBtn(self, btn, active, rgb)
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
            normalTextColor = { 0.62, 0.65, 0.70, 1 },
            hoverTextColor = { 1, 1, 1, 1 },
        })
    end
end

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
    if mode ~= "speedrun" and mode ~= "bidtrail" and mode ~= "zonenav" then
        mode = "speedrun"
    end
    self.wayfinderMode = mode
    if forceShow then
        self:ShowSpeedrunHUD()
    elseif self.speedrunHud and not self.speedrunHud:IsHidden() then
        self:UpdateWayfinderHUD()
    end
end

function FR:EnsureWayfinderHudExtensions()
    local hud = self.speedrunHud
    if not hud or hud._wayfinderExtended then return end
    hud._wayfinderExtended = true

    local wm = WINDOW_MANAGER
    -- Generous frame height so stopBox + 2-line Eval/Hint label never overlap the Port / Mark Placed buttons below
    hud:SetDimensions(474, 284)

    -- Reposition header title & add 3 mode pills below header bar
    if hud.titleLbl then
        hud.titleLbl:SetText("|cFF9900FISSAL|r |c00FFCCWAYFINDER|r")
    end

    local modeBar = wm:CreateControl("$(parent)_ModeBar", hud, CT_CONTROL)
    modeBar:SetAnchor(TOPLEFT, hud, TOPLEFT, 10, 26)
    modeBar:SetAnchor(TOPRIGHT, hud, TOPRIGHT, -10, 26)
    modeBar:SetHeight(22)
    hud.modeBar = modeBar

    local modes = {
        { id = "speedrun", label = "Flip Speedrun", width = 114, tip = "Reset-night open-spot speedrun checklist & 3D guidance." },
        { id = "bidtrail", label = "Bid Trail",     width = 98,  tip = "Guided weekly trader bidding trail with auto-port & auto-bid co-pilot." },
        { id = "zonenav",  label = "Zone Traders",  width = 114, tip = "3D trail to Town, Overland, or Outlaw traders in your current zone." },
    }
    hud.modeBtns = {}
    local prevM = nil
    for _, m in ipairs(modes) do
        local mb = wm:CreateControl("$(parent)_Mode_" .. m.id, modeBar, CT_BUTTON)
        if not prevM then
            mb:SetAnchor(LEFT, modeBar, LEFT, 0, 0)
        else
            mb:SetAnchor(LEFT, prevM, RIGHT, 5, 0)
        end
        mb:SetDimensions(m.width, 20)
        mb:SetFont("ZoFontGameSmall")
        mb:SetText(m.label)
        if self.StyleTactileButton then
            self:StyleTactileButton(mb, {
                tooltipTitle = m.label,
                tooltipText = m.tip,
            })
        end
        mb:SetHandler("OnClicked", function()
            self:SetWayfinderMode(m.id, true)
        end)
        hud.modeBtns[m.id] = mb
        prevM = mb
    end

    -- Quick Zone Traders picker button on far right of mode bar
    local zPickBtn = wm:CreateControl("$(parent)_ZonePickBtn", modeBar, CT_BUTTON)
    zPickBtn:SetAnchor(RIGHT, modeBar, RIGHT, 0, 0)
    zPickBtn:SetDimensions(106, 20)
    zPickBtn:SetFont("ZoFontGameSmall")
    zPickBtn:SetText("Pick Zone ▾")
    if self.StyleTactileButton then
        self:StyleTactileButton(zPickBtn, {
            normalBg = { 0.04, 0.14, 0.16, 0.94 },
            hoverBg = { 0.06, 0.22, 0.26, 1.0 },
            normalEdge = { 0.0, 0.85, 0.85, 0.88 },
            hoverEdge = { 0.25, 1.0, 1.0, 1.0 },
            normalTextColor = { 0.35, 1.0, 0.95, 1 },
            hoverTextColor = { 1, 1, 1, 1 },
            tooltipTitle = "Current Zone Traders Quick-Nav",
            tooltipText = "Open the Town / Overland / Outlaw trader picker for your current zone.",
        })
    end
    zPickBtn:SetHandler("OnClicked", function(ctrl)
        self:ShowZoneTradersMenu(ctrl)
    end)
    hud.zonePickBtn = zPickBtn

    -- Shift statusLbl, coopLbl, stopBox down with crisp 14px buffer above the bottom action button rows
    if hud.statusLbl then
        hud.statusLbl:ClearAnchors()
        hud.statusLbl:SetAnchor(TOPLEFT, hud, TOPLEFT, 12, 52)
        hud.statusLbl:SetAnchor(TOPRIGHT, hud, TOPRIGHT, -12, 52)
        hud.statusLbl:SetMaxLineCount(1)
    end
    if hud.coopLbl then
        hud.coopLbl:ClearAnchors()
        hud.coopLbl:SetAnchor(TOPLEFT, hud, TOPLEFT, 12, 68)
        hud.coopLbl:SetAnchor(TOPRIGHT, hud, TOPRIGHT, -12, 68)
        hud.coopLbl:SetMaxLineCount(1)
    end
    if hud.stopBox then
        hud.stopBox:ClearAnchors()
        hud.stopBox:SetAnchor(TOPLEFT, hud, TOPLEFT, 10, 88)
        hud.stopBox:SetAnchor(BOTTOMRIGHT, hud, BOTTOMRIGHT, -10, -78)
    end
    if hud.hubTitle and hud.stopBox and hud.gpsBox then
        -- Anchor TOPRIGHT to gpsBox TOPLEFT (NOT gpsBox LEFT vertical midpoint!) so hubTitle never stretches downward
        hud.hubTitle:ClearAnchors()
        hud.hubTitle:SetAnchor(TOPLEFT, hud.stopBox, TOPLEFT, 8, 6)
        hud.hubTitle:SetAnchor(TOPRIGHT, hud.gpsBox, TOPLEFT, -8, 0)
        hud.hubTitle:SetHeight(20)
        hud.hubTitle:SetMaxLineCount(1)
    end
    if hud.stallsLbl and hud.hubTitle then
        hud.stallsLbl:ClearAnchors()
        hud.stallsLbl:SetAnchor(TOPLEFT, hud.hubTitle, BOTTOMLEFT, 0, 3)
        hud.stallsLbl:SetAnchor(TOPRIGHT, hud.hubTitle, BOTTOMRIGHT, 0, 3)
        hud.stallsLbl:SetHeight(18)
        hud.stallsLbl:SetMaxLineCount(1)
    end
    if hud.routeLbl and hud.stallsLbl then
        hud.routeLbl:ClearAnchors()
        hud.routeLbl:SetAnchor(TOPLEFT, hud.stallsLbl, BOTTOMLEFT, 0, 3)
        hud.routeLbl:SetAnchor(TOPRIGHT, hud.stallsLbl, BOTTOMRIGHT, 0, 3)
        hud.routeLbl:SetHeight(18)
        hud.routeLbl:SetMaxLineCount(1)
    end
    if hud.hintLbl and hud.routeLbl then
        hud.hintLbl:ClearAnchors()
        hud.hintLbl:SetAnchor(TOPLEFT, hud.routeLbl, BOTTOMLEFT, 0, 4)
        hud.hintLbl:SetAnchor(TOPRIGHT, hud.routeLbl, BOTTOMRIGHT, 0, 4)
        hud.hintLbl:SetHeight(34)
        hud.hintLbl:SetMaxLineCount(2)
        hud.hintLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    end

    -- Re-wire action buttons so they dispatch cleanly based on active wayfinderMode
    if hud.portBtn then
        hud.portBtn:SetDimensions(190, 26)
        hud.portBtn:SetHandler("OnClicked", function()
            local m = self.wayfinderMode or "speedrun"
            if m == "bidtrail" and self.PortNextBidTrailStop then
                self:PortNextBidTrailStop()
            elseif m == "zonenav" then
                if self.zoneNavTarget and self.ExecuteHubTeleport then
                    self:ExecuteHubTeleport(self.zoneNavTarget)
                else
                    self:ShowZoneTradersMenu(hud.zonePickBtn or hud.portBtn)
                end
            elseif self.PortNextSpeedrunStop then
                self:PortNextSpeedrunStop()
            end
        end)
        hud.portBtn:SetHandler("OnMouseUp", function(ctrl, button, upInside)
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
                        AddMenuItem("|cFFD700★ Pin as Preferred Port for " .. (hub.city or "City") .. ":|r " .. (m.shortLabel or m.name or m.displayName or "Route"), function()
                            self:PinPreferredHubPort(hub.hubKey, m, hub.city)
                        end)
                    end
                end
                if #methods == 0 then
                    AddMenuItem("|c888888No unlocked teleport available|r", function() end)
                end
                if hub.hubKey and self.savedVars and self.savedVars.preferredHubPorts and self.savedVars.preferredHubPorts[hub.hubKey] and self.ClearPreferredHubPort then
                    AddMenuItem("|cAAAAAA× Clear Pinned Port for " .. (hub.city or "City") .. "|r", function()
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
    end

    if hud.checkBtn then
        hud.checkBtn:SetDimensions(128, 26)
        hud.checkBtn:SetHandler("OnClicked", function()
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
                self:ShowZoneTradersMenu(hud.checkBtn)
            else
                local cur = self:GetDisplaySpeedrunHub()
                if cur then self:ToggleHubChecked(cur.hubKey, true) end
            end
        end)
    end

    if hud.sweepBtn then
        hud.sweepBtn:SetDimensions(124, 26)
        hud.sweepBtn:SetHandler("OnClicked", function()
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
    end

    -- Speedrun Mission Mode Pill (Data Recon vs Hire / Claim)
    local srModeBtn = wm:CreateControl("$(parent)_SrModeBtn", hud, CT_BUTTON)
    srModeBtn:SetAnchor(BOTTOMLEFT, hud, BOTTOMLEFT, 10, -8)
    srModeBtn:SetDimensions(110, 24)
    srModeBtn:SetFont("ZoFontGameSmall")
    srModeBtn:SetText("Mode: Recon")
    if self.StyleTactileButton then
        self:StyleTactileButton(srModeBtn, {
            tooltipTitle = "Speedrun Goal: Data Recon vs Hire Mode",
            tooltipText = "DATA RECON (default): Logs confirmed empty spots for our database without nagging to bid/skip, guides 3D trail across unscouted stalls, & auto-advances when hub is fully scouted.\n\nHIRE MODE: Pins confirmed open spots to #1, holds 3D beacon on open trader, & pauses auto-port so you can hire.",
        })
    end
    srModeBtn:SetHandler("OnClicked", function()
        if self.ToggleSpeedrunMode then
            self:ToggleSpeedrunMode()
        end
    end)
    hud.srModeBtn = srModeBtn

    if hud.autoPortBtn then
        hud.autoPortBtn:SetDimensions(148, 24)
        hud.autoPortBtn:SetHandler("OnClicked", function()
            if not self.savedVars.settings then self.savedVars.settings = {} end
            local m = self.wayfinderMode or "speedrun"
            if m == "bidtrail" then
                local nxt = not (self.savedVars.settings.bidTrailAutoPort ~= false)
                self.savedVars.settings.bidTrailAutoPort = nxt
                self.PrintChat("Bid Trail Auto-Port Chain: " .. (nxt and "|c59E08AON|r" or "|c888888OFF|r"))
                self:UpdateWayfinderHUD(true)
            elseif m == "zonenav" then
                self:ShowZoneTradersMenu(hud.autoPortBtn)
            else
                local nxt = not (self.savedVars.settings.speedrunAutoPortOnShrine == true)
                self.savedVars.settings.speedrunAutoPortOnShrine = nxt
                self.PrintChat("Speedrun Auto-Port on Wayshrine: " .. (nxt and "|c59E08AON|r" or "|c888888OFF|r"))
                self:UpdateWayfinderHUD(true)
            end
        end)
    end

    if hud.coopBtn then
        if hud.autoPortBtn then
            hud.coopBtn:ClearAnchors()
            hud.coopBtn:SetAnchor(LEFT, hud.autoPortBtn, RIGHT, 5, 0)
        end
        hud.coopBtn:SetDimensions(148, 24)
        hud.coopBtn:SetHandler("OnClicked", function()
            if not self.savedVars.settings then self.savedVars.settings = {} end
            local m = self.wayfinderMode or "speedrun"
            if m == "bidtrail" then
                local curDry = (self.savedVars.settings.bidTrailDryRun == true)
                self.savedVars.settings.bidTrailAutoBid = false
                if curDry then
                    self.savedVars.settings.bidTrailDryRun = false
                    self.PrintChat("Bid Trail: |cFFD7001-CLICK CO-PILOT ARMED|r (Dry-Run OFF — verifies guild & arms 1-click [Bid] button on exact target kiosk).")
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
    end

    if hud.nav3dBtn then
        hud.nav3dBtn:SetDimensions(148, 24)
    end

    -- Console shortcut button opens active sub-view matching active Wayfinder mode
    local consoleBtn = hud:GetNamedChild("_Console")
    if consoleBtn then
        consoleBtn:SetDimensions(84, 20)
        consoleBtn:SetText("[Planner]")
        consoleBtn:SetHandler("OnClicked", function()
            if self.ToggleConsole then
                self:ToggleConsole(true)
                self.bidsSubView = (self.wayfinderMode == "bidtrail") and "bidplan" or "speedrun"
                if self.SelectConsoleTab then self:SelectConsoleTab(4) end
            end
        end)
    end
end

local _origCreateSpeedrunHUD = FR.CreateSpeedrunHUD
function FR:CreateSpeedrunHUD()
    if _origCreateSpeedrunHUD then _origCreateSpeedrunHUD(self) end
    self:EnsureWayfinderHudExtensions()
end

local _origUpdateSpeedrunHUD = FR.UpdateSpeedrunHUD
function FR:UpdateWayfinderHUD(skipCollect)
    self:EnsureWayfinderHudExtensions()
    if not self.speedrunHud or self.speedrunHud:IsHidden() then return end

    local hud = self.speedrunHud
    local mode = self.wayfinderMode or "speedrun"
    local settings = (self.savedVars and self.savedVars.settings) or {}

    -- Highlight active mode tab pill
    if hud.modeBtns then
        StyleModeTabBtn(self, hud.modeBtns.speedrun, mode == "speedrun", { 0.25, 0.95, 0.55 })
        StyleModeTabBtn(self, hud.modeBtns.bidtrail, mode == "bidtrail", { 1.00, 0.72, 0.18 })
        StyleModeTabBtn(self, hud.modeBtns.zonenav,  mode == "zonenav",  { 0.00, 0.90, 0.95 })
    end

    local consoleBtn = hud:GetNamedChild("_Console")
    if consoleBtn then
        consoleBtn:SetText((mode == "bidtrail") and "[Planner]" or "[Checklist]")
    end

    -- Dynamic 4-button bottom row in Speedrun mode vs 3-button bottom row in Bid Trail / Zone Nav
    if mode == "speedrun" then
        local isRecon = (not self.IsSpeedrunReconMode) or self:IsSpeedrunReconMode()
        if hud.srModeBtn then
            hud.srModeBtn:SetHidden(false)
            hud.srModeBtn:SetDimensions(110, 24)
            hud.srModeBtn:SetText(isRecon and "Mode: Recon" or "Mode: Hire")
            StyleWayfinderToggleBtn(self, hud.srModeBtn, true, isRecon and { 0.15, 0.92, 0.80 } or { 1.00, 0.72, 0.18 })
        end
        if hud.autoPortBtn and hud.srModeBtn then
            hud.autoPortBtn:ClearAnchors()
            hud.autoPortBtn:SetAnchor(LEFT, hud.srModeBtn, RIGHT, 4, 0)
            hud.autoPortBtn:SetDimensions(110, 24)
        end
        if hud.coopBtn and hud.autoPortBtn then
            hud.coopBtn:ClearAnchors()
            hud.coopBtn:SetAnchor(LEFT, hud.autoPortBtn, RIGHT, 4, 0)
            hud.coopBtn:SetDimensions(110, 24)
        end
        if hud.nav3dBtn then
            hud.nav3dBtn:SetDimensions(112, 24)
        end
    else
        if hud.srModeBtn then
            hud.srModeBtn:SetHidden(true)
        end
        if hud.autoPortBtn then
            hud.autoPortBtn:ClearAnchors()
            hud.autoPortBtn:SetAnchor(BOTTOMLEFT, hud, BOTTOMLEFT, 10, -8)
            hud.autoPortBtn:SetDimensions(148, 24)
        end
        if hud.coopBtn and hud.autoPortBtn then
            hud.coopBtn:ClearAnchors()
            hud.coopBtn:SetAnchor(LEFT, hud.autoPortBtn, RIGHT, 5, 0)
            hud.coopBtn:SetDimensions(148, 24)
        end
        if hud.nav3dBtn then
            hud.nav3dBtn:SetDimensions(148, 24)
        end
    end

    -- Always sync 3D Nav toggle button
    if hud.nav3dBtn then
        local on = (settings.speedrun3dNav ~= false)
        hud.nav3dBtn:SetText(on and "3D Trail: ON" or "3D Trail: OFF")
        StyleWayfinderToggleBtn(self, hud.nav3dBtn, on, { 0.95, 0.72, 0.20 })
    end

    if mode == "speedrun" then
        if hud.bg then hud.bg:SetEdgeColor(0.85, 0.62, 0.16, 0.95) end
        if _origUpdateSpeedrunHUD then
            _origUpdateSpeedrunHUD(self, skipCollect)
        end
        if hud.nav3dBtn then
            local on = (settings.speedrun3dNav ~= false)
            hud.nav3dBtn:SetText(on and "3D Trail: ON" or "3D Trail: OFF")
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
    local townCnt = zEntry and #zEntry.townHubs or 0
    local overCnt = zEntry and #zEntry.overlandHubs or 0
    local outCnt  = zEntry and #zEntry.outlawHubs or 0
    hud.statusLbl:SetText(string.format("|c00FFCCZone:|r |cFFFFFF%s|r  |  Town: %d  •  Overland: %d  •  Outlaw: %d",
        zName, townCnt, overCnt, outCnt))
    hud.coopLbl:SetText("|c88AACCQuick-Nav:|r Select Town, Overland, or Outlaw trader to lock glowing 3D trail")

    local tgt = self.zoneNavTarget
    if not tgt then
        hud.stopBox:SetEdgeColor(0.15, 0.45, 0.52, 0.80)
        hud.hubTitle:SetText("|c00FFCCNo Zone Trader Selected|r")
        hud.stallsLbl:SetText("Click |cFFFFFFPick Zone ▾|r above to pick a trader in " .. zName .. ".")
        hud.routeLbl:SetText("Supports Town clusters, Overland outposts, and Outlaw Refuges.")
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
    hud.stallsLbl:SetText(string.format("Hub: |cFFD700%s|r (%s)  |  %s", tgt.city or "?", tgt.zoneDisplay or tgt.zone or "?", ownerTxt))

    local tp = tgt.teleport or {}
    local costTag = (tp.cost and tp.cost > 0) and string.format(" |cAAAAAA(%sg)|r", ZO_LocalizeDecimalNumber(tp.cost)) or ""
    hud.routeLbl:SetText(string.format("Port Closer: %s%s", tp.label or "Walk/Ride", costTag))
    hud.hintLbl:SetText(tp.hint or (tgt.isOutlaw and "Follow 3D trail to Refuge entrance, then to trader inside" or "Follow glowing 3D chevrons straight to stall"))

    local canPort = (tp.kind ~= nil and tp.kind ~= "locked")
    hud.portBtn:SetEnabled(canPort)
    hud.portBtn:SetText(canPort and string.format("Port -> %s", TruncateLabel(tgt.city or "Hub", 14)) or "Walk / Ride")
    hud.checkBtn:SetText("Change Trader")
    hud.sweepBtn:SetText("Clear Trail")
    hud.autoPortBtn:SetText("Zone Picker")
    StyleWayfinderToggleBtn(self, hud.autoPortBtn, true, { 0.0, 0.88, 0.92 })
    hud.coopBtn:SetText("Bid Planner")
    StyleWayfinderToggleBtn(self, hud.coopBtn, false, { 0.95, 0.72, 0.20 })
    self:UpdateWayfinderGPS()
end
FR.UpdateSpeedrunHUD = FR.UpdateWayfinderHUD

-- Clear map pin & zone caches on zone/map transitions
EVENT_MANAGER:RegisterForEvent("FissalRelay_Nav3DZoneLeave", EVENT_PLAYER_DEACTIVATED, function()
    FR._wayfinderMapPinCache = nil
    FR._closestShrineCache = nil
    FR._navZoneMatchCache = nil
    FR._canonZoneCache = nil
    FR._wayfinderGpsLastState = nil
    FR:HideWayfinder3DNav()
end)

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
