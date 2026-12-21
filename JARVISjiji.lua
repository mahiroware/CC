-- ============================================================
-- JARVIS DEF v2 - AE2 (fix count + sendMessageToPlayer)
-- bottom = me_bridge | top = chat_box
-- ============================================================

local PREFIJO = "Expression2"
local MAX_RES = 5

local me = peripheral.wrap("bottom")
if not me then error("No se encontro me_bridge en 'bottom'.") end

local chat = peripheral.wrap("top")
if not chat then error("No se encontro chat_box en 'top'.") end

local function responder(jugador, msg)
    print("-> [" .. jugador .. "] " .. msg)
    local ok, err
    if type(chat.sendMessageToPlayer) == "function" then
        ok, err = pcall(chat.sendMessageToPlayer, msg, jugador, PREFIJO, "[]", "&b")
    else
        ok, err = pcall(chat.sendMessage, msg, PREFIJO, "[]", "&b")
    end
    if not ok then
        print("Error enviando chat: " .. tostring(err))
    end
end

local function fmtNum(n)
    n = tonumber(n) or 0
    if n >= 1000000 then return string.format("%.1fM", n / 1000000) end
    if n >= 1000 then return string.format("%.1fk", n / 1000) end
    return tostring(math.floor(n))
end

local function getCant(it)
    return tonumber(it.count or it.amount or it.qty or 0) or 0
end

local function getNombre(it)
    local n = tostring(it.displayName or "")
    n = n:gsub("^%[", ""):gsub("%]$", "")
    if n == "" then
        local id = tostring(it.name or it.id or "item")
        n = id:match(":(.+)$") or id
    end
    return n
end

local function obtenerItems()
    if type(me.getItems) == "function" then
        local ok, res = pcall(me.getItems, {})
        if ok and type(res) == "table" then return res end
    end
    if type(me.listItems) == "function" then
        local ok, res = pcall(me.listItems)
        if ok and type(res) == "table" then return res end
    end
    return {}
end

local function buscarCoincidencias(consulta, soloCrafteables)
    consulta = tostring(consulta or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if consulta == "" then return {} end

    local items = obtenerItems()
    local matches = {}

    for _, it in ipairs(items) do
        local id = tostring(it.name or it.id or ""):lower()
        local nombre = getNombre(it):lower()
        local pasaFiltro = (not soloCrafteables) or it.isCraftable
        if pasaFiltro and (id:find(consulta, 1, true) or nombre:find(consulta, 1, true)) then
            table.insert(matches, it)
        end
    end

    table.sort(matches, function(a, b) return getCant(a) > getCant(b) end)
    return matches
end

local function cmdStock(jugador, arg)
    if arg == "" then
        responder(jugador, "Uso: !stock <nombre del item>")
        return
    end

    local matches = buscarCoincidencias(arg, false)
    if #matches == 0 then
        responder(jugador, "Sin resultados para '" .. arg .. "' en tu AE2.")
        return
    end

    local partes = {}
    local limite = math.min(#matches, MAX_RES)
    for i = 1, limite do
        local it = matches[i]
        local tag = it.isCraftable and " [Craft]" or ""
        table.insert(partes, string.format("%s: %s%s", getNombre(it), fmtNum(getCant(it)), tag))
    end

    local extra = (#matches > MAX_RES) and (" (+" .. (#matches - MAX_RES) .. " mas)") or ""
    responder(jugador, table.concat(partes, " | ") .. extra)
end

local function cmdCraft(jugador, arg)
    local cantStr, nombre = arg:match("^(%d+)%s+(.+)$")
    local cant = tonumber(cantStr)
    if not cant or cant <= 0 or not nombre then
        responder(jugador, "Uso: !craft <cantidad> <nombre del item>")
        return
    end

    local matches = buscarCoincidencias(nombre, true)
    if #matches == 0 then
        responder(jugador, "No encontre ningun patron crafteable para '" .. nombre .. "'.")
        return
    end

    local it = matches[1]
    local disp = getNombre(it)
    local ok, res = pcall(me.craftItem, { name = it.name, count = cant })
    if ok and res ~= false then
        responder(jugador, string.format("Crafteando %dx %s.", cant, disp))
    else
        responder(jugador, string.format("No pude craftear %dx %s (faltan materiales o CPUs).", cant, disp))
    end
end

local function cmdEnergia(jugador)
    local ok1, stored = pcall(me.getEnergyStorage)
    local ok2, maxE   = pcall(me.getMaxEnergyStorage)
    local ok3, use    = pcall(me.getEnergyUsage)
    stored = ok1 and stored or 0
    maxE   = ok2 and maxE or 1
    use    = ok3 and use or 0
    local pct = maxE > 0 and (stored / maxE * 100) or 0
    responder(jugador, string.format("AE2: %s / %s AE (%.0f%%) | Uso: %.1f AE/t",
        fmtNum(stored), fmtNum(maxE), pct, use))
end

local function cmdCPUs(jugador)
    local ok, cpus = pcall(me.getCraftingCPUs)
    if not ok or type(cpus) ~= "table" then
        responder(jugador, "No pude leer las Crafting CPUs.")
        return
    end
    local ocupadas = 0
    for _, cpu in ipairs(cpus) do
        if cpu.isBusy then ocupadas = ocupadas + 1 end
    end
    responder(jugador, string.format("Crafting CPUs: %d/%d ocupadas (%d libres).",
        ocupadas, #cpus, #cpus - ocupadas))
end

term.clear()
term.setCursorPos(1, 1)
print("=== EXPRESSION2 AE2 ACTIVO ===")
print("Comandos: !stock, !craft, !energia, !cpus, !ayuda")
print("----------------------------")

while true do
    local _, p1, p2, p3 = os.pullEvent("chat")
    local usuario, mensaje
    if type(p1) == "string" and #p1 == 36 and p1:match("%-") then
        usuario, mensaje = p2, p3
    else
        usuario, mensaje = p1, p2
    end

    if type(mensaje) == "string" and usuario then
        local limpio = mensaje:gsub("^%$", "")
        local cmd = limpio:match("^!([%w_]+)")
        if cmd then
            cmd = cmd:lower()
            local arg = limpio:match("^![%w_]+%s+(.+)$") or ""
            print("< [" .. usuario .. "] " .. limpio)

            if cmd == "stock" then
                cmdStock(usuario, arg)
            elseif cmd == "craft" then
                cmdCraft(usuario, arg)
            elseif cmd == "energia" then
                cmdEnergia(usuario)
            elseif cmd == "cpus" then
                cmdCPUs(usuario)
            elseif cmd == "ayuda" then
                responder(usuario, "!stock <item> | !craft <cant> <item> | !energia | !cpus")
            end
        end
    end
end
