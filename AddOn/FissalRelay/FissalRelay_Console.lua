--[[
    FissalRelay_Console.lua
    Master Administrative Command Console for Fissal Relay Prime
    Crafted by Echo & Fissal for Fissal Relay and the Redfur Guilds.

    Features:
      - Unified 960x650 administrative bridge housing all staff tools
      - Draggable obsidian/brass bezel frame with persistent screen coordinates
      - Multi-Guild switcher tabs (All Redfur, Post, Dealers, Caravan, etc.)
      - High-signal Navigation Tab Bar (6 tabs):
          1. Guild Overview & Telemetry
          2. MotD Broadcast Studio
          3. Inactivity & Dues Auditor
          4. Kiosk Recon & Bids Vault
          5. TTC Guild Bumper
          6. Auto-Ranks & Auto-Welcome
      - Quick action footer with real-time LibHistoire link status & instant synchronization
      - Keyboard shortcuts (ESC to close) and slash command navigation (/fr, /fissal)
]]--

FissalRelay = FissalRelay or {}
local FR = FissalRelay

local CONSOLE_WIDTH = 960
local CONSOLE_HEIGHT = 650

FR.selectedGuildIndex = 1
FR.activeConsoleTab = 1
FR.consoleTabs = {}
FR._nextPopupDrawLevel = 0

--[[ =========================================================================
     UTILITY & COLOR HELPERS
========================================================================= ]]--

local ColorText = FR.ColorText
local FormatGold = FR.FormatGold

--[[ =========================================================================
     POPUP Z-ORDER & CLOCKWORK MODAL ENGINE
========================================================================= ]]--

-- Monotonic, non-overlapping 1000-level draw-level bands on DT_HIGH matching EnsureEscCloseHook priority order.
-- Rotating console drawers stay strictly in 1000..4000 (children <= 4998), beneath every fixed-level window/modal.
-- Non-modal floating bars (bidCopilotBanner=5000, welcomeDispatchBar=6000) stay below bumperWindow (7000) and
-- raffleMailWindow (8000) and are excluded from IsHigherPopupOpen so docked windows can BringWindowToTop cleanly.
-- All popup controls sit on DL_CONTROLS via strict pre-order DFS (with CT_BUTTON direct CT_BACKDROP children at
-- btnLvl - 1 and non-backdrop children > btnLvl) so root ZO_DefaultBackdrop/MungeOverlay plates never black out
-- modal headers while remaining strictly beneath DL_TEXT and InformationTooltip (DT_HIGH / DL_OVERLAY).
FR.POPUP_DRAW_LEVELS = {
    rotatingMin = 1000,
    rotatingMax = 4000,
    rotatingStep = 1000,
    bidCopilotBanner = 5000,
    welcomeDispatchBar = 6000,
    bumperWindow = 7000,
    raffleMailWindow = 8000,
    motdPushModal = 9000,
    navExportModal = 10000,
    bidImportModal = 11000,
    bidTemplatesModal = 12000,
    confirmModal = 13000,
}

function FR:IsHigherPopupOpen(minLevel, excludeCtrl)
    local levels = self.POPUP_DRAW_LEVELS
    if not levels then return false end
    local threshold = tonumber(minLevel) or 0
    local stack = {
        { ctrl = self.confirmModal, lvl = levels.confirmModal },
        { ctrl = self.bidTemplatesModal, lvl = levels.bidTemplatesModal },
        { ctrl = self.bidImportModal, lvl = levels.bidImportModal },
        { ctrl = self.navExportModal, lvl = levels.navExportModal },
        { ctrl = self.motdPushModal, lvl = levels.motdPushModal },
        { ctrl = self.raffleMailWindow, lvl = levels.raffleMailWindow },
        { ctrl = self.bumperWindow, lvl = levels.bumperWindow },
    }
    for _, entry in ipairs(stack) do
        if entry.ctrl and entry.ctrl ~= excludeCtrl and entry.lvl > threshold and entry.ctrl.IsHidden and (not entry.ctrl:IsHidden()) then
            return true
        end
    end
    return false
end

local function ApplyPopupTreePreOrder(targetRoot, drawTier, bandBase, bandStep)
    if not targetRoot then return end
    local step = tonumber(bandStep) or 1000
    -- Clamp descendants strictly inside [bandBase, bandBase + step - 2] so lower bands never bleed into higher bands.
    -- Keep maxSeq at maxChildLvl - 2 so even at saturation CT_BUTTON reserves bgSlot (< btnLvl) and non-backdrop
    -- children (> btnLvl) inside maxChildLvl.
    local maxChildLvl = bandBase + step - 2
    local maxSeq = math.max(bandBase, maxChildLvl - 2)
    local seq = bandBase

    local function nextSeq()
        if seq < maxSeq then
            seq = seq + 1
        end
        return seq
    end

    local function PinSubtree(ctrl, pinnedLvl)
        if not ctrl then return end
        if ctrl.SetDrawTier and drawTier ~= nil then ctrl:SetDrawTier(drawTier) end
        if ctrl.SetDrawLayer and DL_CONTROLS ~= nil then ctrl:SetDrawLayer(DL_CONTROLS) end
        if ctrl.SetDrawLevel then ctrl:SetDrawLevel(pinnedLvl) end
        if ctrl.GetNumChildren and ctrl.GetChild then
            local numCh = ctrl:GetNumChildren() or 0
            for i = 1, numCh do
                local ch = ctrl:GetChild(i)
                if ch then
                    PinSubtree(ch, pinnedLvl)
                end
            end
        end
    end

    local function ApplyRecursive(ctrl, depth, minFloor)
        if not ctrl then return end
        local cType = ctrl.GetType and ctrl:GetType() or nil
        if ctrl.SetDrawTier and drawTier ~= nil then ctrl:SetDrawTier(drawTier) end
        -- Keep all popup controls/backdrops/textures on DL_CONTROLS so drawLevel strictly governs cross-window
        -- stacking on DT_HIGH while staying beneath DL_TEXT and InformationTooltip (DT_HIGH / DL_OVERLAY).
        if ctrl.SetDrawLayer and DL_CONTROLS ~= nil then ctrl:SetDrawLayer(DL_CONTROLS) end

        if CT_BUTTON ~= nil and cType == CT_BUTTON then
            local bgSlot = (depth == 0) and bandBase or math.max(nextSeq(), minFloor)
            if bgSlot > maxChildLvl - 1 then
                bgSlot = math.max(bandBase, maxChildLvl - 1)
            end
            local btnLvl = (depth == 0) and math.min(maxChildLvl, bandBase + 1) or math.max(nextSeq(), bgSlot + 1)
            if btnLvl > maxChildLvl then
                btnLvl = maxChildLvl
                bgSlot = math.max(bandBase, btnLvl - 1)
            end
            if ctrl.SetDrawLevel then ctrl:SetDrawLevel(btnLvl) end

            if ctrl.GetNumChildren and ctrl.GetChild then
                local numCh = ctrl:GetNumChildren() or 0
                local nonBgFloor = math.min(maxChildLvl, btnLvl + 1)
                for i = 1, numCh do
                    local ch = ctrl:GetChild(i)
                    if ch then
                        local chType = ch.GetType and ch:GetType() or nil
                        if CT_BACKDROP ~= nil and chType == CT_BACKDROP then
                            PinSubtree(ch, bgSlot)
                        else
                            ApplyRecursive(ch, depth + 1, nonBgFloor)
                        end
                    end
                end
            end
            return
        end

        local lvl
        if depth == 0 then
            lvl = bandBase
        else
            lvl = math.min(maxChildLvl, math.max(nextSeq(), minFloor))
        end
        if ctrl.SetDrawLevel then ctrl:SetDrawLevel(lvl) end

        if ctrl.GetNumChildren and ctrl.GetChild then
            local numCh = ctrl:GetNumChildren() or 0
            for i = 1, numCh do
                local ch = ctrl:GetChild(i)
                if ch then
                    ApplyRecursive(ch, depth + 1, minFloor)
                end
            end
        end
    end

    ApplyRecursive(targetRoot, 0, bandBase + 1)
end

