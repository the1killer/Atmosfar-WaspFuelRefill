-- UE4SS Lua Mod: Wasp Fuel Refilling System
-- Auto-refuels docked fighter wasps from the CloudCruiser's fuel reserves
-- Version: 1.0.0

local MOD_NAME = "WaspFuelRefill"
local MOD_VERSION = "1.0.0"
local REFUEL_INTERVAL = 0.5  -- Seconds between refuel checks
local ENABLE_DEBUG_LOGGING = false  -- Set to true for troubleshooting

local last_refuel_check = 0

-- ============================================================================
-- LOGGING FUNCTIONS (must be defined first!)
-- ============================================================================

local function log_info(message)
    print(string.format("[%s] %s", MOD_NAME, message))
end

local function log_error(message)
    print(string.format("[%s] ERROR: %s", MOD_NAME, message))
end

local function log_warn(message)
    print(string.format("[%s] WARNING: %s", MOD_NAME, message))
end

local function log_debug(message)
    if ENABLE_DEBUG_LOGGING then
        print(string.format("[%s] DEBUG: %s", MOD_NAME, message))
    end
end

-- ============================================================================
-- UTILITY FUNCTIONS
-- ============================================================================

-- Check if we're in the actual game level (not main menu)
local function is_game_level_loaded()
    -- Try to find any landing pads on the game level
    local success, pads = pcall(function()
        return FindAllOf("BP_LandingPad_C")
    end)
    
    if not success or not pads then
        log_debug("is_game_level_loaded: FindAllOf failed")
        return false
    end
    
    -- Check if we have pads and at least one is on L_Game (not L_Start)
    if type(pads) == "table" and #pads > 0 then
        for _, pad in ipairs(pads) do
            if pad and pad:IsValid() then
                local pad_name = pad:GetFullName()
                if pad_name:find("L_Game") then
                    log_debug("is_game_level_loaded: Found L_Game pad - TRUE")
                    return true
                end
            end
        end
    end
    
    log_debug("is_game_level_loaded: No L_Game pads found yet")
    return false
end

-- Ceiling function for rounding up
local function math_ceil(value)
    if value == nil then return 0 end
    local floored = math.floor(value)
    return (value > floored) and (floored + 1) or floored
end

-- Safe type conversion
local function to_number(value, default)
    if value == nil then return default or 0 end
    local num = tonumber(value)
    return num or (default or 0)
end

-- Validate actor is valid and not destroyed
local function is_actor_valid(actor)
    if actor == nil then return false end
    
    local actor_str = tostring(actor)
    
    -- TrivialObject means empty/null reference - reject it
    if actor_str:find("TrivialObject") then
        return false
    end
    
    -- UObject, AActor, and other valid types should have IsValid
    local success, is_valid = pcall(function()
        return actor:IsValid()
    end)
    
    return success and is_valid
end

-- ============================================================================
-- PROPERTY OPERATIONS
-- ============================================================================

local function get_property_safe(actor, property_name)
    if not is_actor_valid(actor) then
        return nil
    end
    
    -- Try bracket notation first (works for TrivialObjects from FindAllOf)
    local success, result = pcall(function()
        return actor[property_name]
    end)
    
    if success and result then
        return result
    end
    
    -- Fallback to GetProperty method if available
    local success2, result2 = pcall(function()
        return actor:GetProperty(property_name)
    end)
    
    if success2 and result2 then
        return result2
    end
    
    return nil
end

local function set_property_safe(actor, property_name, value)
    if not is_actor_valid(actor) then
        return false
    end
    
    if value == nil then
        log_debug("Attempted to set " .. property_name .. " to nil")
        return false
    end
    
    -- Try bracket notation first (works for TrivialObjects from FindAllOf)
    local success = pcall(function()
        actor[property_name] = value
    end)
    
    if success then
        return true
    end
    
    -- Fallback to SetProperty method if available
    local success2 = pcall(function()
        actor:SetProperty(property_name, value)
    end)
    
    if success2 then
        return true
    end
    
    log_error("Failed to set property " .. property_name .. " to value " .. tostring(value))
    return false
end

-- ============================================================================
-- FUEL TANK DISCOVERY
-- ============================================================================

