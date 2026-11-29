-- Warrior Tips: /wtips probe
--
-- Checks which warrior data WoW Forever lets addons read during combat.
-- Arm it, fight anything for a few seconds, and the results print when combat
-- ends. They are also saved in WTF\Account\<name>\<realm>\<char>\SavedVariables\WarriorTips.lua.

local _, WT = ...

local armed = false
local results

-- Each check returns "readable", "secret", "missing" or "error: ...".
local function check(fn, ...)
  if type(fn) ~= "function" then return "missing" end
  local ok, a = pcall(fn, ...)
  if not ok then return "error: " .. tostring(a):sub(1, 60) end
  if WT.IsSecret(a) then return "secret" end
  if type(a) == "table" then
    for _, v in pairs(a) do if WT.IsSecret(v) then return "secret (fields)" end end
  end
  return a == nil and "nil (missing or hidden)" or "readable"
end

local function sample()
  local s = {}
  local id = WT.spells
  s["Rage (UnitPower)"] = check(UnitPower, "player", Enum.PowerType.Rage)
  s["Rage indicator (color curve)"] = WT.RageIndicatorWorks and WT.RageIndicatorWorks() or "missing"
  s["Player health (UnitHealth)"] = check(UnitHealth, "player")
  s["Target health (UnitHealth)"] = UnitExists("target") and check(UnitHealth, "target") or "no target"
  s["Target classification"] = UnitExists("target") and check(UnitClassification, "target") or "no target"
  s["Execute usable (IsSpellUsable)"] = id["Execute"] and check(C_Spell.IsSpellUsable, id["Execute"]) or "spell not known"
  s["Melee range (IsSpellInRange)"] = UnitExists("target") and WT.MeleeSpell and WT.MeleeSpell()
    and check(C_Spell.IsSpellInRange, WT.MeleeSpell(), "target") or "no target or melee spell"
  s["Death Wish cooldown"] = id["Death Wish"] and check(C_Spell.GetSpellCooldown, id["Death Wish"]) or "spell not known"
  s["Bloodthirst cooldown"] = id["Bloodthirst"] and check(C_Spell.GetSpellCooldown, id["Bloodthirst"]) or "spell not known"
  s["Battle Shout aura"] = id["Battle Shout"] and check(C_UnitAuras.GetPlayerAuraBySpellID, id["Battle Shout"]) or "spell not known"
  s["Damage meter (current)"] = C_DamageMeter and check(C_DamageMeter.GetCombatSessionSourceFromType,
    Enum.DamageMeterSessionType.Current, Enum.DamageMeterType.DamageDone, UnitGUID("player")) or "missing"
  if C_Secrets then
    s["C_Secrets.HasSecretRestrictions"] = tostring(WT.Read(C_Secrets.HasSecretRestrictions))
    s["C_Secrets.ShouldAurasBeSecret"] = tostring(WT.Read(C_Secrets.ShouldAurasBeSecret))
    s["C_Secrets.ShouldCooldownsBeSecret"] = tostring(WT.Read(C_Secrets.ShouldCooldownsBeSecret))
    s["C_Secrets.GetPowerTypeSecrecy(Rage)"] = tostring(WT.Read(C_Secrets.GetPowerTypeSecrecy, Enum.PowerType.Rage))
  end
  if C_CombatLog and C_CombatLog.IsCombatLogRestricted then
    s["Combat log restricted"] = tostring(WT.Read(C_CombatLog.IsCombatLogRestricted))
  end
  return s
end

---------------------------------------------------------------------------
-- Copy window: text in a selectable box, pre-selected so Ctrl+C is enough.
---------------------------------------------------------------------------
local copyWin, copyBox
WT.copyText = ""

