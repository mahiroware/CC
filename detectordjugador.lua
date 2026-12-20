--[[
  LOCATOR.lua - Buscador de jugadores con Advanced Peripherals
  Compatible con CC:Tweaked + Advanced Peripherals (Player Detector)

  Uso:
    wget <URL_DE_GITHUB> locator.lua
    locator
--]]

local DETECTOR_TYPES = { "playerDetector", "player_detector", "advancedperipherals:player_detector" }
local DEFAULT_RANGE = 50

----------------------------------------------------------------------
-- FUNCIONES AUXILIARES
----------------------------------------------------------------------

local function findDetector()
    for _, t in ipairs(DETECTOR_TYPES) do
        local detector = peripheral.find(t)
        if detector then return detector end
    end
    return nil, "No se encontró ningún Player Detector conectado."
end

local function getOnlinePlayers(detector)
    local ok, result = pcall(detector.getOnlinePlayers)
    if not ok or type(result) ~= "table" then
        return nil, "No se pudo obtener la lista de jugadores online."
    end
    return result
end

local function getPlayersInRange(detector, range)
    local ok, result = pcall(detector.getPlayersInRange, range)
    if not ok or type(result) ~= "table" then
        return nil, "No se pudo escanear jugadores en rango."
    end
    return result
end

local function getPlayerPosition(detector, username)
    local ok, result = pcall(detector.getPlayerPos, username)
    if not ok then
        return nil, "Error al consultar al detector: " .. tostring(result)
    end
    if type(result) ~= "table" or next(result) == nil then
        return nil, "El jugador '" .. username .. "' no está online o no se pudo detectar."
    end
    return result
end

-- Posición propia (opcional, requiere GPS)
local function getMyPosition()
    if not gps then return nil end
    local x, y, z = gps.locate(2)
    if x then return { x = x, y = y, z = z } end
    return nil
end

local function distanceTo(a, b)
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function showPosition(name, pos)
    print("")
    print("=== POSICIÓN ENCONTRADA ===")
    print("Nombre:     " .. name)
    print("Dimensión:  " .. tostring(pos.dimension or "desconocida"))
    print(string.format("Coordenadas: X=%.1f  Y=%.1f  Z=%.1f",
          pos.x or 0, pos.y or 0, pos.z or 0))
    if pos.health then
        print(string.format("Vida:       %.1f / %.1f", pos.health, pos.maxHealth or 0))
    end

    local me = getMyPosition()
    if me and pos.x then
        print(string.format("Distancia:  %.1f bloques", distanceTo(me, pos)))
    end
    print("===========================")
end

local function header()
    term.clear()
    term.setCursorPos(1, 1)
    print("=== LOCATOR - Advanced Peripherals ===")
end

----------------------------------------------------------------------
-- MENÚ PRINCIPAL
----------------------------------------------------------------------

local function main()
    header()
    print("Buscador de jugadores para CC:Tweaked")
    print("")

    local detector, err = findDetector()
    if not detector then
        print("ERROR: " .. err)
        print("")
        print("Requisitos:")
        print("- Coloca un Player Detector")
        print("- Conecta la computadora a su lado o con modem")
        return
    end
    print("Detector encontrado correctamente.")

    while true do
        print("")
        print("Opciones:")
        print("  1. Ver jugadores online")
        print("  2. Escanear jugadores en rango")
        print("  3. Buscar posición de un jugador")
        print("  4. Salir")
        write("\nSelecciona una opción: ")
        local opcion = read()

        if opcion == "1" then
            local players, e = getOnlinePlayers(detector)
            if not players then
                print("ERROR: " .. e)
            else
                print("\nJugadores online (" .. #players .. "):")
                if #players == 0 then print("  (ninguno)") end
                for i, name in ipairs(players) do
                    print("  " .. i .. ". " .. tostring(name))
                end
            end

        elseif opcion == "2" then
            write("Rango en bloques (default " .. DEFAULT_RANGE .. "): ")
            local rango = tonumber(read()) or DEFAULT_RANGE
            local players, e = getPlayersInRange(detector, rango)
            if not players then
                print("ERROR: " .. e)
            else
                print("\nJugadores en " .. rango .. " bloques (" .. #players .. "):")
                if #players == 0 then print("  (ninguno)") end
                for i, name in ipairs(players) do
                    local line = "  " .. i .. ". " .. tostring(name)
                    local pos = getPlayerPosition(detector, name)
                    if pos and pos.x then
                        line = line .. string.format(" [X=%.0f Y=%.0f Z=%.0f]", pos.x, pos.y, pos.z)
                    end
                    print(line)
                end
            end

        elseif opcion == "3" then
            write("Escribe el nombre del jugador: ")
            local username = read()
            if not username or username == "" then
                print("Nombre vacío, cancelando.")
            else
                local pos, e = getPlayerPosition(detector, username)
                if not pos then
                    print("ERROR: " .. e)
                else
                    showPosition(username, pos)
                end
            end

        elseif opcion == "4" then
            print("Saliendo...")
            break
        else
            print("Opción no válida.")
        end

        print("")
        print("Presiona cualquier tecla para continuar...")
        os.pullEvent("key")
        header()
    end
end

----------------------------------------------------------------------
-- EJECUCIÓN CON PROTECCIÓN
----------------------------------------------------------------------

local ok, err = pcall(main)
if not ok then
    print("Error crítico: " .. tostring(err))
end
