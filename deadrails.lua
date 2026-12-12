-- Dead Rails HUD for Matcha: bank code, most valuable loot, nearest mineable ore,
-- and a countdown to night during the day or the next day during the night.
-- Stop and remove all four lines: _G.DeadRailsHUDEnabled = false
-- Restart: run this script again; it enables the HUD automatically.
-- Graphic arrows point relative to camera yaw; no direction text is appended.
-- Loot names and prices are read from live ECS Name and Valuable on every update.
-- Names fall back to EntityName, then the raw model name if client Name is unavailable.
-- Dead NPCs without Valuable retain their replicated Value attribute as a dynamic fallback.
-- ShopProperty, Draggable and Sellable are checked in the replicated ECS using read-only
-- memory access. Unpaid shop stock and objects inside train bounds are skipped.
local env = _G
if env.DeadRailsBankHUD then env.DeadRailsBankHUD.stop() end
env.DeadRailsHUDEnabled = true
local state = { running = true, banks = {}, items = {}, ores = {}, updates = 0 }
env.DeadRailsBankHUD = state
local function active()
    return state.running and env.DeadRailsHUDEnabled == true and env.DeadRailsBankHUD == state
end
local ws = game:GetService("Workspace")
local players = game:GetService("Players")
local function makeLabel(text, color)
    local label = Drawing.new("Text")
    label.Text = text
    label.Position = Vector2.new(10, 60)
    label.Size = 20
    label.Font = 1 -- System (font preview option 2)
    label.Color = color
    label.Outline = true
    label.Center = false
    label.Visible = false
    return label
end
local bankLabel = makeLabel("Bank code: loading...", Color3.fromRGB(255, 220, 70))
local itemLabel = makeLabel("Best item: loading...", Color3.fromRGB(100, 240, 170))
local oreLabel = makeLabel("Nearest ore: loading...", Color3.fromRGB(100, 190, 255))
local timeLabel = makeLabel("Day/night: loading clock...", Color3.fromRGB(220, 180, 255))
state.label, state.itemLabel, state.oreLabel = bankLabel, itemLabel, oreLabel
state.timeLabel = timeLabel
local function layoutLabels()
    local camera = ws:FindFirstChildOfClass("Camera")
    local viewport = camera and camera.ViewportSize
    local y = viewport and math.max(10, viewport.Y-130) or 60
    bankLabel.Position = Vector2.new(44, y)
    itemLabel.Position = Vector2.new(44, y+25)
    oreLabel.Position = Vector2.new(44, y+50)
    timeLabel.Position = Vector2.new(44, y+75)
    return camera, y
end
-- Show all four fixed rows before clock or item discovery can block.
layoutLabels()
bankLabel.Visible, itemLabel.Visible, oreLabel.Visible, timeLabel.Visible = true, true, true, true
local function makeArrow(color)
    local arrow = {}
    for i=1,3 do
        local line = Drawing.new("Line")
        line.Color, line.Thickness, line.Visible = color, 2, false
        arrow[i] = line
    end
    return arrow
end
local arrows = {
    bank=makeArrow(Color3.fromRGB(255, 220, 70)),
    item=makeArrow(Color3.fromRGB(100, 240, 170)),
    ore=makeArrow(Color3.fromRGB(100, 190, 255))
}
state.arrows = arrows
local function hideArrows()
    for _, arrow in pairs(arrows) do
        for _, line in ipairs(arrow) do line.Visible=false end
    end
end
local function drawArrow(arrow, rowY, direction)
    if not direction.x then return end
    local x, y = direction.x, direction.y
    local cx, cy = 23, rowY+10
    local tx, ty = cx+x*9, cy+y*9
    arrow[1].From = Vector2.new(cx-x*8, cy-y*8)
    arrow[1].To = Vector2.new(tx, ty)
    arrow[2].From = Vector2.new(tx, ty)
    arrow[2].To = Vector2.new(tx-x*7-y*5, ty-y*7+x*5)
    arrow[3].From = Vector2.new(tx, ty)
    arrow[3].To = Vector2.new(tx-x*7+y*5, ty-y*7-x*5)
    for _, line in ipairs(arrow) do line.Visible=true end
end
local function horizontalHeading(frame)
    local look = frame.LookVector
    local length = math.sqrt(look.X*look.X+look.Z*look.Z)
    if length < 0.01 then return nil end
    return Vector3.new(look.X/length, 0, look.Z/length)
end
local function targetDirection(origin, target, forward)
    local dx, dz = target.X-origin.X, target.Z-origin.Z
    local length = math.sqrt(dx*dx+dz*dz)
    if length < 1 then return {} end
    local ahead = dx*forward.X+dz*forward.Z
    local side = -dx*forward.Z+dz*forward.X
    return {x=side/length, y=-ahead/length}
end
state.stop = function()
    if not state.running then return end
    state.running = false
    state.enabled = false
    if state.renderConnection then pcall(function() state.renderConnection:Disconnect() end) end
    state.directions = {}
    pcall(function() bankLabel.Visible=false bankLabel:Remove() end)
    pcall(function() itemLabel.Visible=false itemLabel:Remove() end)
    pcall(function() oreLabel.Visible=false oreLabel:Remove() end)
    pcall(function() timeLabel.Visible=false timeLabel:Remove() end)
    for _, arrow in pairs(arrows) do
        for _, line in ipairs(arrow) do pcall(function() line.Visible=false line:Remove() end) end
    end
end