local function buildCopyWindow()
  copyWin = CreateFrame("Frame", "WarriorTipsCopy", UIParent, "BackdropTemplate")
  copyWin:SetSize(560, 360)
  copyWin:SetPoint("CENTER")
  copyWin:SetFrameStrata("DIALOG")
  copyWin:SetMovable(true)
  copyWin:EnableMouse(true)
  copyWin:RegisterForDrag("LeftButton")
  copyWin:SetScript("OnDragStart", copyWin.StartMoving)
  copyWin:SetScript("OnDragStop", copyWin.StopMovingOrSizing)
  copyWin:SetClampedToScreen(true)
  if copyWin.SetBackdrop then
    copyWin:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
    copyWin:SetBackdropColor(0.06, 0.06, 0.08, 0.95)
    copyWin:SetBackdropBorderColor(0.78, 0.61, 0.43, 1)
  end
  if UISpecialFrames then table.insert(UISpecialFrames, "WarriorTipsCopy") end
  copyWin.title = copyWin:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  copyWin.title:SetPoint("TOPLEFT", 16, -14)
  copyWin.title:SetTextColor(0.78, 0.61, 0.43)
  local hint = copyWin:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  hint:SetPoint("TOPLEFT", 16, -40)
  hint:SetText("The text is selected: press Ctrl+C, then paste it into the chat with Claude. Esc closes. Typing does nothing here.")
  local close = CreateFrame("Button", nil, copyWin, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", -4, -4)
  close:SetScript("OnClick", function() copyWin:Hide() end)
  local scroll = CreateFrame("ScrollFrame", "WarriorTipsCopyScroll", copyWin, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", 16, -60)
  scroll:SetPoint("BOTTOMRIGHT", -34, 16)
  copyBox = CreateFrame("EditBox", nil, scroll)
  copyBox:SetMultiLine(true)
  copyBox:SetFontObject("ChatFontNormal")
  copyBox:SetWidth(500)
  copyBox:SetAutoFocus(false)
  copyBox:SetScript("OnEscapePressed", function() copyWin:Hide() end)
  -- Read-only: any typing is undone, so the text can only be selected and copied.
  copyBox:SetScript("OnTextChanged", function(self, byUser)
    if byUser then self:SetText(WT.copyText); self:HighlightText() end
  end)
  copyBox:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
  scroll:SetScrollChild(copyBox)
  copyWin:Hide()
end

-- Open the window with `text` selected. Falls back to chat if it cannot be built.
function WT.ShowCopyWindow(title, text)
  WT.copyText = text
  if not copyWin then
    local ok = pcall(buildCopyWindow)
    if not ok then copyWin = nil end
  end
  if not copyWin then
    for line in text:gmatch("[^\n]+") do WT.Print(line) end
    return
  end
  copyWin.title:SetText(title)
  copyBox:SetText(text)
  copyWin:Show()
  copyBox:SetFocus()
  copyBox:HighlightText()
end

-- Add lines to the open window (the debug lines that follow a probe fight).
function WT.CopyAppend(line)
  if not copyWin or not copyWin:IsShown() then return end
  WT.copyText = WT.copyText .. "\n" .. line
  copyBox:SetText(WT.copyText)
  copyBox:SetFocus()
  copyBox:HighlightText()
end

local function sampleText(title, s)
  local keys, out = {}, { title }
  for k in pairs(s) do table.insert(keys, k) end
  table.sort(keys)
  for _, k in ipairs(keys) do out[#out + 1] = ("  %s: %s"):format(k, s[k]) end
  return out
end

-- /wtips probe show: reopen the last results.
function WT.ShowLastProbe()
  if WT.db and WT.db.lastProbeText then
    WT.ShowCopyWindow("Warrior Tips: last probe results", WT.db.lastProbeText)
  else
    WT.Print("no probe results saved yet: run /wtips probe first")
  end
end

function WT.ArmProbe()
  armed = true
  results = { build = select(4, GetBuildInfo()), version = WT.version, outOfCombat = sample() }
  WT.Print(("probe armed (interface %s). Attack something for at least 5 seconds; results print when combat ends.")
    :format(tostring(results.build)))
  if UnitAffectingCombat("player") then WT.Print("you are in combat now; the in-combat check runs in 3 seconds") end
end

local function inCombatSample()
  if not armed or not results then return end
  results.inCombat = sample()
end

WT.On("PLAYER_REGEN_DISABLED", function()
  if armed then C_Timer.After(3, inCombatSample) end
end)

WT.On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
  if armed and results and unit == "player" and UnitAffectingCombat("player") then
    results.castEventSpellId = WT.IsSecret(spellID) and "secret" or "readable"
  end
end)

function WT.OnProbeFightEnd()
  if not armed or not results then return end
  armed = false
  C_Timer.After(1.5, function()
    results.afterCombatMeter = C_DamageMeter and check(C_DamageMeter.GetCombatSessionSourceFromType,
      Enum.DamageMeterSessionType.Current, Enum.DamageMeterType.DamageDone, UnitGUID("player")) or "missing"
    if not results.inCombat then
      WT.Print("probe: combat was too short for the in-combat check. Run /wtips probe and try again.")
      return
    end
    local _, kind = IsInInstance()
    local out = { ("Warrior Tips v%s, interface %s, instance: %s"):format(tostring(WT.version), tostring(results.build), tostring(kind)) }
    for _, l in ipairs(sampleText("probe results, in combat:", results.inCombat)) do out[#out + 1] = l end
    out[#out + 1] = "  Own cast events (spell id): " .. (results.castEventSpellId or "no casts seen")
    out[#out + 1] = "  Damage meter after combat: " .. results.afterCombatMeter
    WT.db.lastProbe = results
    WT.db.lastProbeText = table.concat(out, "\n")
    WT.ShowCopyWindow("Warrior Tips: probe results", table.concat(out, "\n"))
    WT.Print("probe results are in the copy window (also saved in your SavedVariables).")
  end)
end
