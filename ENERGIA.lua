-- energia.lua
-- CC: Tweaked -> monitor de energia de la base (pantalla + monitor + embed de Discord)
-- Detecta solo cualquier bloque con API de energia (baterias, matrices, celdas, etc.)

---------------- CONFIG ----------------
local WEBHOOK_URL    = "https://canary.discord.com/api/webhooks/1584022693588770936/oUD15mMeJfG03yhp90gtemI213zv7Mnh19t43vaCQORLbZ09RQBj0MJAxFb5bOSLhqy0"
local BOT_NAME       = "SENTINEL-01"
local SCAN_INTERVAL  = 10      -- segundos entre lecturas / actualizaciones
local UNIT           = "FE"    -- etiqueta de la unidad (FE, RF, J...)
local LOW_ALERT_PCT  = 20      -- avisa cuando la reserva total baja de este %
local ALERT_MENTION  = "@here" -- mencion para la alerta ("" para desactivar)
local FLOW_WINDOW    = 60      -- seg. de historial para calcular el flujo (FE/t)
local STATUS_FILE    = "energy_msg.txt"
local USE_ANSI_COLORS = true   -- ponelo en false si Discord muestra caracteres raros
local MAX_ROWS       = 12      -- maximo de dispositivos en la tabla de Discord

-- Nombres lindos opcionales: [nombre del periferico] = "Etiqueta"
local NAMES = {
  -- ["energy_storage_0"] = "Bateria principal",
}
-- Perifericos a ignorar (coincidencia parcial con el nombre)
local IGNORE = {
  -- "creative",
}
----------------------------------------

local COLOR_OK, COLOR_WARN, COLOR_CRIT, COLOR_NONE = 5763719, 15105570, 15548997, 9807270

