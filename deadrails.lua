-- Dead Rails HUD for Matcha: bank code, most valuable loot, nearest mineable ore.
-- Stop and remove all three lines: _G.DeadRailsHUDEnabled = false
-- Restart: set it to true, then run this script again.
-- Graphic arrows point relative to camera yaw; no direction text is appended.
-- Values below were read from the game's Valuable components.
-- ShopProperty, Draggable and Sellable are checked in the replicated ECS using read-only
-- memory access. Unpaid shop stock and objects inside train bounds are skipped.
local env = _G
if env.DeadRailsBankHUD then env.DeadRailsBankHUD.stop() end
if env.DeadRailsHUDEnabled == nil then env.DeadRailsHUDEnabled = true end
if env.DeadRailsHUDEnabled ~= true then return end
local state = { running = true, banks = {}, items = {}, ores = {}, updates = 0 }
env.DeadRailsBankHUD = state
local ws = game:GetService("Workspace")
local players = game:GetService("Players")
local itemCatalog = {
    ["ammo_arrow"] = { name = "Arrows", value = 4 },
    ["ammo_ballista_bolts"] = { name = "Ballista Bolts", value = 20 },
    ["ammo_cannon_balls"] = { name = "Cannon Balls", value = 35 },
    ["ammo_heavy"] = { name = "Heavy Ammo", value = 10 },
    ["ammo_light"] = { name = "Light Ammo", value = 7 },
    ["ammo_medium"] = { name = "Medium Ammo", value = 7 },
    ["ammo_shells"] = { name = "Shotgun Shells", value = 7 },
    ["armor_chestplate"] = { name = "Chestplate", value = 50 },
    ["armor_helmet"] = { name = "Helmet", value = 40 },
    ["armor_pauldron_left"] = { name = "Left Pauldron", value = 30 },
    ["armor_pauldron_right"] = { name = "Right Pauldron", value = 30 },
    ["ballista"] = { name = "Ballista", value = 60 },
    ["bandage"] = { name = "Bandage", value = 5 },
    ["banjo"] = { name = "Banjo", value = 10 },
    ["barbed_wire"] = { name = "Barbed Wire", value = 10 },
    ["barbell"] = { name = "Barbell", value = 10 },
    ["barrel"] = { name = "Barrel", value = 5 },
    ["bear_trap"] = { name = "Bear Trap", value = 10 },
    ["blunderbuss"] = { name = "Blunderbuss", value = 21 },
    ["bolt_action_rifle"] = { name = "Bolt Action Rifle", value = 30 },
    ["bone_meal"] = { name = "Bone Meal", value = 5 },
    ["bones"] = { name = "Bones", value = 5 },
    ["book"] = { name = "Book", value = 5 },
    ["boxing_gloves"] = { name = "Boxing Gloves", value = 60 },
    ["brain_jar"] = { name = "Brain in a Jar", value = 250 },
    ["bucket"] = { name = "Bucket", value = 10 },
    ["camera"] = { name = "Camera", value = 15 },
    ["campfire"] = { name = "Campfire", value = 10 },
    ["cannon"] = { name = "Cannon", value = 200 },
    ["canteen"] = { name = "Canteen", value = 10 },
    ["cavalry_sword"] = { name = "Cavalry Sword", value = 15 },
    ["chair"] = { name = "Chair", value = 5 },
    ["coal"] = { name = "Coal", value = 10 },
    ["cooked_turkey"] = { name = "Cooked Turkey", value = 15 },
    ["corpse"] = { name = "Corpse", value = 5 },
    ["crate_sheet_metal"] = { name = "Sheet Metal Crate", value = 4 },
    ["crossbow"] = { name = "Crossbow", value = 10 },
    ["crucifix"] = { name = "Crucifix", value = 50 },
    ["dumbbell"] = { name = "Dumbbell", value = 10 },
    ["dynamite"] = { name = "Dynamite", value = 10 },
    ["electrocutioner"] = { name = "Electrocutioner", value = 150 },
    ["elephant_rifle"] = { name = "Elephant Rifle", value = 60 },
    ["excalibur"] = { name = "Excalibur", value = 40 },
    ["firework_gun"] = { name = "Firework Gun", value = 15 },
    ["flamethrower"] = { name = "Flamethrower", value = 50 },
    ["flintlock"] = { name = "Flintlock", value = 30 },
    ["glass_bottle"] = { name = "Glass Bottle", value = 30 },
    ["gold_bar"] = { name = "Gold Bar", value = 50 },
    ["gold_cup"] = { name = "Gold Cup", value = 25 },
    ["gold_nugget"] = { name = "Gold Nugget", value = 25 },
    ["gold_painting"] = { name = "Gold Painting", value = 35 },
    ["gold_plate"] = { name = "Gold Plate", value = 20 },
    ["gold_pocket_watch"] = { name = "Gold Pocket Watch", value = 15 },
    ["gold_statue"] = { name = "Gold Statue", value = 45 },
    ["gold_trophy"] = { name = "Gold Trophy", value = 25 },
    ["gunpowder_barrel"] = { name = "Gunpowder Barrel", value = 20 },
    ["holy_hand_grenade"] = { name = "Holy Hand Grenade", value = 300 },
    ["holy_water"] = { name = "Holy Water", value = 30 },
    ["horse_cart"] = { name = "Horse Cart", value = 25 },
    ["horse_feed"] = { name = "Horse Feed", value = 5 },
    ["horse_whistle"] = { name = "Horse Whistle", value = 15 },
    ["horseshoes"] = { name = "Horseshoes", value = 25 },
    ["jade_sword"] = { name = "Jade Sword", value = 250 },
    ["kettlebell_flat"] = { name = "Flat kettlebell", value = 10 },
    ["kettlebell_round"] = { name = "Round kettlebell", value = 10 },
    ["landmine"] = { name = "Landmine", value = 15 },
    ["lantern"] = { name = "Lantern", value = 7 },
    ["lightning_rod"] = { name = "Lightning Rod", value = 10 },
    ["lincolns_ghosts_top_hat"] = { name = "Lincoln's Ghost's Top Hat", value = 40 },
    ["lincolns_top_hat"] = { name = "Lincoln's Top Hat", value = 25 },
    ["longinus_spear"] = { name = "Spear of Longinus", value = 300 },
    ["mauser"] = { name = "Mauser", value = 14 },
    ["maxim_gun"] = { name = "Maxim Gun", value = 60 },
    ["mining_helmet"] = { name = "Mining Helmet", value = 15 },
    ["molotov"] = { name = "Molotov", value = 15 },
    ["navy_revolver"] = { name = "Navy Revolver", value = 20 },
    ["occult_currency"] = { name = "Occult Currency", value = 20 },
    ["occult_dagger"] = { name = "Occult Dagger", value = 15 },
    ["occult_hex_stones"] = { name = "Hex Stones", value = 10 },
    ["pickaxe"] = { name = "Pickaxe", value = 15 },
    ["ray_pistol"] = { name = "Ray Pistol", value = 100 },
    ["ray_rifle"] = { name = "Ray Rifle", value = 100 },
    ["revolver"] = { name = "Revolver", value = 15 },
    ["revolver_rifle"] = { name = "Revolver Rifle", value = 20 },
    ["rifle"] = { name = "Rifle", value = 30 },
    ["ritual_ash"] = { name = "Ritual Ash", value = 10 },
    ["rope"] = { name = "Rope", value = 5 },
    ["saddle"] = { name = "Saddle", value = 25 },
    ["sand_painting"] = { name = "Sand Buried Painting", value = 30 },
    ["sand_pocket_watch"] = { name = "Sand Buried Pocket Watch", value = 10 },
    ["sawed_off_shotgun"] = { name = "Sawed-Off Shotgun", value = 20 },
    ["sheet_metal"] = { name = "Sheet Metal", value = 10 },
    ["shotgun"] = { name = "Shotgun", value = 21 },
    ["silver_bar"] = { name = "Silver Bar", value = 25 },
    ["silver_cup"] = { name = "Silver Cup", value = 12 },
    ["silver_nugget"] = { name = "Silver Nugget", value = 12 },
    ["silver_painting"] = { name = "Silver Painting", value = 12 },
    ["silver_plate"] = { name = "Silver Plate", value = 10 },
    ["silver_pocket_watch"] = { name = "Silver Pocket Watch", value = 7 },
    ["silver_statue"] = { name = "Silver Statue", value = 20 },
    ["silver_trophy"] = { name = "Silver Trophy", value = 12 },
    ["skeleton_grenade"] = { name = "Skeleton Grenade", value = 30 },
    ["snake_oil"] = { name = "Snake Oil", value = 15 },
    ["spear"] = { name = "Spear", value = 15 },
    ["stone_statue"] = { name = "Stone Statue", value = 5 },
    ["strange_mask"] = { name = "Strange Mask", value = 250 },
    ["teapot"] = { name = "Teapot", value = 5 },
    ["tesla_cannon"] = { name = "Tesla Cannon", value = 375 },
    ["thompson"] = { name = "Thompson", value = 50 },
    ["tomahawk"] = { name = "Tomahawk", value = 15 },
    ["torch"] = { name = "Torch", value = 5 },
    ["vampire_knife"] = { name = "Vampire Knife", value = 100 },
    ["vase_1"] = { name = "Vase", value = 5 },
    ["vase_2"] = { name = "Vase", value = 5 },
    ["wheel"] = { name = "Wheel", value = 5 },
    ["wood_club"] = { name = "Wooden club", value = 10 },
    ["wood_painting"] = { name = "Wooden Painting", value = 5 },
}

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
local bankLabel = makeLabel("Bank code: searching...", Color3.fromRGB(255, 220, 70))
local itemLabel = makeLabel("Best item: searching...", Color3.fromRGB(100, 240, 170))
local oreLabel = makeLabel("Nearest ore: searching...", Color3.fromRGB(100, 190, 255))
state.label, state.itemLabel, state.oreLabel = bankLabel, itemLabel, oreLabel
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
local fieldCache, archetypeCache = {}, {}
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
    local log = memory_read("byte", address+3)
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
local function initializeECS()
    local samples = {}
    local roots = {ws}
    local objects = ws:FindFirstChild("ObjectModels")
    if objects then roots[#roots+1] = objects end
    for _, objects in ipairs(roots) do
        for _, model in ipairs(objects:GetChildren()) do
            local id = model:GetAttribute("entity_client")
            if model.ClassName == "Model" and itemCatalog[model.Name] and type(id) == "number" and id > 0 then
                samples[#samples+1] = id
                if #samples >= 3 then break end
            end
        end
        if #samples >= 3 then break end
    end
    assert(#samples > 0, "No replicated ECS sample loaded")
    local function inspect(probes)
        local shop, draggable, sellable, indices = nil, nil, nil, {}
        for _, probe in ipairs(probes) do
            for _, entry in ipairs(probe) do
                local tag = memory_read("int", entry.addr+12)
                if not hasStringKey(entry.addr, entry.key) then
                    -- Heap scanners also report incidental matches; verify each key.
                elseif tag == 3 and (entry.key == "ShopProperty" or entry.key == "Draggable" or entry.key == "Sellable") then
                    local id = memory_read("double", entry.addr)
                    if id > 0 and id < 16777216 and id == math.floor(id) then
                        if entry.key == "ShopProperty" then shop=id
                        elseif entry.key == "Sellable" then sellable=id else draggable=id end
                    end
                elseif tag == 6 and entry.key == "entity_index" then
                    indices[#indices+1] = memory_read("uintptr", entry.addr)
                end
            end
        end
        if not shop or not draggable or not sellable then return nil end
        for _, entityIndex in ipairs(indices) do
            local ok = pcall(function()
                for _, id in ipairs(samples) do entityRecord(entityIndex, id) end
            end)
            if ok then return {index=entityIndex, shop=shop, draggable=draggable, sellable=sellable} end
        end
    end
    local probes = {}
    for _, key in ipairs({"__DeadRailsHUDSellProbe", "__DeadRailsHUDProbe", "__DeadRailsShopECSProbe", "__DeadRailsECSProbe"}) do
        if type(env[key]) == "table" then probes[#probes+1]=env[key] end
    end
    local ecs = inspect(probes)
    if not ecs then
        env.__DeadRailsHUDProbe = getgc({"ShopProperty", "Draggable", "Sellable", "entity_index"})
        fieldCache = {}
        ecs = inspect({env.__DeadRailsHUDProbe})
    end
    assert(ecs, "Replicated ECS state unavailable")
    state.ecs = ecs
end
local function itemFlags(model)
    local ecs = state.ecs
    assert(ecs, "ECS not initialized")
    local entity = model:GetAttribute("entity_client")
    assert(type(entity) == "number" and entity > 0, "Item entity unavailable")
    local record = entityRecord(ecs.index, entity)
    local archetype = tablePointer(record, "archetype")
    local cached = archetypeCache[archetype]
    if cached then return cached.shop, cached.draggable, cached.sellable end
    local types = tablePointer(archetype, "types")
    local size = memory_read("int", types+8)
    assert(size > 0 and size <= 512, "Invalid ECS type list")
    local shop, draggable, sellable = false, false, false
    for i=1,size do
        local node = arraySlot(types, i)
        local tag = memory_read("int", node+12)
        if tag ~= 0 then
            assert(tag == 3, "Invalid ECS component type")
            local id = memory_read("double", node)
            if id == ecs.draggable then draggable=true end
            if id == ecs.sellable then sellable=true end
            if id >= 281474976710656 and math.floor(id/16777216)%16777216 == ecs.shop then shop=true end
        end
    end
    archetypeCache[archetype] = {shop=shop, draggable=draggable, sellable=sellable}
    return shop, draggable, sellable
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
    if not state.ecs then initializeECS() end
    fieldCache, archetypeCache = {}, {}
    local result, count = {}, 0
    local rejected = {anchored=0, train=0, shop=0, notDraggable=0, notSellable=0, physics=0, ecs=0}
    local function consider(model, folderAddress, data, corpse)
        local flagOK, shop, draggable, sellable = pcall(itemFlags, model)
        if not flagOK then rejected.ecs=rejected.ecs+1 state.ecsDetail=tostring(shop) return end
        if shop then rejected.shop=rejected.shop+1 return end
        if not sellable then rejected.notSellable=rejected.notSellable+1 return end
        if not draggable then rejected.notDraggable=rejected.notDraggable+1 return end
        local part = corpse and (model:FindFirstChild("HumanoidRootPart") or getPart(model)) or getPart(model)
        if not part then return end
        local anchored, position = readPhysicalState(part)
        if anchored == nil then rejected.physics = rejected.physics+1 return end
        if anchored then rejected.anchored = rejected.anchored+1 return end
        if insideTrain(position) then rejected.train = rejected.train+1 return end
        result[#result+1] = {model=model, key=model.Name, name=data.name, value=data.value,
            folderAddress=folderAddress, corpse=corpse}
        count = count+1
    end
    -- Streamed dropped objects also appear directly under Workspace.
    local roots = {ws}
    for _, folderName in ipairs({"ObjectModels", "RuntimeItems", "RuntimeEntities", "RuntimeEnemies", "NightEnemies"}) do
        local folder = ws:FindFirstChild(folderName)
        if folder then roots[#roots+1] = folder end
    end
    for _, folder in ipairs(roots) do
            local folderAddress = folder.Address
            for _, model in ipairs(folder:GetChildren()) do
                local ok, err = pcall(function()
                    if model.ClassName ~= "Model" then return end
                    local data = itemCatalog[model.Name]
                    if data then
                        consider(model, folderAddress, data, false)
                    else
                        local hum = model:FindFirstChild("Humanoid")
                        if hum and hum.Health <= 0 then
                            local value = model:GetAttribute("Value")
                            -- NPC corpses have their own value; the generic corpse
                            -- object's $5 must never be assigned to every dead NPC.
                            if type(value) == "number" and value > 0 then
                                local name = model:GetAttribute("EntityName")
                                if type(name) ~= "string" then name=model.Name end
                                consider(model, folderAddress, {name=name .. " corpse",value=value}, true)
                            end
                        end
                    end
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

local nextScan = 0
local function update()
    local arrowTargets = {}
    local enabled = env.DeadRailsHUDEnabled == true
    state.enabled = enabled
    bankLabel.Visible, itemLabel.Visible = enabled, enabled
    oreLabel.Visible = enabled
    if not enabled then state.stop() return end
    if tick() >= nextScan then
        local bankOK, bankError = pcall(scanBanks)
        local oreOK, oreError = pcall(scanOres)
        state.oreError = not oreOK and tostring(oreError) or nil
        if not oreOK then state.ores={} end
        local trainOK, trainError = pcall(scanTrains)
        state.trainError = not trainOK and tostring(trainError) or nil
        local itemOK, itemError = false, "Train bounds unavailable"
        if trainOK then itemOK, itemError = pcall(scanItems) end
        state.bankError = not bankOK and tostring(bankError) or nil
        state.itemError = not itemOK and tostring(itemError) or nil
        if not bankOK then state.banks = {} end
        if not itemOK then state.items = {} end
        nextScan = tick() + 2
    end
    local camera = ws:FindFirstChildOfClass("Camera")
    local viewport = camera and camera.ViewportSize
    local y = viewport and math.max(10, viewport.Y - 105) or 60
    bankLabel.Position = Vector2.new(44, y)
    itemLabel.Position = Vector2.new(44, y + 25)
    oreLabel.Position = Vector2.new(44, y + 50)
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
            local ok, distance, position = pcall(function()
                local model = item.model
                local parent = model.Parent
                if not parent or parent.Address ~= item.folderAddress or model.Name ~= item.key then return nil end
                local shop, draggable, sellable = itemFlags(model)
                if shop or not draggable or not sellable then return nil end
                local part = item.corpse and (model:FindFirstChild("HumanoidRootPart") or getPart(model)) or getPart(model)
                if not part then return nil end
                if item.corpse then
                    local hum = model:FindFirstChild("Humanoid")
                    if not hum or hum.Health > 0 then return nil end
                end
                local anchored, position = readPhysicalState(part)
                if anchored == nil then error("Physical state unavailable") end
                if anchored or insideTrain(position) then return nil end
                return (position - origin).Magnitude, position
            end)
            if not ok then unavailable=true state.ecsDetail=tostring(distance) end
            if ok and distance and (item.value > bestValue or (item.value == bestValue and distance < itemDistance)) then
                best, bestValue, itemDistance, itemPosition = item, item.value, distance, position
            end
        end
        if unavailable then
            itemText = "Best item: item scan unavailable"
        elseif best then
            itemText = string.format("Best item: %s | $%s | %.0f studs", best.name, tostring(best.value), itemDistance)
            arrowTargets.item = itemPosition
            state.bestItem = {name=best.name, value=best.value, distance=itemDistance, position=itemPosition}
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
    if env.DeadRailsHUDEnabled ~= true then state.stop() return end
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
        if env.DeadRailsHUDEnabled ~= true then state.stop() break end
        local ok, err = pcall(update)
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
