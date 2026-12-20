-- test_energy.lua
-- Diagnostico del Energy Detector. Uso:
--   test_energy [nombre] [unlock]
--   ej: test_energy top          (mide 15 segundos)
--       test_energy top unlock   (ademas quita el limite de transferencia)
local args = { ... }
local name = args[1] or "top"

if not peripheral.isPresent(name) then
  printError("No existe el periferico '" .. name .. "'")
  for _, n in ipairs(peripheral.getNames()) do
    print("  " .. n .. " -> " .. tostring(peripheral.getType(n)))
  end
  return
end

print("Periferico: " .. name .. " (" .. tostring(peripheral.getType(name)) .. ")")
print("Metodos: " .. table.concat(peripheral.getMethods(name), ", "))

local function try(method, ...)
  local ok, v = pcall(peripheral.call, name, method, ...)
  if ok then return v end
  return "error: " .. tostring(v)
end

print("TransferRateLimit: " .. tostring(try("getTransferRateLimit")))

if args[2] == "unlock" then
  try("setTransferRateLimit", 2147483647)
  print("Limite cambiado a: " .. tostring(try("getTransferRateLimit")))
end

print("")
print("Midiendo 15 segundos (cada tick)...")
local maxv, nonzero, samples, sum = 0, 0, 0, 0
local last = 0
local t0 = os.clock()
while os.clock() - t0 < 15 do
  local v = try("getTransferRate")
  if type(v) == "number" then
    samples = samples + 1
    sum = sum + v
    last = v
    if v > 0 then nonzero = nonzero + 1 end
    if v > maxv then maxv = v end
  end
  sleep(0.05)
end

print(string.format("Lecturas: %d | con flujo: %d | maximo: %d FE/t | promedio: %.1f FE/t | ultima: %s",
  samples, nonzero, maxv, samples > 0 and sum / samples or 0, tostring(last)))
print("")
if nonzero == 0 then
  print("RESULTADO: el detector marca 0 SIEMPRE.")
  print("-> La energia no pasa por dentro del detector. Revisa:")
  print("   1) Orientacion (mira las flechas/cara del bloque).")
  print("   2) Que sea el UNICO camino entre ambos lados.")
  print("   3) El limite: proba 'test_energy " .. name .. " unlock'.")
elseif nonzero < samples * 0.5 then
  print("RESULTADO: el flujo llega a pulsos (solo algunos ticks).")
  print("-> Es normal; el script principal ya promedia cada tick.")
else
  print("RESULTADO: el detector mide bien el flujo.")
end
