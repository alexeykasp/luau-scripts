-- Dead Rails HUD for Matcha: bank code, most valuable loot, nearest ore and bond,
-- and a countdown to night during the day or the next day during the night.
-- Stop and remove all five lines: _G.DeadRailsHUDEnabled = false
-- Restart: run this script again; it enables the HUD automatically.
-- Graphic arrows point relative to camera yaw; no direction text is appended.
-- Loot names and prices are read from live ECS Name and Valuable on every update.
-- Names fall back to EntityName, then the raw model name if client Name is unavailable.
-- Dead NPCs without Valuable retain their replicated Value attribute as a dynamic fallback.
-- ShopProperty, Draggable and Sellable are checked in the replicated ECS using read-only
-- memory access. Unpaid shop stock and objects inside train bounds are skipped.
local env = _G
local previous = env.DeadRailsBankHUD
if type(previous) == "table" and type(previous.stop) == "function" then
    pcall(previous.stop)
end
local state = { running = true, banks = {}, items = {}, ores = {}, bonds = {}, updates = 0 }
local drawings, cleanupComplete = {}, false
-- Install cleanup before publishing ownership or creating any graphics.
state.stop = function()
    if cleanupComplete then return end
    cleanupComplete = true
    state.running, state.enabled = false, false
    state.directions = {}
    local connection = state.renderConnection
    state.renderConnection = nil
    if connection then pcall(function() connection:Disconnect() end) end
    for _, drawing in ipairs(drawings) do
        -- A failed property write must not prevent Remove or later objects.
        pcall(function() drawing.Visible = false end)
        pcall(function() drawing:Remove() end)
    end
    if env.DeadRailsBankHUD == state then
        env.DeadRailsHUDEnabled = false
    end
end
env.DeadRailsHUDEnabled = true
env.DeadRailsBankHUD = state
local function active()
    return state.running and env.DeadRailsHUDEnabled == true and env.DeadRailsBankHUD == state
