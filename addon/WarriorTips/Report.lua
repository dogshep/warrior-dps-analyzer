-- Warrior Tips: a short report card in chat after a fight.
--
-- Built from Blizzard's own damage meter (C_DamageMeter), which is secret in
-- combat but readable once combat ends, plus what the live tips saw.
-- The rules mirror the web analyzer (web/js/analyze.js) where the data allows.

local _, WT = ...

local function fmtTime(sec)
  sec = math.floor(sec + 0.5)
  return ("%d:%02d"):format(math.floor(sec / 60), sec % 60)
end

local function spellName(id)
  local name = WT.Read(C_Spell.GetSpellName, id)
  return name or ("spell " .. tostring(id))
end

-- Player's damage by spell for the fight that just ended, or nil plus a reason.
local function meterBreakdown()
  if not C_DamageMeter then return nil, "this client has no damage meter API" end
  local ok, available, why = pcall(C_DamageMeter.IsDamageMeterAvailable)
  if ok and available == false then return nil, why ~= "" and why or "the damage meter is off" end
  local src = WT.Read(C_DamageMeter.GetCombatSessionSourceFromType,
    Enum.DamageMeterSessionType.Current, Enum.DamageMeterType.DamageDone, UnitGUID("player"))
  if type(src) ~= "table" or type(src.combatSpells) ~= "table" then return nil, "no meter data for this fight" end
  local total = src.totalAmount
  if WT.IsSecret(total) or not total or total <= 0 then return nil, "meter data still hidden" end
  -- The meter can list one spell under several ids (Windfury Totem): merge by name.
  local spells, byName = {}, {}
  for _, s in ipairs(src.combatSpells) do
    if not WT.IsSecret(s.totalAmount) and not WT.IsSecret(s.spellID) and s.totalAmount > 0 then
      local name = spellName(s.spellID)
      local e = byName[name]
      if e then e.amount = e.amount + s.totalAmount
      else e = { id = s.spellID, name = name, amount = s.totalAmount }; byName[name] = e; table.insert(spells, e) end
    end
  end
  table.sort(spells, function(a, b) return a.amount > b.amount end)
  return { total = total, spells = spells }
end

-- "1 cast", "3 casts"
local function count(n, word) return ("%d %s%s"):format(n, word, n == 1 and "" or "s") end

local function castsOf(f, name)
  local id = WT.spells[name]
  return id and f.casts[id] or 0
end

-- Used during the fight? Our own casts are readable on Forever; fall back to the cooldown start.
local function usedDuring(name, f)
  if castsOf(f, name) > 0 then return true end
  local start = WT.CooldownStart(name)
  if start == nil then return next(f.casts) and false or nil end
  return start > 0 and start >= f.start - 1
end

---------------------------------------------------------------------------
-- The report card window: opens after a fight, closes with Escape or the X,
-- and can be dragged. The last card is kept so /wtips report show can reopen it.
---------------------------------------------------------------------------
local win, body
local RW, RPAD = 440, 16

