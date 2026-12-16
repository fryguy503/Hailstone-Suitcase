local Runtime = dofile("ui/modern/lib/suitcase_runtime.lua")
local Plan = dofile("ui/modern/lib/suitcase_plan.lua")

local function key(slot, sub)
  return "i:" .. slot .. (sub and sub >= 0 and ":" .. sub or "")
end

local function item(id, name, extra)
  local result = {id = id, name = name, serial = "HS" .. id, count = 1, size = 1,
    type = 10, equipSlots = 1 << 2, usable = true, tradeskill = false, bagSlots = 0}
  for k, v in pairs(extra or {}) do result[k] = v end
  return result
end

local function fixture(peek)
  local f = {time = 1, revision = 1, messages = {}, windows = {}, clicks = 0,
    snapshotReads = 0, cursorReads = 0, blockerCalls = 0, windowCalls = 0, configurationRequests = {},
    player = {name = "Tester", zone_id = 1, spawn_id = 100, cur_hp = 100, in_zone = true},
    gear = {["i:23"] = item(90, "Pack", {bagSlots = 3}), ["i:2"] = item(1, "Old Helmet"),
      ["i:23:0"] = item(2, "New Helmet")}}

  local function swap(slot, sub)
    local place = key(slot, sub)
    f.gear["i:33"], f.gear[place] = f.gear[place], f.gear["i:33"]
    f.revision = f.revision + 1
  end

  local inventory = {
    AllItems = function()
      f.snapshotReads = f.snapshotReads + 1
      local rows = {{where = "bank", slot = 0, item = item(5, "Bank Only"), place = "b:0"}}
      for place, held in pairs(f.gear) do
        local slot, sub = place:match("i:(%d+):?(%d*)")
        slot, sub = tonumber(slot), tonumber(sub) or -1
        if slot ~= 33 then
          local observed = {}
          for k, v in pairs(held) do observed[k] = v end
          rows[#rows + 1] = {where = slot < 23 and "worn" or "carried", slot = slot, sub = sub,
            bag = sub >= 0 and "Pack" or nil, item = observed, place = place}
        end
      end
      return rows
    end,
    InventorySpace = function() return 2, 6 end,
    ItemsRevision = function() return f.revision end,
    Item = function(slot, sub)
      if slot == 33 then f.cursorReads = f.cursorReads + 1 end
      local held = f.gear[key(slot, sub)]
      if held then return {id = held.id, name = held.name, count = held.count} end
    end,
    ItemJob = function() return f.otherJob end,
    HasSlot = function() return true end,
    CanPlace = function() return not f.noPlacement end,
    ClickSlot = function(slot, sub)
      f.clicks = f.clicks + 1
      local held = f.gear[key(slot, sub)]
      if not f.gear["i:33"] and held and held.stackable and held.count > 1 then
        f.quantity = {slot, sub, held.count}
        f.windows.QuantityWnd = true
      elseif f.confirmAttune and slot < 23 then
        f.windows.ConfirmationDialogBox = true
      else
        swap(slot, sub)
      end
      return true
    end,
  }
  local api = {
    inventory = inventory,
    session = {InGame = function() return f.player.in_zone end},
    character = {Name = function() return f.player.name end},
    windows = {
      Shown = function(name) return f.windows[name] end,
      Text = function() return tostring(f.quantity[3]), true end,
      ChildState = function() return nil, nil, f.quantity[3], f.quantity[3] + 1 end,
      Button = function(window, button)
        assert(window == "QuantityWnd" and button == "QTYW_Accept_Button")
        swap(f.quantity[1], f.quantity[2])
        f.quantity, f.windows.QuantityWnd = nil, nil
        return true
      end,
    },
  }
  if peek then
    api.Supports = function(module, member) return module == "windows" and member == "PeekShown" end
    inventory.CanPlace = nil -- Optional extension absent on upstream Hailstone.
    api.windows.PeekShown = api.windows.Shown
    api.windows.Shown = function() error("Suitcase must not claim QuantityWnd") end
    api.windows.Text = function() return f.quantityText or tostring(f.quantity[3]) end
  end
  f.runtime = Runtime.new(api, {
    GetTime = function() return f.time end,
    GetIO = function() return {shift = f.shift} end,
  }, {
    player_state = function() return f.player end,
    window_blocker = function(names)
      if not f.useBatch then return nil end
      f.blockerCalls = f.blockerCalls + 1
      assert(#names == 12 and names[1] == "CastingWindow" and names[12] == "RespawnWnd")
      if f.onWindowCheck then f.onWindowCheck() end
      if f.invalidBlocker then return f.invalidBlocker end
      for index, name in ipairs(names) do
        if name == f.unavailableWindow then return -1 end
        if f.windows[name] then return index end
      end
      return 0
    end,
    window_state = function(name)
      f.windowCalls = f.windowCalls + 1
      if name == f.unavailableWindow then return nil end
      return f.windows[name] == true
    end,
    report_result = function(message) f.messages[#f.messages + 1] = message end,
    item_configurations = function(positions)
      local requested = {}
      for _, position in ipairs(positions) do requested[key(position.slot, position.sub)] = true end
      f.configurationRequests[#f.configurationRequests + 1] = requested
      if not f.configurations then return nil end
      local result = {}
      for index, position in ipairs(positions) do
        local held = f.gear[key(position.slot, position.sub)]
        result[index] = held and f.configurations[held.id] or ""
      end
      return result
    end,
  })

  function f.plan(set)
    return Plan.plan(f.runtime.snapshot(), set or {[2] = Plan.capture(f.gear["i:23:0"])})
  end

  function f.pulse(count)
    for _ = 1, count or 1 do
      f.time = f.time + 0.5
      f.runtime.pulse()
    end
  end

  return f
end

local complete = fixture()
local snapshot = complete.runtime.snapshot()
assert(#snapshot.rows == 3 and snapshot.places["i:26"] and not snapshot.places["i:27"])
assert(snapshot.places["i:23:0"].bag.name == "Pack" and snapshot.worn[2].name == "Old Helmet")
for _, row in ipairs(snapshot.rows) do
  if row.place == "i:23:0" then assert(row.bag == "Pack") end
end
assert(complete.runtime.start(complete.plan(), "Test Set"))
complete.pulse(4)
assert(complete.clicks == 3 and complete.gear["i:2"].name == "New Helmet")
assert(complete.gear["i:23:0"].name == "Old Helmet" and not complete.gear["i:33"])
assert(not complete.runtime.status().running and complete.runtime.status().done == 3)
assert(complete.messages[1] == "Equipped Test Set.")

local upstream = fixture(true)
assert(upstream.runtime.start(upstream.plan()))
upstream.pulse(4)
assert(upstream.gear["i:23:0"].name == "Old Helmet" and upstream.gear["i:2"].name == "New Helmet")
assert(not upstream.runtime.status().error and not upstream.runtime.running())

local batched = fixture()
batched.useBatch = true
local planningSnapshot = batched.runtime.snapshot(true)
assert(batched.runtime.start(batched.plan(), "Test Set", planningSnapshot))
assert(batched.snapshotReads == 1 and batched.blockerCalls == 1 and batched.windowCalls == 0)
assert(batched.runtime.running())
local progress = batched.runtime.status()
assert(progress == batched.runtime.status() and progress.done == 0)
batched.runtime.release_snapshot()
assert(batched.runtime.snapshot() == planningSnapshot, "the active job retains its inventory cache")
batched.pulse()
local readsAfterClick = batched.cursorReads
batched.pulse()
assert(batched.cursorReads == readsAfterClick + 1, "a fresh snapshot already has the current cursor item")
assert(batched.runtime.status() ~= progress and batched.runtime.status().done == 1 and progress.done == 0)
batched.pulse(2)
assert(batched.clicks == 3 and not batched.runtime.running() and batched.runtime.status().done == 3)
assert(batched.blockerCalls == 5 and batched.windowCalls == 0, "every due step and final acknowledgment verify windows")
local completedSnapshot = batched.runtime.snapshot()
batched.runtime.release_snapshot()
assert(completedSnapshot ~= batched.runtime.snapshot(), "an idle window can discard the cached inventory")

local changedDuringStart = fixture()
changedDuringStart.useBatch = true
local previousSnapshot = changedDuringStart.runtime.snapshot(true)
local previousPlan = changedDuringStart.plan()
changedDuringStart.onWindowCheck = function()
  changedDuringStart.gear["i:23:0"].serial = "replacement"
  changedDuringStart.revision = changedDuringStart.revision + 1
  changedDuringStart.onWindowCheck = nil
end
assert(changedDuringStart.runtime.start(previousPlan, "Test Set", previousSnapshot))
assert(changedDuringStart.snapshotReads == 2, "a revision changed during the start guards warrants a fresh read")
changedDuringStart.pulse()
assert(changedDuringStart.clicks == 0 and changedDuringStart.runtime.status().error)

local noRevision = fixture()
noRevision.revision = nil
local untracked = noRevision.runtime.snapshot(true)
assert(noRevision.runtime.start(noRevision.plan(), "Test Set", untracked) and noRevision.snapshotReads == 3,
  "an unavailable revision cannot authorize reuse")

local busy = fixture()
busy.player.casting_spell_id = 1
assert(not busy.runtime.start(busy.plan()) and busy.clicks == 0)
busy.player.casting_spell_id = 0
busy.otherJob = 0
assert(not busy.runtime.start(busy.plan()) and busy.clicks == 0)
busy.otherJob = nil
assert(busy.runtime.start(busy.plan()))
busy.shift = true
busy.pulse()
assert(busy.runtime.status().message:match("Release") and busy.clicks == 0)
busy.shift = false
busy.pulse()
busy.gear["i:2"] = item(3, "Unexpected Helmet")
busy.revision = busy.revision + 1
busy.pulse()
assert(not busy.runtime.status().running and busy.runtime.status().error and busy.clicks == 1)
assert(busy.messages[1]:match("no longer matches"))

local unavailable = fixture()
unavailable.unavailableWindow = "QuantityWnd"
local started, why = unavailable.runtime.start(unavailable.plan())
assert(not started and why:match("Window TLO") and unavailable.clicks == 0)
unavailable.unavailableWindow = nil
assert(unavailable.runtime.start(unavailable.plan()))
unavailable.pulse()
unavailable.unavailableWindow = "ConfirmationDialogBox"
unavailable.pulse()
assert(not unavailable.runtime.status().running and unavailable.runtime.status().error and unavailable.clicks == 1)
assert(unavailable.messages[1]:match("Window TLO"))

local batchUnavailable = fixture()
batchUnavailable.useBatch = true
batchUnavailable.invalidBlocker = 13
local batchStarted, batchWhy = batchUnavailable.runtime.start(batchUnavailable.plan())
assert(not batchStarted and batchWhy:match("Window TLO") and batchUnavailable.windowCalls == 0)
batchUnavailable.invalidBlocker = nil
batchUnavailable.windows.TradeWnd = true
batchStarted, batchWhy = batchUnavailable.runtime.start(batchUnavailable.plan())
assert(not batchStarted and batchWhy:match("trading") and batchUnavailable.clicks == 0)
batchUnavailable.windows.TradeWnd = false
assert(batchUnavailable.runtime.start(batchUnavailable.plan()))
batchUnavailable.pulse()
batchUnavailable.unavailableWindow = "LootWnd"
batchUnavailable.pulse()
assert(batchUnavailable.clicks == 1 and batchUnavailable.runtime.status().error and batchUnavailable.windowCalls == 0)
assert(batchUnavailable.messages[1]:match("Window TLO"))

local attune = fixture()
attune.confirmAttune = true
assert(attune.runtime.start(attune.plan()))
attune.pulse(3)
assert(attune.clicks == 2 and attune.windows.ConfirmationDialogBox and attune.gear["i:33"].name == "New Helmet")
assert(attune.messages[1]:match("confirmation"))

local ammo = fixture()
ammo.gear["i:23:1"] = item(7, "Arrows", {count = 100, type = 27, stackable = true, equipSlots = 1 << 22})
assert(ammo.runtime.start(ammo.plan({[22] = Plan.capture(ammo.gear["i:23:1"])})))
ammo.pulse(3)
assert(ammo.gear["i:22"].count == 100 and not ammo.windows.QuantityWnd and not ammo.runtime.status().error)

for _, mismatch in ipairs({false, true}) do
  local stack = fixture(true)
  stack.gear["i:23:1"] = item(7, "Arrows", {count = 100, type = 27, stackable = true, equipSlots = 1 << 22})
  stack.quantityText = mismatch and "99" or "100"
  assert(stack.runtime.start(stack.plan({[22] = Plan.capture(stack.gear["i:23:1"])})))
  stack.pulse(3)
  if mismatch then
    assert(stack.runtime.status().error and stack.windows.QuantityWnd and not stack.gear["i:22"])
  else
    assert(stack.gear["i:22"].count == 100 and not stack.windows.QuantityWnd and not stack.runtime.status().error)
  end
end

local zone = fixture()
assert(zone.runtime.start(zone.plan()))
zone.pulse()
zone.player = {name = "Tester", zone_id = 2, spawn_id = 99, cur_hp = 100, in_zone = true}
zone.pulse()
assert(zone.runtime.status().error and zone.clicks == 1 and zone.messages[1]:match("zone or character changed"))

local canceled = fixture()
assert(canceled.runtime.start(canceled.plan()))
canceled.pulse()
canceled.runtime.cancel("Character changed.")
assert(canceled.runtime.status().error and canceled.messages[1]:match("Character changed"))

local configured = fixture()
configured.configurations = {[1] = "10:0:0:0:0:0", [2] = "20:0:0:0:0:0"}
configured.gear["i:23:1"] = item(45, "Spare Helmet")
local augmented = configured.runtime.snapshot()
assert(augmented.worn[2].configuration == "10:0:0:0:0:0")
assert(augmented.places["i:23:0"].item.configuration == "20:0:0:0:0:0")
assert(configured.runtime.start(configured.plan()))
configured.configurations[2] = "30:0:0:0:0:0"
configured.revision = configured.revision + 1
configured.pulse()
assert(configured.runtime.status().error and configured.clicks == 0)
local requested = configured.configurationRequests[#configured.configurationRequests]
assert(requested["i:2"] and requested["i:23:0"] and requested["i:23"] and not requested["i:23:1"],
  "active reads verify the plan and relevant bag, even when an unrelated wearable is nearby")

local isolated = fixture()
isolated.gear["i:23:1"] = item(45, "Spare Helmet")
isolated.configurations = {[1] = "10:0:0:0:0:0", [45] = "40:0:0:0:0:0", [90] = "90:0:0:0:0:0"}
assert(isolated.runtime.start(isolated.plan()))
assert(isolated.configurationRequests[#isolated.configurationRequests]["i:23:1"])
isolated.pulse()
isolated.shift = true
isolated.configurations[45] = "41:0:0:0:0:0"
isolated.revision = isolated.revision + 1
isolated.pulse()
local jobRequest = isolated.configurationRequests[#isolated.configurationRequests]
assert(isolated.runtime.running() and isolated.runtime.status().done == 1 and isolated.clicks == 1)
assert(jobRequest["i:2"] and jobRequest["i:23"] and not jobRequest["i:23:1"],
  "a due move skips augments from wearables outside its checked places")
local view = isolated.runtime.snapshot()
assert(view.revision == isolated.revision and view.places["i:23:1"].item.configuration == "41:0:0:0:0:0" and
  isolated.configurationRequests[#isolated.configurationRequests]["i:23:1"],
  "the display assembles a complete snapshot even when the job has read that revision")
isolated.shift = false
isolated.configurations[90] = "91:0:0:0:0:0"
isolated.revision = isolated.revision + 1
isolated.pulse()
assert(isolated.runtime.status().error and isolated.clicks == 1,
  "a changed fingerprint on a watched parent bag blocks the next move")

local replacedBag = fixture()
assert(replacedBag.runtime.start(replacedBag.plan()))
replacedBag.pulse()
replacedBag.gear["i:23"].serial = "same bag type, different instance"
replacedBag.revision = replacedBag.revision + 1
replacedBag.pulse()
assert(replacedBag.clicks == 1 and replacedBag.runtime.status().error)

print("Suitcase runtime tests passed")
