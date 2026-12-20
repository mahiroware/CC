-- SCP-914 DUPE x64 MULTI v4 (SCP Ultimate + CC:Tweaked)
-- Modo seleccionable: Rough (slot 5) o Very Fine (slot 6)
-- Envía valiosos EN STACKS COMPLETOS (hasta 64) de una vez, no de a 1.
-- Relleno de 64 al final, sin esperar a que se consuma (si no tiene rama).
-- LUZ (top): ENCENDIDA = abrís la GUI de la 914 y no la cierres hasta que se apague.

---------------------------------------------------------------- CONFIG
local IN_NAME, OUT_NAME, P914_NAME, LIGHT_SIDE = "left", "right", "bottom", "top"

local OUT_SLOT = 4
local FILL_NAME, FILL_COUNT = "minecraft:copper_ingot", 64
local FILL_OUT_NAME = OUT_NAME

local STAGGER   = 0.15           -- segundos entre triggers (si hay lag, subi a 0.3)
local MAX_ITEMS = 10             -- máx. de stacks valiosos por ciclo (ajustado a WINDOW / STAGGER)
local WINDOW    = 8.0            -- ventana útil de GUI abierta, en segundos
local MAX_FAILS = 3

while MAX_ITEMS * STAGGER >= WINDOW do MAX_ITEMS = MAX_ITEMS - 1 end

local MODE_SLOT = 6

---------------------------------------------------------------- ESTADO
local input, m914, outChest, fillChest
local stats = { cycles = 0, ok = 0, blocks = 0 }
local fails = 0

---------------------------------------------------------------- HELPERS
local function light(on) redstone.setOutput(LIGHT_SIDE, on) end

local function has(slot) return m914.list()[slot] ~= nil end

local function waitFor(cond, seconds, poll)
  poll = poll or 0.1
  local limit = os.clock() + seconds
  while os.clock() < limit do
    if cond() then return true end
    sleep(poll)
  end
  return cond()
end

local function waitUntil(t)
  local d = t - os.clock()
  if d > 0 then sleep(d) end
end

local function freeSlots(inv)
  local n = 0
  for _ in pairs(inv.list()) do n = n + 1 end
  return inv.size() - n
end

local function takeOut(dest)
  local it = m914.list()[OUT_SLOT]
  if not it then return nil end
  local left, warned = it.count, false
  while left > 0 do
    local moved = m914.pushItems(dest, OUT_SLOT)
    left = left - moved
    if left > 0 then
      if not warned then print("Cofre lleno, esperando espacio...") warned = true end
      sleep(1)
    end
  end
  return it
end

-- Mueve un stack valioso al slot de modo y espera a que la 914 lo consuma
local function triggerValuable(slot, count, timeout)
  local moved = input.pushItems(P914_NAME, slot, count, MODE_SLOT)
  if moved ~= count then
    if moved > 0 then m914.pushItems(IN_NAME, MODE_SLOT) end
    return false, moved
  end
  local ok = waitFor(function() return not has(MODE_SLOT) end, timeout, 0.05)
  if not ok then
    m914.pushItems(IN_NAME, MODE_SLOT)
  end
  return ok, moved
end

-- Pone el relleno en el slot de modo y NO espera a que se consuma
-- (el relleno generalmente no tiene rama y se queda hasta que se cierra la GUI)
local function placeFiller(slot, count)
  local moved = input.pushItems(P914_NAME, slot, count, MODE_SLOT)
  if moved ~= count then
    if moved > 0 then m914.pushItems(IN_NAME, MODE_SLOT) end
    return false, moved
  end
  sleep(0.2)
  return true, moved
end

---------------------------------------------------------------- MENÚ DE MODO
local function elegirModo()
  while true do
    term.clear()
    term.setCursorPos(1,1)
    print("=== SCP-914 DUPE x64 MULTI v4 ===")
    print("")
    print("Seleccioná el modo de duplicación:")
    print("")
    print("  1) Rough      (slot 5) - Lapislázuli -> mena, etc.")
    print("  2) Very Fine  (slot 6) - Esmeralda, diamante, oro, hierro, etc.")
    print("")
    print("  Modo actual: " .. (MODE_SLOT == 5 and "ROUGH" or "VERY FINE"))
    print("")
    print("  3) Empezar con este modo")
    print("  4) Salir")
    print("")
    write("Opción: ")
    local op = read()
    if op == "1" then
      MODE_SLOT = 5
      print("Modo cambiado a ROUGH (slot 5).")
      sleep(1)
    elseif op == "2" then
      MODE_SLOT = 6
      print("Modo cambiado a VERY FINE (slot 6).")
      sleep(1)
    elseif op == "3" then
      return true
    elseif op == "4" then
      return false
    else
      print("Opción inválida.")
      sleep(1)
    end
  end
end