local function buildWindow()
  win = CreateFrame("Frame", "WarriorTipsReport", UIParent, "BackdropTemplate")
  win:SetSize(RW, 120)
  win:SetPoint("CENTER", 0, 120)
  win:SetFrameStrata("DIALOG")
  win:SetMovable(true)
  win:EnableMouse(true)
  win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", win.StartMoving)
  win:SetScript("OnDragStop", win.StopMovingOrSizing)
  win:SetClampedToScreen(true)
  if win.SetBackdrop then
    win:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
    win:SetBackdropColor(0.06, 0.06, 0.08, 0.95)
    win:SetBackdropBorderColor(0.78, 0.61, 0.43, 1)
  end
  if UISpecialFrames then table.insert(UISpecialFrames, "WarriorTipsReport") end
  win.title = win:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  win.title:SetPoint("TOPLEFT", RPAD, -14)
  win.title:SetTextColor(0.78, 0.61, 0.43)
  local close = CreateFrame("Button", nil, win, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", -4, -4)
  close:SetScript("OnClick", function() win:Hide() end)
  body = win:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  body:SetPoint("TOPLEFT", RPAD, -44)
  body:SetWidth(RW - 2 * RPAD)
  body:SetJustifyH("LEFT")
  body:SetSpacing(4)
  win:Hide()
end

-- Draw a card. Falls back to chat if the window cannot be built.
local function drawCard(card)
  if not win then
    local ok = pcall(buildWindow)
    if not ok then win = nil end
  end
  if not win then
    for _, l in ipairs(card.lines) do WT.Print(l) end
    for i, a in ipairs(card.advice) do WT.Print(("Next time %d: %s"):format(i, a)) end
    return
  end
  local text = {}
  for _, l in ipairs(card.lines) do text[#text + 1] = l end
  if #card.advice > 0 then text[#text + 1] = ""; text[#text + 1] = "|cffffd100Next time:|r" end
  for i, a in ipairs(card.advice) do text[#text + 1] = ("|cffffd100%d.|r %s"):format(i, a) end
  win.title:SetText("Warrior Tips: " .. card.title)
  body:SetText(table.concat(text, "\n"))
  win:SetHeight(44 + (body:GetStringHeight() or 60) + 20)
  win:Show()
end

function WT.ShowReport(title, lines, advice)
  WT.lastReport = { title = title, lines = lines, advice = advice }
  drawCard(WT.lastReport)
end

function WT.ReopenReport()
  if WT.lastReport then drawCard(WT.lastReport) else WT.Print("no report card yet: finish a fight first") end
end

-- Main attacks on a short cooldown: how many casts out of how many possible.
local MAIN_ATTACKS = { "Bloodthirst", "Mortal Strike", "Whirlwind" }
local debugReport   -- defined below
local function report(f)
  local dur = f.stop - f.start
  local lines, advice = {}, {}
  -- Cast counts are only trustworthy if every cast showed its spell id. When
  -- the game hid some (or all) of them, skip judgements built on counts.
  local noCastData = #f.castTimes == 0
  local countsUnreliable = noCastData or (f.hiddenCasts or 0) > 0

  local meter, why = meterBreakdown()
  if meter then
    local parts = {}
    for i = 1, math.min(2, #meter.spells) do
      local s = meter.spells[i]
      table.insert(parts, ("%s %d%%"):format(s.name, math.floor(s.amount / meter.total * 100 + 0.5)))
    end
    table.insert(lines, ("%s%s, %d DPS. %s"):format(f.boss and "Boss fight " or "Fight ", fmtTime(dur),
      math.floor(meter.total / math.max(dur, 1)), table.concat(parts, ", ")))
  else
    table.insert(lines, ("%s%s (no damage breakdown: %s)"):format(f.boss and "Boss fight " or "Fight ", fmtTime(dur), why))
  end

  -- Execute phase: how many Executes from the first Execute window to the end.
  if f.execStart then
    local execDur = f.stop - f.execStart
    table.insert(lines, ("Execute phase %ds: %s."):format(math.floor(execDur + 0.5), count(f.execCasts, "Execute")))
    if f.execCasts == 0 and execDur > 4 and not countsUnreliable then
      table.insert(advice, "The Execute phase came but you never cast Execute. Below 20% it is your main button.")
    end
  end

  -- Gaps with no cast at all. Moving explains some, so only long ones count.
  local idleSec, longest, longestAt = 0, 0, 0
  if dur > 20 and not noCastData then
    -- The fight start and end count as casts, so a long silence at either end shows up too.
    local times = { f.start }
    for _, t in ipairs(f.castTimes) do times[#times + 1] = t end
    times[#times + 1] = f.stop
    for i = 2, #times do
      local g = times[i] - times[i - 1]
      if g >= 4 then idleSec = idleSec + g end
      if g > longest then longest, longestAt = g, times[i - 1] - f.start end
    end
  end
  -- Mostly idle: you were in combat but not fighting. Judging cooldown use on
  -- that would only repeat the same point, so say it once and skip the rest.
  local mostlyIdle = idleSec / math.max(dur, 1) > 0.4
  if mostlyIdle then
    table.insert(advice, ("In combat for %s but you were not casting for about %ds (longest %ds, at %s). If that was not a fight you meant to take, ignore this card."):format(
      fmtTime(dur), math.floor(idleSec + 0.5), math.floor(longest + 0.5), fmtTime(longestAt)))
  end

  -- Main attacks, judged outside the Execute phase only.
  local active = (f.execStart or f.stop) - f.start
  if active > 30 and not mostlyIdle and not countsUnreliable then
    for _, name in ipairs(MAIN_ATTACKS) do
      local n, len = castsOf(f, name), WT.CooldownLength(name)
      if n > 0 and len then
        local possible = math.floor(active / len) + 1
        if n / possible < 0.7 then
          table.insert(advice, ("%s: %s, about %d possible. Press it the moment it comes off cooldown.")
            :format(name, count(n, "cast"), possible))
        end
      end
    end
  end

  -- Cooldowns: only judged on bosses (dungeon trash pace decides whether they are back).
  if f.boss and f.readyAtPull and not countsUnreliable then
    for _, name in ipairs({ "Death Wish", "Recklessness" }) do
      if f.readyAtPull[name] then
        local used = usedDuring(name, f)
        if used == false then
          table.insert(advice, name .. " was ready on this boss and not used.")
        elseif used then
          table.insert(lines, ("%s used%s."):format(name,
            castsOf(f, name) > 1 and (" " .. castsOf(f, name) .. " times") or ""))
        end
      end
    end
  end

  if f.rageSamples > 8 then
    local pct = f.rageCapped / f.rageSamples
    if pct > 0.08 then
      table.insert(advice, ("You sat at %d+ rage %d%% of the fight. Queue Heroic Strike (Cleave on packs) when rage is high.")
        :format(WT.db.rageCap, math.floor(pct * 100 + 0.5)))
    end
  end

  if f.shoutMissing > 0 and dur > 20 and f.shoutMissing / dur > 0.1 then
    table.insert(advice, ("Battle Shout was down for about %ds. Refresh it before it drops."):format(math.floor(f.shoutMissing)))
  end

  if idleSec > 0 and not mostlyIdle and idleSec / dur > 0.1 then
    table.insert(advice, ("You went about %ds without casting anything (longest %ds, at %s). If you were not moving, keep a button pressed."):format(
      math.floor(idleSec + 0.5), math.floor(longest + 0.5), fmtTime(longestAt)))
  end

  -- Most important first; a card with six things to fix helps nobody.
  while #advice > 3 do table.remove(advice) end
  if countsUnreliable then
    lines[#lines + 1] = "|cff888888No readable casts this fight (the game can hide them, e.g. in PvP), so cast-based advice is skipped.|r"
  elseif #advice == 0 and meter then
    lines[#lines + 1] = "Nothing big to fix this fight."
  end

  WT.ShowReport(f.boss and "Boss fight report" or "Fight report", lines, advice)
  if WT.debug then debugReport(f, meter) end
end

-- Debug mode: everything the addon saw, whatever the fight.
function debugReport(f, meter)
  local P = function(s) WT.Print("|cff88ccff[debug]|r " .. s); if WT.CopyAppend then WT.CopyAppend("[debug] " .. s) end end
  local dur = f.stop - f.start
  P(("fight %.1fs, boss %s, tips shown: %s"):format(dur, tostring(f.boss or false),
    #f.tips > 0 and table.concat(f.tips, ", ") or "none"))
  if meter then
    local parts = {}
    for _, s in ipairs(meter.spells) do
      parts[#parts + 1] = ("%s %d (%d%%)"):format(s.name, s.amount, math.floor(s.amount / meter.total * 100 + 0.5))
    end
    P("damage: " .. table.concat(parts, ", "))
  end
  local casts = {}
  for id, n in pairs(f.casts) do casts[#casts + 1] = { name = spellName(id), n = n } end
  table.sort(casts, function(a, b) return a.n > b.n end)
  local parts = {}
  for _, c in ipairs(casts) do parts[#parts + 1] = c.name .. " " .. c.n end
  P("casts: " .. (#parts > 0 and table.concat(parts, ", ") or "none seen"))
  local execAt = f.execStart or f.execStartAny
  P(execAt and ("execute phase from %.0fs (%s target), %s"):format(execAt - f.start,
    f.execStart and "boss/elite" or "normal", count(f.execCasts, "Execute")) or "execute phase: not seen")
  local active = (execAt or f.stop) - f.start
  for _, name in ipairs(MAIN_ATTACKS) do
    if WT.Knows(name) then
      local len = WT.CooldownLength(name)
      P(("%s: %s, about %d possible in %.0fs (cooldown %ss)"):format(name, count(castsOf(f, name), "cast"),
        math.floor(active / len) + 1, active, tostring(len)))
    end
  end
  for _, name in ipairs(WT.BIG_COOLDOWNS) do
    if WT.Knows(name) then
      local atPull = f.pullReady[name]
      local now = WT.CooldownLeftTracked(name)
      P(("%s: at pull %s, used %s, now %s, length %ss"):format(name,
        atPull == nil and "unknown" or atPull == 0 and "ready" or ("%ds left"):format(atPull),
        count(castsOf(f, name), "time"), now == nil and "unknown" or now == 0 and "ready" or ("%ds left"):format(now),
        tostring(WT.CooldownLength(name))))
    end
  end
  if (f.hiddenCasts or 0) > 0 then P(("%d casts had a hidden spell id"):format(f.hiddenCasts)) end
  if f.rageSamples > 0 then
    P(("rage readable: %d samples, %d at the cap"):format(f.rageSamples, f.rageCapped))
  else
    P("rage secret all fight; indicator " .. (f.rageIndicator and "drawn" or "not drawn"))
  end
  local m = f.meleeStats
  if m then
    P(("melee range checks (%.2fs each): in range %d, out of range %d, unreadable %d, no attackable target %d, no melee spell %d; line shown for %.1fs, option %s, checked with %s")
      :format(0.25, m.inRange, m.out, m.unreadable, m.noTarget, m.noSpell, f.meleeOut or 0, WT.db.tips.melee and "on" or "off", select(2, WT.MeleeSpell()) or "nothing"))
  end
  P(("Battle Shout: %s, down about %ds"):format(f.shoutSource or "not tracked", math.floor(f.shoutMissing)))
end

function WT.OnFightEnd(f)
  if WT.OnProbeFightEnd then WT.OnProbeFightEnd(f) end
  local db = WT.db
  if not db or not WT.isWarrior then return end
  local dur = f.stop - f.start
  if not WT.debug then
    -- PvP is not what the card judges (Execute, cooldowns, cast counts).
    local _, kind = IsInInstance()
    if kind == "pvp" or kind == "arena" then return end
    if db.report == "off" then return end
    if db.report == "boss" and not f.boss then return end
    if dur < 15 then return end
  end
  -- The meter needs a moment after combat to settle.
  C_Timer.After(1.5, function()
    local ok, err = pcall(report, f)
    if not ok and WT.debug then WT.Print("report error: " .. tostring(err)) end
  end)
end
