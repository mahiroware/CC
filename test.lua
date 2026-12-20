-- SCP-914 DUPE x64 MULTI v3 (SCP Ultimate + CC:Tweaked)
-- Ahora elige modo: Very Fine (slot 6) o Rough (slot 5) desde la PC.
-- Cadena de k valiosos (1 c/u) + relleno de 64 AL FINAL.
-- Todos los lambdas leen slot0 = 64 -> 64 bloques por trigger.
-- LUZ: ENCENDIDA = abri la GUI de la 914 y no la cierres hasta que se apague.

---------------------------------------------------------------- CONFIG
local IN_NAME, OUT_NAME, P914_NAME, LIGHT_SIDE = "left", "right", "bottom", "top"

local OUT_SLOT = 4
local FILL_NAME, FILL_COUNT = "minecraft:copper_ingot", 64
local FILL_OUT_NAME = OUT_NAME   -- otro cofre si queres separar el relleno

local STAGGER   = 0.1            -- segundos entre triggers (2 ticks; si hay lag, subi a 0.2/0.3)
local MAX_ITEMS = 70             -- k: valiosos por ciclo (maximo = WINDOW / STAGGER)
local WINDOW    = 7.5            -- ventana util de la GUI abierta, en segundos
local MAX_FAILS = 3              -- ciclos fallidos seguidos antes de pausar

-- Se ajusta solo si k*STAGGER no entra en la ventana
while MAX_ITEMS * STAGGER >= WINDOW do MAX_ITEMS = MAX_ITEMS - 1 end

-- Modo seleccionable: 6 = Very Fine, 5 = Rough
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

-- os.clock() avanza por ticks del juego, asi que sigue al lag de la 914
local function waitUntil(t)
  local d = t - os.clock()
  if d > 0 then sleep(d) end
end

local function freeSlots(inv)
  local n = 0
  for _ in pairs(inv.list()) do n = n + 1 end
  return inv.size() - n
end

-- Saca lo que haya en el slot de salida hacia dest; devuelve el item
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

