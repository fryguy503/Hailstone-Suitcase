local hs = require("hailstone")
local mq = require("mq")

local requests = {}
local requestScope, requestZone
local scopeHost, scopePort, scopeWorld, scopeName, scopeKey
local scopeZoneId, scopeSpawn, scopeZone
local firstPoll = true

local function scope()
  local player, server = hs.player(), hs.server()
  if not player or not player.in_zone or not player.name or player.name == "" or not server then return nil end
  local host, port, world = server.host or server.world_host or "", server.port or "", server.world or ""
  if host ~= scopeHost or port ~= scopePort or world ~= scopeWorld or player.name ~= scopeName then
    scopeHost, scopePort, scopeWorld, scopeName = host, port, world, player.name
    scopeKey = (host .. "|" .. tostring(port) .. "|" .. world .. "|" .. scopeName):lower()
  end
  if not scopeZone or player.zone_id ~= scopeZoneId or player.spawn_id ~= scopeSpawn then
    scopeZoneId, scopeSpawn = player.zone_id, player.spawn_id
    scopeZone = tostring(scopeZoneId) .. ":" .. tostring(scopeSpawn)
  end
  return scopeKey, scopeZone
end

local function filename(key)
  local hash = 0xcbf29ce484222325
  for index = 1, #key do hash = (hash ~ key:byte(index)) * 0x100000001b3 end
  return string.format("%s/suitcase-%016x.lua", mq.configDir, hash)
end

local function reply(message)
  hs.chat("Suitcase: " .. message, 15)
end

hs.ui_function("player_state", hs.player)
hs.ui_function("report_result", reply)

local function window_state(name)
  return mq.TLO.Window(name).Open()
end

hs.ui_function("window_state", window_state)
hs.ui_function("window_blocker", function(names)
  if type(names) ~= "table" or #names == 0 then return -1 end
  for index = 1, #names do
    local name = names[index]
    if type(name) ~= "string" then return -1 end
    local ok, open = pcall(window_state, name)
    if not ok or type(open) ~= "boolean" then return -1 end
    if open then return index end
  end
  return 0
end)

hs.ui_function("inspect_saved", function(id, configuration)
  if type(id) ~= "number" or id % 1 ~= 0 or id < 1 or id > 0xffffffff or not scope() then return false end
  local augments = {}
  if type(configuration) == "string" and configuration:match("^%d+:%d+:%d+:%d+:%d+:%d+$") then
    for value in configuration:gmatch("%d+") do
      local augment = tonumber(value)
      augments[#augments + 1] = augment and augment <= 0xffffffff and augment or 0
    end
  end
  hs.inspect_item(id, augments)
  return true
end)

local function item_configuration(at, ids)
  local item = mq.TLO.Me.Inventory(at.slot)
  if at.sub >= 0 then item = item.Item(at.sub + 1) end
  -- Earlier Hailstone builds lack Augs/AugSlot. Only record a fingerprint if every socket is known.
  local id = item.ID()
  if type(id) ~= "number" or id <= 0 or type(item.Augs()) ~= "number" then return nil end
  for number = 1, 6 do
    local socket = item.AugSlot(number)
    local empty = socket.Empty()
    if empty == true then
      ids[number] = 0
    elseif empty == false then
      local id = socket.Item.ID()
      if type(id) ~= "number" or id <= 0 then return nil end
      ids[number] = id
    else
      return nil
    end
  end
  return table.concat(ids, ":")
end

hs.ui_function("item_configurations", function(places)
  local configurations, ids = {}, {}
  for index, at in ipairs(places) do
    local ok, configuration = pcall(item_configuration, at, ids)
    configurations[index] = ok and configuration or ""
  end
  return configurations
end)

local function read_profile(key)
  local read, errorText = loadfile(filename(key))
  if not read then return {key = key, invalid = not tostring(errorText):match("^cannot open ")} end
  local value = read()
  if type(value) == "table" and value.scope == key and value.version == 1 then return {key = key, data = value} end
  return {key = key, invalid = true}
end

hs.ui_function("profile_state", function(previous)
  local key = scope()
  if not key or key == previous then return key and {key = key} end
  return read_profile(key)
end)

hs.ui_function("save_profile", function(key, data)
  if not key or key ~= scope() or type(data) ~= "table" then return false end
  data.scope, data.version = key, 1
  return pcall(mq.pickle, filename(key), data)
end)

local function pending_requests(key, zone)
  if key ~= requestScope or #requests == 0 then return nil end
  local pending = requests
  requests = {}
  if requestZone == zone then return pending end
end

hs.ui_function("take_requests", function(key)
  local active, zone = scope()
  return active and key == active and pending_requests(key, zone) or {}
end)

-- The UI can distinguish a stopped bridge (nil), a missing player (0), and an unchanged profile (false).
hs.ui_function("poll_state", function(previous)
  local key, zone = scope()
  if not key then return 0 end
  if firstPoll or key ~= previous then
    firstPoll = false
    return read_profile(key)
  end
  local pending = pending_requests(key, zone)
  return pending and {requests = pending} or false
end)

local function request(...)
  local key, zone = scope()
  if not key then return reply("Enter the world before using equipment sets.") end
  if key ~= requestScope or zone ~= requestZone then
    requestScope, requestZone, requests = key, zone, {}
  end
  if #requests < 16 then requests[#requests + 1] = table.concat({...}, " ") end
end

for _, cmd in ipairs({"/suitcase", "/equipset", "/suit"}) do
  pcall(mq.bind, cmd, request)
end

pcall(hs.menu, "Suitcase", "/suitcase")
