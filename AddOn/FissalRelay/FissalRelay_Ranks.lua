--[[
    FissalRelay_Ranks.lua
    Auto-Ranker & Roster Automation Engine for Fissal's Cogwork Relay
    Crafted by Echo & Fissal for Fissal Relay and the Redfur Guilds.

    Features:
      • Multi-Tier Customizable Rank Dues Leaderboard (matching legacy AutoRanks)
      • Per-guild rank ladder configuration with customizable sales and bank dues thresholds
      • Smart Redfur defaults for Dealers (25k), Post (1 sale / 1k deposit), Caravan (1 sale)
      • Interactive [⚙ Configure Rank Dues] setup drawer with steppers and presets
      • Dynamic top-to-bottom ladder evaluation engine
      • High-safety guards:
          - Officer Immunity (GM and Officer permissions protected)
          - DNR & PERM Note Shield (skips members whose note contains 'DNR', 'PERM', 'VIP', 'CORE')
          - New Member Probation Grace Period (protects recruits within 7-day grace)
          - Self & Higher-Rank Protection (never attempts to alter self or superior ranks)
          - Demotion Step Cap & Restrict Demotions safety modes
      • Modernized scrollable list with mouse wheel support, pagination, and clean icons
      • Rich hover tooltips detailing sales volume, bank deposits, notes, and exact threshold qualification
      • Paced, ack-gated batch execution engine with live re-validation and emergency abort
      • Full slash command routing (/fissal ranks, /fr ranks, /ar)
]]--

FissalRelay = FissalRelay or {}
local FR = FissalRelay

FR.autoRankResults = {}
FR.autoRankFilteredResults = {}
FR.autoRankTasks = {}
FR.autoRankBatchRunning = false
FR.autoRankFilter = "all" -- "all", "changes", "promote", "demote", "exempt"
FR.autoRankLookbackDays = 10
FR._autoRankEvaluatedScope = nil

local function StripRankNoteColors(note)
    if not note or note == "" then return "" end
    local s = string.lower(tostring(note))
    s = string.gsub(s, "|c%x%x%x%x%x%x", "")
    s = string.gsub(s, "|r", "")
    s = string.gsub(s, "|t[%d%.%%]+:[%d%.%%]+:[^|]-|t", " ")
    s = string.gsub(s, "|h%d+:[^|]-|h([^|]*)|h", "%1")
    return s
end

-- Returns: isProtected (bool), reason (string|nil), allowPromote (bool)
local function CheckProtectedRankNote(note, protectDNR)
    local plain = StripRankNoteColors(note)
    if plain == "" then return false, nil, true end

    -- Conditional DNR or explicit No-Demote floor shields: block demotions, allow promotions
    -- Match ONLY when unless/except/to higher/only promote immediately follows DNR (whitespace/punct only),
    -- so multi-line notes like "DNR\nDon't kick unless 30d" or "DNR - paid higher raffle" stay Full Freeze.
    if protectDNR and (
        string.find(plain, "%f[%a]dnr%f[%A][%s%p]*unless%f[%A]") ~= nil
        or string.find(plain, "%f[%a]dnr%f[%A][%s%p]*except%f[%A]") ~= nil
        or string.find(plain, "%f[%a]dnr%f[%A][%s%p]*to%s+higher") ~= nil
        or string.find(plain, "%f[%a]dnr%f[%A][%s%p]*only%s+promot") ~= nil
    ) then
        return true, "DNR (No-Demote / Promote OK)", true
    end
    if string.find(plain, "no[%s%-]*demot") ~= nil
        or string.find(plain, "do not demot") ~= nil
        or string.find(plain, "don'?t demot") ~= nil
        or string.find(plain, "stays? above") ~= nil
        or string.find(plain, "isn't ranked window shopper") ~= nil
        or string.find(plain, "not ranked window shopper") ~= nil
        or string.find(plain, "never window shopper") ~= nil
    then
        return true, "No-Demote Note Shield", true
    end

    -- Full Freeze shields: block both promotions and demotions
    if protectDNR and (
        string.find(plain, "%f[%a]dnr%f[%A]") ~= nil
        or string.find(plain, "d%.%s*n%.%s*r") ~= nil
        or string.find(plain, "%f[%a]d%s+n%s+r%f[%A]") ~= nil
        or string.find(plain, "do%s*not%s*rank") ~= nil
        or string.find(plain, "don'?t%s*rank") ~= nil
        or string.find(plain, "do%s*not%s*promot") ~= nil
        or string.find(plain, "don'?t%s*promot") ~= nil
        or string.find(plain, "do%s*not%s*change%s*rank") ~= nil
        or string.find(plain, "%f[%a]no[%s%-]*rank%f[%A]") ~= nil
        or string.find(plain, "%f[%a]dnp%f[%A]") ~= nil
        or string.find(plain, "rank%s+frozen") ~= nil
        or string.find(plain, "freeze%s+rank") ~= nil
        or string.find(plain, "keep%s+rank") ~= nil
    ) then
        return true, "DNR Shield", false
    end
    if string.find(plain, "%f[%w]loa%f[%W]") ~= nil
        or string.find(plain, "%[loa%]") ~= nil
    then
        return true, "LOA (Leave of Absence)", false
    end
    if string.find(plain, "%f[%w]perm%f[%W]") ~= nil
        or string.find(plain, "%f[%w]permanent%f[%W]") ~= nil
        or string.find(plain, "%f[%w]lifetime%f[%W]") ~= nil
        or string.find(plain, "%f[%w]founder%f[%W]") ~= nil
        or string.find(plain, "%f[%w]vip%f[%W]") ~= nil
        or string.find(plain, "%f[%w]core%f[%W]") ~= nil
    then
        return true, "Permanent / VIP Note", false
    end

    return false, nil, true
end

-- Classifies a guild note for automatic DNR -> ignoredUsers migration.
-- Returns: mode ("ignore" | "nodemote" | nil), hasDnrTag (bool: eligible for note stripping)
local function ClassifyDnrMigrationNote(note)
    local plain = StripRankNoteColors(note)
    if plain == "" then return nil, false end

    local isProtected, _, allowPromote = CheckProtectedRankNote(note, true)
    if not isProtected then return nil, false end

    local hasDnrTag = (string.find(plain, "%f[%a]dnr%f[%A]") ~= nil)
        or (string.find(plain, "d%.%s*n%.%s*r") ~= nil)
        or (string.find(plain, "%f[%a]d%s+n%s+r%f[%A]") ~= nil)
        or (string.find(plain, "do%s*not%s*rank") ~= nil)
    local hasNoDemoteDirective = (string.find(plain, "no[%s%-]*demot") ~= nil)
        or (string.find(plain, "do not demot") ~= nil)
        or (string.find(plain, "don'?t demot") ~= nil)
        or (string.find(plain, "stays? above") ~= nil)
        or (string.find(plain, "isn't ranked window shopper") ~= nil)
        or (string.find(plain, "not ranked window shopper") ~= nil)
        or (string.find(plain, "never window shopper") ~= nil)

    if not hasDnrTag and not hasNoDemoteDirective then
        return nil, false
    end

    return allowPromote and "nodemote" or "ignore", hasDnrTag
end

