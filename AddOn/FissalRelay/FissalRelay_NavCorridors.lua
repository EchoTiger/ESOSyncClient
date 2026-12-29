--[[
    FissalRelay_NavCorridors.lua
    Nav3D v2: Sparse Obstacle-Aware 3D Breadcrumb Corridors, Auto-Learning Sprint Recorder,
    Backtrack Collapse + 3D Ramer-Douglas-Peucker Simplifier, & /fr exportnav Serializer.
    Crafted by Echo & Fissal for Fissal Relay and the Redfur Guilds.
]]--

FissalRelay = FissalRelay or {}
local FR = FissalRelay

-- Tunable corridor & recorder invariants
local SAMPLE_STEP_CM          = 750    -- Record a 3D crumb every 7.5m while sprinting
local LOOP_COLLAPSE_DIST_CM   = 800    -- Collapse backtrack loops returning within 8.0m of an earlier crumb
local START_TRIM_DIST_CM      = 500    -- Trim standing/spinning micro-cluster at spawn (< 5.0m)
local RDP_BASE_EPSILON_CM     = 220    -- Base 3D perpendicular tolerance (2.2m preserves tight arches/bridges)
local RDP_MAX_EPSILON_CM      = 1200   -- Upper ceiling if path still exceeds MAX_CORRIDOR_NODES
local MAX_CORRIDOR_NODES      = 14     -- Hard node cap per (hubKey, spawnKey) corridor
local MAX_RAW_CRUMBS          = 160    -- Memory safety cap during long sprints
local MIN_RECORD_DIST_M       = 18     -- Ignore trivial <18m walks right beside stalls
local MAX_RECORD_DIST_M       = 550    -- Auto-abort recording if player wanders >550m away
local MAX_RECORD_DURATION_S   = 180    -- Auto-abort idle recording after 3 minutes
local CORRIDOR_SNAP_HORIZ_CM  = 2400   -- Snap onto a corridor if player is within 24m horizontally
local CORRIDOR_SNAP_VERT_CM   = 550    -- ...and within 5.5m vertically (prevents multi-deck wrong-floor snapping!)
local CORRIDOR_END_MATCH_CM   = 4500   -- Corridor endpoint within 45m of target trader (covers multi-stall plazas)
local CORRIDOR_END_VERT_CM    = 600    -- Corridor endpoint within 6m vertically of target trader
local WAYPOINT_ADVANCE_CM     = 360    -- Advance look-ahead corner once within 3.6m of vertex
local MAX_SPAWNS_PER_HUB      = 6      -- Cap stored spawn/cluster variants per hub to keep SavedVars lean
local MIN_AVG_SPEED_MPS       = 2.2    -- Filter out bank/writ/AFK errands (< 2.2 m/s avg travel speed)
local RECORDER_TICK_MS        = 300    -- Lightweight 3.3 Hz breadcrumb sampling only while recording
local RECORDER_TIMER_NAME     = "FissalRelay_NavCorridorRecorder"
local INTRA_ZONE_JUMP_CM      = 3500   -- >= 35m single-tick jump detects intra-zone wayshrine/house port
local INTRA_ZONE_PORT_TICK_MS = 250    -- Lightweight post-port watcher interval
local INTRA_ZONE_PORT_MAX_MS  = 15000  -- Stop watching after 15s if no jump or zone load occurred
local INTRA_ZONE_SETTLE_MS    = 350    -- Match EVENT_PLAYER_ACTIVATED settle delay
local INTRA_ZONE_PORT_TIMER   = "FissalRelay_NavIntraZonePortWatcher"

local function IsNamedSpawnKey(sk)
    if type(sk) ~= "string" then return false end
    return (sk:sub(1, 3) == "ws_") or (sk:sub(1, 6) == "house_")
end

-- Curated metadata profiles for multi-tier / walled / bridged hubs where obstacle-aware
-- 3D corridors deliver the biggest routing win (zero fabricated coordinates!).
FR.CURATED_HUB_CORRIDOR_PROFILES = {
    ["summerset|alinor"]             = { multiTier = true,  label = "Alinor Bridge & Plaza Arch" },
    ["vvardenfell|vivec city"]       = { multiTier = true,  label = "Vivec Wayshrine Ramp & Bridge" },
    ["the reach|markarth"]           = { multiTier = true,  label = "Markarth Upper/Lower Dwemer Stairs" },
    ["high isle|gonfalon bay"]       = { multiTier = true,  label = "Gonfalon Courtyard & Harbor Arch" },
    ["wrothgar|orsinium"]            = { multiTier = true,  label = "Orsinium Bridge & Gate Approach" },
    ["grahtwood|elden root"]         = { multiTier = true,  label = "Elden Root Tree Ring Loop" },
    ["deshaan|mournhold"]            = { multiTier = false, label = "Mournhold Central Plaza Ring" },
    ["stormhaven|wayrest"]           = { multiTier = false, label = "Wayrest Merchant Gate Corridor" },
    ["northern elsweyr|rimmen"]      = { multiTier = true,  label = "Rimmen Canal Bridge & Steps" },
    ["western skyrim|solitude"]      = { multiTier = true,  label = "Solitude Archway & Market Lane" },
    ["telvanni peninsula|necrom"]    = { multiTier = true,  label = "Necrom Terrace & Gate Stairs" },
    ["blackwood|leyawiin"]           = { multiTier = false, label = "Leyawiin West Gate Corridor" },
    ["west weald|skingrad"]          = { multiTier = false, label = "Skingrad Bridge & Square" },
    ["the rift|riften"]              = { multiTier = false, label = "Riften Market Gate Approach" },
    ["fargrave|fargrave city district"] = { multiTier = true, label = "Fargrave Plaza Stairs" },
}

-- Curated baked 3D waypoint corridors (populated empirically via /fr exportnav — zero guessed coords).
-- Schema:
--   FR.STATIC_NAV_CORRIDORS[hubKey][spawnKey] = {
--       z = zoneId,
--       len = totalLengthMeters,
--       dur = bestDurationSeconds,
--       trader = "PrimaryTargetTrader",
--       nodes = { { wx, wy, wz }, ... }, -- <= 14 sparse world-cm vertices
--   }
-- BEGIN_STATIC_NAV_CORRIDORS
FR.STATIC_NAV_CORRIDORS = FR.STATIC_NAV_CORRIDORS or {}
-- END_STATIC_NAV_CORRIDORS

local function NormSpawnKey(raw)
    local s = tostring(raw or ""):lower()
    s = s:gsub("[^%w_]+", "_"):gsub("^_+", ""):gsub("_+$", "")
    if #s > 40 then s = s:sub(1, 40) end
    return (s ~= "") and s or "spawn"
end

local function IsFiniteNumber(v)
    return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function Dist3DCm(ax, ay, az, bx, by, bz)
    local dx = (bx or 0) - (ax or 0)
    local dy = (by or 0) - (ay or 0)
    local dz = (bz or 0) - (az or 0)
    return (dx * dx + dy * dy + dz * dz) ^ 0.5
end

local function Dist2DCm(ax, az, bx, bz)
    local dx = (bx or 0) - (ax or 0)
    local dz = (bz or 0) - (az or 0)
    return (dx * dx + dz * dz) ^ 0.5
end

local function PointToSegmentDist3DCm(px, py, pz, ax, ay, az, bx, by, bz)
    local py0 = py or 0
    local ay0 = ay or py0
    local by0 = by or ay0
    local vx = (bx or 0) - (ax or 0)
    local vy = by0 - ay0
    local vz = (bz or 0) - (az or 0)
    local lenSq = vx * vx + vy * vy + vz * vz
    local t = 0
    if lenSq > 1e-6 then
        t = (((px or 0) - (ax or 0)) * vx + (py0 - ay0) * vy + ((pz or 0) - (az or 0)) * vz) / lenSq
        if t < 0 then t = 0 elseif t > 1 then t = 1 end
    end
    local cx = (ax or 0) + t * vx
    local cy = ay0 + t * vy
    local cz = (az or 0) + t * vz
    return Dist3DCm(px or 0, py0, pz or 0, cx, cy, cz)
end

local function PointToSegmentDist2DAndVertCm(px, py, pz, ax, ay, az, bx, by, bz)
    local vx = bx - ax
    local vz = bz - az
    local lenSq2D = vx * vx + vz * vz
    local t = 0
    if lenSq2D > 1e-6 then
        t = ((px - ax) * vx + (pz - az) * vz) / lenSq2D
        if t < 0 then t = 0 elseif t > 1 then t = 1 end
    end
    local cx = ax + t * vx
    local cy = (ay or py) + t * ((by or ay or py) - (ay or py))
    local cz = az + t * vz
    local hD = Dist2DCm(px, pz, cx, cz)
    local vD = math.abs(py - cy)
    local d3 = (hD * hD + vD * vD) ^ 0.5
    return d3, hD, vD
end

-- Preallocated scratch tables for zero-GC 20 Hz UpdateWayfinderGPS / BuildActiveNavPolyline ticks
local _bestCorridorState = {
    rec = nil,
    source = nil,
    spawnKey = nil,
    segIdx = 1,
    snapDistCm = 1e18,
    score = 1e18,
    activeSpawnKey = nil,
    curZoneId = 0,
    pwx = 0,
    pwy = 0,
    pwz = 0,
    targetWx = 0,
    targetWy = nil,
    targetWz = 0,
}
local _corridorMetaScratch = {}
local _fallbackPolyScratch = { { 0, 0, 0 }, { 0, 0, 0 } }
local _activePolyPool = {}
for i = 1, 18 do
    _activePolyPool[i] = { 0, 0, 0 }
end
local _activePolyScratch = {}