end
local ws, players
local bankLabel, itemLabel, oreLabel, bondLabel, timeLabel
local arrows = {}
state.arrows = arrows
local function newDrawing(kind)
    local drawing = Drawing.new(kind)
    drawings[#drawings+1] = drawing
    return drawing
end
local function makeLabel(text, color)
    local label = newDrawing("Text")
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
local function layoutLabels()
    local camera = ws:FindFirstChildOfClass("Camera")
    local viewport = camera and camera.ViewportSize
    local y = viewport and math.max(10, viewport.Y-155) or 60
    bankLabel.Position = Vector2.new(44, y)
    itemLabel.Position = Vector2.new(44, y+25)
    oreLabel.Position = Vector2.new(44, y+50)
    bondLabel.Position = Vector2.new(44, y+75)
    timeLabel.Position = Vector2.new(44, y+100)
    return camera, y
end
local function makeArrow(color)
    local arrow = {}
    for i=1,3 do
        local line = newDrawing("Line")
        arrow[i] = line
        line.Color, line.Thickness, line.Visible = color, 2, false
    end
    return arrow
end
-- Roll back every allocated object if service lookup, layout or setup fails.
local setupOK, setupError = pcall(function()
    ws = game:GetService("Workspace")
    players = game:GetService("Players")
    bankLabel = makeLabel("Bank code: loading...", Color3.fromRGB(255, 220, 70))
    itemLabel = makeLabel("Best item: loading...", Color3.fromRGB(100, 240, 170))
    oreLabel = makeLabel("Nearest ore: loading...", Color3.fromRGB(100, 190, 255))
    bondLabel = makeLabel("Nearest bond: loading...", Color3.fromRGB(255, 180, 90))
    timeLabel = makeLabel("Day/night: loading clock...", Color3.fromRGB(220, 180, 255))
    state.label, state.itemLabel, state.oreLabel = bankLabel, itemLabel, oreLabel
    state.bondLabel, state.timeLabel = bondLabel, timeLabel
    -- Show all five fixed rows before clock or item discovery can block.
    layoutLabels()
    bankLabel.Visible, itemLabel.Visible, oreLabel.Visible, timeLabel.Visible = true, true, true, true
    bondLabel.Visible = true
    arrows.bank = makeArrow(Color3.fromRGB(255, 220, 70))
    arrows.item = makeArrow(Color3.fromRGB(100, 240, 170))
    arrows.ore = makeArrow(Color3.fromRGB(100, 190, 255))
end)
if not setupOK then
    state.startupError = tostring(setupError)
    state.stop()
    return
end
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
local function scanBanks()
    local result = {}
    state.bankError, state.bankDetail, state.bankReadErrors = nil, nil, 0
    local towns = ws:FindFirstChild("Towns")
    if towns then
        for _, town in ipairs(towns:GetChildren()) do
            local buildings = town:FindFirstChild("Buildings")
            if buildings then
                for _, bank in ipairs(buildings:GetChildren()) do
                    local ok, err = pcall(function()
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
                    if not ok then
                        state.bankReadErrors = state.bankReadErrors + 1
                        state.bankDetail = tostring(err)
                    end
                end
            end
        end
    end
    state.banks = result
    if state.bankReadErrors > 0 then
        state.bankError = string.format("%d bank read(s) unavailable: %s", state.bankReadErrors, state.bankDetail)
    end
end

local partClasses = { Part=true, MeshPart=true, UnionOperation=true, WedgePart=true,
    CornerWedgePart=true, TrussPart=true, Seat=true, VehicleSeat=true, SpawnLocation=true }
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
local function physicalFinite(value)
    return type(value) == "number" and value > -math.huge and value < math.huge
end
local function physicalVector(value)
    return value and physicalFinite(value.X) and physicalFinite(value.Y) and physicalFinite(value.Z)
end
local function physicalPointer(value, lastOffset)
    return type(value) == "number" and value >= 65536
        and value < 140737488355328 - lastOffset and value == math.floor(value)
end
local function readPhysicalStateUnsafe(part)
    local address = part.Address
    if not physicalPointer(address, PHYSICS_POINTER + 8) then return nil end
    local primitive = memory_read("uintptr", address + PHYSICS_POINTER)
    if not physicalPointer(primitive, 0x1D0) then return nil end
    local bytes = memory_read("buffer", primitive + 0xD4, 0xFC)
    if type(bytes) ~= "string" or #bytes < 0xFC then return nil end
    local position, size = part.Position, part.Size
    local function float(offset) return string.unpack("<f", bytes, offset - 0xD4 + 1) end
    local rawPosition = {X=float(0xD4), Y=float(0xD8), Z=float(0xDC)}
    local rawSize = {X=float(0x1C4), Y=float(0x1C8), Z=float(0x1CC)}
    -- NaN makes ordinary difference comparisons false, so validate both sides first.
    if not physicalVector(position) or not physicalVector(size)
        or not physicalVector(rawPosition) or not physicalVector(rawSize)
        or size.X <= 0 or size.Y <= 0 or size.Z <= 0
        or rawSize.X <= 0 or rawSize.Y <= 0 or rawSize.Z <= 0 then return nil end
    if math.abs(rawPosition.X - position.X) > 1
        or math.abs(rawPosition.Y - position.Y) > 1
        or math.abs(rawPosition.Z - position.Z) > 1
        or math.abs(rawSize.X - size.X) > 0.02
        or math.abs(rawSize.Y - size.Y) > 0.02
        or math.abs(rawSize.Z - size.Z) > 0.02 then return nil end
    local flags = string.byte(bytes, PHYSICS_FLAGS - 0xD4 + 1)
    local canCollide = part.CanCollide
    if type(canCollide) ~= "boolean" or (bit32.band(flags, 8) ~= 0) ~= canCollide
        or memory_read("uintptr", address + PHYSICS_POINTER) ~= primitive then return nil end
    return bit32.band(flags, 2) ~= 0, position
end

local function readPhysicalState(part)
    local ok, anchored, position = pcall(readPhysicalStateUnsafe, part)
    if not ok or anchored == nil then return nil end
    return anchored, position
end

local function portablePhysicalState(model, part, welded)
    -- Gameplay tests component presence; its payload is not a boolean flag.
    if welded == true then return true, nil, "welded" end
    local main
    if welded == nil then
        -- syncDraggingState attaches AlignPosition/AlignOrientation to PrimaryPart.
        -- A random child or anchored decorative descendant is not this fallback.
        local ok, primary = pcall(function()
            local root = model.PrimaryPart
            return root and partClasses[root.ClassName] and root or nil
        end)
        if not ok or not primary then return nil, nil, "physics" end
        part, main = primary, true
    elseif welded ~= false then
        return nil, nil, "physics"
    end
    local anchored, position = readPhysicalState(part)
    if anchored == nil then return nil, nil, "physics" end
    if main then
        local ok, unchanged = pcall(function()
            local current = model.PrimaryPart
            return current and current.Address == part.Address
        end)
        if not ok or not unchanged then return nil, nil, "physics" end
    end
    return anchored, position, anchored and "anchored" or nil
end

-- Read-only Luau table layout, checked before every lookup. ECS IDs and
-- entity-index addresses are discovered for this session, never hardcoded.
local fieldCache, archetypeCache, gcScanned = {}, {}, false
local function pointer(value)
    return type(value) == "number" and value >= 65536 and value < 140737488355328
        and value == math.floor(value)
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
    local log = memory_read("byte", address+4)
    assert(log >= 0 and log <= 8, "Unexpected ECS hash size")
    local nodes = memory_read("uintptr", address+0x10)
    assert(pointer(nodes), "ECS hash unavailable")
    local size = 2^log
    local cached = fieldCache[address]
    if not cached or cached.nodes ~= nodes or cached.log ~= log then
        cached = {nodes=nodes, log=log, fields={}}
        fieldCache[address] = cached
    end
    local function current(node)
        return pointer(node) and node >= nodes and node < nodes+size*32
            and (node-nodes)%32 == 0 and hasStringKey(node, key)
    end
    local node = cached.fields[key]
    if not (node and current(node)) then
        cached.fields[key] = nil
        node = nil
        for _, entry in ipairs(readtbl(nodes, size)) do
            if entry.key == key and current(entry.addr) then
                node = entry.addr
                break
            end
        end
    end
    -- A rehash or key replacement invalidates node addresses even within one scan.
    assert(memory_read("uintptr", address+0x10) == nodes
        and memory_read("byte", address+4) == log, "ECS hash changed")
    if node and current(node) then
        assert(memory_read("uintptr", address+0x10) == nodes
            and memory_read("byte", address+4) == log, "ECS hash changed")
        cached.fields[key] = node
        return node
    end
    error("Missing ECS field: " .. key)
end
local function tablePointer(address, key)
    local node = tableField(address, key)
    assert(memory_read("int", node+12) == 6, "Invalid ECS table field")
    local result = memory_read("uintptr", node)
    assert(pointer(result), "ECS table field unavailable")
    assert(tableField(address, key) == node and memory_read("int", node+12) == 6,
        "ECS table field changed")
    return result
end
local function tableNumber(address, key)
    local node = tableField(address, key)
    assert(memory_read("int", node+12) == 3, "Invalid ECS number field")
    local result = memory_read("double", node)
    assert(tableField(address, key) == node and memory_read("int", node+12) == 3,
        "ECS number field changed")
    return result
end
local function arraySlot(address, index)
    assert(pointer(address) and memory_read("byte", address+1) == 6, "Invalid ECS array")
    local size = memory_read("int", address+8)
    assert(index >= 1 and index == math.floor(index) and index <= size and size <= 1048576,
        "ECS array index unavailable")
    local array = memory_read("uintptr", address+0x18)
    assert(pointer(array), "ECS array unavailable")
    assert(memory_read("int", address+8) == size
        and memory_read("uintptr", address+0x18) == array, "ECS array changed")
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
    local denseArray = tablePointer(entityIndex, "dense_array")
    local dense = arraySlot(denseArray, denseIndex)
    assert(memory_read("int", dense+12) == 3 and memory_read("double", dense) == entity,
        "ECS entity generation changed")
    assert(tablePointer(entityIndex, "sparse_array") == sparse
        and arraySlot(sparse, entity % 16777216) == slot
        and memory_read("int", slot+12) == 6 and memory_read("uintptr", slot) == record
        and tableNumber(record, "dense") == denseIndex
        and tablePointer(entityIndex, "dense_array") == denseArray
        and arraySlot(denseArray, denseIndex) == dense
        and memory_read("int", dense+12) == 3 and memory_read("double", dense) == entity,
        "ECS entity record changed")
    return record
end
local gcBusy, gcRecoveryRemaining = false, 1
local function scanSharedGC(refresh)
    assert(active(), "HUD discovery stopped")
    -- Both workers share a single in-flight result, including recovery requests.
    -- Native getgc itself is synchronous; yielding here only keeps its callers serialized.
    if gcBusy then
        repeat
            task.wait()
            assert(active(), "HUD discovery stopped")
        until not gcBusy
        return state.discoveryStatus == "complete", state.discoveryStatus, true
    end
    if gcScanned and (not refresh or gcRecoveryRemaining == 0) then
        return state.discoveryStatus == "complete", state.discoveryStatus, false
    end
    local recovering = gcScanned
    if recovering then gcRecoveryRemaining = gcRecoveryRemaining-1 end
    gcBusy = true
    gcScanned = true
    local scanOK, scanError = pcall(function()
        state.discoveryScanCount = (state.discoveryScanCount or 0)+1
        state.discoveryStatus, state.discoveryStartedAt, state.discoveryElapsed = "scanning", tick(), nil
        state.timeMessage = recovering and "Day/night: recovering memory scan..." or "Day/night: first memory scan..."
        timeLabel.Text = state.timeMessage
        print("DeadRailsBankHUD: " .. (recovering and "recovery" or "first") .. " memory scan started")
        task.wait() -- Let the loading rows render before the synchronous scan.
        assert(active(), "HUD discovery stopped")
        local ok, probe = pcall(getgc, {"ShopProperty", "Draggable", "Sellable", "Valuable", "Name", "Welded",
            "WorldTimeState", "entity_index"})
        assert(active(), "HUD discovery stopped")
        state.discoveryElapsed = tick()-state.discoveryStartedAt
        state.discoveryStatus = ok and type(probe) == "table" and "complete" or "unavailable"
        state.timeMessage = "Day/night: loading clock..."
        timeLabel.Text = state.timeMessage
        print(string.format("DeadRailsBankHUD: %s memory scan %s in %.1fs",
            recovering and "recovery" or "first", state.discoveryStatus, state.discoveryElapsed))
        if ok and type(probe) == "table" then
            env.__DeadRailsHUDProbe = probe
        else
            state.discoveryDetail = "Component discovery unavailable: " .. tostring(probe)
        end
    end)
    -- Always release ownership, including diagnostic/native/wait failures.
    -- Cancellation is checked again outside the protected body and still propagates.
    gcBusy = false
    assert(active(), "HUD discovery stopped")
    if not scanOK then
        state.discoveryStatus = "unavailable"
        state.discoveryDetail = "Component discovery unavailable: " .. tostring(scanError)
    end
    assert(scanOK, scanError)
    return state.discoveryStatus == "complete", state.discoveryStatus, true
end
local nextECSValidation = 0
local function requestECSValidation()
    state.ecsNeedsValidation = true
end
local function ecsSamples()
    local samples, seen = {}, {}
    for _, objects in ipairs(itemRoots()) do
        for _, model in ipairs(objects:GetChildren()) do
            -- A single streamed-out model must not abort discovery of other samples.
            pcall(function()
                if model.ClassName ~= "Model" then return end
                local id = model:GetAttribute("entity_client")
                if validEntity(id) and not seen[id] then
                    samples[#samples+1], seen[id] = id, true
                end
            end)
            if #samples >= 3 then break end
        end
        if #samples >= 3 then break end
    end
    return samples
end
local function ecsIndexHealth(entityIndex, samples)
    local structureOK = pcall(function()
        local sparse, dense = tablePointer(entityIndex, "sparse_array"), tablePointer(entityIndex, "dense_array")
        assert(memory_read("byte", sparse+1) == 6 and memory_read("byte", dense+1) == 6,
            "ECS index arrays unavailable")
        local alive = tableNumber(entityIndex, "alive_count")
        assert(type(alive) == "number" and alive >= 0 and alive < math.huge and alive == math.floor(alive),
            "ECS entity count unavailable")
    end)
    if not structureOK then return false, false end
    for _, id in ipairs(samples) do
        if pcall(entityRecord, entityIndex, id) then return true, true end
    end
    return false, true
end
local function initializeECS(recovering, samples)
    samples = samples or ecsSamples()
    assert(#samples > 0, "No replicated ECS sample loaded")
    local function inspect(probes)
        local registries, registryOrder, indices, seenIndices = {}, {}, {}, {}
        local componentKeys = {ShopProperty=true, Draggable=true, Sellable=true, Valuable=true, Name=true, Welded=true}
        for _, probe in ipairs(probes) do
            for _, entry in ipairs(probe) do
                if type(entry) == "table" and type(entry.key) == "string" and pointer(entry.addr)
                    and (componentKeys[entry.key] or entry.key == "entity_index") then
                    -- Old probe lists may contain freed nodes. Validate each relevant entry
                    -- independently so one unreadable node cannot poison usable current results.
                    pcall(function()
                        if not hasStringKey(entry.addr, entry.key) then return end
                        local tag = memory_read("int", entry.addr+12)
                        if tag == 3 and componentKeys[entry.key] then
                            local id, nodes = memory_read("double", entry.addr), entry.tbl
                            if type(id) == "number" and id > 0 and id < 16777216 and id == math.floor(id)
                                and pointer(nodes) and entry.addr >= nodes and (entry.addr-nodes)%32 == 0 then
                                local registry = registries[nodes]
                                if not registry then
                                    registry = {}
                                    registries[nodes], registryOrder[#registryOrder+1] = registry, nodes
                                end
                                -- All component IDs, including Name, must share the real registry.
                                registry[entry.key] = registry[entry.key] or id
                            end
                        elseif tag == 6 and entry.key == "entity_index" then
                            local entityIndex = memory_read("uintptr", entry.addr)
                            if pointer(entityIndex) and not seenIndices[entityIndex] then
                                seenIndices[entityIndex] = true
                                indices[#indices+1] = entityIndex
                            end
                        end
                    end)
                end
            end
        end
        local indexMatches = {}
        for _, nodes in ipairs(registryOrder) do
            local registry = registries[nodes]
            if registry.ShopProperty and registry.Draggable and registry.Sellable and registry.Valuable then
                for _, entityIndex in ipairs(indices) do
                    if indexMatches[entityIndex] == nil then
                        indexMatches[entityIndex] = ecsIndexHealth(entityIndex, samples)
                    end
                    if indexMatches[entityIndex] then
                        -- Name is optional: an older named registry must never override
                        -- the first usable current registry's eligibility/value component IDs.
                        return {index=entityIndex, registry=nodes, shop=registry.ShopProperty,
                            draggable=registry.Draggable, sellable=registry.Sellable,
                            valuable=registry.Valuable, name=registry.Name, welded=registry.Welded}
                    end
                end
            end
        end
    end
    local function cachedProbes()
        local probes, seen = {}, {}
        -- The shared result is the most recent completed search; readable fresh entries win.
        for _, key in ipairs({"__DeadRailsHUDProbe", "__DeadRailsHUDSellProbe", "__DeadRailsShopECSProbe",
            "__DeadRailsECSProbe", "__DeadRailsValuableProbe", "__DeadRailsNamesProbe"}) do
            local probe = env[key]
            if type(probe) == "table" and not seen[probe] then
                probes[#probes+1], seen[probe] = probe, true
            end
        end
        return probes
    end
    local ecs = inspect(cachedProbes())
    -- gcScanned means attempted, including an initial search still owned by the clock
    -- worker. Join that in-flight result before treating an empty cache as unavailable.
    if (not ecs or not ecs.name) and (not gcScanned or gcBusy) then
        scanSharedGC()
        samples = ecsSamples()
        assert(#samples > 0, "No replicated ECS sample loaded")
        fieldCache = {}
        ecs = inspect(cachedProbes())
    end
    if not ecs and recovering then
        -- The shared scanner enforces the per-launch recovery budget across both workers.
        scanSharedGC(true)
        samples = ecsSamples()
        assert(#samples > 0, "No replicated ECS sample loaded")
        fieldCache = {}
        ecs = inspect(cachedProbes())
    end
    assert(active(), "HUD discovery stopped")
    assert(ecs, "Replicated ECS state unavailable")
    fieldCache, archetypeCache = {}, {}
    state.ecs, state.ecsNeedsValidation, state.ecsRecoveryPending = ecs, nil, nil
    state.ecsRecoveryDetail = nil
    state.valueSource = "ECS.Valuable"
    if not ecs.name then
        state.nameRegistryDetail = state.nameRegistryDetail or "ECS.Name component ID unavailable"
    else
        state.nameRegistryDetail = nil
    end
    return ecs
end
local function ensureECS()
    local now = tick()
    if now < nextECSValidation then
        assert(state.ecs, state.ecsRecoveryDetail or "Replicated ECS state unavailable")
        return
    end
    nextECSValidation = now+2
    local samples = ecsSamples()
    if not state.ecs then initializeECS(state.ecsRecoveryPending, samples) return end
    if #samples == 0 then return end -- No current entity can establish a world change.
    local matches, structureOK = ecsIndexHealth(state.ecs.index, samples)
    if matches then state.ecsNeedsValidation = nil return end
    -- One streamed/unloaded entity is insufficient evidence to discard a readable index.
    -- A replacement already in the cached probes can still recover even with one sample.
    local confirmedInvalid = not structureOK or #samples >= 2
    local ok, err = pcall(initializeECS, confirmedInvalid, samples)
    if ok then return end
    if not active() then error("HUD discovery stopped") end
    if confirmedInvalid then
        state.ecs, state.ecsRecoveryPending = nil, true
        fieldCache, archetypeCache = {}, {}
    end
    state.ecsRecoveryDetail = tostring(err)
    if not state.ecs then error(err) end
end

-- Interactable.setObjectInformation assigns world:get(entity, components.Name)
-- directly to TitleLabel.Text. Read that same string from the current ECS row.
local function validateItemRow(model, ecs, entity, record, archetype, row)
    assert(model:GetAttribute("entity_client") == entity
        and entityRecord(ecs.index, entity) == record
        and tablePointer(record, "archetype") == archetype
        and tableNumber(record, "row") == row, "ECS item row changed")
    local rowEntity = arraySlot(tablePointer(archetype, "entities"), row)
    assert(memory_read("int", rowEntity+12) == 3 and memory_read("double", rowEntity) == entity,
        "ECS item entity changed")
    -- Close the validation around the row-owner read as well.
    assert(entityRecord(ecs.index, entity) == record
        and tablePointer(record, "archetype") == archetype
        and tableNumber(record, "row") == row
        and model:GetAttribute("entity_client") == entity, "ECS item row changed")
end
local function itemArraySnapshot(address, index)
    local slot = arraySlot(address, index)
    local size = memory_read("int", address+8)
    local data = memory_read("uintptr", address+0x18)
    assert(pointer(data) and index <= size and size <= 1048576
        and slot == data+(index-1)*16, "ECS item array changed")
    return {address=address, size=size, data=data, slot=slot}
end
local function validateItemArray(snapshot)
    local address = snapshot.address
    assert(memory_read("byte", address+1) == 6
        and memory_read("int", address+8) == snapshot.size
        and memory_read("uintptr", address+0x18) == snapshot.data, "ECS item array changed")
end
local function itemComponentSnapshot(archetype, columnIndex, row, label)
    local columns = tablePointer(archetype, "columns")
    local column = itemArraySnapshot(columns, columnIndex)
    assert(memory_read("int", column.slot+12) == 6, label .. " column unavailable")
    local values = memory_read("uintptr", column.slot)
    local value = itemArraySnapshot(values, row)
    return {archetype=archetype, columns=columns, column=column, values=values, value=value}
end
local function validateItemComponent(snapshot)
    assert(tablePointer(snapshot.archetype, "columns") == snapshot.columns, "ECS item columns changed")
    validateItemArray(snapshot.column)
    assert(memory_read("int", snapshot.column.slot+12) == 6
        and memory_read("uintptr", snapshot.column.slot) == snapshot.values, "ECS item column changed")
    validateItemArray(snapshot.value)
    assert(tablePointer(snapshot.archetype, "columns") == snapshot.columns, "ECS item columns changed")
end
local function validateItemTypes(archetype, types, size, data)
    assert(tablePointer(archetype, "types") == types
        and memory_read("byte", types+1) == 6
        and memory_read("int", types+8) == size
        and memory_read("uintptr", types+0x18) == data, "ECS item types changed")
end
local function readItemName(ecs, entity, record, archetype, columnIndex, row)
    assert(ecs.name, "ECS.Name component ID unavailable")
    assert(columnIndex, "ECS.Name component missing")
    local component = itemComponentSnapshot(archetype, columnIndex, row, "Name")
    local slot = component.value.slot
    assert(memory_read("int", slot+12) == 5, "Name component is not a string")
    local address = memory_read("uintptr", slot)
    assert(pointer(address) and memory_read("byte", address+1) == 5, "Name string unavailable")
    local length = memory_read("int", address+20)
    assert(length >= 1 and length <= 4096, "Name string length invalid")
    local name = memory_read("buffer", address+24, length)
    assert(type(name) == "string" and #name == length, "Name string read incomplete")
    validateItemComponent(component)
    assert(memory_read("int", slot+12) == 5 and memory_read("uintptr", slot) == address
        and memory_read("byte", address+1) == 5 and memory_read("int", address+20) == length,
        "ECS name storage changed")
    return name
end
-- Bonds are collectable actions, independent of loot price and sell/drag flags.
-- The client's bond definition identifies them with the exact ECS Name "Bond".
local bondNameColumns = {}
local function readBondName(model)
    local ecs = state.ecs
    assert(ecs and ecs.name, "ECS.Name component ID unavailable")
    local entity = model:GetAttribute("entity_client")
    local record = entityRecord(ecs.index, entity)
    local archetype = tablePointer(record, "archetype")
    local row = tableNumber(record, "row")
    validateItemRow(model, ecs, entity, record, archetype, row)
    local types = tablePointer(archetype, "types")
    local size = memory_read("int", types+8)
    assert(size > 0 and size <= 512, "Invalid ECS type list")
    local data = memory_read("uintptr", types+0x18)
    assert(pointer(data), "ECS type list unavailable")
    local cached = bondNameColumns[archetype]
    if not cached or cached.types ~= types or cached.size ~= size
        or cached.data ~= data or cached.component ~= ecs.name then
        cached = {types=types, size=size, data=data, component=ecs.name}
        for i=1,size do
            local node = arraySlot(types, i)
            local tag = memory_read("int", node+12)
            if tag ~= 0 then
                assert(tag == 3, "Invalid ECS component type")
                if memory_read("double", node) == ecs.name then cached.column=i end
            end
        end
        bondNameColumns[archetype] = cached
    end
    validateItemTypes(archetype, types, size, data)
    local name
    if cached.column then name = readItemName(ecs, entity, record, archetype, cached.column, row) end
    validateItemTypes(archetype, types, size, data)
    validateItemRow(model, ecs, entity, record, archetype, row)
    return name
end
local function readBondTarget(bond)
    local model = bond.model
    local parent = model.Parent
    if model.Address ~= bond.address or model.ClassName ~= "Model"
        or not parent or parent.Address ~= bond.parentAddress or model.Name ~= bond.key
        or model:GetAttribute("entity_client") ~= bond.entity then return nil end
    if readBondName(model) ~= "Bond" then return nil end
    local part = getPart(model)
    if not part or not part:IsDescendantOf(model) then return nil end
    local position = part.Position
    assert(physicalVector(position), "Bond position unavailable")
    -- Collection/streaming may replace either the model or its part during a read.
    parent = model.Parent
    if not parent or parent.Address ~= bond.parentAddress or model.Address ~= bond.address
        or model.Name ~= bond.key or model:GetAttribute("entity_client") ~= bond.entity
        or not part:IsDescendantOf(model) then return nil end
    return position
end
local function scanBonds()
    state.bondWarning, state.bondDetail, state.bondReadErrors = nil, nil, 0
    state.bonds = {}
    ensureECS()
    assert(state.ecs and state.ecs.name, "ECS.Name component ID unavailable")
    local result = {}
    for _, folder in ipairs(itemRoots()) do
        local parentAddress = folder.Address
        for modelIndex, model in ipairs(folder:GetChildren()) do
            -- Yield between models, outside every coherent ECS snapshot.
            if modelIndex%8 == 0 then
                task.wait()
                assert(active(), "HUD bond scan stopped")
            end
            local ok, err = pcall(function()
                if model.ClassName ~= "Model" then return end
                local entity = model:GetAttribute("entity_client")
                if not validEntity(entity) then return end
                local bond = {model=model, address=model.Address, parentAddress=parentAddress,
                    key=model.Name, entity=entity}
                if readBondTarget(bond) then result[#result+1]=bond end
            end)
            if not ok then
                state.bondReadErrors = state.bondReadErrors+1
                state.bondDetail = tostring(err)
                requestECSValidation()
            end
        end
    end
    state.bonds = result
    state.bondWarning = state.bondReadErrors > 0 and "Bond read(s) unavailable" or nil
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
    local row = tableNumber(record, "row")
    validateItemRow(model, ecs, entity, record, archetype, row)
    local types = tablePointer(archetype, "types")
    local size = memory_read("int", types+8)
    assert(size > 0 and size <= 512, "Invalid ECS type list")
    local typesData = memory_read("uintptr", types+0x18)
    assert(pointer(typesData), "ECS type list unavailable")
    local cached = archetypeCache[archetype]
    if not cached or cached.types ~= types or cached.size ~= size or cached.data ~= typesData then
        cached = {types=types, size=size, data=typesData,
            shop=false, draggable=false, sellable=false, welded=false}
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
                if id == ecs.welded then cached.welded=true end
                if id >= 281474976710656 and math.floor(id/16777216)%16777216 == ecs.shop then cached.shop=true end
            end
        end
        archetypeCache[archetype] = cached
    end
    validateItemTypes(archetype, types, size, typesData)
    local shop, draggable, sellable = cached.shop, cached.draggable, cached.sellable
    local welded
    if ecs.welded then welded = cached.welded end
    if shop or not draggable or not sellable then
        validateItemRow(model, ecs, entity, record, archetype, row)
        validateItemTypes(archetype, types, size, typesData)
        validateItemRow(model, ecs, entity, record, archetype, row)
        return shop, draggable, sellable, nil, nil, nil, nil, nil, nil, welded
    end
    -- Rows can move when another entity is removed: never cache a row or price.
    local value, valueError, valueSource, component, valueTag
    if not cached.valuable then
        -- Preserve NPCs whose corpse price is replicated only as an attribute.
        -- A present Valuable (including zero or invalid data) always owns its price.
        local hum = model:FindFirstChild("Humanoid")
        if hum and hum.Health <= 0 then
            local attribute = model:GetAttribute("Value")
            if type(attribute) == "number" and attribute > 0 and attribute < math.huge then
                value, valueSource = attribute, "attributeValue"
            elseif attribute ~= nil then
                valueError = "NPC Value attribute is not positive and finite"
            end
        end
    else
        component = itemComponentSnapshot(archetype, cached.valuable, row, "Valuable")
        local valueSlot = component.value.slot
        valueTag = memory_read("int", valueSlot+12)
        if valueTag ~= 3 then
            valueError = "Valuable component is not numeric"
        else
            local currentValue = memory_read("double", valueSlot)
            if currentValue > 0 and currentValue < math.huge then
                value, valueSource = currentValue, "ECS.Valuable"
            else
                valueError = "Valuable component is not positive and finite"
            end
        end
    end
    local name, nameSource, nameDetail
    if value then
        name, nameSource, nameDetail = itemName(model, ecs, entity, record, archetype, cached, row)
    end
    -- Name is optional; validity of the price and eligibility is mandatory.
    -- Keep this outside the fallback's pcall for Valuable and corpse attributes.
    validateItemRow(model, ecs, entity, record, archetype, row)
    validateItemTypes(archetype, types, size, typesData)
    if component then
        validateItemComponent(component)
        assert(memory_read("int", component.value.slot+12) == valueTag, "ECS Valuable type changed")
        if value then
            assert(memory_read("double", component.value.slot) == value, "ECS Valuable changed")
        end
    end
    validateItemRow(model, ecs, entity, record, archetype, row)
    return shop, draggable, sellable, value, valueError, valueSource, name, nameSource, nameDetail, welded
end

local TRAIN_BOUNDS_ATTEMPTS, TRAIN_MOTION_MARGIN = 3, 8
local function trainFrame(part)
    local cf = part.CFrame
    local function copy(v)
        assert(physicalVector(v), "Train frame unavailable")
        return Vector3.new(v.X, v.Y, v.Z)
    end
    -- Copy numeric components: separate wrappers may represent the same frame.
    local frame = {position=copy(cf.Position), right=copy(cf.RightVector),
        up=copy(cf.UpVector), look=copy(cf.LookVector)}
    local function dot(a,b) return a.X*b.X+a.Y*b.Y+a.Z*b.Z end
    for _, axis in ipairs({frame.right, frame.up, frame.look}) do
        assert(math.abs(dot(axis,axis)-1) < 0.02, "Train rotation unavailable")
    end
    assert(math.abs(dot(frame.right,frame.up)) < 0.02
        and math.abs(dot(frame.right,frame.look)) < 0.02
        and math.abs(dot(frame.up,frame.look)) < 0.02, "Train rotation unavailable")
    return frame
end
local function trainLocal(frame, value, point)
    if point then value = value-frame.position end
    return Vector3.new(value.X*frame.right.X+value.Y*frame.right.Y+value.Z*frame.right.Z,
        value.X*frame.up.X+value.Y*frame.up.Y+value.Z*frame.up.Z,
        -value.X*frame.look.X-value.Y*frame.look.Y-value.Z*frame.look.Z)
end
local function trainDistance(a, b)
    local d = a-b
    local distance = math.sqrt(d.X*d.X+d.Y*d.Y+d.Z*d.Z)
    assert(physicalFinite(distance), "Train distance unavailable")
    return distance
end
local function scanTrains()
    local trains, previous = {}, {}
    for _, train in ipairs(state.trains or {}) do
        if train.modelAddress then previous[train.modelAddress] = train end
    end
    state.trainBoundsApproximate, state.trainBoundsUnavailable, state.trainWarning = false, false, nil
    for _, model in ipairs(ws:GetChildren()) do
        local required = model:FindFirstChild("RequiredComponents")
        local base = required and required:FindFirstChild("Base")
        if base and partClasses[base.ClassName] then
            local modelAddress, baseAddress = model.Address, base.Address
            local cached = previous[modelAddress]
            if cached and cached.baseAddress ~= baseAddress then cached = nil end
            local current, radius
            for _=1,TRAIN_BOUNDS_ATTEMPTS do
                local ok, snapshot = pcall(function()
                    assert(physicalPointer(modelAddress,0) and physicalPointer(baseAddress,0),
                        "Train identity unavailable")
                    local before, size = trainFrame(base), base.Size
                    assert(physicalVector(size) and size.X > 0 and size.Y > 0 and size.Z > 0,
                        "Train base size unavailable")
                    local half = size*0.5
                    local min, max, samples = -half, half, {{position=before.position, half=half}}
                    for _, groupName in ipairs({"Visual", "Functional", "RequiredComponents"}) do
                        local group = model:FindFirstChild(groupName)
                        if group then
                            for _, part in ipairs(group:GetDescendants()) do
                                if partClasses[part.ClassName] then
                                    local partSize = part.Size
                                    assert(physicalVector(partSize) and partSize.X > 0
                                        and partSize.Y > 0 and partSize.Z > 0, "Train part size unavailable")
                                    if partSize.X < 250 and partSize.Y < 250 and partSize.Z < 250 then
                                        local cf = trainFrame(part)
                                        local center = trainLocal(before, cf.position, true)
                                        local right = trainLocal(before, cf.right)
                                        local up = trainLocal(before, cf.up)
                                        local look = trainLocal(before, cf.look)
                                        local extent = Vector3.new(
                                            math.abs(right.X)*partSize.X + math.abs(up.X)*partSize.Y + math.abs(look.X)*partSize.Z,
                                            math.abs(right.Y)*partSize.X + math.abs(up.Y)*partSize.Y + math.abs(look.Y)*partSize.Z,
                                            math.abs(right.Z)*partSize.X + math.abs(up.Z)*partSize.Y + math.abs(look.Z)*partSize.Z)*0.5
                                        min, max = min:Min(center-extent), max:Max(center+extent)
                                        samples[#samples+1] = {position=cf.position, half=partSize*0.5}
                                    end
                                end
                            end
                        end
                    end
                    local after, afterSize = trainFrame(base), base.Size
                    local same = true
                    for _, key in ipairs({"position", "right", "up", "look"}) do
                        local a, b = before[key], after[key]
                        if a.X ~= b.X or a.Y ~= b.Y or a.Z ~= b.Z then same = false end
                    end
                    assert(physicalVector(afterSize), "Train base size unavailable")
                    if size.X ~= afterSize.X or size.Y ~= afterSize.Y or size.Z ~= afterSize.Z then same = false end
                    assert(physicalVector(min) and physicalVector(max), "Train bounds unavailable")
                    if same then return {min=min, max=max} end
                    -- A moving first scan has no coherent cache. Use a deliberately
                    -- enlarged sphere, independent of rotation, that follows the base.
                    local reach = 0
                    for _, sample in ipairs(samples) do
                        local diagonal = trainDistance(sample.half, Vector3.new(0,0,0))
                        reach = math.max(reach, trainDistance(sample.position,before.position)+diagonal,
                            trainDistance(sample.position,after.position)+diagonal)
                    end
                    local enlarged = reach+trainDistance(before.position,after.position)+TRAIN_MOTION_MARGIN
                    assert(physicalFinite(enlarged), "Train exclusion radius unavailable")
                    return {radius=enlarged}
                end)
                if ok then
                    if snapshot.min then current=snapshot break end
                    radius = math.max(radius or 0, snapshot.radius)
                end
            end
            if not current and cached and cached.min and not cached.approximate then
                current = {min=cached.min, max=cached.max}
            end
            if not current then
                if cached and cached.approximate then radius = math.max(radius or 0,cached.radius) end
                current = radius and {radius=radius, approximate=true} or {unavailable=true}
            end
            current.base, current.baseAddress, current.modelAddress = base, baseAddress, modelAddress
            trains[#trains+1] = current
            if current.approximate then
                state.trainBoundsApproximate = true
                state.trainWarning = "Moving train: enlarged exclusion area"
            elseif current.unavailable then
                state.trainBoundsUnavailable = true
                state.trainWarning = "Train bounds unavailable"
            end
        end
    end
    state.trains = trains
end

local function insideTrain(position)
    if not physicalVector(position) then return true end
    for _, train in ipairs(state.trains or {}) do
        if train.unavailable then return true end
        local ok, frame = pcall(function()
            assert(train.base.Address == train.baseAddress, "Train base changed")
            return trainFrame(train.base)
        end)
        if not ok then return true end
        if train.approximate then
            local okDistance, distance = pcall(trainDistance, position, frame.position)
            if not okDistance or distance <= train.radius then return true end
        else
            local p = trainLocal(frame, position, true)
            if not physicalVector(p) then return true end
            local min, max = train.min, train.max
            if p.X >= min.X-1 and p.X <= max.X+1
                and p.Y >= min.Y-1 and p.Y <= max.Y+3
                and p.Z >= min.Z-1 and p.Z <= max.Z+1 then return true end
        end
    end
    return false
end

local function scanItems()
    fieldCache, archetypeCache = {}, {}
    ensureECS()
    local result, count = {}, 0
    local rejected = {anchored=0, welded=0, train=0, shop=0, notDraggable=0, notSellable=0, noValue=0, invalidValue=0, physics=0, ecs=0}
    state.ecsDetail, state.valueDetail = nil, nil
    local function consider(model, folderAddress, corpse)
        local flagOK, shop, draggable, sellable, value, valueError, valueSource, name, nameSource, nameDetail, welded = pcall(itemState, model)
        if not flagOK then
            rejected.ecs=rejected.ecs+1 state.ecsDetail=tostring(shop)
            requestECSValidation()
            return
        end
        if shop then rejected.shop=rejected.shop+1 return end
        if not sellable then rejected.notSellable=rejected.notSellable+1 return end
        if not draggable then rejected.notDraggable=rejected.notDraggable+1 return end
        if welded then rejected.welded=rejected.welded+1 return end
        if not value then
            if valueError then
                rejected.invalidValue=rejected.invalidValue+1 state.valueDetail=valueError
            else rejected.noValue=rejected.noValue+1 end
            return
        end
        local part = corpse and (model:FindFirstChild("HumanoidRootPart") or getPart(model)) or getPart(model)
        if not part then return end
        local anchored, position, physicalReason = portablePhysicalState(model, part, welded)
        if anchored == nil then rejected.physics = rejected.physics+1 return end
        if anchored then
            local reason = physicalReason == "welded" and "welded" or "anchored"
            rejected[reason] = rejected[reason]+1
            return
        end
        if insideTrain(position) then rejected.train = rejected.train+1 return end
        result[#result+1] = {model=model, key=model.Name, name=corpse and (name .. " corpse") or name, value=value,
            entity=model:GetAttribute("entity_client"), valueSource=valueSource, nameSource=nameSource,
            nameDetail=nameDetail, folderAddress=folderAddress, corpse=corpse}
        count = count+1
    end
    -- Streamed dropped objects also appear directly under Workspace.
    for _, folder in ipairs(itemRoots()) do
            local folderAddress = folder.Address
            for modelIndex, model in ipairs(folder:GetChildren()) do
                -- The complete item + bond pass can exceed Matcha's no-yield budget.
                -- Never yield inside the checked entity/price snapshot itself.
                if modelIndex%8 == 0 then
                    task.wait()
                    assert(active(), "HUD item scan stopped")
                end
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
    local entities = tablePointer(archetype, "entities")
    local rowEntity = arraySlot(entities, row)
    assert(memory_read("int", rowEntity+12) == 3 and memory_read("double", rowEntity) == clock.entity,
        "Clock entity row changed")
    local columns = tablePointer(archetype, "columns")
    local column = arraySlot(columns, columnIndex)
    assert(memory_read("int", column+12) == 6, "Clock column unavailable")
    local columnArray = memory_read("uintptr", column)
    local slot = arraySlot(columnArray, row)
    assert(memory_read("int", slot+12) == 6, "Clock snapshot unavailable")
    local address = memory_read("uintptr", slot)
    local version = tableNumber(address, "version")
    local snapshot = {baseHour=tableNumber(address, "baseHour"),
        baseServerTime=tableNumber(address, "baseServerTime"),
        secondsPerGameHour=tableNumber(address, "secondsPerGameHour"),
        timeScale=tableNumber(address, "timeScale"), paused=tableBoolean(address, "paused"), version=version}
    assert(finite(snapshot.baseHour) and finite(snapshot.baseServerTime)
        and finite(snapshot.secondsPerGameHour) and finite(snapshot.timeScale), "Invalid clock numbers")
    local function sameRow()
        return entityRecord(clock.index, clock.entity) == record
            and tablePointer(record, "archetype") == archetype and tableNumber(record, "row") == row
            and tablePointer(archetype, "entities") == entities and arraySlot(entities, row) == rowEntity
            and memory_read("int", rowEntity+12) == 3 and memory_read("double", rowEntity) == clock.entity
            and entityRecord(clock.index, clock.entity) == record
            and tablePointer(record, "archetype") == archetype and tableNumber(record, "row") == row
    end
    -- A stable snapshot pointer/version does not establish who still owns its row.
    -- Bracket the final column checks with the entity record and row owner checks.
    assert(sameRow()
        and tablePointer(archetype, "columns") == columns and arraySlot(columns, columnIndex) == column
        and memory_read("int", column+12) == 6 and memory_read("uintptr", column) == columnArray
        and arraySlot(columnArray, row) == slot and memory_read("int", slot+12) == 6
        and memory_read("uintptr", slot) == address and tableNumber(address, "version") == version
        and sameRow(),
        "Clock snapshot changed during read")
    return snapshot
end
local function clockCandidates()
    assert(active(), "Clock discovery stopped")
    local registries, indices, seenIndices = {}, {}, {}
    local inspected = 0
    for _, key in ipairs({"__DeadRailsHUDProbe", "__DeadRailsNamesProbe", "__DeadRailsValuableProbe",
        "__DeadRailsDayNightProbe", "__DeadRailsHUDSellProbe", "__DeadRailsShopECSProbe", "__DeadRailsECSProbe"}) do
        assert(active(), "Clock discovery stopped")
        local probe = env[key]
        if type(probe) == "table" then
            for _, entry in ipairs(probe) do
                inspected = inspected+1
                if inspected%128 == 0 then
                    task.wait()
                    assert(active(), "Clock discovery stopped")
                end
                -- Ignore expired cached entries so a fresh probe can recover.
                -- Filter exact keys before any native memory call.
                if type(entry) == "table" and (entry.key == "WorldTimeState"
                    or entry.key == "Valuable" or entry.key == "entity_index") then
                    pcall(function()
                        if not pointer(entry.addr) then return end
                        local tag = memory_read("int", entry.addr+12)
                        if hasStringKey(entry.addr, entry.key) then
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
    assert(active(), "Clock discovery stopped")
    assert(#components > 0, "WorldTimeState component discovery unavailable")
    assert(#indices > 0, "World clock entity index unavailable")
    local found, seen = {}, {}
    for _, index in ipairs(indices) do
        -- Cancellation stays outside protected index/row reads so it aborts
        -- the complete traversal instead of falling through to the next index.
        assert(active(), "Clock discovery stopped")
        local ok, alive, dense, sparse = pcall(function()
            local alive = tableNumber(index, "alive_count")
            assert(alive >= 0 and alive == math.floor(alive) and alive <= 65536, "Invalid clock entity index")
            local dense, sparse = tablePointer(index, "dense_array"), tablePointer(index, "sparse_array")
            return alive, dense, sparse
        end)
        if ok then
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
        end
    end
    return found
end
local clockNeedsRecovery = false
local function initializeClock()
    assert(active(), "Clock discovery stopped")
    -- Reuse verified discoveries across reruns. A fresh scan is shared with
    -- item discovery and runs once only if no usable cached clock remains.
    -- No loaded item or successful loot scan is required.
    local function discover()
        local components, indices = clockCandidates()
        return findWorldClocks(components, indices)
    end
    local ok, found = pcall(discover)
    assert(active(), "Clock discovery stopped")
    if not ok or #found == 0 then
        local _, _, searched = scanSharedGC(clockNeedsRecovery)
        clockNeedsRecovery = false
        assert(active(), "Clock discovery stopped")
        if searched then
            fieldCache, clockColumns = {}, {}
            ok, found = pcall(discover)
        end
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
    state.clock, clockNeedsRecovery = found[1], false
end
local function countdownText(seconds)
    local rounded = math.ceil(math.max(0, seconds))
    local hours, minutes = math.floor(rounded/3600), math.floor(rounded/60)%60
    if hours > 0 then return string.format("%02d:%02d:%02d", hours, minutes, rounded%60) end
    return string.format("%02d:%02d", minutes, rounded%60)
end
local function updateClock()
    assert(active(), "Clock discovery stopped")
    local camera = ws:FindFirstChildOfClass("Camera")
    local viewport = camera and camera.ViewportSize
    local y = viewport and math.max(10, viewport.Y-155) or 60
    timeLabel.Position, timeLabel.Visible = Vector2.new(44, y+100), true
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
    oreLabel.Visible, bondLabel.Visible, timeLabel.Visible = enabled, enabled, enabled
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
        local bondOK, bondError = pcall(scanBonds)
        state.bondError = not bondOK and tostring(bondError) or nil
        if not bondOK then state.bonds={} state.bondDetail=state.bondError end
        if not active() then state.stop() return end
        if not bankOK then
            state.bankError, state.bankDetail = tostring(bankError), tostring(bankError)
        end
        state.itemError = not itemOK and tostring(itemError) or nil
        if not bankOK then state.banks = {} end
        if not itemOK then state.items = {} end
        nextScan = tick() + 2
    end
    local lp = players.LocalPlayer
    local char = lp and lp.Character
    local root = char and char:FindFirstChild("HumanoidRootPart")
    state.camera, state.root = camera, root
    local bankText = state.bankError and "Bank code: scan unavailable" or "Bank code: no bank loaded"
    local itemText = "Best item: none loaded"
    local oreText = state.oreError and "Nearest ore: scan unavailable" or "Nearest ore: none loaded"
    local bondText = state.bondError and "Nearest bond: scan unavailable" or "Nearest bond: none loaded"
    local unavailable = state.trainError or state.trainBoundsUnavailable or state.itemError
    local partialFailure = state.physicsWarning or state.ecsWarning
    if unavailable then itemText = "Best item: item scan unavailable" end
    state.bestItem = nil
    state.nearestBank = nil
    state.nearestOre = nil
    state.nearestBond = nil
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
        if not state.bondError then
            local nearestBond, bondDistance, bondPosition = nil, math.huge, nil
            local liveBondErrors = 0
            for _, bond in ipairs(state.bonds) do
                local ok, position = pcall(readBondTarget, bond)
                if not ok then
                    liveBondErrors = liveBondErrors+1
                    state.bondDetail = tostring(position)
                    requestECSValidation()
                elseif position then
                    local distance = (position-origin).Magnitude
                    if finite(distance) and distance >= 0 and distance < bondDistance then
                        nearestBond, bondDistance, bondPosition = bond, distance, position
                    end
                end
            end
            if liveBondErrors > 0 then
                state.bondWarning = "Bond read(s) unavailable"
                state.bondReadErrors = (state.bondReadErrors or 0)+liveBondErrors
            end
            if liveBondErrors > 0 and not nearestBond then
                bondText = "Nearest bond: scan unavailable"
            elseif nearestBond then
                bondText = string.format("Nearest bond: %.0f studs", bondDistance)
                state.nearestBond = {entity=nearestBond.entity, distance=bondDistance, position=bondPosition}
            elseif state.bondWarning then
                bondText = "Nearest bond: scan unavailable"
            end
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
                    currentName, currentNameSource, currentNameDetail, welded = itemState(model)
                if shop or not draggable or not sellable or welded then return nil end
                if not currentValue then state.valueDetail=valueError return nil end
                local part = item.corpse and (model:FindFirstChild("HumanoidRootPart") or getPart(model)) or getPart(model)
                if not part then return nil end
                local anchored, position = portablePhysicalState(model, part, welded)
                if anchored == nil then error("Physical state unavailable") end
                if anchored or insideTrain(position) then return nil end
                item.valueSource = valueSource
                return (position - origin).Magnitude, position, currentValue,
                    currentName, currentNameSource, currentNameDetail
            end)
            if not ok then
                partialFailure=true
                state.ecsDetail=tostring(distance)
                requestECSValidation()
            end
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
        elseif partialFailure then
            itemText = "Best item: item scan unavailable"
        end
    else
        bankText, itemText = "Bank code: waiting for character", "Best item: waiting for character"
        oreText, bondText = "Nearest ore: waiting for character", "Nearest bond: waiting for character"
    end
    bankLabel.Text, itemLabel.Text = bankText, itemText
    oreLabel.Text = oreText
    bondLabel.Text = bondText
    state.message, state.itemMessage = bankText, itemText
    state.oreMessage = oreText
    state.bondMessage = bondText
    state.arrowTargets, state.arrowY = arrowTargets, y
    state.updates = state.updates + 1
end

-- Render only the three selected positions. Expensive scans never hide arrows.
local arrowRows = {bank=0, item=25, ore=50}
local function renderArrows()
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
end
local renderOK, renderConnection = pcall(function()
    return game:GetService("RunService").RenderStepped:Connect(renderArrows)
end)
if not renderOK then
    state.startupError = tostring(renderConnection)
    state.stop()
    return
end
if not active() then
    pcall(function() renderConnection:Disconnect() end)
    state.stop()
    return
end
state.renderConnection = renderConnection

local workersOK, workersError = pcall(function()
task.spawn(function()
    while state.running do
        if not active() then state.stop() break end
        local clockOK, clockError = pcall(updateClock)
        if not active() then state.stop() break end
        if not clockOK then
            clockNeedsRecovery = clockNeedsRecovery or state.clock ~= nil
            state.clock, state.timeState = nil, nil
            state.timeError, state.timeMessage = tostring(clockError), "Day/night: clock unavailable"
            timeLabel.Text = state.timeMessage
            nextClockDiscovery = tick()+2
        end
        task.wait(0.25)
    end
end)
-- A yielding clock traversal cannot delay bank, item or ore target selection.
-- Each persistent worker completes one update before starting its next pass.
task.spawn(function()
    while state.running do
        if not active() then state.stop() break end
        local ok, err = pcall(update)
        if not active() then state.stop() break end
        if not ok then
            hideArrows()
            state.arrowTargets = {}
            state.directions = {}
            if state.error ~= tostring(err) then warn(err) end
            bankLabel.Text, itemLabel.Text = "Bank code: updating...", "Best item: updating..."
            oreLabel.Text, bondLabel.Text = "Nearest ore: updating...", "Nearest bond: updating..."
            nextScan = 0
        end
        state.error = not ok and tostring(err) or nil
        task.wait(0.25)
    end
end)
end)
if not workersOK then
    state.startupError = tostring(workersError)
    state.stop()
    return
end
print("DeadRailsBankHUD started; toggle _G.DeadRailsHUDEnabled")