local function PickUnusedSentinels(line)
    local chosen = {}
    local candidates = {
        1, 2, 3, 4, 5, 6, 7, 8, 11, 12,
        14, 15, 16, 17, 18, 19, 20, 21, 22, 23,
        24, 25, 26, 27, 28, 29, 30, 31, 127,
    }
    for _, b in ipairs(candidates) do
        local ch = string.char(b)
        if not string.find(line, ch, 1, true) then
            chosen[#chosen + 1] = ch
            if #chosen == 2 then
                return chosen[1], chosen[2]
            end
        end
    end
    return nil, nil
end

-- Left-to-right ESO markup tokenizer using collision-free control-byte sentinels.
-- Shields escaped || pipes, |t...|t textures, |H...|h...|h hyperlinks (incl. nested color/texture tags),
-- |cRRGGBB color opens, and |r color closes so DNR matching/trimming never corrupts markup.
local function ShieldEsoMarkup(line)
    if not string.find(line, "|", 1, true) then
        return line, nil, nil, nil
    end
    local open, close = PickUnusedSentinels(line)
    if not open then
        return nil, nil, nil, nil
    end

    local tags = {}
    local out = {}
    local len = #line
    local i = 1

    local function pushTag(kind, tok)
        tags[#tags + 1] = tok
        out[#out + 1] = open .. kind .. #tags .. close
    end

    while i <= len do
        local nextPipe = string.find(line, "|", i, true)
        if not nextPipe then
            out[#out + 1] = string.sub(line, i)
            break
        end
        if nextPipe > i then
            out[#out + 1] = string.sub(line, i, nextPipe - 1)
            i = nextPipe
        end

        local nxt = string.sub(line, i + 1, i + 1)
        if nxt == "|" then
            pushTag("P", "||")
            i = i + 2
        elseif nxt == "t" or nxt == "T" then
            local ts, te = string.find(line, "^|[tT][%d%.%%]+:[%d%.%%]+:[^|]-|[tT]", i)
            if ts then
                pushTag("#", string.sub(line, ts, te))
                i = te + 1
            else
                out[#out + 1] = "|"
                i = i + 1
            end
        elseif nxt == "h" or nxt == "H" then
            local hs, he = string.find(line, "^|[hH]%d+:[^|]-|[hH]", i)
            if hs then
                local j = he + 1
                local closePos = nil
                while j <= len do
                    if string.sub(line, j, j) == "|" then
                        local n2 = string.sub(line, j + 1, j + 1)
                        if n2 == "|" then
                            j = j + 2
                        elseif n2 == "h" or n2 == "H" then
                            if string.find(line, "^|[hH]%d+:", j) then
                                break
                            end
                            closePos = j + 1
                            break
                        elseif (n2 == "c" or n2 == "C") and string.find(line, "^|[cC]%x%x%x%x%x%x", j) then
                            j = j + 8
                        elseif n2 == "r" or n2 == "R" then
                            j = j + 2
                        elseif n2 == "t" or n2 == "T" then
                            local _, te2 = string.find(line, "^|[tT][%d%.%%]+:[%d%.%%]+:[^|]-|[tT]", j)
                            j = te2 and (te2 + 1) or (j + 1)
                        else
                            j = j + 1
                        end
                    else
                        j = j + 1
                    end
                end
                if closePos then
                    pushTag("#", string.sub(line, i, closePos))
                    i = closePos + 1
                else
                    pushTag("#", string.sub(line, i, he))
                    i = he + 1
                end
            else
                out[#out + 1] = "|"
                i = i + 1
            end
        elseif (nxt == "c" or nxt == "C") and string.find(line, "^|[cC]%x%x%x%x%x%x", i) then
            pushTag("C", string.sub(line, i, i + 7))
            i = i + 8
        elseif nxt == "r" or nxt == "R" then
            pushTag("R", string.sub(line, i, i + 1))
            i = i + 2
        else
            out[#out + 1] = "|"
            i = i + 1
        end
    end

    return table.concat(out), tags, open, close
end

local function RestoreEsoMarkup(line, tags, open, close)
    if not open or not close or not tags then return line end
    return (line:gsub(open .. "[#CRP](%d+)" .. close, function(idxStr)
        local idx = tonumber(idxStr)
        return (idx and tags[idx]) or ""
    end))
end

local function BalanceColorTagsLocal(str)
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

-- Surgically removes DNR tags/clauses from a member's guild note while preserving
-- all unrelated text (donation history, "Do not kick", signatures, VIP flags) and
-- keeping ESO markup (|c/|r/|t/|H) intact and balanced.
-- Returns: cleanedNote (string), changed (bool)
local function StripDnrFromMemberNote(rawNote)
    local src = tostring(rawNote or "")
    if src == "" then return src, false end

    local normalized = src:gsub("\r\n", "\n"):gsub("\r", "\n")
    local lines = {}
    local startIdx = 1
    while true do
        local nlIdx = string.find(normalized, "\n", startIdx, true)
        if nlIdx then
            table.insert(lines, string.sub(normalized, startIdx, nlIdx - 1))
            startIdx = nlIdx + 1
        else
            table.insert(lines, string.sub(normalized, startIdx))
            break
        end
    end

    local kept = {}
    local changed = false
    local prevStrippedBlankDnr = false

    for _, origLine in ipairs(lines) do
        local trimmed = origLine:gsub("^%s+", ""):gsub("%s+$", "")
        if trimmed == "" then
            if #kept > 0 and kept[#kept] ~= "" and not prevStrippedBlankDnr then
                table.insert(kept, "")
            end
        elseif prevStrippedBlankDnr and (
            string.match(string.lower(trimmed), "^unless%f[%A]") ~= nil
            or string.match(string.lower(trimmed), "^except%f[%A]") ~= nil
            or string.match(string.lower(trimmed), "^to%s+higher%f[%A]") ~= nil
            or string.match(string.lower(trimmed), "^only%s+promot") ~= nil
            or string.match(string.lower(trimmed), "^higher%f[%A]") ~= nil
        ) then
            changed = true
            prevStrippedBlankDnr = false
        else
            local shielded, tags, open, close = ShieldEsoMarkup(origLine)
            if not shielded then
                prevStrippedBlankDnr = false
                table.insert(kept, origLine)
            else
                local s = shielded
                local condStop = open and ("[^;,\n|" .. open .. "]*") or "[^;,\n|]*"
                -- 1. Strip conditional DNR phrases first (only when immediately adjacent to DNR; stop before markup sentinels)
                s = s:gsub("%f[%w][Dd][Nn][Rr]%f[%A][ \t%p]*[Uu][Nn][Ll][Ee][Ss][Ss]%f[%A]" .. condStop, "")
                s = s:gsub("%f[%w][Dd][Nn][Rr]%f[%A][ \t%p]*[Ee][Xx][Cc][Ee][Pp][Tt]%f[%A]" .. condStop, "")
                s = s:gsub("%f[%w][Dd][Nn][Rr]%f[%A][ \t%p]*[Tt][Oo]%s+[Hh][Ii][Gg][Hh][Ee][Rr]%f[%A]" .. condStop, "")
                s = s:gsub("%f[%w][Dd][Nn][Rr]%f[%A][ \t%p]*[Hh][Ii][Gg][Hh][Ee][Rr]%f[%A]" .. condStop, "")
                -- 2. Strip bracketed/parenthesized DNR markers (e.g. "(DNR)", "[DNR 2025]")
                s = s:gsub("%(%s*[Dd][Nn][Rr][^)%a]*%)", "")
                s = s:gsub("%[%s*[Dd][Nn][Rr][^%]]*%]", "")
                -- 3. Strip DNR + year/range (e.g. "DNR 2025-26", "DNR2026", "DNR '26")
                s = s:gsub("%f[%w][Dd][Nn][Rr]%f[%A][%s:%-/]*%d%d%d?%d?[%s%-/]*%d*", "")
                s = s:gsub("%f[%w][Dd][Nn][Rr]%f[%A][%s:%-/]*'%d%d", "")
                -- 4. Strip remaining standalone DNR / "do not rank"
                s = s:gsub("%f[%w][Dd][Nn][Rr]%f[%A]", "")
                s = s:gsub("%f[%w][Dd][Oo]%s+[Nn][Oo][Tt]%s+[Rr][Aa][Nn][Kk]%f[%A][%s:%-/]*%d*%s*[%-%d]*", "")

                if s ~= shielded then
                    changed = true
                    local cOpenPat = open and (open .. "C%d+" .. close) or nil
                    local cClosePat = open and (open .. "R%d+" .. close) or nil
                    local cPipePat = open and (open .. "P%d+" .. close) or nil
                    local hadEmptyParen = (shielded:find("%(%s*%)") ~= nil)
                    local hadEmptyBracket = (shielded:find("%[%s*%]") ~= nil)
                    local startsWithCloseColor = (cClosePat ~= nil) and (shielded:find("^%s*" .. cClosePat) ~= nil)

                    -- Convergent cleanup: collapse stacked/empty color spans, empty parens/brackets,
                    -- leading stray |r, duplicate middle separators, and orphan separators (incl. edge ||)
                    -- at outer edges or immediately inside leading open / trailing close color sentinels.
                    while true do
                        local nextS = s:gsub("%s+", " ")
                        if cOpenPat and cClosePat then
                            nextS = nextS:gsub(cOpenPat .. "%s*(" .. cOpenPat .. ")", "%1")
                            nextS = nextS:gsub("%(%s*" .. cOpenPat .. "%s*" .. cClosePat .. "%s*%)", "")
                            nextS = nextS:gsub("%[%s*" .. cOpenPat .. "%s*" .. cClosePat .. "%s*%]", "")
                            nextS = nextS:gsub(cOpenPat .. "%s*" .. cClosePat, "")
                            if not startsWithCloseColor then
                                nextS = nextS:gsub("^%s*" .. cClosePat, "")
                            end
                        end
                        if not hadEmptyParen then
                            nextS = nextS:gsub("%(%s*%)", "")
                        end
                        if not hadEmptyBracket then
                            nextS = nextS:gsub("%[%s*%]", "")
                        end
                        nextS = nextS:gsub("%s+", " ")
                        nextS = nextS:gsub("^%s*[%-/:;,|]+%s*", "")
                        nextS = nextS:gsub("%s*[%-/:;,|]+%s*$", "")
                        if cPipePat then
                            nextS = nextS:gsub("^%s*" .. cPipePat .. "%s+", "")
                            nextS = nextS:gsub("%s+" .. cPipePat .. "%s*$", "")
                        end
                        if cOpenPat and cClosePat then
                            nextS = nextS:gsub("^(" .. cOpenPat .. ")%s*[%-/:;,|]+%s*", "%1")
                            nextS = nextS:gsub("%s*[%-/:;,|]+%s*(" .. cClosePat .. ")$", "%1")
                            if cPipePat then
                                nextS = nextS:gsub("^(" .. cOpenPat .. ")%s*" .. cPipePat .. "%s+", "%1")
                                nextS = nextS:gsub("%s+" .. cPipePat .. "%s*(" .. cClosePat .. ")$", "%1")
                            end
                            nextS = nextS:gsub("^(" .. cOpenPat .. ")%s+", "%1")
                            nextS = nextS:gsub("%s+(" .. cClosePat .. ")$", "%1")
                        end
                        nextS = nextS:gsub("([%-/,;|])%s+%1", "%1")
                        nextS = nextS:gsub("^%s+", ""):gsub("%s+$", "")
                        if nextS == s then break end
                        s = nextS
                    end

                    if cOpenPat and cClosePat then
                        local visible = s:gsub(cOpenPat, ""):gsub(cClosePat, ""):gsub("%s+", "")
                        if visible == "" then
                            s = ""
                        end
                    end

                    s = RestoreEsoMarkup(s, tags, open, close)
                    if s == "" then
                        prevStrippedBlankDnr = true
                    else
                        prevStrippedBlankDnr = false
                        table.insert(kept, s)
                    end
                else
                    prevStrippedBlankDnr = false
                    table.insert(kept, origLine)
                end
            end
        end
    end

    while #kept > 0 and kept[1] == "" do
        table.remove(kept, 1)
    end
    while #kept > 0 and kept[#kept] == "" do
        table.remove(kept)
    end

    local result = table.concat(kept, "\n")
    if changed and result ~= "" then
        local balancer = FR.BalanceEsoColorTags or BalanceColorTagsLocal
        result = balancer(result)
    end
    if result == src then
        return src, false
    end
    return result, changed or (result ~= normalized)
end

FR._TestDnrHelpers = {
    CheckProtectedRankNote = CheckProtectedRankNote,
    ClassifyDnrMigrationNote = ClassifyDnrMigrationNote,
    StripDnrFromMemberNote = StripDnrFromMemberNote,
    DnrStripCases = {
        { input = "DNR unless higher", expected = "" },
        { input = "DNR, don't kick unless 30d inactive", expected = "don't kick unless 30d inactive" },
        { input = "DNR - paid higher raffle", expected = "paid higher raffle" },
        { input = "|cFF00FFDNR|r", expected = "" },
        { input = "|cFFD700DNR|r - Founder", expected = "Founder" },
        { input = "|cFFD700DNR - Founder|r", expected = "|cFFD700Founder|r" },
        { input = "|c00FFCCFounder - DNR|r", expected = "|c00FFCCFounder|r" },
        { input = "|CFF00FFDNR|R", expected = "" },
        { input = "|CFF00FFDNR|R - |C00FFCCFounder|R", expected = "|C00FFCCFounder|R" },
        { input = "|cFFD700DNR|r - |t16:16:EsoUI/Art/currency/currency_gold.dds|t 5k", expected = "|t16:16:EsoUI/Art/currency/currency_gold.dds|t 5k" },
        { input = "|cFFD700|t16:16:EsoUI/Art/currency/currency_gold.dds|t DNR|r", expected = "|cFFD700|t16:16:EsoUI/Art/currency/currency_gold.dds|t|r" },
        { input = "|H1:display:@Echo|h@Echo|h - DNR", expected = "|H1:display:@Echo|h@Echo|h" },
        { input = "DNR - |H1:display:@Echo|h@Echo|h", expected = "|H1:display:@Echo|h@Echo|h" },
        { input = "|H1:display:@DNR|h@DNR|h - Founder", expected = "|H1:display:@DNR|h@DNR|h - Founder" },
        { input = "|cFFD700DNR unless higher|r", expected = "" },
        { input = "|cFFD700DNR unless higher|r - Founder", expected = "Founder" },
        { input = "|cFFD700Founder|r", expected = "|cFFD700Founder|r" },
        { input = "|cFFD700DNR - Founder", expected = "|cFFD700Founder|r" },
        { input = "|cFFD700DNR|r\n|c00FFCCFounder|r", expected = "|c00FFCCFounder|r" },
        { input = "|cFFD700Founder - |r|cFF00FFDNR|r", expected = "|cFFD700Founder|r" },
        { input = "|cFFD700DNR|r |c00FFCC - Founder|r", expected = "|c00FFCCFounder|r" },
        { input = "Founder - |cFF00FFDNR|r - VIP", expected = "Founder - VIP" },
        { input = "|cFFD700Founder - DNR - VIP|r", expected = "|cFFD700Founder - VIP|r" },
        { input = "(|cFFD700DNR|r) Founder", expected = "Founder" },
        { input = "[|cFFD700DNR|r]", expected = "" },
        { input = "|cFFD700|cFF00FFDNR|r - Founder", expected = "Founder" },
        { input = "|cFFD700DNR|r|r - Founder", expected = "Founder" },
        { input = "|cFFD700DNR\n|c00FFCCFounder|r", expected = "|c00FFCCFounder|r" },
        { input = "|H1:item:1|h|cFFD700DNR Ring|r|h - Founder", expected = "|H1:item:1|h|cFFD700DNR Ring|r|h - Founder" },
        { input = "|h1:display:@DNR|h@DNR|h - Founder", expected = "|h1:display:@DNR|h@DNR|h - Founder" },
        { input = "||cFFD700DNR||r", expected = "||cFFD700DNR||r" },
        { input = "|||cFFD700DNR|r", expected = "||" },
        { input = "|cFFD700Founder - DNR||r", expected = "|cFFD700Founder - ||r|r" },
        { input = "Founder || DNR", expected = "Founder" },
        { input = "100% || Founder - DNR", expected = "100% || Founder" },
    },
}

local function FormatWelcomeDurationShort(secs)
    local n = tonumber(secs)
    if not n or n ~= n or n == math.huge or n == -math.huge or n <= 0 then
        n = 0
    end
    secs = math.floor(n)
    if secs >= 86400 then
        local days = math.floor(secs / 86400)
        if days >= 7 then
            local w = math.floor(days / 7)
            local remD = days % 7
            return remD > 0 and string.format("%dw %dd", w, remD) or string.format("%dw", w)
        end
        return string.format("%dd", days)
    end
    local hrs = math.max(1, math.ceil(secs / 3600))
    return string.format("%dh", hrs)
end

local function FormatWelcomeHoldSetting(gConfig)
    local holdDays = tonumber(gConfig and gConfig.welcomeHoldDays)
    if holdDays == nil then holdDays = 7 end
    if holdDays <= 0 then return "0d" end
    local unit = (gConfig and gConfig.welcomeHoldUnit == "weeks") and "weeks" or "days"
    if unit == "weeks" and (holdDays % 7 == 0) then
        return string.format("%dw", math.floor(holdDays / 7))
    end
    return string.format("%dd", math.floor(holdDays))
end

local function NormalizeAutoRankHandle(displayName)
    local bare = string.gsub(string.lower(tostring(displayName or "")), "^@", "")
    bare = string.gsub(bare, "^%s+", "")
    bare = string.gsub(bare, "%s+$", "")
    if bare == "" then return "" end
    return "@" .. bare
end

local PROBATION_STEPS = { 0, 3, 5, 7, 10, 14 }
local DEMOTE_CAP_STEPS = { 1, 2, 3, 5, 8 }
local WELCOME_DAY_STEPS = { 0, 1, 2, 3, 5, 7, 10, 14, 21, 30, 45, 60 }
local WELCOME_WEEK_STEPS = { 0, 1, 2, 3, 4, 6, 8 }

-- Standard preset stepper values
local SALES_STEPS = { 0, 1000, 5000, 10000, 25000, 50000, 100000, 250000, 500000, 1000000 }
local COUNT_STEPS = { 0, 1, 2, 3, 5, 10, 20, 50, 100 }
local DUES_STEPS = { 0, 8, 500, 1000, 2500, 5000, 10000, 20000, 25000, 50000, 100000 }

local function SanitizeNonNegInt(raw, maxVal)
    local cap = maxVal or 1e11
    local n
    if type(raw) == "string" then
        local cleaned = raw:gsub(",", ""):gsub("^%s+", ""):gsub("%s+$", "")
        if cleaned == "" or cleaned:match("^[%+%-]?0[xX]") then
            return 0
        end
        n = tonumber(cleaned)
    else
        n = tonumber(raw)
    end
    if not n or n ~= n or n == math.huge or n == -math.huge or n <= 0 then
        return 0
    end
    if n > cap then
        n = cap
    end
    return math.floor(n)
end

--[[ =========================================================================
     STATE & CONFIGURATION
========================================================================= ]]--

function FR:EnsureAutoRankState()
    if not self.savedVars then return end
    if not self.savedVars.autoRanks then
        self.savedVars.autoRanks = {
            officerImmunity = true,
            protectDNR = true,
            probationDays = 7,
            demoteCap = 1,
            restrictDemotions = false,
            lookbackDays = 10,
            updatedAt = 0,
            updatedBy = nil,
            guildConfigs = {},
        }
    end
    local ar = self.savedVars.autoRanks
    if ar.officerImmunity == nil then ar.officerImmunity = true end
    if ar.protectDNR == nil then ar.protectDNR = true end
    if ar.probationDays == nil then ar.probationDays = 7 end
    if ar.demoteCap == nil then ar.demoteCap = 1 end
    if ar.restrictDemotions == nil then ar.restrictDemotions = false end
    if ar.lookbackDays == nil then ar.lookbackDays = 10 end
    if ar.updatedAt == nil then ar.updatedAt = 0 end
    if ar.guildConfigs == nil then ar.guildConfigs = {} end
    if ar.ignoredUsers == nil then ar.ignoredUsers = {} end
    if ar.welcomeFirstSeen == nil then ar.welcomeFirstSeen = {} end
    self.autoRankLookbackDays = ar.lookbackDays
end

function FR:StampGuildRankConfigUpdated(guildId)
    if not self.savedVars or not self.savedVars.autoRanks then return end
    guildId = self:ResolveGuildId(guildId or self.rankDrawerGuildId or self.selectedGuildIndex or 1)
    if not guildId or guildId == 0 then return end
    local gKey = tostring(guildId)
    local cfg = self.savedVars.autoRanks.guildConfigs[gKey]
    if cfg then
        local now = GetTimeStamp()
        local actor = GetDisplayName() or "@Staff"
        cfg.updatedAt = now
        cfg.updatedBy = actor
        cfg.guildId = guildId
        cfg.guildName = GetGuildName(guildId) or cfg.guildName or ""
        self.savedVars.autoRanks.updatedAt = now
        self.savedVars.autoRanks.updatedBy = actor
        if self.MarkSavedVarsDirty then
            self:MarkSavedVarsDirty("rank_config")
        end
    end
end

function FR:ReconcileOfficialStaffConfig()
    if not self.savedVars then return end
    self:EnsureAutoRankState()
    if self.EnsureAutoWelcomeState then
        self:EnsureAutoWelcomeState()
    end

    local official = self.OfficialStaffConfig
    if not official then return end

    local canonicalIds = { post = 788815, dealers = 865409, caravan = 822467 }
    local canonicalNames = {
        post = "Redfur Trading Post",
        dealers = "Redfur Dealers",
        caravan = "Redfur Trading Caravan",
    }

    -- 1. Reconcile Global Auto-Rank Settings (Last-Write-Wins)
    local ar = self.savedVars.autoRanks
    if official.autoRanks and official.autoRanks.global then
        local gRemote = official.autoRanks.global
        local rTs = tonumber(gRemote.updatedAt) or 0
        if rTs > (tonumber(ar.updatedAt) or 0) then
            if gRemote.lookbackDays then ar.lookbackDays = tonumber(gRemote.lookbackDays) or 10 end
            if gRemote.probationDays then ar.probationDays = tonumber(gRemote.probationDays) or 7 end
            if gRemote.demoteCap then ar.demoteCap = tonumber(gRemote.demoteCap) or 1 end
            if gRemote.officerImmunity ~= nil then ar.officerImmunity = (gRemote.officerImmunity == true) end
            if gRemote.protectDNR ~= nil then ar.protectDNR = (gRemote.protectDNR == true) end
            if gRemote.restrictDemotions ~= nil then ar.restrictDemotions = (gRemote.restrictDemotions == true) end
            ar.updatedAt = rTs
            ar.updatedBy = gRemote.updatedBy or "@Staff"
            self.autoRankLookbackDays = ar.lookbackDays
        end
    end

    local function UnionMergeIgnoredUsers(localCfg, remoteCfg, lTs, rTs)
        local mergedIgnored = {}
        local mergedUnignored = {}

        local lUn = (localCfg and type(localCfg.unignoredUsers) == "table") and localCfg.unignoredUsers or {}
        local rUn = (remoteCfg and type(remoteCfg.unignoredUsers) == "table") and remoteCfg.unignoredUsers or {}
        for uKey, ts in pairs(lUn) do
            local norm = NormalizeAutoRankHandle(uKey)
            local nTs = tonumber(ts) or 0
            if norm ~= "" and nTs > 0 then
                mergedUnignored[norm] = math.max(mergedUnignored[norm] or 0, nTs)
            end
        end
        for uKey, ts in pairs(rUn) do
            local norm = NormalizeAutoRankHandle(uKey)
            local nTs = tonumber(ts) or 0
            if norm ~= "" and nTs > 0 then
                mergedUnignored[norm] = math.max(mergedUnignored[norm] or 0, nTs)
            end
        end

        local function AddEntries(srcMap, srcTs)
            if type(srcMap) ~= "table" then return end
            for uKey, uMode in pairs(srcMap) do
                local norm = NormalizeAutoRankHandle(uKey)
                if norm ~= "" and (uMode == true or uMode == "ignore" or uMode == "nodemote") then
                    local mode = (uMode == "nodemote") and "nodemote" or "ignore"
                    local unTs = mergedUnignored[norm] or 0
                    -- Keep entry unless explicitly removed by a newer tombstone timestamp
                    if unTs == 0 or unTs <= (srcTs or 0) then
                        if mergedIgnored[norm] ~= "ignore" then
                            mergedIgnored[norm] = mode
                        end
                    end
                end
            end
        end

        AddEntries(localCfg and localCfg.ignoredUsers, lTs)
        AddEntries(remoteCfg and remoteCfg.ignoredUsers, rTs)
        return mergedIgnored, mergedUnignored
    end

    -- 2. Reconcile Per-Guild Rank Dues Configurations (Last-Write-Wins for thresholds, lossless union+tombstone for ignoredUsers)
    if official.autoRanks and official.autoRanks.guildConfigs then
        for gk, remoteCfg in pairs(official.autoRanks.guildConfigs) do
            local targetGuildId = tonumber(remoteCfg.guildId) or canonicalIds[gk]
            if targetGuildId and targetGuildId > 0 and remoteCfg.ranks then
                local gKey = tostring(targetGuildId)
                local localCfg = ar.guildConfigs[gKey]
                local rTs = tonumber(remoteCfg.updatedAt) or 0
                local lTs = tonumber(localCfg and localCfg.updatedAt) or 0
                local mergedIgnored, mergedUnignored = UnionMergeIgnoredUsers(localCfg, remoteCfg, lTs, rTs)
                if rTs > lTs then
                    local clonedRanks = {}
                    for rIdx, rk in pairs(remoteCfg.ranks) do
                        local numIdx = tonumber(rIdx)
                        if numIdx then
                            clonedRanks[numIdx] = {
                                name = rk.name or ("Rank " .. numIdx),
                                isOfficer = (rk.isOfficer == true),
                                isIgnored = (rk.isIgnored == true),
                                isWelcome = (rk.isWelcome == true),
                                minSales = tonumber(rk.minSales) or 0,
                                minSalesCount = tonumber(rk.minSalesCount) or 0,
                                minDues = tonumber(rk.minDues) or 0,
                                mode = rk.mode or "OR",
                            }
                        end
                    end
                    local remoteHoldDays = tonumber(remoteCfg.welcomeHoldDays)
                    local localHoldDays = localCfg and tonumber(localCfg.welcomeHoldDays) or nil
                    local resolvedHoldDays = (remoteHoldDays ~= nil) and remoteHoldDays or localHoldDays
                    local resolvedHoldUnit = (remoteCfg.welcomeHoldUnit == "weeks" or remoteCfg.welcomeHoldUnit == "days")
                        and remoteCfg.welcomeHoldUnit
                        or (localCfg and localCfg.welcomeHoldUnit)
                        or nil
                    local resolvedEarly = (remoteCfg.welcomeEarlyPromote ~= nil)
                        and (remoteCfg.welcomeEarlyPromote == true)
                        or (localCfg and localCfg.welcomeEarlyPromote == true)
                        or false
                    ar.guildConfigs[gKey] = {
                        guildId = targetGuildId,
                        guildName = remoteCfg.guildName or canonicalNames[gk] or "",
                        updatedAt = rTs,
                        updatedBy = remoteCfg.updatedBy or "@Staff",
                        probationDays = tonumber(remoteCfg.probationDays) or (localCfg and tonumber(localCfg.probationDays)) or nil,
                        demoteCap = tonumber(remoteCfg.demoteCap) or (localCfg and tonumber(localCfg.demoteCap)) or nil,
                        welcomeHoldDays = resolvedHoldDays,
                        welcomeHoldUnit = resolvedHoldUnit,
                        welcomeEarlyPromote = resolvedEarly,
                        welcomeRankInitialized = (localCfg and localCfg.welcomeRankInitialized == true) or (remoteCfg.welcomeHoldDays ~= nil),
                        ignoredUsers = mergedIgnored,
                        unignoredUsers = mergedUnignored,
                        dnrMigrated = (localCfg and localCfg.dnrMigrated) or {},
                        ranks = clonedRanks,
                    }
                elseif localCfg then
                    localCfg.ignoredUsers = mergedIgnored
                    localCfg.unignoredUsers = mergedUnignored
                    if rTs > 0 then
                        if localCfg.probationDays == nil and remoteCfg.probationDays ~= nil then
                            localCfg.probationDays = tonumber(remoteCfg.probationDays)
                        end
                        if localCfg.demoteCap == nil and remoteCfg.demoteCap ~= nil then
                            localCfg.demoteCap = tonumber(remoteCfg.demoteCap)
                        end
                        if localCfg.welcomeHoldDays == nil and remoteCfg.welcomeHoldDays ~= nil then
                            localCfg.welcomeHoldDays = tonumber(remoteCfg.welcomeHoldDays)
                        end
                        if localCfg.welcomeHoldUnit == nil and (remoteCfg.welcomeHoldUnit == "weeks" or remoteCfg.welcomeHoldUnit == "days") then
                            localCfg.welcomeHoldUnit = remoteCfg.welcomeHoldUnit
                        end
                    end
                end
            end
        end
    end

    -- 3. Reconcile Auto-Welcome Guild Settings & Welcomed Recruit Set
    local aw = self.savedVars.autoWelcome
    if aw and official.autoWelcome then
        if official.autoWelcome.guildSettings then
            for gk, remoteW in pairs(official.autoWelcome.guildSettings) do
                local targetGuildId = tonumber(remoteW.guildId) or canonicalIds[gk]
                if targetGuildId and targetGuildId > 0 then
                    local localW = aw.guildSettings[targetGuildId]
                    local rTs = tonumber(remoteW.updatedAt) or 0
                    local lTs = tonumber(localW and localW.updatedAt) or 0
                    if rTs > lTs then
                        aw.guildSettings[targetGuildId] = {
                            enabled = (remoteW.enabled == true),
                            subject = remoteW.subject or "",
                            message = remoteW.message or "",
                            updatedAt = rTs,
                            updatedBy = remoteW.updatedBy or "@Staff",
                            guildName = canonicalNames[gk] or "",
                        }
                    end
                end
            end
        end

        -- Build fast in-memory lookup for official welcomed handles ONCE per session without cloning 1,600+ keys into SavedVariables
        if official.autoWelcome.welcomed then
            if not self._officialWelcomedByGuild or self._officialWelcomedSourceRef ~= official then
                self._officialWelcomedByGuild = {}
                for gk, handleMap in pairs(official.autoWelcome.welcomed) do
                    local targetGuildId = canonicalIds[gk]
                    if targetGuildId and type(handleMap) == "table" then
                        local memMap = {}
                        for handle, ts in pairs(handleMap) do
                            local lower = string.lower(tostring(handle))
                            local val = tonumber(ts) or true
                            memMap[lower] = val
                            local bare = string.gsub(lower, "^@", "")
                            memMap[bare] = val
                            memMap["@" .. bare] = val
                        end
                        self._officialWelcomedByGuild[targetGuildId] = memMap
                    end
                end
                self._officialWelcomedSourceRef = official
            end

            -- Clean already-welcomed entries from aw.pending in O(P) AFTER memMap is built
            if aw.pending then
                for targetGuildId, memMap in pairs(self._officialWelcomedByGuild) do
                    local pendMap = aw.pending[targetGuildId]
                    if pendMap then
                        for pKey, pDisp in pairs(pendMap) do
                            local pBare = string.gsub(string.lower(tostring(pDisp or pKey)), "^@", "")
                            local pHash = self.HashWelcomeHandle and self:HashWelcomeHandle(pBare) or ""
                            if memMap[pHash] or memMap[pBare] or memMap["@" .. pBare] then
                                pendMap[pKey] = nil
                            end
                        end
                    end
                end
            end
        end

        -- Prune legacy cloned handle bloat from non-officer SavedVariables
        if self.IsPlayerRedfurOfficer and not self:IsPlayerRedfurOfficer() then
            aw.welcomed = {}
            aw.pending = {}
        end
    end
end

function FR:HashWelcomeHandle(displayName)
    local bare = string.gsub(string.lower(tostring(displayName or "")), "^@", "")
    if bare == "" then return "" end
    local h1 = 5381
    local h2 = 166136243
    for i = 1, #bare do
        local b = string.byte(bare, i)
        h1 = (h1 * 33 + b) % 1000000007
        h2 = (h2 * 131 + b) % 1000000009
    end
    return string.format("h_%d_%d", h1, h2)
end

function FR:IsOfficialWelcomed(guildId, displayName)
    if not guildId or not displayName then return false end
    local lower = string.lower(tostring(displayName))
    local bare = string.gsub(lower, "^@", "")
    local hashed = self:HashWelcomeHandle(bare)
    local memMap = self._officialWelcomedByGuild and self._officialWelcomedByGuild[guildId]
    if memMap and (memMap[hashed] or memMap[lower] or memMap[bare] or memMap["@" .. bare]) then
        return true
    end
    local gKey = self.GetGuildKey and self:GetGuildKey(guildId)
    local rawMap = gKey and FR.OfficialStaffConfig and FR.OfficialStaffConfig.autoWelcome
        and FR.OfficialStaffConfig.autoWelcome.welcomed and FR.OfficialStaffConfig.autoWelcome.welcomed[gKey]
    if type(rawMap) == "table" and (rawMap[hashed] or rawMap[lower] or rawMap["@" .. bare] or rawMap[bare]) then
        return true
    end
    return false
end

-- Generates default rank ladder thresholds based on guild identity & rank structure
function FR:GetDefaultRankConfig(guildId)
    local numRanks = GetNumGuildRanks(guildId)
    local gName = string.lower(GetGuildName(guildId) or "")
    local isDealers = (string.find(gName, "dealer") ~= nil) or (guildId == 865409)
    local isPost = (string.find(gName, "post") ~= nil) or (guildId == 788815)
    local isCaravan = (string.find(gName, "caravan") ~= nil) or (guildId == 822467)

    local ranks = {}
    for r = 1, numRanks do
        local rName = GetFinalGuildRankName(guildId, r) or ("Rank " .. r)
        local isOfficer, offReason = self:IsOfficerCapableRank(guildId, r)

        if isOfficer or r <= 2 then
            ranks[r] = {
                name = rName,
                isOfficer = true,
                isIgnored = false,
                minSales = 0,
                minSalesCount = 0,
                minDues = 0,
                mode = "OR",
            }
        else
            -- Member tier defaults
            local minSales = 0
            local minSalesCount = 0
            local minDues = 0
            local mode = "OR"
            local isIgnored = false

            if isDealers then
                if r == 3 then
                    minSales = 100000
                    minDues = 50000
                    mode = "OR"
                elseif r == 4 or r == (numRanks - 1) then
                    minSales = 25000
                    minDues = 25000
                    mode = "SUM" -- 25k combined sales + deposit
                end
            elseif isPost then
                if r == 3 then
                    minSales = 250000
                    minDues = 25000
                    mode = "OR"
                elseif r == 4 or r == (numRanks - 1) then
                    minSales = 0
                    minSalesCount = 1 -- 1 sale
                    minDues = 1000 -- or 1k deposit
                    mode = "OR"
                end
            elseif isCaravan then
                if numRanks >= 7 and r == 5 then
                    isIgnored = true -- Redfur Trader VIP rank
                    mode = "SUM"
                elseif r == (numRanks - 1) then
                    minSales = 1
                    minSalesCount = 1 -- 1 sale
                    minDues = 1
                    mode = "OR"
                end
            else
                -- Generic guild ladder
                if r == 3 then
                    minSales = 100000
                    minDues = 20000
                    mode = "OR"
                elseif r == 4 then
                    minSales = 25000
                    minDues = 5000
                    mode = "OR"
                elseif r == (numRanks - 1) then
                    minSales = 0
                    minSalesCount = 1
                    minDues = 1000
                    mode = "OR"
                end
            end

            if minSales == 1 and minSalesCount == 0 then
                minSalesCount = 1
            end

            local isWelcome = false
            local rNameLower = string.lower(rName or "")
            if not isIgnored and minSales == 0 and minSalesCount == 0 and minDues == 0
                and string.find(rNameLower, "trainee", 1, true) ~= nil
            then
                isWelcome = true
            end

            ranks[r] = {
                name = rName,
                isOfficer = false,
                isIgnored = isIgnored,
                isWelcome = isWelcome,
                minSales = minSales,
                minSalesCount = minSalesCount,
                minDues = minDues,
                mode = mode,
            }
        end
    end

    local defaultProbation = isDealers and 5 or (isCaravan and 10 or 7)
    local defaultWelcomeDays = isCaravan and 10 or 7
    return {
        probationDays = defaultProbation,
        demoteCap = isDealers and 2 or 1,
        welcomeHoldDays = defaultWelcomeDays,
        welcomeHoldUnit = (defaultWelcomeDays % 7 == 0 and defaultWelcomeDays > 0) and "weeks" or "days",
        welcomeEarlyPromote = false,
        welcomeRankInitialized = true,
        ignoredUsers = {},
        unignoredUsers = {},
        dnrMigrated = {},
        ranks = ranks,
    }
end

function FR:GetGuildRankConfig(guildId)
    self:EnsureAutoRankState()
    guildId = self:ResolveGuildId(guildId)
    local gKey = tostring(guildId)
    local cfg = self.savedVars.autoRanks.guildConfigs[gKey]

    if not cfg or not cfg.ranks then
        cfg = self:GetDefaultRankConfig(guildId)
        cfg.guildId = guildId
        cfg.guildName = GetGuildName(guildId) or ""
        cfg.updatedAt = cfg.updatedAt or 0
        self.savedVars.autoRanks.guildConfigs[gKey] = cfg
    else
        cfg.guildId = guildId
        if GetGuildName and GetGuildName(guildId) and GetGuildName(guildId) ~= "" then
            cfg.guildName = GetGuildName(guildId)
        end
        -- Re-sync rank count in case guild ranks were added or removed
        local numRanks = GetNumGuildRanks(guildId)
        for r = 1, numRanks do
            if not cfg.ranks[r] then
                local rName = GetFinalGuildRankName(guildId, r) or ("Rank " .. r)
                local isOfficer = self:IsOfficerCapableRank(guildId, r) or (r <= 2)
                cfg.ranks[r] = {
                    name = rName,
                    isOfficer = isOfficer,
                    isIgnored = false,
                    minSales = 0,
                    minSalesCount = 0,
                    minDues = 0,
                    mode = "OR",
                }
            else
                local rCfg = cfg.ranks[r]
                if rCfg.isIgnored == nil then rCfg.isIgnored = false end
                if rCfg.isWelcome == nil then rCfg.isWelcome = false end
                if rCfg.minSalesCount == nil then
                    if rCfg.minSales == 1 then
                        rCfg.minSalesCount = 1
                        rCfg.minSales = 0
                    else
                        rCfg.minSalesCount = 0
                    end
                end
            end
        end
    end

    local gNameLower = string.lower(cfg.guildName or (GetGuildName and GetGuildName(guildId)) or "")
    local isDealers = (string.find(gNameLower, "dealer") ~= nil) or (guildId == 865409)
    local isCaravan = (string.find(gNameLower, "caravan") ~= nil) or (guildId == 822467)
    if cfg.ignoredUsers == nil then cfg.ignoredUsers = {} end
    if cfg.unignoredUsers == nil then cfg.unignoredUsers = {} end
    if cfg.dnrMigrated == nil then cfg.dnrMigrated = {} end
    if cfg.probationDays == nil then
        cfg.probationDays = isDealers and 5 or (isCaravan and 10 or (self.savedVars.autoRanks.probationDays or 7))
    end
    if cfg.demoteCap == nil then
        cfg.demoteCap = isDealers and 2 or (self.savedVars.autoRanks.demoteCap or 1)
    end
    if cfg.welcomeHoldDays == nil then
        cfg.welcomeHoldDays = isCaravan and 10 or 7
    end
    if cfg.welcomeHoldUnit ~= "weeks" and cfg.welcomeHoldUnit ~= "days" then
        local hd = tonumber(cfg.welcomeHoldDays) or 0
        cfg.welcomeHoldUnit = (hd > 0 and hd % 7 == 0) and "weeks" or "days"
    end
    if cfg.welcomeEarlyPromote == nil then
        cfg.welcomeEarlyPromote = false
    end

    -- One-time soft migration: auto-tag all-zero "Trainee" rank as Welcome / New Member rank
    if cfg.welcomeRankInitialized ~= true then
        local hasWelcome = false
        local numRanks = (GetNumGuildRanks and GetNumGuildRanks(guildId)) or 0
        for r = 1, numRanks do
            if cfg.ranks[r] and cfg.ranks[r].isWelcome == true then
                hasWelcome = true
                break
            end
        end
        if not hasWelcome then
            for r = numRanks, 1, -1 do
                local rc = cfg.ranks[r]
                if rc and not rc.isOfficer and not rc.isIgnored then
                    local rLow = string.lower(rc.name or (GetFinalGuildRankName and GetFinalGuildRankName(guildId, r)) or "")
                    if string.find(rLow, "trainee", 1, true) ~= nil
                        and (tonumber(rc.minSales) or 0) == 0
                        and (tonumber(rc.minSalesCount) or 0) == 0
                        and (tonumber(rc.minDues) or 0) == 0
                    then
                        rc.isWelcome = true
                        break
                    end
                end
            end
        end
        cfg.welcomeRankInitialized = true
    end

    return cfg
end

function FR:GetUserAutoRankOverride(guildId, displayName)
    local norm = NormalizeAutoRankHandle(displayName)
    if norm == "" then return nil end
    local bare = string.sub(norm, 2)

    local gConfig = self:GetGuildRankConfig(guildId)
    local gIgnored = gConfig and gConfig.ignoredUsers
    if gIgnored then
        local v = gIgnored[norm] or gIgnored[bare]
        if v == "nodemote" then return "nodemote" end
        if v == true or v == "ignore" then return "ignore" end
    end

    local globalIgnored = self.savedVars and self.savedVars.autoRanks and self.savedVars.autoRanks.ignoredUsers
    if globalIgnored then
        local gv = globalIgnored[norm] or globalIgnored[bare]
        if gv == "nodemote" then return "nodemote" end
        if gv == true or gv == "ignore" then return "ignore" end
    end

    return nil
end

function FR:SetUserAutoRankOverride(guildId, displayName, mode)
    local norm = NormalizeAutoRankHandle(displayName)
    if norm == "" then return nil end
    local bare = string.sub(norm, 2)
    guildId = self:ResolveGuildId(guildId)
    if not guildId or guildId == 0 then return nil end

    local gConfig = self:GetGuildRankConfig(guildId)
    gConfig.ignoredUsers = gConfig.ignoredUsers or {}
    gConfig.unignoredUsers = gConfig.unignoredUsers or {}
    gConfig.dnrMigrated = gConfig.dnrMigrated or {}
    gConfig.ignoredUsers[bare] = nil
    gConfig.unignoredUsers[bare] = nil

    if mode == "ignore" or mode == "nodemote" then
        gConfig.ignoredUsers[norm] = mode
        gConfig.unignoredUsers[norm] = nil
        gConfig.dnrMigrated[norm] = true
    else
        gConfig.ignoredUsers[norm] = nil
        gConfig.unignoredUsers[norm] = GetTimeStamp()
        gConfig.dnrMigrated[norm] = true
        mode = nil
    end

    self:StampGuildRankConfigUpdated(guildId)
    return mode
end

function FR:CycleUserAutoRankOverride(guildId, displayName)
    local norm = NormalizeAutoRankHandle(displayName)
    if norm == "" then return end
    guildId = self:ResolveGuildId(guildId)
    if not guildId or guildId == 0 then return end

    local cur = self:GetUserAutoRankOverride(guildId, norm)
    local nextMode = (cur == nil and "ignore") or (cur == "ignore" and "nodemote") or nil
    self:SetUserAutoRankOverride(guildId, norm, nextMode)

    local gName = GetGuildName(guildId) or ("Guild " .. tostring(guildId))
    if nextMode == "ignore" then
        self.PrintChat(string.format("[S] |cFFCC00[Auto-Ranks]|r |cFFFFFF%s|r set to |cFFCC00Ignored (Full Freeze)|r in %s.", norm, gName))
    elseif nextMode == "nodemote" then
        self.PrintChat(string.format("[S] |cFFD700[Auto-Ranks]|r |cFFFFFF%s|r set to |cFFD700No-Demote (Promote OK)|r in %s.", norm, gName))
    else
        self.PrintChat(string.format("OK |c59E08A[Auto-Ranks]|r |cFFFFFF%s|r removed from Auto-Rank ignore list in %s.", norm, gName))
    end

    local evalTarget = (self.selectedGuildIndex == 0) and 0 or guildId
    self:EvaluateAutoRanks(evalTarget)
    self:RefreshAutoRanksGrid(true)
    if self.rankConfigDrawer and not self.rankConfigDrawer:IsHidden() then
        self:RefreshRankConfigDrawer()
    end
end

function FR:CountCleanableDnrNotes(guildId)
    guildId = self:ResolveGuildId(guildId)
    if not guildId or guildId == 0 then return 0, 0 end
    local canRead = (not DoesPlayerHaveGuildPermission) or DoesPlayerHaveGuildPermission(guildId, GUILD_PERMISSION_NOTE_READ)
    if canRead == false then return 0, 0 end

    local gConfig = self:GetGuildRankConfig(guildId)
    local numMembers = (GetNumGuildMembers and GetNumGuildMembers(guildId)) or 0
    local cleanable = 0
    local unmigrated = 0
    for i = 1, numMembers do
        local displayName, note = GetGuildMemberInfo(guildId, i)
        if displayName and displayName ~= "" and note and note ~= "" then
            local mode, hasDnrTag = ClassifyDnrMigrationNote(note)
            if hasDnrTag then
                local _, changed = StripDnrFromMemberNote(note)
                if changed then
                    cleanable = cleanable + 1
                end
            end
            if mode then
                local norm = NormalizeAutoRankHandle(displayName)
                if norm ~= "" and not gConfig.ignoredUsers[norm] and not gConfig.dnrMigrated[norm] then
                    unmigrated = unmigrated + 1
                end
            end
        end
    end
    return cleanable, unmigrated
end

function FR:MigrateDnrNotesToIgnoredUsers(guildId, opts)
    opts = opts or {}
    guildId = self:ResolveGuildId(guildId)
    if not guildId or guildId == 0 then return 0, 0 end

    local canRead = (not DoesPlayerHaveGuildPermission) or DoesPlayerHaveGuildPermission(guildId, GUILD_PERMISSION_NOTE_READ)
    if canRead == false then return 0, 0 end

    local gConfig = self:GetGuildRankConfig(guildId)
    gConfig.ignoredUsers = gConfig.ignoredUsers or {}
    gConfig.dnrMigrated = gConfig.dnrMigrated or {}

    local numMembers = (GetNumGuildMembers and GetNumGuildMembers(guildId)) or 0
    local migratedCount = 0
    local cleanableCount = 0

    for i = 1, numMembers do
        local displayName, note = GetGuildMemberInfo(guildId, i)
        if displayName and displayName ~= "" and note and note ~= "" then
            local mode, hasDnrTag = ClassifyDnrMigrationNote(note)
            local norm = NormalizeAutoRankHandle(displayName)
            if hasDnrTag then
                local _, changed = StripDnrFromMemberNote(note)
                if changed then
                    cleanableCount = cleanableCount + 1
                end
            end
            if mode and norm ~= "" then
                local bare = string.sub(norm, 2)
                if gConfig.ignoredUsers[bare] ~= nil then
                    if not gConfig.ignoredUsers[norm] then
                        gConfig.ignoredUsers[norm] = (gConfig.ignoredUsers[bare] == "nodemote") and "nodemote" or "ignore"
                    end
                    gConfig.ignoredUsers[bare] = nil
                end
                if not gConfig.ignoredUsers[norm] then
                    if opts.forceRescan or not gConfig.dnrMigrated[norm] then
                        gConfig.ignoredUsers[norm] = mode
                        gConfig.dnrMigrated[norm] = true
                        migratedCount = migratedCount + 1
                    end
                else
                    gConfig.dnrMigrated[norm] = true
                end
            end
        end
    end

    if migratedCount > 0 then
        self:StampGuildRankConfigUpdated(guildId)
        if not opts.silent then
            local gName = (GetGuildName and GetGuildName(guildId)) or ("Guild " .. tostring(guildId))
            local hint = (cleanableCount > 0) and string.format(" (%d note(s) have DNR tags ready to clean via [Clean DNR] or /ar cleandnr)", cleanableCount) or ""
            self.PrintChat(string.format("[S] |c00FFCC[Auto-Ranks]|r Auto-converted |cFFD700%d|r DNR/No-Demote note(s) in %s to synced Ignored Users%s.",
                migratedCount, gName, hint))
        end
        if self.rankConfigDrawer and not self.rankConfigDrawer:IsHidden() then
            self:RefreshRankConfigDrawer()
        end
    end

    return migratedCount, cleanableCount
end

function FR:StartCleanDnrNotesBatch(guildIds)
    if self._dnrCleanRunning then
        self.PrintChat("|cFFCC00[Auto-Ranks]|r DNR note cleanup batch is already running...")
        return 0
    end

    local targets = {}
    if type(guildIds) == "table" then
        for _, gId in ipairs(guildIds) do
            local r = self:ResolveGuildId(gId)
            if r and r > 0 then table.insert(targets, r) end
        end
    elseif guildIds then
        local r = self:ResolveGuildId(guildIds)
        if r and r > 0 then table.insert(targets, r) end
    else
        local r = self:ResolveGuildId(self.rankDrawerGuildId or self.selectedGuildIndex or 1)
        if r and r > 0 then table.insert(targets, r) end
    end

    if #targets == 0 then
        self.PrintChat("|cFF5555[Auto-Ranks]|r Could not resolve a guild for DNR note cleanup.")
        return 0
    end

    local tasks = {}
    local permissionDenied = 0
    for _, guildId in ipairs(targets) do
        local isGM = IsPlayerGuildMaster and IsPlayerGuildMaster(guildId)
        local canRead = (not DoesPlayerHaveGuildPermission) or DoesPlayerHaveGuildPermission(guildId, GUILD_PERMISSION_NOTE_READ)
        local canEdit = isGM or (not DoesPlayerHaveGuildPermission) or DoesPlayerHaveGuildPermission(guildId, GUILD_PERMISSION_NOTE_EDIT)
        if not canRead or not canEdit then
            permissionDenied = permissionDenied + 1
            local gName = (GetGuildName and GetGuildName(guildId)) or tostring(guildId)
            self.PrintChat(string.format("|cFF5555[Security Guard]|r Missing Note Read/Edit permission in %s - skipping DNR note cleanup.", gName))
        else
            -- Guarantee every DNR member is safely migrated into synced ignoredUsers BEFORE touching notes
            self:MigrateDnrNotesToIgnoredUsers(guildId, { forceRescan = true, silent = true })
            local gConfig = self:GetGuildRankConfig(guildId)
            local numMembers = (GetNumGuildMembers and GetNumGuildMembers(guildId)) or 0
            for i = 1, numMembers do
                local displayName, note = GetGuildMemberInfo(guildId, i)
                if displayName and displayName ~= "" and note and note ~= "" then
                    local _, hasDnrTag = ClassifyDnrMigrationNote(note)
                    local norm = NormalizeAutoRankHandle(displayName)
                    if hasDnrTag and norm ~= "" and gConfig.ignoredUsers and gConfig.ignoredUsers[norm] then
                        local cleaned, changed = StripDnrFromMemberNote(note)
                        if changed then
                            table.insert(tasks, {
                                guildId = guildId,
                                displayName = displayName,
                                norm = norm,
                                expectedCleaned = cleaned,
                            })
                        end
                    end
                end
            end
        end
    end

    if #tasks == 0 then
        if permissionDenied == 0 then
            self.PrintChat("|c59E08A[Auto-Ranks]|r No remaining DNR tags found in guild notes!")
        end
        return 0
    end

    self._dnrCleanRunning = true
    local total = #tasks
    local idx = 1
    local edited = 0
    local skipped = 0
    local timerName = "FissalRelay_CleanDnrNotesBatch"

    self.PrintChat(string.format("|c00FFCC[Auto-Ranks]|r Stripping legacy DNR tags from |cFFD700%d|r guild note(s) (~1.5s pacing; all members stay protected in synced Ignored Users)...", total))

    local function StepNext()
        if idx > total then
            EVENT_MANAGER:UnregisterForUpdate(timerName)
            self._dnrCleanRunning = false
            if edited > 0 and self.RequestPrioritySave then
                self:RequestPrioritySave(true)
            end
            self.PrintChat(string.format("OK |c59E08A[Auto-Ranks]|r DNR note cleanup complete: cleaned |cFFD700%d|r note(s) (%d skipped). Ignored Users remain synced.", edited, skipped))
            if self.consoleWindow and not self.consoleWindow:IsHidden() and self.activeConsoleTab == 6 then
                local evalTarget = (self.selectedGuildIndex == 0) and 0 or self:ResolveGuildId(self.selectedGuildIndex or 1)
                self:EvaluateAutoRanks(evalTarget)
                self:RefreshAutoRanksGrid(true)
            end
            if self.rankConfigDrawer and not self.rankConfigDrawer:IsHidden() then
                self:RefreshRankConfigDrawer()
            end
            return
        end

        local t = tasks[idx]
        idx = idx + 1

        local mIdx = GetGuildMemberIndexFromDisplayName and GetGuildMemberIndexFromDisplayName(t.guildId, t.displayName)
        if not mIdx or mIdx <= 0 then
            skipped = skipped + 1
        else
            local _, liveNote = GetGuildMemberInfo(t.guildId, mIdx)
            local gConfig = self:GetGuildRankConfig(t.guildId)
            local stillProtected = gConfig and gConfig.ignoredUsers and gConfig.ignoredUsers[t.norm]
            if not stillProtected then
                skipped = skipped + 1
            else
                local cleaned, changed = StripDnrFromMemberNote(liveNote or "")
                if changed and SetGuildMemberNote then
                    SetGuildMemberNote(t.guildId, mIdx, cleaned)
                    edited = edited + 1
                else
                    skipped = skipped + 1
                end
            end
        end
    end

    EVENT_MANAGER:UnregisterForUpdate(timerName)
    EVENT_MANAGER:RegisterForUpdate(timerName, 1500, StepNext)
    StepNext()
    return total
end

--[[ =========================================================================
     OFFICER & PERMISSION IMMUNITY GUARDS
========================================================================= ]]--

function FR:IsOfficerCapableRank(guildId, rankIndex)
    if not guildId or not rankIndex then return false end
    if IsGuildRankGuildMaster and IsGuildRankGuildMaster(guildId, rankIndex) then
        return true, "Guild Master"
    end
    if DoesGuildRankHavePermission then
        local officerPerms = {
            { perm = GUILD_PERMISSION_PROMOTE, name = "Promote" },
            { perm = GUILD_PERMISSION_DEMOTE, name = "Demote" },
            { perm = GUILD_PERMISSION_REMOVE, name = "Remove / Kick" },
            { perm = GUILD_PERMISSION_SET_MOTD, name = "Set MotD" },
        }
        local kioskBidPerm = GUILD_PERMISSION_GUILD_KIOSK_BID or GUILD_PERMISSION_CLAIM_KIOSK
        if kioskBidPerm then
            table.insert(officerPerms, { perm = kioskBidPerm, name = "Bid on Kiosk" })
        end
        if GUILD_PERMISSION_DESCRIPTION_EDIT then
            table.insert(officerPerms, { perm = GUILD_PERMISSION_DESCRIPTION_EDIT, name = "Edit Description" })
        end

        for _, entry in ipairs(officerPerms) do
            if entry.perm and DoesGuildRankHavePermission(guildId, rankIndex, entry.perm) then
                return true, entry.name
            end
        end
    end
    -- In ESO, rank 1 is always Guild Master
    if rankIndex == 1 then return true, "Rank 1 (GM)" end
    return false
end

--[[ =========================================================================
     EVALUATION ENGINE (LADDER WALK)
========================================================================= ]]--

function FR:EvaluateSingleGuildAutoRanks(guildId)
    self:EnsureAutoRankState()
    guildId = self:ResolveGuildId(guildId)
    if not guildId or guildId == 0 then return {} end

    local guildName = GetGuildName(guildId) or "Guild"
    local guildShortTag = (self.GetGuildShortTag and self:GetGuildShortTag(guildId)) or "Guild"
    local guildBadgeColor = (self.GetGuildBadgeColor and self:GetGuildBadgeColor(guildId)) or "FFD700"
    local numMembers = GetNumGuildMembers(guildId)
    local numRanks = GetNumGuildRanks(guildId)
    local lookbackDays = self.autoRankLookbackDays or 10
    local arSettings = self.savedVars.autoRanks
    local gConfig = self:GetGuildRankConfig(guildId)

    -- Permission Pre-flight: verify Note Read authority (use local cannotReadNotesFreeze — NEVER mutate global savedVars!)
    local restrictDemotions = (arSettings.restrictDemotions == true)
    local cannotReadNotesFreeze = false
    local canReadNotes = DoesPlayerHaveGuildPermission and DoesPlayerHaveGuildPermission(guildId, GUILD_PERMISSION_NOTE_READ)
    if canReadNotes == false and (arSettings.protectDNR ~= false) then
        self.PrintChat(string.format("|cFF5555[Security Guard]|r You lack Note Read permission in %s! Halting BOTH promotions and demotions in this guild to protect DNR members.", guildName))
        restrictDemotions = true
        cannotReadNotesFreeze = true
    elseif canReadNotes ~= false and (arSettings.protectDNR ~= false) and self.MigrateDnrNotesToIgnoredUsers then
        self:MigrateDnrNotesToIgnoredUsers(guildId, { forceRescan = false, silent = false })
    end

    -- Query sales & bank deposits (using O(G) per-guild bucket)
    local salesByMember = self.GetMemberSales and self:GetMemberSales(guildId, lookbackDays) or {}
    local bankDeposits = {}
    local cutoffTs = GetTimeStamp() - (lookbackDays * 86400)
    local depBucket = self.GetGuildDepositsBucket and self:GetGuildDepositsBucket(guildId) or nil

    if depBucket then
        for i = 1, #depBucket do
            local dep = depBucket[i]
            if (dep.timestamp or 0) >= cutoffTs and dep.depositor then
                local rawName = string.gsub(dep.depositor, "^@", ""):lower()
                bankDeposits[rawName] = (bankDeposits[rawName] or 0) + (dep.amount or 0)
            end
        end
    elseif self.savedVars and self.savedVars.staff and self.savedVars.staff.bankDeposits then
        for _, dep in pairs(self.savedVars.staff.bankDeposits) do
            if dep.guildId == guildId and (dep.timestamp or 0) >= cutoffTs and dep.depositor then
                local rawName = string.gsub(dep.depositor, "^@", ""):lower()
                bankDeposits[rawName] = (bankDeposits[rawName] or 0) + (dep.amount or 0)
            end
        end
    end

    -- Self & player authority identification
    local myAccount = string.lower(string.gsub(GetDisplayName() or "", "^@", ""))
    local myMemberIdx = GetGuildMemberIndexFromDisplayName and GetGuildMemberIndexFromDisplayName(guildId, GetDisplayName())
    local myRankIndex = 99
    if myMemberIdx and myMemberIdx > 0 then
        local _, _, mRank = GetGuildMemberInfo(guildId, myMemberIdx)
        if mRank then myRankIndex = mRank end
    end
    local isGM = IsPlayerGuildMaster and IsPlayerGuildMaster(guildId)

    -- Identify base (lowest) active non-ignored, non-welcome member rank (e.g. Window Shopper instead of Trainee)
    local baseRankIndex = numRanks
    for r = numRanks, 1, -1 do
        local rCfg = gConfig.ranks[r]
        if rCfg and not rCfg.isOfficer and not rCfg.isIgnored and not rCfg.isWelcome and not self:IsOfficerCapableRank(guildId, r) then
            baseRankIndex = r
            break
        end
    end
    local baseRankName = GetFinalGuildRankName(guildId, baseRankIndex) or ("Rank " .. baseRankIndex)
    arSettings.welcomeFirstSeen = arSettings.welcomeFirstSeen or {}
    arSettings.welcomeFirstSeen[guildId] = arSettings.welcomeFirstSeen[guildId] or {}
    local welcomeSeenMap = arSettings.welcomeFirstSeen[guildId]
    local guildWelcomeHoldDays = tonumber(gConfig.welcomeHoldDays)
    if guildWelcomeHoldDays == nil then guildWelcomeHoldDays = 7 end
    local guildWelcomeEarly = (gConfig.welcomeEarlyPromote == true)

    local results = {}
    local nowTs = GetTimeStamp()
    local guildProbationDays = tonumber(gConfig.probationDays)
    if guildProbationDays == nil then
        guildProbationDays = tonumber(arSettings.probationDays) or 7
    end
    local guildDemoteCap = tonumber(gConfig.demoteCap)
    if guildDemoteCap == nil then
        guildDemoteCap = tonumber(arSettings.demoteCap) or 1
    end

    for i = 1, numMembers do
        local displayName, note, rankIndex, playerStatus, secsSinceLogoff = GetGuildMemberInfo(guildId, i)
        local rawName = string.gsub(tostring(displayName or ""), "^@", ""):lower()
        local currentRankName = GetFinalGuildRankName(guildId, rankIndex)
        local cleanNote = note or ""

        local sData = salesByMember[rawName] or { count = 0, gold = 0 }
        local salesGold = sData.gold or 0
        local salesCount = sData.count or 0
        local depGold = bankDeposits[rawName] or 0

        -- Shields & Immunity Checks
        local isSelf = (rawName == myAccount)
        local isOfficerRank = self:IsOfficerCapableRank(guildId, rankIndex)
        local isAtOrAboveMyRank = not isGM and (rankIndex <= myRankIndex)
        local currentRCfg = gConfig.ranks[rankIndex]
        local isIgnoredRank = currentRCfg and currentRCfg.isIgnored
        local isWelcomeRank = currentRCfg and currentRCfg.isWelcome and not isOfficerRank and not isIgnoredRank
        local userOverride = self:GetUserAutoRankOverride(guildId, displayName)
        local isNoteProtected, noteShieldReason, noteAllowPromote = CheckProtectedRankNote(cleanNote, arSettings.protectDNR ~= false)

        local aw = self.savedVars and self.savedVars.autoWelcome
        local exactJoinTs = self.GetMemberJoinTimestamp and self:GetMemberJoinTimestamp(guildId, displayName, false) or nil
        local firstSeenMap = aw and aw.firstSeen and aw.firstSeen[guildId]
        local firstSeenTs = exactJoinTs or (firstSeenMap and (firstSeenMap[rawName] or firstSeenMap["@" .. rawName])) or nil
        local welcomeJoinTs = firstSeenTs or welcomeSeenMap[rawName]
        if isWelcomeRank then
            if not welcomeJoinTs then
                welcomeJoinTs = nowTs
                welcomeSeenMap[rawName] = nowTs
            elseif not welcomeSeenMap[rawName] then
                welcomeSeenMap[rawName] = welcomeJoinTs
            end
        elseif welcomeSeenMap[rawName] then
            welcomeSeenMap[rawName] = nil
        end
        local isProbation = false
        if guildProbationDays > 0 then
            local probWindowSecs = guildProbationDays * 86400
            if firstSeenTs then
                isProbation = (nowTs - firstSeenTs) < probWindowSecs
            elseif aw and aw.pending and aw.pending[guildId]
                and (aw.pending[guildId][rawName] or aw.pending[guildId]["@" .. rawName])
            then
                -- Newly detected recruit awaiting welcome; never treat active base-rank veterans without firstSeenTs as probation
                isProbation = true
            end
        end

        local action = "KEEP"
        local targetRankIndex = rankIndex
        local statusReason = "Maintained"
        local isExempt = false

        if isSelf then
            statusReason = "[S] Self Protection"
            action = "KEEP"
            isExempt = true
        elseif isIgnoredRank then
            statusReason = "* Ignored / VIP Rank"
            action = "KEEP"
            isExempt = true
        elseif isOfficerRank and arSettings.officerImmunity then
            statusReason = "[S] Officer Immunity"
            action = "KEEP"
            isExempt = true
        elseif isAtOrAboveMyRank then
            statusReason = "[S] At/Above My Rank"
            action = "KEEP"
            isExempt = true
        elseif userOverride == "ignore" then
            statusReason = "[S] Ignored User (Frozen)"
            action = "KEEP"
            isExempt = true
        elseif isNoteProtected and not noteAllowPromote then
            statusReason = "[S] " .. tostring(noteShieldReason)
            action = "KEEP"
            isExempt = true
        elseif cannotReadNotesFreeze then
            statusReason = "[S] No Note-Read Perm (DNR Guard)"
            action = "KEEP"
            isExempt = true
        else
            -- Top-to-Bottom Ladder Walk (recruits in probation and No-Demote users can still PROMOTE if they meet higher rank thresholds)
            local qualifiedRankIdx = baseRankIndex
            local qualifiedReason = "Base Member Rank"
            local qualifiedIsSelling = false

            -- Evaluate ranks from highest member rank tier down to lowest (skip Officer, VIP/Ignored, and Welcome ranks)
            for r = 1, numRanks do
                local rCfg = gConfig.ranks[r]
                if rCfg and not rCfg.isOfficer and not rCfg.isIgnored and not rCfg.isWelcome and not self:IsOfficerCapableRank(guildId, r) then
                    local minS = rCfg.minSales or 0
                    local minC = rCfg.minSalesCount or 0
                    local minD = rCfg.minDues or 0
                    local mode = rCfg.mode or "OR"
                    local met = false

                    local hasMinSales = (minS > 0)
                    local hasMinCount = (minC > 0)
                    local hasMinDues = (minD > 0)

                    if not hasMinSales and not hasMinCount and not hasMinDues then
                        met = true
                    elseif mode == "OR" then
                        local metSales = hasMinSales and (salesGold >= minS)
                        local metCount = hasMinCount and (salesCount >= minC)
                        local metDues = hasMinDues and (depGold >= minD)
                        met = metSales or metCount or metDues
                    elseif mode == "AND" then
                        local metSales = (not hasMinSales) or (salesGold >= minS)
                        local metCount = (not hasMinCount) or (salesCount >= minC)
                        local metDues = (not hasMinDues) or (depGold >= minD)
                        met = metSales and metCount and metDues
                    elseif mode == "SUM" then
                        local metSum = (salesGold + depGold) >= math.max(minS, minD)
                        local metCount = (not hasMinCount) or (salesCount >= minC)
                        met = metSum and metCount
                    end

                    if met then
                        qualifiedRankIdx = r
                        qualifiedIsSelling = (hasMinSales or hasMinCount or hasMinDues)
                        if qualifiedIsSelling then
                            local parts = {}
                            if hasMinCount and salesCount >= minC then table.insert(parts, string.format("%d sales", salesCount)) end
                            if hasMinSales and salesGold >= minS then table.insert(parts, string.format("%sg sales", ZO_LocalizeDecimalNumber(salesGold))) end
                            if hasMinDues and depGold >= minD then table.insert(parts, string.format("%sg dues", ZO_LocalizeDecimalNumber(depGold))) end
                            local detail = (#parts > 0) and table.concat(parts, ", ") or string.format("Sales: %sg, Dues: %sg", ZO_LocalizeDecimalNumber(salesGold), ZO_LocalizeDecimalNumber(depGold))
                            qualifiedReason = string.format("Qualified %s (%s)", rCfg.name, detail)
                        else
                            qualifiedReason = string.format("Base Rank (%s)", rCfg.name)
                        end
                        break
                    end
                end
            end

            targetRankIndex = qualifiedRankIdx

            if isWelcomeRank then
                local holdSecs = math.max(0, guildWelcomeHoldDays) * 86400
                local elapsed = math.max(0, nowTs - (welcomeJoinTs or nowTs))
                if holdSecs > 0 and elapsed < holdSecs then
                    if guildWelcomeEarly and qualifiedIsSelling and rankIndex > qualifiedRankIdx then
                        action = "PROMOTE"
                        targetRankIndex = qualifiedRankIdx
                        statusReason = "+ Early Graduate -> " .. qualifiedReason
                    else
                        local remStr = FormatWelcomeDurationShort(holdSecs - elapsed)
                        local qName = GetFinalGuildRankName(guildId, qualifiedRankIdx) or ("Rank " .. qualifiedRankIdx)
                        action = "KEEP"
                        targetRankIndex = rankIndex
                        isExempt = true
                        statusReason = qualifiedIsSelling
                            and string.format("+ Welcome Hold (%s left | Ready: %s)", remStr, qName)
                            or string.format("+ Welcome Grace (%s left)", remStr)
                    end
                else
                    if rankIndex > qualifiedRankIdx then
                        action = "PROMOTE"
                        targetRankIndex = qualifiedRankIdx
                        statusReason = qualifiedIsSelling
                            and ("+ Welcome Done -> " .. qualifiedReason)
                            or string.format("+ Welcome Expired -> %s", baseRankName)
                    elseif rankIndex < qualifiedRankIdx then
                        action = "DEMOTE"
                        targetRankIndex = qualifiedRankIdx
                        statusReason = qualifiedIsSelling
                            and ("+ Welcome Done -> " .. qualifiedReason)
                            or string.format("+ Welcome Expired -> %s", baseRankName)
                    else
                        action = "KEEP"
                        statusReason = "Welcome Maintained"
                    end
                end
            else
                -- In ESO: Lower rankIndex number = Higher guild authority
                if rankIndex > targetRankIndex then
                    action = "PROMOTE"
                    statusReason = qualifiedReason
                elseif rankIndex < targetRankIndex then
                    action = "DEMOTE"
                    statusReason = string.format("Below %s criteria", currentRankName)
                else
                    action = "KEEP"
                    statusReason = "Rank Maintained"
                end
            end

            -- Probation Grace protects recruits from demotion and marks unpromoted recruits as exempt
            if isProbation then
                if action == "DEMOTE" then
                    action = "KEEP"
                    targetRankIndex = rankIndex
                    statusReason = "[S] Probation Grace"
                    isExempt = true
                elseif action == "KEEP" and (rankIndex == numRanks or rankIndex == baseRankIndex) then
                    statusReason = "[S] Probation Grace"
                    isExempt = true
                end
            end

            -- No-Demote User Override or Conditional/No-Demote Note Shield: block demotions, allow promotions
            if userOverride == "nodemote" then
                if action == "DEMOTE" then
                    action = "KEEP"
                    targetRankIndex = rankIndex
                    statusReason = "[S] No-Demote User"
                    isExempt = true
                elseif action == "KEEP" then
                    statusReason = "[S] No-Demote User"
                    isExempt = true
                elseif action == "PROMOTE" then
                    statusReason = statusReason .. " [No-Demote]"
                end
            elseif isNoteProtected and noteAllowPromote then
                if action == "DEMOTE" then
                    action = "KEEP"
                    targetRankIndex = rankIndex
                    statusReason = "[S] " .. tostring(noteShieldReason)
                    isExempt = true
                elseif action == "KEEP" then
                    statusReason = "[S] " .. tostring(noteShieldReason)
                    isExempt = true
                elseif action == "PROMOTE" then
                    statusReason = statusReason .. " [No-Demote]"
                end
            end

            -- Apply Restrict Demotions safety option (per-guild local flag)
            if restrictDemotions and action == "DEMOTE" then
                action = "KEEP"
                targetRankIndex = rankIndex
                statusReason = "Demotion Restricted"
            end

            -- Apply Demote Step Cap over active non-officer/non-ignored ranks ONLY (never land on a VIP/ignored rank!)
            if action == "DEMOTE" and guildDemoteCap > 0 then
                local stepsTaken = 0
                local cappedRank = rankIndex
                for r = rankIndex + 1, targetRankIndex do
                    local rCfg = gConfig.ranks[r]
                    local isEligibleDest = rCfg and not rCfg.isOfficer and not rCfg.isIgnored and not rCfg.isWelcome and not self:IsOfficerCapableRank(guildId, r)
                    if isEligibleDest then
                        stepsTaken = stepsTaken + 1
                        cappedRank = r
                        if stepsTaken >= guildDemoteCap then
                            break
                        end
                    end
                end
                targetRankIndex = cappedRank
                if targetRankIndex == rankIndex then
                    action = "KEEP"
                    statusReason = "Demotion Capped"
                end
            end
        end

        local targetRankName = GetFinalGuildRankName(guildId, targetRankIndex) or ("Rank " .. targetRankIndex)

        table.insert(results, {
            guildId = guildId,
            guildName = guildName,
            guildShortTag = guildShortTag,
            guildBadgeColor = guildBadgeColor,
            memberIndex = i,
            displayName = displayName,
            note = cleanNote,
            currentRankIndex = rankIndex,
            currentRankName = currentRankName,
            targetRankIndex = targetRankIndex,
            targetRankName = targetRankName,
            action = action,
            isExempt = isExempt,
            userOverride = userOverride,
            salesGold = salesGold,
            salesCount = salesCount,
            donations = depGold,
            status = statusReason,
            selected = (action == "PROMOTE" or action == "DEMOTE"),
        })
    end

    return results
end

function FR:EvaluateAutoRanks(guildId)
    self:EnsureAutoRankState()
    if self.ReconcileOfficialStaffConfig then
        self:ReconcileOfficialStaffConfig()
    end

    local isAllRedfur = (guildId == 0) or (guildId == "ALL_REDFUR") or (guildId == nil and self.selectedGuildIndex == 0)
    local results = {}
    local evalScope = "ALL_REDFUR"

    if isAllRedfur then
        local rfGuilds = (self.GetRedfurGuilds and self:GetRedfurGuilds()) or {}
        for _, g in ipairs(rfGuilds) do
            local gRes = self:EvaluateSingleGuildAutoRanks(g.guildId)
            for _, item in ipairs(gRes) do
                table.insert(results, item)
            end
        end
    else
        local targetGuildId = self:ResolveGuildId(guildId or self.selectedGuildIndex or 1)
        if not targetGuildId or targetGuildId == 0 then return {} end
        evalScope = tostring(targetGuildId)
        results = self:EvaluateSingleGuildAutoRanks(targetGuildId)
    end

    -- Sort: Promotions first, then Demotions, then Keep / Exempt
    table.sort(results, function(a, b)
        local order = { PROMOTE = 1, DEMOTE = 2, KEEP = 3 }
        local oa = order[a.action] or 4
        local ob = order[b.action] or 4
        if oa ~= ob then return oa < ob end
        if (a.guildId or 0) ~= (b.guildId or 0) then
            return (a.guildShortTag or "") < (b.guildShortTag or "")
        end
        if a.action == "DEMOTE" and b.action == "DEMOTE" and a.currentRankIndex ~= b.currentRankIndex then
            return a.currentRankIndex < b.currentRankIndex
        end
        return a.displayName:lower() < b.displayName:lower()
    end)

    self.autoRankResults = results
    self._autoRankEvaluatedScope = evalScope
    return results
end

--[[ =========================================================================
     ACK-GATED BATCH EXECUTION ENGINE (POLITE SERVER PACING)
========================================================================= ]]--

local MIN_SPACING_MS = 1850
local BREATHER_EVERY_N = 8
local BREATHER_DURATION_MS = 4200
local ACK_TIMEOUT_MS = 4500

function FR:CleanupAutoRankBatch()
    EVENT_MANAGER:UnregisterForUpdate("FissalRelay_AutoRankBatch")
    EVENT_MANAGER:UnregisterForEvent("FissalRelay_AutoRankAck", EVENT_GUILD_MEMBER_RANK_CHANGED)
    EVENT_MANAGER:UnregisterForEvent("FissalRelay_AutoRankSchemaDrift1", EVENT_GUILD_RANKS_CHANGED)
    EVENT_MANAGER:UnregisterForEvent("FissalRelay_AutoRankSchemaDrift2", EVENT_GUILD_RANK_CHANGED)
    self.autoRankBatchRunning = false
    self.autoRankBatchActive = false
    self.autoRankPending = nil

    if self.autoRanksApplyBtn then self.autoRanksApplyBtn:SetHidden(false) end
    if self.autoRanksAbortBtn then self.autoRanksAbortBtn:SetHidden(true) end
end

function FR:PromptAndStartAutoRankBatch(guildId)
    if self.autoRankBatchRunning then
        self.PrintChat("|cFF5555[Fissal Ranks]|r Batch is already running!")
        return
    end
    local isAllRedfur = (guildId == 0) or (guildId == "ALL_REDFUR") or (guildId == nil and self.selectedGuildIndex == 0)
    local resolvedGuildId = isAllRedfur and 0 or self:ResolveGuildId(guildId or self.selectedGuildIndex or 1)
    local expectedScope = isAllRedfur and "ALL_REDFUR" or tostring(resolvedGuildId)
    if self._autoRankEvaluatedScope ~= expectedScope then
        self:EvaluateAutoRanks(isAllRedfur and 0 or resolvedGuildId)
        self:RefreshAutoRanksGrid(false)
    end

    local guildLabel = isAllRedfur and "* All Redfur Guilds (Post | Dealers | Caravan)" or (GetGuildName(resolvedGuildId) or "Guild")
    local sourceList = self.autoRankFilteredResults or self.autoRankResults or {}

    local pCount, dCount = 0, 0
    local perGuildCounts = {}
    for _, item in ipairs(sourceList) do
        if (isAllRedfur or item.guildId == resolvedGuildId)
            and item.selected and item.action ~= "KEEP"
            and item.targetRankIndex ~= item.currentRankIndex
        then
            if item.action == "PROMOTE" then pCount = pCount + 1
            elseif item.action == "DEMOTE" then dCount = dCount + 1 end
            local tag = item.guildShortTag or "Guild"
            perGuildCounts[tag] = (perGuildCounts[tag] or 0) + 1
        end
    end
    local total = pCount + dCount
    if total == 0 then
        self.PrintChat("|cFF9900[Fissal Ranks]|r No visible rank changes selected to apply.")
        return
    end

    local breakdownLine = ""
    if isAllRedfur then
        local parts = {}
        for _, tag in ipairs({ "Post", "Dealers", "Caravan" }) do
            if perGuildCounts[tag] and perGuildCounts[tag] > 0 then
                table.insert(parts, string.format("%s: %d", tag, perGuildCounts[tag]))
            end
        end
        if #parts > 0 then
            breakdownLine = string.format("|cE6C387Fleet Breakdown:|r |c00FFCC%s|r\n", table.concat(parts, "  |  "))
        end
    end

    local estSec = math.ceil(total * (MIN_SPACING_MS / 1000) + math.floor(total / BREATHER_EVERY_N) * (BREATHER_DURATION_MS / 1000))
    if self.ShowConfirmModal then
        self:ShowConfirmModal({
            title = isAllRedfur and "CONFIRM 1-CLICK ALL-REDFUR BATCH" or "CONFIRM AUTO-RANK BATCH",
            titleColor = "00FFCC",
            body = string.format(
                "|cE6C387Target:|r |cFFFFFF%s|r\n" ..
                "%s" ..
                "|cE6C387Selected Changes:|r |c59E08A%d Promote(s)|r  |  |cFF6666%d Demote(s)|r  (|c00FFCC%d total|r)\n" ..
                "|cE6C387Server Pacing:|r Polite |cFFD7001.85s|r per rank step + |cFFD7004.2s|r breather every 8 steps (~%ds)\n\n" ..
                "|cAAAAAAAll rank packets are ACK-gated, live-revalidated, and rate-guarded.|r",
                guildLabel, breakdownLine, pCount, dCount, total, estSec
            ),
            confirmText = string.format("Start Batch (%d)", total),
            cancelText = "Cancel",
            onConfirm = function()
                self:StartAutoRankBatch(resolvedGuildId)
            end,
        })
    else
        self:StartAutoRankBatch(resolvedGuildId)
    end
end

function FR:StartAutoRankBatch(guildId)
    if self.autoRankBatchRunning then
        self.PrintChat("|cFF5555[Fissal Ranks]|r Batch is already running!")
        return
    end
    self:CleanupAutoRankBatch()

    local isAllRedfur = (guildId == 0) or (guildId == "ALL_REDFUR") or (guildId == nil and self.selectedGuildIndex == 0)
    local defaultGuildId = isAllRedfur and 0 or self:ResolveGuildId(guildId or self.selectedGuildIndex or 1)
    local batchLabel = isAllRedfur and "All Redfur Guilds" or (GetGuildName(defaultGuildId) or "Guild")

    if not GuildPromote or not GuildDemote then
        self.PrintChat("|cFF5555[Error]|r GuildPromote / GuildDemote API functions not found on client! Aborting batch.")
        return
    end

    -- Per-action permission check so promote-only officers can cleanly run promote-only batches
    local permCache = {}
    local deniedActions = {}
    local function HasGuildActionAuthority(gId, action)
        if not gId or gId == 0 then return false end
        local pKey = tostring(gId) .. "|" .. tostring(action)
        if permCache[pKey] ~= nil then return permCache[pKey] end
        local isGM = IsPlayerGuildMaster and IsPlayerGuildMaster(gId)
        local ok = false
        if action == "PROMOTE" then
            ok = (isGM or (DoesPlayerHaveGuildPermission and DoesPlayerHaveGuildPermission(gId, GUILD_PERMISSION_PROMOTE))) == true
        elseif action == "DEMOTE" then
            ok = (isGM or (DoesPlayerHaveGuildPermission and DoesPlayerHaveGuildPermission(gId, GUILD_PERMISSION_DEMOTE))) == true
        end
        permCache[pKey] = ok
        if not ok and not deniedActions[pKey] then
            deniedActions[pKey] = true
            local permLabel = (action == "PROMOTE") and "Promote" or "Demote"
            self.PrintChat(string.format("|cFF5555Permission Denied:|r Missing %s permission in %s.", permLabel, GetGuildName(gId) or tostring(gId)))
        end
        return ok
    end

    local sourceList = self.autoRankFilteredResults or self.autoRankResults or {}
    local tasks = {}
    local activeGuildSet = {}
    for _, item in ipairs(sourceList) do
        if (isAllRedfur or item.guildId == defaultGuildId)
            and item.selected and item.action ~= "KEEP"
            and item.targetRankIndex ~= item.currentRankIndex
        then
            local itemGuildId = item.guildId or defaultGuildId
            if (isAllRedfur or itemGuildId == defaultGuildId) and HasGuildActionAuthority(itemGuildId, item.action) then
                item.guildId = itemGuildId
                item._stepsSent = 0
                item._maxSteps = math.min(math.abs((item.currentRankIndex or 1) - (item.targetRankIndex or 1)) + 2, 10)
                item._lastRankBeforeStep = nil
                activeGuildSet[itemGuildId] = true
                table.insert(tasks, item)
            end
        end
    end

    if #tasks == 0 then
        self.PrintChat("|cFF9900[Fissal Ranks]|r No authorized visible rank changes selected to apply.")
        return
    end

    self.autoRankTasks = tasks
    self.autoRankBatchRunning = true
    self.autoRankBatchActive = true
    self.autoRankTotalTasks = #tasks
    self.autoRankProcessedCount = 0
    self.autoRankSucceeded = 0
    self.autoRankTimedOut = 0
    self.autoRankSkipped = 0
    self.autoRankPacketsSent = 0
    self.autoRankPending = nil
    self.autoRankSentAt = 0
    self.autoRankNextAllowedAt = 0

    if self.autoRanksApplyBtn then self.autoRanksApplyBtn:SetHidden(true) end
    if self.autoRanksAbortBtn then self.autoRanksAbortBtn:SetHidden(false) end

    self.PrintChat(string.format("! |c00FFCC[Fissal Ranks]|r Starting polite paced batch for %s (%d changes @ 1.85s spacing)...", batchLabel, #tasks))

    local taskIdx = 1
    local myAccount = string.lower(string.gsub(GetDisplayName() or "", "^@", ""))

    local function ComputeNextAllowedTime(nowMs)
        local sent = FR.autoRankPacketsSent or 0
        if sent > 0 and (sent % BREATHER_EVERY_N == 0) then
            return nowMs + BREATHER_DURATION_MS
        end
        return nowMs + MIN_SPACING_MS
    end

    local function OnSchemaDrift(_, driftGuildId)
        if not FR.autoRankBatchRunning or not activeGuildSet[driftGuildId] then return end
        FR:CleanupAutoRankBatch()
        if FR.autoRanksProgressLbl then FR.autoRanksProgressLbl:SetText("Schema Drift") end
        FR.PrintChat("|cFF5555[Fissal Ranks]|r Guild rank structure modified mid-batch! Batch safely aborted to prevent mis-ranking.")
    end
    if EVENT_GUILD_RANKS_CHANGED then
        EVENT_MANAGER:RegisterForEvent("FissalRelay_AutoRankSchemaDrift1", EVENT_GUILD_RANKS_CHANGED, OnSchemaDrift)
    end
    if EVENT_GUILD_RANK_CHANGED then
        EVENT_MANAGER:RegisterForEvent("FissalRelay_AutoRankSchemaDrift2", EVENT_GUILD_RANK_CHANGED, OnSchemaDrift)
    end

    -- Register Server Ack Listener (supports multi-step GuildPromote / GuildDemote ladders across 1 or all Redfur guilds)
    EVENT_MANAGER:RegisterForEvent("FissalRelay_AutoRankAck", EVENT_GUILD_MEMBER_RANK_CHANGED, function(_, eventGuildId, displayNameOrIdx, newRankIndex)
        if not FR.autoRankBatchRunning or not FR.autoRankPending then return end
        local pendingGuildId = FR.autoRankPending.guildId or defaultGuildId
        if eventGuildId ~= pendingGuildId then return end

        local evName = displayNameOrIdx
        if type(displayNameOrIdx) == "number" and GetGuildMemberInfo then
            local infoName, _, infoRank = GetGuildMemberInfo(eventGuildId, displayNameOrIdx)
            evName = infoName
            if not newRankIndex then newRankIndex = infoRank end
        end

        if type(evName) == "string" and string.lower(evName) == string.lower(FR.autoRankPending.displayName or "") then
            local pendingItem = FR.autoRankPending
            FR.autoRankPending = nil
            local nowMs = GetGameTimeMilliseconds()
            FR.autoRankNextAllowedAt = ComputeNextAllowedTime(nowMs)

            if newRankIndex == pendingItem.targetRankIndex then
                FR.autoRankSucceeded = (FR.autoRankSucceeded or 0) + 1
                FR.autoRankProcessedCount = (FR.autoRankProcessedCount or 0) + 1
                taskIdx = taskIdx + 1
                if FR.autoRanksProgressLbl then
                    FR.autoRanksProgressLbl:SetText(string.format("Applied: %d / %d", FR.autoRankProcessedCount, FR.autoRankTotalTasks))
                end
            elseif pendingItem._lastRankBeforeStep and newRankIndex == pendingItem._lastRankBeforeStep then
                -- Rank did not move (permission boundary reached); do not loop!
                FR.autoRankSkipped = (FR.autoRankSkipped or 0) + 1
                FR.autoRankProcessedCount = (FR.autoRankProcessedCount or 0) + 1
                taskIdx = taskIdx + 1
            else
                -- Stepped closer to targetRankIndex; next tick after spacing will send the next step
                if FR.autoRanksProgressLbl then
                    FR.autoRanksProgressLbl:SetText(string.format("Stepping: %d / %d", FR.autoRankProcessedCount, FR.autoRankTotalTasks))
                end
            end
        end
    end)

    EVENT_MANAGER:RegisterForUpdate("FissalRelay_AutoRankBatch", 100, function()
        if not FR.autoRankBatchRunning then return end
        local now = GetGameTimeMilliseconds()

        if FR.autoRankPending then
            if (now - FR.autoRankSentAt) > ACK_TIMEOUT_MS then
                local p = FR.autoRankPending
                local pGuildId = p.guildId or defaultGuildId
                local mIdx = GetGuildMemberIndexFromDisplayName and GetGuildMemberIndexFromDisplayName(pGuildId, p.displayName)
                local liveRank = (mIdx and mIdx > 0) and select(3, GetGuildMemberInfo(pGuildId, mIdx)) or nil
                if liveRank == p.targetRankIndex then
                    FR.autoRankSucceeded = (FR.autoRankSucceeded or 0) + 1
                else
                    FR.autoRankTimedOut = (FR.autoRankTimedOut or 0) + 1
                end
                FR.autoRankPending = nil
                FR.autoRankProcessedCount = (FR.autoRankProcessedCount or 0) + 1
                taskIdx = taskIdx + 1
                FR.autoRankNextAllowedAt = ComputeNextAllowedTime(now)

                if FR.autoRanksProgressLbl then
                    FR.autoRanksProgressLbl:SetText(string.format("Applying: %d / %d", FR.autoRankProcessedCount, FR.autoRankTotalTasks))
                end
            else
                return
            end
        end

        if now < FR.autoRankNextAllowedAt then return end

        if taskIdx > #FR.autoRankTasks then
            FR:CleanupAutoRankBatch()
            FR.PrintChat(string.format("OK |c59E08A[Fissal Ranks]|r Batch Complete (%s): %d Succeeded, %d Timed Out, %d Skipped",
                batchLabel, FR.autoRankSucceeded or 0, FR.autoRankTimedOut or 0, FR.autoRankSkipped or 0))
            if FR.PlayFissalSound then
                FR:PlayFissalSound(SOUNDS and (SOUNDS.LEVEL_UP or SOUNDS.GUILD_ROSTER_ADDED))
            end
            FR:EvaluateAutoRanks(isAllRedfur and 0 or defaultGuildId)
            FR:UpdateAutoRanksUI()
            if FR.ScheduleRosterSnapshot then
                FR:ScheduleRosterSnapshot(3000, isAllRedfur and nil or defaultGuildId)
            end
            return
        end

        local item = FR.autoRankTasks[taskIdx]

        if item then
            local itemGuildId = item.guildId or defaultGuildId
            local memberIdx = GetGuildMemberIndexFromDisplayName and GetGuildMemberIndexFromDisplayName(itemGuildId, item.displayName)
            if not memberIdx or memberIdx <= 0 then
                FR.autoRankSkipped = (FR.autoRankSkipped or 0) + 1
                FR.autoRankProcessedCount = (FR.autoRankProcessedCount or 0) + 1
                taskIdx = taskIdx + 1
                FR.autoRankNextAllowedAt = now + 150
                return
            end

            local liveName, liveNote, currentRank = GetGuildMemberInfo(itemGuildId, memberIdx)
            if not currentRank or currentRank <= 0 then
                FR.autoRankSkipped = (FR.autoRankSkipped or 0) + 1
                FR.autoRankProcessedCount = (FR.autoRankProcessedCount or 0) + 1
                taskIdx = taskIdx + 1
                FR.autoRankNextAllowedAt = now + 150
                return
            end

            if currentRank == item.targetRankIndex then
                if (item._stepsSent or 0) > 0 then
                    FR.autoRankSucceeded = (FR.autoRankSucceeded or 0) + 1
                else
                    FR.autoRankSkipped = (FR.autoRankSkipped or 0) + 1
                end
                FR.autoRankProcessedCount = (FR.autoRankProcessedCount or 0) + 1
                taskIdx = taskIdx + 1
                FR.autoRankNextAllowedAt = now + 150
                return
            end

            -- Live pre-step safety re-validation (officer immunity, rank hierarchy, ignored/VIP, live DNR/LOA/PERM note, target safety)
            local arSettings = FR.savedVars and FR.savedVars.autoRanks or {}
            local gConfig = FR:GetGuildRankConfig(itemGuildId)
            local isGM = IsPlayerGuildMaster and IsPlayerGuildMaster(itemGuildId)
            local myIdx = GetGuildMemberIndexFromDisplayName and GetGuildMemberIndexFromDisplayName(itemGuildId, GetDisplayName())
            local myRankIndex = (myIdx and myIdx > 0) and select(3, GetGuildMemberInfo(itemGuildId, myIdx)) or nil
            local cleanLive = string.lower(string.gsub(tostring(liveName or item.displayName or ""), "^@", ""))
            local liveOverride = FR:GetUserAutoRankOverride(itemGuildId, liveName or item.displayName)
            local stepAction = (currentRank > item.targetRankIndex) and "PROMOTE" or "DEMOTE"

            local liveCanReadNotes = DoesPlayerHaveGuildPermission and DoesPlayerHaveGuildPermission(itemGuildId, GUILD_PERMISSION_NOTE_READ)
            local liveSkipReason = nil
            if cleanLive == myAccount then
                liveSkipReason = "Self protection"
            elseif liveCanReadNotes == false and (arSettings.protectDNR ~= false) then
                liveSkipReason = "Missing Note-Read permission (DNR Guard)"
            elseif not isGM and (not myRankIndex or myRankIndex <= 0 or currentRank <= myRankIndex or item.targetRankIndex <= myRankIndex) then
                liveSkipReason = "Target at/above your guild rank"
            elseif (arSettings.officerImmunity ~= false) and FR:IsOfficerCapableRank(itemGuildId, currentRank) then
                liveSkipReason = "Live officer immunity"
            elseif FR:IsOfficerCapableRank(itemGuildId, item.targetRankIndex) then
                liveSkipReason = "Target rank is officer-capable"
            elseif gConfig and gConfig.ranks and gConfig.ranks[currentRank] and gConfig.ranks[currentRank].isIgnored then
                liveSkipReason = "Live ignored/VIP rank"
            elseif gConfig and gConfig.ranks and gConfig.ranks[item.targetRankIndex] and gConfig.ranks[item.targetRankIndex].isIgnored then
                liveSkipReason = "Target rank is ignored/VIP"
            elseif gConfig and gConfig.ranks and gConfig.ranks[item.targetRankIndex] and gConfig.ranks[item.targetRankIndex].isWelcome then
                liveSkipReason = "Target rank is Welcome / New Member rank"
            elseif liveOverride == "ignore" then
                liveSkipReason = "Ignored user (frozen)"
            elseif liveOverride == "nodemote" and stepAction == "DEMOTE" then
                liveSkipReason = "No-Demote user shield"
            elseif gConfig and gConfig.ranks and gConfig.ranks[currentRank] and gConfig.ranks[currentRank].isWelcome then
                local holdDaysLive = tonumber(gConfig.welcomeHoldDays)
                if holdDaysLive == nil then holdDaysLive = 7 end
                if holdDaysLive > 0 and (gConfig.welcomeEarlyPromote ~= true) then
                    local exactJoinLive = FR.GetMemberJoinTimestamp and FR:GetMemberJoinTimestamp(itemGuildId, item.displayName) or nil
                    local awLive = FR.savedVars and FR.savedVars.autoWelcome
                    local awMap = awLive and awLive.firstSeen and awLive.firstSeen[itemGuildId]
                    local wrMap = arSettings and arSettings.welcomeFirstSeen and arSettings.welcomeFirstSeen[itemGuildId]
                    local jTs = exactJoinLive or (awMap and (awMap[cleanLive] or awMap["@" .. cleanLive])) or (wrMap and wrMap[cleanLive]) or nil
                    if jTs and (GetTimeStamp() - jTs) < (holdDaysLive * 86400) then
                        liveSkipReason = "Welcome / Trainee hold period still active"
                    end
                end
            end
            if not liveSkipReason then
                local isNoteShielded, noteReason, noteAllowPromote = CheckProtectedRankNote(liveNote, arSettings.protectDNR ~= false)
                if isNoteShielded and (not noteAllowPromote or stepAction == "DEMOTE") then
                    liveSkipReason = "Live note shield (" .. tostring(noteReason) .. ")"
                elseif not HasGuildActionAuthority(itemGuildId, stepAction) then
                    liveSkipReason = "Missing " .. stepAction .. " permission"
                end
            end

            if liveSkipReason then
                FR.PrintChat(string.format("|cFFCC00[Safety Skip]|r Skipped %s (%s): %s.",
                    tostring(item.displayName), GetGuildName(itemGuildId) or tostring(itemGuildId), liveSkipReason))
                FR.autoRankSkipped = (FR.autoRankSkipped or 0) + 1
                FR.autoRankProcessedCount = (FR.autoRankProcessedCount or 0) + 1
                taskIdx = taskIdx + 1
                FR.autoRankNextAllowedAt = now + 150
                return
            end

            if item._lastRankBeforeStep and currentRank == item._lastRankBeforeStep then
                -- Previous step did not change the member's rank; abort further steps on this member to prevent spam
                FR.autoRankTimedOut = (FR.autoRankTimedOut or 0) + 1
                FR.autoRankProcessedCount = (FR.autoRankProcessedCount or 0) + 1
                taskIdx = taskIdx + 1
                FR.autoRankNextAllowedAt = ComputeNextAllowedTime(now)
                return
            end

            -- Fixed per-item step budget computed once when queued (fixes 4+ rank jump deterministic abort)
            item._stepsSent = (item._stepsSent or 0) + 1
            local maxSteps = item._maxSteps or 10
            if item._stepsSent > maxSteps then
                FR.autoRankTimedOut = (FR.autoRankTimedOut or 0) + 1
                FR.autoRankProcessedCount = (FR.autoRankProcessedCount or 0) + 1
                taskIdx = taskIdx + 1
                FR.autoRankNextAllowedAt = ComputeNextAllowedTime(now)
                return
            end

            item._lastRankBeforeStep = currentRank
            FR.autoRankPending = item
            FR.autoRankSentAt = now
            FR.autoRankPacketsSent = (FR.autoRankPacketsSent or 0) + 1

            -- In ESO: Lower rankIndex = Higher rank authority
            if currentRank > item.targetRankIndex then
                GuildPromote(itemGuildId, item.displayName)
            else
                GuildDemote(itemGuildId, item.displayName)
            end
        else
            taskIdx = taskIdx + 1
        end
    end)
end

function FR:AbortAutoRankBatch()
    if not self.autoRankBatchRunning then return end
    self:CleanupAutoRankBatch()
    if self.autoRanksProgressLbl then self.autoRanksProgressLbl:SetText("Aborted") end
    self.PrintChat("|cFF5555[Fissal Ranks]|r Batch execution aborted by staff.")
    if self.PlayFissalSound then
        self:PlayFissalSound(SOUNDS and (SOUNDS.GENERAL_ALERT_ERROR or SOUNDS.NOTE_DISCARDED))
    end
end

--[[ =========================================================================
     UI CONSTRUCTION (CONSOLE TAB 6)
========================================================================= ]]--

function FR:BuildAutoRanksUI(parent)
    local wm = WINDOW_MANAGER
    local panel = wm:CreateControl("FissalRelay_Console_Tab6", parent, CT_CONTROL)
    panel:SetAnchorFill()
    panel:SetHidden(true)
    self.consoleTabs[6] = panel

    -- 1. Main Container Card
    local card = wm:CreateControl("$(parent)_Card", panel, CT_BACKDROP)
    card:SetAnchorFill()
    card:SetCenterColor(0.06, 0.06, 0.08, 0.85)
    card:SetEdgeColor(0.30, 0.25, 0.18, 0.70)
    card:SetEdgeTexture("", 8, 1, 0)
    card:SetMouseEnabled(true)

    -- 2. Title & Status
    local title = wm:CreateControl("$(parent)_Title", card, CT_LABEL)
    title:SetAnchor(TOPLEFT, card, TOPLEFT, 12, 8)
    title:SetDimensions(430, 22)
    title:SetMaxLineCount(1)
    title:SetFont("ZoFontGameBold")
    title:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    title:SetText("|cFF9900AUTO-RANK LEADERBOARD|r | |c00FFCCDues & Performance|r")
    self.autoRanksTitleLbl = title

    local statSummaryLbl = wm:CreateControl("$(parent)_Stats", card, CT_LABEL)
    statSummaryLbl:SetAnchor(TOPRIGHT, card, TOPRIGHT, -12, 8)
    statSummaryLbl:SetDimensions(465, 22)
    statSummaryLbl:SetMaxLineCount(1)
    statSummaryLbl:SetHorizontalAlignment(TEXT_ALIGN_RIGHT)
    statSummaryLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    statSummaryLbl:SetFont("ZoFontGameSmall")
    statSummaryLbl:SetText("Evaluated: --  |  Promote: --  |  Demote: --  |  Kept: --")
    self.autoRanksSummaryLbl = statSummaryLbl

    -- 3. Filter Bar & Action Buttons
    local controlRow = wm:CreateControl("$(parent)_Controls", card, CT_CONTROL)
    controlRow:SetAnchor(TOPLEFT, card, TOPLEFT, 12, 32)
    controlRow:SetAnchor(TOPRIGHT, card, TOPRIGHT, -12, 32)
    controlRow:SetHeight(28)
    self.autoRanksControlRow = controlRow

    -- Filter Buttons: All (42), Changes (62), Promote (78), Demote (74), Exempt (74) with 6px spacing
    local filters = {
        { id = "all", label = "All", width = 42 },
        { id = "changes", label = "Changes", width = 62 },
        { id = "promote", label = "|t14:14:EsoUI/Art/Buttons/large_uparrow_up.dds|t Promote", width = 78 },
        { id = "demote", label = "|t14:14:EsoUI/Art/Buttons/large_downarrow_up.dds|t Demote", width = 74 },
        { id = "exempt", label = "|t14:14:/esoui/art/miscellaneous/locked_up.dds|t Exempt", width = 74 },
    }
    self.autoRankFilterBtns = {}

    local curX = 0
    for _, f in ipairs(filters) do
        local btn = wm:CreateControl("$(parent)_F_" .. f.id, controlRow, CT_BUTTON)
        btn:SetAnchor(TOPLEFT, controlRow, TOPLEFT, curX, 2)
        btn:SetDimensions(f.width, 24)
        btn:SetFont("ZoFontGameSmall")
        btn:SetText(f.label)
        self:StyleTactileButton(btn, {
            normalBg = { 0.08, 0.08, 0.12, 0.85 },
            hoverBg = { 0.12, 0.18, 0.22, 0.95 },
            normalEdge = { 0.30, 0.30, 0.35, 0.65 },
            hoverEdge = { 0, 0.85, 0.75, 1.0 },
        })
        btn:SetHandler("OnClicked", function()
            self.autoRankFilter = f.id
            self:UpdateAutoRanksFilterButtons()
            self:RefreshAutoRanksGrid()
        end)
        self.autoRankFilterBtns[f.id] = btn
        curX = curX + f.width + 6
    end

    -- Lookback Window cycle button (width 64, 6px gap)
    local windowBtn = wm:CreateControl("$(parent)_WindowBtn", controlRow, CT_BUTTON)
    windowBtn:SetAnchor(TOPLEFT, controlRow, TOPLEFT, curX, 2)
    windowBtn:SetDimensions(64, 24)
    windowBtn:SetFont("ZoFontGameSmall")
    windowBtn:SetText("10 Days")
    self:StyleTactileButton(windowBtn, {
        normalBg = { 0.10, 0.08, 0.04, 0.85 },
        hoverBg = { 0.18, 0.14, 0.06, 0.95 },
        normalEdge = { 0.60, 0.45, 0.15, 0.70 },
        hoverEdge = { 0.95, 0.70, 0.20, 1.0 },
        tooltipTitle = "Global Lookback Window",
        tooltipText = "GLOBAL SETTING (shared across ALL guilds): Cycle the sales & bank dues audit window (7, 10, 14, 15, or 30 days).",
    })
    windowBtn:SetHandler("OnClicked", function()
        local cycles = { 7, 10, 14, 15, 30 }
        local cur = self.autoRankLookbackDays or 10
        local nextVal = 10
        for idx, v in ipairs(cycles) do
            if v == cur then
                nextVal = cycles[(idx % #cycles) + 1]
                break
            end
        end
        self.autoRankLookbackDays = nextVal
        if self.savedVars and self.savedVars.autoRanks then
            self.savedVars.autoRanks.lookbackDays = nextVal
            self.savedVars.autoRanks.updatedAt = GetTimeStamp()
            self.savedVars.autoRanks.updatedBy = GetDisplayName() or "@Staff"
            if self.MarkSavedVarsDirty then
                self:MarkSavedVarsDirty("rank_config")
            end
        end
        windowBtn:SetText(nextVal .. " Days")
        local gId = (self.selectedGuildIndex == 0) and 0 or self:ResolveGuildId(self.selectedGuildIndex or 1)
        self:EvaluateAutoRanks(gId)
        self:UpdateAutoRanksUI()
    end)
    self.autoRanksWindowBtn = windowBtn

    -- Right Action Buttons: Explicit non-colliding coordinates from TOPRIGHT with 6px spacing
    local applyBtn = wm:CreateControl("$(parent)_ApplyBtn", controlRow, CT_BUTTON)
    applyBtn:SetAnchor(TOPRIGHT, controlRow, TOPRIGHT, 0, 2)
    applyBtn:SetDimensions(134, 24)
    applyBtn:SetFont("ZoFontGameBold")
    applyBtn:SetText("Apply Changes")
    self:StyleTactileButton(applyBtn, {
        normalBg = { 0.20, 0.12, 0.04, 0.95 },
        hoverBg = { 0.28, 0.18, 0.06, 1.00 },
        normalEdge = { 0.95, 0.65, 0.15, 0.95 },
        hoverEdge = { 1.00, 0.85, 0.25, 1.00 },
        normalTextColor = { 1, 0.85, 0.20, 1 },
    })
    applyBtn:SetHandler("OnClicked", function()
        local gId = (self.selectedGuildIndex == 0) and 0 or self:ResolveGuildId(self.selectedGuildIndex or 1)
        self:PromptAndStartAutoRankBatch(gId)
    end)
    self.autoRanksApplyBtn = applyBtn

    local abortBtn = wm:CreateControl("$(parent)_AbortBtn", controlRow, CT_BUTTON)
    abortBtn:SetAnchor(TOPRIGHT, controlRow, TOPRIGHT, 0, 2)
    abortBtn:SetDimensions(134, 24)
    abortBtn:SetFont("ZoFontGameBold")
    abortBtn:SetText("|cFF5555[STOP / ABORT]|r")
    abortBtn:SetHidden(true)
    self:StyleTactileButton(abortBtn, {
        normalBg = { 0.25, 0.05, 0.05, 0.95 },
        hoverBg = { 0.35, 0.08, 0.08, 1.00 },
        normalEdge = { 0.95, 0.25, 0.25, 1.00 },
        hoverEdge = { 1.00, 0.40, 0.40, 1.00 },
        normalTextColor = { 1, 0.4, 0.4, 1 },
    })
    abortBtn:SetHandler("OnClicked", function()
        self:AbortAutoRankBatch()
    end)
    self.autoRanksAbortBtn = abortBtn

    local evalBtn = wm:CreateControl("$(parent)_EvalBtn", controlRow, CT_BUTTON)
    evalBtn:SetAnchor(TOPRIGHT, controlRow, TOPRIGHT, -140, 2)
    evalBtn:SetDimensions(74, 24)
    evalBtn:SetFont("ZoFontGameBold")
    evalBtn:SetText("Evaluate")
    self:StyleTactileButton(evalBtn, {
        normalBg = { 0.04, 0.14, 0.14, 0.90 },
        hoverBg = { 0.06, 0.22, 0.20, 0.98 },
        normalEdge = { 0, 0.80, 0.70, 0.85 },
        hoverEdge = { 0, 1.00, 0.90, 1.00 },
        normalTextColor = { 0, 1, 0.85, 1 },
    })
    evalBtn:SetHandler("OnClicked", function()
        local gId = (self.selectedGuildIndex == 0) and 0 or self:ResolveGuildId(self.selectedGuildIndex or 1)
        self:EvaluateAutoRanks(gId)
        self:UpdateAutoRanksUI()
    end)

    -- [✉ Auto-Welcome] Button (widened to 134px, anchored at -220, 6px gap from evalBtn)
    local welcomeBtn = wm:CreateControl("$(parent)_WelcomeBtn", controlRow, CT_BUTTON)
    welcomeBtn:SetAnchor(TOPRIGHT, controlRow, TOPRIGHT, -220, 2)
    welcomeBtn:SetDimensions(134, 24)
    welcomeBtn:SetFont("ZoFontGameBold")
    welcomeBtn:SetText("Auto-Welcome")
    self:StyleTactileButton(welcomeBtn, {
        normalBg = { 0.08, 0.08, 0.12, 0.85 },
        hoverBg = { 0.12, 0.18, 0.22, 0.95 },
        normalEdge = { 0.30, 0.30, 0.35, 0.65 },
        hoverEdge = { 0, 0.85, 0.75, 1.0 },
        normalTextColor = { 0.7, 0.8, 0.85, 1 },
        tooltipTitle = "Auto-Welcome Recruits",
        tooltipText = "View pending guild recruits, configure onboarding welcome letter, and dispatch welcome mails.",
    })
    welcomeBtn:SetHandler("OnClicked", function()
        self:ToggleAutoWelcomeDrawer()
    end)
    self.autoRanksWelcomeBtn = welcomeBtn

    -- [⚙ Rank Dues] Button (width 98, shifted to -360 to clear widened 134px welcomeBtn with 6px gap)
    local configBtn = wm:CreateControl("$(parent)_ConfigBtn", controlRow, CT_BUTTON)
    configBtn:SetAnchor(TOPRIGHT, controlRow, TOPRIGHT, -360, 2)
    configBtn:SetDimensions(98, 24)
    configBtn:SetFont("ZoFontGameBold")
    configBtn:SetText("Rank Dues")
    self:StyleTactileButton(configBtn, {
        normalBg = { 0.06, 0.12, 0.18, 0.90 },
        hoverBg = { 0.10, 0.20, 0.28, 0.98 },
        normalEdge = { 0.20, 0.60, 0.90, 0.85 },
        hoverEdge = { 0.40, 0.80, 1.00, 1.00 },
        normalTextColor = { 0.4, 0.85, 1, 1 },
        hoverTextColor = { 0.7, 0.95, 1, 1 },
        tooltipTitle = "Per-Guild Rank Dues & Welcome Setup",
        tooltipText = "Open the Per-Guild ladder editor to customize sales/dues thresholds, VIP/Ignored ranks, and the Welcome/New-Member hold period independently for each guild.",
    })
    configBtn:SetHandler("OnClicked", function()
        self:ToggleRankConfigDrawer()
    end)
    self.autoRanksConfigBtn = configBtn

    -- 4. Table Header Row (Aligned with ZO_ScrollList Contents Area)
    local headerRow = wm:CreateControl("$(parent)_Header", card, CT_BACKDROP)
    headerRow:SetAnchor(TOPLEFT, card, TOPLEFT, 10, 64)
    headerRow:SetAnchor(TOPRIGHT, card, TOPRIGHT, -26, 64)
    headerRow:SetHeight(24)
    headerRow:SetCenterColor(0.08, 0.08, 0.12, 0.95)
    headerRow:SetEdgeColor(0.25, 0.25, 0.30, 0.65)
    headerRow:SetEdgeTexture("", 8, 1, 0)
    self.autoRanksHeaderRow = headerRow

    -- Master Checkbox
    local masterCheck = wm:CreateControl("$(parent)_MasterCheck", headerRow, CT_BUTTON)
    masterCheck:SetAnchor(LEFT, headerRow, LEFT, 8, 0)
    masterCheck:SetDimensions(20, 20)
    masterCheck:SetFont("ZoFontGameBold")
    masterCheck:SetText("[X]")
    masterCheck:SetNormalFontColor(0, 1, 0.8, 1)
    masterCheck.allSelected = true
    masterCheck:SetHandler("OnClicked", function()
        masterCheck.allSelected = not masterCheck.allSelected
        masterCheck:SetText(masterCheck.allSelected and "[X]" or "[ ]")
        for _, item in ipairs(self.autoRankFilteredResults or {}) do
            if item.action ~= "KEEP" then
                item.selected = masterCheck.allSelected
            end
        end
        self:RefreshAutoRanksGrid(true)
    end)
    self.autoRanksMasterCheck = masterCheck

    local function MakeHdrLbl(name, anchorCtrl, anchorPoint, toPoint, x, width, text)
        local l = wm:CreateControl("$(parent)_" .. name, headerRow, CT_LABEL)
        l:SetAnchor(anchorPoint, anchorCtrl, toPoint, x, 0)
        l:SetDimensions(width, 22)
        l:SetFont("ZoFontGameBold")
        l:SetColor(0.80, 0.78, 0.70, 1)
        l:SetVerticalAlignment(TEXT_ALIGN_CENTER)
        l:SetMaxLineCount(1)
        l:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
        l:SetText(text)
        return l
    end

    local hMember = MakeHdrLbl("HMember", masterCheck, LEFT, RIGHT, 8, 175, "MEMBER (@NAME)")
    local hCurRank = MakeHdrLbl("HCurRank", hMember, LEFT, RIGHT, 6, 120, "CURRENT RANK")
    local hTgtRank = MakeHdrLbl("HTgtRank", hCurRank, LEFT, RIGHT, 6, 128, "TARGET RANK")
    local hAction = MakeHdrLbl("HAction", hTgtRank, LEFT, RIGHT, 6, 94, "ACTION")
    local hSales = MakeHdrLbl("HSales", hAction, LEFT, RIGHT, 6, 94, "SALES GOLD")
    local hDep = MakeHdrLbl("HDep", hSales, LEFT, RIGHT, 6, 90, "BANK DUES")
    local hNote = MakeHdrLbl("HNote", hDep, LEFT, RIGHT, 6, 120, "ASSESSMENT & NOTES")

    -- 5. Pooled Virtual ZO_ScrollList with Burnished-Brass Scrollbar
    local scrollList = self:CreateBrassScrollList(
        "FissalRelay_AutoRanksScrollList",
        card,
        27,
        function(row)
            row:SetMouseEnabled(true)

            local checkBtn = wm:CreateControl("$(parent)_Check", row, CT_BUTTON)
            checkBtn:SetAnchor(LEFT, row, LEFT, 8, 0)
            checkBtn:SetDimensions(20, 20)
            checkBtn:SetFont("ZoFontGameSmall")
            checkBtn:SetText("[X]")
            row.check = checkBtn

            local memberLbl = wm:CreateControl("$(parent)_Member", row, CT_LABEL)
            memberLbl:SetAnchor(LEFT, checkBtn, RIGHT, 8, 0)
            memberLbl:SetDimensions(175, 20)
            memberLbl:SetFont("ZoFontGameSmall")
            memberLbl:SetVerticalAlignment(TEXT_ALIGN_CENTER)
            memberLbl:SetMaxLineCount(1)
            memberLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
            row.member = memberLbl

            local curRankLbl = wm:CreateControl("$(parent)_CurRank", row, CT_LABEL)
            curRankLbl:SetAnchor(LEFT, memberLbl, RIGHT, 6, 0)
            curRankLbl:SetDimensions(120, 20)
            curRankLbl:SetFont("ZoFontGameSmall")
            curRankLbl:SetVerticalAlignment(TEXT_ALIGN_CENTER)
            curRankLbl:SetMaxLineCount(1)
            curRankLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
            row.curRank = curRankLbl

            local tgtRankLbl = wm:CreateControl("$(parent)_TgtRank", row, CT_LABEL)
            tgtRankLbl:SetAnchor(LEFT, curRankLbl, RIGHT, 6, 0)
            tgtRankLbl:SetDimensions(128, 20)
            tgtRankLbl:SetFont("ZoFontGameSmall")
            tgtRankLbl:SetVerticalAlignment(TEXT_ALIGN_CENTER)
            tgtRankLbl:SetMaxLineCount(1)
            tgtRankLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
            row.tgtRank = tgtRankLbl

            local actLbl = wm:CreateControl("$(parent)_Act", row, CT_LABEL)
            actLbl:SetAnchor(LEFT, tgtRankLbl, RIGHT, 6, 0)
            actLbl:SetDimensions(94, 20)
            actLbl:SetFont("ZoFontGameSmall")
            actLbl:SetVerticalAlignment(TEXT_ALIGN_CENTER)
            actLbl:SetMaxLineCount(1)
            actLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
            row.action = actLbl

            local salesLbl = wm:CreateControl("$(parent)_Sales", row, CT_LABEL)
            salesLbl:SetAnchor(LEFT, actLbl, RIGHT, 6, 0)
            salesLbl:SetDimensions(94, 20)
            salesLbl:SetFont("ZoFontGameSmall")
            salesLbl:SetVerticalAlignment(TEXT_ALIGN_CENTER)
            salesLbl:SetMaxLineCount(1)
            salesLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
            row.sales = salesLbl

            local depLbl = wm:CreateControl("$(parent)_Dep", row, CT_LABEL)
            depLbl:SetAnchor(LEFT, salesLbl, RIGHT, 6, 0)
            depLbl:SetDimensions(90, 20)
            depLbl:SetFont("ZoFontGameSmall")
            depLbl:SetVerticalAlignment(TEXT_ALIGN_CENTER)
            depLbl:SetMaxLineCount(1)
            depLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
            row.dep = depLbl

            local noteLbl = wm:CreateControl("$(parent)_Note", row, CT_LABEL)
            noteLbl:SetAnchor(LEFT, depLbl, RIGHT, 6, 0)
            noteLbl:SetAnchor(RIGHT, row, RIGHT, -8, 0)
            noteLbl:SetHeight(20)
            noteLbl:SetMaxLineCount(1)
            noteLbl:SetFont("ZoFontGameSmall")
            noteLbl:SetVerticalAlignment(TEXT_ALIGN_CENTER)
            noteLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
            row.note = noteLbl

            row:SetHandler("OnMouseEnter", function(control)
                if control.rowBg then
                    control.rowBg:SetCenterColor(0.10, 0.10, 0.16, 0.90)
                    control.rowBg:SetEdgeColor(0.90, 0.70, 0.20, 0.85)
                end
                if control.memberData then
                    local m = control.memberData
                    InitializeTooltip(InformationTooltip, control, RIGHT, 5, 0)
                    InformationTooltip:AddLine(string.format("|c00FFCC%s|r", m.displayName), "ZoFontGameBold")
                    if m.guildName then
                        InformationTooltip:AddLine(string.format("- Guild: |cFFD700%s|r", m.guildName), "ZoFontGameSmall")
                    end
                    InformationTooltip:AddLine(string.format("- Current Rank: |cFFFFFF%s|r (#%d)", m.currentRankName, m.currentRankIndex), "ZoFontGameSmall")
                    InformationTooltip:AddLine(string.format("- Target Rank: |c59E08A%s|r (#%d)", m.targetRankName, m.targetRankIndex), "ZoFontGameSmall")
                    InformationTooltip:AddLine(string.format("- Action: |c%s%s|r",
                        m.action == "PROMOTE" and "59E08A" or (m.action == "DEMOTE" and "FF6666" or "888888"), m.action), "ZoFontGameSmall")
                    InformationTooltip:AddLine(string.format("- Sales: |cFFD700%s gold|r (%d sales in lookback)", ZO_LocalizeDecimalNumber(m.salesGold), m.salesCount), "ZoFontGameSmall")
                    InformationTooltip:AddLine(string.format("- Bank Dues / Deposits: |c59E08A%s gold|r", ZO_LocalizeDecimalNumber(m.donations)), "ZoFontGameSmall")
                    InformationTooltip:AddLine(string.format("- Assessment: |cE6C387%s|r", m.status or "--"), "ZoFontGameSmall")
                    if m.userOverride == "ignore" then
                        InformationTooltip:AddLine("- User Override: |cFFCC00Ignored (Full Freeze)|r", "ZoFontGameSmall")
                    elseif m.userOverride == "nodemote" then
                        InformationTooltip:AddLine("- User Override: |cFFD700No-Demote (Promote OK)|r", "ZoFontGameSmall")
                    end
                    if m.note and m.note ~= "" then
                        InformationTooltip:AddLine(string.format("- Guild Note: |c888888%s|r", m.note), "ZoFontGameSmall")
                    end
                    InformationTooltip:AddLine("|c888888Right-Click row to cycle: Normal -> Ignore (Freeze) -> No-Demote|r", "ZoFontGameSmall")
                end
            end)
            row:SetHandler("OnMouseUp", function(control, button, upInside)
                if upInside and button == MOUSE_BUTTON_INDEX_RIGHT and control.memberData then
                    self:CycleUserAutoRankOverride(control.memberData.guildId, control.memberData.displayName)
                end
            end)
            row:SetHandler("OnMouseExit", function(control)
                if control.rowBg then
                    if (control.rowIndex or 1) % 2 == 0 then
                        control.rowBg:SetCenterColor(0.065, 0.062, 0.085, 0.78)
                    else
                        control.rowBg:SetCenterColor(0.045, 0.045, 0.065, 0.70)
                    end
                    control.rowBg:SetEdgeColor(0.22, 0.18, 0.12, 0.42)
                end
                ClearTooltip(InformationTooltip)
            end)
        end,
        function(row, item, idx)
            if not item then return end
            self:BindAutoRankRow(row, item, idx)
        end
    )
    scrollList:SetAnchor(TOPLEFT, card, TOPLEFT, 10, 90)
    scrollList:SetAnchor(BOTTOMRIGHT, card, BOTTOMRIGHT, -10, -34)
    self.autoRanksScrollList = scrollList

    -- 6. Footer Status Bar (with dedicated 210px progress ribbon relocated out of cramped controlRow)
    local footerY = -8
    local pageLbl = wm:CreateControl("$(parent)_PageLbl", card, CT_LABEL)
    pageLbl:SetAnchor(BOTTOMRIGHT, card, BOTTOMRIGHT, -14, footerY)
    pageLbl:SetFont("ZoFontGameSmall")
    pageLbl:SetText("0 members")
    self.autoRanksPageLbl = pageLbl

    local progLbl = wm:CreateControl("$(parent)_ProgLbl", card, CT_LABEL)
    progLbl:SetAnchor(RIGHT, pageLbl, LEFT, -14, 0)
    progLbl:SetDimensions(210, 18)
    progLbl:SetMaxLineCount(1)
    progLbl:SetHorizontalAlignment(TEXT_ALIGN_RIGHT)
    progLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    progLbl:SetFont("ZoFontGameBold")
    progLbl:SetColor(0.25, 0.95, 0.85, 1)
    progLbl:SetText("")
    self.autoRanksProgressLbl = progLbl

    local footerStatLbl = wm:CreateControl("$(parent)_FooterStat", card, CT_LABEL)
    footerStatLbl:SetAnchor(BOTTOMLEFT, card, BOTTOMLEFT, 12, footerY)
    footerStatLbl:SetAnchor(BOTTOMRIGHT, progLbl, BOTTOMLEFT, -12, 0)
    footerStatLbl:SetMaxLineCount(1)
    footerStatLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    footerStatLbl:SetFont("ZoFontGameSmall")
    footerStatLbl:SetText("Auto-Ranks: Ready  |  Mouse-wheel or drag brass scrollbar")
    self.autoRanksFooterLbl = footerStatLbl

    -- 7. Rank Dues Configuration Drawer Modal
    self:BuildRankConfigDrawer(card)
    self:BuildAutoWelcomeDrawer(card)
end

--[[ =========================================================================
     RANK DUES CONFIGURATION DRAWER MODAL
========================================================================= ]]--

function FR:BuildRankConfigDrawer(parent)
    local wm = WINDOW_MANAGER
    local drawer = wm:CreateControl("$(parent)_RankDrawer", parent, CT_CONTROL)
    drawer:SetAnchor(TOPLEFT, parent, TOPLEFT, 4, 4)
    drawer:SetAnchor(BOTTOMRIGHT, parent, BOTTOMRIGHT, -4, -4)
    drawer:SetMouseEnabled(true)
    drawer:SetHandler("OnMouseWheel", function() end)
    drawer:SetHidden(true)
    self.rankConfigDrawer = drawer

    -- Dedicated opaque plate guaranteeing zero label or texture bleed-through
    local bg = wm:CreateControl("$(parent)_Bg", drawer, CT_BACKDROP)
    bg:SetAnchorFill()
    bg:SetCenterColor(0.04, 0.04, 0.07, 1.0)
    bg:SetEdgeColor(0.95, 0.70, 0.20, 0.95)
    bg:SetEdgeTexture("", 8, 1, 0)
    bg:SetDrawLayer(DL_BACKGROUND)
    bg:SetDrawLevel(0)

    local defBg = wm:CreateControlFromVirtual("$(parent)_DefBg", drawer, "ZO_DefaultBackdrop")
    defBg:SetAnchorFill()
    defBg:SetAlpha(1.0)
    defBg:SetDrawLayer(DL_BACKGROUND)
    defBg:SetDrawLevel(1)

    local munge = wm:CreateControl("$(parent)_Munge", drawer, CT_TEXTURE)
    munge:SetAnchorFill()
    munge:SetTexture("EsoUI/Art/Performance/StatusMeterMunge.dds")
    munge:SetColor(0.05, 0.04, 0.08, 0.98)
    munge:SetDrawLayer(DL_BACKGROUND)
    munge:SetDrawLevel(2)

    -- Drawer Header
    local dTitle = wm:CreateControl("$(parent)_Title", drawer, CT_LABEL)
    dTitle:SetAnchor(TOPLEFT, drawer, TOPLEFT, 16, 10)
    dTitle:SetFont("ZoFontGameBold")
    dTitle:SetText("|cFF9900RANK DUES & LEADERBOARD THRESHOLDS|r  |c00FFCC(Setup Ladder)|r")
    self.rankDrawerTitleLbl = dTitle

    local closeBtn = wm:CreateControl("$(parent)_CloseBtn", drawer, CT_BUTTON)
    closeBtn:SetAnchor(TOPRIGHT, drawer, TOPRIGHT, -14, 10)
    closeBtn:SetDimensions(26, 26)
    closeBtn:SetFont("ZoFontGameBold")
    closeBtn:SetText("X")
    self:StyleTactileButton(closeBtn, {
        normalBg = { 0.15, 0.05, 0.05, 0.85 },
        hoverBg = { 0.30, 0.08, 0.08, 0.95 },
        normalEdge = { 0.60, 0.20, 0.20, 0.80 },
        hoverEdge = { 1.00, 0.30, 0.30, 1.00 },
        normalTextColor = { 1, 0.5, 0.5, 1 },
        hoverTextColor = { 1, 0.8, 0.8, 1 },
        tooltipTitle = "Close Rank Dues Setup",
    })
    closeBtn:SetHandler("OnClicked", function()
        self:CloseRankConfigDrawer()
    end)

    -- Quick Guild Switcher Pills inside Rank Dues Drawer (Post / Dealers / Caravan)
    self.rankDrawerGuildBtns = {}
    local pillSpecs = {
        { id = 788815, label = "Post" },
        { id = 865409, label = "Dealers" },
        { id = 822467, label = "Caravan" },
    }
    local prevPill = closeBtn
    for idx = #pillSpecs, 1, -1 do
        local spec = pillSpecs[idx]
        local pBtn = wm:CreateControl("$(parent)_GPill_" .. spec.id, drawer, CT_BUTTON)
        pBtn:SetAnchor(RIGHT, prevPill, LEFT, -6, 0)
        pBtn:SetDimensions(74, 22)
        pBtn:SetFont("ZoFontGameSmall")
        pBtn:SetText(spec.label)
        self:StyleTactileButton(pBtn, {
            normalBg = { 0.08, 0.08, 0.12, 0.85 },
            hoverBg = { 0.14, 0.18, 0.24, 0.95 },
            normalEdge = { 0.30, 0.30, 0.35, 0.65 },
            hoverEdge = { 0.95, 0.75, 0.20, 1.0 },
            tooltipTitle = "Edit Rank Dues: " .. spec.label,
            tooltipText = "Switch the Rank Dues editor to this Redfur guild. Changes synchronize across all Redfur staff via the Fissal Relay.",
        })
        pBtn:SetHandler("OnClicked", function()
            if self.rankDrawerGuildId then
                self:CommitRankConfigEditBoxes(self.rankDrawerGuildId)
            end
            self.rankDrawerGuildId = spec.id
            self:RefreshRankConfigDrawer()
        end)
        self.rankDrawerGuildBtns[spec.id] = pBtn
        prevPill = pBtn
    end

    local dSub = wm:CreateControl("$(parent)_Sub", drawer, CT_LABEL)
    dSub:SetAnchor(TOPLEFT, drawer, TOPLEFT, 16, 32)
    dSub:SetFont("ZoFontGameSmall")
    dSub:SetText("Configure minimum sales gold, sale counts, and bank dues per rank. Synced across Redfur Staff.")
    self.rankDrawerSubLbl = dSub

    -- Column Headers Bar
    local hdrBar = wm:CreateControl("$(parent)_ColHdr", drawer, CT_BACKDROP)
    hdrBar:SetAnchor(TOPLEFT, drawer, TOPLEFT, 16, 52)
    hdrBar:SetAnchor(TOPRIGHT, drawer, TOPRIGHT, -16, 52)
    hdrBar:SetHeight(20)
    hdrBar:SetCenterColor(0.06, 0.06, 0.09, 0.80)
    hdrBar:SetEdgeColor(0.20, 0.20, 0.25, 0.40)
    hdrBar:SetEdgeTexture("", 8, 1, 0)

    local function MakeColHdr(name, anchorCtrl, anchorPoint, toPoint, x, width, text)
        local l = wm:CreateControl("$(parent)_" .. name, hdrBar, CT_LABEL)
        l:SetAnchor(anchorPoint, anchorCtrl, toPoint, x, 0)
        l:SetDimensions(width, 20)
        l:SetFont("ZoFontGameSmall")
        l:SetColor(0.70, 0.68, 0.60, 1)
        l:SetVerticalAlignment(TEXT_ALIGN_CENTER)
        l:SetText(text)
        return l
    end
    local hRank   = MakeColHdr("HRank",   hdrBar,  TOPLEFT, TOPLEFT, 10,  150, "RANK (#)")
    local hVIP    = MakeColHdr("HVIP",    hRank,   LEFT,    RIGHT,   8,   82,  "ROLE")
    local hSales  = MakeColHdr("HSales",  hVIP,    LEFT,    RIGHT,   8,   116, "MIN SALES (GOLD)")
    local hCount  = MakeColHdr("HCount",  hSales,  LEFT,    RIGHT,   8,   76,  "COUNT (#)")
    local hDues   = MakeColHdr("HDues",   hCount,  LEFT,    RIGHT,   8,   110, "MIN DUES (GOLD)")
    local hMode   = MakeColHdr("HMode",   hDues,   LEFT,    RIGHT,   8,   76,  "MODE")
    local hStatus = MakeColHdr("HStatus", hMode,   LEFT,    RIGHT,   8,   150, "STATUS / NOTES")

    -- Rank Configuration Rows (Up to 10 ranks supported)
    self.rankDrawerRows = {}
    local rowStartY = 74

    for r = 1, 10 do
        local rCtrl = wm:CreateControl("$(parent)_RRow_" .. r, drawer, CT_BACKDROP)
        rCtrl:SetAnchor(TOPLEFT, drawer, TOPLEFT, 16, rowStartY + (r - 1) * 34)
        rCtrl:SetAnchor(TOPRIGHT, drawer, TOPRIGHT, -16, rowStartY + (r - 1) * 34)
        rCtrl:SetHeight(30)
        rCtrl:SetCenterColor(0.06, 0.06, 0.09, 0.70)
        rCtrl:SetEdgeColor(0.20, 0.20, 0.25, 0.50)
        rCtrl:SetEdgeTexture("", 8, 1, 0)

        local rNameLbl = wm:CreateControl("$(parent)_Name", rCtrl, CT_LABEL)
        rNameLbl:SetAnchor(LEFT, rCtrl, LEFT, 10, 0)
        rNameLbl:SetDimensions(150, 22)
        rNameLbl:SetMaxLineCount(1)
        rNameLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
        rNameLbl:SetFont("ZoFontGameBold")
        rNameLbl:SetVerticalAlignment(TEXT_ALIGN_CENTER)
        rCtrl.nameLbl = rNameLbl

        -- Role Toggle Button: Active -> Ignored (VIP) -> Welcome (New Member / Grace)
        local ignoreBtn = wm:CreateControl("$(parent)_IgnoreBtn", rCtrl, CT_BUTTON)
        ignoreBtn:SetAnchor(LEFT, rNameLbl, RIGHT, 8, 0)
        ignoreBtn:SetDimensions(82, 22)
        ignoreBtn:SetFont("ZoFontGameSmall")
        ignoreBtn:SetText("Active")
        self:StyleTactileButton(ignoreBtn, {
            normalBg = { 0.08, 0.08, 0.12, 0.85 },
            hoverBg = { 0.14, 0.14, 0.20, 0.95 },
            normalEdge = { 0.30, 0.30, 0.35, 0.65 },
            tooltipTitle = "Cycle Rank Role",
            tooltipText = "Click to cycle: Active (selling/floor rank) -> Ignored (VIP/protected) -> Welcome (new-member grace rank with configurable hold duration).",
        })
        rCtrl.ignoreBtn = ignoreBtn

        -- Inline Welcome Hold Controls (visible ONLY on the designated Welcome / New Member rank row)
        local wHoldLbl = wm:CreateControl("$(parent)_WHoldLbl", rCtrl, CT_LABEL)
        wHoldLbl:SetAnchor(LEFT, ignoreBtn, RIGHT, 8, 0)
        wHoldLbl:SetDimensions(36, 22)
        wHoldLbl:SetVerticalAlignment(TEXT_ALIGN_CENTER)
        wHoldLbl:SetFont("ZoFontGameSmall")
        wHoldLbl:SetColor(0.55, 0.95, 0.72, 1)
        wHoldLbl:SetText("Hold:")
        wHoldLbl:SetHidden(true)

        local wDecBtn = wm:CreateControl("$(parent)_WDec", rCtrl, CT_BUTTON)
        wDecBtn:SetAnchor(LEFT, wHoldLbl, RIGHT, 4, 0)
        wDecBtn:SetDimensions(20, 22)
        wDecBtn:SetFont("ZoFontGameBold")
        wDecBtn:SetText("<")
        self:StyleTactileButton(wDecBtn, { normalBg = { 0.06, 0.14, 0.10, 0.90 }, normalEdge = { 0.20, 0.70, 0.42, 0.80 } })
        wDecBtn:SetHidden(true)

        local wValLbl = wm:CreateControl("$(parent)_WVal", rCtrl, CT_LABEL)
        wValLbl:SetAnchor(LEFT, wDecBtn, RIGHT, 4, 0)
        wValLbl:SetDimensions(30, 22)
        wValLbl:SetHorizontalAlignment(TEXT_ALIGN_CENTER)
        wValLbl:SetVerticalAlignment(TEXT_ALIGN_CENTER)
        wValLbl:SetFont("ZoFontGameBold")
        wValLbl:SetColor(0.45, 1.0, 0.65, 1)
        wValLbl:SetText("1")
        wValLbl:SetHidden(true)

        local wIncBtn = wm:CreateControl("$(parent)_WInc", rCtrl, CT_BUTTON)
        wIncBtn:SetAnchor(LEFT, wValLbl, RIGHT, 4, 0)
        wIncBtn:SetDimensions(20, 22)
        wIncBtn:SetFont("ZoFontGameBold")
        wIncBtn:SetText(">")
        self:StyleTactileButton(wIncBtn, { normalBg = { 0.06, 0.14, 0.10, 0.90 }, normalEdge = { 0.20, 0.70, 0.42, 0.80 } })
        wIncBtn:SetHidden(true)

        local wUnitBtn = wm:CreateControl("$(parent)_WUnit", rCtrl, CT_BUTTON)
        wUnitBtn:SetAnchor(LEFT, wIncBtn, RIGHT, 6, 0)
        wUnitBtn:SetDimensions(62, 22)
        wUnitBtn:SetFont("ZoFontGameSmall")
        wUnitBtn:SetText("Weeks")
        self:StyleTactileButton(wUnitBtn, {
            normalBg = { 0.06, 0.16, 0.12, 0.92 },
            hoverBg = { 0.10, 0.24, 0.18, 1.0 },
            normalEdge = { 0.25, 0.80, 0.50, 0.85 },
            normalTextColor = { 0.45, 1.0, 0.68, 1 },
            tooltipTitle = "Hold Duration Unit",
            tooltipText = "Switch between Days and Weeks for keeping new members on this Welcome rank before graduating.",
        })
        wUnitBtn:SetHidden(true)

        local wModeBtn = wm:CreateControl("$(parent)_WMode", rCtrl, CT_BUTTON)
        wModeBtn:SetAnchor(LEFT, wUnitBtn, RIGHT, 8, 0)
        wModeBtn:SetDimensions(118, 22)
        wModeBtn:SetFont("ZoFontGameSmall")
        wModeBtn:SetText("Hold Full Term")
        self:StyleTactileButton(wModeBtn, {
            normalBg = { 0.08, 0.12, 0.16, 0.92 },
            hoverBg = { 0.12, 0.18, 0.24, 1.0 },
            normalEdge = { 0.25, 0.65, 0.85, 0.85 },
            normalTextColor = { 0.65, 0.92, 1.0, 1 },
            tooltipTitle = "Welcome Graduation Policy",
            tooltipText = "HOLD FULL TERM: Keeps recruits on this rank for the full duration before graduating into their earned selling rank (or floor).\nEARLY ON SALE: Promotes early if they qualify for a selling rank, while still shielding 0-sale recruits until the timer expires.",
        })
        wModeBtn:SetHidden(true)

        local wSummaryLbl = wm:CreateControl("$(parent)_WSummary", rCtrl, CT_LABEL)
        wSummaryLbl:SetAnchor(LEFT, wModeBtn, RIGHT, 8, 0)
        wSummaryLbl:SetAnchor(RIGHT, rCtrl, RIGHT, -8, 0)
        wSummaryLbl:SetHeight(22)
        wSummaryLbl:SetVerticalAlignment(TEXT_ALIGN_CENTER)
        wSummaryLbl:SetMaxLineCount(1)
        wSummaryLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
        wSummaryLbl:SetFont("ZoFontGameSmall")
        wSummaryLbl:SetColor(0.55, 0.92, 0.72, 1)
        wSummaryLbl:SetHidden(true)

        rCtrl.wHoldLbl = wHoldLbl
        rCtrl.wDecBtn = wDecBtn
        rCtrl.wValLbl = wValLbl
        rCtrl.wIncBtn = wIncBtn
        rCtrl.wUnitBtn = wUnitBtn
        rCtrl.wModeBtn = wModeBtn
        rCtrl.wSummaryLbl = wSummaryLbl

        -- Sales Stepper & EditBox
        local sDecBtn = wm:CreateControl("$(parent)_SDec", rCtrl, CT_BUTTON)
        sDecBtn:SetAnchor(LEFT, ignoreBtn, RIGHT, 8, 0)
        sDecBtn:SetDimensions(18, 22)
        sDecBtn:SetFont("ZoFontGameBold")
        sDecBtn:SetText("<")
        self:StyleTactileButton(sDecBtn, { normalBg = { 0.10, 0.10, 0.15, 0.80 } })

        local sEditBg = wm:CreateControlFromVirtual("$(parent)_SEditBg", rCtrl, "ZO_EditBackdrop")
        sEditBg:SetAnchor(LEFT, sDecBtn, RIGHT, 4, 0)
        sEditBg:SetDimensions(72, 22)
        local sEdit = wm:CreateControlFromVirtual("$(parent)_SEdit", sEditBg, "ZO_DefaultEditForBackdrop")
        sEdit:SetAnchorFill()
        sEdit:SetFont("ZoFontGameSmall")
        sEdit:SetColor(1, 0.85, 0.2, 1)
        sEdit:SetTextType(TEXT_TYPE_NUMERIC)
        sEdit:SetMaxInputChars(9)
        rCtrl.sEdit = sEdit
        rCtrl.sEditBg = sEditBg

        local sIncBtn = wm:CreateControl("$(parent)_SInc", rCtrl, CT_BUTTON)
        sIncBtn:SetAnchor(LEFT, sEditBg, RIGHT, 4, 0)
        sIncBtn:SetDimensions(18, 22)
        sIncBtn:SetFont("ZoFontGameBold")
        sIncBtn:SetText(">")
        self:StyleTactileButton(sIncBtn, { normalBg = { 0.10, 0.10, 0.15, 0.80 } })

        -- Sales Count Stepper & EditBox
        local cDecBtn = wm:CreateControl("$(parent)_CDec", rCtrl, CT_BUTTON)
        cDecBtn:SetAnchor(LEFT, sIncBtn, RIGHT, 8, 0)
        cDecBtn:SetDimensions(18, 22)
        cDecBtn:SetFont("ZoFontGameBold")
        cDecBtn:SetText("<")
        self:StyleTactileButton(cDecBtn, { normalBg = { 0.10, 0.10, 0.15, 0.80 } })

        local cEditBg = wm:CreateControlFromVirtual("$(parent)_CEditBg", rCtrl, "ZO_EditBackdrop")
        cEditBg:SetAnchor(LEFT, cDecBtn, RIGHT, 4, 0)
        cEditBg:SetDimensions(32, 22)
        local cEdit = wm:CreateControlFromVirtual("$(parent)_CEdit", cEditBg, "ZO_DefaultEditForBackdrop")
        cEdit:SetAnchorFill()
        cEdit:SetFont("ZoFontGameSmall")
        cEdit:SetColor(0.2, 0.9, 1.0, 1)
        cEdit:SetTextType(TEXT_TYPE_NUMERIC)
        cEdit:SetMaxInputChars(4)
        rCtrl.cEdit = cEdit
        rCtrl.cEditBg = cEditBg

        local cIncBtn = wm:CreateControl("$(parent)_CInc", rCtrl, CT_BUTTON)
        cIncBtn:SetAnchor(LEFT, cEditBg, RIGHT, 4, 0)
        cIncBtn:SetDimensions(18, 22)
        cIncBtn:SetFont("ZoFontGameBold")
        cIncBtn:SetText(">")
        self:StyleTactileButton(cIncBtn, { normalBg = { 0.10, 0.10, 0.15, 0.80 } })

        -- Dues Stepper & EditBox
        local dDecBtn = wm:CreateControl("$(parent)_DDec", rCtrl, CT_BUTTON)
        dDecBtn:SetAnchor(LEFT, cIncBtn, RIGHT, 8, 0)
        dDecBtn:SetDimensions(18, 22)
        dDecBtn:SetFont("ZoFontGameBold")
        dDecBtn:SetText("<")
        self:StyleTactileButton(dDecBtn, { normalBg = { 0.10, 0.10, 0.15, 0.80 } })

        local dEditBg = wm:CreateControlFromVirtual("$(parent)_DEditBg", rCtrl, "ZO_EditBackdrop")
        dEditBg:SetAnchor(LEFT, dDecBtn, RIGHT, 4, 0)
        dEditBg:SetDimensions(66, 22)
        local dEdit = wm:CreateControlFromVirtual("$(parent)_DEdit", dEditBg, "ZO_DefaultEditForBackdrop")
        dEdit:SetAnchorFill()
        dEdit:SetFont("ZoFontGameSmall")
        dEdit:SetColor(0.35, 0.88, 0.55, 1)
        dEdit:SetTextType(TEXT_TYPE_NUMERIC)
        dEdit:SetMaxInputChars(9)
        rCtrl.dEdit = dEdit
        rCtrl.dEditBg = dEditBg

        local dIncBtn = wm:CreateControl("$(parent)_DInc", rCtrl, CT_BUTTON)
        dIncBtn:SetAnchor(LEFT, dEditBg, RIGHT, 4, 0)
        dIncBtn:SetDimensions(18, 22)
        dIncBtn:SetFont("ZoFontGameBold")
        dIncBtn:SetText(">")
        self:StyleTactileButton(dIncBtn, { normalBg = { 0.10, 0.10, 0.15, 0.80 } })

        -- Mode Button
        local modeBtn = wm:CreateControl("$(parent)_ModeBtn", rCtrl, CT_BUTTON)
        modeBtn:SetAnchor(LEFT, dIncBtn, RIGHT, 8, 0)
        modeBtn:SetDimensions(76, 22)
        modeBtn:SetFont("ZoFontGameSmall")
        modeBtn:SetText("Mode: OR")
        self:StyleTactileButton(modeBtn, {
            normalBg = { 0.08, 0.12, 0.10, 0.85 },
            hoverBg = { 0.12, 0.18, 0.15, 0.95 },
            normalEdge = { 0.20, 0.60, 0.40, 0.70 },
        })
        rCtrl.modeBtn = modeBtn

        -- Officer / Floor Status Label
        local offLbl = wm:CreateControl("$(parent)_OffLbl", rCtrl, CT_LABEL)
        offLbl:SetAnchor(LEFT, modeBtn, RIGHT, 8, 0)
        offLbl:SetDimensions(150, 22)
        offLbl:SetFont("ZoFontGameSmall")
        offLbl:SetVerticalAlignment(TEXT_ALIGN_CENTER)
        offLbl:SetText("")
        rCtrl.offLbl = offLbl

        rCtrl.sDecBtn = sDecBtn
        rCtrl.sIncBtn = sIncBtn
        rCtrl.cDecBtn = cDecBtn
        rCtrl.cIncBtn = cIncBtn
        rCtrl.dDecBtn = dDecBtn
        rCtrl.dIncBtn = dIncBtn

        self.rankDrawerRows[r] = rCtrl
    end

    -- Drawer Footer Action Buttons
    local resetBtn = wm:CreateControl("$(parent)_ResetBtn", drawer, CT_BUTTON)
    resetBtn:SetAnchor(BOTTOMLEFT, drawer, BOTTOMLEFT, 16, -12)
    resetBtn:SetDimensions(180, 26)
    resetBtn:SetFont("ZoFontGameSmall")
    resetBtn:SetText("Reset to Redfur Presets")
    self:StyleTactileButton(resetBtn, {
        normalBg = { 0.14, 0.08, 0.04, 0.90 },
        hoverBg = { 0.22, 0.12, 0.06, 0.98 },
        normalEdge = { 0.80, 0.45, 0.15, 0.80 },
    })
    resetBtn:SetHandler("OnClicked", function()
        local gId = self.rankDrawerGuildId or self:ResolveGuildId(self.selectedGuildIndex or 1)
        self.savedVars.autoRanks.guildConfigs[tostring(gId)] = self:GetDefaultRankConfig(gId)
        self:StampGuildRankConfigUpdated(gId)
        self:RefreshRankConfigDrawer()
        local evalTarget = (self.selectedGuildIndex == 0) and 0 or gId
        self:EvaluateAutoRanks(evalTarget)
        self:UpdateAutoRanksUI()
        self.PrintChat("Rank ladder reset to Redfur default presets for " .. (GetGuildName(gId) or "Guild"))
    end)

    local probationBtn = wm:CreateControl("$(parent)_ProbationBtn", drawer, CT_BUTTON)
    probationBtn:SetAnchor(LEFT, resetBtn, RIGHT, 10, 0)
    probationBtn:SetDimensions(128, 26)
    probationBtn:SetFont("ZoFontGameSmall")
    probationBtn:SetText("Probation: 7d")
    self:StyleTactileButton(probationBtn, {
        normalBg = { 0.06, 0.12, 0.14, 0.90 },
        hoverBg = { 0.10, 0.18, 0.22, 0.98 },
        normalEdge = { 0.20, 0.65, 0.75, 0.80 },
        hoverEdge = { 0.35, 0.90, 1.00, 1.00 },
        normalTextColor = { 0.45, 0.90, 1.00, 1 },
        tooltipTitle = "New Member Probation Grace",
        tooltipText = "Cycle probation days (0, 3, 5, 7, 10, 14) for this guild. Recruits inside this window cannot be demoted.",
    })
    probationBtn:SetHandler("OnClicked", function()
        local gId = self.rankDrawerGuildId or self:ResolveGuildId(self.selectedGuildIndex or 1)
        local cfg = self:GetGuildRankConfig(gId)
        if not cfg then return end
        local cur = tonumber(cfg.probationDays) or 7
        local nextVal = PROBATION_STEPS[1]
        for idx, v in ipairs(PROBATION_STEPS) do
            if v == cur then
                nextVal = PROBATION_STEPS[(idx % #PROBATION_STEPS) + 1]
                break
            elseif v > cur then
                nextVal = v
                break
            end
        end
        cfg.probationDays = nextVal
        self:StampGuildRankConfigUpdated(gId)
        self:RefreshRankConfigDrawer()
    end)
    self.rankDrawerProbationBtn = probationBtn

    local demoteCapBtn = wm:CreateControl("$(parent)_DemoteCapBtn", drawer, CT_BUTTON)
    demoteCapBtn:SetAnchor(LEFT, probationBtn, RIGHT, 8, 0)
    demoteCapBtn:SetDimensions(128, 26)
    demoteCapBtn:SetFont("ZoFontGameSmall")
    demoteCapBtn:SetText("Demote Cap: 1")
    self:StyleTactileButton(demoteCapBtn, {
        normalBg = { 0.12, 0.08, 0.14, 0.90 },
        hoverBg = { 0.18, 0.12, 0.22, 0.98 },
        normalEdge = { 0.60, 0.40, 0.80, 0.80 },
        hoverEdge = { 0.85, 0.60, 1.00, 1.00 },
        normalTextColor = { 0.85, 0.70, 1.00, 1 },
        tooltipTitle = "Max Demote Steps Per Run",
        tooltipText = "Cycle maximum ranks a member can be demoted in one batch (1, 2, 3, 5, 8) for this guild.",
    })
    demoteCapBtn:SetHandler("OnClicked", function()
        local gId = self.rankDrawerGuildId or self:ResolveGuildId(self.selectedGuildIndex or 1)
        local cfg = self:GetGuildRankConfig(gId)
        if not cfg then return end
        local cur = tonumber(cfg.demoteCap) or 1
        local nextVal = DEMOTE_CAP_STEPS[1]
        for idx, v in ipairs(DEMOTE_CAP_STEPS) do
            if v == cur then
                nextVal = DEMOTE_CAP_STEPS[(idx % #DEMOTE_CAP_STEPS) + 1]
                break
            elseif v > cur then
                nextVal = v
                break
            end
        end
        cfg.demoteCap = nextVal
        self:StampGuildRankConfigUpdated(gId)
        self:RefreshRankConfigDrawer()
    end)
    self.rankDrawerDemoteCapBtn = demoteCapBtn

    local saveBtn = wm:CreateControl("$(parent)_SaveBtn", drawer, CT_BUTTON)
    saveBtn:SetAnchor(BOTTOMRIGHT, drawer, BOTTOMRIGHT, -16, -12)
    saveBtn:SetDimensions(160, 26)
    saveBtn:SetFont("ZoFontGameBold")
    saveBtn:SetText("Save & Re-Evaluate")
    self:StyleTactileButton(saveBtn, {
        normalBg = { 0.04, 0.16, 0.12, 0.95 },
        hoverBg = { 0.06, 0.24, 0.18, 1.00 },
        normalEdge = { 0, 0.90, 0.70, 0.95 },
        normalTextColor = { 0, 1, 0.85, 1 },
    })
    saveBtn:SetHandler("OnClicked", function()
        local gId = self.rankDrawerGuildId or self:ResolveGuildId(self.selectedGuildIndex or 1)
        self:CommitRankConfigEditBoxes(gId)
        self:StampGuildRankConfigUpdated(gId)
        self:CloseRankConfigDrawer()
        local evalTarget = (self.selectedGuildIndex == 0) and 0 or gId
        self:EvaluateAutoRanks(evalTarget)
        self:UpdateAutoRanksUI()
        self.PrintChat("Rank ladder thresholds saved & queued for Staff Relay sync! Roster re-evaluated.")
    end)

    local cleanDnrBtn = wm:CreateControl("$(parent)_CleanDnrBtn", drawer, CT_BUTTON)
    cleanDnrBtn:SetAnchor(RIGHT, saveBtn, LEFT, -8, 0)
    cleanDnrBtn:SetDimensions(128, 26)
    cleanDnrBtn:SetFont("ZoFontGameSmall")
    cleanDnrBtn:SetText("Clean DNR (0)")
    self:StyleTactileButton(cleanDnrBtn, {
        normalBg = { 0.08, 0.08, 0.12, 0.88 },
        hoverBg = { 0.18, 0.14, 0.06, 0.98 },
        normalEdge = { 0.45, 0.45, 0.55, 0.70 },
        hoverEdge = { 1.0, 0.78, 0.20, 1.0 },
        normalTextColor = { 0.85, 0.85, 0.85, 1 },
        hoverTextColor = { 1, 1, 1, 1 },
        tooltipTitle = "Clean DNR Tags from Guild Notes",
        tooltipText = "Migrates any remaining DNR / No-Demote notes into synced Ignored Users, then strips ONLY the DNR tag from guild notes (preserving donation history and Do Not Kick text).",
    })
    cleanDnrBtn:SetHandler("OnClicked", function()
        local gId = self.rankDrawerGuildId or self:ResolveGuildId(self.selectedGuildIndex or 1)
        self:StartCleanDnrNotesBatch(gId)
    end)
    self.rankDrawerCleanDnrBtn = cleanDnrBtn

    local ignoredUsersLbl = wm:CreateControl("$(parent)_IgnoredUsersLbl", drawer, CT_LABEL)
    ignoredUsersLbl:SetAnchor(LEFT, demoteCapBtn, RIGHT, 8, 0)
    ignoredUsersLbl:SetAnchor(RIGHT, cleanDnrBtn, LEFT, -8, 0)
    ignoredUsersLbl:SetHeight(26)
    ignoredUsersLbl:SetVerticalAlignment(TEXT_ALIGN_CENTER)
    ignoredUsersLbl:SetMaxLineCount(1)
    ignoredUsersLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    ignoredUsersLbl:SetFont("ZoFontGameSmall")
    ignoredUsersLbl:SetColor(0.85, 0.80, 0.55, 1)
    ignoredUsersLbl:SetText("Ignored Users: 0")
    self.rankDrawerIgnoredLbl = ignoredUsersLbl

    if self.ApplyPopupDrawOrder then
        self:ApplyPopupDrawOrder(drawer, DT_HIGH)
    end
end

function FR:CommitRankConfigEditBoxes(guildId)
    if not self.rankDrawerRows then return end
    local gId = guildId or self.rankDrawerGuildId or self:ResolveGuildId(self.selectedGuildIndex or 1)
    if not gId or gId == 0 then return end
    local numRanks = (GetNumGuildRanks and GetNumGuildRanks(gId)) or 0
    if numRanks <= 0 then return end
    local gConfig = self:GetGuildRankConfig(gId)
    if not gConfig or not gConfig.ranks then return end

    for r = 1, math.min(#self.rankDrawerRows, numRanks) do
        local rCtrl = self.rankDrawerRows[r]
        local rCfg = gConfig.ranks[r]
        if rCtrl and rCfg and not rCtrl:IsHidden() and not rCfg.isOfficer and not rCfg.isIgnored and not rCfg.isWelcome then
            if rCtrl.sEdit and not rCtrl.sEditBg:IsHidden() then
                local v = SanitizeNonNegInt(rCtrl.sEdit:GetText(), 1e11)
                rCfg.minSales = v
                rCtrl.sEdit:SetText(tostring(v))
                if rCtrl.sEdit.LoseFocus then rCtrl.sEdit:LoseFocus() end
            end
            if rCtrl.cEdit and not rCtrl.cEditBg:IsHidden() then
                local v = SanitizeNonNegInt(rCtrl.cEdit:GetText(), 1e6)
                rCfg.minSalesCount = v
                rCtrl.cEdit:SetText(tostring(v))
                if rCtrl.cEdit.LoseFocus then rCtrl.cEdit:LoseFocus() end
            end
            if rCtrl.dEdit and not rCtrl.dEditBg:IsHidden() then
                local v = SanitizeNonNegInt(rCtrl.dEdit:GetText(), 1e11)
                rCfg.minDues = v
                rCtrl.dEdit:SetText(tostring(v))
                if rCtrl.dEdit.LoseFocus then rCtrl.dEdit:LoseFocus() end
            end
        end
    end
end

function FR:SetAutoRanksTableHidden(hidden)
    if self.autoRanksTitleLbl then self.autoRanksTitleLbl:SetHidden(hidden) end
    if self.autoRanksSummaryLbl then self.autoRanksSummaryLbl:SetHidden(hidden) end
    if self.autoRanksControlRow then self.autoRanksControlRow:SetHidden(hidden) end
    if self.autoRanksHeaderRow then self.autoRanksHeaderRow:SetHidden(hidden) end
    if self.autoRanksScrollList then self.autoRanksScrollList:SetHidden(hidden) end
    if self.autoRanksFooterLbl then self.autoRanksFooterLbl:SetHidden(hidden) end
    if self.autoRanksPageLbl then self.autoRanksPageLbl:SetHidden(hidden) end
end

function FR:OpenRankConfigDrawer()
    if not self.rankConfigDrawer then return end
    if self.autoWelcomeDrawer and not self.autoWelcomeDrawer:IsHidden() then
        self:CloseAutoWelcomeDrawer()
    end
    if self.selectedGuildIndex and self.selectedGuildIndex > 0 then
        self.rankDrawerGuildId = self:ResolveGuildId(self.selectedGuildIndex)
    elseif not self.rankDrawerGuildId then
        self.rankDrawerGuildId = self:ResolveGuildId(self.lastSingleGuildIndex or 1)
    end
    self:SetAutoRanksTableHidden(true)
    self:RefreshRankConfigDrawer()
    self.rankConfigDrawer:SetHidden(false)
    if self.ApplyPopupDrawOrder then
        self:ApplyPopupDrawOrder(self.rankConfigDrawer, DT_HIGH)
    end
end

function FR:CloseRankConfigDrawer()
    if not self.rankConfigDrawer then return end
    self.rankConfigDrawer:SetHidden(true)
    if not self.autoWelcomeDrawer or self.autoWelcomeDrawer:IsHidden() then
        self:SetAutoRanksTableHidden(false)
        self:RenderAutoRanksRows()
    end
end

function FR:ToggleRankConfigDrawer()
    if not self.rankConfigDrawer then return end
    if self.rankConfigDrawer:IsHidden() then
        self:OpenRankConfigDrawer()
    else
        self:CloseRankConfigDrawer()
    end
end

function FR:RefreshRankConfigDrawer()
    local gId = self.rankDrawerGuildId or self:ResolveGuildId(self.selectedGuildIndex or 1)
    local numRanks = (gId and GetNumGuildRanks and GetNumGuildRanks(gId)) or 0
    if numRanks <= 0 then
        -- Fall back to an active guild the player actually belongs to so phantom rows never render
        local fallbackId = self:ResolveGuildId(self.lastSingleGuildIndex or 1)
        if fallbackId and fallbackId > 0 and GetNumGuildRanks and (GetNumGuildRanks(fallbackId) or 0) > 0 then
            gId = fallbackId
            numRanks = GetNumGuildRanks(gId) or 0
        else
            numRanks = 0
        end
    end
    self.rankDrawerGuildId = gId
    local gConfig = (numRanks > 0) and self:GetGuildRankConfig(gId) or { ranks = {} }
    local gName = (gId and GetGuildName and GetGuildName(gId)) or ""
    if gName == "" then
        gName = (gConfig and gConfig.guildName and gConfig.guildName ~= "") and gConfig.guildName or ("Guild " .. tostring(gId or 0))
    end

    if numRanks > 0 and (not gConfig or not gConfig.ranks) then
        gConfig = self:GetDefaultRankConfig(gId)
    end

    if self.rankDrawerTitleLbl then
        self.rankDrawerTitleLbl:SetText(string.format("|cFF9900PER-GUILD RANK DUES:|r |c00FFCC%s|r", gName))
    end
    if self.rankDrawerSubLbl then
        local syncInfo = "|c59E08A! Staff Relay Sync Active|r"
        if (tonumber(gConfig.updatedAt) or 0) > 0 and gConfig.updatedBy and gConfig.updatedBy ~= "" then
            syncInfo = string.format("|c59E08A! Synced by %s|r", tostring(gConfig.updatedBy))
        end
        self.rankDrawerSubLbl:SetText(string.format("|cFFD700Applies ONLY to %s|r (Lookback Window is Global)  |  %s", gName, syncInfo))
    end
    if self.rankDrawerProbationBtn then
        self.rankDrawerProbationBtn:SetText(string.format("Probation: %dd", tonumber(gConfig.probationDays) or 7))
    end
    if self.rankDrawerDemoteCapBtn then
        self.rankDrawerDemoteCapBtn:SetText(string.format("Demote Cap: %d", tonumber(gConfig.demoteCap) or 1))
    end
    if self.rankDrawerIgnoredLbl then
        local ignCount = 0
        if type(gConfig.ignoredUsers) == "table" then
            for _ in pairs(gConfig.ignoredUsers) do
                ignCount = ignCount + 1
            end
        end
        self.rankDrawerIgnoredLbl:SetText(string.format("Ignored Users: %d", ignCount))
    end
    if self.rankDrawerCleanDnrBtn then
        local dnrCount = (numRanks > 0 and self.CountCleanableDnrNotes) and self:CountCleanableDnrNotes(gId) or 0
        self.rankDrawerCleanDnrBtn:SetText(dnrCount > 0 and string.format("Clean DNR (%d)", dnrCount) or "DNR Clean OK")
        if self.UpdateTactileTheme then
            if dnrCount > 0 then
                self:UpdateTactileTheme(self.rankDrawerCleanDnrBtn, {
                    normalBg = { 0.16, 0.11, 0.03, 0.92 },
                    hoverBg = { 0.24, 0.17, 0.05, 0.98 },
                    normalEdge = { 0.90, 0.68, 0.18, 0.90 },
                    hoverEdge = { 1.0, 0.85, 0.30, 1.0 },
                    normalTextColor = { 1.0, 0.86, 0.35, 1 },
                    hoverTextColor = { 1, 1, 1, 1 },
                })
            else
                self:UpdateTactileTheme(self.rankDrawerCleanDnrBtn, {
                    normalBg = { 0.05, 0.11, 0.08, 0.85 },
                    hoverBg = { 0.08, 0.16, 0.12, 0.95 },
                    normalEdge = { 0.25, 0.60, 0.40, 0.70 },
                    hoverEdge = { 0.35, 0.90, 0.55, 0.95 },
                    normalTextColor = { 0.45, 0.90, 0.62, 1 },
                    hoverTextColor = { 1, 1, 1, 1 },
                })
            end
        end
    end

    if self.rankDrawerGuildBtns then
        for pillGuildId, pBtn in pairs(self.rankDrawerGuildBtns) do
            local isMember = (GetGuildName and (GetGuildName(pillGuildId) or "") ~= "")
                and (GetNumGuildRanks and (GetNumGuildRanks(pillGuildId) or 0) > 0)
            pBtn:SetHidden(not isMember)
            if isMember then
                local isSel = (pillGuildId == gId)
                self:UpdateTactileTheme(pBtn, {
                    normalBg = isSel and { 0.22, 0.16, 0.04, 0.95 } or { 0.08, 0.08, 0.12, 0.85 },
                    hoverBg = { 0.28, 0.20, 0.06, 1.00 },
                    normalEdge = isSel and { 0.95, 0.75, 0.20, 1.00 } or { 0.30, 0.30, 0.35, 0.65 },
                    normalTextColor = isSel and { 1, 0.85, 0.20, 1 } or { 0.7, 0.75, 0.8, 1 },
                })
            end
        end
    end

    for r = 1, #self.rankDrawerRows do
        local rCtrl = self.rankDrawerRows[r]
        if r <= numRanks then
            rCtrl:SetHidden(false)
            local rCfg = (gConfig.ranks and gConfig.ranks[r]) or { name = (GetFinalGuildRankName and GetFinalGuildRankName(gId, r)) or string.format("Rank %d", r), minSales = 0, minSalesCount = 0, minDues = 0, mode = "OR", isOfficer = (r <= 2), isIgnored = false, isWelcome = false }
            local isOfficer = rCfg.isOfficer or self:IsOfficerCapableRank(gId, r) or (r <= 2)
            local isIgnored = rCfg.isIgnored and not isOfficer
            local isWelcome = rCfg.isWelcome and not isOfficer and not isIgnored

            local rankDisplayName = rCfg.name or (GetFinalGuildRankName and GetFinalGuildRankName(gId, r)) or string.format("Rank %d", r)
            rCtrl.nameLbl:SetText(string.format("|cFFFFFF#%d: %s|r", r, rankDisplayName))

            local function SetWelcomeRowVisible(show)
                if rCtrl.wHoldLbl then rCtrl.wHoldLbl:SetHidden(not show) end
                if rCtrl.wDecBtn then rCtrl.wDecBtn:SetHidden(not show) end
                if rCtrl.wValLbl then rCtrl.wValLbl:SetHidden(not show) end
                if rCtrl.wIncBtn then rCtrl.wIncBtn:SetHidden(not show) end
                if rCtrl.wUnitBtn then rCtrl.wUnitBtn:SetHidden(not show) end
                if rCtrl.wModeBtn then rCtrl.wModeBtn:SetHidden(not show) end
                if rCtrl.wSummaryLbl then rCtrl.wSummaryLbl:SetHidden(not show) end
            end

            if isOfficer then
                rCtrl.ignoreBtn:SetText("|c59E08A[S] Officer|r")
                rCtrl.ignoreBtn:SetEnabled(false)
                self:UpdateTactileTheme(rCtrl.ignoreBtn, {
                    normalBg = { 0.04, 0.14, 0.08, 0.85 },
                    normalEdge = { 0.20, 0.70, 0.35, 0.70 },
                    normalTextColor = { 0.4, 0.9, 0.5, 1 },
                })

                SetWelcomeRowVisible(false)
                rCtrl.sDecBtn:SetHidden(true)
                rCtrl.sEditBg:SetHidden(true)
                rCtrl.sIncBtn:SetHidden(true)
                rCtrl.cDecBtn:SetHidden(true)
                rCtrl.cEditBg:SetHidden(true)
                rCtrl.cIncBtn:SetHidden(true)
                rCtrl.dDecBtn:SetHidden(true)
                rCtrl.dEditBg:SetHidden(true)
                rCtrl.dIncBtn:SetHidden(true)
                rCtrl.modeBtn:SetHidden(true)
                rCtrl.offLbl:SetText("|c59E08A[S] Officer Immunity|r")
            elseif isIgnored then
                rCtrl.ignoreBtn:SetText("|cFFD700* Ignored|r")
                rCtrl.ignoreBtn:SetEnabled(true)
                self:UpdateTactileTheme(rCtrl.ignoreBtn, {
                    normalBg = { 0.20, 0.16, 0.04, 0.95 },
                    hoverBg = { 0.28, 0.22, 0.06, 1.00 },
                    normalEdge = { 0.95, 0.75, 0.20, 0.95 },
                    normalTextColor = { 1, 0.85, 0.20, 1 },
                })

                SetWelcomeRowVisible(false)
                rCtrl.sDecBtn:SetHidden(true)
                rCtrl.sEditBg:SetHidden(true)
                rCtrl.sIncBtn:SetHidden(true)
                rCtrl.cDecBtn:SetHidden(true)
                rCtrl.cEditBg:SetHidden(true)
                rCtrl.cIncBtn:SetHidden(true)
                rCtrl.dDecBtn:SetHidden(true)
                rCtrl.dEditBg:SetHidden(true)
                rCtrl.dIncBtn:SetHidden(true)
                rCtrl.modeBtn:SetHidden(true)
                rCtrl.offLbl:SetText("|cFFD700* VIP / Protected Rank|r")

                rCtrl.ignoreBtn:SetHandler("OnClicked", function()
                    for k = 1, numRanks do
                        if gConfig.ranks[k] then gConfig.ranks[k].isWelcome = false end
                    end
                    rCfg.isIgnored = false
                    rCfg.isWelcome = true
                    gConfig.welcomeRankInitialized = true
                    self:StampGuildRankConfigUpdated(gId)
                    self:RefreshRankConfigDrawer()
                end)
            elseif isWelcome then
                rCtrl.ignoreBtn:SetText("|c59E08A+ Welcome|r")
                rCtrl.ignoreBtn:SetEnabled(true)
                self:UpdateTactileTheme(rCtrl.ignoreBtn, {
                    normalBg = { 0.05, 0.18, 0.11, 0.95 },
                    hoverBg = { 0.08, 0.26, 0.16, 1.00 },
                    normalEdge = { 0.28, 0.90, 0.55, 0.95 },
                    normalTextColor = { 0.45, 1.0, 0.68, 1 },
                })

                rCtrl.sDecBtn:SetHidden(true)
                rCtrl.sEditBg:SetHidden(true)
                rCtrl.sIncBtn:SetHidden(true)
                rCtrl.cDecBtn:SetHidden(true)
                rCtrl.cEditBg:SetHidden(true)
                rCtrl.cIncBtn:SetHidden(true)
                rCtrl.dDecBtn:SetHidden(true)
                rCtrl.dEditBg:SetHidden(true)
                rCtrl.dIncBtn:SetHidden(true)
                rCtrl.modeBtn:SetHidden(true)
                rCtrl.offLbl:SetText("")
                SetWelcomeRowVisible(true)

                local holdDays = tonumber(gConfig.welcomeHoldDays)
                if holdDays == nil then holdDays = 7 end
                local unit = (gConfig.welcomeHoldUnit == "weeks") and "weeks" or "days"
                local displayVal = (unit == "weeks") and math.max(0, math.floor(holdDays / 7 + 0.5)) or math.max(0, math.floor(holdDays))
                local earlyMode = (gConfig.welcomeEarlyPromote == true)

                rCtrl.wValLbl:SetText(tostring(displayVal))
                rCtrl.wUnitBtn:SetText(unit == "weeks" and (displayVal == 1 and "Week" or "Weeks") or (displayVal == 1 and "Day" or "Days"))
                rCtrl.wModeBtn:SetText(earlyMode and "Early on Sale" or "Hold Full Term")
                if holdDays <= 0 then
                    rCtrl.wSummaryLbl:SetText("|cAAAAAAImmediate graduation (no hold)|r")
                else
                    rCtrl.wSummaryLbl:SetText(string.format("%dd grace %s", holdDays, earlyMode and "(or early sale)" or "-> Selling Rank"))
                end

                local function StepWelcomeDuration(dir)
                    local steps = (unit == "weeks") and WELCOME_WEEK_STEPS or WELCOME_DAY_STEPS
                    local cur = (unit == "weeks") and math.max(0, math.floor(holdDays / 7 + 0.5)) or math.max(0, math.floor(holdDays))
                    local nxt = cur
                    if dir < 0 then
                        for idx = #steps, 1, -1 do
                            if steps[idx] < cur then nxt = steps[idx]; break end
                        end
                    else
                        for idx = 1, #steps do
                            if steps[idx] > cur then nxt = steps[idx]; break end
                        end
                    end
                    gConfig.welcomeHoldDays = (unit == "weeks") and (nxt * 7) or nxt
                    self:StampGuildRankConfigUpdated(gId)
                    self:RefreshRankConfigDrawer()
                end
                rCtrl.wDecBtn:SetHandler("OnClicked", function() StepWelcomeDuration(-1) end)
                rCtrl.wIncBtn:SetHandler("OnClicked", function() StepWelcomeDuration(1) end)
                rCtrl.wUnitBtn:SetHandler("OnClicked", function()
                    if unit == "weeks" then
                        gConfig.welcomeHoldUnit = "days"
                        gConfig.welcomeHoldDays = math.max(0, math.floor(holdDays))
                    else
                        gConfig.welcomeHoldUnit = "weeks"
                        local wk = (holdDays > 0) and math.max(1, math.floor(holdDays / 7 + 0.5)) or 0
                        gConfig.welcomeHoldDays = wk * 7
                    end
                    self:StampGuildRankConfigUpdated(gId)
                    self:RefreshRankConfigDrawer()
                end)
                rCtrl.wModeBtn:SetHandler("OnClicked", function()
                    gConfig.welcomeEarlyPromote = not (gConfig.welcomeEarlyPromote == true)
                    self:StampGuildRankConfigUpdated(gId)
                    self:RefreshRankConfigDrawer()
                end)
                rCtrl.ignoreBtn:SetHandler("OnClicked", function()
                    rCfg.isWelcome = false
                    gConfig.welcomeRankInitialized = true
                    self:StampGuildRankConfigUpdated(gId)
                    self:RefreshRankConfigDrawer()
                end)
            else
                rCtrl.ignoreBtn:SetText("|c888888Active|r")
                rCtrl.ignoreBtn:SetEnabled(true)
                self:UpdateTactileTheme(rCtrl.ignoreBtn, {
                    normalBg = { 0.08, 0.08, 0.12, 0.85 },
                    hoverBg = { 0.14, 0.14, 0.20, 0.95 },
                    normalEdge = { 0.30, 0.30, 0.35, 0.65 },
                    normalTextColor = { 0.7, 0.7, 0.7, 1 },
                })

                SetWelcomeRowVisible(false)

                rCtrl.sDecBtn:SetHidden(false)
                rCtrl.sEditBg:SetHidden(false)
                rCtrl.sIncBtn:SetHidden(false)
                rCtrl.cDecBtn:SetHidden(false)
                rCtrl.cEditBg:SetHidden(false)
                rCtrl.cIncBtn:SetHidden(false)
                rCtrl.dDecBtn:SetHidden(false)
                rCtrl.dEditBg:SetHidden(false)
                rCtrl.dIncBtn:SetHidden(false)
                rCtrl.modeBtn:SetHidden(false)

                -- Populate Edit Boxes
                rCtrl.sEdit:SetText(tostring(rCfg.minSales or 0))
                rCtrl.cEdit:SetText(tostring(rCfg.minSalesCount or 0))
                rCtrl.dEdit:SetText(tostring(rCfg.minDues or 0))
                rCtrl.modeBtn:SetText("Mode: " .. (rCfg.mode or "OR"))

                if (rCfg.minSales or 0) == 0 and (rCfg.minSalesCount or 0) == 0 and (rCfg.minDues or 0) == 0 then
                    rCtrl.offLbl:SetText("|cAAAAAA[Floor / Delinquent]|r")
                else
                    rCtrl.offLbl:SetText("")
                end

                -- Wire editbox lost focus / enter
                rCtrl.sEdit:SetHandler("OnFocusLost", function(edit)
                    local val = SanitizeNonNegInt(edit:GetText(), 1e11)
                    rCfg.minSales = val
                    edit:SetText(tostring(val))
                    self:StampGuildRankConfigUpdated(gId)
                    if (rCfg.minSales or 0) == 0 and (rCfg.minSalesCount or 0) == 0 and (rCfg.minDues or 0) == 0 then
                        rCtrl.offLbl:SetText("|cAAAAAA[Floor / Delinquent]|r")
                    else
                        rCtrl.offLbl:SetText("")
                    end
                end)
                rCtrl.sEdit:SetHandler("OnEnter", function(edit) edit:LoseFocus() end)

                rCtrl.cEdit:SetHandler("OnFocusLost", function(edit)
                    local val = SanitizeNonNegInt(edit:GetText(), 1e6)
                    rCfg.minSalesCount = val
                    edit:SetText(tostring(val))
                    self:StampGuildRankConfigUpdated(gId)
                    if (rCfg.minSales or 0) == 0 and (rCfg.minSalesCount or 0) == 0 and (rCfg.minDues or 0) == 0 then
                        rCtrl.offLbl:SetText("|cAAAAAA[Floor / Delinquent]|r")
                    else
                        rCtrl.offLbl:SetText("")
                    end
                end)
                rCtrl.cEdit:SetHandler("OnEnter", function(edit) edit:LoseFocus() end)

                rCtrl.dEdit:SetHandler("OnFocusLost", function(edit)
                    local val = SanitizeNonNegInt(edit:GetText(), 1e11)
                    rCfg.minDues = val
                    edit:SetText(tostring(val))
                    self:StampGuildRankConfigUpdated(gId)
                    if (rCfg.minSales or 0) == 0 and (rCfg.minSalesCount or 0) == 0 and (rCfg.minDues or 0) == 0 then
                        rCtrl.offLbl:SetText("|cAAAAAA[Floor / Delinquent]|r")
                    else
                        rCtrl.offLbl:SetText("")
                    end
                end)
                rCtrl.dEdit:SetHandler("OnEnter", function(edit) edit:LoseFocus() end)

                -- Stepper handlers
                rCtrl.sDecBtn:SetHandler("OnClicked", function()
                    local curS = rCfg.minSales or 0
                    local newS = curS
                    for idx = #SALES_STEPS, 1, -1 do
                        if SALES_STEPS[idx] < curS then
                            newS = SALES_STEPS[idx]
                            break
                        end
                    end
                    rCfg.minSales = newS
                    rCtrl.sEdit:SetText(tostring(newS))
                    self:StampGuildRankConfigUpdated(gId)
                    if (rCfg.minSales or 0) == 0 and (rCfg.minSalesCount or 0) == 0 and (rCfg.minDues or 0) == 0 then
                        rCtrl.offLbl:SetText("|cAAAAAA[Floor / Delinquent]|r")
                    else
                        rCtrl.offLbl:SetText("")
                    end
                end)

                rCtrl.sIncBtn:SetHandler("OnClicked", function()
                    local curS = rCfg.minSales or 0
                    local newS = curS
                    for idx = 1, #SALES_STEPS do
                        if SALES_STEPS[idx] > curS then
                            newS = SALES_STEPS[idx]
                            break
                        end
                    end
                    rCfg.minSales = newS
                    rCtrl.sEdit:SetText(tostring(newS))
                    self:StampGuildRankConfigUpdated(gId)
                    if (rCfg.minSales or 0) == 0 and (rCfg.minSalesCount or 0) == 0 and (rCfg.minDues or 0) == 0 then
                        rCtrl.offLbl:SetText("|cAAAAAA[Floor / Delinquent]|r")
                    else
                        rCtrl.offLbl:SetText("")
                    end
                end)

                rCtrl.cDecBtn:SetHandler("OnClicked", function()
                    local curC = rCfg.minSalesCount or 0
                    local newC = curC
                    for idx = #COUNT_STEPS, 1, -1 do
                        if COUNT_STEPS[idx] < curC then
                            newC = COUNT_STEPS[idx]
                            break
                        end
                    end
                    rCfg.minSalesCount = newC
                    rCtrl.cEdit:SetText(tostring(newC))
                    self:StampGuildRankConfigUpdated(gId)
                    if (rCfg.minSales or 0) == 0 and (rCfg.minSalesCount or 0) == 0 and (rCfg.minDues or 0) == 0 then
                        rCtrl.offLbl:SetText("|cAAAAAA[Floor / Delinquent]|r")
                    else
                        rCtrl.offLbl:SetText("")
                    end
                end)

                rCtrl.cIncBtn:SetHandler("OnClicked", function()
                    local curC = rCfg.minSalesCount or 0
                    local newC = curC
                    for idx = 1, #COUNT_STEPS do
                        if COUNT_STEPS[idx] > curC then
                            newC = COUNT_STEPS[idx]
                            break
                        end
                    end
                    rCfg.minSalesCount = newC
                    rCtrl.cEdit:SetText(tostring(newC))
                    self:StampGuildRankConfigUpdated(gId)
                    if (rCfg.minSales or 0) == 0 and (rCfg.minSalesCount or 0) == 0 and (rCfg.minDues or 0) == 0 then
                        rCtrl.offLbl:SetText("|cAAAAAA[Floor / Delinquent]|r")
                    else
                        rCtrl.offLbl:SetText("")
                    end
                end)

                rCtrl.dDecBtn:SetHandler("OnClicked", function()
                    local curD = rCfg.minDues or 0
                    local newD = curD
                    for idx = #DUES_STEPS, 1, -1 do
                        if DUES_STEPS[idx] < curD then
                            newD = DUES_STEPS[idx]
                            break
                        end
                    end
                    rCfg.minDues = newD
                    rCtrl.dEdit:SetText(tostring(newD))
                    self:StampGuildRankConfigUpdated(gId)
                    if (rCfg.minSales or 0) == 0 and (rCfg.minSalesCount or 0) == 0 and (rCfg.minDues or 0) == 0 then
                        rCtrl.offLbl:SetText("|cAAAAAA[Floor / Delinquent]|r")
                    else
                        rCtrl.offLbl:SetText("")
                    end
                end)

                rCtrl.dIncBtn:SetHandler("OnClicked", function()
                    local curD = rCfg.minDues or 0
                    local newD = curD
                    for idx = 1, #DUES_STEPS do
                        if DUES_STEPS[idx] > curD then
                            newD = DUES_STEPS[idx]
                            break
                        end
                    end
                    rCfg.minDues = newD
                    rCtrl.dEdit:SetText(tostring(newD))
                    self:StampGuildRankConfigUpdated(gId)
                    if (rCfg.minSales or 0) == 0 and (rCfg.minSalesCount or 0) == 0 and (rCfg.minDues or 0) == 0 then
                        rCtrl.offLbl:SetText("|cAAAAAA[Floor / Delinquent]|r")
                    else
                        rCtrl.offLbl:SetText("")
                    end
                end)

                rCtrl.modeBtn:SetHandler("OnClicked", function()
                    local curM = rCfg.mode or "OR"
                    local nextM = (curM == "OR" and "SUM") or (curM == "SUM" and "AND") or "OR"
                    rCfg.mode = nextM
                    rCtrl.modeBtn:SetText("Mode: " .. nextM)
                    self:StampGuildRankConfigUpdated(gId)
                end)

                rCtrl.ignoreBtn:SetHandler("OnClicked", function()
                    rCfg.isIgnored = true
                    self:StampGuildRankConfigUpdated(gId)
                    self:RefreshRankConfigDrawer()
                end)
            end
        else
            rCtrl:SetHidden(true)
        end
    end
end

--[[ =========================================================================
     RENDERING & FILTERING
========================================================================= ]]--

function FR:UpdateAutoRanksFilterButtons()
    for id, btn in pairs(self.autoRankFilterBtns or {}) do
        if btn.bg then
            if id == self.autoRankFilter then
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
end

function FR:RefreshAutoRanksGrid(keepScrollPos)
    local filter = self.autoRankFilter or "all"
    local filtered = {}

    local pCount = 0
    local dCount = 0
    local kCount = 0
    local xCount = 0

    for _, item in ipairs(self.autoRankResults or {}) do
        if item.isExempt then xCount = xCount + 1 end
        if item.action == "PROMOTE" then pCount = pCount + 1
        elseif item.action == "DEMOTE" then dCount = dCount + 1
        else kCount = kCount + 1 end

        local match = false
        if filter == "all" then match = true
        elseif filter == "changes" and (item.action == "PROMOTE" or item.action == "DEMOTE") then match = true
        elseif filter == "promote" and item.action == "PROMOTE" then match = true
        elseif filter == "demote" and item.action == "DEMOTE" then match = true
        elseif filter == "exempt" and item.isExempt then match = true
        end

        if match then table.insert(filtered, item) end
    end

    self.autoRankFilteredResults = filtered

    if self.autoRanksTitleLbl then
        if self.selectedGuildIndex == 0 then
            self.autoRanksTitleLbl:SetText("|cFF9900AUTO-RANKS:|r |cFFD700* ALL REDFUR GUILDS (1-CLICK AFK)|r")
        else
            self.autoRanksTitleLbl:SetText("|cFF9900AUTO-RANKS & DUES ENGINE|r  |  |c00FFCCRoster Evaluation & Promotion Queue|r")
        end
    end

    if self.autoRanksSummaryLbl then
        self.autoRanksSummaryLbl:SetText(string.format("Evaluated: |cFFFFFF%d|r  |  |t12:12:EsoUI/Art/Buttons/large_uparrow_up.dds|t |c59E08A%d|r  |  |t12:12:EsoUI/Art/Buttons/large_downarrow_up.dds|t |cFF6666%d|r  |  |c888888Kept: %d|r  |  |t12:12:/esoui/art/miscellaneous/locked_up.dds|t |c00FFCC%d|r",
            #self.autoRankResults, pCount, dCount, kCount, xCount))
    end

    if self.autoRanksApplyBtn or self.autoRanksMasterCheck then
        local pending = 0
        local actionableVisible = 0
        for _, item in ipairs(self.autoRankFilteredResults or {}) do
            if item.action ~= "KEEP" and item.targetRankIndex ~= item.currentRankIndex then
                actionableVisible = actionableVisible + 1
                if item.selected then
                    pending = pending + 1
                end
            end
        end
        if self.autoRanksMasterCheck then
            local allSel = (actionableVisible > 0 and pending == actionableVisible)
            self.autoRanksMasterCheck.allSelected = allSel
            self.autoRanksMasterCheck:SetText(allSel and "[X]" or "[ ]")
        end
        if self.autoRanksConfigBtn then
            if self.selectedGuildIndex == 0 then
                self.autoRanksConfigBtn:SetText("Per-Guild Dues")
            else
                self.autoRanksConfigBtn:SetText("Rank Dues")
            end
        end
        if self.autoRanksApplyBtn then
            if self.selectedGuildIndex == 0 then
                self.autoRanksApplyBtn:SetText(string.format("Apply All (%d)", pending))
            else
                self.autoRanksApplyBtn:SetText(string.format("Apply Changes (%d)", pending))
            end
            self.autoRanksApplyBtn:SetEnabled(pending > 0)
        end
    end

    self:RenderAutoRanksRows(keepScrollPos)
end

function FR:BindAutoRankRow(row, item, idx)
    row.rowIndex = idx
    row.memberData = item

    if item.action == "KEEP" or item.isExempt then
        row.check:SetHidden(true)
    else
        row.check:SetHidden(false)
        row.check:SetText(item.selected and "|c00FFCC[X]|r" or "|c555555[ ]|r")
        row.check:SetHandler("OnClicked", function()
            item.selected = not item.selected
            self:RefreshAutoRanksGrid(true)
        end)
    end

    if self.selectedGuildIndex == 0 and item.guildShortTag then
        row.member:SetText(string.format("|c%s[%s]|r |cFFFFFF%s|r", item.guildBadgeColor or "FFD700", item.guildShortTag, item.displayName))
    else
        row.member:SetText(string.format("|cFFFFFF%s|r", item.displayName))
    end
    row.curRank:SetText(string.format("|cCCCCCC%s|r", item.currentRankName))

    local tgtColor = (item.action == "PROMOTE" and "|t14:14:EsoUI/Art/Buttons/large_uparrow_up.dds|t |c59E08A")
        or (item.action == "DEMOTE" and "|t14:14:EsoUI/Art/Buttons/large_downarrow_up.dds|t |cFF6666")
        or "|c888888"
    row.tgtRank:SetText(string.format("%s%s|r", tgtColor, item.targetRankName))

    local actBadge = "|c888888KEPT|r"
    if item.isExempt then
        actBadge = "|t14:14:/esoui/art/miscellaneous/locked_up.dds|t |c00FFCCEXEMPT|r"
    elseif item.action == "PROMOTE" then
        actBadge = "|t14:14:EsoUI/Art/Buttons/large_uparrow_up.dds|t |c59E08APROMOTE|r"
    elseif item.action == "DEMOTE" then
        actBadge = "|t14:14:EsoUI/Art/Buttons/large_downarrow_up.dds|t |cFF6666DEMOTE|r"
    end
    row.action:SetText(actBadge)

    row.sales:SetText(item.salesGold > 0 and string.format("|cFFD700%sg|r", ZO_LocalizeDecimalNumber(item.salesGold)) or "|c555555--|r")
    row.dep:SetText(item.donations > 0 and string.format("|c59E08A%sg|r", ZO_LocalizeDecimalNumber(item.donations)) or "|c555555--|r")

    local rawStatus = item.status or ""
    local compactStatus = "|c888888Base Rank|r"
    if item.userOverride == "ignore" then
        compactStatus = "|cFFCC00Ignored (Frozen)|r"
    elseif item.userOverride == "nodemote" and item.isExempt then
        compactStatus = "|cFFD700No-Demote User|r"
    elseif item.isExempt then
        compactStatus = "|cE6C387Shielded|r"
    elseif string.find(rawStatus, "Probation") then
        compactStatus = "|c00FFCCProbation|r"
    elseif string.find(rawStatus, "Qualified") then
        if item.salesGold > 0 and item.donations > 0 then
            compactStatus = "|c59E08AMet (Sales & Dues)|r"
        elseif item.salesGold > 0 then
            compactStatus = "|cFFD700Met (Sales)|r"
        else
            compactStatus = "|c59E08AMet (Dues)|r"
        end
        if item.userOverride == "nodemote" then
            compactStatus = compactStatus .. " |cFFD700[ND]|r"
        end
    elseif string.find(rawStatus, "Missing") or string.find(rawStatus, "Demote") or item.action == "DEMOTE" then
        compactStatus = "|cFF6666Missing Dues|r"
    elseif item.action == "PROMOTE" then
        compactStatus = "|c59E08APromotion Target|r"
    elseif rawStatus ~= "" then
        compactStatus = string.format("|c999999%s|r", rawStatus)
    end
    row.note:SetText(compactStatus)
end

function FR:RenderAutoRanksRows(keepScrollPos)
    local list = self.autoRankFilteredResults or {}
    local total = #list

    if self.autoRanksScrollList and self.CommitBrassScrollList then
        self:CommitBrassScrollList(self.autoRanksScrollList, list, keepScrollPos == true)
    end

    if self.autoRanksPageLbl then
        self.autoRanksPageLbl:SetText(string.format("|cE6C387%d|r |c888888members|r", total))
    end

    if self.autoRanksFooterLbl then
        local dnrOn = (self.savedVars and self.savedVars.autoRanks and self.savedVars.autoRanks.protectDNR ~= false)
        local dnrBadge = dnrOn and "|c59E08A[S] DNR: ON|r" or "|cFF5555[S] DNR: OFF|r"
        if self.selectedGuildIndex == 0 and self.GetRedfurGuilds then
            local parts = {}
            for _, g in ipairs(self:GetRedfurGuilds() or {}) do
                local cfg = self:GetGuildRankConfig(g.guildId)
                local hasW = false
                if cfg and cfg.ranks then
                    for _, rc in pairs(cfg.ranks) do
                        if rc and rc.isWelcome then hasW = true; break end
                    end
                end
                local ruleTxt = hasW and ("W:" .. FormatWelcomeHoldSetting(cfg)) or ("P:" .. tostring(tonumber(cfg and cfg.probationDays) or 7) .. "d")
                table.insert(parts, string.format("|c%s%s|r %s/Cap%d", g.badgeColor or "FFD700", g.shortTag or "G", ruleTxt, tonumber(cfg and cfg.demoteCap) or 1))
            end
            self.autoRanksFooterLbl:SetText(string.format("%s  |  Global: %dd  |  %s",
                table.concat(parts, " | "), self.autoRankLookbackDays or 10, dnrBadge))
        else
            local curGId = self:ResolveGuildId(self.selectedGuildIndex or 1)
            local cfg = curGId and curGId > 0 and self:GetGuildRankConfig(curGId) or nil
            local gName = (curGId and GetGuildName and GetGuildName(curGId)) or "Guild"
            local wInfo = ""
            if cfg and cfg.ranks then
                for _, rc in pairs(cfg.ranks) do
                    if rc and rc.isWelcome then
                        wInfo = string.format(" | Welcome: %s", FormatWelcomeHoldSetting(cfg))
                        break
                    end
                end
            end
            self.autoRanksFooterLbl:SetText(string.format("%s (%d shown%s)  |  %s  |  Right-click row: Ignore/No-Demote",
                gName, total, wInfo, dnrBadge))
        end
    end
end

function FR:UpdateAutoRanksUI()
    if (self.rankConfigDrawer and not self.rankConfigDrawer:IsHidden()) or
       (self.autoWelcomeDrawer and not self.autoWelcomeDrawer:IsHidden()) then
        return
    end
    local isAllRedfur = (self.selectedGuildIndex == 0)
    local gId = isAllRedfur and 0 or self:ResolveGuildId(self.selectedGuildIndex or 1)
    local desiredScope = isAllRedfur and "ALL_REDFUR" or tostring(gId)
    if not self.autoRankResults or #self.autoRankResults == 0 or self._autoRankEvaluatedScope ~= desiredScope then
        self:EvaluateAutoRanks(gId)
    end
    if self.autoRanksWindowBtn then
        self.autoRanksWindowBtn:SetText((self.autoRankLookbackDays or 10) .. " Days")
    end
    self:UpdateAutoRanksFilterButtons()
    self:RefreshAutoRanksGrid()
    self:UpdateAutoWelcomeButtonBadge()
end

--[[ =========================================================================
     SLASH COMMANDS & NAVIGATION
========================================================================= ]]--

function FR:OpenAutoRanksConsole()
    if self.ToggleConsole then
        self:ToggleConsole(true)
    end
    if self.SelectConsoleTab then
        self:SelectConsoleTab(6)
    end
end

function FR:HandleAutoRanksSlash(argStr)
    self:EnsureAutoRankState()
    local trimmed = string.gsub(tostring(argStr or ""), "^%s+", "")
    trimmed = string.gsub(trimmed, "%s+$", "")
    if trimmed == "" or string.lower(trimmed) == "ui" or string.lower(trimmed) == "open" then
        self:OpenAutoRanksConsole()
        return
    end

    local parts = {}
    for token in string.gmatch(trimmed, "%S+") do
        table.insert(parts, token)
    end
    local sub = string.lower(parts[1] or "")

    local function ResolveTargetGuildIds(guildArg)
        local gIds = {}
        local ga = guildArg and string.lower(guildArg) or nil
        if ga == "all" then
            for _, g in ipairs((self.GetRedfurGuilds and self:GetRedfurGuilds()) or {}) do
                table.insert(gIds, g.guildId)
            end
        elseif ga == "post" then
            table.insert(gIds, 788815)
        elseif ga == "dealers" then
            table.insert(gIds, 865409)
        elseif ga == "caravan" then
            table.insert(gIds, 822467)
        elseif ga and tonumber(ga) then
            local idx = tonumber(ga)
            local resolved = (idx >= 1 and idx <= 5) and GetGuildId(idx) or idx
            if resolved and resolved > 0 then
                table.insert(gIds, resolved)
            end
        elseif self.selectedGuildIndex == 0 then
            for _, g in ipairs((self.GetRedfurGuilds and self:GetRedfurGuilds()) or {}) do
                table.insert(gIds, g.guildId)
            end
        else
            local resolved = self:ResolveGuildId(self.selectedGuildIndex or 1)
            if resolved and resolved > 0 then
                table.insert(gIds, resolved)
            end
        end
        return gIds
    end

    if sub == "ignore" or sub == "nodemote" or sub == "unignore" or sub == "clear" or sub == "remove" then
        local handle = parts[2]
        local norm = NormalizeAutoRankHandle(handle)
        if norm == "" then
            self.PrintChat("Usage: |cFF9900/fissal ranks " .. sub .. " @handle [post / dealers / caravan / all]|r")
            return
        end
        local mode = (sub == "ignore" and "ignore") or (sub == "nodemote" and "nodemote") or nil
        local gIds = ResolveTargetGuildIds(parts[3])
        if #gIds == 0 then
            self.PrintChat("|cFF5555[Auto-Ranks]|r Could not resolve a target guild.")
            return
        end
        for _, gId in ipairs(gIds) do
            self:SetUserAutoRankOverride(gId, norm, mode)
            local gName = GetGuildName(gId) or ("Guild " .. tostring(gId))
            if mode == "ignore" then
                self.PrintChat(string.format("[S] |cFFCC00[Auto-Ranks]|r |cFFFFFF%s|r set to |cFFCC00Ignored (Full Freeze)|r in %s.", norm, gName))
            elseif mode == "nodemote" then
                self.PrintChat(string.format("[S] |cFFD700[Auto-Ranks]|r |cFFFFFF%s|r set to |cFFD700No-Demote (Promote OK)|r in %s.", norm, gName))
            else
                self.PrintChat(string.format("OK |c59E08A[Auto-Ranks]|r |cFFFFFF%s|r removed from Auto-Rank ignore list in %s.", norm, gName))
            end
        end
        if self.consoleWindow and not self.consoleWindow:IsHidden() and self.activeConsoleTab == 6 then
            local evalTarget = (self.selectedGuildIndex == 0) and 0 or self:ResolveGuildId(self.selectedGuildIndex or 1)
            self:EvaluateAutoRanks(evalTarget)
            self:RefreshAutoRanksGrid(true)
        end
    elseif sub == "migratednr" or sub == "importdnr" then
        local gIds = ResolveTargetGuildIds(parts[2])
        if #gIds == 0 then
            self.PrintChat("|cFF5555[Auto-Ranks]|r Could not resolve a target guild.")
            return
        end
        local totalMigrated = 0
        local totalCleanable = 0
        for _, gId in ipairs(gIds) do
            local m, c = self:MigrateDnrNotesToIgnoredUsers(gId, { forceRescan = true })
            totalMigrated = totalMigrated + (m or 0)
            totalCleanable = totalCleanable + (c or 0)
        end
        if totalMigrated == 0 then
            self.PrintChat(string.format("OK |c59E08A[Auto-Ranks]|r All DNR/No-Demote notes are already synced in Ignored Users (%d note(s) still carry legacy DNR text; run |cFFD700/ar cleandnr|r to strip).", totalCleanable))
        end
        if self.consoleWindow and not self.consoleWindow:IsHidden() and self.activeConsoleTab == 6 then
            local evalTarget = (self.selectedGuildIndex == 0) and 0 or self:ResolveGuildId(self.selectedGuildIndex or 1)
            self:EvaluateAutoRanks(evalTarget)
            self:RefreshAutoRanksGrid(true)
        end
    elseif sub == "cleandnr" or sub == "stripdnr" then
        local gIds = ResolveTargetGuildIds(parts[2])
        self:StartCleanDnrNotesBatch(gIds)
    elseif sub == "list" or sub == "ignored" then
        self.PrintChat("=== Fissal Auto-Ranks: Ignored Users & Guild Overrides ===")
        local countPrinted = 0
        for g = 1, GetNumGuilds() do
            local gId = GetGuildId(g)
            local gName = GetGuildName(gId) or ("Guild " .. tostring(gId))
            local cfg = self:GetGuildRankConfig(gId)
            local entries = {}
            if cfg and type(cfg.ignoredUsers) == "table" then
                for u, m in pairs(cfg.ignoredUsers) do
                    table.insert(entries, string.format("%s (%s)", u, m == "nodemote" and "No-Demote" or "Ignored"))
                end
                table.sort(entries)
            end
            self.PrintChat(string.format("- |c00FFCC%s|r (Probation: %dd, Demote Cap: %d): %s",
                gName, tonumber(cfg and cfg.probationDays) or 7, tonumber(cfg and cfg.demoteCap) or 1,
                (#entries > 0) and table.concat(entries, ", ") or "|c888888None|r"))
            countPrinted = countPrinted + 1
        end
        if countPrinted == 0 then
            self.PrintChat("No active guilds found.")
        end
    else
        self.PrintChat("|cFF9900[Auto-Ranks Commands]|r")
        self.PrintChat("  /fissal ranks                     - Open Auto-Ranks console tab")
        self.PrintChat("  /fissal ranks ignore @user [guild] - Full freeze (skip promote & demote)")
        self.PrintChat("  /fissal ranks nodemote @user [guild] - Shield from demote (allow promote)")
        self.PrintChat("  /fissal ranks unignore @user [guild] - Remove user override")
        self.PrintChat("  /fissal ranks migratednr [guild]  - Force-import DNR notes -> Ignored Users")
        self.PrintChat("  /fissal ranks cleandnr [guild]    - Migrate & strip DNR tags from guild notes")
        self.PrintChat("  /fissal ranks list                - List ignored users & per-guild caps")
    end
end

SLASH_COMMANDS["/autoranks"] = function(arg) FR:HandleAutoRanksSlash(arg) end
if not SLASH_COMMANDS["/ar"] then
    SLASH_COMMANDS["/ar"] = function(arg) FR:HandleAutoRanksSlash(arg) end
end

--[[ =========================================================================
     AUTOWELCOME RECRUIT ENGINE & LETTER STUDIO MODAL
========================================================================= ]]--

function FR:EnsureAutoWelcomeState()
    if not self.savedVars then return end
    if not self.savedVars.autoWelcome then
        self.savedVars.autoWelcome = {
            welcomed = {},
            pending = {},
            guildSettings = {},
            autoSendWhenMailOpen = false,
            initialized = false,
            mailDelay = 3200,
        }
    end
    local aw = self.savedVars.autoWelcome
    if aw.welcomed == nil then aw.welcomed = {} end
    if aw.pending == nil then aw.pending = {} end
    if aw.guildSettings == nil then aw.guildSettings = {} end
    if aw.autoSendWhenMailOpen == nil then aw.autoSendWhenMailOpen = false end
    if aw.mailDelay == nil or (tonumber(aw.mailDelay) or 0) < 3200 then aw.mailDelay = 3200 end
end

function FR:GetAutoWelcomePendingCount(guildId)
    if not self.savedVars or not self.savedVars.autoWelcome then return 0 end
    local aw = self.savedVars.autoWelcome
    if not aw.pending or not aw.pending[guildId] then return 0 end
    local count = 0
    for _ in pairs(aw.pending[guildId]) do
        count = count + 1
    end
    return count
end

function FR:UpdateAutoWelcomeButtonBadge()
    if not self.autoRanksWelcomeBtn then return end
    local gIdx = self.selectedGuildIndex
    if gIdx == nil then gIdx = 1 end

    local count = 0
    if gIdx == 0 then
        local redfurGuilds = self.GetRedfurGuilds and self:GetRedfurGuilds() or {}
        for _, g in ipairs(redfurGuilds) do
            if self:CanAutoWelcomeInGuild(g.guildId) then
                count = count + self:GetAutoWelcomePendingCount(g.guildId)
            end
        end
    else
        local guildId = self:ResolveGuildId(gIdx)
        count = self:CanAutoWelcomeInGuild(guildId) and self:GetAutoWelcomePendingCount(guildId) or 0
    end

    if count > 0 then
        self.autoRanksWelcomeBtn:SetText(string.format(gIdx == 0 and "Welcome All (%d)" or "Welcome (%d)", count))
        self:UpdateTactileTheme(self.autoRanksWelcomeBtn, {
            normalBg = { 0.16, 0.10, 0.04, 0.90 },
            hoverBg = { 0.24, 0.15, 0.06, 0.98 },
            normalEdge = { 0.90, 0.60, 0.15, 0.90 },
            hoverEdge = { 1.00, 0.80, 0.20, 1.00 },
            normalTextColor = { 1, 0.85, 0.20, 1 },
        })
    else
        self.autoRanksWelcomeBtn:SetText("Auto-Welcome")
        self:UpdateTactileTheme(self.autoRanksWelcomeBtn, {
            normalBg = { 0.08, 0.08, 0.12, 0.85 },
            hoverBg = { 0.12, 0.18, 0.22, 0.95 },
            normalEdge = { 0.30, 0.30, 0.35, 0.65 },
            hoverEdge = { 0, 0.85, 0.75, 1.0 },
            normalTextColor = { 0.7, 0.8, 0.85, 1 },
        })
    end
end

function FR:CanAutoWelcomeInGuild(guildId)
    if not guildId or guildId == 0 then return false end
    local aw = self.savedVars and self.savedVars.autoWelcome
    local gCfg = aw and aw.guildSettings and aw.guildSettings[guildId]
    if not (gCfg and gCfg.enabled) then
        return false
    end
    if self.IsPlayerRedfurOfficer then
        return self:IsPlayerRedfurOfficer(guildId) == true
    end
    local isOfficer = (IsPlayerGuildMaster and IsPlayerGuildMaster(guildId))
        or (DoesPlayerHaveGuildPermission and (
            (GUILD_PERMISSION_SET_MOTD and DoesPlayerHaveGuildPermission(guildId, GUILD_PERMISSION_SET_MOTD))
            or (GUILD_PERMISSION_PROMOTE and DoesPlayerHaveGuildPermission(guildId, GUILD_PERMISSION_PROMOTE))
            or (GUILD_PERMISSION_REMOVE and DoesPlayerHaveGuildPermission(guildId, GUILD_PERMISSION_REMOVE))
        ))
    return isOfficer == true
end

function FR:InterpolateWelcomeLetter(template, guildId, memberName)
    if not template or template == "" then return "" end
    local guildName = GetGuildName(guildId) or "our guild"
    local kiosk = "Guild Kiosk"
    local kName = GetGuildOwnedKioskInfo and GetGuildOwnedKioskInfo(guildId) or nil
    if kName and kName ~= "" then
        kiosk = kName
    end

    local rafflePot = "N/A"
    local isRaffleGuild = true
    if self.IsRaffleGuild then
        isRaffleGuild = self:IsRaffleGuild(guildId)
    elseif self.GetGuildKey then
        local gk = self:GetGuildKey(guildId)
        isRaffleGuild = (gk == "post" or gk == "dealers")
    end
    if isRaffleGuild then
        rafflePot = "Active"
        if self.CalculateRaffleMetrics then
            local metrics = self:CalculateRaffleMetrics(guildId, 7, 1000)
            if metrics and (tonumber(metrics.totalGold) or 0) > 0 then
                rafflePot = ZO_LocalizeDecimalNumber(metrics.totalGold)
            end
        end
    end

    local discord = "discord.gg/redfur"
    if self.savedVars and self.savedVars.settings and self.savedVars.settings.discordLink then
        discord = self.savedVars.settings.discordLink
    end

    local function SafeSub(str, pat, val)
        local rep = tostring(val or "")
        return string.gsub(str, pat, function() return rep end)
    end

    local text = template
    text = SafeSub(text, "{name}", memberName or "@Recruit")
    text = SafeSub(text, "{guild_name}", guildName)
    text = SafeSub(text, "{kiosk}", kiosk)
    text = SafeSub(text, "{kiosk_location}", kiosk)
    text = SafeSub(text, "{raffle_pot}", rafflePot)
    text = SafeSub(text, "{discord}", discord)
    return text
end

function FR:BuildAutoWelcomeDrawer(parent)
    local wm = WINDOW_MANAGER
    local drawer = wm:CreateControl("$(parent)_WelcomeDrawer", parent, CT_CONTROL)
    drawer:SetAnchor(TOPLEFT, parent, TOPLEFT, 4, 4)
    drawer:SetAnchor(BOTTOMRIGHT, parent, BOTTOMRIGHT, -4, -4)
    drawer:SetMouseEnabled(true)
    drawer:SetHandler("OnMouseWheel", function() end)
    drawer:SetHidden(true)
    self.autoWelcomeDrawer = drawer

    -- Dedicated opaque plate guaranteeing zero label or texture bleed-through
    local bg = wm:CreateControl("$(parent)_Bg", drawer, CT_BACKDROP)
    bg:SetAnchorFill()
    bg:SetCenterColor(0.04, 0.04, 0.07, 1.0)
    bg:SetEdgeColor(0.0, 0.85, 0.75, 0.95)
    bg:SetEdgeTexture("", 8, 1, 0)
    bg:SetDrawLayer(DL_BACKGROUND)
    bg:SetDrawLevel(0)

    local defBg = wm:CreateControlFromVirtual("$(parent)_DefBg", drawer, "ZO_DefaultBackdrop")
    defBg:SetAnchorFill()
    defBg:SetAlpha(1.0)
    defBg:SetDrawLayer(DL_BACKGROUND)
    defBg:SetDrawLevel(1)

    local munge = wm:CreateControl("$(parent)_Munge", drawer, CT_TEXTURE)
    munge:SetAnchorFill()
    munge:SetTexture("EsoUI/Art/Performance/StatusMeterMunge.dds")
    munge:SetColor(0.05, 0.04, 0.08, 0.98)
    munge:SetDrawLayer(DL_BACKGROUND)
    munge:SetDrawLevel(2)

    -- Title & Subtitle
    local titleLbl = wm:CreateControl("$(parent)_Title", drawer, CT_LABEL)
    titleLbl:SetAnchor(TOPLEFT, drawer, TOPLEFT, 16, 12)
    titleLbl:SetFont("ZoFontGameBold")
    titleLbl:SetText("|cFF9900AUTO-WELCOME RECRUIT ENGINE|r | |c00FFCCOnboarding & Letter Studio|r")

    local subLbl = wm:CreateControl("$(parent)_Subtitle", drawer, CT_LABEL)
    subLbl:SetAnchor(TOPLEFT, titleLbl, BOTTOMLEFT, 0, 4)
    subLbl:SetFont("ZoFontGameSmall")
    subLbl:SetText("|cAAAAAAMonitor newly joined recruits, customize onboarding letters, and dispatch welcome mails.|r")

    local closeBtn = wm:CreateControl("$(parent)_CloseBtn", drawer, CT_BUTTON)
    closeBtn:SetAnchor(TOPRIGHT, drawer, TOPRIGHT, -12, 10)
    closeBtn:SetDimensions(28, 22)
    closeBtn:SetFont("ZoFontGameBold")
    closeBtn:SetText("X")
    self:StyleTactileButton(closeBtn, {
        normalBg = { 0.15, 0.05, 0.05, 0.85 },
        hoverBg = { 0.30, 0.08, 0.08, 0.95 },
        normalEdge = { 0.60, 0.20, 0.20, 0.80 },
        hoverEdge = { 1.00, 0.30, 0.30, 1.00 },
        normalTextColor = { 1, 0.5, 0.5, 1 },
        hoverTextColor = { 1, 0.8, 0.8, 1 },
        tooltipTitle = "Close AutoWelcome Studio",
    })
    closeBtn:SetHandler("OnClicked", function()
        self:CloseAutoWelcomeDrawer()
    end)

    -- LEFT COLUMN: Pending Recruits List (Width 360)
    local leftCol = wm:CreateControl("$(parent)_LeftCol", drawer, CT_CONTROL)
    leftCol:SetAnchor(TOPLEFT, drawer, TOPLEFT, 14, 52)
    leftCol:SetDimensions(360, 400)

    local pendingHdr = wm:CreateControl("$(parent)_PendingHdr", leftCol, CT_LABEL)
    pendingHdr:SetAnchor(TOPLEFT, leftCol, TOPLEFT, 0, 0)
    pendingHdr:SetFont("ZoFontGameBold")
    pendingHdr:SetText("Pending Recruits (0)")
    self.autoWelcomePendingHdr = pendingHdr

    local pendNextBtn = wm:CreateControl("$(parent)_PendNext", leftCol, CT_BUTTON)
    pendNextBtn:SetAnchor(TOPRIGHT, leftCol, TOPRIGHT, 0, -2)
    pendNextBtn:SetDimensions(22, 20)
    pendNextBtn:SetFont("ZoFontGameBold")
    pendNextBtn:SetText(">")
    self:StyleTactileButton(pendNextBtn, { normalBg = { 0.08, 0.08, 0.12, 0.85 } })
    pendNextBtn:SetHandler("OnClicked", function()
        self.autoWelcomePendingPage = (self.autoWelcomePendingPage or 1) + 1
        self:RefreshAutoWelcomeDrawer()
    end)
    self.autoWelcomePendNextBtn = pendNextBtn

    local pendPageLbl = wm:CreateControl("$(parent)_PendPageLbl", leftCol, CT_LABEL)
    pendPageLbl:SetAnchor(RIGHT, pendNextBtn, LEFT, -4, 0)
    pendPageLbl:SetFont("ZoFontGameSmall")
    pendPageLbl:SetColor(0.7, 0.7, 0.7, 1)
    pendPageLbl:SetText("1/1")
    self.autoWelcomePendPageLbl = pendPageLbl

    local pendPrevBtn = wm:CreateControl("$(parent)_PendPrev", leftCol, CT_BUTTON)
    pendPrevBtn:SetAnchor(RIGHT, pendPageLbl, LEFT, -4, 0)
    pendPrevBtn:SetDimensions(22, 20)
    pendPrevBtn:SetFont("ZoFontGameBold")
    pendPrevBtn:SetText("<")
    self:StyleTactileButton(pendPrevBtn, { normalBg = { 0.08, 0.08, 0.12, 0.85 } })
    pendPrevBtn:SetHandler("OnClicked", function()
        self.autoWelcomePendingPage = math.max(1, (self.autoWelcomePendingPage or 1) - 1)
        self:RefreshAutoWelcomeDrawer()
    end)
    self.autoWelcomePendPrevBtn = pendPrevBtn

    -- Recruits List Box
    local listCard = wm:CreateControl("$(parent)_ListCard", leftCol, CT_BACKDROP)
    listCard:SetAnchor(TOPLEFT, pendingHdr, BOTTOMLEFT, 0, 6)
    listCard:SetDimensions(360, 310)
    listCard:SetCenterColor(0.03, 0.03, 0.05, 0.85)
    listCard:SetEdgeColor(0.25, 0.25, 0.30, 0.50)
    listCard:SetEdgeTexture("", 8, 1, 0)

    self.autoWelcomeRecruitRows = {}
    local RECRUIT_ROWS = 9
    for i = 1, RECRUIT_ROWS do
        local r = wm:CreateControl("$(parent)_R_" .. i, listCard, CT_BACKDROP)
        r:SetAnchor(TOPLEFT, listCard, TOPLEFT, 6, 6 + (i - 1) * 33)
        r:SetAnchor(TOPRIGHT, listCard, TOPRIGHT, -6, 6 + (i - 1) * 33)
        r:SetHeight(30)
        r:SetCenterColor(0.05, 0.05, 0.08, 0.60)
        r:SetEdgeColor(0.20, 0.18, 0.25, 0.40)
        r:SetEdgeTexture("", 8, 1, 0)

        local nameLbl = wm:CreateControl("$(parent)_Name", r, CT_LABEL)
        nameLbl:SetAnchor(LEFT, r, LEFT, 8, 0)
        nameLbl:SetDimensions(220, 20)
        nameLbl:SetFont("ZoFontGameMedium")
        nameLbl:SetMaxLineCount(1)
        nameLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
        nameLbl:SetText("@Recruit")
        r.nameLbl = nameLbl

        local statusLbl = wm:CreateControl("$(parent)_Status", r, CT_LABEL)
        statusLbl:SetAnchor(LEFT, nameLbl, RIGHT, 4, 0)
        statusLbl:SetDimensions(75, 20)
        statusLbl:SetFont("ZoFontGameSmall")
        statusLbl:SetText("|cFFD700Pending|r")
        r.statusLbl = statusLbl

        local delBtn = wm:CreateControl("$(parent)_DelBtn", r, CT_BUTTON)
        delBtn:SetAnchor(RIGHT, r, RIGHT, -6, 0)
        delBtn:SetDimensions(22, 20)
        delBtn:SetFont("ZoFontGameBold")
        delBtn:SetText("X")
        self:StyleTactileButton(delBtn, {
            normalBg = { 0.15, 0.05, 0.05, 0.80 },
            hoverBg = { 0.25, 0.08, 0.08, 0.95 },
            normalEdge = { 0.50, 0.20, 0.20, 0.70 },
            hoverEdge = { 0.90, 0.30, 0.30, 1.00 },
            normalTextColor = { 1, 0.5, 0.5, 1 },
            hoverTextColor = { 1, 0.8, 0.8, 1 },
            tooltipTitle = "Dismiss Recruit",
            tooltipText = "Mark this recruit as welcomed without sending mail.",
        })
        r.delBtn = delBtn

        self.autoWelcomeRecruitRows[i] = r
    end

    -- Left Column Bottom Buttons: Dispatch / Abort & Mark All Welcomed
    local dispatchBtn = wm:CreateControl("$(parent)_DispatchBtn", leftCol, CT_BUTTON)
    dispatchBtn:SetAnchor(TOPLEFT, listCard, BOTTOMLEFT, 0, 10)
    dispatchBtn:SetDimensions(175, 26)
    dispatchBtn:SetFont("ZoFontGameBold")
    dispatchBtn:SetText("Dispatch Welcomes")
    self:StyleTactileButton(dispatchBtn, {
        normalBg = { 0.18, 0.12, 0.04, 0.90 },
        hoverBg = { 0.26, 0.16, 0.06, 0.98 },
        normalEdge = { 0.90, 0.60, 0.15, 0.90 },
        hoverEdge = { 1.00, 0.80, 0.20, 1.00 },
        normalTextColor = { 1, 0.85, 0.20, 1 },
        hoverTextColor = { 1, 0.95, 0.50, 1 },
        tooltipTitle = "Dispatch Welcomes",
        tooltipText = "Sequentially send personalized welcome mails to pending recruits with safe >=3.2s pacing & breather pauses.",
    })
    dispatchBtn:SetHandler("OnClicked", function()
        local gId = (self.selectedGuildIndex == 0) and 0 or self:ResolveGuildId(self.selectedGuildIndex or 1)
        self:DispatchWelcomeMails(gId, false)
    end)
    self.autoWelcomeDispatchBtn = dispatchBtn

    local abortWelcomeBtn = wm:CreateControl("$(parent)_AbortBtn", leftCol, CT_BUTTON)
    abortWelcomeBtn:SetAnchor(TOPLEFT, listCard, BOTTOMLEFT, 0, 10)
    abortWelcomeBtn:SetDimensions(175, 26)
    abortWelcomeBtn:SetFont("ZoFontGameBold")
    abortWelcomeBtn:SetText("|cFF5555[STOP / ABORT]|r")
    abortWelcomeBtn:SetHidden(true)
    self:StyleTactileButton(abortWelcomeBtn, {
        normalBg = { 0.25, 0.05, 0.05, 0.95 },
        hoverBg = { 0.38, 0.08, 0.08, 1.00 },
        normalEdge = { 0.95, 0.25, 0.25, 1.00 },
        hoverEdge = { 1.00, 0.40, 0.40, 1.00 },
        normalTextColor = { 1, 0.4, 0.4, 1 },
        hoverTextColor = { 1, 1, 1, 1 },
        tooltipTitle = "Abort Welcome Dispatch",
        tooltipText = "Immediately halt active welcome mail dispatching. Remaining recruits stay queued.",
    })
    abortWelcomeBtn:SetHandler("OnClicked", function()
        self:AbortWelcomeDispatch()
    end)
    self.autoWelcomeAbortBtn = abortWelcomeBtn

    local markAllBtn = wm:CreateControl("$(parent)_MarkAllBtn", leftCol, CT_BUTTON)
    markAllBtn:SetAnchor(TOPLEFT, dispatchBtn, TOPRIGHT, 10, 0)
    markAllBtn:SetDimensions(175, 26)
    markAllBtn:SetFont("ZoFontGameBold")
    markAllBtn:SetText("Mark All Welcomed")
    self:StyleTactileButton(markAllBtn, {
        normalBg = { 0.04, 0.14, 0.10, 0.85 },
        hoverBg = { 0.06, 0.20, 0.14, 0.95 },
        normalEdge = { 0.20, 0.70, 0.35, 0.80 },
        hoverEdge = { 0.30, 1.00, 0.50, 1.00 },
        normalTextColor = { 0.3, 1, 0.5, 1 },
        hoverTextColor = { 0.6, 1, 0.7, 1 },
        tooltipTitle = "Mark All Welcomed",
        tooltipText = "Clear all pending recruits and mark them as welcomed (prevents mailing existing roster).",
    })
    markAllBtn:SetHandler("OnClicked", function()
        local gId = (self.selectedGuildIndex == 0) and 0 or self:ResolveGuildId(self.selectedGuildIndex or 1)
        self:MarkAllCurrentWelcomed(gId)
    end)
    self.autoWelcomeMarkAllBtn = markAllBtn

    local welcomeStatLbl = wm:CreateControl("$(parent)_StatLbl", leftCol, CT_LABEL)
    welcomeStatLbl:SetAnchor(TOPLEFT, dispatchBtn, BOTTOMLEFT, 2, 8)
    welcomeStatLbl:SetFont("ZoFontGameSmall")
    welcomeStatLbl:SetText("Status: Ready")
    self.autoWelcomeStatusLbl = welcomeStatLbl

    -- RIGHT COLUMN: Welcome Letter Template Editor (Width 450)
    local rightCol = wm:CreateControl("$(parent)_RightCol", drawer, CT_CONTROL)
    rightCol:SetAnchor(TOPLEFT, leftCol, TOPRIGHT, 20, 0)
    rightCol:SetAnchor(BOTTOMRIGHT, drawer, BOTTOMRIGHT, -14, -10)

    local editorHdr = wm:CreateControl("$(parent)_EditorHdr", rightCol, CT_LABEL)
    editorHdr:SetAnchor(TOPLEFT, rightCol, TOPLEFT, 0, 0)
    editorHdr:SetFont("ZoFontGameBold")
    editorHdr:SetText("Welcome Letter Template")
    self.autoWelcomeEditorHdr = editorHdr

    -- Quick Guild Switcher Pills for Welcome Letter Template (Post / Dealers / Caravan)
    self.autoWelcomeGuildBtns = {}
    local awPillSpecs = {
        { id = 788815, label = "Post" },
        { id = 865409, label = "Dealers" },
        { id = 822467, label = "Caravan" },
    }
    local awPrevPill = nil
    for idx = #awPillSpecs, 1, -1 do
        local spec = awPillSpecs[idx]
        local pBtn = wm:CreateControl("$(parent)_AWPill_" .. spec.id, rightCol, CT_BUTTON)
        if not awPrevPill then
            pBtn:SetAnchor(TOPRIGHT, rightCol, TOPRIGHT, -4, -2)
        else
            pBtn:SetAnchor(RIGHT, awPrevPill, LEFT, -4, 0)
        end
        pBtn:SetDimensions(62, 20)
        pBtn:SetFont("ZoFontGameSmall")
        pBtn:SetText(spec.label)
        self:StyleTactileButton(pBtn, {
            normalBg = { 0.08, 0.08, 0.12, 0.85 },
            hoverBg = { 0.12, 0.18, 0.22, 0.95 },
            normalEdge = { 0.30, 0.30, 0.35, 0.65 },
            hoverEdge = { 0, 0.85, 0.75, 1.0 },
            tooltipTitle = "Edit Welcome Letter: " .. spec.label,
            tooltipText = "Switch the Welcome Letter studio to this Redfur guild. Changes synchronize across Redfur staff via the Fissal Relay.",
        })
        pBtn:SetHandler("OnClicked", function()
            self.welcomeDrawerGuildId = spec.id
            self:RefreshAutoWelcomeDrawer()
        end)
        self.autoWelcomeGuildBtns[spec.id] = pBtn
        awPrevPill = pBtn
    end

    -- Guild Enable Toggle
    local enableBtn = wm:CreateControl("$(parent)_EnableBtn", rightCol, CT_BUTTON)
    enableBtn:SetAnchor(TOPLEFT, editorHdr, BOTTOMLEFT, 0, 8)
    enableBtn:SetDimensions(215, 22)
    enableBtn:SetFont("ZoFontGameSmall")
    enableBtn:SetText("[X] Enable for Guild")
    self:StyleTactileButton(enableBtn, {
        normalBg = { 0.05, 0.12, 0.08, 0.85 },
        hoverBg = { 0.08, 0.18, 0.12, 0.95 },
        normalEdge = { 0.20, 0.75, 0.35, 0.80 },
        hoverEdge = { 0.30, 1.00, 0.50, 1.00 },
        normalTextColor = { 0.3, 1, 0.5, 1 },
    })
    enableBtn:SetHandler("OnClicked", function()
        local gId = self.welcomeDrawerGuildId or self:ResolveGuildId(self.selectedGuildIndex or 1)
        local aw = self.savedVars and self.savedVars.autoWelcome
        if aw then
            local nowTs = GetTimeStamp()
            local me = GetDisplayName() or "@Staff"
            aw.guildSettings[gId] = aw.guildSettings[gId] or {}
            local cur = aw.guildSettings[gId].enabled
            aw.guildSettings[gId].enabled = not cur
            aw.guildSettings[gId].guildName = GetGuildName(gId) or aw.guildSettings[gId].guildName
            aw.guildSettings[gId].updatedAt = nowTs
            aw.guildSettings[gId].updatedBy = me
            aw.updatedAt = nowTs
            aw.updatedBy = me
            if self.MarkSavedVarsDirty then
                self:MarkSavedVarsDirty("auto_welcome")
            end
            self:RefreshAutoWelcomeDrawer()
        end
    end)
    self.autoWelcomeEnableBtn = enableBtn

    -- Auto-Send When Mail Opens Toggle
    local autoSendBtn = wm:CreateControl("$(parent)_AutoSendBtn", rightCol, CT_BUTTON)
    autoSendBtn:SetAnchor(LEFT, enableBtn, RIGHT, 10, 0)
    autoSendBtn:SetDimensions(220, 22)
    autoSendBtn:SetFont("ZoFontGameSmall")
    autoSendBtn:SetText("[ ] Auto-Send on Mail Open")
    self:StyleTactileButton(autoSendBtn, {
        normalBg = { 0.08, 0.08, 0.12, 0.85 },
        hoverBg = { 0.12, 0.16, 0.22, 0.95 },
        normalEdge = { 0.30, 0.40, 0.55, 0.70 },
        hoverEdge = { 0.50, 0.70, 0.90, 1.00 },
        normalTextColor = { 0.7, 0.8, 0.9, 1 },
    })
    autoSendBtn:SetHandler("OnClicked", function()
        local aw = self.savedVars and self.savedVars.autoWelcome
        if aw then
            aw.autoSendWhenMailOpen = not aw.autoSendWhenMailOpen
            aw.updatedAt = GetTimeStamp()
            aw.updatedBy = GetDisplayName() or "@Staff"
            if self.MarkSavedVarsDirty then
                self:MarkSavedVarsDirty("auto_welcome")
            end
            self:RefreshAutoWelcomeDrawer()
        end
    end)
    self.autoWelcomeAutoSendBtn = autoSendBtn

    -- Subject Field (aligned to 512px width + live post-token UTF-8 byte counter)
    local subjLbl = wm:CreateControl("$(parent)_SubjLbl", rightCol, CT_LABEL)
    subjLbl:SetAnchor(TOPLEFT, enableBtn, BOTTOMLEFT, 0, 10)
    subjLbl:SetFont("ZoFontGameSmall")
    subjLbl:SetText("Mail Subject (Max 50 bytes):")

    local subjBg = wm:CreateControlFromVirtual("$(parent)_SubjBg", rightCol, "ZO_EditBackdrop")
    subjBg:SetAnchor(TOPLEFT, subjLbl, BOTTOMLEFT, 0, 4)
    subjBg:SetDimensions(512, 24)

    local subjGaugeLbl = wm:CreateControl("$(parent)_SubjGauge", rightCol, CT_LABEL)
    subjGaugeLbl:SetAnchor(BOTTOMRIGHT, subjBg, TOPRIGHT, 0, -2)
    subjGaugeLbl:SetDimensions(220, 18)
    subjGaugeLbl:SetMaxLineCount(1)
    subjGaugeLbl:SetHorizontalAlignment(TEXT_ALIGN_RIGHT)
    subjGaugeLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    subjGaugeLbl:SetFont("ZoFontGameSmall")
    subjGaugeLbl:SetText("|c59E08A0 / 50 bytes|r")
    self.autoWelcomeSubjGaugeLbl = subjGaugeLbl

    local subjBox = wm:CreateControlFromVirtual("$(parent)_SubjBox", subjBg, "ZO_DefaultEditForBackdrop")
    subjBox:SetAnchorFill()
    subjBox:SetFont("ZoFontGameSmall")
    subjBox:SetMaxInputChars(80)
    subjBox:SetHandler("OnTextChanged", function()
        if self.UpdateAutoWelcomeByteCounters then self:UpdateAutoWelcomeByteCounters() end
    end)
    self.autoWelcomeSubjBox = subjBox

    -- Body Field (aligned to 512px width + live post-token UTF-8 byte counter)
    local bodyLbl = wm:CreateControl("$(parent)_BodyLbl", rightCol, CT_LABEL)
    bodyLbl:SetAnchor(TOPLEFT, subjBg, BOTTOMLEFT, 0, 10)
    bodyLbl:SetFont("ZoFontGameSmall")
    bodyLbl:SetText("Mail Body (Max 700 bytes post-tokens):")

    local bodyBg = wm:CreateControlFromVirtual("$(parent)_BodyBg", rightCol, "ZO_EditBackdrop")
    bodyBg:SetAnchor(TOPLEFT, bodyLbl, BOTTOMLEFT, 0, 4)
    bodyBg:SetDimensions(512, 175)

    local bodyGaugeLbl = wm:CreateControl("$(parent)_BodyGauge", rightCol, CT_LABEL)
    bodyGaugeLbl:SetAnchor(BOTTOMRIGHT, bodyBg, TOPRIGHT, 0, -2)
    bodyGaugeLbl:SetDimensions(240, 18)
    bodyGaugeLbl:SetMaxLineCount(1)
    bodyGaugeLbl:SetHorizontalAlignment(TEXT_ALIGN_RIGHT)
    bodyGaugeLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    bodyGaugeLbl:SetFont("ZoFontGameSmall")
    bodyGaugeLbl:SetText("|c59E08A0 / 700 bytes|r")
    self.autoWelcomeBodyGaugeLbl = bodyGaugeLbl

    local bodyBox = wm:CreateControlFromVirtual("$(parent)_BodyBox", bodyBg, "ZO_DefaultEditForBackdrop")
    bodyBox:SetAnchorFill()
    bodyBox:SetFont("ZoFontGameSmall")
    bodyBox:SetMaxInputChars(900)
    bodyBox:SetMultiLine(true)
    bodyBox:SetHandler("OnTextChanged", function()
        if self.UpdateAutoWelcomeByteCounters then self:UpdateAutoWelcomeByteCounters() end
    end)
    self.autoWelcomeBodyBox = bodyBox

    -- Token Chips Row
    local tokenLbl = wm:CreateControl("$(parent)_TokenLbl", rightCol, CT_LABEL)
    tokenLbl:SetAnchor(TOPLEFT, bodyBg, BOTTOMLEFT, 0, 8)
    tokenLbl:SetFont("ZoFontGameSmall")
    tokenLbl:SetText("Insert Token Chips:")

    local tokens = {
        { id = "{name}", label = "{name}", tip = "Inserts the recruit's account name." },
        { id = "{guild_name}", label = "{guild_name}", tip = "Inserts the active guild name." },
        { id = "{kiosk}", label = "{kiosk}", tip = "Inserts the guild's current kiosk trader location." },
        { id = "{raffle_pot}", label = "{raffle_pot}", tip = "Inserts the active weekly raffle pot amount." },
        { id = "{discord}", label = "{discord}", tip = "Inserts the guild Discord invite link." },
    }
    local tX = 0
    for _, t in ipairs(tokens) do
        local tBtn = wm:CreateControl("$(parent)_T_" .. t.label, rightCol, CT_BUTTON)
        tBtn:SetAnchor(TOPLEFT, tokenLbl, BOTTOMLEFT, tX, 4)
        tBtn:SetDimensions(86, 20)
        tBtn:SetFont("ZoFontGameSmall")
        tBtn:SetText(t.label)
        self:StyleTactileButton(tBtn, {
            normalBg = { 0.10, 0.08, 0.14, 0.85 },
            hoverBg = { 0.16, 0.12, 0.22, 0.95 },
            normalEdge = { 0.50, 0.35, 0.70, 0.70 },
            hoverEdge = { 0.80, 0.50, 1.00, 1.00 },
            normalTextColor = { 0.8, 0.7, 1, 1 },
            tooltipTitle = "Insert Token: " .. t.id,
            tooltipText = t.tip,
        })
        tBtn:SetHandler("OnClicked", function()
            local cur = bodyBox:GetText() or ""
            bodyBox:SetText(cur .. " " .. t.id)
            bodyBox:TakeFocus()
            if self.UpdateAutoWelcomeByteCounters then self:UpdateAutoWelcomeByteCounters() end
        end)
        tX = tX + 94
    end

    -- Save Letter Button
    local saveBtn = wm:CreateControl("$(parent)_SaveBtn", rightCol, CT_BUTTON)
    saveBtn:SetAnchor(BOTTOMLEFT, rightCol, BOTTOMLEFT, 0, 0)
    saveBtn:SetDimensions(150, 24)
    saveBtn:SetFont("ZoFontGameBold")
    saveBtn:SetText("Save Letter Template")
    self:StyleTactileButton(saveBtn, {
        normalBg = { 0.04, 0.14, 0.14, 0.90 },
        hoverBg = { 0.06, 0.22, 0.20, 0.98 },
        normalEdge = { 0, 0.80, 0.70, 0.85 },
        hoverEdge = { 0, 1.00, 0.90, 1.00 },
        normalTextColor = { 0, 1, 0.85, 1 },
    })
    saveBtn:SetHandler("OnClicked", function()
        local gId = self.welcomeDrawerGuildId or self:ResolveGuildId(self.selectedGuildIndex or 1)
        local aw = self.savedVars and self.savedVars.autoWelcome
        if aw then
            local nowTs = GetTimeStamp()
            local me = GetDisplayName() or "@Staff"
            aw.guildSettings[gId] = aw.guildSettings[gId] or {}
            aw.guildSettings[gId].subject = subjBox:GetText() or ""
            aw.guildSettings[gId].message = bodyBox:GetText() or ""
            aw.guildSettings[gId].guildName = GetGuildName(gId) or aw.guildSettings[gId].guildName
            aw.guildSettings[gId].updatedAt = nowTs
            aw.guildSettings[gId].updatedBy = me
            aw.updatedAt = nowTs
            aw.updatedBy = me
            if self.MarkSavedVarsDirty then
                self:MarkSavedVarsDirty("auto_welcome")
            end
            self.PrintChat("|c59E08AAutoWelcome:|r Saved & queued welcome letter template for " .. (GetGuildName(gId) or "Guild") .. " (Staff Relay sync)")
        end
    end)
    self.autoWelcomeSaveBtn = saveBtn

    if self.ApplyPopupDrawOrder then
        self:ApplyPopupDrawOrder(drawer, DT_HIGH)
    end
end

function FR:OpenAutoWelcomeDrawer()
    if not self.autoWelcomeDrawer then return end
    if self.rankConfigDrawer and not self.rankConfigDrawer:IsHidden() then
        self:CloseRankConfigDrawer()
    end
    if self.selectedGuildIndex and self.selectedGuildIndex > 0 then
        self.welcomeDrawerGuildId = self:ResolveGuildId(self.selectedGuildIndex)
    elseif not self.welcomeDrawerGuildId then
        self.welcomeDrawerGuildId = self:ResolveGuildId(self.lastSingleGuildIndex or 1)
    end
    self:SetAutoRanksTableHidden(true)
    self:RefreshAutoWelcomeDrawer()
    self.autoWelcomeDrawer:SetHidden(false)
    if self.ApplyPopupDrawOrder then
        self:ApplyPopupDrawOrder(self.autoWelcomeDrawer, DT_HIGH)
    end
end

function FR:CloseAutoWelcomeDrawer()
    if not self.autoWelcomeDrawer then return end
    self.autoWelcomeDrawer:SetHidden(true)
    if not self.rankConfigDrawer or self.rankConfigDrawer:IsHidden() then
        self:SetAutoRanksTableHidden(false)
        self:RenderAutoRanksRows()
    end
end

function FR:ToggleAutoWelcomeDrawer()
    if not self.autoWelcomeDrawer then return end
    if self.autoWelcomeDrawer:IsHidden() then
        self:OpenAutoWelcomeDrawer()
    else
        self:CloseAutoWelcomeDrawer()
    end
end

function FR:RefreshAutoWelcomeDrawer()
    if not self.autoWelcomeDrawer then return end
    local editorGId = self.welcomeDrawerGuildId or self:ResolveGuildId(self.selectedGuildIndex or 1)
    if not editorGId or editorGId == 0 or (GetGuildName and (GetGuildName(editorGId) or "") == "") then
        editorGId = self:ResolveGuildId(self.lastSingleGuildIndex or 1)
    end
    self.welcomeDrawerGuildId = editorGId
    local gName = (editorGId and GetGuildName and GetGuildName(editorGId)) or ""
    if gName == "" then gName = "Guild" end
    local aw = self.savedVars and self.savedVars.autoWelcome

    if self.autoWelcomeEditorHdr then
        local scopeHint = (self.selectedGuildIndex == 0) and " |c888888(Per-Guild Template; queue shows All Redfur)|r" or ""
        self.autoWelcomeEditorHdr:SetText(string.format("Per-Guild Letter: |c00FFCC%s|r%s", gName, scopeHint))
    end

    if self.autoWelcomeGuildBtns then
        for pillGuildId, pBtn in pairs(self.autoWelcomeGuildBtns) do
            local isMember = (GetGuildName and (GetGuildName(pillGuildId) or "") ~= "")
            pBtn:SetHidden(not isMember)
            if isMember then
                local isSel = (pillGuildId == editorGId)
                self:UpdateTactileTheme(pBtn, {
                    normalBg = isSel and { 0.06, 0.22, 0.20, 0.95 } or { 0.08, 0.08, 0.12, 0.85 },
                    hoverBg = { 0.10, 0.26, 0.24, 1.00 },
                    normalEdge = isSel and { 0, 0.95, 0.85, 1.00 } or { 0.30, 0.30, 0.35, 0.65 },
                    normalTextColor = isSel and { 0, 1, 0.9, 1 } or { 0.7, 0.75, 0.8, 1 },
                })
            end
        end
    end

    local gCfg = aw and aw.guildSettings and aw.guildSettings[editorGId] or {}
    local isEnabled = gCfg.enabled == true
    if self.autoWelcomeEnableBtn then
        self.autoWelcomeEnableBtn:SetText(isEnabled and "|c59E08A[X] Enabled for Guild|r" or "|c888888[ ] Disabled for Guild|r")
    end

    if self.autoWelcomeAutoSendBtn and aw then
        self.autoWelcomeAutoSendBtn:SetText(aw.autoSendWhenMailOpen and "|c00FFCC[X] Auto-Send on Mail Open|r" or "|c888888[ ] Auto-Send on Mail Open|r")
    end

    if self.autoWelcomeSubjBox then
        self.autoWelcomeSubjBox:SetText(gCfg.subject or string.format("Welcome to %s!", gName))
    end

    if self.autoWelcomeBodyBox then
        local defBody = string.format("Greetings {name},\n\nWelcome to %s! We are thrilled to have you in our trading family.\n\nGuild Kiosk: {kiosk}\nWeekly Raffle Pot: {raffle_pot} gold\nCommunity Discord: {discord}\n\nWarm regards,\n%s Staff", gName, gName)
        self.autoWelcomeBodyBox:SetText((gCfg.message and gCfg.message ~= "") and gCfg.message or defBody)
    end
    if self.UpdateAutoWelcomeByteCounters then
        self:UpdateAutoWelcomeByteCounters()
    end

    -- Populate Pending Recruits (Single Guild OR All Redfur Guilds when selectedGuildIndex == 0)
    local recList = {}
    if self.selectedGuildIndex == 0 then
        local redfurGuilds = self.GetRedfurGuilds and self:GetRedfurGuilds() or {}
        for _, g in ipairs(redfurGuilds) do
            local pending = (aw and aw.pending and aw.pending[g.guildId]) or {}
            for lowerName, dispName in pairs(pending) do
                table.insert(recList, {
                    guildId = g.guildId,
                    guildShortTag = g.shortTag,
                    guildBadgeColor = g.badgeColor,
                    lower = lowerName,
                    display = dispName,
                })
            end
        end
    else
        local gId = self:ResolveGuildId(self.selectedGuildIndex or 1)
        local pending = (aw and aw.pending and aw.pending[gId]) or {}
        for lowerName, dispName in pairs(pending) do
            table.insert(recList, {
                guildId = gId,
                lower = lowerName,
                display = dispName,
            })
        end
    end
    table.sort(recList, function(a, b) return a.display < b.display end)

    local RECRUIT_ROWS = 9
    local totalPages = math.max(1, math.ceil(#recList / RECRUIT_ROWS))
    self.autoWelcomePendingPage = math.max(1, math.min(self.autoWelcomePendingPage or 1, totalPages))
    local startOffset = (self.autoWelcomePendingPage - 1) * RECRUIT_ROWS

    if self.autoWelcomePendingHdr then
        if self.selectedGuildIndex == 0 then
            self.autoWelcomePendingHdr:SetText(string.format("* All Redfur Pending (|c00FFCC%d|r)", #recList))
        else
            self.autoWelcomePendingHdr:SetText(string.format("Pending Recruits (|c00FFCC%d|r)", #recList))
        end
    end
    if self.autoWelcomePendPageLbl then
        self.autoWelcomePendPageLbl:SetText(string.format("%d/%d", self.autoWelcomePendingPage, totalPages))
        self.autoWelcomePendPageLbl:SetHidden(totalPages <= 1)
    end
    if self.autoWelcomePendPrevBtn then
        self.autoWelcomePendPrevBtn:SetHidden(totalPages <= 1)
        self.autoWelcomePendPrevBtn:SetEnabled(self.autoWelcomePendingPage > 1)
    end
    if self.autoWelcomePendNextBtn then
        self.autoWelcomePendNextBtn:SetHidden(totalPages <= 1)
        self.autoWelcomePendNextBtn:SetEnabled(self.autoWelcomePendingPage < totalPages)
    end

    for i = 1, RECRUIT_ROWS do
        local r = self.autoWelcomeRecruitRows and self.autoWelcomeRecruitRows[i]
        local recIdx = startOffset + i
        if r then
            if recIdx <= #recList then
                local rec = recList[recIdx]
                r:SetHidden(false)
                if self.selectedGuildIndex == 0 and rec.guildShortTag then
                    r.nameLbl:SetText(string.format("|c%s[%s]|r %s", rec.guildBadgeColor or "FFD700", rec.guildShortTag, rec.display))
                else
                    r.nameLbl:SetText(rec.display)
                end
                r.delBtn:SetHandler("OnClicked", function()
                    local targetGId = rec.guildId
                    if aw and aw.pending and aw.pending[targetGId] then
                        aw.pending[targetGId][rec.lower] = nil
                        aw.welcomed[targetGId] = aw.welcomed[targetGId] or {}
                        if not self:IsOfficialWelcomed(targetGId, rec.lower) then
                            aw.welcomed[targetGId][rec.lower] = GetTimeStamp()
                        end
                        aw.updatedAt = GetTimeStamp()
                        aw.updatedBy = GetDisplayName() or "@Staff"
                        if self.MarkSavedVarsDirty then
                            self:MarkSavedVarsDirty("auto_welcome")
                        end
                        self:RefreshAutoWelcomeDrawer()
                        self:UpdateAutoWelcomeButtonBadge()
                    end
                end)
            else
                r:SetHidden(true)
            end
        end
    end

    local inFlight = self._welcomeDispatchInFlight == true
    if self.autoWelcomeDispatchBtn then
        self.autoWelcomeDispatchBtn:SetText(self.selectedGuildIndex == 0 and "Dispatch All Redfur" or "Dispatch Welcomes")
        self.autoWelcomeDispatchBtn:SetEnabled(#recList > 0)
        self.autoWelcomeDispatchBtn:SetHidden(inFlight)
    end
    if self.autoWelcomeAbortBtn then
        self.autoWelcomeAbortBtn:SetHidden(not inFlight)
    end
    if self.autoWelcomeMarkAllBtn then
        self.autoWelcomeMarkAllBtn:SetText(self.selectedGuildIndex == 0 and "Mark All Redfur" or "Mark All Welcomed")
    end

    self:UpdateAutoWelcomeButtonBadge()
end

function FR:IsMailComposeOccupied()
    if self.stagedRaffleWinner then return true end
    if GetQueuedMoneyAttachment and (tonumber(GetQueuedMoneyAttachment()) or 0) > 0 then return true end
    if GetQueuedCOD and (tonumber(GetQueuedCOD()) or 0) > 0 then return true end
    if GetQueuedItemAttachmentInfo then
        local maxSlots = MAIL_MAX_ATTACHED_ITEMS or 6
        for slot = 1, maxSlots do
            local icon = GetQueuedItemAttachmentInfo(slot)
            if icon and icon ~= "" then return true end
        end
    end
    local toTxt = (ZO_MailSendToField and ZO_MailSendToField.GetText and ZO_MailSendToField:GetText()) or ""
    local subTxt = (ZO_MailSendSubjectField and ZO_MailSendSubjectField.GetText and ZO_MailSendSubjectField:GetText()) or ""
    local bodyTxt = (ZO_MailSendBodyField and ZO_MailSendBodyField.GetText and ZO_MailSendBodyField:GetText()) or ""
    if toTxt ~= "" or subTxt ~= "" or bodyTxt ~= "" then return true end
    return false
end

function FR:UpdateAutoWelcomeByteCounters()
    local gId = self.welcomeDrawerGuildId or self:ResolveGuildId(self.selectedGuildIndex or 1)
    local sampleName = "@RecruitExampleName"
    if self.autoWelcomeSubjBox and self.autoWelcomeSubjGaugeLbl then
        local rawS = self.autoWelcomeSubjBox:GetText() or ""
        local resS = (self.InterpolateWelcomeLetter and self:InterpolateWelcomeLetter(rawS, gId, sampleName)) or rawS
        local b = #resS
        local col = (b > 50) and "FF5555" or ((b >= 44) and "FFCC00" or "59E08A")
        self.autoWelcomeSubjGaugeLbl:SetText(string.format("|c%s%d / 50 bytes|r%s", col, b, (b > 50) and " (trims)" or ""))
    end
    if self.autoWelcomeBodyBox and self.autoWelcomeBodyGaugeLbl then
        local rawB = self.autoWelcomeBodyBox:GetText() or ""
        local resB = (self.InterpolateWelcomeLetter and self:InterpolateWelcomeLetter(rawB, gId, sampleName)) or rawB
        local b = #resB
        local col = (b > 700) and "FF5555" or ((b >= 630) and "FFCC00" or "59E08A")
        self.autoWelcomeBodyGaugeLbl:SetText(string.format("Post-tokens: |c%s%d / 700 bytes|r%s", col, b, (b > 700) and " (trims)" or ""))
    end
end

function FR:EnsureWelcomeDispatchBar()
    if self.welcomeDispatchBar or not WINDOW_MANAGER then return self.welcomeDispatchBar end
    local wm = WINDOW_MANAGER
    local bar = wm:CreateTopLevelWindow("FissalRelay_WelcomeDispatchBar")
    bar:SetDimensions(430, 40)
    bar:SetAnchor(BOTTOM, GuiRoot, BOTTOM, 0, -215)
    bar:SetClampedToScreen(true)
    bar:SetMouseEnabled(true)
    bar:SetMovable(true)
    bar:SetHidden(true)

    local bg = wm:CreateControl("$(parent)_Bg", bar, CT_BACKDROP)
    bg:SetAnchorFill()
    bg:SetCenterColor(0.05, 0.04, 0.07, 0.96)
    bg:SetEdgeColor(0.0, 0.85, 0.78, 0.95)
    bg:SetEdgeTexture("", 8, 2, 0)

    local abortBtn = wm:CreateControl("$(parent)_AbortBtn", bar, CT_BUTTON)
    abortBtn:SetAnchor(RIGHT, bar, RIGHT, -8, 0)
    abortBtn:SetDimensions(118, 26)
    abortBtn:SetFont("ZoFontGameBold")
    abortBtn:SetText("|cFF5555[STOP / ABORT]|r")
    if self.StyleTactileButton then
        self:StyleTactileButton(abortBtn, {
            normalBg = { 0.25, 0.05, 0.05, 0.96 },
            hoverBg = { 0.40, 0.08, 0.08, 1.00 },
            normalEdge = { 0.95, 0.25, 0.25, 1.00 },
            hoverEdge = { 1.00, 0.42, 0.42, 1.00 },
            normalTextColor = { 1, 0.45, 0.45, 1 },
            hoverTextColor = { 1, 1, 1, 1 },
            tooltipTitle = "Abort Welcome Dispatch",
            tooltipText = "Immediately halt active welcome mail dispatching. Remaining recruits stay queued.",
        })
    end
    abortBtn:SetHandler("OnClicked", function()
        self:AbortWelcomeDispatch()
    end)

    local lbl = wm:CreateControl("$(parent)_Lbl", bar, CT_LABEL)
    lbl:SetAnchor(LEFT, bar, LEFT, 12, 0)
    lbl:SetAnchor(RIGHT, abortBtn, LEFT, -10, 0)
    lbl:SetMaxLineCount(1)
    lbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    lbl:SetFont("ZoFontGameBold")
    lbl:SetText("|c00FFCCAuto-Welcome:|r Dispatching...")
    bar.lbl = lbl

    if self.ApplyPopupDrawOrder then
        self:ApplyPopupDrawOrder(bar, DT_HIGH, (self.POPUP_DRAW_LEVELS and self.POPUP_DRAW_LEVELS.welcomeDispatchBar) or 6000)
    else
        if bar.SetDrawTier and DT_HIGH then bar:SetDrawTier(DT_HIGH) end
        if bar.SetDrawLayer and DL_CONTROLS then bar:SetDrawLayer(DL_CONTROLS) end
        if bar.SetDrawLevel then bar:SetDrawLevel(6000) end
    end

    self.welcomeDispatchBar = bar
    return bar
end

function FR:AbortWelcomeDispatch()
    if self._abortWelcomeDispatchFn then
        self._abortWelcomeDispatchFn()
    else
        self._welcomeDispatchInFlight = false
        EVENT_MANAGER:UnregisterForUpdate("FissalRelay_AutoWelcome_MailTimeout")
        EVENT_MANAGER:UnregisterForUpdate("FissalRelay_AutoWelcome_NextStep")
        EVENT_MANAGER:UnregisterForUpdate("FissalRelay_AutoWelcome_WaitOpen")
        EVENT_MANAGER:UnregisterForEvent("FissalRelay_AutoWelcome_MailSuccess", EVENT_MAIL_SEND_SUCCESS)
        EVENT_MANAGER:UnregisterForEvent("FissalRelay_AutoWelcome_MailFailed", EVENT_MAIL_SEND_FAILED)
        if EVENT_MAIL_OPEN_MAILBOX then
            EVENT_MANAGER:UnregisterForEvent("FissalRelay_AutoWelcome_MailboxOpen", EVENT_MAIL_OPEN_MAILBOX)
        end
        if self.autoWelcomeDispatchBtn then self.autoWelcomeDispatchBtn:SetHidden(false) end
        if self.autoWelcomeAbortBtn then self.autoWelcomeAbortBtn:SetHidden(true) end
        if self.welcomeDispatchBar then self.welcomeDispatchBar:SetHidden(true) end
    end
end

function FR:DispatchWelcomeMails(guildId, confirmed)
    if self._welcomeDispatchInFlight then return end
    if not self.savedVars or not self.savedVars.autoWelcome then return end
    local aw = self.savedVars.autoWelcome

    local isAllGuilds = (guildId == 0) or (guildId == nil and self.selectedGuildIndex == 0)
    local targetGuildIds = {}
    if isAllGuilds then
        local redfurGuilds = self.GetRedfurGuilds and self:GetRedfurGuilds() or {}
        for _, g in ipairs(redfurGuilds) do
            if self:CanAutoWelcomeInGuild(g.guildId) then
                table.insert(targetGuildIds, g.guildId)
            end
        end
    else
        local resolvedId = self:ResolveGuildId(guildId or self.selectedGuildIndex or 1)
        if resolvedId and resolvedId > 0 then
            if self:CanAutoWelcomeInGuild(resolvedId) then
                table.insert(targetGuildIds, resolvedId)
            else
                self.PrintChat(string.format("|cFFCC00AutoWelcome:|r Disabled or missing officer permission in %s.", GetGuildName(resolvedId) or tostring(resolvedId)))
                return
            end
        end
    end

    local queue = {}
    for _, gId in ipairs(targetGuildIds) do
        local pending = aw.pending and aw.pending[gId]
        if pending then
            for lowerName, dispName in pairs(pending) do
                table.insert(queue, {
                    guildId = gId,
                    guildShortTag = self.GetGuildShortTag and self:GetGuildShortTag(gId) or nil,
                    lower = lowerName,
                    display = dispName,
                })
            end
        end
    end

    if #queue == 0 then
        self.PrintChat("|cFFCC00AutoWelcome:|r No pending recruits to welcome.")
        return
    end

    if IsInGamepadPreferredMode and IsInGamepadPreferredMode() then
        self.PrintChat("|cFFCC00AutoWelcome:|r Switch out of Gamepad UI mode before dispatching welcome letters.")
        return
    end

    local scopeLabel = isAllGuilds and "ALL Redfur guilds" or (GetGuildName(targetGuildIds[1]) or "guild")
    local mailDelay = math.max(3200, tonumber(aw.mailDelay) or 3200)
    local BREATHER_EVERY = 6
    local BREATHER_MS = math.max(mailDelay + 3000, 6500)

    -- Require explicit confirmation modal before clearing mail compose and transmitting letters
    if not confirmed then
        if self.ShowConfirmModal then
            local estSec = math.ceil(#queue * (mailDelay / 1000) + math.floor(#queue / BREATHER_EVERY) * (BREATHER_MS / 1000))
            self:ShowConfirmModal({
                title = "CONFIRM AUTO-WELCOME MAIL DISPATCH",
                titleColor = "00FFCC",
                body = string.format(
                    "|cE6C387Scope:|r |cFFFFFF%s|r\n" ..
                    "|cE6C387Pending Recruits:|r |c00FFCC%d letter(s)|r\n" ..
                    "|cE6C387Pacing:|r |cFFD700%.1fs|r per mail + breather every %d mails (~%ds)\n\n" ..
                    "|cAAAAAARequires an open Mail window/mailbox. You may click [STOP / ABORT] at any time.|r",
                    scopeLabel, #queue, mailDelay / 1000, BREATHER_EVERY, estSec
                ),
                warning = "Clears any unsent mail compose draft before sending welcome letters.",
                confirmText = string.format("Dispatch (%d)", #queue),
                cancelText = "Cancel",
                onConfirm = function()
                    self:DispatchWelcomeMails(guildId, true)
                end,
            })
            return
        end
    end

    self._welcomeDispatchInFlight = true
    if self.autoWelcomeDispatchBtn then self.autoWelcomeDispatchBtn:SetHidden(true) end
    if self.autoWelcomeAbortBtn then self.autoWelcomeAbortBtn:SetHidden(false) end

    -- Eliminate Console + RaffleMailWindow pile-up over mailSend while keeping [STOP / ABORT] unburied!
    if self.raffleMailWindow and not self.raffleMailWindow:IsHidden() then
        self.raffleMailWindow:SetHidden(true)
    end
    if self.consoleWindow and not self.consoleWindow:IsHidden() and self.ToggleConsole then
        self:ToggleConsole(false)
    end
    local dBar = self:EnsureWelcomeDispatchBar()
    if dBar then
        if dBar.lbl then
            dBar.lbl:SetText(string.format("|c00FFCCAuto-Welcome:|r Opening mail (%d queued)...", #queue))
        end
        dBar:SetHidden(false)
    end

    if SCENE_MANAGER and not SCENE_MANAGER:IsShowing("mailSend") then
        SCENE_MANAGER:Show("mailSend")
    end

    local total = #queue
    local sentCount = 0
    local dismissedCount = 0
    local currentIdx = 0
    local awaitingMailEvent = false
    local startedDispatch = false
    local evSuccess = "FissalRelay_AutoWelcome_MailSuccess"
    local evFailed = "FissalRelay_AutoWelcome_MailFailed"
    local evTimeout = "FissalRelay_AutoWelcome_MailTimeout"
    local evNextStep = "FissalRelay_AutoWelcome_NextStep"
    local evWaitOpen = "FissalRelay_AutoWelcome_WaitOpen"
    local evMailboxOpen = "FissalRelay_AutoWelcome_MailboxOpen"

    self.PrintChat(string.format("|c00FFCCAutoWelcome:|r Dispatching welcome letters to %d recruit(s) across %s (%.1fs pacing)...", total, scopeLabel, mailDelay / 1000))

    local SendNext

    local function CleanupDispatch(statusText, chatMsg)
        awaitingMailEvent = false
        self._welcomeDispatchInFlight = false
        self._abortWelcomeDispatchFn = nil
        EVENT_MANAGER:UnregisterForEvent(evSuccess, EVENT_MAIL_SEND_SUCCESS)
        EVENT_MANAGER:UnregisterForEvent(evFailed, EVENT_MAIL_SEND_FAILED)
        if EVENT_MAIL_OPEN_MAILBOX then
            EVENT_MANAGER:UnregisterForEvent(evMailboxOpen, EVENT_MAIL_OPEN_MAILBOX)
        end
        EVENT_MANAGER:UnregisterForUpdate(evTimeout)
        EVENT_MANAGER:UnregisterForUpdate(evNextStep)
        EVENT_MANAGER:UnregisterForUpdate(evWaitOpen)
        if self.autoWelcomeDispatchBtn then self.autoWelcomeDispatchBtn:SetHidden(false) end
        if self.autoWelcomeAbortBtn then self.autoWelcomeAbortBtn:SetHidden(true) end
        if self.welcomeDispatchBar then self.welcomeDispatchBar:SetHidden(true) end
        if chatMsg then
            self.PrintChat(chatMsg)
        end
        if self.autoWelcomeStatusLbl and statusText then
            self.autoWelcomeStatusLbl:SetText(statusText)
        end
        if (sentCount > 0 or dismissedCount > 0) and self.MarkSavedVarsDirty then
            self:MarkSavedVarsDirty("auto_welcome")
        end
        self:RefreshAutoWelcomeDrawer()
        self:UpdateAutoWelcomeButtonBadge()
    end

    self._abortWelcomeDispatchFn = function()
        CleanupDispatch(
            string.format("Aborted (%d / %d sent)", sentCount, total),
            string.format("|cFF5555AutoWelcome ABORTED by staff|r (%d sent; remaining recruits stay queued).", sentCount)
        )
    end

    local function ScheduleNextStep(nextIdx, useBreather)
        local delay = useBreather and BREATHER_MS or mailDelay
        EVENT_MANAGER:UnregisterForUpdate(evNextStep)
        EVENT_MANAGER:RegisterForUpdate(evNextStep, delay, function()
            EVENT_MANAGER:UnregisterForUpdate(evNextStep)
            if self._welcomeDispatchInFlight then
                SendNext(nextIdx)
            end
        end)
    end

    local function IsPermanentUnmailable(r)
        if r == nil then return false end
        return (MAIL_SEND_RESULT_CANT_SEND_TO_SELF ~= nil and r == MAIL_SEND_RESULT_CANT_SEND_TO_SELF)
            or (MAIL_SEND_RESULT_FAIL_INVALID_NAME ~= nil and r == MAIL_SEND_RESULT_FAIL_INVALID_NAME)
            or (MAIL_SEND_RESULT_RECIPIENT_NOT_FOUND ~= nil and r == MAIL_SEND_RESULT_RECIPIENT_NOT_FOUND)
            or (MAIL_SEND_RESULT_FAIL_IGNORED ~= nil and r == MAIL_SEND_RESULT_FAIL_IGNORED)
    end

    local function IsTempSkipFailure(r)
        if r == nil then return false end
        return (MAIL_SEND_RESULT_FAIL_MAILBOX_FULL ~= nil and r == MAIL_SEND_RESULT_FAIL_MAILBOX_FULL)
    end

    EVENT_MANAGER:RegisterForEvent(evSuccess, EVENT_MAIL_SEND_SUCCESS, function()
        if not self._welcomeDispatchInFlight or not awaitingMailEvent then return end
        awaitingMailEvent = false
        EVENT_MANAGER:UnregisterForUpdate(evTimeout)

        local item = queue[currentIdx]
        if item then
            local nowTs = GetTimeStamp()
            aw.welcomed[item.guildId] = aw.welcomed[item.guildId] or {}
            if not self:IsOfficialWelcomed(item.guildId, item.lower) then
                aw.welcomed[item.guildId][item.lower] = nowTs
            end
            if aw.pending[item.guildId] then
                aw.pending[item.guildId][item.lower] = nil
            end
            aw.updatedAt = nowTs
            aw.updatedBy = GetDisplayName() or "@Staff"
            sentCount = sentCount + 1
        end

        local needsBreather = (sentCount > 0) and (sentCount % BREATHER_EVERY == 0) and (currentIdx < total)
        if needsBreather then
            local bText = string.format("Breather pause (%d/%d sent)...", sentCount, total)
            if self.autoWelcomeStatusLbl then self.autoWelcomeStatusLbl:SetText(bText) end
            if self.welcomeDispatchBar and self.welcomeDispatchBar.lbl then
                self.welcomeDispatchBar.lbl:SetText("|cFFD700Auto-Welcome:|r " .. bText)
            end
        end
        ScheduleNextStep(currentIdx + 1, needsBreather)
    end)

    EVENT_MANAGER:RegisterForEvent(evFailed, EVENT_MAIL_SEND_FAILED, function(_, reason)
        if not self._welcomeDispatchInFlight or not awaitingMailEvent then return end
        awaitingMailEvent = false
        EVENT_MANAGER:UnregisterForUpdate(evTimeout)

        local item = queue[currentIdx]
        local targetLabel = item and item.display or "recruit"

        if IsPermanentUnmailable(reason) then
            -- Dismiss permanently unmailable recipients from aw.pending so they never loop forever
            if item then
                local nowTs = GetTimeStamp()
                if aw.pending[item.guildId] then
                    aw.pending[item.guildId][item.lower] = nil
                end
                aw.welcomed[item.guildId] = aw.welcomed[item.guildId] or {}
                if not self:IsOfficialWelcomed(item.guildId, item.lower) then
                    aw.welcomed[item.guildId][item.lower] = nowTs
                end
                dismissedCount = dismissedCount + 1
            end
            self.PrintChat(string.format("|cFFCC00AutoWelcome:|r Dismissed unmailable recipient %s (ESO result %s).", targetLabel, tostring(reason)))
            ScheduleNextStep(currentIdx + 1, false)
        elseif IsTempSkipFailure(reason) then
            self.PrintChat(string.format("|cFFCC00AutoWelcome:|r %s has a full mailbox (ESO result %s); skipping for now.", targetLabel, tostring(reason)))
            ScheduleNextStep(currentIdx + 1, false)
        else
            CleanupDispatch(
                string.format("Paused (%d / %d sent)", sentCount, total),
                string.format("|cFFCC00AutoWelcome:|r Paused on %s (ESO mail result %s). Open a mailbox to resume remaining recruits.", targetLabel, tostring(reason))
            )
        end
    end)

    SendNext = function(idx)
        local okStep, stepErr = xpcall(function()
            if not self._welcomeDispatchInFlight then return end
            if idx > total then
                CleanupDispatch(
                    string.format("Dispatched %d / %d", sentCount, total),
                    string.format("OK |c59E08AAutoWelcome Complete:|r Dispatched %d welcome letter(s)%s.",
                        sentCount, dismissedCount > 0 and string.format(" (%d unmailable dismissed)", dismissedCount) or "")
                )
                return
            end

            if not SCENE_MANAGER or not SCENE_MANAGER:IsShowing("mailSend") then
                CleanupDispatch(
                    string.format("Paused (%d / %d sent)", sentCount, total),
                    "|cFFCC00AutoWelcome:|r Mail window closed; paused dispatch so remaining recruits stay queued."
                )
                return
            end

            if IsMailboxOpen and not IsMailboxOpen() then
                CleanupDispatch(
                    string.format("Paused (%d / %d sent)", sentCount, total),
                    "|cFFCC00AutoWelcome:|r Mailbox is not open; paused dispatch so remaining recruits stay queued."
                )
                return
            end

            currentIdx = idx
            local item = queue[idx]
            local itemGuildId = item.guildId
            local gCfg = aw.guildSettings and aw.guildSettings[itemGuildId]
            local subjectTpl = (gCfg and gCfg.subject and gCfg.subject ~= "") and gCfg.subject or "Welcome to {guild_name}!"
            local bodyTpl = (gCfg and gCfg.message and gCfg.message ~= "") and gCfg.message or "Welcome {name} to {guild_name}!"

            local rawSubject = FR:InterpolateWelcomeLetter(subjectTpl, itemGuildId, item.display)
            local rawBody = FR:InterpolateWelcomeLetter(bodyTpl, itemGuildId, item.display)
            local subject = self.TruncateUtf8 and self:TruncateUtf8(rawSubject, 50) or string.sub(rawSubject, 1, 50)
            local body = self.TruncateUtf8 and self:TruncateUtf8(rawBody, 700) or string.sub(rawBody, 1, 700)

            local tagPrefix = (isAllGuilds and item.guildShortTag) and ("[" .. item.guildShortTag .. "] ") or ""
            local sendText = string.format("Sending (%d/%d): %s%s...", idx, total, tagPrefix, item.display)
            if self.autoWelcomeStatusLbl then
                self.autoWelcomeStatusLbl:SetText(sendText)
            end
            if self.welcomeDispatchBar and self.welcomeDispatchBar.lbl then
                self.welcomeDispatchBar.lbl:SetText("|c00FFCCAuto-Welcome:|r " .. sendText)
            end

            -- CRITICAL GOLD/ITEM/COD SAFETY: Reset full mail compose form before calling SendMail!
            if self.ResetMailComposeForm then
                self:ResetMailComposeForm()
            else
                if ClearQueuedMail then pcall(ClearQueuedMail) end
                if QueueMoneyAttachment then pcall(QueueMoneyAttachment, 0) end
                if QueueCOD then pcall(QueueCOD, 0) end
                if MAIL_SEND and MAIL_SEND.ClearFields then pcall(function() MAIL_SEND:ClearFields() end) end
            end

            awaitingMailEvent = true
            EVENT_MANAGER:UnregisterForUpdate(evTimeout)
            EVENT_MANAGER:RegisterForUpdate(evTimeout, 10000, function()
                if not self._welcomeDispatchInFlight or not awaitingMailEvent then return end
                CleanupDispatch(
                    string.format("Timed out (%d / %d sent)", sentCount, total),
                    "|cFFCC00AutoWelcome:|r Mail server response timed out; remaining recruits stay safely queued."
                )
            end)

            SendMail(item.display, subject, body)
        end, function(err)
            return tostring(err)
        end)

        if not okStep then
            CleanupDispatch(
                string.format("Error - Aborted (%d / %d sent)", sentCount, total),
                string.format("|cFF5555AutoWelcome Error:|r %s", tostring(stepErr))
            )
        end
    end

    local function TryBeginDispatch()
        if not self._welcomeDispatchInFlight or startedDispatch then return false end
        local sceneReady = SCENE_MANAGER and SCENE_MANAGER:IsShowing("mailSend")
        local mailboxReady = (not IsMailboxOpen) or IsMailboxOpen()
        if sceneReady and mailboxReady then
            startedDispatch = true
            EVENT_MANAGER:UnregisterForUpdate(evWaitOpen)
            if EVENT_MAIL_OPEN_MAILBOX then
                EVENT_MANAGER:UnregisterForEvent(evMailboxOpen, EVENT_MAIL_OPEN_MAILBOX)
            end
            SendNext(1)
            return true
        end
        return false
    end

    if EVENT_MAIL_OPEN_MAILBOX then
        EVENT_MANAGER:RegisterForEvent(evMailboxOpen, EVENT_MAIL_OPEN_MAILBOX, function()
            TryBeginDispatch()
        end)
    end

    if RequestOpenMailbox and (not IsMailboxOpen or not IsMailboxOpen()) then
        pcall(RequestOpenMailbox)
    end

    local waitAttempts = 0
    EVENT_MANAGER:UnregisterForUpdate(evWaitOpen)
    EVENT_MANAGER:RegisterForUpdate(evWaitOpen, 250, function()
        if not self._welcomeDispatchInFlight or startedDispatch then
            EVENT_MANAGER:UnregisterForUpdate(evWaitOpen)
            return
        end
        if TryBeginDispatch() then return end
        waitAttempts = waitAttempts + 1
        if waitAttempts >= 16 then
            CleanupDispatch(
                "Open Mailbox Required",
                "|cFFCC00AutoWelcome:|r Open the Mail interface so ESO opens the mailbox before dispatching welcome letters."
            )
        end
    end)
end

function FR:MarkAllCurrentWelcomed(guildId)
    if not self.savedVars or not self.savedVars.autoWelcome then return end
    local aw = self.savedVars.autoWelcome

    local isAllGuilds = (guildId == 0) or (guildId == nil and self.selectedGuildIndex == 0)
    local targetGuildIds = {}
    if isAllGuilds then
        local redfurGuilds = self.GetRedfurGuilds and self:GetRedfurGuilds() or {}
        for _, g in ipairs(redfurGuilds) do
            table.insert(targetGuildIds, g.guildId)
        end
    else
        local resolvedId = self:ResolveGuildId(guildId or self.selectedGuildIndex or 1)
        if resolvedId and resolvedId > 0 then
            table.insert(targetGuildIds, resolvedId)
        end
    end

    local nowTs = GetTimeStamp()
    local totalMembers = 0
    for _, gId in ipairs(targetGuildIds) do
        aw.welcomed[gId] = aw.welcomed[gId] or {}
        aw.pending[gId] = aw.pending[gId] or {}

        for lower, _ in pairs(aw.pending[gId]) do
            if not self:IsOfficialWelcomed(gId, lower) then
                aw.welcomed[gId][lower] = nowTs
            end
        end
        aw.pending[gId] = {}

        local numM = GetNumGuildMembers(gId)
        for m = 1, numM do
            local displayName = select(1, GetGuildMemberInfo(gId, m))
            if displayName then
                local lower = string.lower(displayName)
                if not self:IsOfficialWelcomed(gId, lower) then
                    aw.welcomed[gId][lower] = nowTs
                end
                totalMembers = totalMembers + 1
            end
        end
    end

    aw.updatedAt = nowTs
    aw.updatedBy = GetDisplayName() or "@Staff"
    if self.MarkSavedVarsDirty then
        self:MarkSavedVarsDirty("auto_welcome")
    end

    if isAllGuilds then
        self.PrintChat(string.format("|c59E08AAutoWelcome:|r Marked all %d active & pending members across all %d Redfur guilds as welcomed (synced via Relay).", totalMembers, #targetGuildIds))
    else
        local singleId = targetGuildIds[1]
        self.PrintChat(string.format("|c59E08AAutoWelcome:|r Marked all %d active and pending members of %s as welcomed.", totalMembers, (singleId and GetGuildName(singleId)) or "Guild"))
    end
    self:RefreshAutoWelcomeDrawer()
    self:UpdateAutoWelcomeButtonBadge()
end

function FR:ScanRosterForNewRecruits()
    if not self.savedVars or not self.savedVars.autoWelcome then return {} end
    if self.IsPlayerRedfurOfficer and not self:IsPlayerRedfurOfficer() then
        self:UpdateAutoWelcomeButtonBadge()
        return {}
    end
    local aw = self.savedVars.autoWelcome
    if not aw.initialized then
        self:CaptureInitialWelcomeRoster()
        return {}
    end

    aw.firstSeen = aw.firstSeen or {}
    local nowTs = GetTimeStamp()
    local found = {}
    for i = 1, GetNumGuilds() do
        local guildId = GetGuildId(i)
        local canWelcome = self:CanAutoWelcomeInGuild(guildId)
        if canWelcome or (self.IsRedfurGuild and self:IsRedfurGuild(guildId)) then
            aw.welcomed[guildId] = aw.welcomed[guildId] or {}
            aw.pending[guildId] = aw.pending[guildId] or {}
            aw.firstSeen[guildId] = aw.firstSeen[guildId] or {}

            local numM = GetNumGuildMembers(guildId)
            for m = 1, numM do
                local displayName = select(1, GetGuildMemberInfo(guildId, m))
                if displayName then
                    local lower = string.lower(displayName)
                    local rawLower = string.gsub(lower, "^@", "")
                    local alreadyWelcomed = aw.welcomed[guildId][lower] or self:IsOfficialWelcomed(guildId, lower)
                    if not alreadyWelcomed and not aw.pending[guildId][lower] then
                        aw.firstSeen[guildId][rawLower] = aw.firstSeen[guildId][rawLower] or aw.firstSeen[guildId][lower] or nowTs
                        aw.firstSeen[guildId][lower] = nil
                        if canWelcome then
                            aw.pending[guildId][lower] = displayName
                            table.insert(found, { guildId = guildId, displayName = displayName })
                        else
                            aw.welcomed[guildId][lower] = true
                        end
                    end
                end
            end
        end
    end

    self:UpdateAutoWelcomeButtonBadge()
    return found
end

function FR:CaptureInitialWelcomeRoster()
    if not self.savedVars or not self.savedVars.autoWelcome then return end
    local aw = self.savedVars.autoWelcome
    aw.welcomed = aw.welcomed or {}
    aw.pending = aw.pending or {}

    if not self.IsPlayerRedfurOfficer or self:IsPlayerRedfurOfficer() then
        for i = 1, GetNumGuilds() do
            local guildId = GetGuildId(i)
            if self:IsRedfurGuild(guildId) then
                aw.welcomed[guildId] = aw.welcomed[guildId] or {}
                aw.pending[guildId] = aw.pending[guildId] or {}
                local numM = GetNumGuildMembers(guildId)
                for m = 1, numM do
                    local displayName = select(1, GetGuildMemberInfo(guildId, m))
                    if displayName then
                        local lower = string.lower(displayName)
                        if not self:IsOfficialWelcomed(guildId, lower) then
                            aw.welcomed[guildId][lower] = true
                        end
                    end
                end
            end
        end
    end
    aw.initialized = true
    self:UpdateAutoWelcomeButtonBadge()
end

function FR:OnGuildMemberAdded(guildId, displayName)
    if not self.savedVars or not self.savedVars.autoWelcome then return end
    local lower = string.lower(displayName or "")
    local rawLower = string.gsub(lower, "^@", "")
    local nowTs = GetTimeStamp()

    -- Always record join timestamp for Welcome / Trainee grace timer even if Auto-Welcome mail is disabled!
    if rawLower ~= "" and guildId and guildId > 0 and self.savedVars.autoRanks then
        self.savedVars.autoRanks.welcomeFirstSeen = self.savedVars.autoRanks.welcomeFirstSeen or {}
        self.savedVars.autoRanks.welcomeFirstSeen[guildId] = self.savedVars.autoRanks.welcomeFirstSeen[guildId] or {}
        self.savedVars.autoRanks.welcomeFirstSeen[guildId][rawLower] = self.savedVars.autoRanks.welcomeFirstSeen[guildId][rawLower] or nowTs
    end

    if not self:CanAutoWelcomeInGuild(guildId) then
        return
    end
    local aw = self.savedVars.autoWelcome
    aw.welcomed = aw.welcomed or {}
    aw.pending = aw.pending or {}
    aw.firstSeen = aw.firstSeen or {}
    aw.welcomed[guildId] = aw.welcomed[guildId] or {}
    aw.pending[guildId] = aw.pending[guildId] or {}
    aw.firstSeen[guildId] = aw.firstSeen[guildId] or {}

    aw.firstSeen[guildId][rawLower] = aw.firstSeen[guildId][rawLower] or aw.firstSeen[guildId][lower] or nowTs
    aw.firstSeen[guildId][lower] = nil

    if not aw.welcomed[guildId][lower] and not self:IsOfficialWelcomed(guildId, lower) then
        aw.pending[guildId][lower] = displayName
        self.PrintChat(string.format("|c00FFCCAutoWelcome:|r New recruit queued for %s: %s", GetGuildName(guildId) or "Guild", displayName))
        self:UpdateAutoWelcomeButtonBadge()
        if self.autoWelcomeDrawer and not self.autoWelcomeDrawer:IsHidden() then
            self:RefreshAutoWelcomeDrawer()
        end

        if aw.autoSendWhenMailOpen and SCENE_MANAGER and SCENE_MANAGER:IsShowing("mailSend") then
            if self:IsMailComposeOccupied() then
                self.PrintChat("|cFFCC00AutoWelcome:|r Deferred auto-dispatch because Mail Send has an active draft, raffle payout, or attachment.")
            else
                self:DispatchWelcomeMails(guildId, false)
            end
        end
    end
end

-- Event & Hook registrations
EVENT_MANAGER:RegisterForEvent("FissalRelay_AutoWelcome_MemberAdded", EVENT_GUILD_MEMBER_ADDED, function(_, guildId, displayName)
    FR:OnGuildMemberAdded(guildId, displayName)
end)

EVENT_MANAGER:RegisterForEvent("FissalRelay_AutoWelcome_PlayerActivated", EVENT_PLAYER_ACTIVATED, function()
    EVENT_MANAGER:UnregisterForEvent("FissalRelay_AutoWelcome_PlayerActivated", EVENT_PLAYER_ACTIVATED)
    zo_callLater(function()
        local recruits = FR:ScanRosterForNewRecruits()
        if recruits and #recruits > 0 then
            FR.PrintChat(string.format("|c00FFCCAutoWelcome:|r Detected %d new recruit(s) joined while offline.", #recruits))
        end
    end, 4000)
end)

if SCENE_MANAGER and SCENE_MANAGER:GetScene("mailSend") then
    SCENE_MANAGER:GetScene("mailSend"):RegisterCallback("StateChange", function(oldState, newState)
        if newState == SCENE_SHOWN and FR.savedVars and FR.savedVars.autoWelcome and FR.savedVars.autoWelcome.autoSendWhenMailOpen then
            if FR:IsMailComposeOccupied() then
                return
            end
            if FR.selectedGuildIndex == 0 then
                local totalPending = 0
                for _, g in ipairs(FR.GetRedfurGuilds and FR:GetRedfurGuilds() or {}) do
                    if FR:CanAutoWelcomeInGuild(g.guildId) then
                        totalPending = totalPending + FR:GetAutoWelcomePendingCount(g.guildId)
                    end
                end
                if totalPending > 0 then
                    FR:DispatchWelcomeMails(0, false)
                end
            else
                local gIdx = FR.selectedGuildIndex or 1
                local gId = FR:ResolveGuildId(gIdx)
                if FR:CanAutoWelcomeInGuild(gId) and FR:GetAutoWelcomePendingCount(gId) > 0 then
                    FR:DispatchWelcomeMails(gId, false)
                end
            end
        end
    end)
end
