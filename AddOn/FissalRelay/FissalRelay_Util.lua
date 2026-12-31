--[[
    FissalRelay_Util.lua
    Canonical Shared Constants, String/Color Sanitizers, Formatting & Kiosk Helpers
    Crafted by Echo & Fissal for Fissal Relay and the Redfur Guilds.

    Loaded immediately after FissalRelay.lua initializes FissalRelay (FR).
]]--

FissalRelay = FissalRelay or {}
local FR = FissalRelay

--[[ =========================================================================
     CANONICAL GUILD IDENTIFIERS & CONSTANTS
========================================================================= ]]--

FR.REDFUR_POST_ID    = 788815
FR.REDFUR_CARAVAN_ID = 822467
FR.REDFUR_DEALERS_ID = 865409
FR.TROLL_GUILD_ID    = 536021
FR.TROLL_GUILD_NAME  = "Available Trader Kiosk"

FR.REDFUR_GUILD_IDS = {
    post    = 788815,
    caravan = 822467,
    dealers = 865409,
}

FR.REDFUR_GUILDS = {
    [788815] = {
        key        = "post",
        id         = 788815,
        name       = "Redfur Trading Post",
        shortName  = "Post",
        badgeColor = "FFD700",
        tierRank   = 2,
        order      = 1,
    },
    [822467] = {
        key        = "caravan",
        id         = 822467,
        name       = "Redfur Trading Caravan",
        shortName  = "Caravan",
        badgeColor = "FF9900",
        tierRank   = 1,
        order      = 3,
    },
    [865409] = {
        key        = "dealers",
        id         = 865409,
        name       = "Redfur Dealers",
        shortName  = "Dealers",
        badgeColor = "00FFCC",
        tierRank   = 3,
        order      = 2,
    },
}

--[[ =========================================================================
     STRING, COLOR & NUMERIC HELPERS
========================================================================= ]]--

function FR.ColorText(text, colorHex)
    return string.format("|c%s%s|r", colorHex or "FF9900", tostring(text or ""))
end

function FR.CleanEsoStr(str)
    if not str or type(str) ~= "string" then return "" end
    local cleaned = str:gsub("%^[A-Za-z]+", ""):gsub("^%s+", ""):gsub("%s+$", "")
    return cleaned
end

function FR.NormKey(str)
    if not str or type(str) ~= "string" then return "" end
    local s = FR.CleanEsoStr(str):lower()
    s = s:gsub("['\226\128\153`%-]", "")
    s = s:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    return s
end

function FR.TruncateLabel(str, maxLen)
    str = tostring(str or "")
    local limit = tonumber(maxLen) or 32
    if #str <= limit then return str end
    return str:sub(1, math.max(1, limit - 2)) .. ".."
end

-- Strips ESO color, texture, and hyperlink markup.
-- Optional second arg `textureRepl` (default "") lets note parsers replace inline icons with spaces.
function FR.StripColorCodes(str, textureRepl)
    if not str or str == "" then return "" end
    local s = tostring(str)
    local repl = textureRepl or ""
    s = string.gsub(s, "|H%d+:[^|]-|h(.-)|h", "%1")
    s = string.gsub(s, "|h%d+:[^|]-|h([^|]*)|h", "%1")
    s = string.gsub(s, "|[tT][%d%.%%]+:[%d%.%%]+:[^|]-|[tT]", repl)
    s = string.gsub(s, "|[cC]%x%x%x%x%x%x", "")
    s = string.gsub(s, "|[rR]", "")
    return s
end

-- ESO color tags (|cRRGGBB) do NOT nest: each new |c replaces the active color and a single |r resets it.
-- Walks sequentially (skipping escaped || pipes) so we emit at most ONE trailing |r and strip stray trailing |.
function FR.BalanceEsoColorTags(str)
    if not str or str == "" then return "" end
    local inColor = false
    local i = 1
    local len = #str
    while i <= len do
        if string.sub(str, i, i) == "|" then
            local nxt = string.sub(str, i + 1, i + 1)
            if nxt == "|" then
                i = i + 2
            elseif (nxt == "c" or nxt == "C") and string.match(string.sub(str, i + 2, i + 7), "^%x%x%x%x%x%x$") then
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
    local trailing = #(string.match(str, "|*$") or "")
    if trailing % 2 == 1 then
        str = string.sub(str, 1, -2)
    end
    if inColor then
        str = str .. "|r"
    end
    return str
end

function FR.SanitizeFiniteNonNeg(raw, maxVal)
    local n = tonumber(raw)
    if not n or n ~= n or n == math.huge or n == -math.huge or n < 0 then
        return 0
    end
    if maxVal and n > maxVal then
        return maxVal
    end
    return n
end

function FR.FormatGold(amount)
    local n = tonumber(amount)
    if not n or n ~= n or n == math.huge or n == -math.huge then
        n = 0
    end
    if ZO_LocalizeDecimalNumber then
        return ZO_LocalizeDecimalNumber(n)
    end
    local formatted = tostring(n)
    while true do
        local k
        formatted, k = string.gsub(formatted, "^(-?%d+)(%d%d%d)", "%1,%2")
        if k == 0 then break end
    end
    return formatted
end