local function scanBanks()
    local result = {}
    local towns = ws:FindFirstChild("Towns")
    if towns then
        for _, town in ipairs(towns:GetChildren()) do
            local buildings = town:FindFirstChild("Buildings")
            if buildings then
                for _, bank in ipairs(buildings:GetChildren()) do
                    pcall(function()
                        local vault = bank:FindFirstChild("Vault")
                        local combo = vault and vault:FindFirstChild("Combination")
                        if not combo or combo.ClassName ~= "IntValue" then return end
                        local door = vault:FindFirstChild("Door")
                        local part = bank:FindFirstChild("VaultFloor") or bank.PrimaryPart
                            or (door and door:FindFirstChild("VaultDoor"))
                        local code = combo.Value
                        local position = part and part.Position
                        if position and type(code) == "number" and code > 0 then
                            result[#result + 1] = {code=tostring(code), position=position, town=town.Name}
                        end
                    end)
                end
            end
        end
    end
    state.banks = result
end

local partClasses = { Part=true, MeshPart=true, UnionOperation=true, WedgePart=true, TrussPart=true }
local function getPart(model)
    local primary = model.PrimaryPart
    if primary then return primary end
    for _, child in ipairs(model:GetChildren()) do
        if partClasses[child.ClassName] then return child end
    end
end

local function itemRoots()
    local roots = {ws}
    for _, folderName in ipairs({"ObjectModels", "RuntimeItems", "RuntimeEntities", "RuntimeEnemies", "NightEnemies"}) do
        local folder = ws:FindFirstChild(folderName)
        if folder then roots[#roots+1] = folder end
    end
    return roots
end
local function validEntity(entity)
    return type(entity) == "number" and entity > 0 and entity < math.huge and entity == math.floor(entity)
end
-- Physical layout validated against live Position, Size and CanCollide.
local PHYSICS_POINTER, PHYSICS_FLAGS = 0x178, 0x1BE
local function readPhysicalStateUnsafe(part)
    local primitive = memory_read("uintptr", part.Address + PHYSICS_POINTER)
    if type(primitive) ~= "number" or primitive < 65536 then return nil end
    local bytes = memory_read("buffer", primitive + 0xD4, 0xFC)
    if type(bytes) ~= "string" or #bytes < 0xFC then return nil end
    local position, size = part.Position, part.Size
    local function float(offset) return string.unpack("<f", bytes, offset - 0xD4 + 1) end
    if math.abs(float(0xD4) - position.X) > 1
        or math.abs(float(0xD8) - position.Y) > 1
        or math.abs(float(0xDC) - position.Z) > 1
        or math.abs(float(0x1C4) - size.X) > 0.02
        or math.abs(float(0x1C8) - size.Y) > 0.02
        or math.abs(float(0x1CC) - size.Z) > 0.02 then return nil end
    local flags = string.byte(bytes, PHYSICS_FLAGS - 0xD4 + 1)
    if (bit32.band(flags, 8) ~= 0) ~= part.CanCollide then return nil end
    return bit32.band(flags, 2) ~= 0, position
end

local function readPhysicalState(part)
    local ok, anchored, position = pcall(readPhysicalStateUnsafe, part)
    if not ok or anchored == nil then return nil end
    return anchored, position
end

-- Read-only Luau table layout, checked before every lookup. ECS IDs and
-- entity-index addresses are discovered for this session, never hardcoded.
local fieldCache, archetypeCache, gcScanned = {}, {}, false
local function pointer(value)
    return type(value) == "number" and value >= 65536 and value < 140737488355328
end
local function hasStringKey(node, key)
    if bit32.band(memory_read("int", node+28), 15) ~= 5 then return false end
    local address = memory_read("uintptr", node+16)
    if not pointer(address) or memory_read("byte", address+1) ~= 5 then return false end
    local length = memory_read("int", address+20)
    return length == #key and memory_read("buffer", address+24, length) == key
end
local function tableField(address, key)
    assert(pointer(address) and memory_read("byte", address+1) == 6, "Invalid ECS table")
    local cached = fieldCache[address]
    if cached and cached[key] then return cached[key] end
    local log = memory_read("byte", address+4)
    assert(log >= 0 and log <= 8, "Unexpected ECS hash size")
    local nodes = memory_read("uintptr", address+0x10)
    assert(pointer(nodes), "ECS hash unavailable")
    for _, entry in ipairs(readtbl(nodes, 2^log)) do
        if entry.key == key and hasStringKey(entry.addr, key) then
            cached = cached or {}
            fieldCache[address] = cached
            cached[key] = entry.addr
            return entry.addr
        end
    end
    error("Missing ECS field: " .. key)
end
local function tablePointer(address, key)
    local node = tableField(address, key)
    assert(memory_read("int", node+12) == 6, "Invalid ECS table field")
    local result = memory_read("uintptr", node)
    assert(pointer(result), "ECS table field unavailable")
    return result
end
local function tableNumber(address, key)
    local node = tableField(address, key)
    assert(memory_read("int", node+12) == 3, "Invalid ECS number field")
    return memory_read("double", node)
end
local function arraySlot(address, index)
    assert(pointer(address) and memory_read("byte", address+1) == 6, "Invalid ECS array")
    local size = memory_read("int", address+8)
    assert(index >= 1 and index == math.floor(index) and index <= size and size <= 1048576,
        "ECS array index unavailable")
    local array = memory_read("uintptr", address+0x18)
    assert(pointer(array), "ECS array unavailable")
    return array+(index-1)*16
end
local function entityRecord(entityIndex, entity)
    assert(validEntity(entity), "Item entity unavailable")
    local sparse = tablePointer(entityIndex, "sparse_array")
    local slot = arraySlot(sparse, entity % 16777216)
    assert(memory_read("int", slot+12) == 6, "ECS entity missing")
    local record = memory_read("uintptr", slot)
    local denseIndex = tableNumber(record, "dense")
    local alive = tableNumber(entityIndex, "alive_count")
    assert(denseIndex >= 1 and denseIndex <= alive, "ECS entity expired")
    local dense = arraySlot(tablePointer(entityIndex, "dense_array"), denseIndex)
    assert(memory_read("int", dense+12) == 3 and memory_read("double", dense) == entity,
        "ECS entity generation changed")
    return record
end
local function scanSharedGC()
    if gcScanned then return end
    assert(active(), "HUD discovery stopped")
    gcScanned = true
    state.discoveryStatus, state.discoveryStartedAt, state.discoveryElapsed = "scanning", tick(), nil
    state.timeMessage = "Day/night: first memory scan..."
    timeLabel.Text = state.timeMessage
    print("DeadRailsBankHUD: first memory scan started")
    task.wait() -- Let the loading rows render before the synchronous scan.
    assert(active(), "HUD discovery stopped")
    local ok, probe = pcall(getgc, {"ShopProperty", "Draggable", "Sellable", "Valuable", "Name",
        "WorldTimeState", "entity_index"})
    assert(active(), "HUD discovery stopped")
    state.discoveryElapsed = tick()-state.discoveryStartedAt
    state.discoveryStatus = ok and type(probe) == "table" and "complete" or "unavailable"
    state.timeMessage = "Day/night: loading clock..."
    timeLabel.Text = state.timeMessage
    print(string.format("DeadRailsBankHUD: first memory scan %s in %.1fs",
        state.discoveryStatus, state.discoveryElapsed))
    if ok and type(probe) == "table" then
        env.__DeadRailsHUDProbe = probe
    else
        state.discoveryDetail = "Component discovery unavailable: " .. tostring(probe)
    end
end
local function initializeECS()
    local samples, seen = {}, {}
    for _, objects in ipairs(itemRoots()) do
        for _, model in ipairs(objects:GetChildren()) do
            if model.ClassName == "Model" then
                local id = model:GetAttribute("entity_client")
                if validEntity(id) and not seen[id] then
                    samples[#samples+1], seen[id] = id, true
                    if #samples >= 3 then break end
                end
            end
        end
        if #samples >= 3 then break end
    end
    assert(#samples > 0, "No replicated ECS sample loaded")
    local function inspect(probes)
        local registries, indices = {}, {}
        for _, probe in ipairs(probes) do
            for _, entry in ipairs(probe) do
                local tag = memory_read("int", entry.addr+12)
                if type(entry.key) ~= "string" or not hasStringKey(entry.addr, entry.key) then
                    -- Heap scanners also report incidental matches; verify each key.
                elseif tag == 3 and (entry.key == "ShopProperty" or entry.key == "Draggable"
                    or entry.key == "Sellable" or entry.key == "Valuable" or entry.key == "Name") then
                    local id, nodes = memory_read("double", entry.addr), entry.tbl
                    if id > 0 and id < 16777216 and id == math.floor(id)
                        and pointer(nodes) and entry.addr >= nodes and (entry.addr-nodes)%32 == 0 then
                        -- Name is jecs.Name in the same component registry as Valuable;
                        -- an unrelated numeric field named Name must never supply its ID.
                        local registry = registries[nodes] or {}
                        registry[entry.key], registries[nodes] = id, registry
                    end
                elseif tag == 6 and entry.key == "entity_index" then
                    indices[#indices+1] = memory_read("uintptr", entry.addr)
                end
            end
        end
        local withoutName
        for nodes, registry in pairs(registries) do
            if registry.ShopProperty and registry.Draggable and registry.Sellable and registry.Valuable then
                for _, entityIndex in ipairs(indices) do
                    local ok = pcall(function()
                        for _, id in ipairs(samples) do entityRecord(entityIndex, id) end
                    end)
                    if ok then
                        local ecs = {index=entityIndex, registry=nodes, shop=registry.ShopProperty,
                            draggable=registry.Draggable, sellable=registry.Sellable,
                            valuable=registry.Valuable, name=registry.Name}
                        if ecs.name then return ecs end
                        withoutName = withoutName or ecs
                    end
                end
            end
        end
        return withoutName
    end
    local probes = {}
    for _, key in ipairs({"__DeadRailsHUDSellProbe", "__DeadRailsHUDProbe", "__DeadRailsShopECSProbe",
        "__DeadRailsECSProbe", "__DeadRailsValuableProbe", "__DeadRailsNamesProbe"}) do
        if type(env[key]) == "table" then probes[#probes+1]=env[key] end
    end
    local ecs = inspect(probes)
    if (not ecs or not ecs.name) and not gcScanned then
        scanSharedGC()
        local probe = env.__DeadRailsHUDProbe
        if type(probe) == "table" then
            probes[#probes+1] = probe
            fieldCache = {}
            ecs = inspect(probes) or ecs
        else
            state.nameRegistryDetail = state.discoveryDetail
        end
    end
    assert(active(), "HUD discovery stopped")
    assert(ecs, "Replicated ECS state unavailable")
    state.ecs = ecs
    state.valueSource = "ECS.Valuable"
    if not ecs.name then
        state.nameRegistryDetail = state.nameRegistryDetail or "ECS.Name component ID unavailable"
    end
end

-- Interactable.setObjectInformation assigns world:get(entity, components.Name)
-- directly to TitleLabel.Text. Read that same string from the current ECS row.
local function readItemName(ecs, entity, record, archetype, columnIndex, row)
    assert(ecs.name, "ECS.Name component ID unavailable")
    assert(columnIndex, "ECS.Name component missing")
    local column = arraySlot(tablePointer(archetype, "columns"), columnIndex)
    assert(memory_read("int", column+12) == 6, "Name column unavailable")
    local slot = arraySlot(memory_read("uintptr", column), row)
    assert(memory_read("int", slot+12) == 5, "Name component is not a string")
    local address = memory_read("uintptr", slot)
    assert(pointer(address) and memory_read("byte", address+1) == 5, "Name string unavailable")
    local length = memory_read("int", address+20)
    assert(length >= 1 and length <= 4096, "Name string length invalid")
    local name = memory_read("buffer", address+24, length)
    assert(type(name) == "string" and #name == length, "Name string read incomplete")
    -- A removal can move rows during a read; reject names from an expired row.
    assert(entityRecord(ecs.index, entity) == record
        and tablePointer(record, "archetype") == archetype and tableNumber(record, "row") == row,
        "ECS name row changed")
    local rowEntity = arraySlot(tablePointer(archetype, "entities"), row)
    assert(memory_read("int", rowEntity+12) == 3 and memory_read("double", rowEntity) == entity,
        "ECS name entity changed")
    return name
end
local function itemName(model, ecs, entity, record, archetype, cached, row)
    local ok, name = pcall(readItemName, ecs, entity, record, archetype, cached.name, row)
    if ok then return name, "ECS.Name" end
    local detail = tostring(name)
    local attrOK, attribute = pcall(function() return model:GetAttribute("EntityName") end)
    if attrOK and type(attribute) == "string" and attribute ~= "" then
        return attribute, "attribute.EntityName", detail
    end
    return model.Name, "model.Name", detail
end
local function itemState(model)
    local ecs = state.ecs
    assert(ecs, "ECS not initialized")
    local entity = model:GetAttribute("entity_client")
    local record = entityRecord(ecs.index, entity)
    local archetype = tablePointer(record, "archetype")
    local cached = archetypeCache[archetype]
    if not cached then
        local types = tablePointer(archetype, "types")
        local size = memory_read("int", types+8)
        assert(size > 0 and size <= 512, "Invalid ECS type list")
        cached = {shop=false, draggable=false, sellable=false}
        for i=1,size do
            local node = arraySlot(types, i)
            local tag = memory_read("int", node+12)
            if tag ~= 0 then
                assert(tag == 3, "Invalid ECS component type")
                local id = memory_read("double", node)
                if id == ecs.draggable then cached.draggable=true end
                if id == ecs.sellable then cached.sellable=true end
                if id == ecs.valuable then cached.valuable=i end
                if id == ecs.name then cached.name=i end
                if id >= 281474976710656 and math.floor(id/16777216)%16777216 == ecs.shop then cached.shop=true end
            end
        end
        archetypeCache[archetype] = cached
    end
    local shop, draggable, sellable = cached.shop, cached.draggable, cached.sellable
    if shop or not draggable or not sellable then return shop, draggable, sellable end
    -- Rows can move when another entity is removed: never cache a row or price.
    local row = tableNumber(record, "row")
    local rowEntity = arraySlot(tablePointer(archetype, "entities"), row)
    assert(memory_read("int", rowEntity+12) == 3 and memory_read("double", rowEntity) == entity,
        "ECS archetype row changed")
    if not cached.valuable then
        -- Preserve NPCs whose corpse price is replicated only as an attribute.
        -- A present Valuable (including zero or invalid data) always owns its price.
        local hum = model:FindFirstChild("Humanoid")
        if hum and hum.Health <= 0 then
            local value = model:GetAttribute("Value")
            if type(value) == "number" and value > 0 and value < math.huge then
                return shop, draggable, sellable, value, nil, "attributeValue",
                    itemName(model, ecs, entity, record, archetype, cached, row)
            end
            if value ~= nil then
                return shop, draggable, sellable, nil, "NPC Value attribute is not positive and finite"
            end
        end
        return shop, draggable, sellable
    end
    local column = arraySlot(tablePointer(archetype, "columns"), cached.valuable)
    assert(memory_read("int", column+12) == 6, "Valuable column unavailable")
    local valueSlot = arraySlot(memory_read("uintptr", column), row)
    if memory_read("int", valueSlot+12) ~= 3 then
        return shop, draggable, sellable, nil, "Valuable component is not numeric"
    end
    local value = memory_read("double", valueSlot)
    if not (value > 0 and value < math.huge) then
        return shop, draggable, sellable, nil, "Valuable component is not positive and finite"
    end
    return shop, draggable, sellable, value, nil, "ECS.Valuable",
        itemName(model, ecs, entity, record, archetype, cached, row)
end

local function scanTrains()
    local trains = {}
    for _, model in ipairs(ws:GetChildren()) do
        local required = model:FindFirstChild("RequiredComponents")
        local base = required and required:FindFirstChild("Base")
        if base and partClasses[base.ClassName] then
            local frame, half = base.CFrame, base.Size * 0.5
            local min, max = -half, half
            for _, groupName in ipairs({"Visual", "Functional", "RequiredComponents"}) do
                local group = model:FindFirstChild(groupName)
                if group then
                    for _, part in ipairs(group:GetDescendants()) do
                        if partClasses[part.ClassName] then
                            local size = part.Size
                            if size.X < 250 and size.Y < 250 and size.Z < 250 then
                                local cf = part.CFrame
                                local center = frame:PointToObjectSpace(part.Position)
                                local right = frame:VectorToObjectSpace(cf.RightVector)
                                local up = frame:VectorToObjectSpace(cf.UpVector)
                                local look = frame:VectorToObjectSpace(cf.LookVector)
                                local extent = Vector3.new(
                                    math.abs(right.X)*size.X + math.abs(up.X)*size.Y + math.abs(look.X)*size.Z,
                                    math.abs(right.Y)*size.X + math.abs(up.Y)*size.Y + math.abs(look.Y)*size.Z,
                                    math.abs(right.Z)*size.X + math.abs(up.Z)*size.Y + math.abs(look.Z)*size.Z) * 0.5
                                min, max = min:Min(center - extent), max:Max(center + extent)
                            end
                        end
                    end
                end
            end
            trains[#trains+1] = {base=base, min=min, max=max}
        end
    end
    state.trains = trains
end

local function insideTrain(position)
    for _, train in ipairs(state.trains or {}) do
        local p = train.base.CFrame:PointToObjectSpace(position)
        local min, max = train.min, train.max
        if p.X >= min.X-1 and p.X <= max.X+1
            and p.Y >= min.Y-1 and p.Y <= max.Y+3
            and p.Z >= min.Z-1 and p.Z <= max.Z+1 then return true end
    end
    return false
end

local function scanItems()
    fieldCache, archetypeCache = {}, {}
    if not state.ecs then initializeECS() end
    local result, count = {}, 0
    local rejected = {anchored=0, train=0, shop=0, notDraggable=0, notSellable=0, noValue=0, invalidValue=0, physics=0, ecs=0}
    state.ecsDetail, state.valueDetail = nil, nil
    local function consider(model, folderAddress, corpse)
        local flagOK, shop, draggable, sellable, value, valueError, valueSource, name, nameSource, nameDetail = pcall(itemState, model)
        if not flagOK then rejected.ecs=rejected.ecs+1 state.ecsDetail=tostring(shop) return end
        if shop then rejected.shop=rejected.shop+1 return end
        if not sellable then rejected.notSellable=rejected.notSellable+1 return end
        if not draggable then rejected.notDraggable=rejected.notDraggable+1 return end
        if not value then
            if valueError then
                rejected.invalidValue=rejected.invalidValue+1 state.valueDetail=valueError
            else rejected.noValue=rejected.noValue+1 end
            return
        end
        local part = corpse and (model:FindFirstChild("HumanoidRootPart") or getPart(model)) or getPart(model)
        if not part then return end
        local anchored, position = readPhysicalState(part)
        if anchored == nil then rejected.physics = rejected.physics+1 return end
        if anchored then rejected.anchored = rejected.anchored+1 return end
        if insideTrain(position) then rejected.train = rejected.train+1 return end
        result[#result+1] = {model=model, key=model.Name, name=corpse and (name .. " corpse") or name, value=value,
            entity=model:GetAttribute("entity_client"), valueSource=valueSource, nameSource=nameSource,
            nameDetail=nameDetail, folderAddress=folderAddress, corpse=corpse}
        count = count+1
    end
    -- Streamed dropped objects also appear directly under Workspace.
    for _, folder in ipairs(itemRoots()) do
            local folderAddress = folder.Address
            for _, model in ipairs(folder:GetChildren()) do
                local ok, err = pcall(function()
                    if model.ClassName ~= "Model" then return end
                    if not validEntity(model:GetAttribute("entity_client")) then return end
                    local hum = model:FindFirstChild("Humanoid")
                    if hum and not (hum.Health <= 0) then return end
                    -- Eligibility and price do not depend on a known object name.
                    consider(model, folderAddress, hum ~= nil)
                end)
                if not ok then rejected.ecs=rejected.ecs+1 state.ecsDetail=tostring(err) end
            end
    end
    state.items, state.itemCount, state.rejected = result, count, rejected
    state.physicsWarning = rejected.physics > 0 and "Physical state unavailable" or nil
    state.ecsWarning = rejected.ecs > 0 and "Item component state unavailable" or nil
end

local function scanOres()
    local result = {}
    local folder = ws:FindFirstChild("Ore")
    if folder then
        -- Ore contains the mineable deposits; loose nuggets use the loot scan.
        for _, model in ipairs(folder:GetDescendants()) do
            if model.ClassName == "Model" then
                local kind, oreName = model:GetAttribute("kind"), model:GetAttribute("ore_name")
                local health = model:FindFirstChild("Health")
                local part = getPart(model)
                if type(kind) == "string" and string.sub(kind, 1, 4) == "Ore."
                    and type(oreName) == "string" and health and part
                    and (health.ClassName == "IntValue" or health.ClassName == "NumberValue")
                    and health.Value > 0 then
                    result[#result+1] = {model=model, key=model.Name,
                        name=(oreName:gsub("(%l)(%u)", "%1 %2")), part=part, health=health,
                        parentAddress=model.Parent.Address}
                end
            end
        end
    end
    state.ores = result
end

-- WorldTimeClock.estimateHour uses this replicated snapshot, not Lighting's
-- remapped visual time. The game defines day as [06:00, 22:00).
local clockColumns, nextClockDiscovery = {}, 0
local function finite(value)
    return type(value) == "number" and value > -math.huge and value < math.huge
end
local function tableBoolean(address, key)
    local node = tableField(address, key)
    assert(memory_read("int", node+12) == 1, "Invalid clock boolean field")
    -- readtbl's converted boolean value is unreliable; read the TValue itself.
    return memory_read("int", node) ~= 0
end
local function clockColumn(archetype, component)
    local types = tablePointer(archetype, "types")
    local cached = clockColumns[archetype]
    if cached and cached.component == component then
        if not cached.column then return nil end
        local slot = arraySlot(types, cached.column)
        if memory_read("int", slot+12) == 3 and memory_read("double", slot) == component then
            return cached.column
        end
    end
    local size = memory_read("int", types+8)
    assert(size >= 0 and size <= 512, "Invalid clock archetype")
    local column
    for i=1,size do
        local slot = arraySlot(types, i)
        if memory_read("int", slot+12) == 3 and memory_read("double", slot) == component then
            column = i
            break
        end
    end
    clockColumns[archetype] = {component=component, column=column}
    return column
end
local function readClockSnapshot(clock)
    local record = entityRecord(clock.index, clock.entity)
    local archetype, row = tablePointer(record, "archetype"), tableNumber(record, "row")
    local columnIndex = clockColumn(archetype, clock.component)
    assert(columnIndex, "WorldTimeState component missing")
    local rowEntity = arraySlot(tablePointer(archetype, "entities"), row)
    assert(memory_read("int", rowEntity+12) == 3 and memory_read("double", rowEntity) == clock.entity,
        "Clock entity row changed")
    local column = arraySlot(tablePointer(archetype, "columns"), columnIndex)
    assert(memory_read("int", column+12) == 6, "Clock column unavailable")
    local slot = arraySlot(memory_read("uintptr", column), row)
    assert(memory_read("int", slot+12) == 6, "Clock snapshot unavailable")
    local address = memory_read("uintptr", slot)
    local version = tableNumber(address, "version")
    local snapshot = {baseHour=tableNumber(address, "baseHour"),
        baseServerTime=tableNumber(address, "baseServerTime"),
        secondsPerGameHour=tableNumber(address, "secondsPerGameHour"),
        timeScale=tableNumber(address, "timeScale"), paused=tableBoolean(address, "paused"), version=version}
    assert(finite(snapshot.baseHour) and finite(snapshot.baseServerTime)
        and finite(snapshot.secondsPerGameHour) and finite(snapshot.timeScale), "Invalid clock numbers")
    assert(tableNumber(address, "version") == version and memory_read("uintptr", slot) == address
        and entityRecord(clock.index, clock.entity) == record
        and tablePointer(record, "archetype") == archetype and tableNumber(record, "row") == row,
        "Clock snapshot changed during read")
    return snapshot
end
local function clockCandidates()
    local registries, indices, seenIndices = {}, {}, {}
    for _, key in ipairs({"__DeadRailsHUDProbe", "__DeadRailsNamesProbe", "__DeadRailsValuableProbe",
        "__DeadRailsDayNightProbe", "__DeadRailsHUDSellProbe", "__DeadRailsShopECSProbe", "__DeadRailsECSProbe"}) do
        local probe = env[key]
        if type(probe) == "table" then
            for _, entry in ipairs(probe) do
                -- Ignore expired cached entries so a fresh probe can recover.
                pcall(function()
                    if type(entry) ~= "table" or not pointer(entry.addr) then return end
                    local tag = memory_read("int", entry.addr+12)
                    if type(entry.key) == "string" and hasStringKey(entry.addr, entry.key) then
                        if tag == 3 and (entry.key == "WorldTimeState" or entry.key == "Valuable") then
                            local component = memory_read("double", entry.addr)
                            if validEntity(component) and component < 16777216 and pointer(entry.tbl)
                                and entry.addr >= entry.tbl and (entry.addr-entry.tbl)%32 == 0 then
                                local registry = registries[entry.tbl] or {}
                                registry[entry.key], registries[entry.tbl] = component, registry
                            end
                        elseif tag == 6 and entry.key == "entity_index" then
                            local index = memory_read("uintptr", entry.addr)
                            if pointer(index) and not seenIndices[index] then
                                indices[#indices+1], seenIndices[index] = index, true
                            end
                        end
                    end
                end)
            end
        end
    end
    local components, seenComponents = {}, {}
    for registry, ids in pairs(registries) do
        if ids.WorldTimeState and ids.Valuable and not seenComponents[ids.WorldTimeState] then
            components[#components+1] = {id=ids.WorldTimeState, registry=registry}
            seenComponents[ids.WorldTimeState] = true
        end
    end
    return components, indices
end
local function findWorldClocks(components, indices)
    assert(#components > 0, "WorldTimeState component discovery unavailable")
    assert(#indices > 0, "World clock entity index unavailable")
    local found, seen = {}, {}
    for _, index in ipairs(indices) do
        pcall(function()
            local alive = tableNumber(index, "alive_count")
            assert(alive >= 0 and alive == math.floor(alive) and alive <= 65536, "Invalid clock entity index")
            local dense, sparse = tablePointer(index, "dense_array"), tablePointer(index, "sparse_array")
            for i=1,alive do
                if i%128 == 0 then
                    task.wait()
                    assert(active(), "Clock discovery stopped")
                end
                -- Streaming can remove another entity while this scan yields.
                -- Reject that row without abandoning the rest of the index.
                pcall(function()
                    local slot = arraySlot(dense, i)
                    if memory_read("int", slot+12) == 3 then
                        local entity = memory_read("double", slot)
                        if validEntity(entity) then
                            local sparseSlot = arraySlot(sparse, entity%16777216)
                            if memory_read("int", sparseSlot+12) == 6 then
                                local record = memory_read("uintptr", sparseSlot)
                                local archetype = tablePointer(record, "archetype")
                                for _, component in ipairs(components) do
                                    if clockColumn(archetype, component.id) then
                                        local clock = {index=index, entity=entity, component=component.id,
                                            registry=component.registry}
                                        if pcall(readClockSnapshot, clock) then
                                            local key = tostring(index) .. ":" .. tostring(entity) .. ":" .. tostring(component.id)
                                            if not seen[key] then found[#found+1], seen[key] = clock, true end
                                        end
                                    end
                                end
                            end
                        end
                    end
                end)
            end
        end)
    end
    return found
end
local function initializeClock()
    -- Reuse verified discoveries across reruns. A fresh scan is shared with
    -- item discovery and runs once only if no usable cached clock remains.
    -- No loaded item or successful loot scan is required.
    local function discover()
        local components, indices = clockCandidates()
        return findWorldClocks(components, indices)
    end
    local ok, found = pcall(discover)
    assert(active(), "Clock discovery stopped")
    if (not ok or #found == 0) and not gcScanned then
        scanSharedGC()
        fieldCache, clockColumns = {}, {}
        ok, found = pcall(discover)
    end
    assert(active(), "Clock discovery stopped")
    assert(ok, tostring(found))
    -- If several worlds exist, the world already validated against item entities
    -- can disambiguate them; a lone clock works without any item sample.
    if #found > 1 and state.ecs then
        local matching = {}
        for _, clock in ipairs(found) do
            if clock.index == state.ecs.index then matching[#matching+1] = clock end
        end
        found = matching
    end
    assert(#found == 1, #found == 0 and "World clock not loaded" or "World clock is ambiguous")
    state.clock = found[1]
end
local function countdownText(seconds)
    local rounded = math.ceil(math.max(0, seconds))
    local hours, minutes = math.floor(rounded/3600), math.floor(rounded/60)%60
    if hours > 0 then return string.format("%02d:%02d:%02d", hours, minutes, rounded%60) end
    return string.format("%02d:%02d", minutes, rounded%60)
end
local function updateClock()
    local camera = ws:FindFirstChildOfClass("Camera")
    local viewport = camera and camera.ViewportSize
    local y = viewport and math.max(10, viewport.Y-130) or 60
    timeLabel.Position, timeLabel.Visible = Vector2.new(44, y+75), true
    if not state.clock then
        if tick() < nextClockDiscovery then return end
        nextClockDiscovery = tick()+2
        initializeClock()
        assert(active(), "Clock discovery stopped")
    end
    local snapshot = readClockSnapshot(state.clock)
    local now = os.time() -- Matcha does not expose Workspace:GetServerTimeNow().
    assert(finite(now), "Clock time unavailable")
    local paused = snapshot.paused or snapshot.timeScale <= 0 or snapshot.secondsPerGameHour <= 0
    local hour = snapshot.baseHour%24
    if not paused then
        hour = (hour+math.max(now-snapshot.baseServerTime, 0)/snapshot.secondsPerGameHour*snapshot.timeScale)%24
    end
    assert(finite(hour), "Invalid estimated clock hour")
    local night = hour < 6 or hour >= 22
    local remaining = not paused and ((night and (6-hour)%24 or 22-hour)
        *snapshot.secondsPerGameHour/snapshot.timeScale) or nil
    assert(paused or (finite(remaining) and remaining >= 0), "Invalid clock countdown")
    local message = (night and "Day in: " or "Night in: ") .. (paused and "paused" or countdownText(remaining))
    timeLabel.Text = message
    state.timeMessage, state.timeError = message, nil
    state.timeState = {hour=hour, night=night, remaining=remaining, paused=paused,
        secondsPerGameHour=snapshot.secondsPerGameHour, timeScale=snapshot.timeScale,
        version=snapshot.version, source="ECS.WorldTimeState + os.time"}
end

local nextScan = 0
local function update()
    local arrowTargets = {}
    local enabled = active()
    state.enabled = enabled
    bankLabel.Visible, itemLabel.Visible = enabled, enabled
    oreLabel.Visible, timeLabel.Visible = enabled, enabled
    if not enabled then state.stop() return end
    local camera, y = layoutLabels()
    if tick() >= nextScan then
        local bankOK, bankError = pcall(scanBanks)
        local oreOK, oreError = pcall(scanOres)
        state.oreError = not oreOK and tostring(oreError) or nil
        if not oreOK then state.ores={} end
        local trainOK, trainError = pcall(scanTrains)
        state.trainError = not trainOK and tostring(trainError) or nil
        local itemOK, itemError = false, "Train bounds unavailable"
        if trainOK then itemOK, itemError = pcall(scanItems) end
        if not active() then state.stop() return end
        state.bankError = not bankOK and tostring(bankError) or nil
        state.itemError = not itemOK and tostring(itemError) or nil
        if not bankOK then state.banks = {} end
        if not itemOK then state.items = {} end
        nextScan = tick() + 2
    end
    local lp = players.LocalPlayer
    local char = lp and lp.Character
    local root = char and char:FindFirstChild("HumanoidRootPart")
    state.camera, state.root = camera, root
    local bankText, itemText = "Bank code: no bank loaded", "Best item: none loaded"
    local oreText = state.oreError and "Nearest ore: scan unavailable" or "Nearest ore: none loaded"
    local unavailable = state.trainError or state.itemError or state.physicsWarning or state.ecsWarning
    if unavailable then itemText = "Best item: item scan unavailable" end
    state.bestItem = nil
    state.nearestBank = nil
    state.nearestOre = nil
    if root then
        local origin = root.Position
        local nearest, bankDistance = nil, math.huge
        for _, bank in ipairs(state.banks) do
            local d = (bank.position - origin).Magnitude
            if d < bankDistance then nearest, bankDistance = bank, d end
        end
        if nearest then
            bankText = string.format("Bank code: %s | %.0f studs | %s", nearest.code, bankDistance, nearest.town)
            arrowTargets.bank = nearest.position
            state.nearestBank = {code=nearest.code, town=nearest.town, distance=bankDistance, position=nearest.position}
        end
        local nearestOre, oreDistance, orePosition = nil, math.huge, nil
        local oreUnavailable = state.oreError ~= nil
        for _, ore in ipairs(state.ores) do
            local ok, distance, position = pcall(function()
                local parent = ore.model.Parent
                if not parent or parent.Address ~= ore.parentAddress or ore.model.Name ~= ore.key then return nil end
                -- Re-resolve live children after mining/streaming replaces parts.
                local health, part = ore.model:FindFirstChild("Health"), getPart(ore.model)
                if not health or not part then return nil end
                if health.ClassName ~= "IntValue" and health.ClassName ~= "NumberValue" then return nil end
                if health.Value <= 0 then return nil end
                local position = part.Position
                return (position-origin).Magnitude, position
            end)
            if not ok then oreUnavailable=true state.oreDetail=tostring(distance) end
            if ok and distance and distance < oreDistance then nearestOre, oreDistance, orePosition=ore, distance, position end
        end
        if oreUnavailable then
            oreText = "Nearest ore: scan unavailable"
        elseif nearestOre then
            oreText = string.format("Nearest ore: %s | %.0f studs", nearestOre.name, oreDistance)
            arrowTargets.ore = orePosition
            state.nearestOre = {name=nearestOre.name, distance=oreDistance, position=orePosition}
        end
        local best, bestValue, itemDistance, itemPosition = nil, -1, math.huge, nil
        for _, item in ipairs(not unavailable and state.items or {}) do
            local ok, distance, position, value, name, nameSource, nameDetail = pcall(function()
                local model = item.model
                local parent = model.Parent
                if not parent or parent.Address ~= item.folderAddress or model.Name ~= item.key then return nil end
                if model:GetAttribute("entity_client") ~= item.entity then return nil end
                local hum = model:FindFirstChild("Humanoid")
                if hum and not (hum.Health <= 0) then return nil end
                if item.corpse and not hum then return nil end
                local shop, draggable, sellable, currentValue, valueError, valueSource,
                    currentName, currentNameSource, currentNameDetail = itemState(model)
                if shop or not draggable or not sellable then return nil end
                if not currentValue then state.valueDetail=valueError return nil end
                local part = item.corpse and (model:FindFirstChild("HumanoidRootPart") or getPart(model)) or getPart(model)
                if not part then return nil end
                local anchored, position = readPhysicalState(part)
                if anchored == nil then error("Physical state unavailable") end
                if anchored or insideTrain(position) then return nil end
                item.valueSource = valueSource
                return (position - origin).Magnitude, position, currentValue,
                    currentName, currentNameSource, currentNameDetail
            end)
            if not ok then unavailable=true state.ecsDetail=tostring(distance) end
            if ok and distance then
                item.value = value
                item.name = item.corpse and (name .. " corpse") or name
                item.nameSource, item.nameDetail = nameSource, nameDetail
                if value > bestValue or (value == bestValue and distance < itemDistance) then
                    best, bestValue, itemDistance, itemPosition = item, value, distance, position
                end
            end
        end
        if unavailable then
            itemText = "Best item: item scan unavailable"
        elseif best then
            itemText = string.format("Best item: %s | $%s | %.0f studs", best.name, tostring(best.value), itemDistance)
            arrowTargets.item = itemPosition
            state.bestItem = {name=best.name, key=best.key, value=bestValue, entity=best.entity,
                valueSource=best.valueSource, nameSource=best.nameSource, nameDetail=best.nameDetail,
                distance=itemDistance, position=itemPosition}
        end
    else
        bankText, itemText = "Bank code: waiting for character", "Best item: waiting for character"
        oreText = "Nearest ore: waiting for character"
    end
    bankLabel.Text, itemLabel.Text = bankText, itemText
    oreLabel.Text = oreText
    state.message, state.itemMessage = bankText, itemText
    state.oreMessage = oreText
    state.arrowTargets, state.arrowY = arrowTargets, y
    state.updates = state.updates + 1
end

-- Render only the three selected positions. Expensive scans never hide arrows.
local arrowRows = {bank=0, item=25, ore=50}
state.renderConnection = game:GetService("RunService").RenderStepped:Connect(function()
    if not state.running then return end
    if not active() then state.stop() return end
    local ok, err = pcall(function()
        local camera, root = state.camera, state.root
        if not camera or not root then hideArrows() state.directions={} return end
        local heading = horizontalHeading(camera.CFrame) or state.lastHeading
            or horizontalHeading(root.CFrame) or Vector3.new(0,0,-1)
        state.lastHeading = heading
        local origin = root.Position
        local directions = {}
        for key, arrow in pairs(arrows) do
            local position = state.arrowTargets and state.arrowTargets[key]
            local direction = position and targetDirection(origin,position,heading)
            if direction and direction.x then
                drawArrow(arrow, (state.arrowY or 60)+arrowRows[key], direction)
                directions[key] = direction
            else
                for _, line in ipairs(arrow) do line.Visible=false end
            end
        end
        state.directions = directions
    end)
    if not ok then hideArrows() state.directions={} end
    state.arrowError = not ok and tostring(err) or nil
end)

task.spawn(function()
    while state.running do
        if not active() then state.stop() break end
        local clockOK, clockError = pcall(updateClock)
        if not active() then state.stop() break end
        if not clockOK then
            state.clock, state.timeState = nil, nil
            state.timeError, state.timeMessage = tostring(clockError), "Day/night: clock unavailable"
            timeLabel.Text = state.timeMessage
            nextClockDiscovery = tick()+2
        end
        local ok, err = pcall(update)
        if not active() then state.stop() break end
        if not ok then
            hideArrows()
            state.arrowTargets = {}
            state.directions = {}
            if state.error ~= tostring(err) then warn(err) end
            bankLabel.Text, itemLabel.Text = "Bank code: updating...", "Best item: updating..."
            oreLabel.Text = "Nearest ore: updating..."
            nextScan = 0
        end
        state.error = not ok and tostring(err) or nil
        task.wait(0.25)
    end
end)
print("DeadRailsBankHUD started; toggle _G.DeadRailsHUDEnabled")
