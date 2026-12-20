--[[
  LOCATOR.lua - Buscador de jugadores con Advanced Peripherals
  Compatible con CC:Tweaked en MC 1.21.1
  Peripheral: player_detector (Advanced Peripherals 0.7)
  
  Uso:
    wget <URL_DE_GITHUB> locator.lua
    lua locator.lua
--]]

local DETECTOR_NAME = "player_detector"

----------------------------------------------------------------------
-- FUNCIONES AUXILIARES
----------------------------------------------------------------------

-- Intenta encontrar el peripheral del detector
local function findDetector()
    local ok, detector = pcall(peripheral.find, DETECTOR_NAME)
    if not ok or not detector then
        return nil, "No se encontró ningún Player Detector conectado."
    end
    return detector, nil
end

-- Obtiene lista de jugadores online
local function getOnlinePlayers(detector)
    local ok, result = pcall(function() return detector.getOnlinePlayers() end)
    if not ok or type(result) ~= "table" then
        return nil, "No se pudo obtener la lista de jugadores online."
    end
    return result, nil
end

-- Obtiene jugadores dentro de un rango (centrado en el DETECTOR)
local function getPlayersInRange(detector, range)
    local ok, result = pcall(function() return detector.getPlayersInRange(range) end)
    if not ok or type(result) ~= "table" then
        return nil, "No se pudo escanear jugadores en rango."
    end
    return result, nil
end

-- Obtiene la posición de un jugador específico
local function getPlayerPosition(detector, username)
    local ok, result = pcall(function() return detector.getPlayerPos(username) end)
    if not ok then
        return nil, "Error al consultar al detector: " .. tostring(result)
    end
    if not result then
        return nil, "El jugador '" .. username .. "' no está online o no se pudo detectar."
    end
    return result, nil
end

-- Muestra la posición de forma bonita
local function showPosition(pos)
    print("")
    print("=== POSICIÓN ENCONTRADA ===")
    print("Nombre:   " .. tostring(pos.name))
    print("UUID:     " .. tostring(pos.uuid or "desconocido"))
    print("Dimensión:" .. tostring(pos.dimension))
    print(string.format("Coordenadas: X=%.2f  Y=%.2f  Z=%.2f",
          pos.x or 0, pos.y or 0, pos.z or 0))
    print(string.format("Vida:     %.1f / %.1f",
          pos.health or 0, pos.maxHealth or 0))
    print("==================================")
end

----------------------------------------------------------------------
-- MENÚ PRINCIPAL
----------------------------------------------------------------------

local function main()
    term.clear()
    term.setCursorPos(1, 1)
    print("=== LOCATOR - Advanced Peripherals ===")
    print("Buscador de jugadores para CC:Tweaked")
    print("")

    -- Paso 1: encontrar el detector
    local detector, err = findDetector()
    if err then
        print("ERROR: " .. err)
        print("")
        print("Requisitos:")
        print("- Coloca un Player Detector (advancedperipherals:player_detector)")
        print("- Conecta una computadora al lado o con cable de redstone")
        print("- O usa un Pocket Computer Player Detector")
        print("")
        return
    end
    print("Detector encontrado correctamente.")

    while true do
        print("")
        print("Opciones:")
        print("  1. Ver jugadores online")
        print("  2. Escanear jugadores en rango (50 bloques por defecto)")
        print("  3. Buscar posición de un jugador específico")
        print("  4. Salir")
        write("\nSelecciona una opción: ")
        local opcion = read()

        if opcion == "1" then
            local players, err = getOnlinePlayers(detector)
            if err then
                print("ERROR: " .. err)
            else
                print("\nJugadores online (" .. #players .. "):")
                if #players == 0 then
                    print("  (ninguno)")
                else
                    for i, p in ipairs(players) do
                        local nombre = type(p) == "table" and (p.name or tostring(p)) or tostring(p)
                        print("  " .. i .. ". " .. nombre)
                    end
                end
            end

        elseif opcion == "2" then
            write("Rango en bloques (default 50): ")
            local rangoInput = read()
            local rango = tonumber(rangoInput) or 50
            local players, err = getPlayersInRange(detector, rango)
            if err then
                print("ERROR: " .. err)
            else
                print("\nJugadores en rango de " .. rango .. " bloques (" .. #players .. "):")
                if #players == 0 then
                    print("  (ninguno)")
                else
                    for i, p in ipairs(players) do
                        local nombre = type(p) == "table" and (p.name or tostring(p)) or tostring(p)
                        local dist = ""
                        if p.x and p.y and p.z then
                            dist = string.format(" [X=%.1f Y=%.1f Z=%.1f]", p.x, p.y, p.z)
                        end
                        print("  " .. i .. ". " .. nombre .. dist)
                    end
                end
            end

        elseif opcion == "3" then
            write("Escribe el nombre del jugador: ")
            local username = read()
            if not username or username == "" then
                print("Nombre vacío, cancelando.")
            else
                local pos, err = getPlayerPosition(detector, username)
                if err then
                    print("ERROR: " .. err)
                else
                    showPosition(pos)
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
        term.clear()
        term.setCursorPos(1, 1)
        print("=== LOCATOR - Advanced Peripherals ===")
    end
end

----------------------------------------------------------------------
-- EJECUCIÓN CON PROTECCIÓN
----------------------------------------------------------------------

local ok, err = pcall(main)
if not ok then
    print("Error crítico: " .. tostring(err))
end