function FR:ApplyPopupDrawOrder(rootCtrl, tier, baseLevel)
    if not rootCtrl then return end
    tier = tier or DT_HIGH
    local levels = self.POPUP_DRAW_LEVELS
    local MAX_SAFE_BASE = levels.confirmModal
    local MAX_ROTATING_BASE = levels.rotatingMax
    local MIN_SAFE_BASE = levels.rotatingMin
    local step = levels.rotatingStep

    self._popupBaseLevels = self._popupBaseLevels or setmetatable({}, { __mode = "k" })
    self._rotatingPopupOrder = self._rotatingPopupOrder or setmetatable({}, { __mode = "k" })

    local isRotating = (baseLevel == nil)
    if not isRotating then
        local rawBase = tonumber(baseLevel)
        if not rawBase or rawBase ~= rawBase or rawBase == math.huge or rawBase == -math.huge then
            isRotating = true
        else
            baseLevel = math.max(1, math.min(math.floor(rawBase), MAX_SAFE_BASE))
        end
    end

    if isRotating then
        local seen = { [rootCtrl] = true }
        local visibleOthers = {}
        local seqFallback = 0

        local function ConsiderRotatingPanel(panel)
            if not panel or seen[panel] then return end
            seen[panel] = true
            if panel.IsHidden and not panel:IsHidden() then
                seqFallback = seqFallback + 1
                local curLvl = (panel.GetDrawLevel and tonumber(panel:GetDrawLevel()))
                    or self._popupBaseLevels[panel]
                    or 0
                local touchOrder = self._rotatingPopupOrder[panel] or seqFallback
                visibleOthers[#visibleOthers + 1] = {
                    ctrl = panel,
                    lvl = curLvl,
                    order = touchOrder,
                    idx = seqFallback,
                }
            end
        end

        ConsiderRotatingPanel(self.auditBatchProgressPanel)
        ConsiderRotatingPanel(self.rankConfigDrawer)
        ConsiderRotatingPanel(self.autoWelcomeDrawer)
        ConsiderRotatingPanel(self.auditExclusionsDrawer)
        for panel in pairs(self._rotatingPopupOrder) do
            ConsiderRotatingPanel(panel)
        end

        local highestBase = tonumber(self._nextPopupDrawLevel) or (MIN_SAFE_BASE - step)
        if highestBase < (MIN_SAFE_BASE - step) then
            highestBase = MIN_SAFE_BASE - step
        end
        for _, entry in ipairs(visibleOthers) do
            if entry.lvl >= MIN_SAFE_BASE and entry.lvl <= MAX_ROTATING_BASE and entry.lvl > highestBase then
                highestBase = entry.lvl
            end
        end

        local nextLvl = highestBase + step
        if nextLvl > MAX_ROTATING_BASE then
            if #visibleOthers > 0 then
                table.sort(visibleOthers, function(a, b)
                    if a.lvl ~= b.lvl then return a.lvl < b.lvl end
                    if a.order ~= b.order then return a.order < b.order end
                    return a.idx < b.idx
                end)
                local totalSlots = math.max(1, math.floor((MAX_ROTATING_BASE - MIN_SAFE_BASE) / step) + 1)
                local maxOtherSlots = math.max(0, totalSlots - 1)
                if maxOtherSlots > 0 then
                    local dropOffset = math.max(0, #visibleOthers - maxOtherSlots)
                    for i, entry in ipairs(visibleOthers) do
                        local slotIdx = math.max(1, i - dropOffset)
                        local slotLvl = MIN_SAFE_BASE + (slotIdx - 1) * step
                        local pTier = (entry.ctrl.GetDrawTier and entry.ctrl:GetDrawTier()) or tier
                        ApplyPopupTreePreOrder(entry.ctrl, pTier, slotLvl, step)
                        self._popupBaseLevels[entry.ctrl] = slotLvl
                    end
                    nextLvl = MIN_SAFE_BASE + math.min(#visibleOthers, maxOtherSlots) * step
                else
                    nextLvl = MIN_SAFE_BASE
                end
            else
                nextLvl = MIN_SAFE_BASE
            end
        end

        self._rotatingTouchSeq = (self._rotatingTouchSeq or 0) + 1
        self._rotatingPopupOrder[rootCtrl] = self._rotatingTouchSeq
        self._nextPopupDrawLevel = nextLvl
        baseLevel = nextLvl
    else
        self._rotatingPopupOrder[rootCtrl] = nil
    end

    ApplyPopupTreePreOrder(rootCtrl, tier, baseLevel, step)
    self._popupBaseLevels[rootCtrl] = baseLevel

    if CT_TOPLEVELCONTROL ~= nil and rootCtrl.GetType and rootCtrl:GetType() == CT_TOPLEVELCONTROL and rootCtrl.BringWindowToTop then
        if not self:IsHigherPopupOpen(baseLevel, rootCtrl) then
            rootCtrl:BringWindowToTop()
        end
    end
end

local function EnsureEscCloseHook()
    if FR._escHookRegistered then return end
    if ZO_PreHook and ZO_SceneManager_ToggleGameMenuBinding then
        FR._escHookRegistered = true
        ZO_PreHook("ZO_SceneManager_ToggleGameMenuBinding", function()
            if FR.confirmModal and not FR.confirmModal:IsHidden() then
                FR.confirmModal:SetHidden(true)
                if FR.confirmModal.onCancel then FR.confirmModal.onCancel() end
                return true
            end
            if FR.bidTemplatesModal and not FR.bidTemplatesModal:IsHidden() then
                FR.bidTemplatesModal:SetHidden(true)
                return true
            end
            if FR.bidImportModal and not FR.bidImportModal:IsHidden() then
                FR.bidImportModal:SetHidden(true)
                return true
            end
            if FR.navExportModal and not FR.navExportModal:IsHidden() then
                FR.navExportModal:SetHidden(true)
                return true
            end
            if FR.motdPushModal and not FR.motdPushModal:IsHidden() then
                FR.motdPushModal:SetHidden(true)
                return true
            end
            if FR.raffleMailWindow and not FR.raffleMailWindow:IsHidden() then
                local isDockedOnMail = SCENE_MANAGER and SCENE_MANAGER.IsShowing and SCENE_MANAGER:IsShowing("mailSend")
                if not isDockedOnMail then
                    FR.raffleMailWindow:SetHidden(true)
                    return true
                end
                -- When docked on MAIL_SEND_SCENE, let ESC close ESO's Mail scene cleanly in one tap
            end
            if FR.bumperWindow and not FR.bumperWindow:IsHidden() then
                if FR.isBumping and ZO_Dialogs_IsShowing and ZO_Dialogs_IsShowing("FISSAL_TTC_BUMP_LOCK_DIALOG") then
                    return true
                end
                FR._bumperManualPreview = false
                FR._bumperDismissedThisVisit = true
                if (FR.isBumping or FR.isWaitingForLibHistoireReload) and FR.CancelBump then
                    FR:CancelBump("closed by ESC")
                end
                if FR.bumperFragment and FR.bumperFragment.Refresh then
                    FR.bumperFragment:Refresh()
                end
                FR.bumperWindow:SetHidden(true)
                return true
            end
            if FR.consoleWindow and not FR.consoleWindow:IsHidden() then
                if FR.rankConfigDrawer and not FR.rankConfigDrawer:IsHidden() then
                    if FR.CloseRankConfigDrawer then FR:CloseRankConfigDrawer() end
                    return true
                end
                if FR.autoWelcomeDrawer and not FR.autoWelcomeDrawer:IsHidden() then
                    if FR.CloseAutoWelcomeDrawer then FR:CloseAutoWelcomeDrawer() end
                    return true
                end
                if FR.auditExclusionsDrawer and not FR.auditExclusionsDrawer:IsHidden() then
                    if FR.CloseAuditExclusionsDrawer then FR:CloseAuditExclusionsDrawer() end
                    return true
                end
                if FR.auditBatchProgressPanel and not FR.auditBatchProgressPanel:IsHidden() then
                    if not FR.isAuditBatchRunning then
                        if FR.SetAuditBatchPanelVisible then
                            FR:SetAuditBatchPanelVisible(false)
                        else
                            FR.auditBatchProgressPanel:SetHidden(true)
                        end
                        return true
                    end
                    -- Active kick batch running: do not abort on ESC; let Console close cleanly while batch continues
                end
                FR:ToggleConsole(false)
                return true
            end
            return false
        end)
    end
end

function FR:EnsureEscCloseHook()
    EnsureEscCloseHook()
end

function FR:ShowConfirmModal(opts)
    opts = opts or {}
    local wm = WINDOW_MANAGER

    if not self.confirmModal then
        local modal = wm:CreateTopLevelWindow("FissalRelay_ConfirmModal")
        modal:SetDimensions(500, 270)
        modal:SetAnchor(CENTER, GuiRoot, CENTER, 0, -20)
        modal:SetMouseEnabled(true)
        modal:SetMovable(true)
        modal:SetClampedToScreen(true)
        modal:SetHidden(true)
        EnsureEscCloseHook()

        local bg = wm:CreateControl("$(parent)_Bg", modal, CT_BACKDROP)
        bg:SetAnchorFill()
        bg:SetCenterColor(0.03, 0.03, 0.05, 0.98)
        bg:SetEdgeColor(0.88, 0.62, 0.15, 1.0)
        bg:SetEdgeTexture("", 8, 2, 0)

        local munge = wm:CreateControl("$(parent)_Munge", modal, CT_TEXTURE)
        munge:SetAnchorFill()
        munge:SetTexture("EsoUI/Art/Performance/StatusMeterMunge.dds")
        munge:SetAlpha(0.55)

        local hdrBar = wm:CreateControl("$(parent)_HeaderBar", modal, CT_BACKDROP)
        hdrBar:SetAnchor(TOPLEFT, modal, TOPLEFT, 4, 4)
        hdrBar:SetAnchor(TOPRIGHT, modal, TOPRIGHT, -4, 4)
        hdrBar:SetHeight(34)
        hdrBar:SetCenterColor(0.10, 0.08, 0.03, 0.96)
        hdrBar:SetEdgeColor(0.65, 0.45, 0.12, 0.70)
        hdrBar:SetEdgeTexture("", 1, 1, 0)
        modal.hdrBar = hdrBar

        local icon = wm:CreateControl("$(parent)_Icon", hdrBar, CT_TEXTURE)
        icon:SetAnchor(LEFT, hdrBar, LEFT, 10, 0)
        icon:SetDimensions(20, 20)
        icon:SetTexture("EsoUI/Art/Miscellaneous/eso_icon_warning.dds")

        local titleLbl = wm:CreateControl("$(parent)_Title", hdrBar, CT_LABEL)
        titleLbl:SetAnchor(LEFT, icon, RIGHT, 8, 0)
        titleLbl:SetAnchor(RIGHT, hdrBar, RIGHT, -36, 0)
        titleLbl:SetFont("ZoFontGameBold")
        titleLbl:SetMaxLineCount(1)
        titleLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
        titleLbl:SetText(ColorText("CONFIRM OPERATION", "FFCC00"))
        modal.titleLbl = titleLbl

        local closeBtn = wm:CreateControl("$(parent)_Close", hdrBar, CT_BUTTON)
        closeBtn:SetAnchor(RIGHT, hdrBar, RIGHT, -8, 0)
        closeBtn:SetDimensions(22, 22)
        closeBtn:SetFont("ZoFontGameBold")
        closeBtn:SetText("X")
        self:StyleTactileButton(closeBtn, {
            normalBg = { 0.14, 0.05, 0.05, 0.90 },
            hoverBg = { 0.28, 0.08, 0.08, 0.98 },
            normalEdge = { 0.60, 0.20, 0.20, 0.80 },
            hoverEdge = { 1.0, 0.35, 0.35, 1.0 },
            normalTextColor = { 0.9, 0.6, 0.6, 1 },
            hoverTextColor = { 1, 1, 1, 1 },
        })
        closeBtn:SetHandler("OnClicked", function()
            modal:SetHidden(true)
            if modal.onCancel then modal.onCancel() end
        end)

        local bodyCard = wm:CreateControl("$(parent)_BodyCard", modal, CT_BACKDROP)
        bodyCard:SetAnchor(TOPLEFT, modal, TOPLEFT, 14, 48)
        bodyCard:SetAnchor(BOTTOMRIGHT, modal, BOTTOMRIGHT, -14, -54)
        bodyCard:SetCenterColor(0.06, 0.06, 0.09, 0.95)
        bodyCard:SetEdgeColor(0.35, 0.28, 0.16, 0.80)
        bodyCard:SetEdgeTexture("", 1, 1, 0)

        local bodyLbl = wm:CreateControl("$(parent)_BodyLbl", bodyCard, CT_LABEL)
        bodyLbl:SetAnchor(TOPLEFT, bodyCard, TOPLEFT, 12, 10)
        bodyLbl:SetAnchor(BOTTOMRIGHT, bodyCard, BOTTOMRIGHT, -12, -10)
        bodyLbl:SetFont("ZoFontGame")
        bodyLbl:SetText("")
        modal.bodyLbl = bodyLbl

        local cancelBtn = wm:CreateControl("$(parent)_CancelBtn", modal, CT_BUTTON)
        cancelBtn:SetAnchor(BOTTOMRIGHT, modal, BOTTOMRIGHT, -14, -12)
        cancelBtn:SetDimensions(120, 30)
        cancelBtn:SetFont("ZoFontGameBold")
        cancelBtn:SetText("Cancel")
        self:StyleTactileButton(cancelBtn, {
            normalBg = { 0.10, 0.10, 0.14, 0.92 },
            hoverBg = { 0.18, 0.18, 0.24, 0.98 },
            normalEdge = { 0.45, 0.45, 0.55, 0.85 },
            hoverEdge = { 0.80, 0.80, 0.90, 1.0 },
            normalTextColor = { 0.85, 0.85, 0.85, 1 },
            hoverTextColor = { 1, 1, 1, 1 },
        })
        cancelBtn:SetHandler("OnClicked", function()
            modal:SetHidden(true)
            if modal.onCancel then modal.onCancel() end
        end)
        modal.cancelBtn = cancelBtn

        local confirmBtn = wm:CreateControl("$(parent)_ConfirmBtn", modal, CT_BUTTON)
        confirmBtn:SetAnchor(RIGHT, cancelBtn, LEFT, -12, 0)
        confirmBtn:SetDimensions(164, 30)
        confirmBtn:SetFont("ZoFontGameBold")
        confirmBtn:SetText("Confirm")
        self:StyleTactileButton(confirmBtn, {
            normalBg = { 0.04, 0.16, 0.12, 0.95 },
            hoverBg = { 0.06, 0.24, 0.18, 1.0 },
            normalEdge = { 0, 0.85, 0.65, 0.90 },
            hoverEdge = { 0.2, 1.0, 0.85, 1.0 },
            normalTextColor = { 0.35, 0.95, 0.65, 1 },
            hoverTextColor = { 1, 1, 1, 1 },
        })
        confirmBtn:SetHandler("OnClicked", function()
            modal:SetHidden(true)
            if modal.onConfirm then modal.onConfirm() end
        end)
        modal.confirmBtn = confirmBtn

        self.confirmModal = modal
    end

    local modal = self.confirmModal
    local titleColorHex = "FFCC00"
    if type(opts.titleColor) == "string" and opts.titleColor ~= "" then
        titleColorHex = opts.titleColor
    elseif type(opts.titleColor) == "table" then
        local function ClampChan(v, fallback)
            local n = tonumber(v)
            if not n or n ~= n or n == math.huge or n == -math.huge then
                n = fallback
            end
            return math.max(0, math.min(255, math.floor(n * 255 + 0.5)))
        end
        local r = ClampChan(opts.titleColor[1], 1)
        local g = ClampChan(opts.titleColor[2], 0.8)
        local b = ClampChan(opts.titleColor[3], 0)
        titleColorHex = string.format("%02X%02X%02X", r, g, b)
    end
    modal.titleLbl:SetText(ColorText(opts.title or "CONFIRM OPERATION", titleColorHex))
    local fullBody = opts.body or ""
    if opts.subtitle and opts.subtitle ~= "" then
        fullBody = ColorText(opts.subtitle, "00FFCC") .. "\n\n" .. fullBody
    end
    if opts.warning and opts.warning ~= "" then
        fullBody = fullBody .. "\n\n" .. ColorText(opts.warning, "FFAA00")
    end
    modal.bodyLbl:SetText(fullBody)
    modal.confirmBtn:SetText(opts.confirmText or opts.confirmLabel or "Confirm")
    modal.cancelBtn:SetText(opts.cancelText or "Cancel")
    modal.onConfirm = opts.onConfirm
    modal.onCancel = opts.onCancel

    if opts.danger then
        self:UpdateTactileTheme(modal.confirmBtn, {
            normalBg = { 0.20, 0.05, 0.05, 0.95 },
            hoverBg = { 0.32, 0.08, 0.08, 1.0 },
            normalEdge = { 0.90, 0.25, 0.25, 0.95 },
            hoverEdge = { 1.0, 0.45, 0.45, 1.0 },
            normalTextColor = { 1, 0.55, 0.55, 1 },
            hoverTextColor = { 1, 1, 1, 1 },
        })
    else
        self:UpdateTactileTheme(modal.confirmBtn, {
            normalBg = { 0.04, 0.16, 0.12, 0.95 },
            hoverBg = { 0.06, 0.24, 0.18, 1.0 },
            normalEdge = { 0, 0.85, 0.65, 0.90 },
            hoverEdge = { 0.2, 1.0, 0.85, 1.0 },
            normalTextColor = { 0.35, 0.95, 0.65, 1 },
            hoverTextColor = { 1, 1, 1, 1 },
        })
    end

    modal:SetHidden(false)
    -- Always stack confirm modal above secondary drawers/modals (rotating 1000..4000, bidCopilotBanner=5000,
    -- welcomeDispatchBar=6000, bumperWindow=7000, raffleMailWindow=8000, motdPushModal=9000,
    -- navExportModal=10000, bidImportModal=11000, bidTemplatesModal=12000), while remaining on DL_CONTROLS
    -- strictly beneath DL_TEXT and InformationTooltip (DL_OVERLAY).
    self:ApplyPopupDrawOrder(modal, DT_HIGH, self.POPUP_DRAW_LEVELS.confirmModal)
end

--[[ =========================================================================
     TACTILE BUTTON & TOOLTIP FACTORY
========================================================================= ]]--

function FR:StyleTactileButton(btn, opts)
    if not btn then return end
    opts = opts or {}
    local wm = WINDOW_MANAGER
    local normalBg = opts.normalBg or { 0.08, 0.08, 0.12, 0.90 }
    local hoverBg = opts.hoverBg or { 0.14, 0.14, 0.20, 0.95 }
    local normalEdge = opts.normalEdge or { 0.50, 0.38, 0.15, 0.80 }
    local hoverEdge = opts.hoverEdge or { 0.90, 0.70, 0.20, 1.00 }
    local normalText = opts.normalTextColor or { 0.85, 0.85, 0.85, 1 }
    local hoverText = opts.hoverTextColor or { 1, 1, 1, 1 }

    local bg = btn.bg or btn:GetNamedChild("_Bg") or btn:GetNamedChild("Bg")
    if not bg then
        bg = wm:CreateControl("$(parent)_Bg", btn, CT_BACKDROP)
        bg:SetAnchorFill()
        bg:SetEdgeTexture("", 1, 1, 0)
    end
    bg:SetCenterColor(unpack(normalBg))
    bg:SetEdgeColor(unpack(normalEdge))
    if btn.GetDrawTier and bg.SetDrawTier then
        bg:SetDrawTier(btn:GetDrawTier() or DT_LOW)
    end
    btn.bg = bg

    btn:SetNormalFontColor(unpack(normalText))
    btn:SetMouseOverFontColor(unpack(hoverText))

    btn:SetHandler("OnMouseEnter", function(control)
        local theme = control.tactileTheme
        local curHoverBg = (theme and theme.hoverBg) or hoverBg
        local curHoverEdge = (theme and theme.hoverEdge) or hoverEdge
        if not btn.isCustomActive then
            bg:SetCenterColor(unpack(curHoverBg))
            bg:SetEdgeColor(unpack(curHoverEdge))
        end
        local titleVal = (theme and theme.tipTitle) or (type(opts.tooltipTitle) == "function" and opts.tooltipTitle(control) or opts.tooltipTitle)
        local textVal = (theme and theme.tipText) or (type(opts.tooltipText) == "function" and opts.tooltipText(control) or opts.tooltipText)
        if titleVal or textVal then
            InitializeTooltip(InformationTooltip, control, TOP, 0, -4)
            local tip = ""
            if titleVal and titleVal ~= "" then
                tip = string.format("|cFF9900%s|r\n", titleVal)
            end
            if textVal and textVal ~= "" then
                tip = tip .. string.format("|cCCCCCC%s|r", textVal)
            end
            SetTooltipText(InformationTooltip, tip)
        end
        if opts.onMouseEnter then opts.onMouseEnter(control) end
    end)

    btn:SetHandler("OnMouseExit", function(control)
        local theme = control.tactileTheme
        local curNormalBg = (theme and theme.normalBg) or normalBg
        local curNormalEdge = (theme and theme.normalEdge) or normalEdge
        if not btn.isCustomActive then
            bg:SetCenterColor(unpack(curNormalBg))
            bg:SetEdgeColor(unpack(curNormalEdge))
        end
        if opts.tooltipTitle or opts.tooltipText or (theme and (theme.tipTitle or theme.tipText)) then
            ClearTooltip(InformationTooltip)
        end
        if opts.onMouseExit then opts.onMouseExit(control) end
    end)

    return bg
end

function FR:UpdateTactileTheme(btn, theme)
    if not btn or not theme then return end
    btn.tactileTheme = theme
    if btn.bg then
        if theme.normalBg then btn.bg:SetCenterColor(unpack(theme.normalBg)) end
        if theme.normalEdge then btn.bg:SetEdgeColor(unpack(theme.normalEdge)) end
    end
    if theme.normalTextColor then btn:SetNormalFontColor(unpack(theme.normalTextColor)) end
    if theme.hoverTextColor then btn:SetMouseOverFontColor(unpack(theme.hoverTextColor)) end
end

--[[ =========================================================================
     POOLED VIRTUAL SCROLL LIST & BURNISHED BRASS SCROLLBAR FACTORY
========================================================================= ]]--

function FR:CreateBrassScrollList(name, parent, rowHeight, initRowFn, bindRowFn)
    local wm = WINDOW_MANAGER
    rowHeight = tonumber(rowHeight) or 30

    local list = wm:CreateControlFromVirtual(name, parent, "ZO_ScrollList")
    if not list.dataTypes and ZO_ScrollList_Initialize then
        ZO_ScrollList_Initialize(list)
    end
    if ZO_ScrollList_SetUseFadeGradient then
        ZO_ScrollList_SetUseFadeGradient(list, false)
    end

    ZO_ScrollList_AddDataType(list, 1, "FissalRelay_ScrollRowTemplate", rowHeight, function(control, wrapper)
        if not control._frInit then
            control:SetHeight(rowHeight)
            local rowBg = wm:CreateControl("$(parent)_RowBg", control, CT_BACKDROP)
            rowBg:SetAnchorFill()
            rowBg:SetCenterColor(0.05, 0.05, 0.07, 0.72)
            rowBg:SetEdgeColor(0.22, 0.18, 0.12, 0.42)
            rowBg:SetEdgeTexture("", 8, 1, 0)
            control.rowBg = rowBg

            if initRowFn then
                initRowFn(control)
            end
            control._frInit = true
        end

        local idx = (wrapper and wrapper.index) or 1
        local item = wrapper and wrapper.item or wrapper
        if control.rowBg then
            if idx % 2 == 0 then
                control.rowBg:SetCenterColor(0.065, 0.062, 0.085, 0.78)
            else
                control.rowBg:SetCenterColor(0.045, 0.045, 0.065, 0.70)
            end
        end

        if bindRowFn then
            bindRowFn(control, item, idx)
        end
    end)

    -- Style ESO scrollbar in warm Dwemer burnished brass
    local sb = list.scrollbar or list:GetNamedChild("ScrollBar")
    if sb then
        local trackBg = wm:CreateControl("$(parent)_BrassTrack", sb, CT_BACKDROP)
        trackBg:SetAnchor(TOPLEFT, sb, TOPLEFT, 1, 14)
        trackBg:SetAnchor(BOTTOMRIGHT, sb, BOTTOMRIGHT, -1, -14)
        trackBg:SetCenterColor(0.05, 0.04, 0.02, 0.88)
        trackBg:SetEdgeColor(0.58, 0.40, 0.12, 0.65)
        trackBg:SetEdgeTexture("", 1, 1, 0)
        trackBg:SetDrawLayer(DL_BACKGROUND)
        list._brassTrack = trackBg

        if sb.GetThumbTextureControl then
            local thumb = sb:GetThumbTextureControl()
            if thumb and thumb.SetColor then
                thumb:SetColor(0.92, 0.68, 0.22, 0.96)
            end
        end
        local thumbMunge = sb:GetNamedChild("ThumbMunge")
        if thumbMunge and thumbMunge.SetColor then
            thumbMunge:SetColor(1.0, 0.82, 0.35, 0.40)
        end
    end

    list:SetHandler("OnEffectivelyShown", function(ctrl)
        if ZO_ScrollList_UpdateScroll then
            ZO_ScrollList_UpdateScroll(ctrl)
        end
        if ZO_ScrollList_RefreshVisible then
            ZO_ScrollList_RefreshVisible(ctrl)
        end
    end)

    return list
end

function FR:CommitBrassScrollList(list, items, keepScrollPos)
    if not list or not ZO_ScrollList_GetDataList then return end
    local sb = list.scrollbar or list:GetNamedChild("ScrollBar")
    local prevOffset = nil
    if keepScrollPos and sb and sb.GetValue then
        prevOffset = sb:GetValue()
    end

    ZO_ScrollList_Clear(list)
    local scrollData = ZO_ScrollList_GetDataList(list)
    if items then
        for i = 1, #items do
            scrollData[i] = ZO_ScrollList_CreateDataEntry(1, {
                item = items[i],
                index = i,
            })
        end
    end
    ZO_ScrollList_Commit(list)

    if prevOffset and prevOffset > 0 and sb and sb.GetMinMax and sb.SetValue then
        local _, maxVal = sb:GetMinMax()
        if maxVal and maxVal > 0 then
            sb:SetValue(math.min(prevOffset, maxVal))
        end
    end
end

--[[ =========================================================================
     CONSOLE INITIALIZATION & FRAME
========================================================================= ]]--

function FR:EnsureConsoleState()
    if not self.savedVars then return end
    if not self.savedVars.settings then self.savedVars.settings = {} end
    if not self.savedVars.settings.consolePos then
        self.savedVars.settings.consolePos = { x = 0, y = 0 }
    end
end

function FR:CreateConsoleUI()
    if self.consoleWindow then return end
    self:EnsureConsoleState()

    local wm = WINDOW_MANAGER

    -- 1. Main TopLevelWindow (Draggable, movable, clamped to screen, DT_MEDIUM so DT_HIGH popups never fall behind)
    local console = wm:CreateTopLevelWindow("FissalRelay_Console")
    console:SetDimensions(CONSOLE_WIDTH, CONSOLE_HEIGHT)
    console:SetDrawTier(DT_MEDIUM)
    console:SetDrawLayer(DL_CONTROLS)
    console:SetDrawLevel(10)
    console:SetClampedToScreen(true)
    console:SetMouseEnabled(true)
    console:SetMovable(true)
    console:SetHidden(true)

    -- Position restoration
    local pos = self.savedVars.settings.consolePos
    console:ClearAnchors()
    if pos and pos.x and pos.y and (pos.x ~= 0 or pos.y ~= 0) then
        console:SetAnchor(TOPLEFT, GuiRoot, TOPLEFT, pos.x, pos.y)
    else
        console:SetAnchor(CENTER, GuiRoot, CENTER, 0, -10)
    end

    console:SetHandler("OnMoveStop", function(control)
        self.savedVars.settings.consolePos = {
            x = control:GetLeft(),
            y = control:GetTop(),
        }
    end)

    EnsureEscCloseHook()

    -- Auto-hide FissalRelay_Console whenever ESO opens a full-screen / conflicting native scene
    if not self._consoleSceneHooksRegistered and SCENE_MANAGER and SCENE_MANAGER.GetScene then
        self._consoleSceneHooksRegistered = true
        local hideOnScenes = {
            "worldMap",
            "gamepad_worldMap",
            "inventory",
            "mailSend",
            "mailInbox",
            "tradinghouse",
            "gameMenuInGame",
            "loreReaderInteraction",
            "cutscene",
        }
        for _, sceneName in ipairs(hideOnScenes) do
            local sc = SCENE_MANAGER:GetScene(sceneName)
            if sc and sc.RegisterCallback then
                sc:RegisterCallback("StateChange", function(_, newState)
                    if (newState == SCENE_SHOWING or newState == SCENE_SHOWN)
                        and self.consoleWindow and not self.consoleWindow:IsHidden()
                    then
                        self:ToggleConsole(false)
                    end
                end)
            end
        end
    end

    -- 2. Midnight Obsidian Backdrop with Burnished Brass Edge
    local backdrop = wm:CreateControl("$(parent)_Backdrop", console, CT_BACKDROP)
    backdrop:SetAnchorFill()
    backdrop:SetCenterColor(0.04, 0.04, 0.06, 0.96)
    backdrop:SetEdgeColor(0.75, 0.50, 0.10, 0.95)
    backdrop:SetEdgeTexture("", 8, 1, 0)

    -- 3. StatusMeter Munge Texture
    local munge = wm:CreateControl("$(parent)_Munge", console, CT_TEXTURE)
    munge:SetAnchorFill()
    munge:SetTexture("EsoUI/Art/Performance/StatusMeterMunge.dds")
    munge:SetAlpha(0.65)

    -- 4. Header Bar: Clockwork Guild Emblem
    local icon = wm:CreateControl("$(parent)_Icon", console, CT_TEXTURE)
    icon:SetAnchor(TOPLEFT, console, TOPLEFT, 14, 12)
    icon:SetDimensions(22, 22)
    icon:SetTexture("EsoUI/Art/MainMenu/menuBar_guilds_up.dds")

    -- 5. Close Button [x]
    local closeBtn = wm:CreateControl("$(parent)_Close", console, CT_BUTTON)
    closeBtn:SetAnchor(TOPRIGHT, console, TOPRIGHT, -12, 12)
    closeBtn:SetDimensions(20, 20)
    closeBtn:SetFont("ZoFontGameBold")
    closeBtn:SetNormalFontColor(0.7, 0.7, 0.7, 1)
    closeBtn:SetMouseOverFontColor(1, 0.3, 0.3, 1)
    closeBtn:SetText("x")
    closeBtn:SetHandler("OnClicked", function()
        self:ToggleConsole(false)
    end)

    -- 6. Title & Version (Centered vertically between icon and close button)
    local title = wm:CreateControl("$(parent)_Title", console, CT_LABEL)
    title:SetAnchor(LEFT, icon, RIGHT, 8, 0)
    title:SetAnchor(RIGHT, closeBtn, LEFT, -8, 0)
    title:SetHeight(22)
    title:SetMaxLineCount(1)
    title:SetVerticalAlignment(TEXT_ALIGN_CENTER)
    title:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    title:SetFont("ZoFontGameBold")
    title:SetText(string.format("|cFF9900FISSAL RELAY PRIME|r  |c00FFCCCOMMAND CONSOLE|r  |c888888v%s|r", self.version or "2.0.0"))

    -- 7. Top Divider Line
    local topDiv = wm:CreateControl("$(parent)_DivTop", console, CT_TEXTURE)
    topDiv:SetAnchor(TOPLEFT, console, TOPLEFT, 10, 42)
    topDiv:SetAnchor(TOPRIGHT, console, TOPRIGHT, -10, 42)
    topDiv:SetHeight(1)
    topDiv:SetColor(0.8, 0.5, 0.1, 0.4)

    -- 8. Guild Switcher Tabs (Row 1 under title: [* All Redfur] + Guilds 1..5, 8px spacing)
    self.guildButtons = {}
    local guildGap = 8
    local allBtnWidth = 128
    local defaultSlot = math.floor((CONSOLE_WIDTH - 24 - (allBtnWidth + guildGap) + guildGap) / 5)

    local allBtn = wm:CreateControl("$(parent)_GuildTab_All", console, CT_BUTTON)
    allBtn:SetAnchor(TOPLEFT, console, TOPLEFT, 12, 48)
    allBtn:SetDimensions(allBtnWidth, 24)
    allBtn:SetFont("ZoFontGameBold")
    allBtn:SetText("* All Redfur")
    self:StyleTactileButton(allBtn, {
        normalBg = { 0.10, 0.05, 0.05, 0.90 },
        hoverBg = { 0.22, 0.10, 0.06, 0.98 },
        normalEdge = { 0.65, 0.35, 0.15, 0.80 },
        hoverEdge = { 1.00, 0.75, 0.20, 1.0 },
        normalTextColor = { 0.95, 0.78, 0.35, 1 },
        hoverTextColor = { 1, 0.95, 0.55, 1 },
        tooltipTitle = "* All Redfur Guilds (Fleet Mode)",
        tooltipText = "Fleet Mode for Overview & Auto-Ranks: evaluates each Redfur guild (Post, Dealers, Caravan) using its OWN saved per-guild Rank Dues & Welcome settings.\nSingle-guild tabs (MotD Studio, Auditor) always edit one guild at a time.",
    })
    allBtn:SetHandler("OnClicked", function()
        self:SelectConsoleGuild(0)
    end)
    self.guildButtons[0] = allBtn

    for i = 1, 5 do
        local gBtn = wm:CreateControl("$(parent)_GuildTab_" .. i, console, CT_BUTTON)
        gBtn:SetAnchor(TOPLEFT, console, TOPLEFT, 12 + allBtnWidth + guildGap + (i - 1) * defaultSlot, 48)
        gBtn:SetDimensions(defaultSlot - guildGap, 24)
        gBtn:SetFont("ZoFontGameSmall")
        self:StyleTactileButton(gBtn, {
            normalBg = { 0.05, 0.05, 0.07, 0.85 },
            hoverBg = { 0.14, 0.12, 0.08, 0.95 },
            normalEdge = { 0.35, 0.28, 0.18, 0.65 },
            hoverEdge = { 0.90, 0.70, 0.20, 1.0 },
            normalTextColor = { 0.7, 0.7, 0.7, 1 },
            hoverTextColor = { 1, 0.9, 0.4, 1 },
            tooltipTitle = "Guild Switcher",
            tooltipText = "Switch active administrative context to this guild.",
        })
        gBtn:SetHandler("OnClicked", function()
            self:SelectConsoleGuild(i)
        end)
        self.guildButtons[i] = gBtn
    end

    -- 9. Navigation Tab Bar (Row 2: Overview, MotD Studio, Auditor, Kiosk Recon, TTC, Auto-Ranks, 8px spacing)
    local navNames = {
        { id = 1, label = "Overview", desc = "Live guild telemetry, roster count, trader kiosk status, and LibHistoire pipeline health." },
        { id = 2, label = "MotD Studio", desc = "Compose, preview, and broadcast Guild Message of the Day with dynamic live tokens." },
        { id = 3, label = "Auditor", desc = "Inactivity and dues auditor to flag inactive members, check bank history, and send check-in mail." },
        { id = 4, label = "Kiosk Recon", desc = "Kiosk bids ledger and ground reconnaissance vault tracking trader hires and field observations." },
        { id = 5, label = "TTC Bumper", desc = "Scan and refresh your guild store listings on TamrielTradeCentre.com." },
        { id = 6, label = "Auto-Ranks", desc = "Automate member promotions and demotions based on sales or donations with full preview and safety guards." },
    }

    self.navButtons = {}
    local navGap = 8
    local navSlot = math.floor((CONSOLE_WIDTH - 24 + navGap) / #navNames)

    for idx, nav in ipairs(navNames) do
        local nBtn = wm:CreateControl("$(parent)_NavTab_" .. nav.id, console, CT_BUTTON)
        nBtn:SetAnchor(TOPLEFT, console, TOPLEFT, 12 + (idx - 1) * navSlot, 78)
        nBtn:SetDimensions(navSlot - navGap, 26)
        nBtn:SetFont("ZoFontGameBold")
        nBtn:SetText(nav.label)
        self:StyleTactileButton(nBtn, {
            normalBg = { 0.06, 0.06, 0.09, 0.85 },
            hoverBg = { 0.08, 0.16, 0.18, 0.95 },
            normalEdge = { 0.25, 0.25, 0.30, 0.60 },
            hoverEdge = { 0, 0.90, 0.80, 1.0 },
            normalTextColor = { 0.7, 0.7, 0.7, 1 },
            hoverTextColor = { 0, 1, 0.9, 1 },
            tooltipTitle = nav.label,
            tooltipText = nav.desc,
        })
        nBtn:SetHandler("OnClicked", function()
            self:SelectConsoleTab(nav.id)
        end)
        self.navButtons[nav.id] = nBtn
    end

    -- 10. Nav Divider
    local navDiv = wm:CreateControl("$(parent)_DivNav", console, CT_TEXTURE)
    navDiv:SetAnchor(TOPLEFT, console, TOPLEFT, 10, 110)
    navDiv:SetAnchor(TOPRIGHT, console, TOPRIGHT, -10, 110)
    navDiv:SetHeight(1)
    navDiv:SetColor(0.8, 0.5, 0.1, 0.4)

    -- 11. Central Tab Content Container
    local content = wm:CreateControl("$(parent)_Content", console, CT_CONTROL)
    content:SetAnchor(TOPLEFT, console, TOPLEFT, 12, 116)
    content:SetAnchor(BOTTOMRIGHT, console, BOTTOMRIGHT, -12, -36)
    self.consoleContent = content

    -- 12. Bottom Divider Line
    local botDiv = wm:CreateControl("$(parent)_DivBot", console, CT_TEXTURE)
    botDiv:SetAnchor(BOTTOMLEFT, console, BOTTOMLEFT, 10, -34)
    botDiv:SetAnchor(BOTTOMRIGHT, console, BOTTOMRIGHT, -10, -34)
    botDiv:SetHeight(1)
    botDiv:SetColor(0.8, 0.5, 0.1, 0.4)

    -- 14. Footer Quick Action Buttons (built before status label so statusLbl bounds cleanly against syncBtn)
    local syncBtn = wm:CreateControl("$(parent)_SyncBtn", console, CT_BUTTON)
    syncBtn:SetAnchor(BOTTOMRIGHT, console, BOTTOMRIGHT, -190, -6)
    syncBtn:SetDimensions(85, 24)
    syncBtn:SetFont("ZoFontGameSmall")
    syncBtn:SetText("Sync Now")
    self:StyleTactileButton(syncBtn, {
        normalBg = { 0.04, 0.12, 0.10, 0.90 },
        hoverBg = { 0.06, 0.18, 0.14, 0.98 },
        normalEdge = { 0, 0.70, 0.55, 0.80 },
        hoverEdge = { 0, 1.00, 0.80, 1.00 },
        normalTextColor = { 0, 1, 0.8, 1 },
        hoverTextColor = { 0.4, 1, 0.9, 1 },
        tooltipTitle = "Full Guild Synchronization",
        tooltipText = "Run comprehensive sync: LibHistoire event pump, kiosk registry scan, and member roster snapshot in one click.",
    })
    syncBtn:SetHandler("OnClicked", function()
        self:SetupProcessors()
        self:PumpLibHistoire(true)
        self:ScanOwnedKiosks()
        self:TakeRosterSnapshot()
        self:UpdateConsoleStatus()
        self.PrintChat("Relay synchronization completed across all guild channels.")
    end)

    -- 13. Footer Status Bar (bounded right-anchor before syncBtn + single-line ellipsis)
    local statusLbl = wm:CreateControl("$(parent)_StatusLbl", console, CT_LABEL)
    statusLbl:SetAnchor(BOTTOMLEFT, console, BOTTOMLEFT, 14, -10)
    statusLbl:SetAnchor(BOTTOMRIGHT, syncBtn, BOTTOMLEFT, -12, -4)
    statusLbl:SetMaxLineCount(1)
    statusLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    statusLbl:SetFont("ZoFontGameSmall")
    statusLbl:SetText("|c59E08A[ON] Connected|r | LibHistoire Aligned | Sales: 0")
    self.consoleStatusLbl = statusLbl

    local mailBtn = wm:CreateControl("$(parent)_MailBtn", console, CT_BUTTON)
    mailBtn:SetAnchor(BOTTOMRIGHT, console, BOTTOMRIGHT, -98, -6)
    mailBtn:SetDimensions(85, 24)
    mailBtn:SetFont("ZoFontGameSmall")
    mailBtn:SetText("Mail Assist")
    self:StyleTactileButton(mailBtn, {
        normalBg = { 0.12, 0.10, 0.04, 0.90 },
        hoverBg = { 0.18, 0.14, 0.06, 0.98 },
        normalEdge = { 0.75, 0.55, 0.10, 0.80 },
        hoverEdge = { 1.00, 0.85, 0.20, 1.00 },
        normalTextColor = { 1, 0.85, 0.2, 1 },
        hoverTextColor = { 1, 0.95, 0.5, 1 },
        tooltipTitle = "Open Mail Assistant",
        tooltipText = "Dock Fissal's Mail Assistant window to automate raffle payouts, inactivity warnings, and welcome letters.",
    })
    mailBtn:SetHandler("OnClicked", function()
        self:ToggleConsole(false)
        if self.ToggleRaffleMailUI then
            self:ToggleRaffleMailUI(true)
        end
    end)

    local settingsBtn = wm:CreateControl("$(parent)_SettingsBtn", console, CT_BUTTON)
    settingsBtn:SetAnchor(BOTTOMRIGHT, console, BOTTOMRIGHT, -12, -6)
    settingsBtn:SetDimensions(80, 24)
    settingsBtn:SetFont("ZoFontGameSmall")
    settingsBtn:SetText("Settings")
    self:StyleTactileButton(settingsBtn, {
        normalBg = { 0.08, 0.08, 0.10, 0.90 },
        hoverBg = { 0.14, 0.14, 0.16, 0.98 },
        normalEdge = { 0.40, 0.40, 0.45, 0.70 },
        hoverEdge = { 0.75, 0.75, 0.85, 1.00 },
        normalTextColor = { 0.8, 0.8, 0.8, 1 },
        hoverTextColor = { 1, 1, 1, 1 },
        tooltipTitle = "AddOn Settings",
        tooltipText = "Open the LibAddonMenu settings panel to configure automation thresholds, HUD positioning, and features.",
    })
    settingsBtn:SetHandler("OnClicked", function()
        self:ToggleConsole(false)
        if LibAddonMenu2 and LibAddonMenu2.OpenToPanel then
            local panel = self.settingsPanel or _G["FissalRelay_Options"]
            if panel then
                LibAddonMenu2:OpenToPanel(panel)
            end
        end
    end)

    self.consoleWindow = console

    -- Initialize Overview Tab (Tab 1)
    self:BuildOverviewTab(content)

    -- Defer other tabs build if modules are present
    if self.BuildMotDStudio then self:BuildMotDStudio(content) end
    if self.BuildAuditorUI then self:BuildAuditorUI(content) end
    if self.BuildBidsReconUI then self:BuildBidsReconUI(content) end
    if self.BuildTTCBumperTab then self:BuildTTCBumperTab(content) end
    if self.BuildAutoRanksUI then self:BuildAutoRanksUI(content) end

    self:SelectConsoleGuild(1)
    self:SelectConsoleTab(1)
    self:UpdateConsoleStatus()
end

--[[ =========================================================================
     TAB 1: GUILD OVERVIEW & TELEMETRY
========================================================================= ]]--

function FR:BuildOverviewTab(parent)
    local wm = WINDOW_MANAGER
    local panel = wm:CreateControl("FissalRelay_Console_Tab1", parent, CT_CONTROL)
    panel:SetAnchorFill()
    panel:SetHidden(false)
    self.consoleTabs[1] = panel

    -- Card 1: Guild Identity & Trader Kiosk
    local cardWidth = math.floor((CONSOLE_WIDTH - 36) / 2)
    local card1 = wm:CreateControl("$(parent)_Card1", panel, CT_BACKDROP)
    card1:SetAnchor(TOPLEFT, panel, TOPLEFT, 0, 0)
    card1:SetDimensions(cardWidth, 185)
    card1:SetCenterColor(0.06, 0.06, 0.08, 0.85)
    card1:SetEdgeColor(0.30, 0.25, 0.18, 0.70)
    card1:SetEdgeTexture("", 8, 1, 0)

    local c1Title = wm:CreateControl("$(parent)_Title", card1, CT_LABEL)
    c1Title:SetAnchor(TOPLEFT, card1, TOPLEFT, 10, 8)
    c1Title:SetFont("ZoFontGameBold")
    c1Title:SetText(ColorText("GUILD & KIOSK TELEMETRY", "FF9900"))

    local gNameLbl = wm:CreateControl("$(parent)_GuildName", card1, CT_LABEL)
    gNameLbl:SetAnchor(TOPLEFT, card1, TOPLEFT, 10, 32)
    gNameLbl:SetAnchor(TOPRIGHT, card1, TOPRIGHT, -10, 32)
    gNameLbl:SetFont("ZoFontGameMedium")
    gNameLbl:SetMaxLineCount(1)
    gNameLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    gNameLbl:SetText("Guild: --")
    self.overviewGuildNameLbl = gNameLbl

    local gMembersLbl = wm:CreateControl("$(parent)_Members", card1, CT_LABEL)
    gMembersLbl:SetAnchor(TOPLEFT, card1, TOPLEFT, 10, 56)
    gMembersLbl:SetAnchor(TOPRIGHT, card1, TOPRIGHT, -10, 56)
    gMembersLbl:SetFont("ZoFontGame")
    gMembersLbl:SetMaxLineCount(1)
    gMembersLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    gMembersLbl:SetText("Members: -- (Online: --)")
    self.overviewMembersLbl = gMembersLbl

    local gKioskLbl = wm:CreateControl("$(parent)_Kiosk", card1, CT_LABEL)
    gKioskLbl:SetAnchor(TOPLEFT, card1, TOPLEFT, 10, 80)
    gKioskLbl:SetAnchor(TOPRIGHT, card1, TOPRIGHT, -10, 80)
    gKioskLbl:SetFont("ZoFontGame")
    gKioskLbl:SetMaxLineCount(1)
    gKioskLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    gKioskLbl:SetText("Kiosk: Scanning...")
    self.overviewKioskLbl = gKioskLbl

    local gPermsLbl = wm:CreateControl("$(parent)_Perms", card1, CT_LABEL)
    gPermsLbl:SetAnchor(TOPLEFT, card1, TOPLEFT, 10, 106)
    gPermsLbl:SetAnchor(TOPRIGHT, card1, TOPRIGHT, -10, 106)
    gPermsLbl:SetFont("ZoFontGameSmall")
    gPermsLbl:SetMaxLineCount(1)
    gPermsLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    gPermsLbl:SetText("Staff Permissions: Checking...")
    self.overviewPermsLbl = gPermsLbl

    local snapBtn = wm:CreateControl("$(parent)_SnapBtn", card1, CT_BUTTON)
    snapBtn:SetAnchor(BOTTOMLEFT, card1, BOTTOMLEFT, 10, -10)
    snapBtn:SetDimensions(150, 24)
    snapBtn:SetFont("ZoFontGameSmall")
    snapBtn:SetText("Snapshot Roster")
    self:StyleTactileButton(snapBtn, {
        normalBg = { 0.04, 0.12, 0.12, 0.90 },
        hoverBg = { 0.06, 0.18, 0.18, 0.98 },
        normalEdge = { 0, 0.75, 0.65, 0.80 },
        hoverEdge = { 0, 1.0, 0.85, 1.0 },
        normalTextColor = { 0, 1, 0.8, 1 },
        hoverTextColor = { 0.4, 1, 0.9, 1 },
        tooltipTitle = "Snapshot Member Roster",
        tooltipText = function()
            local gIdx = (self.selectedGuildIndex ~= nil) and self.selectedGuildIndex or 1
            local lastSnap = 0
            if gIdx == 0 and self.GetRedfurGuilds then
                for _, g in ipairs(self:GetRedfurGuilds() or {}) do
                    local ts = (self.GetLastSnapshotTime and self:GetLastSnapshotTime(g.guildId)) or 0
                    if ts > lastSnap then lastSnap = ts end
                end
            else
                local gId = GetGuildId(gIdx > 0 and gIdx or 1)
                lastSnap = (self.GetLastSnapshotTime and self:GetLastSnapshotTime(gId)) or 0
            end
            local agoStr = "Never taken"
            if lastSnap > 0 then
                local ago = GetTimeStamp() - lastSnap
                if ago < 60 then agoStr = "just now"
                elseif ago < 3600 then agoStr = string.format("%dm ago", math.floor(ago / 60))
                elseif ago < 86400 then agoStr = string.format("%dh ago", math.floor(ago / 3600))
                else agoStr = string.format("%dd ago", math.floor(ago / 86400))
                end
            end
            return string.format("Capture an instantaneous record of all member handles, ranks, and notes across all your guilds for auditing.\n\n|c00FFCC* Last Snapshot Taken:|r %s", agoStr)
        end,
    })
    snapBtn:SetHandler("OnClicked", function()
        local count = self:TakeRosterSnapshot()
        self.PrintChat(string.format("Roster snapshot captured for %d guild(s)!", count))
        self:UpdateOverviewTab()
    end)

    local scanKioskBtn = wm:CreateControl("$(parent)_ScanKioskBtn", card1, CT_BUTTON)
    scanKioskBtn:SetAnchor(BOTTOMRIGHT, card1, BOTTOMRIGHT, -10, -10)
    scanKioskBtn:SetDimensions(150, 24)
    scanKioskBtn:SetFont("ZoFontGameSmall")
    scanKioskBtn:SetText("Scan Kiosks")
    self:StyleTactileButton(scanKioskBtn, {
        normalBg = { 0.12, 0.10, 0.04, 0.90 },
        hoverBg = { 0.18, 0.14, 0.06, 0.98 },
        normalEdge = { 0.75, 0.55, 0.10, 0.80 },
        hoverEdge = { 1.00, 0.85, 0.20, 1.00 },
        normalTextColor = { 1, 0.85, 0.2, 1 },
        hoverTextColor = { 1, 0.95, 0.5, 1 },
        tooltipTitle = "Scan Owned Kiosks",
        tooltipText = function()
            local lastScan = self.savedVars and self.savedVars.kiosksLastScanned or 0
            local agoStr = "Ready to scan"
            if lastScan > 0 then
                local ago = GetTimeStamp() - lastScan
                if ago < 60 then agoStr = "just now"
                elseif ago < 3600 then agoStr = string.format("%dm ago", math.floor(ago / 60))
                elseif ago < 86400 then agoStr = string.format("%dh ago", math.floor(ago / 3600))
                else agoStr = string.format("%dd ago", math.floor(ago / 86400))
                end
            end
            return string.format("Query Tamriel's trading kiosk registry to identify current trader locations and hired merchants.\n\n|c00FFCC* Last Registry Scan:|r %s", agoStr)
        end,
    })
    scanKioskBtn:SetHandler("OnClicked", function()
        local found = self:ScanOwnedKiosks()
        self.PrintChat(string.format("Scanned owned kiosks: %d verified.", found))
        self:UpdateOverviewTab()
    end)

    -- Card 2: LibHistoire & Relay Synchronization
    local card2 = wm:CreateControl("$(parent)_Card2", panel, CT_BACKDROP)
    card2:SetAnchor(TOPRIGHT, panel, TOPRIGHT, 0, 0)
    card2:SetDimensions(cardWidth, 185)
    card2:SetCenterColor(0.06, 0.06, 0.08, 0.85)
    card2:SetEdgeColor(0.30, 0.25, 0.18, 0.70)
    card2:SetEdgeTexture("", 8, 1, 0)

    local c2Title = wm:CreateControl("$(parent)_Title", card2, CT_LABEL)
    c2Title:SetAnchor(TOPLEFT, card2, TOPLEFT, 10, 8)
    c2Title:SetFont("ZoFontGameBold")
    c2Title:SetText(ColorText("HISTOIRE COURIER RELAY", "00FFCC"))

    local syncStateLbl = wm:CreateControl("$(parent)_SyncState", card2, CT_LABEL)
    syncStateLbl:SetAnchor(TOPLEFT, card2, TOPLEFT, 10, 32)
    syncStateLbl:SetAnchor(TOPRIGHT, card2, TOPRIGHT, -10, 32)
    syncStateLbl:SetFont("ZoFontGame")
    syncStateLbl:SetMaxLineCount(1)
    syncStateLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    syncStateLbl:SetText("Histoire Status: Checking...")
    self.overviewSyncStateLbl = syncStateLbl

    local pendingLbl = wm:CreateControl("$(parent)_Pending", card2, CT_LABEL)
    pendingLbl:SetAnchor(TOPLEFT, card2, TOPLEFT, 10, 56)
    pendingLbl:SetAnchor(TOPRIGHT, card2, TOPRIGHT, -10, 56)
    pendingLbl:SetFont("ZoFontGame")
    pendingLbl:SetMaxLineCount(1)
    pendingLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    pendingLbl:SetText("Pending Ingestion: 0 events")
    self.overviewPendingLbl = pendingLbl

    local speedLbl = wm:CreateControl("$(parent)_Speed", card2, CT_LABEL)
    speedLbl:SetAnchor(TOPLEFT, card2, TOPLEFT, 10, 80)
    speedLbl:SetAnchor(TOPRIGHT, card2, TOPRIGHT, -10, 80)
    speedLbl:SetFont("ZoFontGameSmall")
    speedLbl:SetMaxLineCount(1)
    speedLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    speedLbl:SetText("Ingestion Speed: 0 events/sec")
    self.overviewSpeedLbl = speedLbl

    local recordsLbl = wm:CreateControl("$(parent)_Records", card2, CT_LABEL)
    recordsLbl:SetAnchor(TOPLEFT, card2, TOPLEFT, 10, 106)
    recordsLbl:SetAnchor(TOPRIGHT, card2, TOPRIGHT, -10, 106)
    recordsLbl:SetFont("ZoFontGameSmall")
    recordsLbl:SetMaxLineCount(1)
    recordsLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    recordsLbl:SetText("Stored Sales: 0 | Bank Deposits: 0")
    self.overviewRecordsLbl = recordsLbl

    local fastSyncBtn = wm:CreateControl("$(parent)_FastSyncBtn", card2, CT_BUTTON)
    fastSyncBtn:SetAnchor(BOTTOMLEFT, card2, BOTTOMLEFT, 10, -10)
    fastSyncBtn:SetDimensions(124, 24)
    fastSyncBtn:SetFont("ZoFontGameSmall")
    fastSyncBtn:SetText("Fast-Sync (~2s)")
    self:StyleTactileButton(fastSyncBtn, {
        normalBg = { 0.04, 0.14, 0.08, 0.92 },
        hoverBg = { 0.07, 0.22, 0.12, 0.98 },
        normalEdge = { 0.20, 0.82, 0.42, 0.88 },
        hoverEdge = { 0.35, 1.00, 0.58, 1.00 },
        normalTextColor = { 0.35, 1, 0.58, 1 },
        hoverTextColor = { 1, 1, 1, 1 },
        tooltipTitle = "Guild History Fast-Sync Sprint (~2s/tab)",
        tooltipText = "Opens ESO's native Guild History screen with Fissal's guided checklist so you can link missing Sales & Bank channels in ~15 seconds using ZOS's 2-second manual cooldown.",
    })
    fastSyncBtn:SetHandler("OnClicked", function()
        if self.ToggleConsole then self:ToggleConsole(false) end
        if self.OpenFastSyncSprint then self:OpenFastSyncSprint() end
    end)

    local turboBtn = wm:CreateControl("$(parent)_TurboBtn", card2, CT_BUTTON)
    turboBtn:SetAnchor(LEFT, fastSyncBtn, RIGHT, 6, 0)
    turboBtn:SetDimensions(104, 24)
    turboBtn:SetFont("ZoFontGameSmall")
    turboBtn:SetText("Align Queue")
    self:StyleTactileButton(turboBtn, {
        normalBg = { 0.05, 0.10, 0.14, 0.90 },
        hoverBg = { 0.08, 0.16, 0.22, 0.98 },
        normalEdge = { 0.20, 0.70, 0.80, 0.80 },
        hoverEdge = { 0.35, 0.92, 1.00, 1.00 },
        normalTextColor = { 0.35, 0.95, 1.0, 1 },
        hoverTextColor = { 1, 1, 1, 1 },
        tooltipTitle = "Align LibHistoire Sync Queue",
        tooltipText = "Verify LibHistoire requests and prioritize Redfur guilds cleanly without resetting queued requests mid-cooldown.",
    })
    turboBtn:SetHandler("OnClicked", function()
        self:PumpLibHistoire(true)
        self:UpdateOverviewTab()
    end)

    local resetPosBtn = wm:CreateControl("$(parent)_ResetPosBtn", card2, CT_BUTTON)
    resetPosBtn:SetAnchor(BOTTOMRIGHT, card2, BOTTOMRIGHT, -10, -10)
    resetPosBtn:SetDimensions(96, 24)
    resetPosBtn:SetFont("ZoFontGameSmall")
    resetPosBtn:SetText("Align UI")
    self:StyleTactileButton(resetPosBtn, {
        normalBg = { 0.08, 0.08, 0.10, 0.90 },
        hoverBg = { 0.14, 0.14, 0.16, 0.98 },
        normalEdge = { 0.40, 0.40, 0.45, 0.70 },
        hoverEdge = { 0.75, 0.75, 0.85, 1.00 },
        normalTextColor = { 0.75, 0.75, 0.75, 1 },
        hoverTextColor = { 1, 1, 1, 1 },
        tooltipTitle = "Realign Interface Windows",
        tooltipText = "Reset all Fissal Relay window positions (Console, Unified HUD, Fast-Sync Dock, Raffle Mail, TTC Bumper, Bid Modals) back to their default screen anchors.",
    })
    resetPosBtn:SetHandler("OnClicked", function()
        if self.ResetHUDPosition then self:ResetHUDPosition() end
        if self.savedVars and self.savedVars.settings then
            self.savedVars.settings.consolePos = { x = 0, y = 0 }
            self.savedVars.settings.raffleMailPos = { x = 0, y = 0 }
            self.savedVars.settings.bumperPos = { x = 0, y = 0 }
        end
        if self.consoleWindow then
            self.consoleWindow:ClearAnchors()
            self.consoleWindow:SetAnchor(CENTER, GuiRoot, CENTER, 0, -10)
        end
        if self.raffleMailWindow then
            self.raffleMailWindow:ClearAnchors()
            if ZO_MailSend then
                self.raffleMailWindow:SetAnchor(TOPRIGHT, ZO_MailSend, TOPLEFT, -12, 0)
            else
                self.raffleMailWindow:SetAnchor(CENTER, GuiRoot, CENTER, -200, 0)
            end
        end
        if self.bumperWindow then
            self.bumperWindow:ClearAnchors()
            if ZO_TradingHouse then
                self.bumperWindow:SetAnchor(TOPRIGHT, ZO_TradingHouse, TOPLEFT, -16, 48)
            else
                self.bumperWindow:SetAnchor(TOPLEFT, GuiRoot, TOPLEFT, 24, 120)
            end
        end
        if self.bidTemplatesModal then
            self.bidTemplatesModal:ClearAnchors()
            self.bidTemplatesModal:SetAnchor(CENTER, GuiRoot, CENTER, 0, -16)
        end
        if self.bidImportModal then
            self.bidImportModal:ClearAnchors()
            self.bidImportModal:SetAnchor(CENTER, GuiRoot, CENTER, 0, -20)
        end
        if self.navExportModal then
            self.navExportModal:ClearAnchors()
            self.navExportModal:SetAnchor(CENTER, GuiRoot, CENTER, 0, -20)
        end
        if self.AnchorBidCopilotBanner then
            self:AnchorBidCopilotBanner(self._inKioskBidWindow == true)
        end
        self.PrintChat("All Fissal interface positions realigned to default.")
    end)

    -- Card 3: Live Raffle Metrics (Bottom Span)
    local card3 = wm:CreateControl("$(parent)_Card3", panel, CT_BACKDROP)
    card3:SetAnchor(TOPLEFT, card1, BOTTOMLEFT, 0, 10)
    card3:SetAnchor(BOTTOMRIGHT, panel, BOTTOMRIGHT, 0, 0)
    card3:SetCenterColor(0.06, 0.06, 0.08, 0.85)
    card3:SetEdgeColor(0.30, 0.25, 0.18, 0.70)
    card3:SetEdgeTexture("", 8, 1, 0)

    local c3Title = wm:CreateControl("$(parent)_Title", card3, CT_LABEL)
    c3Title:SetAnchor(TOPLEFT, card3, TOPLEFT, 10, 8)
    c3Title:SetFont("ZoFontGameBold")
    c3Title:SetText(ColorText("WEEKLY RAFFLE & TREASURY DISPATCH", "FFD700"))

    local potLbl = wm:CreateControl("$(parent)_Pot", card3, CT_LABEL)
    potLbl:SetAnchor(TOPLEFT, card3, TOPLEFT, 10, 36)
    potLbl:SetFont("ZoFontGameBold")
    potLbl:SetText("Pot: |cFFD7000 gold|r")
    self.overviewPotLbl = potLbl

    local tixLbl = wm:CreateControl("$(parent)_Tickets", card3, CT_LABEL)
    tixLbl:SetAnchor(LEFT, potLbl, RIGHT, 28, 0)
    tixLbl:SetFont("ZoFontGameBold")
    tixLbl:SetText("Tickets: |c00FFCC0|r")
    self.overviewTixLbl = tixLbl

    local entLbl = wm:CreateControl("$(parent)_Entrants", card3, CT_LABEL)
    entLbl:SetAnchor(LEFT, tixLbl, RIGHT, 28, 0)
    entLbl:SetFont("ZoFontGameBold")
    entLbl:SetText("Entrants: |cFFFFFF0 members|r")
    self.overviewEntLbl = entLbl

    local myTicketsLbl = wm:CreateControl("$(parent)_MyTickets", card3, CT_LABEL)
    myTicketsLbl:SetAnchor(TOPLEFT, card3, TOPLEFT, 10, 62)
    myTicketsLbl:SetAnchor(TOPRIGHT, card3, TOPRIGHT, -10, 62)
    myTicketsLbl:SetHeight(22)
    myTicketsLbl:SetMaxLineCount(1)
    myTicketsLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    myTicketsLbl:SetFont("ZoFontGameBold")
    myTicketsLbl:SetText("- Your Entry: |c888888Checking personal ticket ledger...|r")
    self.overviewMyTicketsLbl = myTicketsLbl

    local prizesLbl = wm:CreateControl("$(parent)_Prizes", card3, CT_LABEL)
    prizesLbl:SetAnchor(TOPLEFT, card3, TOPLEFT, 10, 88)
    prizesLbl:SetAnchor(TOPRIGHT, card3, TOPRIGHT, -10, 88)
    prizesLbl:SetHeight(22)
    prizesLbl:SetMaxLineCount(1)
    prizesLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    prizesLbl:SetFont("ZoFontGame")
    prizesLbl:SetText("Prizes: 1st: -- | 2nd: -- | 3rd: -- | Guild: --")
    self.overviewPrizesLbl = prizesLbl

    local winnersLbl = wm:CreateControl("$(parent)_Winners", card3, CT_LABEL)
    winnersLbl:SetAnchor(TOPLEFT, card3, TOPLEFT, 10, 112)
    winnersLbl:SetAnchor(BOTTOMRIGHT, card3, BOTTOMRIGHT, -10, -40)
    winnersLbl:SetFont("ZoFontGameSmall")
    winnersLbl:SetText("Winners: Checking ledger...")
    self.overviewWinnersLbl = winnersLbl

    local openRaffleBtn = wm:CreateControl("$(parent)_OpenRaffleBtn", card3, CT_BUTTON)
    openRaffleBtn:SetAnchor(BOTTOMLEFT, card3, BOTTOMLEFT, 10, -8)
    openRaffleBtn:SetDimensions(200, 26)
    openRaffleBtn:SetFont("ZoFontGameBold")
    openRaffleBtn:SetText("Open Raffle Assistant")
    self:StyleTactileButton(openRaffleBtn, {
        normalBg = { 0.12, 0.10, 0.04, 0.90 },
        hoverBg = { 0.18, 0.14, 0.06, 0.98 },
        normalEdge = { 0.75, 0.55, 0.10, 0.80 },
        hoverEdge = { 1.00, 0.85, 0.20, 1.00 },
        normalTextColor = { 1, 0.85, 0.2, 1 },
        hoverTextColor = { 1, 0.95, 0.5, 1 },
        tooltipTitle = "Open Raffle Assistant",
        tooltipText = "Open the dedicated Raffle Mail window to distribute prizes with zero-blue-border automated gold attachment.",
    })
    openRaffleBtn:SetHandler("OnClicked", function()
        self:ToggleConsole(false)
        if self.ToggleRaffleMailUI then
            self:ToggleRaffleMailUI(true)
        end
    end)

    local refreshRaffleBtn = wm:CreateControl("$(parent)_RefreshRaffleBtn", card3, CT_BUTTON)
    refreshRaffleBtn:SetAnchor(BOTTOMRIGHT, card3, BOTTOMRIGHT, -10, -8)
    refreshRaffleBtn:SetDimensions(160, 26)
    refreshRaffleBtn:SetFont("ZoFontGameSmall")
    refreshRaffleBtn:SetText("Refresh Ledger")
    self:StyleTactileButton(refreshRaffleBtn, {
        normalBg = { 0.04, 0.12, 0.12, 0.90 },
        hoverBg = { 0.06, 0.18, 0.18, 0.98 },
        normalEdge = { 0, 0.75, 0.65, 0.80 },
        hoverEdge = { 0, 1.0, 0.85, 1.0 },
        normalTextColor = { 0, 1, 0.8, 1 },
        hoverTextColor = { 0.4, 1, 0.9, 1 },
        tooltipTitle = "Refresh Raffle Ledger",
        tooltipText = "Recalculate pot totals, ticket counts, and member rankings from the latest guild bank records.",
    })
    refreshRaffleBtn:SetHandler("OnClicked", function()
        self:UpdateOverviewTab()
        self.PrintChat("Raffle metrics and ledger status refreshed.")
    end)
end

--[[ =========================================================================
     TAB 5: TTC BUMPER STUDIO EMBED
========================================================================= ]]--

function FR:BuildTTCBumperTab(parent)
    local wm = WINDOW_MANAGER
    local panel = wm:CreateControl("FissalRelay_Console_Tab5", parent, CT_CONTROL)
    panel:SetAnchorFill()
    panel:SetHidden(true)
    self.consoleTabs[5] = panel

    local card = wm:CreateControl("$(parent)_Card", panel, CT_BACKDROP)
    card:SetAnchorFill()
    card:SetCenterColor(0.06, 0.06, 0.08, 0.85)
    card:SetEdgeColor(0.30, 0.25, 0.18, 0.70)
    card:SetEdgeTexture("", 8, 1, 0)

    local title = wm:CreateControl("$(parent)_Title", card, CT_LABEL)
    title:SetAnchor(TOPLEFT, card, TOPLEFT, 14, 12)
    title:SetFont("ZoFontGameBold")
    title:SetText(ColorText("TAMRIEL TRADE CENTRE GUILD STORE BUMPER", "00FFCC"))

    local desc = wm:CreateControl("$(parent)_Desc", card, CT_LABEL)
    desc:SetAnchor(TOPLEFT, card, TOPLEFT, 14, 40)
    desc:SetAnchor(TOPRIGHT, card, TOPRIGHT, -14, 40)
    desc:SetFont("ZoFontGame")
    desc:SetText("The TTC Bumper scans your guild stores and updates public listing prices on TamrielTradeCentre.com.\nYou can launch a standalone docked bumper session or run immediate store synchronization below.")

    local startBtn = wm:CreateControl("$(parent)_StartBtn", card, CT_BUTTON)
    startBtn:SetAnchor(TOPLEFT, card, TOPLEFT, 14, 90)
    startBtn:SetDimensions(240, 32)
    startBtn:SetFont("ZoFontGameBold")
    startBtn:SetText("Launch TTC Bumper Window")
    self:StyleTactileButton(startBtn, {
        normalBg = { 0.04, 0.12, 0.12, 0.90 },
        hoverBg = { 0.06, 0.18, 0.18, 0.98 },
        normalEdge = { 0, 0.75, 0.65, 0.80 },
        hoverEdge = { 0, 1.0, 0.85, 1.0 },
        normalTextColor = { 0, 1, 0.8, 1 },
        hoverTextColor = { 0.4, 1, 0.9, 1 },
        tooltipTitle = "Launch TTC Bumper Window",
        tooltipText = "Open the TTC Bumper window to scan and refresh your guild store listings on TamrielTradeCentre.com.",
    })
    startBtn:SetHandler("OnClicked", function()
        if self.ToggleBumperUI then
            self:ToggleBumperUI(true)
        elseif self.StartBump then
            self:StartBump()
        end
    end)

    -- Automation Options Section
    local autoBumpBtn = wm:CreateControl("$(parent)_AutoBumpBtn", card, CT_BUTTON)
    autoBumpBtn:SetAnchor(TOPLEFT, card, TOPLEFT, 14, 135)
    autoBumpBtn:SetDimensions(430, 26)
    autoBumpBtn:SetFont("ZoFontGame")

    local function UpdateAutoBumpBtn()
        local isAuto = self.savedVars and self.savedVars.settings and self.savedVars.settings.showBumper
        autoBumpBtn:SetText(string.format("Auto-Show at Guild Store: %s",
            isAuto and ColorText("Enabled", "59E08A") or ColorText("Disabled", "888888")))
    end
    UpdateAutoBumpBtn()
    self:StyleTactileButton(autoBumpBtn, {
        normalBg = { 0.05, 0.08, 0.08, 0.85 },
        hoverBg = { 0.08, 0.12, 0.12, 0.95 },
        normalEdge = { 0.35, 0.30, 0.20, 0.65 },
        hoverEdge = { 0, 0.85, 0.75, 0.90 },
        normalTextColor = { 0.9, 0.9, 0.9, 1 },
        hoverTextColor = { 1, 1, 1, 1 },
        tooltipTitle = "Auto-Show at Guild Store",
        tooltipText = "Automatically open the Bumper selection window whenever you access a Guild Store.",
    })
    autoBumpBtn:SetHandler("OnClicked", function()
        self.savedVars.settings.showBumper = not self.savedVars.settings.showBumper
        UpdateAutoBumpBtn()
        if self.UpdateBumperUI then self:UpdateBumperUI() end
    end)

    local autoReloadBtn = wm:CreateControl("$(parent)_AutoReloadBtn", card, CT_BUTTON)
    autoReloadBtn:SetAnchor(TOPLEFT, card, TOPLEFT, 14, 168)
    autoReloadBtn:SetDimensions(430, 26)
    autoReloadBtn:SetFont("ZoFontGame")

    local waitLHBtn = wm:CreateControl("$(parent)_WaitLHBtn", card, CT_BUTTON)
    waitLHBtn:SetAnchor(TOPLEFT, card, TOPLEFT, 14, 201)
    waitLHBtn:SetDimensions(430, 26)
    waitLHBtn:SetFont("ZoFontGame")

    local borderlessBtn = wm:CreateControl("$(parent)_BorderlessBtn", card, CT_BUTTON)
    borderlessBtn:SetAnchor(TOPLEFT, card, TOPLEFT, 14, 234)
    borderlessBtn:SetDimensions(430, 26)
    borderlessBtn:SetFont("ZoFontGame")

    local function UpdateAutoReloadBtn()
        local isAR = self.savedVars and self.savedVars.settings and self.savedVars.settings.bumperAutoReload
        autoReloadBtn:SetText(string.format("Auto-Reload UI After Bump: %s",
            isAR and ColorText("Enabled", "59E08A") or ColorText("Disabled", "888888")))
    end

    local function UpdateWaitLHBtn()
        local isAR = self.savedVars and self.savedVars.settings and self.savedVars.settings.bumperAutoReload
        local isWait = self.savedVars and self.savedVars.settings and self.savedVars.settings.bumperWaitForLibHistoire
        if not isAR then
            waitLHBtn:SetText(string.format("Wait for LibHistoire: %s", ColorText("Off (Requires Auto-Reload)", "555555")))
        else
            waitLHBtn:SetText(string.format("Wait for LibHistoire: %s",
                isWait and ColorText("Enabled", "00FFCC") or ColorText("Disabled", "888888")))
        end
    end

    local function UpdateBorderlessBtn()
        local isBL = not self.savedVars or not self.savedVars.settings or self.savedVars.settings.bumperBorderlessMode ~= false
        borderlessBtn:SetText(string.format("Alt-Tab Safe Mode (UI Lock + Borderless): %s",
            isBL and ColorText("Enabled", "00FFCC") or ColorText("Disabled", "888888")))
    end

    UpdateAutoReloadBtn()
    self:StyleTactileButton(autoReloadBtn, {
        normalBg = { 0.05, 0.08, 0.08, 0.85 },
        hoverBg = { 0.08, 0.12, 0.12, 0.95 },
        normalEdge = { 0.35, 0.30, 0.20, 0.65 },
        hoverEdge = { 0, 0.85, 0.75, 0.90 },
        normalTextColor = { 0.9, 0.9, 0.9, 1 },
        hoverTextColor = { 1, 1, 1, 1 },
        tooltipTitle = "Automatically Reload UI After Bump",
        tooltipText = "Automatically execute /reloadui once all selected guild stores are bumped to flush listings to disk for TTC.",
    })
    autoReloadBtn:SetHandler("OnClicked", function()
        self.savedVars.settings.bumperAutoReload = not (self.savedVars.settings.bumperAutoReload)
        UpdateAutoReloadBtn()
        UpdateWaitLHBtn()
        if self.UpdateBumperUI then self:UpdateBumperUI() end
    end)

    UpdateWaitLHBtn()
    self:StyleTactileButton(waitLHBtn, {
        normalBg = { 0.05, 0.08, 0.08, 0.85 },
        hoverBg = { 0.08, 0.12, 0.12, 0.95 },
        normalEdge = { 0.35, 0.30, 0.20, 0.65 },
        hoverEdge = { 0, 0.85, 0.75, 0.90 },
        normalTextColor = { 0.9, 0.9, 0.9, 1 },
        hoverTextColor = { 1, 1, 1, 1 },
        tooltipTitle = "Wait for LibHistoire Requests",
        tooltipText = "When auto-reloading UI after a bump, wait for any active LibHistoire guild history requests or event queues to settle before reloading.",
    })
    waitLHBtn:SetHandler("OnClicked", function()
        if not (self.savedVars and self.savedVars.settings and self.savedVars.settings.bumperAutoReload) then return end
        self.savedVars.settings.bumperWaitForLibHistoire = not (self.savedVars.settings.bumperWaitForLibHistoire)
        UpdateWaitLHBtn()
        if self.UpdateBumperUI then self:UpdateBumperUI() end
    end)

    UpdateBorderlessBtn()
    self:StyleTactileButton(borderlessBtn, {
        normalBg = { 0.05, 0.08, 0.08, 0.85 },
        hoverBg = { 0.08, 0.12, 0.12, 0.95 },
        normalEdge = { 0.35, 0.30, 0.20, 0.65 },
        hoverEdge = { 0, 0.85, 0.75, 0.90 },
        normalTextColor = { 0.9, 0.9, 0.9, 1 },
        hoverTextColor = { 1, 1, 1, 1 },
        tooltipTitle = "Alt-Tab Safe Mode (UI Lock + Borderless)",
        tooltipText = "Locks ESO's interface with an Alt-absorbing modal dialog (just like TTC) so Alt+Tab never closes the Guild Store, and switches Exclusive Fullscreen to Borderless so scans keep running while tabbed out.",
    })
    borderlessBtn:SetHandler("OnClicked", function()
        local cur = (self.savedVars.settings.bumperBorderlessMode ~= false)
        self.savedVars.settings.bumperBorderlessMode = not cur
        self.savedVars.settings.bumperBorderlessConfigured = true
        if self.isBumping and self.savedVars.settings.bumperBorderlessMode and self.EnsureBorderlessForBump then
            self:EnsureBorderlessForBump()
        end
        UpdateBorderlessBtn()
        if self.UpdateBumperUI then self:UpdateBumperUI() end
    end)

    self.UpdateTTCBumperTab = function()
        UpdateAutoBumpBtn()
        UpdateAutoReloadBtn()
        UpdateWaitLHBtn()
        UpdateBorderlessBtn()
    end

    local bumpStatus = wm:CreateControl("$(parent)_Status", card, CT_LABEL)
    bumpStatus:SetAnchor(TOPLEFT, card, TOPLEFT, 14, 272)
    bumpStatus:SetFont("ZoFontGameSmall")
    bumpStatus:SetText("TTC Addon Status: " .. (TamrielTradeCentre and ColorText("Detected & Active", "59E08A") or ColorText("Not Installed (Optional)", "FFCC00")))

    local bumpNotice = wm:CreateControl("$(parent)_Notice", card, CT_LABEL)
    bumpNotice:SetAnchor(TOPLEFT, bumpStatus, BOTTOMLEFT, 0, 8)
    bumpNotice:SetWidth(356)
    bumpNotice:SetFont("ZoFontGameSmall")
    bumpNotice:SetWrapMode(TEXT_WRAP_MODE_TRUNCATE)
    if not TamrielTradeCentre then
        bumpNotice:SetText("|cFF9900Notice:|r TamrielTradeCentre addon is not installed. Bumping refreshes TTC web listings and requires the TTC client to function. You can still browse sales data recorded by Fissal Relay.")
    else
        bumpNotice:SetText("|c59E08ATTC Active:|r TamrielTradeCentre client is linked. Bumping will refresh web listings on next reload.")
    end
end

--[[ =========================================================================
     TAB & GUILD SELECTION CONTROLLER
========================================================================= ]]--

function FR:SelectConsoleGuild(guildIndex, skipTabRefresh)
    local rawGuilds = GetNumGuilds()
    local numGuilds = math.min(math.max(rawGuilds, 1), 5)
    if guildIndex ~= 0 and (guildIndex < 1 or guildIndex > rawGuilds) then
        guildIndex = 1
    end
    if guildIndex >= 1 and guildIndex <= rawGuilds then
        self.lastSingleGuildIndex = guildIndex
    elseif not self.lastSingleGuildIndex then
        self.lastSingleGuildIndex = 1
    end
    self.selectedGuildIndex = guildIndex

    local guildGap = 8
    local allBtnWidth = 128
    local tabSlot = math.floor((CONSOLE_WIDTH - 24 - (allBtnWidth + guildGap) + guildGap) / numGuilds)

    -- Style [* All Redfur] button (slot 0)
    local allBtn = self.guildButtons and self.guildButtons[0]
    if allBtn then
        allBtn:ClearAnchors()
        allBtn:SetAnchor(TOPLEFT, self.consoleWindow, TOPLEFT, 12, 48)
        allBtn:SetDimensions(allBtnWidth, 24)
        allBtn:SetHidden(false)
        allBtn:SetText("* All Redfur")
        if allBtn.bg then
            if guildIndex == 0 then
                allBtn.isCustomActive = true
                allBtn.bg:SetCenterColor(0.24, 0.10, 0.05, 0.96)
                allBtn.bg:SetEdgeColor(1.0, 0.78, 0.20, 1.0)
                allBtn:SetNormalFontColor(1, 0.90, 0.30, 1)
            else
                allBtn.isCustomActive = false
                allBtn.bg:SetCenterColor(0.10, 0.05, 0.05, 0.90)
                allBtn.bg:SetEdgeColor(0.65, 0.35, 0.15, 0.80)
                allBtn:SetNormalFontColor(0.90, 0.72, 0.35, 1)
            end
        end
    end

    -- Update guild buttons visual state and dynamically distribute horizontally
    for i = 1, 5 do
        local btn = self.guildButtons and self.guildButtons[i]
        if btn then
            if i <= rawGuilds and i <= 5 then
                local gId = GetGuildId(i)
                local name = GetGuildName(gId) or ""
                btn:ClearAnchors()
                btn:SetAnchor(TOPLEFT, self.consoleWindow, TOPLEFT, 12 + allBtnWidth + guildGap + (i - 1) * tabSlot, 48)
                btn:SetDimensions(tabSlot - guildGap, 24)
                btn:SetHidden(false)
                btn:SetText(name ~= "" and name or ("Guild " .. i))
                if btn.bg then
                    if i == guildIndex then
                        btn.isCustomActive = true
                        btn.bg:SetCenterColor(0.18, 0.12, 0.04, 0.95)
                        btn.bg:SetEdgeColor(0.95, 0.70, 0.15, 1.0)
                        btn:SetNormalFontColor(1, 0.85, 0.2, 1)
                    else
                        btn.isCustomActive = false
                        btn.bg:SetCenterColor(0.05, 0.05, 0.07, 0.85)
                        btn.bg:SetEdgeColor(0.35, 0.28, 0.18, 0.65)
                        btn:SetNormalFontColor(0.65, 0.65, 0.65, 1)
                    end
                end
            else
                btn:ClearAnchors()
                btn:SetAnchor(TOPLEFT, self.consoleWindow, TOPLEFT, 12, 48)
                btn:SetDimensions(120, 24)
                btn:SetHidden(true)
            end
        end
    end

    -- Update the active tab with the new guild context (unless caller will immediately refresh via SelectConsoleTab)
    if not skipTabRefresh then
        if self.activeConsoleTab == 1 then
            self:UpdateOverviewTab()
        elseif self.activeConsoleTab == 2 and self.UpdateMotDUI then
            self:UpdateMotDUI(false)
        elseif self.activeConsoleTab == 3 and self.UpdateAuditorUI then
            self:UpdateAuditorUI()
        elseif self.activeConsoleTab == 4 and self.UpdateBidsUI then
            self:UpdateBidsUI()
        elseif self.activeConsoleTab == 5 then
            if self.UpdateTTCBumperTab then self:UpdateTTCBumperTab() end
            if self.UpdateBumperUI then self:UpdateBumperUI() end
        elseif self.activeConsoleTab == 6 and self.UpdateAutoRanksUI then
            if self.EvaluateAutoRanks then
                self:EvaluateAutoRanks(guildIndex == 0 and 0 or self:ResolveGuildId(guildIndex))
            end
            if self.rankConfigDrawer and not self.rankConfigDrawer:IsHidden() and self.RefreshRankConfigDrawer then
                self:RefreshRankConfigDrawer()
            end
            if self.autoWelcomeDrawer and not self.autoWelcomeDrawer:IsHidden() and self.RefreshAutoWelcomeDrawer then
                self:RefreshAutoWelcomeDrawer()
            end
            self:UpdateAutoRanksUI()
        end
    end
    self:UpdateConsoleStatus()
end

function FR:SelectConsoleTab(tabId)
    self.activeConsoleTab = tabId

    -- Highlight active nav button
    for id, btn in pairs(self.navButtons or {}) do
        if btn.bg then
            if id == tabId then
                btn.isCustomActive = true
                btn.bg:SetCenterColor(0.04, 0.15, 0.16, 0.95)
                btn.bg:SetEdgeColor(0, 0.90, 0.80, 1.0)
                btn:SetNormalFontColor(0, 1, 0.8, 1)
            else
                btn.isCustomActive = false
                btn.bg:SetCenterColor(0.06, 0.06, 0.09, 0.85)
                btn.bg:SetEdgeColor(0.25, 0.25, 0.30, 0.60)
                btn:SetNormalFontColor(0.6, 0.6, 0.6, 1)
            end
        end
    end

    -- Close any open modal drawers when navigating between tabs
    if self.CloseRankConfigDrawer then self:CloseRankConfigDrawer() end
    if self.CloseAutoWelcomeDrawer then self:CloseAutoWelcomeDrawer() end
    if self.CloseAuditExclusionsDrawer then self:CloseAuditExclusionsDrawer() end
    if self.motdPushModal then self.motdPushModal:SetHidden(true) end

    -- Switch visible panel
    for id, panel in pairs(self.consoleTabs or {}) do
        if id == tabId then
            panel:SetHidden(false)
        else
            panel:SetHidden(true)
        end
    end

    -- Trigger refresh
    if tabId == 1 then
        self:UpdateOverviewTab()
    elseif tabId == 2 and self.UpdateMotDUI then
        self:UpdateMotDUI(false)
    elseif tabId == 3 and self.UpdateAuditorUI then
        self:UpdateAuditorUI()
    elseif tabId == 4 and self.UpdateBidsUI then
        self:UpdateBidsUI()
    elseif tabId == 5 then
        if self.UpdateTTCBumperTab then self:UpdateTTCBumperTab() end
        if self.UpdateBumperUI then self:UpdateBumperUI() end
    elseif tabId == 6 and self.UpdateAutoRanksUI then
        self:UpdateAutoRanksUI()
    end
end

--[[ =========================================================================
     LIVE TELEMETRY UPDATERS
========================================================================= ]]--

local function ResolveOverviewGuildKiosk(self, guildId, guildName, curWeekStart)
    local owned = GetGuildOwnedKioskInfo and GetGuildOwnedKioskInfo(guildId) or nil
    if owned and owned ~= "" then
        local res = self.ResolveCanonicalKiosk and self:ResolveCanonicalKiosk(owned)
        if res and res.matchedDirectory then
            return res.trader, res.city
        end
        local tPart, cPart = FR.ParseKioskLocation(owned)
        return tPart or owned, cPart or "Tamriel"
    end
    if self.savedVars and self.savedVars.kiosks then
        local bestTrader, bestLoc, bestTs = nil, nil, -1
        for trader, data in pairs(self.savedVars.kiosks) do
            if data and not data.isOpen and (data.guildId == guildId or data.guildName == guildName) then
                local ts = tonumber(data.timestamp) or 0
                if ts >= (curWeekStart or 0) and ts > bestTs then
                    bestTs = ts
                    bestTrader = data.trader or trader
                    bestLoc = (data.city and data.city ~= "") and data.city or (data.zone or "Tamriel")
                end
            end
        end
        if bestTrader then
            return bestTrader, bestLoc
        end
    end
    return nil, nil
end

local function UpdateOverviewHistoireCard(self, targetGuildIds)
    local saleCount = self:GetCount("sales")
    local depositCount = self:GetCount("deposits")
    local rosterEventsCount = self.GetRosterEventsCount and self:GetRosterEventsCount() or 0
    if self.overviewRecordsLbl then
        self.overviewRecordsLbl:SetText(string.format("- Staged Cache: |c00FFCC%s|r |c888888sales|r | |cFFAA00%s|r |c888888deps|r | |c59E08A%s|r |c888888roster|r",
            ZO_LocalizeDecimalNumber(saleCount), ZO_LocalizeDecimalNumber(depositCount), ZO_LocalizeDecimalNumber(rosterEventsCount)))
    end

    local totalCategories, linkedCategories, totalPendingEvents, totalSpeed = 0, 0, 0, 0
    if LibHistoire and LibHistoire.internal and LibHistoire.internal.historyCache then
        for _, gId in ipairs(targetGuildIds or {}) do
            for _, cat in ipairs({ GUILD_HISTORY_EVENT_CATEGORY_TRADER, GUILD_HISTORY_EVENT_CATEGORY_BANKED_CURRENCY, GUILD_HISTORY_EVENT_CATEGORY_ROSTER }) do
                if self:CanTrackCategory(gId, cat) then
                    totalCategories = totalCategories + 1
                    local cache = LibHistoire.internal.historyCache:GetCategoryCache(gId, cat)
                    if cache and cache.HasLinked and cache:HasLinked() then
                        linkedCategories = linkedCategories + 1
                    end
                end
            end
        end
    end
    for _, proc in pairs(self.processors or {}) do
        if proc.GetPendingEventMetrics then
            local remaining, speed = proc:GetPendingEventMetrics()
            if remaining and remaining > 0 then totalPendingEvents = totalPendingEvents + remaining end
            if speed and speed > 0 then totalSpeed = totalSpeed + speed end
        end
    end

    if self.overviewSyncStateLbl then
        local isLinked = linkedCategories >= totalCategories and totalCategories > 0
        local autoEta = (not isLinked) and self.GetNextAutoRequestEtaSeconds and self:GetNextAutoRequestEtaSeconds() or nil
        local etaSuffix = (autoEta and autoEta > 2) and string.format(" | Next ~%dm %ds", math.floor(autoEta / 60), autoEta % 60) or ""
        self.overviewSyncStateLbl:SetText(string.format("- Sync Stream: %s |c888888(%d/%d%s)|r",
            isLinked and "|c59E08A* Synchronized|r" or "|cFFCC00^ Catching Up|r",
            linkedCategories, totalCategories, etaSuffix))
    end
    if self.overviewPendingLbl then
        self.overviewPendingLbl:SetText(string.format("- Ingest Queue: %s",
            totalPendingEvents > 0 and string.format("|cFFCC00^ %s events pending|r", ZO_LocalizeDecimalNumber(totalPendingEvents))
            or "|c59E08A* Caught Up (0 pending)|r"))
    end
    if self.overviewSpeedLbl then
        self.overviewSpeedLbl:SetText(string.format("- Throughput: |c00FFCC%s events/sec|r",
            ZO_LocalizeDecimalNumber(totalSpeed)))
    end
end

function FR:UpdateOverviewTab()
    if not self.consoleWindow or self.consoleWindow:IsHidden() then return end
    local gIdx = self.selectedGuildIndex
    if gIdx == nil then gIdx = 1 end
    local numGuilds = GetNumGuilds()
    local curWeekStart = self.GetTuesdayTradeWeek and self:GetTuesdayTradeWeek(GetTimeStamp()) or 0

    if gIdx == 0 then
        local rfGuilds = (self.GetRedfurGuilds and self:GetRedfurGuilds()) or {}
        local rfGuildIds = {}
        local totalMembers, totalOnline = 0, 0
        local stallBadges = {}
        local totalPot, totalTickets, totalEntrants, totalDeps = 0, 0, 0, 0
        local myTotalTickets, myTotalGold = 0, 0
        local potBreakdowns = {}

        for _, g in ipairs(rfGuilds) do
            table.insert(rfGuildIds, g.guildId)
            local mCount = GetNumGuildMembers(g.guildId) or 0
            totalMembers = totalMembers + mCount
            for m = 1, mCount do
                local _, _, _, playerStatus, secsSinceLogoff = GetGuildMemberInfo(g.guildId, m)
                if (playerStatus ~= PLAYER_STATUS_OFFLINE) and (secsSinceLogoff == 0) then
                    totalOnline = totalOnline + 1
                end
            end

            local traderName = ResolveOverviewGuildKiosk(self, g.guildId, g.guildName, curWeekStart)
            local stall = traderName or "None"
            table.insert(stallBadges, string.format("|c%s%s:|r %s", g.badgeColor or "00FFCC", g.shortTag, stall))

            if self.IsRaffleGuild and self:IsRaffleGuild(g.guildId) then
                local liveM = self.CalculateRaffleMetrics and self:CalculateRaffleMetrics(g.guildId, 7, 1000)
                local gPot = (liveM and liveM.totalGold) or 0
                local gTix = (liveM and liveM.totalTickets) or 0
                totalPot = totalPot + gPot
                totalTickets = totalTickets + gTix
                totalEntrants = totalEntrants + ((liveM and liveM.entrants) or 0)
                totalDeps = totalDeps + ((liveM and liveM.entries) or 0)
                local splits = self.GetRaffleSplits and self:GetRaffleSplits(g.guildId)
                local splitTag = splits and string.format(" [%d/%d/%d]",
                    math.floor(splits.first * 100 + 0.5),
                    math.floor(splits.second * 100 + 0.5),
                    math.floor(splits.third * 100 + 0.5)) or ""
                table.insert(potBreakdowns, string.format("   - |c%s%s:|r |cFFD700%sg|r (%s tix)%s",
                    g.badgeColor or "00FFCC", g.guildName, ZO_LocalizeDecimalNumber(gPot), ZO_LocalizeDecimalNumber(gTix), splitTag))

                local myEntry = self.GetMyRaffleTickets and self:GetMyRaffleTickets(g.guildId)
                if myEntry and myEntry.hasEntered then
                    myTotalTickets = myTotalTickets + (myEntry.tickets or 0)
                    myTotalGold = myTotalGold + (myEntry.gold or 0)
                end
            else
                table.insert(potBreakdowns, string.format("   - |c%s%s:|r |c888888No raffle configured|r",
                    g.badgeColor or "888888", g.guildName))
            end
        end

        if self.overviewGuildNameLbl then
            self.overviewGuildNameLbl:SetText("- Fleet: |cFFD700* All Redfur Guilds|r |c888888(Post | Dealers | Caravan)|r")
        end
        if self.overviewMembersLbl then
            self.overviewMembersLbl:SetText(string.format("- Combined Roster: |cFFFFFF%s|r |c888888members|r | |c59E08A* %s online|r",
                ZO_LocalizeDecimalNumber(totalMembers), ZO_LocalizeDecimalNumber(totalOnline)))
        end
        if self.overviewKioskLbl then
            self.overviewKioskLbl:SetText("- Stalls: " .. (#stallBadges > 0 and table.concat(stallBadges, "  |  ") or "|c888888None|r"))
        end
        if self.overviewPermsLbl then
            self.overviewPermsLbl:SetText("- Mode: |c59E08A* 1-Click AFK Multi-Guild Automation Active|r")
        end

        -- Update Card 2 across the entire Redfur fleet
        UpdateOverviewHistoireCard(self, rfGuildIds)

        if self.overviewPotLbl then
            self.overviewPotLbl:SetText(string.format("- Fleet Pot: |cFFD700%sg|r |c59E08A(Post & Dealers)|r", ZO_LocalizeDecimalNumber(totalPot)))
        end
        if self.overviewTixLbl then
            self.overviewTixLbl:SetText(string.format("- Tickets: |c00FFCC%s|r", ZO_LocalizeDecimalNumber(totalTickets)))
        end
        if self.overviewEntLbl then
            self.overviewEntLbl:SetText(string.format("- Entrants: |cFFFFFF%d|r |c888888(%d deps)|r", totalEntrants, totalDeps))
        end
        if self.overviewMyTicketsLbl then
            if myTotalTickets > 0 then
                self.overviewMyTicketsLbl:SetText(string.format("- Your Fleet Entry: |c00FFCC%s tickets|r (|cFFD700%sg deposited|r across Post & Dealers)",
                    ZO_LocalizeDecimalNumber(myTotalTickets), ZO_LocalizeDecimalNumber(myTotalGold)))
            else
                self.overviewMyTicketsLbl:SetText("- Your Fleet Entry: |c8888880 tickets|r | |cFFD700Deposit gold in Post or Dealers Bank (1k = 1 tix) to enter!|r")
            end
        end
        if self.overviewPrizesLbl then
            self.overviewPrizesLbl:SetText("- Splits: |cFFD700Post|r 30/20/10/40 | |c00FFCCDealers|r 25/15/10/50 | |c888888Caravan: No Raffle|r")
        end
        if self.overviewWinnersLbl then
            self.overviewWinnersLbl:SetText("- |cE6C387Live Fleet Raffle Breakdown:|r\n" .. table.concat(potBreakdowns, "\n"))
        end
        return
    end

    local guildId = (numGuilds > 0 and gIdx >= 1 and gIdx <= numGuilds) and GetGuildId(gIdx) or 0
    if not guildId or guildId == 0 then
        if self.overviewGuildNameLbl then self.overviewGuildNameLbl:SetText("Guild: No Active Guilds") end
        if self.overviewMembersLbl then self.overviewMembersLbl:SetText("- Roster: |c8888880 members|r") end
        if self.overviewKioskLbl then self.overviewKioskLbl:SetText("- Trader Stall: |c888888o None|r") end
        if self.overviewPermsLbl then self.overviewPermsLbl:SetText("- Access Tier: None") end
        return
    end

    local guildName = GetGuildName(guildId)
    local memberCount = GetNumGuildMembers(guildId)
    local onlineCount = 0
    for m = 1, memberCount do
        local _, _, _, playerStatus, secsSinceLogoff = GetGuildMemberInfo(guildId, m)
        if (playerStatus ~= PLAYER_STATUS_OFFLINE) and (secsSinceLogoff == 0) then
            onlineCount = onlineCount + 1
        end
    end

    -- Guild Card
    if self.overviewGuildNameLbl then
        self.overviewGuildNameLbl:SetText(string.format("- Guild: |c00FFCC%s|r |c888888(#%d)|r", guildName, guildId))
    end
    if self.overviewMembersLbl then
        self.overviewMembersLbl:SetText(string.format("- Roster: |cFFFFFF%s|r |c888888members|r | |c59E08A* %s online|r",
            ZO_LocalizeDecimalNumber(memberCount), ZO_LocalizeDecimalNumber(onlineCount)))
    end

    -- Kiosk detection: query live GetGuildOwnedKioskInfo first, fallback to current-week savedVars.kiosks
    local kioskInfo = "|c888888o None (No Trader Hired)|r"
    local traderName, traderLoc = ResolveOverviewGuildKiosk(self, guildId, guildName, curWeekStart)
    if traderName then
        kioskInfo = string.format("|c59E08A%s|r |c888888in|r |cE6C387%s|r", traderName, traderLoc or "Tamriel")
    end
    if self.overviewKioskLbl then
        self.overviewKioskLbl:SetText("- Trader Stall: " .. kioskInfo)
    end

    -- Staff Permissions (valid ESO constants + Guild Master authority)
    local isGM = IsPlayerGuildMaster and IsPlayerGuildMaster(guildId)
    local hasMotD = isGM or (DoesPlayerHaveGuildPermission and GUILD_PERMISSION_SET_MOTD and DoesPlayerHaveGuildPermission(guildId, GUILD_PERMISSION_SET_MOTD))
    local hasBank = self:CanTrackGuildBank(guildId)
    local hasClaim = isGM or (DoesPlayerHaveGuildPermission and GUILD_PERMISSION_GUILD_KIOSK_BID and DoesPlayerHaveGuildPermission(guildId, GUILD_PERMISSION_GUILD_KIOSK_BID))
    if self.overviewPermsLbl then
        self.overviewPermsLbl:SetText(string.format("- Authority: %s  %s  %s",
            hasMotD and "|c59E08A* MotD|r" or "|c666666* MotD|r",
            hasBank and "|c59E08A* Bank|r" or "|c666666* Bank|r",
            hasClaim and "|c59E08A* Kiosk|r" or "|c666666* Kiosk|r"))
    end

    -- Card 2: LibHistoire Status
    UpdateOverviewHistoireCard(self, { guildId })

    -- Card 3: Raffle Metrics Card (Only Redfur Trading Post & Redfur Dealers have raffles)
    if not (self.IsRaffleGuild and self:IsRaffleGuild(guildId)) then
        if self.overviewPotLbl then self.overviewPotLbl:SetText("- Pot: |c888888N/A|r") end
        if self.overviewTixLbl then self.overviewTixLbl:SetText("- Tickets: |c888888--|r") end
        if self.overviewEntLbl then self.overviewEntLbl:SetText("- Entrants: |c888888--|r") end
        if self.overviewMyTicketsLbl then
            self.overviewMyTicketsLbl:SetText(string.format("- Your Entry: |c888888No raffle configured for %s.|r", guildName or "this guild"))
        end
        if self.overviewPrizesLbl then
            self.overviewPrizesLbl:SetText("- Payouts: |c888888No raffle configured (Post & Dealers only).|r")
        end
        if self.overviewWinnersLbl then
            self.overviewWinnersLbl:SetText("|c888888- Weekly raffles run in Redfur Trading Post (30/20/10/40) and Redfur Dealers (25/15/10/50).|r")
        end
        return
    end

    local gKey = self.GetGuildKey and self:GetGuildKey(guildId)
    local splits = (self.GetRaffleSplits and self:GetRaffleSplits(gKey or guildId))
        or { first = 0.30, second = 0.20, third = 0.10, guild = 0.40 }
    local raffleData = gKey and self.GetRaffleData and self:GetRaffleData(gKey, 1)
    local liveMetrics = self.CalculateRaffleMetrics and self:CalculateRaffleMetrics(guildId, 7, 1000)

    local p1Pct = math.floor(splits.first * 100 + 0.5)
    local p2Pct = math.floor(splits.second * 100 + 0.5)
    local p3Pct = math.floor(splits.third * 100 + 0.5)
    local pGPct = math.floor(splits.guild * 100 + 0.5)

    if liveMetrics and liveMetrics.totalGold > 0 then
        if self.overviewPotLbl then
            self.overviewPotLbl:SetText(string.format("- Pot: |cFFD700%sg|r |c59E08A(Live Bank)|r", ZO_LocalizeDecimalNumber(liveMetrics.totalGold)))
        end
        if self.overviewTixLbl then
            self.overviewTixLbl:SetText(string.format("- Tickets: |c00FFCC%s|r", ZO_LocalizeDecimalNumber(liveMetrics.totalTickets)))
        end
        if self.overviewEntLbl then
            self.overviewEntLbl:SetText(string.format("- Entrants: |cFFFFFF%d|r |c888888(%d deps)|r", liveMetrics.entrants, liveMetrics.entries))
        end
        if self.overviewPrizesLbl then
            local pFirst = math.floor(liveMetrics.totalGold * splits.first)
            local pSecond = math.floor(liveMetrics.totalGold * splits.second)
            local pThird = math.floor(liveMetrics.totalGold * splits.third)
            local pGuild = math.floor(liveMetrics.totalGold * splits.guild)
            self.overviewPrizesLbl:SetText(string.format("- Payouts: |cFFD700[1st]|r |cFFD700%sg|r (%d%%) | |cE6E6FA[2nd]|r |cFFAA00%sg|r (%d%%) | |cCD853F[3rd]|r |cFF8800%sg|r (%d%%) | Guild: |c00FFCC%sg|r (%d%%)",
                ZO_LocalizeDecimalNumber(pFirst), p1Pct, ZO_LocalizeDecimalNumber(pSecond), p2Pct,
                ZO_LocalizeDecimalNumber(pThird), p3Pct, ZO_LocalizeDecimalNumber(pGuild), pGPct))
        end
        if self.overviewWinnersLbl then
            if raffleData and raffleData.winners and #raffleData.winners > 0 then
                local winLines = { string.format("- |cE6C387Prior Week Winners (%s):|r", raffleData.weekLabel or "Sealed") }
                local medalIcons = { "|cFFD700[1st]|r", "|cE6E6FA[2nd]|r", "|cCD853F[3rd]|r" }
                for idx, w in ipairs(raffleData.winners) do
                    local icon = medalIcons[idx] or "*"
                    table.insert(winLines, string.format("   %s %s: |c00FFCC%s|r - |cFFD700%s gold|r |c888888(Ticket #%d)|r",
                        icon, (idx == 1 and "1st" or (idx == 2 and "2nd" or (idx == 3 and "3rd" or "#" .. idx))),
                        w.name, ZO_LocalizeDecimalNumber(w.prize), w.ticket))
                end
                self.overviewWinnersLbl:SetText(table.concat(winLines, "\n"))
            else
                self.overviewWinnersLbl:SetText("- |c59E08A* Drawing Sunday!|r Live entries actively accumulating from guild bank.")
            end
        end
    elseif raffleData then
        if self.overviewPotLbl then
            self.overviewPotLbl:SetText(string.format("- Pot: |cFFD700%sg|r |c888888(Sealed)|r", ZO_LocalizeDecimalNumber(raffleData.pot or 0)))
        end
        if self.overviewTixLbl then
            self.overviewTixLbl:SetText(string.format("- Tickets: |c00FFCC%s|r", ZO_LocalizeDecimalNumber(raffleData.tickets or 0)))
        end
        if self.overviewEntLbl then
            local entCount = type(raffleData.entrants) == "number" and raffleData.entrants or NonContiguousCount(raffleData.entrants or {})
            self.overviewEntLbl:SetText(string.format("- Entrants: |cFFFFFF%d members|r", entCount))
        end
        if self.overviewPrizesLbl and raffleData.prizes then
            local p = raffleData.prizes
            local potVal = tonumber(raffleData.pot) or 0
            local pFirst = p.first or math.floor(potVal * splits.first)
            local pSecond = p.second or math.floor(potVal * splits.second)
            local pThird = p.third or math.floor(potVal * splits.third)
            local pGuild = p.guild or math.floor(potVal * splits.guild)
            self.overviewPrizesLbl:SetText(string.format("- Payouts: |cFFD700[1st]|r |cFFD700%sg|r (%d%%) | |cE6E6FA[2nd]|r |cFFAA00%sg|r (%d%%) | |cCD853F[3rd]|r |cFF8800%sg|r (%d%%) | Guild: |c00FFCC%sg|r (%d%%)",
                ZO_LocalizeDecimalNumber(pFirst), p1Pct, ZO_LocalizeDecimalNumber(pSecond), p2Pct,
                ZO_LocalizeDecimalNumber(pThird), p3Pct, ZO_LocalizeDecimalNumber(pGuild), pGPct))
        end
        if self.overviewWinnersLbl and raffleData.winners then
            local winLines = { string.format("- |cE6C387Prior Week Winners (%s):|r", raffleData.weekLabel or "Sealed") }
            local medalIcons = { "|cFFD700[1st]|r", "|cE6E6FA[2nd]|r", "|cCD853F[3rd]|r" }
            for idx, w in ipairs(raffleData.winners) do
                local icon = medalIcons[idx] or "*"
                table.insert(winLines, string.format("   %s %s: |c00FFCC%s|r - |cFFD700%s gold|r |c888888(Ticket #%d)|r",
                    icon, (idx == 1 and "1st" or (idx == 2 and "2nd" or (idx == 3 and "3rd" or "#" .. idx))),
                    w.name, ZO_LocalizeDecimalNumber(w.prize), w.ticket))
            end
            self.overviewWinnersLbl:SetText(table.concat(winLines, "\n"))
        end
    else
        if self.overviewPotLbl then self.overviewPotLbl:SetText("- Pot: |c888888--|r") end
        if self.overviewTixLbl then self.overviewTixLbl:SetText("- Tickets: |c888888--|r") end
        if self.overviewEntLbl then self.overviewEntLbl:SetText("- Entrants: |c888888--|r") end
        if self.overviewPrizesLbl then self.overviewPrizesLbl:SetText("- Payouts: |c888888No sealed ledger for this guild.|r") end
        if self.overviewWinnersLbl then self.overviewWinnersLbl:SetText("|c888888- Winners: No sealed raffle ledger for this guild yet|r") end
    end

    -- Update Personal Tickets Label
    if self.overviewMyTicketsLbl then
        local myEntry = self.GetMyRaffleTickets and self:GetMyRaffleTickets(guildId)
        if myEntry and myEntry.hasEntered then
            local srcBadge = myEntry.isLive and "|c59E08A[Live Bank]|r" or "|c00FFCC[Sealed Ledger]|r"
            self.overviewMyTicketsLbl:SetText(string.format("- Your Entry %s: |c00FFCC%s tickets|r (|cFFD700%sg deposited|r) | Win Probability: |c59E08A%.1f%%|r",
                srcBadge, ZO_LocalizeDecimalNumber(myEntry.tickets), ZO_LocalizeDecimalNumber(myEntry.gold), myEntry.odds))
        else
            self.overviewMyTicketsLbl:SetText("- Your Entry: |c8888880 tickets (0.0% odds)|r | |cFFD700Deposit gold in Guild Bank (1k = 1 tix) to enter!|r")
        end
    end
end

function FR:UpdateConsoleStatus()
    if not self.consoleStatusLbl then return end
    local saleCount = self:GetCount("sales")
    local depositCount = self:GetCount("deposits")
    local gBadge = (self.selectedGuildIndex == 0) and ColorText("* All Redfur", "FFD700") or tostring(self.selectedGuildIndex or 1)
    self.consoleStatusLbl:SetText(string.format("%s | Sales: %s | Bank: %s | Guild: %s",
        ColorText("[ON] Connected", "59E08A"),
        ColorText(FormatGold(saleCount), "00FFCC"),
        ColorText(FormatGold(depositCount), "FFAA00"),
        gBadge))
end

--[[ =========================================================================
     TOGGLE & GLOBAL SLASH INTERACTION
========================================================================= ]]--

function FR:ToggleConsole(show)
    if not self.consoleWindow then
        self:CreateConsoleUI()
    end
    if not self.consoleWindow then return end

    if show == nil then
        show = self.consoleWindow:IsHidden()
    end

    if self.motdPushModal then
        self.motdPushModal:SetHidden(true)
    end

    -- Reveal window BEFORE refreshing the active tab so IsHidden() guards pass cleanly
    self.consoleWindow:SetHidden(not show)
    if self.RefreshUnifiedHudFragment then
        self:RefreshUnifiedHudFragment()
    end
    if self.UpdateMiniHudButtonState then
        self:UpdateMiniHudButtonState()
    end

    if show then
        -- Activate cursor mode if toggled via keybind while in camera look mode
        if SetGameCameraUIMode and IsGameCameraUIModeActive and not IsGameCameraUIModeActive() then
            SetGameCameraUIMode(true)
            self._consoleOpenedUIMode = true
        end
        -- Sync guild switcher buttons without redundant tab refresh, then refresh the active tab once
        self:SelectConsoleGuild((self.selectedGuildIndex ~= nil) and self.selectedGuildIndex or 1, true)
        self:SelectConsoleTab(self.activeConsoleTab or 1)
        self:UpdateConsoleStatus()
    else
        if self.confirmModal and not self.confirmModal:IsHidden() then
            self.confirmModal:SetHidden(true)
        end
        if self.bidTemplatesModal and not self.bidTemplatesModal:IsHidden() then
            self.bidTemplatesModal:SetHidden(true)
        end
        if self.bidImportModal and not self.bidImportModal:IsHidden() then
            self.bidImportModal:SetHidden(true)
        end
        if self.navExportModal and not self.navExportModal:IsHidden() then
            self.navExportModal:SetHidden(true)
        end
        if self.CloseRankConfigDrawer then self:CloseRankConfigDrawer() end
        if self.CloseAutoWelcomeDrawer then self:CloseAutoWelcomeDrawer() end
        if self.CloseAuditExclusionsDrawer then self:CloseAuditExclusionsDrawer() end
        if self._consoleOpenedUIMode then
            self._consoleOpenedUIMode = false
            if SetGameCameraUIMode and SCENE_MANAGER and SCENE_MANAGER.GetCurrentSceneName and SCENE_MANAGER:GetCurrentSceneName() == "hudui" then
                SetGameCameraUIMode(false)
            end
        end
    end
end