local function SpawnKeyMatchesActive(spawnKey, activeSpawnKey)
    if not activeSpawnKey or activeSpawnKey == "" or not spawnKey then return false end
    if spawnKey == activeSpawnKey then return true end
    local prefix = activeSpawnKey .. "__"
    return spawnKey:sub(1, #prefix) == prefix
end

local function ConsiderCorridorTable(hubSpawns, sourceTag)
    if type(hubSpawns) ~= "table" then return end
    local st = _bestCorridorState
    local curZoneId = st.curZoneId
    local pwx, pwy, pwz = st.pwx, st.pwy, st.pwz
    local targetWx, targetWy, targetWz = st.targetWx, st.targetWy, st.targetWz
    local activeSpawnKey = st.activeSpawnKey
    local sourceBias = (sourceTag == "learned") and -400 or 0

    for spawnKey, rec in pairs(hubSpawns) do
        if type(rec) == "table" and rec.z == curZoneId and type(rec.nodes) == "table" and #rec.nodes >= 2 then
            local nodes = rec.nodes
            local lastNode = nodes[#nodes]
            local endDistCm = Dist2DCm(lastNode[1], lastNode[3], targetWx, targetWz)
            local endVertCm = (lastNode[2] ~= nil and targetWy ~= nil) and math.abs(lastNode[2] - targetWy) or 0
            if endDistCm <= CORRIDOR_END_MATCH_CM and endVertCm <= CORRIDOR_END_VERT_CM then
                local segBestDist = 1e18
                local segBestVert = 1e18
                local segBestIdx = 1
                for i = 1, #nodes - 1 do
                    local a, b = nodes[i], nodes[i + 1]
                    local d3, hD, vD = PointToSegmentDist2DAndVertCm(pwx, pwy, pwz, a[1], a[2], a[3], b[1], b[2], b[3])
                    if hD <= CORRIDOR_SNAP_HORIZ_CM and vD <= CORRIDOR_SNAP_VERT_CM and d3 < segBestDist then
                        segBestDist = d3
                        segBestVert = vD
                        segBestIdx = i
                    end
                end

                if segBestDist < 1e18 then
                    -- Prefer user-learned corridors, matching spawnKey/cluster, tighter 2D snaps, and same floor elevation
                    local spawnBias = SpawnKeyMatchesActive(spawnKey, activeSpawnKey) and -600 or 0
                    local score = segBestDist + (segBestVert * 2.5) + sourceBias + spawnBias
                    if score < st.score then
                        st.score = score
                        st.rec = rec
                        st.source = sourceTag
                        st.spawnKey = spawnKey
                        st.segIdx = segBestIdx
                        st.snapDistCm = segBestDist
                    end
                end
            end
        end
    end
end

local function PolylineLengthMeters(nodes)
    if not nodes or #nodes < 2 then return 0 end
    local totalCm = 0
    for i = 1, #nodes - 1 do
        local a, b = nodes[i], nodes[i + 1]
        totalCm = totalCm + Dist3DCm(a[1], a[2], a[3], b[1], b[2], b[3])
    end
    return totalCm / 100
end

--[[ =========================================================================
     TWO-STAGE CORRIDOR CLEANER: BACKTRACK COLLAPSE + 3D DOUGLAS-PEUCKER
========================================================================= ]]--

-- Stage 1: Line-of-progress backtrack collapse.
-- If a sprinting player takes a wrong alley and loops back within 8m of an earlier crumb,
-- excise the entire detour loop so only the clean forward stem survives.
function FR:CollapseCorridorLoops(rawNodes)
    if not rawNodes or #rawNodes <= 2 then return rawNodes or {} end

    -- 1a. Trim micro-jitter near spawn origin
    local trimmed = { rawNodes[1] }
    local leftStart = false
    for i = 2, #rawNodes do
        local p = rawNodes[i]
        if not leftStart then
            if Dist3DCm(rawNodes[1][1], rawNodes[1][2], rawNodes[1][3], p[1], p[2], p[3]) >= START_TRIM_DIST_CM
                or i == #rawNodes
            then
                leftStart = true
                trimmed[#trimmed + 1] = p
            end
        else
            trimmed[#trimmed + 1] = p
        end
    end

    if #trimmed <= 2 then return trimmed end

    -- 1b. Forward-greedy loop collapse: from node i, find the FURTHEST later node j (j > i + 1)
    -- that passes back within LOOP_COLLAPSE_DIST_CM horizontally and 4.5m vertically; jump straight i -> j!
    local clean = {}
    local i = 1
    local n = #trimmed
    while i <= n do
        local cur = trimmed[i]
        clean[#clean + 1] = cur
        if i == n then break end

        local jumpTo = i + 1
        for j = n, i + 2, -1 do
            local cand = trimmed[j]
            local hDist = Dist2DCm(cur[1], cur[3], cand[1], cand[3])
            local vDist = math.abs((cand[2] or 0) - (cur[2] or 0))
            if hDist <= LOOP_COLLAPSE_DIST_CM and vDist <= 450 then
                jumpTo = j
                break
            end
        end
        i = jumpTo
    end

    return clean
end

-- Stage 2: Iterative 3D Ramer-Douglas-Peucker simplification (safe from Lua stack depth).
local function SimplifyRDP3D(nodes, epsilonCm)
    local n = #nodes
    if n <= 2 then return nodes end

    local keep = {}
    for i = 1, n do keep[i] = false end
    keep[1] = true
    keep[n] = true

    local stack = { { 1, n } }
    while #stack > 0 do
        local range = table.remove(stack)
        local sIdx, eIdx = range[1], range[2]
        if eIdx > sIdx + 1 then
            local a = nodes[sIdx]
            local b = nodes[eIdx]
            local maxDist = -1
            local farIdx = nil
            for k = sIdx + 1, eIdx - 1 do
                local p = nodes[k]
                local d = PointToSegmentDist3DCm(p[1], p[2], p[3], a[1], a[2], a[3], b[1], b[2], b[3])
                if d > maxDist then
                    maxDist = d
                    farIdx = k
                end
            end
            if farIdx and maxDist > epsilonCm then
                keep[farIdx] = true
                stack[#stack + 1] = { sIdx, farIdx }
                stack[#stack + 1] = { farIdx, eIdx }
            end
        end
    end

    local out = {}
    for i = 1, n do
        if keep[i] then
            local p = nodes[i]
            out[#out + 1] = {
                math.floor((p[1] or 0) + 0.5),
                math.floor((p[2] or 0) + 0.5),
                math.floor((p[3] or 0) + 0.5),
            }
        end
    end
    return out
end

function FR:SimplifyNavCorridor(rawNodes, maxNodes)
    maxNodes = tonumber(maxNodes) or MAX_CORRIDOR_NODES
    local collapsed = self:CollapseCorridorLoops(rawNodes)
    if #collapsed <= 2 then return collapsed end

    local eps = RDP_BASE_EPSILON_CM
    local simplified = SimplifyRDP3D(collapsed, eps)
    while #simplified > maxNodes and eps < RDP_MAX_EPSILON_CM do
        eps = eps + 100
        simplified = SimplifyRDP3D(collapsed, eps)
    end

    -- Hard cap fallback if an ultra-winding route still exceeds maxNodes
    if #simplified > maxNodes then
        local capped = { simplified[1] }
        local interiorCount = maxNodes - 2
        local srcSpan = #simplified - 2
        for k = 1, interiorCount do
            local idx = 1 + math.max(1, math.min(srcSpan, math.floor((k * srcSpan) / (interiorCount + 1) + 0.5)))
            capped[#capped + 1] = simplified[idx]
        end
        capped[#capped + 1] = simplified[#simplified]
        simplified = capped
    end

    return simplified
end

--[[ =========================================================================
     CORRIDOR STORAGE, LOOKUP & POLYLINE SOLVER
========================================================================= ]]--

function FR:EnsureNavCorridorsState()
    if not self.savedVars then return nil end
    if type(self.savedVars.navCorridors) ~= "table" then
        self.savedVars.navCorridors = {}
    end
    return self.savedVars.navCorridors
end

function FR:GetNavCorridorStats()
    local learnedHubs, learnedPaths, learnedNodes = 0, 0, 0
    local sv = self.savedVars and self.savedVars.navCorridors
    if type(sv) == "table" then
        for _, spawns in pairs(sv) do
            if type(spawns) == "table" then
                local hasAny = false
                for _, rec in pairs(spawns) do
                    if type(rec) == "table" and type(rec.nodes) == "table" and #rec.nodes >= 2 then
                        hasAny = true
                        learnedPaths = learnedPaths + 1
                        learnedNodes = learnedNodes + #rec.nodes
                    end
                end
                if hasAny then learnedHubs = learnedHubs + 1 end
            end
        end
    end

    local bakedHubs, bakedPaths = 0, 0
    for _, spawns in pairs(self.STATIC_NAV_CORRIDORS or {}) do
        if type(spawns) == "table" then
            local hasAny = false
            for _, rec in pairs(spawns) do
                if type(rec) == "table" and type(rec.nodes) == "table" and #rec.nodes >= 2 then
                    hasAny = true
                    bakedPaths = bakedPaths + 1
                end
            end
            if hasAny then bakedHubs = bakedHubs + 1 end
        end
    end

    return {
        learnedHubs = learnedHubs,
        learnedPaths = learnedPaths,
        learnedNodes = learnedNodes,
        bakedHubs = bakedHubs,
        bakedPaths = bakedPaths,
    }
end

FR._navSessionUpdatedHubs = FR._navSessionUpdatedHubs or {}

function FR:GetHubPathingStatus(hubKey)
    if not hubKey or hubKey == "" then return nil end
    local cat = self.EnsureZoneTraderCatalog and self:EnsureZoneTraderCatalog() or nil
    local hub = (cat and cat.hubsByKey) and cat.hubsByKey[hubKey] or nil
    if hub and hub.isOutlaw then
        return {
            state = "outlaw",
            shortBadge = "|cCC88EE[Refuge]|r",
            menuBadge = "|cCC88EE[Refuge]|r",
            detail = "Instanced Outlaws Refuge (door + interior nav)",
        }
    end

    local sv = self.savedVars and self.savedVars.navCorridors
    local learnedCount = 0
    if sv and type(sv[hubKey]) == "table" then
        for _, rec in pairs(sv[hubKey]) do
            if type(rec) == "table" and type(rec.nodes) == "table" and #rec.nodes >= 2 then
                learnedCount = learnedCount + 1
            end
        end
    end

    local bakedCount = 0
    local baked = self.STATIC_NAV_CORRIDORS and self.STATIC_NAV_CORRIDORS[hubKey]
    if type(baked) == "table" then
        for _, rec in pairs(baked) do
            if type(rec) == "table" and type(rec.nodes) == "table" and #rec.nodes >= 2 then
                bakedCount = bakedCount + 1
            end
        end
    end

    local missingCoords, reticleOnly = 0, 0
    if hub and hub.traders then
        for _, t in ipairs(hub.traders) do
            local wc = self.GetKioskWorldCoord and self:GetKioskWorldCoord(t.trader) or nil
            if not wc or not wc.wx or not wc.wz then
                missingCoords = missingCoords + 1
            elseif wc.q == "reticle" then
                reticleOnly = reticleOnly + 1
            end
        end
    end

    local sessionInfo = self._navSessionUpdatedHubs and self._navSessionUpdatedHubs[hubKey]
    if sessionInfo then
        return {
            state = "session_updated",
            shortBadge = "|c59E08A[Path Updated!]|r",
            menuBadge = "|c59E08A[Updated *]|r",
            detail = string.format("Updated this session (%s, %.0fm, %d pts)", sessionInfo.action or "Learned", sessionInfo.len or 0, sessionInfo.nodes or 0),
        }
    elseif learnedCount > 0 then
        return {
            state = "local_updated",
            shortBadge = "|c59E08A[Updated]|r",
            menuBadge = "|c59E08A[Updated]|r",
            detail = string.format("%d learned local corridor(s) in SavedVariables", learnedCount),
        }
    elseif missingCoords > 0 then
        return {
            state = "needs_coords",
            shortBadge = "|cFF6666[Needs 3D]|r",
            menuBadge = "|cFF6666[Needs 3D]|r",
            detail = string.format("%d trader(s) missing exact 3D coordinates - visit & interact", missingCoords),
        }
    elseif bakedCount == 0 then
        return {
            state = "needs_path",
            shortBadge = "|cFFAA00[Needs Path]|r",
            menuBadge = "|cFFAA00[Needs Path]|r",
            detail = "No 3D corridor yet - sprint here with /fr navlearn to improve",
        }
    end

    local qNote = (reticleOnly > 0) and string.format(" (%d reticle est.)", reticleOnly) or ""
    return {
        state = "curated",
        shortBadge = "|c00FFCC[3D Path]|r",
        menuBadge = "|c00FFCC[3D Path]|r",
        detail = string.format("%d curated 3D corridor(s)%s", bakedCount, qNote),
    }
end

function FR:GetZonePathingSummary(zoneUpper)
    if not zoneUpper or zoneUpper == "" then return nil end
    local cat = self.EnsureZoneTraderCatalog and self:EnsureZoneTraderCatalog() or nil
    local zEntry = (cat and cat.byZone) and cat.byZone[zoneUpper] or nil
    if not zEntry then return nil end

    local totalHubs, mappedHubs, needsPathHubs, needsCoordsHubs, updatedHubs, sessionUpdatedHubs = 0, 0, 0, 0, 0, 0
    local function Tally(hubList)
        for _, hub in ipairs(hubList or {}) do
            totalHubs = totalHubs + 1
            local st = self:GetHubPathingStatus(hub.hubKey)
            if st then
                if st.state == "session_updated" then
                    sessionUpdatedHubs = sessionUpdatedHubs + 1
                    updatedHubs = updatedHubs + 1
                    mappedHubs = mappedHubs + 1
                elseif st.state == "local_updated" then
                    updatedHubs = updatedHubs + 1
                    mappedHubs = mappedHubs + 1
                elseif st.state == "curated" then
                    mappedHubs = mappedHubs + 1
                elseif st.state == "needs_coords" then
                    needsCoordsHubs = needsCoordsHubs + 1
                elseif st.state == "needs_path" then
                    needsPathHubs = needsPathHubs + 1
                end
            end
        end
    end
    Tally(zEntry.townHubs)
    Tally(zEntry.overlandHubs)

    local parts = {}
    if sessionUpdatedHubs > 0 then
        parts[#parts + 1] = string.format("|c59E08A* %d Updated|r", sessionUpdatedHubs)
    elseif updatedHubs > 0 then
        parts[#parts + 1] = string.format("|c59E08A%d Local Updated|r", updatedHubs)
    end
    if needsCoordsHubs > 0 then
        parts[#parts + 1] = string.format("|cFF6666%d Need 3D|r", needsCoordsHubs)
    end
    if needsPathHubs > 0 then
        parts[#parts + 1] = string.format("|cFFAA00%d Need Path|r", needsPathHubs)
    end
    local summaryText
    if #parts == 0 then
        summaryText = (totalHubs > 0) and "|c59E08A[OK] Zone 3D Pathing Ready|r" or "|c888888Refuge only|r"
    else
        summaryText = table.concat(parts, " | ")
        if (needsPathHubs > 0 or needsCoordsHubs > 0) and not self._navLearnMappingMode then
            summaryText = summaryText .. " |c888888(/fr navlearn)|r"
        end
    end

    return {
        totalHubs = totalHubs,
        mappedHubs = mappedHubs,
        needsPathHubs = needsPathHubs,
        needsCoordsHubs = needsCoordsHubs,
        updatedHubs = updatedHubs,
        sessionUpdatedHubs = sessionUpdatedHubs,
        summaryText = summaryText,
    }
end

-- Find the best matching corridor (user-learned overrides baked seed) for the player's current
-- 3D position and target trader in `hubKey` (zero allocations per 20 Hz tick).
function FR:FindBestNavCorridor(hubKey, curZoneId, pwx, pwy, pwz, targetWx, targetWy, targetWz)
    if not hubKey or hubKey == "" or not curZoneId or curZoneId <= 0 then return nil end

    local st = _bestCorridorState
    st.rec = nil
    st.source = nil
    st.spawnKey = nil
    st.segIdx = 1
    st.snapDistCm = 1e18
    st.score = 1e18
    st.activeSpawnKey = (self._navLastArrival and self._navLastArrival.hubKey == hubKey)
        and self._navLastArrival.spawnKey or nil
    st.curZoneId = curZoneId
    st.pwx = pwx
    st.pwy = pwy
    st.pwz = pwz
    st.targetWx = targetWx
    st.targetWy = targetWy
    st.targetWz = targetWz

    local sv = self.savedVars and self.savedVars.navCorridors
    if sv and sv[hubKey] then
        ConsiderCorridorTable(sv[hubKey], "learned")
    end
    if self.STATIC_NAV_CORRIDORS and self.STATIC_NAV_CORRIDORS[hubKey] then
        ConsiderCorridorTable(self.STATIC_NAV_CORRIDORS[hubKey], "curated")
    end

    if not st.rec then return nil end
    local meta = _corridorMetaScratch
    meta.source = st.source
    meta.spawnKey = st.spawnKey
    meta.segIdx = st.segIdx
    meta.snapDistM = st.snapDistCm / 100
    meta.nodeCount = #(st.rec.nodes or {})
    meta.remainingWaypoints = 0
    meta.pathLengthM = 0
    return st.rec, meta
end

local function FillFallbackPoly(pwx, pwy, pwz, twx, twy, twz)
    local p1 = _fallbackPolyScratch[1]
    p1[1], p1[2], p1[3] = pwx, pwy, pwz
    local p2 = _fallbackPolyScratch[2]
    p2[1], p2[2], p2[3] = twx, twy, twz
    return _fallbackPolyScratch, nil
end

-- Build the active look-ahead 3D polyline starting at the player and terminating at the target trader:
--   { {pwx, pwy, pwz}, waypoint[k], waypoint[k+1], ..., {target.wx, target.wy, target.wz} }
-- Uses preallocated scratch tables (zero GC churn at 20 Hz).
function FR:BuildActiveNavPolyline(hub, target, pwx, pwy, pwz)
    if not hub or not target or target.mode ~= "3d" then
        return FillFallbackPoly(pwx, pwy, pwz, (target and target.wx) or pwx, (target and target.wy) or pwy, (target and target.wz) or pwz)
    end

    local targetWy = target.wy or pwy
    local directHorizCm = Dist2DCm(pwx, pwz, target.wx, target.wz)
    local directVertCm = math.abs(targetWy - pwy)
    -- When already right in front of the stall (< 12m horizontal, same elevation), go straight to NPC
    if directHorizCm <= 1200 and directVertCm <= 350 then
        return FillFallbackPoly(pwx, pwy, pwz, target.wx, targetWy, target.wz)
    end

    local hubKey = hub.hubKey
    if not hubKey and hub.zone and hub.city then
        hubKey = string.lower(hub.zone) .. "|" .. string.lower(hub.city)
    end
    local rec, meta = self:FindBestNavCorridor(hubKey, target.curZoneId, pwx, pwy, pwz, target.wx, targetWy, target.wz)
    if not rec or not rec.nodes or #rec.nodes < 2 then
        return FillFallbackPoly(pwx, pwy, pwz, target.wx, targetWy, target.wz)
    end

    local nodes = rec.nodes
    local nextIdx = math.min(#nodes, (meta.segIdx or 1) + 1)

    -- Advance past any immediate waypoint the player has already reached (< 3.6m away)
    while nextIdx < #nodes do
        local wn = nodes[nextIdx]
        if Dist2DCm(pwx, pwz, wn[1], wn[3]) <= WAYPOINT_ADVANCE_CM
            and math.abs(pwy - (wn[2] or pwy)) <= 350
        then
            nextIdx = nextIdx + 1
        else
            break
        end
    end

    -- Build polyline in preallocated pool: player -> remaining corridor vertices -> exact target stall
    local poly = _activePolyScratch
    local n = 1
    local slot = _activePolyPool[n]
    slot[1], slot[2], slot[3] = pwx, pwy, pwz
    poly[n] = slot

    for idx = nextIdx, #nodes do
        local wn = nodes[idx]
        -- Skip the final recorded endpoint if it's almost identical to the exact target trader
        if idx == #nodes and Dist2DCm(wn[1], wn[3], target.wx, target.wz) <= 600 then
            break
        end
        n = n + 1
        slot = _activePolyPool[n]
        if not slot then
            slot = { 0, 0, 0 }
            _activePolyPool[n] = slot
        end
        slot[1], slot[2], slot[3] = wn[1], wn[2] or pwy, wn[3]
        poly[n] = slot
    end

    n = n + 1
    slot = _activePolyPool[n]
    if not slot then
        slot = { 0, 0, 0 }
        _activePolyPool[n] = slot
    end
    slot[1], slot[2], slot[3] = target.wx, targetWy, target.wz
    poly[n] = slot

    for k = n + 1, #poly do
        poly[k] = nil
    end

    if n <= 2 then
        return FillFallbackPoly(pwx, pwy, pwz, target.wx, targetWy, target.wz)
    end

    -- Guard: never steer along a corridor that is wildly longer (>2.6x + 60m) than direct when on the same plane
    local polyLenM = PolylineLengthMeters(poly)
    local directM = directHorizCm / 100
    if directVertCm <= 300 and polyLenM > (directM * 2.6 + 60) then
        return FillFallbackPoly(pwx, pwy, pwz, target.wx, targetWy, target.wz)
    end

    meta.remainingWaypoints = n - 2
    meta.pathLengthM = polyLenM
    return poly, meta
end

-- Sample a 3D world point and horizontal segment bearing at `distCm` along `poly`.
-- Returns: wx, wy, wz, segWorldAngle (or nil if `distCm` exceeds total polyline length).
function FR:SampleNavPolylineAtDistance(poly, distCm)
    if not poly or #poly < 2 then return nil end
    local accum = 0
    for i = 1, #poly - 1 do
        local a = poly[i]
        local b = poly[i + 1]
        local vx = b[1] - a[1]
        local vy = b[2] - a[2]
        local vz = b[3] - a[3]
        local segLen = (vx * vx + vy * vy + vz * vz) ^ 0.5
        if segLen > 1e-3 then
            if accum + segLen >= distCm then
                local t = (distCm - accum) / segLen
                if t < 0 then t = 0 elseif t > 1 then t = 1 end
                local wx = a[1] + vx * t
                local wy = a[2] + vy * t
                local wz = a[3] + vz * t
                -- Matches FR:ComputeSpeedrunBearing(dx = fromX - toX, dz = fromZ - toZ)
                local segAngle = math.atan2(a[1] - b[1], a[3] - b[3])
                return wx, wy, wz, segAngle
            end
            accum = accum + segLen
        end
    end
    return nil
end

--[[ =========================================================================
     AUTO-LEARNING SPRINT RECORDER
========================================================================= ]]--

function FR:StopNavCorridorRecording(reason)
    EVENT_MANAGER:UnregisterForUpdate(RECORDER_TIMER_NAME)
    local wasActive = (self._navRecorder and self._navRecorder.active == true)
    if self._navRecorder then
        self._navRecorder.active = false
        self._navRecorder = nil
    end
    if wasActive and reason ~= "restart" and reason ~= "arrived" and reason ~= "deactivated"
        and self.UpdateWayfinderHUD and self.hud and not self.hud:IsHidden()
    then
        self:UpdateWayfinderHUD(true)
    end
end

function FR:StopNavIntraZonePortWatcher()
    EVENT_MANAGER:UnregisterForUpdate(INTRA_ZONE_PORT_TIMER)
    self._navIntraZoneWatch = nil
    self._navIntraZoneWatchGen = (self._navIntraZoneWatchGen or 0) + 1
end

-- Cancels a still-pending teleport watcher when the player cancels recall via movement/combat/death at origin.
-- Never cancels if already triggered (settling), mid-load, or already displaced >= INTRA_ZONE_JUMP_CM.
function FR:CancelPendingNavPortIfUnmoved()
    local w = self._navIntraZoneWatch
    if not w or w.triggered then return false end
    local curZoneId, pwx, pwy, pwz = 0, 0, 0, 0
    if GetUnitRawWorldPosition then
        curZoneId, pwx, pwy, pwz = GetUnitRawWorldPosition("player")
    elseif GetUnitWorldPosition then
        curZoneId, pwx, pwy, pwz = GetUnitWorldPosition("player")
    end
    if not curZoneId or curZoneId <= 0 or curZoneId ~= w.zoneId then
        return false
    end
    if not IsFiniteNumber(pwx) or not IsFiniteNumber(pwy) or not IsFiniteNumber(pwz) then
        return false
    end
    local dStep = Dist3DCm(w.lastX, w.lastY, w.lastZ, pwx, pwy, pwz)
    if dStep >= INTRA_ZONE_JUMP_CM then
        return false
    end
    local hubKey = w.hubKey
    self:StopNavIntraZonePortWatcher()
    if self._navPendingPort and self._navPendingPort.hubKey == hubKey then
        self._navPendingPort = nil
    end
    if self._speedrunPortPendingHubKey and self._speedrunPortPendingHubKey == hubKey then
        self._speedrunPortPendingHubKey = nil
    end
    return true
end

function FR:TickNavIntraZonePortWatcher()
    local w = self._navIntraZoneWatch
    if not w or w.triggered or self._navIntraZoneWatchGen ~= w.gen then
        EVENT_MANAGER:UnregisterForUpdate(INTRA_ZONE_PORT_TIMER)
        return
    end

    local nowMs = GetGameTimeMilliseconds and GetGameTimeMilliseconds() or 0
    if nowMs < (w.startMs or nowMs) or nowMs >= (w.expiresAtMs or 0) then
        self:StopNavIntraZonePortWatcher()
        return
    end

    if not self._navPendingPort or self._navPendingPort.hubKey ~= w.hubKey then
        self:StopNavIntraZonePortWatcher()
        return
    end

    local curZoneId, pwx, pwy, pwz = 0, 0, 0, 0
    if GetUnitRawWorldPosition then
        curZoneId, pwx, pwy, pwz = GetUnitRawWorldPosition("player")
    elseif GetUnitWorldPosition then
        curZoneId, pwx, pwy, pwz = GetUnitWorldPosition("player")
    end
    if not curZoneId or curZoneId <= 0 then
        return
    end
    if curZoneId ~= w.zoneId then
        self:StopNavIntraZonePortWatcher()
        return
    end
    if not IsFiniteNumber(pwx) or not IsFiniteNumber(pwy) or not IsFiniteNumber(pwz) then
        return
    end

    local dStep = Dist3DCm(w.lastX, w.lastY, w.lastZ, pwx, pwy, pwz)
    if dStep < INTRA_ZONE_JUMP_CM then
        w.lastX, w.lastY, w.lastZ = pwx, pwy, pwz
        return
    end

    w.triggered = true
    EVENT_MANAGER:UnregisterForUpdate(INTRA_ZONE_PORT_TIMER)
    local watchGen = w.gen
    local expectedZoneId = w.zoneId
    local expectedHubKey = w.hubKey

    zo_callLater(function()
        if self._navIntraZoneWatchGen ~= watchGen then return end
        local curZ, settleX, settleY, settleZ = 0, nil, nil, nil
        if GetUnitRawWorldPosition then
            curZ, settleX, settleY, settleZ = GetUnitRawWorldPosition("player")
        elseif GetUnitWorldPosition then
            curZ, settleX, settleY, settleZ = GetUnitWorldPosition("player")
        end
        curZ = tonumber(curZ) or 0
        self._navIntraZoneWatch = nil
        if curZ <= 0 or curZ ~= expectedZoneId then return end

        local pending = self._navPendingPort
        if not pending or pending.hubKey ~= expectedHubKey then return end
        self._navPendingPort = nil

        if self._speedrunPortPendingHubKey == pending.hubKey then
            self._speedrunArrivedHubKey = self._speedrunPortPendingHubKey
            self._speedrunPortPendingHubKey = nil
            self._speedrunArrivedAt = GetTimeStamp and GetTimeStamp() or 0
        end
        if self.ClearTeleportInFlightLock then
            self:ClearTeleportInFlightLock("arrived")
        end

        self._navLastIntraZoneArrival = {
            hubKey = pending.hubKey,
            zoneId = curZ,
            x = IsFiniteNumber(settleX) and settleX or nil,
            y = IsFiniteNumber(settleY) and settleY or nil,
            z = IsFiniteNumber(settleZ) and settleZ or nil,
            ms = GetGameTimeMilliseconds and GetGameTimeMilliseconds() or 0,
        }
        if self.StartNavCorridorRecording then
            self:StartNavCorridorRecording(pending.hubKey, pending.spawnKey, nil, true)
        end
        if self.UpdateWayfinderHUD then
            self:UpdateWayfinderHUD(true)
        elseif self.UpdateSpeedrunHUD then
            self:UpdateSpeedrunHUD(true)
        end
    end, INTRA_ZONE_SETTLE_MS)
end

-- Called by ExecuteHubTeleport / PortToBidStop right before initiating a fast travel / house port
function FR:NotifyNavTeleportStarted(hubKey, method)
    if not hubKey or hubKey == "" then return end
    self:StopNavIntraZonePortWatcher()
    self._navLastIntraZoneArrival = nil
    local spawnKey = "port"
    if type(method) == "table" then
        if method.kind == "house_out" then
            spawnKey = "house_" .. NormSpawnKey(method.houseId or method.name or method.shortLabel)
        elseif method.kind == "wayshrine" then
            spawnKey = "ws_" .. NormSpawnKey(method.nodeIndex or method.name or method.shortLabel)
        elseif method.kind == "player" then
            spawnKey = "plr_" .. NormSpawnKey(method.zone or "jump")
        else
            spawnKey = NormSpawnKey(method.kind or method.name)
        end
    elseif type(method) == "string" and method ~= "" then
        spawnKey = NormSpawnKey(method)
    end
    self._navPendingPort = {
        hubKey = hubKey,
        spawnKey = spawnKey,
        startedAt = GetTimeStamp and GetTimeStamp() or 0,
    }

    local startZoneId, startX, startY, startZ = 0, nil, nil, nil
    if GetUnitRawWorldPosition then
        startZoneId, startX, startY, startZ = GetUnitRawWorldPosition("player")
    elseif GetUnitWorldPosition then
        startZoneId, startX, startY, startZ = GetUnitWorldPosition("player")
    end
    if startZoneId and startZoneId > 0 and IsFiniteNumber(startX) and IsFiniteNumber(startY) and IsFiniteNumber(startZ) then
        local nowMs = GetGameTimeMilliseconds and GetGameTimeMilliseconds() or 0
        self._navIntraZoneWatch = {
            gen = self._navIntraZoneWatchGen or 0,
            hubKey = hubKey,
            spawnKey = spawnKey,
            zoneId = startZoneId,
            lastX = startX,
            lastY = startY,
            lastZ = startZ,
            startMs = nowMs,
            expiresAtMs = nowMs + INTRA_ZONE_PORT_MAX_MS,
            triggered = false,
        }
        EVENT_MANAGER:RegisterForUpdate(INTRA_ZONE_PORT_TIMER, INTRA_ZONE_PORT_TICK_MS, function()
            self:TickNavIntraZonePortWatcher()
        end)
    end
end

local function ResolveNearestHubInZone(self, curZoneId, pwx, pwy, pwz)
    if not curZoneId or curZoneId <= 0 then return nil end
    local cat = self.EnsureZoneTraderCatalog and self:EnsureZoneTraderCatalog() or nil
    if not cat or not cat.hubsByKey then return nil end

    -- If the active wayfinder hub is in this zone, prefer it directly
    local activeHub = self.GetActiveWayfinderHub and self:GetActiveWayfinderHub() or nil
    if activeHub and activeHub.hubKey then
        local h = cat.hubsByKey[activeHub.hubKey]
        if h and h.traders then
            for _, t in ipairs(h.traders) do
                local wc = self.GetKioskWorldCoord and self:GetKioskWorldCoord(t.trader) or nil
                if wc and wc.z == curZoneId and wc.wx and wc.wz then
                    local dM = Dist2DCm(pwx, pwz, wc.wx, wc.wz) / 100
                    if dM <= 450 then
                        return h, t.trader, wc, dM
                    end
                end
            end
        end
    end

    -- Otherwise find closest known hub in curZoneId within 400m
    local bestHub, bestTrader, bestWc, bestDistM = nil, nil, nil, 400
    for _, hub in pairs(cat.hubsByKey) do
        if not hub.isOutlaw then
            for _, t in ipairs(hub.traders or {}) do
                local wc = self.GetKioskWorldCoord and self:GetKioskWorldCoord(t.trader) or nil
                if wc and wc.z == curZoneId and wc.wx and wc.wz then
                    local dM = Dist2DCm(pwx, pwz, wc.wx, wc.wz) / 100
                    if dM < bestDistM then
                        bestDistM = dM
                        bestHub = hub
                        bestTrader = t.trader
                        bestWc = wc
                    end
                end
            end
        end
    end
    return bestHub, bestTrader, bestWc, bestDistM
end

function FR:PersistLearnedNavCorridor(hubKey, spawnKey, zoneId, traderName, rawNodes, durationSec)
    local sv = self:EnsureNavCorridorsState()
    if not sv or not hubKey or not spawnKey then return false, "no_state" end

    local cleanNodes = self:SimplifyNavCorridor(rawNodes, MAX_CORRIDOR_NODES)
    if #cleanNodes < 2 then return false, "too_short" end

    local totalLenM = PolylineLengthMeters(cleanNodes)
    if totalLenM < MIN_RECORD_DIST_M then
        return false, "too_short"
    end

    -- Compute geometry before filtering so stairs & short hops use appropriate thresholds
    local startNode = cleanNodes[1]
    local endNode = cleanNodes[#cleanNodes]
    local directM = Dist2DCm(startNode[1], startNode[3], endNode[1], endNode[3]) / 100
    local elevDeltaM = math.abs((endNode[2] or 0) - (startNode[2] or 0)) / 100
    local isPriorityHub = (self.CURATED_HUB_CORRIDOR_PROFILES and self.CURATED_HUB_CORRIDOR_PROFILES[hubKey] ~= nil)

    -- 1. Speed filter: reject casual bank/writ/AFK errands (relax slightly on steep stairs or short <30m hops)
    local minSpeed = (elevDeltaM >= 4.0 or directM < 30) and 1.8 or MIN_AVG_SPEED_MPS
    local avgSpeedMps = totalLenM / math.max(0.5, tonumber(durationSec) or 1)
    if avgSpeedMps < minSpeed then
        return false, "errand_too_slow"
    end

    -- 2. Detour / tortuosity guard + trivial straightaway filter
    local maxDetourRatio = isPriorityHub and 3.0 or 2.5
    local detourSlackM = isPriorityHub and 60 or 50
    if directM > 1.0 and totalLenM > (directM * maxDetourRatio + detourSlackM) then
        return false, "detour_too_long"
    end

    if #cleanNodes <= 2 and elevDeltaM < 3.0 and not isPriorityHub and directM < 28 then
        return false, "trivial_straight"
    end

    sv[hubKey] = sv[hubKey] or {}
    local existing = sv[hubKey][spawnKey]
    local baked = (self.STATIC_NAV_CORRIDORS and self.STATIC_NAV_CORRIDORS[hubKey]) and self.STATIC_NAV_CORRIDORS[hubKey][spawnKey] or nil
    local baseline = (existing and type(existing.nodes) == "table" and #existing.nodes >= 2) and existing or baked

    -- Sprawling hub cluster protection: never let a closer stall overwrite a corridor whose endpoint is >45m away!
    if baseline and type(baseline.nodes) == "table" and #baseline.nodes >= 2 then
        local bEnd = baseline.nodes[#baseline.nodes]
        if Dist2DCm(bEnd[1], bEnd[3], endNode[1], endNode[3]) > CORRIDOR_END_MATCH_CM then
            local tSlug = NormSpawnKey(traderName):sub(1, 16)
            if tSlug ~= "" then
                spawnKey = spawnKey .. "__" .. tSlug
                existing = sv[hubKey][spawnKey]
                baked = (self.STATIC_NAV_CORRIDORS and self.STATIC_NAV_CORRIDORS[hubKey]) and self.STATIC_NAV_CORRIDORS[hubKey][spawnKey] or nil
                baseline = (existing and type(existing.nodes) == "table" and #existing.nodes >= 2) and existing or baked
            end
        end
    end

    -- Fastest-clean-path policy: keep shortest clean corridor (never degrade a saved OR baked corridor)
    if baseline and type(baseline.nodes) == "table" and #baseline.nodes >= 2 then
        local oldLen = tonumber(baseline.len) or PolylineLengthMeters(baseline.nodes)
        local oldDur = tonumber(baseline.dur) or 999
        local isShorter = (totalLenM < (oldLen - 2.0))
        local isFasterSame = (totalLenM <= (oldLen + 4.0)) and (durationSec < (oldDur - 0.5))
        if not isShorter and not isFasterSame then
            return false, "not_faster"
        end
    else
        -- Named-spawn eviction protection: NEVER let casual interior/generic pos_* spawns evict ws_* or house_* spawns!
        local incomingIsNamed = IsNamedSpawnKey(spawnKey)
        local spawnCount = 0
        local oldestUnnamedKey, oldestUnnamedTs = nil, 1e18
        local oldestAnyKey, oldestAnyTs = nil, 1e18
        for sk, rec in pairs(sv[hubKey]) do
            spawnCount = spawnCount + 1
            local ts = tonumber(rec and rec.ts) or 0
            if ts < oldestAnyTs then
                oldestAnyTs = ts
                oldestAnyKey = sk
            end
            if not IsNamedSpawnKey(sk) and ts < oldestUnnamedTs then
                oldestUnnamedTs = ts
                oldestUnnamedKey = sk
            end
        end
        if spawnCount >= MAX_SPAWNS_PER_HUB then
            if oldestUnnamedKey then
                sv[hubKey][oldestUnnamedKey] = nil
            elseif incomingIsNamed and oldestAnyKey then
                sv[hubKey][oldestAnyKey] = nil
            else
                return false, "named_slots_full"
            end
        end
    end

    sv[hubKey][spawnKey] = {
        z = zoneId,
        len = math.floor(totalLenM * 10 + 0.5) / 10,
        dur = math.floor((durationSec or 0) * 10 + 0.5) / 10,
        trader = traderName or "",
        ts = GetTimeStamp and GetTimeStamp() or 0,
        nodes = cleanNodes,
    }

    if self.MarkSavedVarsDirty then
        self:MarkSavedVarsDirty("nav_corridor")
    end
    self._wayfinderGpsLastState = nil
    return true, {
        nodes = #cleanNodes,
        lengthM = sv[hubKey][spawnKey].len,
        durationSec = sv[hubKey][spawnKey].dur,
        improved = (existing ~= nil),
    }
end

function FR:CompleteNavCorridorRecording(arrivedTrader, targetWx, targetWy, targetWz, resolvedHubKey, resolvedCity)
    local rec = self._navRecorder
    if not rec or not rec.active then return false end

    local nodes = rec.crumbs or {}
    if targetWx and targetWz then
        nodes[#nodes + 1] = { targetWx, targetWy or rec.lastY or 0, targetWz }
    end
    local nowMs = GetGameTimeMilliseconds and GetGameTimeMilliseconds() or 0
    local durSec = math.max(0.5, (nowMs - (rec.moveStartMs or rec.startMs or nowMs)) / 1000)

    local hubKey = resolvedHubKey or rec.hubKey
    local spawnKey = rec.spawnKey
    local zoneId = rec.zoneId
    local cityLabel = resolvedCity or rec.city or hubKey
    self:StopNavCorridorRecording("arrived")
    local hudActive = (self.wayfinderMode ~= "status") and self.hud and not self.hud:IsHidden()
    if not hubKey or hubKey == "" then
        if hudActive and self.UpdateWayfinderHUD then
            self:UpdateWayfinderHUD(true)
        end
        return false
    end

    local saved, info = self:PersistLearnedNavCorridor(hubKey, spawnKey, zoneId, arrivedTrader, nodes, durSec)
    if saved and type(info) == "table" then
        self._navSessionUpdatedHubs = self._navSessionUpdatedHubs or {}
        self._navSessionUpdatedHubs[hubKey] = {
            action = info.improved and "Improved" or "Learned",
            ts = GetTimeStamp and GetTimeStamp() or 0,
            len = info.lengthM,
            nodes = info.nodes,
        }
        if hudActive and self.UpdateWayfinderHUD then
            self:UpdateWayfinderHUD(true)
        end
        if self._navLearnMappingMode or hudActive or (self.savedVars and self.savedVars.settings and self.savedVars.settings.debugMode) then
            self.PrintChat(string.format(
                "|c00FFCCNav3D Corridor %s:|r |cFFD700%s|r (%s) - |c59E08A%d pts|r, %.0fm in %.1fs",
                info.improved and "Improved" or "Learned",
                cityLabel, spawnKey, info.nodes, info.lengthM, info.durationSec
            ))
            if ZO_Alert and UI_ALERT_CATEGORY_ALERT then
                ZO_Alert(UI_ALERT_CATEGORY_ALERT, nil, string.format("|c59E08A[Nav3D]|r Path %s: %s (%.0fm, %d pts)",
                    info.improved and "Improved" or "Learned", cityLabel, info.lengthM, info.nodes))
            end
        end
    else
        if hudActive and self.UpdateWayfinderHUD then
            self:UpdateWayfinderHUD(true)
        end
        if self._navLearnMappingMode and info and info ~= "not_faster" then
            self.PrintChat(string.format("|cFFAA00Nav3D Learn skipped (%s):|r %s", tostring(cityLabel), tostring(info)))
        end
    end
    return saved
end

function FR:TickNavCorridorRecorder()
    local rec = self._navRecorder
    if not rec or not rec.active then
        EVENT_MANAGER:UnregisterForUpdate(RECORDER_TIMER_NAME)
        return
    end

    if (IsUnitInCombat and IsUnitInCombat("player")) or (IsUnitDead and IsUnitDead("player")) then
        self:StopNavCorridorRecording("combat_or_dead")
        return
    end

    local curZoneId, pwx, pwy, pwz = 0, 0, 0, 0
    if GetUnitRawWorldPosition then
        curZoneId, pwx, pwy, pwz = GetUnitRawWorldPosition("player")
    elseif GetUnitWorldPosition then
        curZoneId, pwx, pwy, pwz = GetUnitWorldPosition("player")
    end

    if not curZoneId or curZoneId ~= rec.zoneId then
        self:StopNavCorridorRecording("zone_changed")
        return
    end
    if not IsFiniteNumber(pwx) or not IsFiniteNumber(pwy) or not IsFiniteNumber(pwz) then
        return
    end

    local nowMs = GetGameTimeMilliseconds and GetGameTimeMilliseconds() or 0
    if (nowMs - (rec.startMs or nowMs)) > (MAX_RECORD_DURATION_S * 1000) then
        self:StopNavCorridorRecording("timeout")
        return
    end

    local dLast = Dist3DCm(rec.lastX, rec.lastY, rec.lastZ, pwx, pwy, pwz)
    local isMappingMode = (self._navLearnMappingMode == true)
    local isWayfinderActive = (self.wayfinderMode == "speedrun" or self.wayfinderMode == "bidtrail" or self.wayfinderMode == "zonenav")
        and self.hud and not self.hud:IsHidden()
    if dLast >= INTRA_ZONE_JUMP_CM and (isMappingMode or isWayfinderActive) then
        if self._navIntraZoneWatch then
            self:StopNavCorridorRecording("intra_zone_port_pending")
            return
        end
        -- Native World Map intra-zone teleport skips EVENT_PLAYER_ACTIVATED: restart cleanly at landing spot.
        self:StopNavCorridorRecording("intra_zone_hop")
        self:StartNavCorridorRecording(nil, nil, nil, true)
        return
    end

    local distFromStartM = Dist2DCm(rec.startX, rec.startZ, pwx, pwz) / 100
    if not rec.moveStartMs and distFromStartM >= 1.5 then
        rec.moveStartMs = nowMs
    end
    if distFromStartM > MAX_RECORD_DIST_M then
        self:StopNavCorridorRecording("wandered_far")
        return
    end

    -- Append 3D breadcrumb every 7.5m (750 cm)
    if dLast >= SAMPLE_STEP_CM then
        if #rec.crumbs >= MAX_RAW_CRUMBS then
            self:StopNavCorridorRecording("max_crumbs")
            return
        end
        rec.crumbs[#rec.crumbs + 1] = { pwx, pwy, pwz }
        rec.lastX, rec.lastY, rec.lastZ = pwx, pwy, pwz
    end

    -- Check arrival at ANY stall in this hub (within 6.5m horiz & 4.0m vertical)
    for _, st in ipairs(rec.hubStalls or {}) do
        local hDist = Dist2DCm(pwx, pwz, st.wx, st.wz)
        local vDist = math.abs(pwy - (st.wy or pwy))
        if hDist <= 650 and vDist <= 400 then
            self:CompleteNavCorridorRecording(st.trader, st.wx, st.wy, st.wz)
            return
        end
    end
end

function FR:ToggleNavLearnMappingMode(forceState)
    local nxt
    if forceState ~= nil then
        nxt = (forceState == true)
    else
        nxt = not (self._navLearnMappingMode == true)
    end
    self._navLearnMappingMode = nxt
    if nxt then
        self.PrintChat("|c59E08ANav3D Mapping Mode: ON|r - Port to any Wayshrine/House & sprint straight to traders (overland/city hubs; instanced Outlaws Refuges skipped). Type |c00FFCC/fr navlearn|r again when done.")
        self:StartNavCorridorRecording(nil, nil, nil, true)
    else
        self:StopNavCorridorRecording("mapping_mode_off")
        self.PrintChat("|cFFAA00Nav3D Mapping Mode: OFF|r - Casual play stays 100% quiet (corridors only learn during active Wayfinder runs or Fissal ports).")
    end
    return nxt
end

function FR:StartNavCorridorRecording(hubKey, spawnKey, forceCity, allowBlind)
    local settings = (self.savedVars and self.savedVars.settings) or {}
    if settings.navCorridorAutoLearn == false and not self._navLearnMappingMode then return false end
    if (IsUnitInCombat and IsUnitInCombat("player")) or (IsUnitDead and IsUnitDead("player")) then
        return false
    end

    local curZoneId, pwx, pwy, pwz = 0, 0, 0, 0
    if GetUnitRawWorldPosition then
        curZoneId, pwx, pwy, pwz = GetUnitRawWorldPosition("player")
    elseif GetUnitWorldPosition then
        curZoneId, pwx, pwy, pwz = GetUnitWorldPosition("player")
    end
    if not curZoneId or curZoneId <= 0 or not IsFiniteNumber(pwx) or not IsFiniteNumber(pwy) or not IsFiniteNumber(pwz) then return false end

    local pinnedByPort = (hubKey ~= nil and hubKey ~= "")
    local cat = self.EnsureZoneTraderCatalog and self:EnsureZoneTraderCatalog() or nil
    local hub = (hubKey and cat and cat.hubsByKey) and cat.hubsByKey[hubKey] or nil
    if not hub then
        local foundHub = ResolveNearestHubInZone(self, curZoneId, pwx, pwy, pwz)
        hub = foundHub
        hubKey = hub and hub.hubKey or hubKey
    end
    if hub and hub.isOutlaw then return false end

    -- Collect all known 3D stall coordinates in this hub (same zoneId)
    local hubStalls = {}
    local minStartDistM = 1e9
    if hub then
        for _, t in ipairs(hub.traders or {}) do
            local wc = self.GetKioskWorldCoord and self:GetKioskWorldCoord(t.trader) or nil
            if wc and wc.z == curZoneId and wc.wx and wc.wz then
                local dM = Dist2DCm(pwx, pwz, wc.wx, wc.wz) / 100
                if dM < minStartDistM then minStartDistM = dM end
                hubStalls[#hubStalls + 1] = {
                    trader = t.trader,
                    wx = wc.wx,
                    wy = wc.wy or pwy,
                    wz = wc.wz,
                }
            end
        end
    end

    -- If known stall coords exist, require sane 18m..450m start distance.
    -- In blind/mapping mode when not pinned by a Fissal port, standing near an unrelated mapped hub
    -- switches to blind mode instead of aborting so Visit #1 on an unmapped hub within 400m still records!
    local blindMode = false
    if #hubStalls > 0 then
        if minStartDistM < MIN_RECORD_DIST_M or minStartDistM > 450 then
            if allowBlind == true and not pinnedByPort then
                blindMode = true
                hubKey = nil
                hubStalls = {}
            else
                return false
            end
        end
    elseif allowBlind == true then
        blindMode = true
    else
        return false
    end

    if not spawnKey or spawnKey == "" then
        spawnKey = string.format("pos_%d_%d", math.floor(pwx / 2500), math.floor(pwz / 2500))
    end

    if hubKey and hubKey ~= "" then
        self._navLastArrival = {
            hubKey = hubKey,
            spawnKey = spawnKey,
            zoneId = curZoneId,
            ts = GetTimeStamp and GetTimeStamp() or 0,
        }
    end

    self:StopNavCorridorRecording("restart")
    self._navRecorder = {
        active = true,
        blindMode = blindMode,
        pinnedByPort = pinnedByPort,
        hubKey = hubKey,
        city = forceCity or (not blindMode and hub and hub.city) or hubKey or "",
        spawnKey = spawnKey,
        zoneId = curZoneId,
        startX = pwx,
        startY = pwy,
        startZ = pwz,
        lastX = pwx,
        lastY = pwy,
        lastZ = pwz,
        startMs = GetGameTimeMilliseconds and GetGameTimeMilliseconds() or 0,
        moveStartMs = nil,
        crumbs = { { pwx, pwy, pwz } },
        hubStalls = hubStalls,
    }

    EVENT_MANAGER:RegisterForUpdate(RECORDER_TIMER_NAME, RECORDER_TICK_MS, function()
        self:TickNavCorridorRecorder()
    end)
    if self.UpdateWayfinderHUD and self.hud and not self.hud:IsHidden() then
        self:UpdateWayfinderHUD(true)
    end
    return true
end

function FR:OnNavCorridorPlayerActivated(initial)
    self:StopNavIntraZonePortWatcher()
    if initial then
        self._navLastIntraZoneArrival = nil
    elseif not self._navPendingPort and self._navLastIntraZoneArrival then
        local lastArr = self._navLastIntraZoneArrival
        local curZoneId, pwx, pwy, pwz = 0, nil, nil, nil
        if GetUnitRawWorldPosition then
            curZoneId, pwx, pwy, pwz = GetUnitRawWorldPosition("player")
        elseif GetUnitWorldPosition then
            curZoneId, pwx, pwy, pwz = GetUnitWorldPosition("player")
        end
        curZoneId = tonumber(curZoneId) or 0
        local nowMs = GetGameTimeMilliseconds and GetGameTimeMilliseconds() or 0
        local withinSettlePos = true
        if IsFiniteNumber(lastArr.x) and IsFiniteNumber(lastArr.y) and IsFiniteNumber(lastArr.z)
            and IsFiniteNumber(pwx) and IsFiniteNumber(pwy) and IsFiniteNumber(pwz)
        then
            withinSettlePos = Dist3DCm(lastArr.x, lastArr.y, lastArr.z, pwx, pwy, pwz) < INTRA_ZONE_JUMP_CM
        end
        self._navLastIntraZoneArrival = nil
        if curZoneId > 0 and curZoneId == lastArr.zoneId
            and withinSettlePos
            and nowMs >= (lastArr.ms or nowMs) and (nowMs - (lastArr.ms or nowMs)) <= 1500
        then
            return
        end
    end
    self:StopNavCorridorRecording("activated")
    local pending = self._navPendingPort
    self._navPendingPort = nil

    local nowTs = GetTimeStamp and GetTimeStamp() or 0
    local usePending = pending and pending.hubKey and (nowTs - (pending.startedAt or 0) <= 60)
    local isWayfinderActive = (self.wayfinderMode == "speedrun" or self.wayfinderMode == "bidtrail" or self.wayfinderMode == "zonenav")
        and self.hud and not self.hud:IsHidden()
    local isMappingMode = (self._navLearnMappingMode == true)

    -- Casual-play zero-pollution gate: NEVER record background corridors during casual [Status] play!
    -- Only auto-record when arriving via Fissal Port, actively running Wayfinder HUD, or /fr navlearn mapping mode.
    if not usePending and not isWayfinderActive and not isMappingMode then
        return
    end

    -- Generation guard ensures toggling /fr navlearn OFF during the 350ms settle never starts a stale recording
    self._navActGen = (self._navActGen or 0) + 1
    local gen = self._navActGen
    zo_callLater(function()
        if self._navActGen ~= gen then return end
        if usePending then
            self:StartNavCorridorRecording(pending.hubKey, pending.spawnKey, nil, true)
        elseif not initial then
            local stillMapping = (self._navLearnMappingMode == true)
            local stillWayfinder = (self.wayfinderMode == "speedrun" or self.wayfinderMode == "bidtrail" or self.wayfinderMode == "zonenav")
                and self.hud and not self.hud:IsHidden()
            if stillMapping or stillWayfinder then
                self:StartNavCorridorRecording(nil, nil, nil, stillMapping or stillWayfinder)
            end
        end
    end, 350)
end

-- Hook kiosk interaction so talking directly to a trader completes any active sprint recording immediately
-- (including blind Visit #1 recordings on previously unmapped hubs!)
function FR:OnNavCorridorKioskInteract(traderName)
    local rec = self._navRecorder
    if not rec or not rec.active then return end
    local curZoneId, pwx, pwy, pwz = 0, 0, 0, 0
    if GetUnitRawWorldPosition then
        curZoneId, pwx, pwy, pwz = GetUnitRawWorldPosition("player")
    elseif GetUnitWorldPosition then
        curZoneId, pwx, pwy, pwz = GetUnitWorldPosition("player")
    end
    if curZoneId ~= rec.zoneId then return end

    -- Resolve canonical hub from the interacted trader NPC
    local res = (traderName and traderName ~= "" and self.ResolveCanonicalKiosk) and self:ResolveCanonicalKiosk(traderName) or nil
    if res and res.matchedDirectory then
        local dir = self.KIOSK_DIRECTORY and self.KIOSK_DIRECTORY[res.trader]
        if dir and dir.isOutlaw then
            self:StopNavCorridorRecording("outlaw_interact")
            return
        end
        local resolvedHubKey = (res.zone and res.city) and (string.lower(res.zone) .. "|" .. string.lower(res.city)) or rec.hubKey
        local resolvedCity = res.city or rec.city
        if rec.blindMode or not rec.pinnedByPort or not rec.hubKey or rec.hubKey == resolvedHubKey then
            local wc = self.GetKioskWorldCoord and self:GetKioskWorldCoord(res.trader) or nil
            local tx = (wc and wc.z == curZoneId and wc.wx) or pwx
            local ty = (wc and wc.z == curZoneId and wc.wy) or pwy
            local tz = (wc and wc.z == curZoneId and wc.wz) or pwz
            if Dist2DCm(pwx, pwz, tx, tz) <= 1200 then
                self:CompleteNavCorridorRecording(res.trader, tx, ty, tz, resolvedHubKey, resolvedCity)
                return
            end
        end
    end

    -- Fallback: check if player is within 12m of any recorded hub stall
    for _, st in ipairs(rec.hubStalls or {}) do
        if Dist2DCm(pwx, pwz, st.wx, st.wz) <= 1200 then
            self:CompleteNavCorridorRecording(st.trader, st.wx, st.wy, st.wz)
            return
        end
    end
end

--[[ =========================================================================
     /fr exportnav SERIALIZER & COPY-PASTE EXPORT MODAL
========================================================================= ]]--

local function EscapeLuaStr(s)
    return tostring(s or ""):gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\r", ""):gsub("\n", " ")
end

function FR:BuildNavCorridorsLuaExport()
    local sv = self.savedVars and self.savedVars.navCorridors
    if type(sv) ~= "table" then
        return "-- No learned 3D corridors in SavedVariables yet.\n-- Sprint from any hub Wayshrine/House to its Guild Traders to auto-learn!\nFR.STATIC_NAV_CORRIDORS = {}\n", 0, 0
    end

    local hubKeys = {}
    for hk, spawns in pairs(sv) do
        if type(spawns) == "table" and next(spawns) ~= nil then
            hubKeys[#hubKeys + 1] = hk
        end
    end
    table.sort(hubKeys)

    local lines = {
        "-- Generated by FissalRelay /fr exportnav (bake into FissalRelay_NavCorridors.lua)",
        "FR.STATIC_NAV_CORRIDORS = {",
    }
    local hubCount, pathCount = 0, 0
    for _, hk in ipairs(hubKeys) do
        local spawns = sv[hk]
        local spawnKeys = {}
        for sk, rec in pairs(spawns) do
            if type(rec) == "table" and type(rec.nodes) == "table" and #rec.nodes >= 2 then
                spawnKeys[#spawnKeys + 1] = sk
            end
        end
        table.sort(spawnKeys)
        if #spawnKeys > 0 then
            hubCount = hubCount + 1
            lines[#lines + 1] = string.format('    ["%s"] = {', EscapeLuaStr(hk))
            for _, sk in ipairs(spawnKeys) do
                local rec = spawns[sk]
                pathCount = pathCount + 1
                local pts = {}
                for _, pt in ipairs(rec.nodes) do
                    pts[#pts + 1] = string.format("{%d,%d,%d}", math.floor(pt[1] or 0), math.floor(pt[2] or 0), math.floor(pt[3] or 0))
                end
                local zNum = tonumber(rec.z)
                local lenNum = tonumber(rec.len)
                local durNum = tonumber(rec.dur)
                if not zNum or zNum ~= zNum or zNum == math.huge or zNum == -math.huge then zNum = 0 end
                if not lenNum or lenNum ~= lenNum or lenNum == math.huge or lenNum == -math.huge then lenNum = 0 end
                if not durNum or durNum ~= durNum or durNum == math.huge or durNum == -math.huge then durNum = 0 end
                lines[#lines + 1] = string.format(
                    '        ["%s"] = { z = %d, len = %.1f, dur = %.1f, trader = "%s", nodes = { %s } },',
                    EscapeLuaStr(sk),
                    math.floor(zNum),
                    lenNum,
                    durNum,
                    EscapeLuaStr(rec.trader or ""),
                    table.concat(pts, ", ")
                )
            end
            lines[#lines + 1] = "    },"
        end
    end
    lines[#lines + 1] = "}"

    return table.concat(lines, "\n") .. "\n", hubCount, pathCount
end

-- Plain UTF-8 byte-boundary truncation for raw Lua source text (never interprets '|' as ESO markup,
-- because hub keys such as "deshaan|tal'deic grounds" contain literal '|t' sequences).
local function TruncatePlainUtf8(str, maxBytes)
    if not str then return "" end
    str = tostring(str)
    local rawMax = tonumber(maxBytes)
    if not rawMax or rawMax ~= rawMax or rawMax == math.huge or rawMax == -math.huge then
        return ""
    end
    maxBytes = math.floor(rawMax)
    if maxBytes <= 0 then return "" end
    if #str <= maxBytes then return str end

    local len = #str
    local i = 1
    local bestCut = 0
    while i <= len do
        local b = string.byte(str, i)
        local charLen = 1
        if b >= 0xF0 then
            charLen = 4
        elseif b >= 0xE0 then
            charLen = 3
        elseif b >= 0xC0 then
            charLen = 2
        end
        local unitEnd = i + charLen - 1
        if unitEnd > len or unitEnd > maxBytes then
            break
        end
        bestCut = unitEnd
        i = unitEnd + 1
    end
    return (bestCut > 0) and string.sub(str, 1, bestCut) or ""
end

function FR:ShowNavCorridorExportModal()
    local luaText, hubCount, pathCount = self:BuildNavCorridorsLuaExport()
    local wm = WINDOW_MANAGER
    if not wm then
        self.PrintChat(string.format("Nav3D Export: %d corridor(s) across %d hub(s) stored in SavedVariables.navCorridors.", pathCount, hubCount))
        return
    end

    if not self.navExportModal then
        local modal = wm:CreateTopLevelWindow("FissalRelay_NavExportModal")
        modal:SetDimensions(620, 380)
        modal:SetAnchor(CENTER, GuiRoot, CENTER, 0, -20)
        modal:SetClampedToScreen(true)
        modal:SetMouseEnabled(true)
        modal:SetMovable(true)
        if self.ApplyPopupDrawOrder then
            self:ApplyPopupDrawOrder(modal, DT_HIGH, (self.POPUP_DRAW_LEVELS and self.POPUP_DRAW_LEVELS.navExportModal) or 10000)
        else
            if modal.SetDrawTier and DT_HIGH then modal:SetDrawTier(DT_HIGH) end
            if modal.SetDrawLayer and DL_CONTROLS then modal:SetDrawLayer(DL_CONTROLS) end
            if modal.SetDrawLevel then modal:SetDrawLevel(10000) end
        end
        modal:SetHidden(true)

        local bg = wm:CreateControl("$(parent)_Bg", modal, CT_BACKDROP)
        bg:SetAnchorFill()
        bg:SetCenterColor(0.05, 0.05, 0.08, 0.97)
        bg:SetEdgeColor(0.0, 0.85, 0.90, 1.0)
        bg:SetEdgeTexture("", 8, 2, 0)

        local title = wm:CreateControl("$(parent)_Title", modal, CT_LABEL)
        title:SetAnchor(TOPLEFT, modal, TOPLEFT, 14, 10)
        title:SetAnchor(TOPRIGHT, modal, TOPRIGHT, -38, 10)
        title:SetMaxLineCount(1)
        title:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
        title:SetFont("ZoFontGameBold")
        title:SetText("|cFF9900NAV3D v2|r  |c00FFCCCORRIDOR EXPORT (/fr exportnav)|r")

        local closeBtn = wm:CreateControl("$(parent)_Close", modal, CT_BUTTON)
        closeBtn:SetAnchor(TOPRIGHT, modal, TOPRIGHT, -10, 8)
        closeBtn:SetDimensions(22, 22)
        closeBtn:SetFont("ZoFontGameBold")
        closeBtn:SetNormalFontColor(0.75, 0.75, 0.75, 1)
        closeBtn:SetMouseOverFontColor(1, 0.35, 0.35, 1)
        closeBtn:SetText("X")
        closeBtn:SetHandler("OnClicked", function() modal:SetHidden(true) end)

        local sub = wm:CreateControl("$(parent)_Sub", modal, CT_LABEL)
        sub:SetAnchor(TOPLEFT, modal, TOPLEFT, 14, 34)
        sub:SetAnchor(TOPRIGHT, modal, TOPRIGHT, -14, 34)
        sub:SetMaxLineCount(1)
        sub:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
        sub:SetFont("ZoFontGameSmall")
        sub:SetColor(0.78, 0.85, 0.90, 1)
        modal.subLbl = sub

        local editBg = wm:CreateControl("$(parent)_EditBg", modal, CT_BACKDROP)
        editBg:SetAnchor(TOPLEFT, modal, TOPLEFT, 14, 58)
        editBg:SetAnchor(BOTTOMRIGHT, modal, BOTTOMRIGHT, -14, -48)
        editBg:SetCenterColor(0.03, 0.03, 0.05, 0.96)
        editBg:SetEdgeColor(0.25, 0.45, 0.50, 0.85)
        editBg:SetEdgeTexture("", 8, 1, 0)

        local eb = wm:CreateControl("$(parent)_EditBox", editBg, CT_EDITBOX)
        eb:SetAnchor(TOPLEFT, editBg, TOPLEFT, 8, 6)
        eb:SetAnchor(BOTTOMRIGHT, editBg, BOTTOMRIGHT, -8, -6)
        eb:SetFont("ZoFontGameSmall")
        eb:SetMultiLine(true)
        eb:SetMaxInputChars(32000)
        eb:SetMouseEnabled(true)
        eb:SetHandler("OnTextChanged", function(ctrl)
            -- Guard against accidental backspace/typing while preserving SelectAll + Ctrl+C focus
            if not modal._settingExportText and modal._lastExportText and ctrl:GetText() ~= modal._lastExportText then
                modal._settingExportText = true
                ctrl:SetText(modal._lastExportText)
                modal._settingExportText = false
            end
        end)
        eb:SetHandler("OnEscape", function(ctrl)
            ctrl:LoseFocus()
            modal:SetHidden(true)
        end)
        modal.editBox = eb

        local selBtn = wm:CreateControl("$(parent)_SelectBtn", modal, CT_BUTTON)
        selBtn:SetAnchor(BOTTOMLEFT, modal, BOTTOMLEFT, 14, -12)
        selBtn:SetDimensions(150, 26)
        selBtn:SetFont("ZoFontGameBold")
        selBtn:SetText("Select All (Ctrl+C)")
        if self.StyleTactileButton then
            self:StyleTactileButton(selBtn, {
                normalBg = { 0.04, 0.16, 0.16, 0.95 },
                hoverBg = { 0.07, 0.24, 0.24, 1.0 },
                normalEdge = { 0.0, 0.85, 0.85, 0.92 },
                hoverEdge = { 0.30, 1.0, 1.0, 1.0 },
                normalTextColor = { 0.35, 1.0, 0.95, 1 },
                hoverTextColor = { 1, 1, 1, 1 },
            })
        end
        selBtn:SetHandler("OnClicked", function()
            eb:TakeFocus()
            if eb.SelectAll then eb:SelectAll() end
        end)

        local doneBtn = wm:CreateControl("$(parent)_DoneBtn", modal, CT_BUTTON)
        doneBtn:SetAnchor(BOTTOMRIGHT, modal, BOTTOMRIGHT, -14, -12)
        doneBtn:SetDimensions(100, 26)
        doneBtn:SetFont("ZoFontGameBold")
        doneBtn:SetText("Close")
        if self.StyleTactileButton then
            self:StyleTactileButton(doneBtn, {
                normalBg = { 0.10, 0.10, 0.14, 0.92 },
                hoverBg = { 0.18, 0.18, 0.24, 0.98 },
                normalEdge = { 0.45, 0.45, 0.55, 0.80 },
                hoverEdge = { 0.85, 0.85, 0.95, 1.0 },
            })
        end
        doneBtn:SetHandler("OnClicked", function() modal:SetHidden(true) end)

        self.navExportModal = modal
    end

    if self.EnsureEscCloseHook then self:EnsureEscCloseHook() end
    local maxChars = (self.navExportModal.editBox.GetMaxInputChars and self.navExportModal.editBox:GetMaxInputChars()) or 32000
    local displayText = luaText
    if #luaText > maxChars then
        displayText = TruncatePlainUtf8(luaText, maxChars)
        self.navExportModal.subLbl:SetText(string.format(
            "|cFF5555[TRUNCATED: showing %d of %d bytes]|r  |  Read SavedVariables.navCorridors directly for full export",
            #displayText, #luaText
        ))
    else
        self.navExportModal.subLbl:SetText(string.format(
            "Learned: |c59E08A%d corridor(s)|r across |cFFD700%d hub(s)|r  |  Press Ctrl+A then Ctrl+C to bake into FissalRelay_NavCorridors.lua",
            pathCount, hubCount
        ))
    end
    self.navExportModal._settingExportText = true
    self.navExportModal.editBox:SetText(displayText)
    -- Store the exact text retained by editBox (handles platform truncation or newline normalization)
    self.navExportModal._lastExportText = (self.navExportModal.editBox.GetText and self.navExportModal.editBox:GetText()) or displayText
    self.navExportModal._settingExportText = false
    self.navExportModal:SetHidden(false)
    local navLvl = (self.POPUP_DRAW_LEVELS and self.POPUP_DRAW_LEVELS.navExportModal) or 10000
    if self.ApplyPopupDrawOrder then
        self:ApplyPopupDrawOrder(self.navExportModal, DT_HIGH, navLvl)
    end
    local blockedByHigher = (self.IsHigherPopupOpen and self:IsHigherPopupOpen(navLvl, self.navExportModal))
        or (self.confirmModal and (not self.confirmModal:IsHidden()))
    if not blockedByHigher then
        self.navExportModal.editBox:TakeFocus()
        if self.navExportModal.editBox.SelectAll then
            self.navExportModal.editBox:SelectAll()
        end
    end

    self.PrintChat(string.format(
        "|c00FFCCNav3D Export:|r %d learned corridor(s) across %d hub(s) ready to copy (also persisted in SavedVariables.navCorridors).",
        pathCount, hubCount
    ))
end

function FR:ClearLearnedNavCorridors(targetArg)
    local sv = self:EnsureNavCorridorsState()
    if not sv then return end
    local arg = string.lower(tostring(targetArg or "")):gsub("^%s+", ""):gsub("%s+$", "")
    if arg == "all" then
        self.savedVars.navCorridors = {}
        if self.MarkSavedVarsDirty then self:MarkSavedVarsDirty("nav_corridor_clear") end
        self._wayfinderGpsLastState = nil
        self.PrintChat("|cFFAA00Nav3D Corridors:|r Cleared all learned sprint corridors.")
        return
    end

    local hub = self.GetActiveWayfinderHub and self:GetActiveWayfinderHub() or nil
    local hubKey = hub and hub.hubKey or nil
    if not hubKey then
        local curZoneId, pwx, pwy, pwz = 0, 0, 0, 0
        if GetUnitRawWorldPosition then
            curZoneId, pwx, pwy, pwz = GetUnitRawWorldPosition("player")
        elseif GetUnitWorldPosition then
            curZoneId, pwx, pwy, pwz = GetUnitWorldPosition("player")
        end
        local nearHub = ResolveNearestHubInZone(self, curZoneId, pwx, pwy, pwz)
        hubKey = nearHub and nearHub.hubKey or nil
    end
    if hubKey and sv[hubKey] then
        sv[hubKey] = nil
        if self.MarkSavedVarsDirty then self:MarkSavedVarsDirty("nav_corridor_clear") end
        self._wayfinderGpsLastState = nil
        self.PrintChat(string.format("|cFFAA00Nav3D Corridors:|r Cleared learned corridor(s) for |cFFD700%s|r - sprint from spawn to re-learn!", hubKey))
    else
        self.PrintChat("|cFFAA00Nav3D Corridors:|r No learned corridor found for current hub (use |c00FFCC/fr navclear all|r to clear all).")
    end
end

-- Event hooks for automatic corridor learning lifecycle
EVENT_MANAGER:RegisterForEvent("FissalRelay_NavCorridorAct", EVENT_PLAYER_ACTIVATED, function(_, initial)
    FR:OnNavCorridorPlayerActivated(initial)
end)

if EVENT_PLAYER_DEACTIVATED then
    EVENT_MANAGER:RegisterForEvent("FissalRelay_NavCorridorDeact", EVENT_PLAYER_DEACTIVATED, function()
        FR:StopNavIntraZonePortWatcher()
        FR:StopNavCorridorRecording("deactivated")
    end)
end

-- NOTE: Kiosk interaction completion is invoked cleanly from FissalRelay_KioskRecon.lua (after SaveInPersonWorldCoords)
-- and FissalRelay.lua OnOpenTradingHouse so Visit #1 world coords are persisted before corridor completion.
