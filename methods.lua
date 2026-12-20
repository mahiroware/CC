-- methods.lua
-- Lista los metodos de un periferico y muestra lo que devuelven los getters.
-- Uso:  methods left      (o el nombre que veas en "peripherals")
local name = ({ ... })[1]
if not name then
  print("Uso: methods <nombre>")
  for _, n in ipairs(peripheral.getNames()) do
    print("  " .. n .. " -> " .. tostring(peripheral.getType(n)))
  end
  return
end
if not peripheral.isPresent(name) then
  printError("No existe el periferico '" .. name .. "'")
  return
end

print(name .. " -> " .. tostring(peripheral.getType(name)))
local methods = peripheral.getMethods(name)
table.sort(methods)
for _, m in ipairs(methods) do
  if m:match("^get") or m:match("^is") or m:match("^has") then
    local ok, v = pcall(peripheral.call, name, m)
    local s
    if not ok then s = "error"
    elseif type(v) == "table" then s = textutils.serialise(v):gsub("%s+", " "):sub(1, 60)
    else s = tostring(v) end
    print("  " .. m .. " = " .. s)
  else
    print("  " .. m .. " (no se llama: no es un getter)")
  end
end