-- Plan: hasta MAX_ITEMS valiosos (round-robin entre slots) + slot del relleno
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

  local pools = {}
  for _, s in ipairs(slots) do
    local it = l[s]
    if s ~= fillSlot and it.name ~= FILL_NAME then
      pools[#pools + 1] = { slot = s, left = it.count, name = it.name }
    end
  end

  local trigs = {}
  while #trigs < MAX_ITEMS do
    local added = false
    for _, p in ipairs(pools) do
      if p.left > 0 and #trigs < MAX_ITEMS then
        trigs[#trigs + 1] = { slot = p.slot, name = p.name }
        p.left = p.left - 1
        added = true
      end
    end
    if not added then break end
  end
  if #trigs == 0 then return nil end
  return trigs, fillSlot
end

-- Mueve count al slot de modo (Very Fine o Rough) y espera a que la 914 lo consuma (trigger real)
local function trigger(slot, count, timeout)
  local moved = input.pushItems(P914_NAME, slot, count, MODE_SLOT)
  if moved ~= count then
    if moved > 0 then m914.pushItems(IN_NAME, MODE_SLOT) end -- devuelve lo parcial
    return false
  end
  return waitFor(function() return not has(MODE_SLOT) end, timeout, 0.05)
end

---------------------------------------------------------------- MENÚ DE MODO
local function elegirModo()
  while true do
    term.clear()
    term.setCursorPos(1,1)
    print("=== SCP-914 DUPE x64 MULTI v3 ===")
    print("")
    print("Seleccioná el modo de duplicación:")
    print("")
    print("  1) Very Fine  (slot 6) - Syringes, keycards, etc.")
    print("  2) Rough      (slot 5) - Items con rama en Rough")
    print("")
    print("  Modo actual: " .. (MODE_SLOT == 6 and "VERY FINE" or "ROUGH"))
    print("")
    print("  3) Empezar con este modo")
    print("  4) Salir")
    print("")
    write("Opción: ")
    local op = read()
    if op == "1" then
      MODE_SLOT = 6
      print("Modo cambiado a VERY FINE (slot 6).")
      sleep(1)
    elseif op == "2" then
      MODE_SLOT = 5
      print("Modo cambiado a ROUGH (slot 5).")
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

---------------------------------------------------------------- CICLO
local function runCycle(trigs, fillSlot)
  local k = #trigs
  light(true)
  print("Modo: " .. (MODE_SLOT == 6 and "VERY FINE (slot 6)" or "ROUGH (slot 5)"))
  print("Abri la GUI de la 914 y dejala abierta hasta que se apague la luz.")

  -- Trigger 1: espera a que abran la GUI
  local ok = trigger(trigs[1].slot, 1, 15)
  local triggered = ok and 1 or 0
  local t0 = os.clock()

  -- Triggers 2..k espaciados
  for i = 2, k do
    if not ok then break end
    waitUntil(t0 + (i - 1) * STAGGER)
    ok = trigger(trigs[i].slot, 1, 2)
    if ok then triggered = i end
  end

  -- Relleno 64 al final, dentro de la ventana
  local okFill = false
  if ok and triggered == k then
    waitUntil(t0 + k * STAGGER)
    okFill = trigger(fillSlot, FILL_COUNT, 2)
  end

  light(false)

  if okFill then
    print("Disparado: " .. k .. " valiosos + relleno. Recolectando...")
    local got, blocks = 0, 0
    for i = 1, k + 1 do
      local isFill = (i == k + 1)
      local dest = isFill and FILL_OUT_NAME or OUT_NAME
      local label = isFill and "Relleno" or ("A" .. i)
      local timeout = (i == 1) and 13 or (STAGGER + 3)
      if waitFor(function() return has(OUT_SLOT) end, timeout, 0.05) then
        local d = takeOut(dest)
        if d then
          blocks = blocks + d.count
          if d.count ~= FILL_COUNT then
            print("Aviso " .. label .. ": " .. d.count .. " x " .. d.name ..
                  " (esperaba " .. FILL_COUNT .. ", timing roto)")
          end
        end
        got = got + 1
      else
        print("Falta la salida " .. label .. " (lag o GUI cerrada a mitad)")
        break
      end
    end
    stats.blocks = stats.blocks + blocks
    if got < k + 1 then
      print("Ciclo incompleto: " .. got .. "/" .. (k + 1) .. " (subi STAGGER).")
      return false
    end
    print(("OK: %d bloques este ciclo."):format(blocks))
    return true
  end

  -- Ciclo cortado
  if triggered > 0 then
    print("Ciclo cortado tras " .. triggered .. " trigger(s); salen 1 bloque c/u.")
    for _ = 1, triggered do
      if waitFor(function() return has(OUT_SLOT) end, 13, 0.1) then
        local d = takeOut(OUT_NAME)
        if d then
          stats.blocks = stats.blocks + d.count
          print("Pendiente: " .. d.count .. " x " .. d.name)
        end
      end
    end
  else
    print("No se disparo nada (GUI cerrada). Reintento.")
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

  -- Menú para elegir modo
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
  print("914 multi-dupe lista (" .. MAX_ITEMS .. " valiosos por ciclo, stagger " .. STAGGER .. "s, modo " .. (MODE_SLOT == 6 and "VERY FINE" or "ROUGH") .. ").")

  local idle = false
  while true do
    if has(OUT_SLOT) then takeOut(OUT_NAME) end
    if has(MODE_SLOT) then m914.pushItems(IN_NAME, MODE_SLOT) end

    local trigs, fillSlot = buildPlan()

    if not trigs then
      light(false)
      if not idle then
        print("Pone " .. FILL_COUNT .. " de " .. FILL_NAME ..
              " (relleno) y lo que quieras duplicar (en otros slots) en el cofre de entrada.")
        idle = true
      end
      sleep(1)
    elseif freeSlots(outChest) < 3 then
      -- Evita que un cofre lleno rompa el timing en medio de la ventana
      light(false)
      print("Poco espacio en el cofre de salida, vacialo...")
      sleep(3)
    else
      -- Recorta k a lo que entra en el cofre de salida (1 slot por salida + margen)
      local cap = freeSlots(outChest) - 2
      if #trigs > cap then
        print("Cofre de salida chico: k recortado a " .. cap)
        while #trigs > cap do table.remove(trigs) end
      end
      idle = false
      local good = runCycle(trigs, fillSlot)

      stats.cycles = stats.cycles + 1
      if good then stats.ok = stats.ok + 1 fails = 0 else fails = fails + 1 end
      print(("Ciclos: %d (%d ok) | bloques totales: %d"):format(
        stats.cycles, stats.ok, stats.blocks))

      if fails >= MAX_FAILS then
        print(MAX_FAILS .. " ciclos fallidos seguidos. Pausa 10s (revisa STAGGER/lag).")
        sleep(10)
        fails = 0
      end
    end
  end
end

-- Si algo falla (periferico desconectado, etc.) apaga la luz y reintenta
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