-- Method 1: Get fuel tanks by component names
local function get_fuel_tanks_by_name(fuel_group)
    if not is_actor_valid(fuel_group) then
        return {}
    end

    local fuel_tanks = {}
    local owner = nil
    
    -- Get the owner (CloudCruiser) of the FuelGroup
    local success = pcall(function()
        owner = fuel_group:GetOuter()
    end)
    
    if not success or not is_actor_valid(owner) then
        log_debug("Could not get owner of FuelGroup")
        return {}
    end

    -- Get all components of the owner
    local components = nil
    success = pcall(function()
        components = owner:GetAllComponents()
    end)
    
    if not success or not components or not components:IsValid() then
        log_debug("Could not get components from owner")
        return {}
    end

    local num_components = components:Num()
    log_debug("Found " .. num_components .. " components in CloudCruiser")
    
    -- Iterate through components looking for StoredFuelVital
    for i = 0, num_components - 1 do
        local component = components:Get(i)
        
        if is_actor_valid(component) then
            local component_name = ""
            local name_success = pcall(function()
                component_name = component:GetName()
            end)
            
            if name_success and component_name then
                log_debug("Component " .. i .. ": " .. component_name)
                
                if string.find(component_name, "StoredFuelVital") then
                    table.insert(fuel_tanks, component)
                    log_debug("  -> Added to fuel tanks")
                end
            end
        end
    end

    return fuel_tanks
end

-- Method 2: Get fuel tanks from FuelGroup Vitals array
local function get_fuel_tanks_from_property(fuel_group)
    if not is_actor_valid(fuel_group) then
        return {}
    end

    local fuel_tanks = {}
    
    -- Try to get the Vitals array property using bracket notation
    local vitals = fuel_group["Vitals"]
    if vitals == nil then
        return {}
    end

    -- Try direct iteration with ipairs (with safety limit)
    if type(vitals) == "userdata" then
        local safety_count = 0
        for i, v in ipairs(vitals) do
            safety_count = safety_count + 1
            if safety_count > 100 then
                break
            end
            
            if is_actor_valid(v) then
                table.insert(fuel_tanks, v)
            end
        end
    elseif type(vitals) == "table" then
        for i, vital_ref in ipairs(vitals) do
            if is_actor_valid(vital_ref) then
                table.insert(fuel_tanks, vital_ref)
            end
        end
    end

    return fuel_tanks
end