function FR.FormatGoldShort(amt)
    local n = tonumber(amt)
    if not n or n ~= n or n == math.huge or n == -math.huge then
        n = 0
    end
    local sign = n < 0 and "-" or ""
    local absN = math.abs(n)
    if absN >= 1000000 then
        local m = absN / 1000000
        if math.abs(m - math.floor(m + 0.5)) < 0.005 then
            return sign .. string.format("%dM", math.floor(m + 0.5))
        end
        return sign .. (string.format("%.2fM", m):gsub("0M$", "M"))
    elseif absN >= 1000 then
        local k = absN / 1000
        if math.abs(k - math.floor(k + 0.5)) < 0.05 then
            return sign .. string.format("%dk", math.floor(k + 0.5))
        end
        return sign .. string.format("%.1fk", k)
    end
    return sign .. tostring(math.floor(absN))
end
FR.FormatBidGoldShort = FR.FormatGoldShort

function FR.CompareId64Strings(aStr, bStr)
    local sa = tostring(aStr or ""):gsub("^0+", "")
    local sb = tostring(bStr or ""):gsub("^0+", "")
    if #sa ~= #sb then
        return (#sa > #sb) and 1 or -1
    end
    if sa == sb then return 0 end
    return (sa > sb) and 1 or -1
end

--[[ =========================================================================
     KIOSK, RAFFLE & HUD SHARED DOMAIN HELPERS
========================================================================= ]]--

-- Single canonical location splitter used by KioskRecon, Console, UI, MotD, and BidTrail.
-- Handles "<Trader> in <Location>", "<Trader> on <Island>", and French "<Trader> a-grave <Location>".
function FR.ParseKioskLocation(raw)
    if type(raw) ~= "string" or raw == "" then return nil, nil end
    local cleaned = FR.CleanEsoStr(raw)
    if cleaned == "" then return nil, nil end
    local trader, loc = cleaned:match("^(.-)%s+[Ii][Nn]%s+(.+)$")
    if not trader then trader, loc = cleaned:match("^(.-)%s+[Oo][Nn]%s+(.+)$") end
    if not trader then trader, loc = cleaned:match("^(.-)%s+\195\160%s+(.+)$") end
    if trader and loc then
        local tTrim = trader:gsub("^%s+", ""):gsub("%s+$", "")
        local lTrim = loc:gsub("^%s+", ""):gsub("%s+$", "")
        if tTrim ~= "" then
            return tTrim, (lTrim ~= "" and lTrim or nil)
        end
    end
    return cleaned, nil
end

function FR.KioskNamesMatch(a, b)
    if not a or a == "" or not b or b == "" then return false end
    local ca = string.lower(FR.CleanEsoStr(tostring(a)))
    local cb = string.lower(FR.CleanEsoStr(tostring(b)))
    if ca == "" or cb == "" then return false end
    if ca == cb then return true end
    local ta = FR.ParseKioskLocation(ca) or ca
    local tb = FR.ParseKioskLocation(cb) or cb
    if ta == tb then return true end
    -- Match unambiguous ESO guild-history short names (e.g. "jaflinna" <-> "jaflinna snow-born")
    if (#ta >= 3 and (tb:sub(1, #ta + 1) == ta .. " " or tb:sub(1, #ta + 1) == ta .. "-"))
        or (#tb >= 3 and (ta:sub(1, #tb + 1) == tb .. " " or ta:sub(1, #tb + 1) == tb .. "-"))
    then
        return true
    end
    return false
end

local function ResolveGuildKeySafe(guildId)
    if FR.GetGuildKey then
        return FR:GetGuildKey(guildId)
    end
    local id = tonumber(guildId) or 0
    if FR.REDFUR_GUILDS[id] then
        return FR.REDFUR_GUILDS[id].key
    end
    local gName = string.lower((id > 0 and GetGuildName and GetGuildName(id)) or "")
    if gName:find("post", 1, true) then return "post" end
    if gName:find("dealer", 1, true) then return "dealers" end
    if gName:find("caravan", 1, true) then return "caravan" end
    return nil
end

function FR.IsRaffleGuildSafe(guildKeyOrId)
    if FR.IsRaffleGuild then
        return FR:IsRaffleGuild(guildKeyOrId)
    end
    local k = guildKeyOrId
    if type(k) == "number" then
        k = ResolveGuildKeySafe(k)
    elseif type(k) == "string" then
        k = string.lower(k)
    end
    return k == "post" or k == "dealers"
end

function FR.GetRaffleSplitsSafe(guildKeyOrId)
    if FR.GetRaffleSplits then
        return FR:GetRaffleSplits(guildKeyOrId)
    end
    local k = guildKeyOrId
    if type(k) == "number" then
        k = ResolveGuildKeySafe(k)
    elseif type(k) == "string" then
        k = string.lower(k)
    end
    if k == "post" then
        return { first = 0.30, second = 0.20, third = 0.10, guild = 0.40 }
    elseif k == "dealers" then
        return { first = 0.25, second = 0.15, third = 0.10, guild = 0.50 }
    end
    return nil
end

function FR.StyleHudToggleButton(self, btn, isOn, onColorRgb)
    if not btn or not self or not self.UpdateTactileTheme then return end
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
