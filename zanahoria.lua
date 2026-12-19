-- zanahoria.lua
-- Tortuga QUIETA que rompe la zanahoria, la replanta y manda lo que sobra al cofre. En loop.
--
-- MONTAJE:
--   * La tortuga mira a la zanahoria (adelante) o la tiene justo abajo: se detecta sola.
--   * Un cofre/barril pegado a la tortuga (cualquier lado menos donde esta la zanahoria): se detecta solo.
--   * Ponele a la tortuga 2-3 zanahorias por si hay que plantar de cero.
--   * No gasta combustible porque nunca se mueve.

---------------- CONFIG ----------------
local CROP_POS       = "auto"  -- "auto", "front" (adelante) o "down" (abajo)
local CHEST_SIDE     = "auto"  -- "auto", "top", "bottom", "left", "right", "back" o "front"
local KEEP_CARROTS   = 4       -- zanahorias que se queda la tortuga para replantar
local UNLOAD_AT      = 8       -- descargar cuando tenga KEEP + esta cantidad (evita girar cada vez)
local DELAY          = 0.2     -- segundos de pausa entre ciclos
local REQUIRE_MATURE = true    -- solo cosechar si esta madura (si no informa "age", cosecha igual)
local MAX_AGE        = 7
local CROP_BLOCK     = "minecraft:carrots"
local CROP_ITEM      = "minecraft:carrot"
----------------------------------------

---------------- Deteccion ----------------
local function isInventory(side)
  if not peripheral.isPresent(side) then return false end
  for _, m in ipairs(peripheral.getMethods(side) or {}) do
    if m == "pushItems" or m == "list" then return true end
  end
  return false
end

if CROP_POS == "auto" then
  local okF, bF = turtle.inspect()
  local okD, bD = turtle.inspectDown()
  if okF and bF.name == CROP_BLOCK then
    CROP_POS = "front"
  elseif okD and bD.name == CROP_BLOCK then
    CROP_POS = "down"
  else
    -- sin zanahoria visible: asumimos adelante (se va a plantar ahi)
    CROP_POS = "front"
    print("No veo una zanahoria; asumo que va ADELANTE.")
  end
end

if CHEST_SIDE == "auto" then
  CHEST_SIDE = nil
  local cropSide = (CROP_POS == "front") and "front" or "bottom"
  for _, side in ipairs({ "right", "left", "top", "back", "bottom", "front" }) do
    if side ~= cropSide and isInventory(side) then
      CHEST_SIDE = side
      break
    end
  end
end

print("Zanahoria: " .. CROP_POS .. " | Cofre: " .. tostring(CHEST_SIDE or "NO ENCONTRADO"))
if not CHEST_SIDE then
  printError("No encontre ningun cofre pegado a la tortuga. Pone uno y reinicia.")
  return
end

---------------- Acciones del cultivo ----------------
local function inspectCrop()
  if CROP_POS == "front" then return turtle.inspect() end
  return turtle.inspectDown()
end

local function digCrop()
  if CROP_POS == "front" then return turtle.dig() end
  return turtle.digDown()
end

local function placeCrop()
  if CROP_POS == "front" then return turtle.place() end
  return turtle.placeDown()
end

local function selectCarrot()
  for s = 1, 16 do
    local d = turtle.getItemDetail(s)
    if d and d.name == CROP_ITEM then
      turtle.select(s)
      return true
    end
  end
  return false
end

local function plant()
  if selectCarrot() then return placeCrop() end
  printError("Sin zanahorias para plantar.")
  return false
end

local function countCarrots()
  local n = 0
  for s = 1, 16 do
    local d = turtle.getItemDetail(s)
    if d and d.name == CROP_ITEM then n = n + d.count end
  end
  return n
end

---------------- Descarga al cofre ----------------
local function dropToChest(amount)
  if CHEST_SIDE == "top" then return turtle.dropUp(amount) end
  if CHEST_SIDE == "bottom" then return turtle.dropDown(amount) end
  if CHEST_SIDE == "front" then return turtle.drop(amount) end

  local back
  if CHEST_SIDE == "right" then
    turtle.turnRight(); back = turtle.turnLeft
  elseif CHEST_SIDE == "left" then
    turtle.turnLeft(); back = turtle.turnRight
  else -- back
    turtle.turnRight(); turtle.turnRight(); back = function() turtle.turnLeft(); turtle.turnLeft() end
  end

  local ok = turtle.drop(amount)
  back()
  return ok
end

local chestWarned = false
local function unload()
  local keep = KEEP_CARROTS
  local needTurn = true
  for s = 1, 16 do
    local d = turtle.getItemDetail(s)
    if d and d.name == CROP_ITEM then
      local toKeep = math.min(keep, d.count)
      keep = keep - toKeep
      local extra = d.count - toKeep
      if extra > 0 then
        turtle.select(s)
        local ok = dropToChest(extra)
        if not ok and not chestWarned then
          printError("No pude descargar: el cofre esta lleno?")
          chestWarned = true
        elseif ok then
          chestWarned = false
        end
      end
    end
  end
end

---------------- Loop ----------------
local harvested = 0

local function tend()
  local ok, b = inspectCrop()
  if ok and b.name == CROP_BLOCK then
    local age = b.state and b.state.age
    if REQUIRE_MATURE and age and age < MAX_AGE then return end
    digCrop()
    plant()
    harvested = harvested + 1
    if harvested % 10 == 0 then print("Cosechadas: " .. harvested) end
  elseif not ok then
    plant() -- no hay nada: plantar
  end
end

print("Tortuga de zanahorias iniciada | Ctrl+T para parar")
while true do
  tend()
  if countCarrots() >= KEEP_CARROTS + UNLOAD_AT then unload() end
  sleep(DELAY)
end