-- Combined method: Try multiple approaches
local function get_fuel_tanks(fuel_group)
    if not is_actor_valid(fuel_group) then
        log_error("FuelGroup is not valid")
        return {}
    end

    -- Try method 1: Get by component names
    local tanks = get_fuel_tanks_by_name(fuel_group)
    if #tanks > 0 then
        log_debug("Found " .. #tanks .. " fuel tanks via component name search")
        return tanks
    end

    -- Try method 2: Get from Vitals property
    tanks = get_fuel_tanks_from_property(fuel_group)
    if #tanks > 0 then
        log_debug("Found " .. #tanks .. " fuel tanks via Vitals property")
        return tanks
    end

    log_error("Could not find any fuel tanks")
    return {}
end

-- ============================================================================
-- MAIN REFUELING LOGIC
-- ============================================================================

local function refuel_docked_wasp(landing_pad)
    if not is_actor_valid(landing_pad) then
        return false, "Landing pad is not valid"
    end

    log_debug("Checking landing pad [index: ?] for docked wasp")
    log_debug("  Landing pad object: " .. tostring(landing_pad))
    
    local pad_full_name = landing_pad:GetFullName()
    log_debug("  Landing pad full name: " .. pad_full_name)

    -- Determine which property name to use based on pad class
    local docked_wasp_property = "DockedWasp"
    if pad_full_name:find("BP_SmallLandingPad_C") then
        docked_wasp_property = "Docking Wasp"
        log_debug("  Detected small landing pad, using 'Docking Wasp' property")
    else
        log_debug("  Detected standard landing pad, using 'DockedWasp' property")
    end
    
    -- Step 1: Check if a wasp is docked
    local docked_wasp = get_property_safe(landing_pad, docked_wasp_property)
    log_debug("  " .. docked_wasp_property .. " result: " .. tostring(docked_wasp))
    
    if not is_actor_valid(docked_wasp) then
        log_debug("  -> No valid docked wasp found")
        return false, "No docked wasp"
    end

    log_debug("  -> Found docked wasp!")

    -- Step 2: Get the CloudCruiser reference
    local cloud_cruiser = get_property_safe(landing_pad, "CloudCruiserRef")
    if not is_actor_valid(cloud_cruiser) then
        return false, "CloudCruiser reference not valid"
    end

    log_debug("  -> Found CloudCruiser reference")

    -- Step 3: Get the FuelGroup from the CloudCruiser
    local fuel_group = get_property_safe(cloud_cruiser, "FuelGroup")
    if not is_actor_valid(fuel_group) then
        return false, "FuelGroup not valid"
    end

    log_debug("Found FuelGroup")

    -- Step 4: Get the wasp's fuel vital component
    local wasp_fuel_vital = get_property_safe(docked_wasp, "Fuel")
    if not is_actor_valid(wasp_fuel_vital) then
        return false, "Wasp Fuel vital not valid"
    end

    log_debug("Found wasp Fuel vital")

    -- Step 5: Get wasp fuel status
    local wasp_max_fuel = to_number(get_property_safe(wasp_fuel_vital, "MaxValue"), 100)
    local wasp_current_fuel = to_number(get_property_safe(wasp_fuel_vital, "Value"), 0)

    log_debug(string.format("Wasp fuel status: %.2f / %.2f", wasp_current_fuel, wasp_max_fuel))

    local fuel_needed = wasp_max_fuel - wasp_current_fuel

    -- If wasp is already full (within 0.1 tolerance), nothing to do
    if fuel_needed <= 0.1 then
        log_debug("Wasp is already full or nearly full")
        return false, "Wasp already full"
    end

    -- Step 6: Get all fuel tanks from the CloudCruiser
    local fuel_tanks = get_fuel_tanks(fuel_group)
    
    if #fuel_tanks == 0 then
        log_debug("Method 1 (components) failed, trying Method 2 (Vitals property)...")
        fuel_tanks = get_fuel_tanks_from_property(fuel_group)
    end
    
    if #fuel_tanks == 0 then
        return false, "No fuel tanks found"
    end

    log_debug("Found " .. #fuel_tanks .. " fuel tanks")

    -- Step 7: Collect fuel from available tanks
    local fuel_collected = 0
    local tanks_used = 0
    local tanks_tried = 0

    for tank_index, fuel_tank_vital in ipairs(fuel_tanks) do
        if is_actor_valid(fuel_tank_vital) then
            tanks_tried = tanks_tried + 1
            
            local tank_current = to_number(get_property_safe(fuel_tank_vital, "Value"), 0)
            local tank_max = to_number(get_property_safe(fuel_tank_vital, "MaxValue"), 100)

            log_debug(string.format("Tank %d: %.2f / %.2f", tank_index, tank_current, tank_max))

            if tank_current > 0.1 then
                -- Calculate how much we can take from this tank
                local amount_to_take = math.min(tank_current, fuel_needed - fuel_collected)
                amount_to_take = math.max(0, amount_to_take)

                if amount_to_take > 0.01 then
                    -- Remove fuel from tank
                    local new_tank_value = tank_current - amount_to_take
                    set_property_safe(fuel_tank_vital, "Value", new_tank_value)
                    fuel_collected = fuel_collected + amount_to_take
                    tanks_used = tanks_used + 1
                    
                    log_debug(string.format("  -> Took %.2f from tank %d", amount_to_take, tank_index))
                end

                -- If we have enough fuel, stop collecting
                if fuel_collected >= fuel_needed - 0.01 then
                    log_debug("Collected enough fuel, stopping search")
                    break
                end
            end
        end
    end

    -- Step 8: Add collected fuel to wasp's tank (rounded up to whole number)
    if fuel_collected > 0.01 then
        local fuel_to_add = math_ceil(fuel_collected)
        local new_wasp_fuel = math.min(wasp_current_fuel + fuel_to_add, wasp_max_fuel)
        
        log_debug("Attempting to set wasp fuel to " .. new_wasp_fuel)
        
        if set_property_safe(wasp_fuel_vital, "Value", new_wasp_fuel) then
            -- Verify the value was actually set
            local verify_fuel = get_property_safe(wasp_fuel_vital, "Value")
            verify_fuel = to_number(verify_fuel, 0)
            
            log_debug("Verified fuel value after set: " .. verify_fuel)
            
            if verify_fuel >= new_wasp_fuel - 0.5 then
                log_info(string.format(
                    "REFUEL SUCCESS | Wasp: %.1f/%.1f (added %.1f up) | Used %d/%d tanks",
                    new_wasp_fuel,
                    wasp_max_fuel,
                    fuel_to_add,
                    tanks_used,
                    tanks_tried
                ))
                
                return true, "Refuel successful"
            else
                log_error("Fuel value was not actually set (expected " .. new_wasp_fuel .. ", got " .. verify_fuel .. ")")
                return false, "Failed to set wasp fuel value"
            end
        else
            return false, "Failed to set wasp fuel value"
        end
    else
        return false, "No fuel collected"
    end
end

-- ============================================================================
-- MAIN TICKER
-- ============================================================================

local function check_all_landing_pads()
    local landing_pads = FindAllActorsOfClass("BP_LandingPad_C")
    
    if not landing_pads or not landing_pads:IsValid() then
        log_debug("Could not find landing pads array")
        return
    end

    local num_pads = landing_pads:Num()
    
    if num_pads == 0 then
        log_debug("No landing pads found in level")
        return
    end

    log_debug("Checking " .. num_pads .. " landing pads")

    for i = 0, num_pads - 1 do
        local landing_pad = landing_pads:Get(i)
        if is_actor_valid(landing_pad) then
            local success, message = refuel_docked_wasp(landing_pad)
            if not success then
                log_debug("Landing pad " .. i .. ": " .. message)
            end
        end
    end
end

-- ============================================================================
-- HOOKS & REGISTRATION
-- ============================================================================

-- Store detected landing pads
local detected_landing_pads = {}

-- Debug: dump all properties of a landing pad (only called on first pad of each type)
local function dump_landing_pad_properties(pad)
    if not pad or not pad:IsValid() then
        return
    end
    
    log_debug("Landing pad: " .. tostring(pad))
    
    -- Check if wasp is docked
    local docked = pad["DockedWasp"]
    if docked and docked:IsValid() then
        log_debug("  Has docked wasp")
    else
        log_debug("  No docked wasp")
    end
end

-- Try to find all landing pads by class name
local function find_all_landing_pads()
    local pad_classes = {"BP_LandingPad_C", "BP_SmallLandingPad_C"}
    local total_found = 0
    
    for _, class_name in ipairs(pad_classes) do
        local success, pads = pcall(function()
            return FindAllOf(class_name)
        end)
        
        log_debug("Searching for class: " .. class_name .. " | Success: " .. tostring(success) .. " | Found: " .. tostring(pads ~= nil))
        
        if success and pads and type(pads) == "table" then
            log_debug("  Result is a table, checking " .. #pads .. " items")
            for i, pad in ipairs(pads) do
                log_debug("  [" .. i .. "] Pad: " .. tostring(pad) .. " | IsValid: " .. tostring(pad:IsValid()))
                if pad and pad:IsValid() then
                    -- Check if this pad is already in the list (avoid duplicates)
                    local already_added = false
                    for _, existing_pad in ipairs(detected_landing_pads) do
                        if existing_pad == pad then
                            already_added = true
                            break
                        end
                    end
                    
                    if not already_added then
                        table.insert(detected_landing_pads, pad)
                        total_found = total_found + 1
                        log_debug("    -> Added to monitoring")
                    else
                        log_debug("    -> Already in list, skipping")
                    end
                end
            end
        else
            log_debug("  Result was not a valid table or search failed")
        end
    end
    
    if total_found > 0 then
        log_info("Found and monitoring " .. total_found .. " landing pad(s)")
        return true
    else
        log_warn("Could not find any landing pads")
        return false
    end
end

-- Callback when a new landing pad is spawned
local function on_landing_pad_created(landing_pad)
    if landing_pad and landing_pad:IsValid() then
        -- Check if already in list
        local already_added = false
        for _, existing_pad in ipairs(detected_landing_pads) do
            if existing_pad == landing_pad then
                already_added = true
                break
            end
        end
        
        if not already_added then
            log_info("Landing pad #" .. (#detected_landing_pads + 1) .. " detected and added to monitoring")
            table.insert(detected_landing_pads, landing_pad)
            log_debug("Total pads being monitored: " .. #detected_landing_pads)
            
            -- Try refuel immediately
            refuel_docked_wasp(landing_pad)
        end
    end
end

-- Hook into new BP_LandingPad creation (for dynamically spawned pads)
NotifyOnNewObject("/Game/Project/CloudCruiser/CloudCruiserBaseBuilding/Interiors/Modules/CC_LandingPad/Blueprints/BP_LandingPad.BP_LandingPad_C", on_landing_pad_created)

-- Hook into new BP_SmallLandingPad creation (for dynamically spawned small pads)
NotifyOnNewObject("/Game/Project/CloudCruiser/CloudCruiserBaseBuilding/Interiors/Modules/CC_LandingPad/Blueprints/BP_SmallLandingPad.BP_SmallLandingPad_C", on_landing_pad_created)

-- Periodic refuel check
local function run_periodic_refuel_check()
    ExecuteInGameThread(function()
        log_debug("=" .. string.rep("=", 50))
        log_debug("Periodic check - Total pads: " .. #detected_landing_pads)
        
        -- Check all detected landing pads
        for i = #detected_landing_pads, 1, -1 do
            local pad = detected_landing_pads[i]
            log_debug("Checking pad index: " .. i .. " / " .. #detected_landing_pads)
            
            -- Remove invalid pads from the list
            if not pad or not pad:IsValid() then
                log_debug("  -> Pad " .. i .. " is invalid, removing")
                table.remove(detected_landing_pads, i)
            else
                -- Try to refuel
                local success, msg = refuel_docked_wasp(pad)
                log_debug("  -> Pad " .. i .. " refuel result: " .. (success and "SUCCESS" or msg))
            end
        end
        
        log_debug("=" .. string.rep("=", 50))
        
        -- Schedule next check - convert to integer milliseconds
        if REFUEL_INTERVAL then
            local delay_ms = math.floor(REFUEL_INTERVAL * 1000)
            if delay_ms < 1 then delay_ms = 1 end  -- Minimum 1ms
            
            ExecuteWithDelay(delay_ms, function()
                run_periodic_refuel_check()
            end)
        end
    end)
end

-- Start the periodic checks - retry until game level is loaded
local function start_mod_if_game_loaded()
    log_debug("start_mod_if_game_loaded() called")
    
    if not is_game_level_loaded() then
        log_debug("start_mod_if_game_loaded: Game not loaded yet, retrying in 2 seconds")
        -- Game hasn't loaded yet, retry in 2 seconds
        ExecuteWithDelay(2000, start_mod_if_game_loaded)
        return
    end
    
    log_info("Game level detected - starting mod")
    
    -- Remove any pads from main menu (they're on L_Start)
    for i = #detected_landing_pads, 1, -1 do
        local pad = detected_landing_pads[i]
        if pad and pad:IsValid() then
            local pad_name = pad:GetFullName()
            if pad_name:find("L_Start") then
                table.remove(detected_landing_pads, i)
            end
        end
    end
    
    find_all_landing_pads()
    
    log_debug("Starting periodic refuel check loop")
    -- Always start the periodic check loop, even if no pads found yet
    -- They may be added dynamically via NotifyOnNewObject
    ExecuteWithDelay(1000, function()
        run_periodic_refuel_check()
    end)
end

log_debug("Scheduling initial game level check in 1 second")
-- Start attempting to initialize after 1 second
ExecuteWithDelay(1000, start_mod_if_game_loaded)

-- ============================================================================
-- INITIALIZATION
-- ============================================================================

log_info("============================================")
log_info("Wasp Fuel Refill Mod v" .. MOD_VERSION)
log_info("============================================")
log_info("Status: LOADED")
log_info("Check interval: " .. REFUEL_INTERVAL .. " seconds")
log_info("Debug logging: " .. (ENABLE_DEBUG_LOGGING and "ENABLED" or "DISABLED"))
log_info("============================================")