---------------------------------------------------------------- PLAN
-- Agrupa por stack del cofre de entrada. Devuelve lista de {slot, name, count} y el slot del relleno.
local function buildPlan()
  local l = input.list()
  local slots = {}
  for s in pairs(l) do slots[#slots + 1] = s end
  table.sort(slots)

  local fillSlot
  for _, s in ipairs(slots) do
    local it = l[s]
    if it.name == FILL_NAME and it.count >= FILL_COUNT then fillSlot = s break end
  end
  if not fillSlot then return nil end

  local trigs = {}
  for _, s in ipairs(slots) do
    local it = l[s]
    if s ~= fillSlot and it.name ~= FILL_NAME then
      trigs[#trigs + 1] = { slot = s, name = it.name, count = it.count }
      if #trigs >= MAX_ITEMS then break end
    end
  end
  if #trigs == 0 then return nil end
  return trigs, fillSlot
end

---------------------------------------------------------------- CICLO
local function runCycle(trigs, fillSlot)
  local k = #trigs
  light(true)
  print("Modo: " .. (MODE_SLOT == 5 and "ROUGH (slot 5)" or "VERY FINE (slot 6)"))
  print("Abri la GUI de la 914 y dejala abierta hasta que se apague la luz.")

  local t0 = os.clock()
  local ok = true
  local triggered = 0

  -- 1. Enviar valiosos (stacks completos)
  for i = 1, k do
    local trig = trigs[i]
    local timeout = (i == 1) and 15 or 2
    local succ, moved = triggerValuable(trig.slot, trig.count, timeout)
    if not succ then
      print("Fallo al enviar " .. trig.name .. " (movió " .. tostring(moved) .. "/" .. trig.count .. ")")
      ok = false
      triggered = i - 1
      break
    end
    triggered = i
    if i < k then
      waitUntil(t0 + i * STAGGER)
    end
  end

  -- 2. Relleno de 64 al final (no esperar a que se consuma)
  local fillOk = false
  if ok then
    waitUntil(t0 + k * STAGGER)
    fillOk = placeFiller(fillSlot, FILL_COUNT)
  end

  light(false)

  -- 3. Recolectar outputs
  if ok and fillOk then
    print("Disparado: " .. k .. " stack(s) + relleno. Recolectando...")
    local got, blocks = 0, 0
    for i = 1, k do
      local trig = trigs[i]
      local dest = OUT_NAME
      local timeout = (i == 1) and 13 or 5
      if waitFor(function() return has(OUT_SLOT) end, timeout, 0.05) then
        local d = takeOut(dest)
        if d then
          blocks = blocks + d.count
          if d.count ~= trig.count then
            print("Aviso " .. trig.name .. ": salió " .. d.count .. ", esperaba " .. trig.count)
          end
        end
        got = got + 1
      else
        print("Falta salida de " .. trig.name .. " (lag o GUI cerrada)")
        break
      end
    end
    stats.blocks = stats.blocks + blocks
    if got < k then
      print("Ciclo incompleto: " .. got .. "/" .. k .. " stacks.")
      return false
    end
    print(("OK: %d ítems totales este ciclo."):format(blocks))
    return true
  end

  -- Ciclo cortado
  if triggered > 0 then
    print("Ciclo cortado tras " .. triggered .. " trigger(s).")
    for i = 1, triggered do
      if waitFor(function() return has(OUT_SLOT) end, 13, 0.1) then
        local d = takeOut(OUT_NAME)
        if d then
          stats.blocks = stats.blocks + d.count
          print("Pendiente: " .. d.count .. " x " .. d.name)
        end
      end
    end
  else
    print("No se disparó nada (GUI cerrada). Reintento.")
  end
  if has(MODE_SLOT) then m914.pushItems(IN_NAME, MODE_SLOT) end
  return false
end

---------------------------------------------------------------- MAIN
local function main()
  input    = peripheral.wrap(IN_NAME)
  m914     = peripheral.wrap(P914_NAME)
  outChest = peripheral.wrap(OUT_NAME)
  fillChest = peripheral.wrap(FILL_OUT_NAME)
  assert(input,    "No hay cofre de entrada en " .. IN_NAME)
  assert(m914,     "No hay 914 en " .. P914_NAME)
  assert(outChest, "No hay cofre de salida en " .. OUT_NAME)
  assert(fillChest, "No hay cofre de relleno en " .. FILL_OUT_NAME)

  if not elegirModo() then
    print("Saliendo...")
    return
  end

  -- Limpieza inicial
  for slot in pairs(m914.list()) do
    if slot == OUT_SLOT then m914.pushItems(OUT_NAME, slot)
    else m914.pushItems(IN_NAME, slot) end
  end
  light(false)
  print("914 multi-dupe lista (stacks completos hasta 64, modo " .. (MODE_SLOT == 5 and "ROUGH" or "VERY FINE") .. ").")

  local idle = false
  while true do
    if has(OUT_SLOT) then takeOut(OUT_NAME) end
    if has(MODE_SLOT) then m914.pushItems(IN_NAME, MODE_SLOT) end

    local trigs, fillSlot = buildPlan()

    if not trigs then
      light(false)
      if not idle then
        print("Poné " .. FILL_COUNT .. " de " .. FILL_NAME .. " (relleno) y stack(s) de lo que quieras duplicar en el cofre de entrada.")
        idle = true
      end
      sleep(1)
    elseif freeSlots(outChest) < 3 then
      light(false)
      print("Poco espacio en el cofre de salida, vacialo...")
      sleep(3)
    else
      local cap = freeSlots(outChest) - 2
      if #trigs > cap then
        print("Cofre de salida chico: stacks recortados a " .. cap)
        while #trigs > cap do table.remove(trigs) end
      end
      idle = false
      local good = runCycle(trigs, fillSlot)

      stats.cycles = stats.cycles + 1
      if good then stats.ok = stats.ok + 1 fails = 0 else fails = fails + 1 end
      print(("Ciclos: %d (%d ok) | totales: %d"):format(stats.cycles, stats.ok, stats.blocks))

      if fails >= MAX_FAILS then
        print(MAX_FAILS .. " ciclos fallidos seguidos. Pausa 10s.")
        sleep(10)
        fails = 0
      end
    end
  end
end

while true do
  local ok, err = pcall(main)
  pcall(light, false)
  if not ok then
    if tostring(err):find("Terminated") then
      print("Detenido.")
      return
    end
    print("Error: " .. tostring(err) .. " (reintento en 5s)")
    sleep(5)
  end
end
