local Plan = dofile("ui/modern/lib/suitcase_plan.lua")
local Sets = dofile("ui/modern/lib/suitcase_sets.lua")
local gear = {id = 49, serial = "Fixture-49", name = "Headpiece", equipSlots = 1 << 2, size = 1}

local function carried(slot)
  return {where = "carried", item = gear, slot = slot, sub = -1, place = "i:" .. slot}
end

local f = {time = 0, prepared = 0, planned = 0, refreshes = 0, sidebarScroll = 0, previewScroll = 0}
local sets = {}
for index = 1, 24 do
  sets[index] = {id = index, name = "Fixture Set " .. index, targets = {[2] = Plan.capture(gear)}}
end
for _, slot in ipairs({0, 1, 3, 4, 5}) do
  sets[24].targets[slot] = {id = 999 + slot, name = "Missing " .. slot}
end
local recorded = {rows = {carried(23)}}
local function noop() end
local runtime = {
  running = function() return false end,
  status = function() return {running = false} end,
  reset = noop,
  release_snapshot = noop,
  snapshot = function(fresh)
    if fresh then
      f.refreshes = f.refreshes + 1
      return {rows = {carried(24)}}
    end
    return recorded
  end,
}
local owner = {
  poll_state = function(previous)
    if previous then return false end
    return {key = "character", data = {sets = sets, selected = 1}}
  end,
  take_requests = function() return {""} end,
  save_profile = function() return true end,
}
local API = {
  assets = {ItemIcon = noop}, plugins = {Get = function() return owner end},
  session = {InGame = function() return true end},
  inventory = {ClickSlot = function(slot, sub, click)
    f.inspected = {slot, sub, click}
    return true
  end},
}
local function child()
  return f.children[#f.children]
end
local function scroll()
  if child() == "##suitcase-sets" then return f.sidebarScroll end
  if child() == "##suitcase-preview" then return f.previewScroll end
  return 0
end
local function height()
  if child() == "##suitcase-sets" then return 94 end
  if child() == "##suitcase-preview" then return f.list and 61 or 400 end
  return 450
end
local ui = setmetatable({
  Mouse = {Right = 1},
  window = function(name, draw) assert(name == "Suitcase"); f.draw = draw end,
  GetTime = function() return f.time end,
  GetIO = function() return {} end,
  GetCursorScreenPos = function() return 0, -scroll() end,
  GetContentRegionAvail = function() return child() == "##suitcase-sets" and 140 or 620, height() end,
  GetWindowSize = function() return 620, height() end,
  GetScrollY = scroll,
  BeginChild = function(name) f.children[#f.children + 1] = name; return true end,
  EndChild = function() assert(table.remove(f.children)) end,
  Dummy = function(_, extent) local name = child(); if name then f.extents[name] = extent end end,
  IsItemHovered = function() return f.lastHit == f.hover and f.hover ~= nil end,
  IsItemClicked = function() return f.lastHit == f.rightClick and f.rightClick ~= nil end,
  IsMouseDown = function() return false end,
  SetTooltip = function(text) f.tooltips[#f.tooltips + 1] = text end,
}, {__index = function() return noop end})
local T = {
  color = setmetatable({}, {__index = function() return {1, 1, 1, 1} end}),
  font = {tiny = 2, small = 3, normal = 5, large = 6},
  Text = function(_, _, text) f.labels[text] = true end,
  Fit = function(text) return text end,
  Hit = function(id) f.lastHit = id; f.hits[id] = true; return f.click == id end,
  Button = function(id) f.lastHit = id; return f.click == id end,
  Icon = noop, HoverFx = noop, TakeRightClick = noop,
}
local hud = {T = T, Dialog = function(_, _, _, draw) draw(0, 0, 620, 450, 1) end}
local measuredPlan = setmetatable({
  prepare = function(snapshot) f.prepared = f.prepared + 1; return Plan.prepare(snapshot) end,
  plan = function(snapshot, targets, prepared)
    f.planned = f.planned + 1
    assert(prepared ~= nil)
    return Plan.plan(snapshot, targets, prepared)
  end,
}, {__index = Plan})
local modules = {hud = hud, suitcase_plan = measuredPlan, suitcase_sets = Sets,
  suitcase_runtime = {new = function() return runtime end}}
local env = setmetatable({ui = ui, hs = {UI = API}, dofile = function(path)
  return assert(modules[path:match("^lib/(.-)%.lua$")])
end}, {__index = function(_, name)
  assert(name ~= "eq", "the current host only provides hs.UI")
  return _G[name]
end})
assert(loadfile("ui/modern/suitcase.lua", "t", env))()

local function draw()
  f.hits, f.labels, f.extents, f.tooltips, f.children = {}, {}, {}, {}, {}
  f.lastHit = nil
  f.draw()
  assert(#f.children == 0)
  f.time = f.time + 0.02
end

draw()
assert(f.prepared == 1 and f.planned == 3)
assert(f.hits["##suitcase-set1"] and not f.hits["##suitcase-set24"])
assert(f.extents["##suitcase-sets"] == 24 * 47)
assert(#f.tooltips == 0)

f.hover = "##suitcase-slot2"
draw()
assert(f.tooltips[1] == "Head\nHeadpiece\nInventory slot 1\nRight-click to inspect")
f.rightClick = f.hover
draw()
assert(f.refreshes == 1 and f.inspected[1] == 24 and f.inspected[3] == "rightheld")
f.rightClick, f.hover = nil, nil

f.sidebarScroll, f.click = 22 * 47, "##suitcase-set24"
draw()
assert(f.hits["##suitcase-set24"] and not f.hits["##suitcase-set1"])
assert(f.labels["6 slots to change"] and f.prepared == 1 and f.planned == 6)
assert(f.extents["##suitcase-sets"] == 24 * 47)
f.list, f.click = true, "##suitcase-list"
draw()
assert(f.hits["##suitcase-row0"] and not f.hits["##suitcase-row5"])
assert(f.extents["##suitcase-preview"] == 24 + 6 * 30)
f.previewScroll, f.click = 114, nil
draw()
assert(f.hits["##suitcase-row5"] and not f.hits["##suitcase-row0"])
assert(f.extents["##suitcase-preview"] == 24 + 6 * 30)

print("Suitcase preview clipping, selection, tooltip and moved-item inspection passed.")