---------------- JSON propio (ASCII puro) ----------------
-- textutils.serializeJSON rompe los caracteres UTF-8 (los trata como bytes sueltos).
-- Este serializador decodifica UTF-8 y escapa todo lo no-ASCII como \uXXXX.
local function jsonString(s)
  local out, i, n = {}, 1, #s
  while i <= n do
    local c = s:byte(i)
    local cp, len
    if c < 0x80 then cp, len = c, 1
    elseif c >= 0xF0 then cp, len = c % 8, 4
    elseif c >= 0xE0 then cp, len = c % 16, 3
    elseif c >= 0xC0 then cp, len = c % 32, 2
    else cp, len = c, 1 end
    for k = 1, len - 1 do
      local b = s:byte(i + k)
      if not b then break end
      cp = cp * 64 + (b % 64)
    end
    i = i + len

    if cp == 34 then out[#out + 1] = '\\"'
    elseif cp == 92 then out[#out + 1] = "\\\\"
    elseif cp == 10 then out[#out + 1] = "\\n"
    elseif cp == 13 then out[#out + 1] = "\\r"
    elseif cp == 9 then out[#out + 1] = "\\t"
    elseif cp < 32 or cp > 126 then
      if cp >= 0x10000 then
        cp = cp - 0x10000
        out[#out + 1] = string.format("\\u%04x\\u%04x",
          0xD800 + math.floor(cp / 1024), 0xDC00 + cp % 1024)
      else
        out[#out + 1] = string.format("\\u%04x", cp)
      end
    else
      out[#out + 1] = string.char(cp)
    end
  end
  return '"' .. table.concat(out) .. '"'
end

local toJSON
toJSON = function(v)
  local t = type(v)
  if t == "string" then return jsonString(v)
  elseif t == "number" then return tostring(v)
  elseif t == "boolean" then return v and "true" or "false"
  elseif t == "table" then
    local n = #v
    local isArray = true
    local count = 0
    for _ in pairs(v) do count = count + 1 end
    if count ~= n then isArray = false end
    local parts = {}
    if isArray then
      for i = 1, n do parts[#parts + 1] = toJSON(v[i]) end
      return "[" .. table.concat(parts, ",") .. "]"
    end
    for k, val in pairs(v) do
      parts[#parts + 1] = jsonString(tostring(k)) .. ":" .. toJSON(val)
    end
    return "{" .. table.concat(parts, ",") .. "}"
  end
  return "null"
end

---------------- HTTP ----------------
-- Request con cualquier metodo (necesario para PATCH). Devuelve texto o nil, error, codigo
local function request(method, url, body)
  local ok, err = http.request({
    url = url,
    body = body,
    headers = { ["Content-Type"] = "application/json" },
    method = method,
  })
  if not ok then return nil, err end

  while true do
    local ev, u, a, b = os.pullEvent()
    if u == url then
      if ev == "http_success" then
        local text = a.readAll()
        a.close()
        return text
      elseif ev == "http_failure" then
        local code
        if b then
          code = b.getResponseCode()
          b.close()
        end
        return nil, tostring(a), code
      end
    end
  end
end

local function postMessage(payload)
  payload.username = BOT_NAME
  payload.allowed_mentions = { parse = { "everyone", "roles", "users" } }
  local _, err = request("POST", WEBHOOK_URL, toJSON(payload))
  if err then printError("Error webhook: " .. err) end
end

---------------- Helpers ----------------
local ESC = string.char(27)
local function col(code, text)
  if not USE_ANSI_COLORS then return text end
  return ESC .. "[" .. code .. "m" .. text .. ESC .. "[0m"
end

local function utcNow() return os.date("!%Y-%m-%dT%H:%M:%SZ") end

local function bar(value, max, len)
  max = (max and max > 0) and max or 1
  local f = math.floor((value / max) * len + 0.5)
  f = math.max(0, math.min(len, f))
  return string.rep("█", f) .. string.rep("░", len - f)
end

local function fmt(n)
  local a = math.abs(n)
  if a >= 1e12 then return string.format("%.2fT", n / 1e12)
  elseif a >= 1e9 then return string.format("%.2fG", n / 1e9)
  elseif a >= 1e6 then return string.format("%.2fM", n / 1e6)
  elseif a >= 1e3 then return string.format("%.1fk", n / 1e3)
  end
  return string.format("%.0f", n)
end

local function fmtTime(s)
  if not s or s ~= s or s == math.huge or s < 0 then return "--" end
  s = math.floor(s)
  local d, h, m = math.floor(s / 86400), math.floor(s % 86400 / 3600), math.floor(s % 3600 / 60)
  if d > 0 then return string.format("%dd %dh", d, h) end
  if h > 0 then return string.format("%dh %02dm", h, m) end
  if m > 0 then return string.format("%dm %02ds", m, s % 60) end
  return string.format("%ds", s)
end

local function fmtUptime()
  local s = math.floor(os.clock())
  return string.format("%dd %02dh %02dm",
    math.floor(s / 86400), math.floor(s % 86400 / 3600), math.floor(s % 3600 / 60))
end

local function pctCode(p)
  if p > 50 then return "32" elseif p > LOW_ALERT_PCT then return "33" else return "1;31" end
end

---------------- Deteccion de almacenes de energia ----------------
local PAIRS = {
  { "getEnergy", "getEnergyCapacity" },      -- generico CC:Tweaked (energy_storage)
  { "getEnergy", "getMaxEnergy" },           -- Mekanism (matriz de induccion, etc.)
  { "getEnergyStored", "getMaxEnergyStored" } -- estilo RF clasico
}

local function ignored(name)
  for _, pat in ipairs(IGNORE) do
    if name:lower():find(pat:lower(), 1, true) then return true end
  end
  return false
end

local function scan()
  local devs = {}
  for _, name in ipairs(peripheral.getNames()) do
    if not ignored(name) then
      local methods = {}
      for _, m in ipairs(peripheral.getMethods(name) or {}) do methods[m] = true end
      for _, pair in ipairs(PAIRS) do
        if methods[pair[1]] and methods[pair[2]] then
          local ok1, stored = pcall(peripheral.call, name, pair[1])
          local ok2, cap = pcall(peripheral.call, name, pair[2])
          if ok1 and ok2 and type(stored) == "number" and type(cap) == "number" and cap > 0 then
            devs[#devs + 1] = {
              name = name,
              label = NAMES[name] or (name:gsub("^[^:]*:", "")),
              stored = stored,
              cap = cap,
            }
          end
          break
        end
      end
    end
  end
  table.sort(devs, function(a, b) return a.cap > b.cap end)
  return devs
end

---------------- Historial / flujo ----------------
local samples = {}

local function pushSample(total)
  local now = os.clock()
  samples[#samples + 1] = { t = now, v = total }
  while #samples > 2 and (now - samples[1].t) > FLOW_WINDOW do table.remove(samples, 1) end
end

-- devuelve unidades por tick (positivo = cargando)
local function flowPerTick()
  if #samples < 2 then return 0 end
  local a, b = samples[1], samples[#samples]
  local dt = b.t - a.t
  if dt <= 0 then return 0 end
  return (b.v - a.v) / (dt * 20)
end

---------------- Pantalla / monitor ----------------
local function drawTo(t, devs, total, cap, pct, flow, eta)
  local w = t.getSize()
  t.setBackgroundColor(colors.black)
  t.clear()
  local y = 1
  local function line(txt, color)
    t.setCursorPos(1, y)
    t.setTextColor(color or colors.white)
    t.write(txt:sub(1, w))
    y = y + 1
  end
  local function pcol(p)
    if p > 50 then return colors.lime elseif p > LOW_ALERT_PCT then return colors.orange end
    return colors.red
  end
  local function asciiBar(p, len)
    local f = math.max(0, math.min(len, math.floor(p / 100 * len + 0.5)))
    return "[" .. string.rep("#", f) .. string.rep(".", len - f) .. "]"
  end

  line("POWER GRID // " .. UNIT, colors.cyan)
  y = y + 1
  line(asciiBar(pct, math.max(8, w - 10)) .. string.format(" %5.1f%%", pct), pcol(pct))
  line(fmt(total) .. " / " .. fmt(cap) .. " " .. UNIT, colors.white)
  local fs_ = (flow >= 0 and "+" or "-") .. fmt(math.abs(flow)) .. " " .. UNIT .. "/t"
  line("Flow: " .. fs_ .. "   " .. (flow >= 0 and "Full" or "Empty") .. ": " .. fmtTime(eta), flow >= 0 and colors.lime or colors.orange)
  y = y + 1
  for _, d in ipairs(devs) do
    if y >= select(2, t.getSize()) then break end
    local p = d.stored / d.cap * 100
    line(string.format("%-14s %5.1f%% %s", d.label:sub(1, 14), p, fmt(d.stored)), pcol(p))
  end
end

---------------- Embed de Discord ----------------
local function buildEmbed(devs, total, cap, pct, flow, eta)
  local color, sym
  if pct > 50 then color, sym = COLOR_OK, "◆"
  elseif pct > LOW_ALERT_PCT then color, sym = COLOR_WARN, "▲"
  else color, sym = COLOR_CRIT, "■" end

  local code = pctCode(pct)
  local lines = {
    "```ansi",
    col("36", "┌─ GRID CHARGE ──────────────────────────┐"),
    "  " .. col(code, bar(pct, 100, 20) .. string.format("  %5.1f%%", pct)),
    col("36", "└────────────────────────────────────────┘"),
    "",
    col("1;36", string.format("  %-16s %-10s %7s  %s", "DEVICE", "CHARGE", "%", "STORED")),
    col("36", "  " .. string.rep("─", 46)),
  }
  for i, d in ipairs(devs) do
    if i > MAX_ROWS then
      lines[#lines + 1] = col("36", "  +" .. (#devs - MAX_ROWS) .. " more devices not shown")
      break
    end
    local p = d.stored / d.cap * 100
    lines[#lines + 1] = col(pctCode(p), string.format("  %-16s %-10s %6.1f%%  %s",
      d.label:sub(1, 16), bar(p, 100, 10), p, fmt(d.stored)))
  end
  lines[#lines + 1] = "```"

  local flowTxt = (flow >= 0 and "+" or "-") .. fmt(math.abs(flow)) .. " " .. UNIT .. "/t"
  local etaLabel = flow >= 0 and "FULL IN" or "EMPTY IN"
  if math.abs(flow) < 0.5 then etaLabel, eta = "STATE", nil end

  return {
    title = sym .. "  POWER GRID",
    description = table.concat(lines, "\n"),
    color = color,
    author = { name = "SENTINEL-01 // ENERGY MONITOR" },
    fields = {
      { name = "◈ STORED",   value = "**" .. fmt(total) .. "** " .. UNIT, inline = true },
      { name = "◎ CAPACITY", value = "**" .. fmt(cap) .. "** " .. UNIT, inline = true },
      { name = (flow >= 0 and "▲" or "▼") .. " NET FLOW", value = "`" .. flowTxt .. "`", inline = true },
      { name = "◷ " .. etaLabel, value = eta and ("`" .. fmtTime(eta) .. "`") or "`stable`", inline = true },
      { name = "◆ DEVICES",  value = "**" .. #devs .. "**", inline = true },
      { name = "◴ UPTIME",   value = "`" .. fmtUptime() .. "`", inline = true },
    },
    footer = { text = "SENTINEL-01 • POWER GRID • refresh " .. SCAN_INTERVAL .. "s" },
  }
end

---------------- Mensaje de estado (se edita) ----------------
local function readId()
  if not fs.exists(STATUS_FILE) then return nil end
  local f = fs.open(STATUS_FILE, "r")
  local id = f.readAll()
  f.close()
  id = id and id:gsub("%s+", "")
  if id == "" then return nil end
  return id
end

local function saveId(id)
  local f = fs.open(STATUS_FILE, "w")
  f.write(id)
  f.close()
end

local msgId = readId()

local function createStatus(body)
  local text, err = request("POST", WEBHOOK_URL .. "?wait=true", body)
  if not text then
    printError("No se pudo crear el mensaje de estado: " .. tostring(err))
    return
  end
  local obj = textutils.unserializeJSON(text)
  if obj and obj.id then
    msgId = tostring(obj.id)
    saveId(msgId)
  end
end

local function updateStatus(embed)
  embed.timestamp = utcNow()
  if msgId then
    local text, err, code = request("PATCH", WEBHOOK_URL .. "/messages/" .. msgId, toJSON({ embeds = { embed } }))
    if text then return end
    if code == 404 then
      msgId = nil
    else
      printError("Error editando estado: " .. tostring(err) .. " (" .. tostring(code) .. ")")
      return
    end
  end
  createStatus(toJSON({ username = BOT_NAME, embeds = { embed } }))
end

---------------- Loop principal ----------------
print("Monitor de energia iniciado. Intervalo: " .. SCAN_INTERVAL .. "s")

local lowAlerted = false
local noDevsWarned = false

while true do
  local devs = scan()

  if #devs == 0 then
    if not noDevsWarned then
      printError("No se encontraron almacenes de energia.")
      print("Perifericos que ve la compu:")
      for _, n in ipairs(peripheral.getNames()) do
        print("  " .. n .. " -> " .. tostring(peripheral.getType(n)))
      end
      noDevsWarned = true
    end
  else
    noDevsWarned = false
    local total, cap = 0, 0
    for _, d in ipairs(devs) do total = total + d.stored; cap = cap + d.cap end
    local pct = cap > 0 and (total / cap * 100) or 0

    pushSample(total)
    local flow = flowPerTick()
    local eta
    if flow > 0.5 then eta = (cap - total) / flow / 20
    elseif flow < -0.5 then eta = total / (-flow) / 20 end

    -- pantalla de la compu
    local native = term.current()
    drawTo(native, devs, total, cap, pct, flow, eta)
    -- monitores conectados
    for _, mon in ipairs({ peripheral.find("monitor") }) do
      pcall(function()
        mon.setTextScale(0.5)
        drawTo(mon, devs, total, cap, pct, flow, eta)
      end)
    end

    -- Discord
    local embed = buildEmbed(devs, total, cap, pct, flow, eta)
    updateStatus(embed)

    -- alerta de reserva baja (con histeresis de 5%)
    if pct <= LOW_ALERT_PCT and not lowAlerted then
      lowAlerted = true
      local mention = ALERT_MENTION ~= "" and (ALERT_MENTION .. " ") or ""
      postMessage({
        content = mention .. string.format("**■ [ LOW POWER ]** reserva en **%.1f%%** (%s / %s %s)",
          pct, fmt(total), fmt(cap), UNIT),
        embeds = { embed },
      })
    elseif pct >= LOW_ALERT_PCT + 5 and lowAlerted then
      lowAlerted = false
      postMessage({ content = string.format("**◆ [ POWER RESTORED ]** reserva en **%.1f%%**", pct) })
    end
  end

  sleep(SCAN_INTERVAL)
end
