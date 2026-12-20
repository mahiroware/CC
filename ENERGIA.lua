-- energia_detector.lua
-- CC: Tweaked + Advanced Peripherals (Energy Detector) -> monitor de energia por flujo
-- Mide generacion y consumo con Energy Detectors y ESTIMA la energia almacenada.
--
-- Esquema recomendado (los detectores van EN LINEA, entre dos cables/bloques):
--   Generadores -> [DETECTOR GEN] -> Baterias -> [DETECTOR CONS] -> Consumidores
--
-- Calibrar la estimacion:  energia_detector set 80   (80% de carga actual)

---------------- CONFIG ----------------
local WEBHOOK_URL    = "https://canary.discord.com/api/webhooks/1584054921437913208/lB7fTo4CSnMWnfDXw-6NhV-yHycupuNWx5yyxEwq0SFuD2Az9LcMc6YbFriDOQ8g-sxZ"
local BOT_NAME       = "ENERGY-2"

-- Nombres de los Energy Detectors (miralos con el comando "peripherals").
-- Se pueden poner varios: se suman.
local GEN_DETECTORS  = { "top" }  -- detector(es) de generacion (nombre que ves en "peripherals")
local CONS_DETECTORS = { }       -- detector(es) de consumo (dejalo vacio si solo tenes uno)
-- Con UN solo detector el script funciona en modo "solo flujo": mide cuanta energia
-- pasa por esa linea y avisa si el flujo se corta. Con DOS (gen + cons) estima la bateria.

local CAPACITY       = 10000000  -- capacidad TOTAL de tus baterias, en FE (ajustala!)
local INITIAL_PCT    = 50        -- % inicial de carga si no hay estado guardado

local UNIT           = "FE"
local SAMPLE_INTERVAL = 1        -- seg. entre lecturas de los detectores
local SCAN_INTERVAL  = 10        -- seg. entre actualizaciones de pantalla / Discord
local LOW_ALERT_PCT  = 25        -- aviso (sin ping) cuando la reserva baja de este %
local EMPTY_PCT      = 5         -- SIN ENERGIA: ping a todos cuando baja de este %
local ALERT_REPEAT   = 600       -- seg. entre pings repetidos mientras siga sin energia
local PING_ON_LOW    = false     -- true = tambien pingear en el aviso de reserva baja

-- Modo "solo flujo" (un solo detector): pingea si el flujo cae a ~0 por un rato
local NOFLOW_THRESHOLD = 1       -- FE/t por debajo de los cuales se considera "sin flujo"
local NOFLOW_SECONDS   = 30      -- seg. seguidos sin flujo antes de avisar y pingear
local FLOW_LABEL       = "BASE"  -- como se llama esa linea en los mensajes

-- Menciones: Discord necesita el ID numerico de cada usuario, no el nombre.
-- Como sacarlo: Ajustes de Discord > Avanzado > Modo desarrollador (activar),
-- despues clic derecho al usuario > "Copiar ID de usuario".
local MENTIONS = {
  "<@ID_RODRIGOSMOD>",   -- reemplaza ID_RODRIGOSMOD por el numero, ej: <@123456789012345678>
  "<@ID_BADDFANGZ>",
  "<@ID_ZINJUK>",
}

local STATUS_FILE    = "energy_msg.txt"
local STATE_FILE     = "energia_state.txt"
local USE_ANSI_COLORS = true
----------------------------------------

local COLOR_OK, COLOR_WARN, COLOR_CRIT = 5763719, 15105570, 15548997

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

---------------- Estado (energia estimada) ----------------
local stored = CAPACITY * INITIAL_PCT / 100

local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

local function saveState()
  local f = fs.open(STATE_FILE, "w")
  f.write(textutils.serialise({ stored = stored }))
  f.close()
end

if fs.exists(STATE_FILE) then
  local f = fs.open(STATE_FILE, "r")
  local d = textutils.unserialise(f.readAll() or "")
  f.close()
  if type(d) == "table" and type(d.stored) == "number" then
    stored = clamp(d.stored, 0, CAPACITY)
  end
end

-- Calibracion manual: energia_detector set <porcentaje>
local args = { ... }
if args[1] == "set" then
  local p = tonumber(args[2])
  if not p or p < 0 or p > 100 then
    printError("Uso: energia_detector set <0-100>")
    return
  end
  stored = CAPACITY * p / 100
  saveState()
  print(string.format("Estimacion calibrada en %.1f%%", p))
  return
end

---------------- Detectores ----------------
local function readRate(list)
  local total, okAny = 0, false
  for _, name in ipairs(list) do
    local ok, v = pcall(peripheral.call, name, "getTransferRate")
    if ok and type(v) == "number" then
      total = total + v
      okAny = true
    end
  end
  return total, okAny
end

if #GEN_DETECTORS == 0 and #CONS_DETECTORS == 0 then
  printError("Configura GEN_DETECTORS y/o CONS_DETECTORS arriba en el script.")
  print("Energy Detectors que ve la compu:")
  local found = false
  for _, n in ipairs(peripheral.getNames()) do
    local t = tostring(peripheral.getType(n))
    if t:lower():find("energy") then
      print("  " .. n .. " -> " .. t)
      found = true
    end
  end
  if not found then
    print("  (ninguno) - revisa que esten conectados y usa el comando: peripherals")
  end
  return
end

local flowOnly = (#GEN_DETECTORS == 0) or (#CONS_DETECTORS == 0)
local flowLabel = FLOW_LABEL

local mentionList = {}
for _, m in ipairs(MENTIONS) do
  if m:match("^<@[!&]?%d+>$") or m == "@here" or m == "@everyone" then
    mentionList[#mentionList + 1] = m
  end
end
local mentionStr = #mentionList > 0 and (table.concat(mentionList, " ") .. " ") or ""
local function warnMentions()
  if #mentionList < #MENTIONS then
    print("AVISO: faltan IDs de Discord en MENTIONS; esas menciones no se envian.")
  end
end

---------------- Pantalla / monitor ----------------
local function drawTo(t, s)
  local w, h = t.getSize()
  t.setBackgroundColor(colors.black)
  t.clear()
  local y = 1
  local function line(txt, color)
    if y > h then return end
    t.setCursorPos(1, y)
    t.setTextColor(color or colors.white)
    t.write(txt:sub(1, w))
    y = y + 1
  end
  local function pcol(p)
    if p > LOW_ALERT_PCT then return colors.lime elseif p > EMPTY_PCT then return colors.orange end
    return colors.red
  end
  local function asciiBar(p, len)
    local f = clamp(math.floor(p / 100 * len + 0.5), 0, len)
    return "[" .. string.rep("#", f) .. string.rep(".", len - f) .. "]"
  end

  line("POWER GRID (est.) // " .. UNIT, colors.cyan)
  y = y + 1
  line(asciiBar(s.pct, math.max(8, w - 10)) .. string.format(" %5.1f%%", s.pct), pcol(s.pct))
  line("~" .. fmt(s.stored) .. " / " .. fmt(s.cap) .. " " .. UNIT, colors.white)
  y = y + 1
  line("Gen : +" .. fmt(s.gen) .. " " .. UNIT .. "/t", s.genOk and colors.lime or colors.gray)
  line("Cons: -" .. fmt(s.cons) .. " " .. UNIT .. "/t", s.consOk and colors.orange or colors.gray)
  line("Net : " .. (s.net >= 0 and "+" or "-") .. fmt(math.abs(s.net)) .. " " .. UNIT .. "/t",
       s.net >= 0 and colors.lime or colors.red)
  if s.eta then
    line((s.net >= 0 and "Full in " or "Empty in ") .. fmtTime(s.eta), colors.white)
  end
  if not s.genOk and #GEN_DETECTORS > 0 then line("! detector GEN sin lectura", colors.red) end
  if not s.consOk and #CONS_DETECTORS > 0 then line("! detector CONS sin lectura", colors.red) end
end

---------------- Embed de Discord ----------------
local function buildEmbed(s)
  local color, sym
  if s.pct > LOW_ALERT_PCT then color, sym = COLOR_OK, "◆"
  elseif s.pct > EMPTY_PCT then color, sym = COLOR_WARN, "▲"
  else color, sym = COLOR_CRIT, "■" end

  local top = math.max(s.gen, s.cons, 1)
  local lines = {
    "```ansi",
    col("36", "┌─ GRID CHARGE (ESTIMATED) ───────────────┐"),
    "  " .. col(pctCode(s.pct), bar(s.pct, 100, 20) .. string.format("  ~%5.1f%%", s.pct)),
    col("36", "└─────────────────────────────────────────┘"),
    "",
    col("32", string.format("  %-12s %s  +%s %s/t", "GENERATION", bar(s.gen, top, 10), fmt(s.gen), UNIT)),
    col("33", string.format("  %-12s %s  -%s %s/t", "CONSUMPTION", bar(s.cons, top, 10), fmt(s.cons), UNIT)),
    col(s.net >= 0 and "1;32" or "1;31",
        string.format("  %-12s %s  %s%s %s/t", "NET FLOW", string.rep(" ", 10),
          s.net >= 0 and "+" or "-", fmt(math.abs(s.net)), UNIT)),
    "```",
  }

  local etaLabel, etaVal
  if s.eta and s.net > 0 then etaLabel, etaVal = "FULL IN", "`" .. fmtTime(s.eta) .. "`"
  elseif s.eta and s.net < 0 then etaLabel, etaVal = "EMPTY IN", "`" .. fmtTime(s.eta) .. "`"
  else etaLabel, etaVal = "STATE", "`stable`" end

  local warn = ""
  if not s.genOk and #GEN_DETECTORS > 0 then warn = warn .. " • GEN SENSOR OFFLINE" end
  if not s.consOk and #CONS_DETECTORS > 0 then warn = warn .. " • CONS SENSOR OFFLINE" end

  return {
    title = sym .. "  POWER GRID",
    description = table.concat(lines, "\n"),
    color = color,
    author = { name = "SENTINEL-01 // ENERGY MONITOR" },
    fields = {
      { name = "▲ GENERATION", value = "**+" .. fmt(s.gen) .. "** " .. UNIT .. "/t", inline = true },
      { name = "▼ CONSUMPTION", value = "**-" .. fmt(s.cons) .. "** " .. UNIT .. "/t", inline = true },
      { name = "◈ NET", value = "`" .. (s.net >= 0 and "+" or "-") .. fmt(math.abs(s.net)) .. " " .. UNIT .. "/t`", inline = true },
      { name = "◎ STORED (≈)", value = "**~" .. fmt(s.stored) .. "** " .. UNIT, inline = true },
      { name = "◆ CAPACITY", value = "**" .. fmt(s.cap) .. "** " .. UNIT, inline = true },
      { name = "◷ " .. etaLabel, value = etaVal, inline = true },
    },
    footer = { text = "ESTIMATE • calibrate: energia_detector set <pct> • refresh " .. SCAN_INTERVAL .. "s" .. warn },
  }
end

---------------- Modo solo flujo (un detector) ----------------
local function drawFlow(t, s)
  local w, h = t.getSize()
  t.setBackgroundColor(colors.black)
  t.clear()
  local y = 1
  local function line(txt, color)
    if y > h then return end
    t.setCursorPos(1, y)
    t.setTextColor(color or colors.white)
    t.write(txt:sub(1, w))
    y = y + 1
  end
  line("POWER FLOW // " .. flowLabel, colors.cyan)
  y = y + 1
  local f = clamp(math.floor(s.rate / math.max(s.peak, 1) * math.max(8, w - 10) + 0.5), 0, math.max(8, w - 10))
  line("[" .. string.rep("#", f) .. string.rep(".", math.max(8, w - 10) - f) .. "]",
       s.rate > NOFLOW_THRESHOLD and colors.lime or colors.red)
  line(fmt(s.rate) .. " " .. UNIT .. "/t  (" .. fmt(s.rate * 20) .. "/s)", colors.white)
  line("Peak: " .. fmt(s.peak) .. " " .. UNIT .. "/t", colors.gray)
  line("Total: " .. fmt(s.passed) .. " " .. UNIT, colors.gray)
  if not s.ok then line("! detector sin lectura", colors.red) end
  if s.noFlow then line("SIN FLUJO", colors.red) end
end

local function buildFlowEmbed(s)
  local color, sym, state
  if not s.ok then color, sym, state = COLOR_WARN, "▲", "SENSOR OFFLINE"
  elseif s.rate > NOFLOW_THRESHOLD then color, sym, state = COLOR_OK, "◆", "ACTIVE"
  else color, sym, state = COLOR_CRIT, "■", "NO FLOW" end

  local code = (state == "ACTIVE") and "1;32" or ((state == "NO FLOW") and "1;31" or "1;33")
  local lines = {
    "```ansi",
    col("36", "┌─ " .. flowLabel .. " FLOW ──────────────────────┐"),
    "  " .. col(code, bar(s.rate, math.max(s.peak, 1), 20) .. "  " .. fmt(s.rate) .. " " .. UNIT .. "/t"),
    col("36", "└─────────────────────────────────────────┘"),
    "",
    col("36", string.format("  %-10s %s", "STATE", col(code, state))),
    "```",
  }
  return {
    title = sym .. "  POWER FLOW",
    description = table.concat(lines, "\n"),
    color = color,
    author = { name = "SENTINEL-01 // ENERGY MONITOR" },
    fields = {
      { name = "▲ " .. flowLabel, value = "**" .. fmt(s.rate) .. "** " .. UNIT .. "/t", inline = true },
      { name = "◈ PER SECOND", value = "**" .. fmt(s.rate * 20) .. "** " .. UNIT .. "/s", inline = true },
      { name = "◎ PEAK", value = "**" .. fmt(s.peak) .. "** " .. UNIT .. "/t", inline = true },
      { name = "◆ TOTAL PASSED", value = "**" .. fmt(s.passed) .. "** " .. UNIT, inline = true },
      { name = "◴ UPTIME", value = "`" .. fmtUptime() .. "`", inline = true },
      { name = "◷ STATE", value = "`" .. state .. "`", inline = true },
    },
    footer = { text = "FLOW-ONLY MODE (1 detector) • refresh " .. SCAN_INTERVAL .. "s" },
  }
end

---------------- Loop principal ----------------
print("Monitor de energia (detectores) iniciado.")
if flowOnly then
  print("Modo SOLO FLUJO (un detector: " .. flowLabel .. ")")
else
  print(string.format("Capacidad: %s %s | Estimado: %.1f%%", fmt(CAPACITY), UNIT, stored / CAPACITY * 100))
end
warnMentions()

local lowAlerted, emptyAlerted = false, false
local lastEmptyPing = -1e9
local lastT = os.clock()
local lastOut, lastSave = -1e9, os.clock()
local genSum, consSum, n = 0, 0, 0
local genOkAny, consOkAny = false, false
local peak, passed = 0, 0
local noFlowSince, noFlowAlerted, lastNoFlowPing = nil, false, -1e9

while true do
  local now = os.clock()
  local dt = clamp(now - lastT, 0, 30)
  lastT = now

  local gen, gOk = readRate(GEN_DETECTORS)
  local cons, cOk = readRate(CONS_DETECTORS)
  genOkAny = genOkAny or gOk
  consOkAny = consOkAny or cOk

  -- integra la energia estimada (rates en FE/t, 20 ticks/seg)
  if flowOnly then
    passed = passed + (gen + cons) * 20 * dt
    peak = math.max(peak, gen + cons)
  else
    stored = clamp(stored + (gen - cons) * 20 * dt, 0, CAPACITY)
  end
  genSum, consSum, n = genSum + gen, consSum + cons, n + 1

  if now - lastOut >= SCAN_INTERVAL and n > 0 then
    if flowOnly then
      local rate = (genSum + consSum) / n
      local ok = genOkAny or consOkAny
      genSum, consSum, n = 0, 0, 0
      genOkAny, consOkAny = false, false

      local noFlow = ok and rate <= NOFLOW_THRESHOLD
      if noFlow then
        noFlowSince = noFlowSince or now
      else
        noFlowSince = nil
      end
      local confirmed = noFlow and noFlowSince and (now - noFlowSince) >= NOFLOW_SECONDS

      local s = { rate = rate, ok = ok, peak = peak, passed = passed, noFlow = confirmed }
      drawFlow(term.current(), s)
      for _, mon in ipairs({ peripheral.find("monitor") }) do
        pcall(function()
          mon.setTextScale(0.5)
          drawFlow(mon, s)
        end)
      end
      local embed = buildFlowEmbed(s)
      updateStatus(embed)

      if confirmed then
        if not noFlowAlerted or (now - lastNoFlowPing) >= ALERT_REPEAT then
          noFlowAlerted = true
          lastNoFlowPing = now
          postMessage({
            content = mentionStr .. string.format("**■ [ SIN ENERGIA ]** sin flujo de %s hace %s",
              flowLabel:lower(), fmtTime(now - noFlowSince)),
            embeds = { embed },
          })
        end
      elseif noFlowAlerted and ok and rate > NOFLOW_THRESHOLD then
        noFlowAlerted = false
        postMessage({ content = string.format("**◆ [ FLUJO RESTABLECIDO ]** %s %s/t", fmt(rate), UNIT) })
      end
    else
    local s = {
      gen = genSum / n, cons = consSum / n,
      genOk = genOkAny, consOk = consOkAny,
      stored = stored, cap = CAPACITY,
    }
    s.net = s.gen - s.cons
    s.pct = stored / CAPACITY * 100
    if s.net > 0.5 then s.eta = (CAPACITY - stored) / s.net / 20
    elseif s.net < -0.5 then s.eta = stored / (-s.net) / 20 end
    genSum, consSum, n = 0, 0, 0
    genOkAny, consOkAny = false, false

    drawTo(term.current(), s)
    for _, mon in ipairs({ peripheral.find("monitor") }) do
      pcall(function()
        mon.setTextScale(0.5)
        drawTo(mon, s)
      end)
    end

    local embed = buildEmbed(s)
    updateStatus(embed)

    -- alertas
    if s.pct <= EMPTY_PCT then
      lowAlerted = true
      if not emptyAlerted or (now - lastEmptyPing) >= ALERT_REPEAT then
        emptyAlerted = true
        lastEmptyPing = now
        postMessage({
          content = mentionStr .. string.format("**■ [ SIN ENERGIA ]** reserva estimada en **%.1f%%** (consumo %s %s/t vs generacion %s %s/t)",
            s.pct, fmt(s.cons), UNIT, fmt(s.gen), UNIT),
          embeds = { embed },
        })
      end
    else
      if emptyAlerted and s.pct >= EMPTY_PCT + 5 then
        emptyAlerted = false
        postMessage({ content = string.format("**▲ [ RECUPERANDO ]** reserva estimada en **%.1f%%**", s.pct) })
      end
      if s.pct <= LOW_ALERT_PCT then
        if not lowAlerted then
          lowAlerted = true
          postMessage({
            content = (PING_ON_LOW and mentionStr or "") ..
              string.format("**▲ [ RESERVA BAJA ]** estimada en **%.1f%%**", s.pct),
            embeds = { embed },
          })
        end
      elseif s.pct >= LOW_ALERT_PCT + 5 and lowAlerted then
        lowAlerted = false
        postMessage({ content = string.format("**◆ [ ENERGIA OK ]** reserva estimada en **%.1f%%**", s.pct) })
      end
    end

    end
    lastOut = os.clock()
  end

  if now - lastSave >= 30 then
    saveState()
    lastSave = now
  end

  sleep(SAMPLE_INTERVAL)
end
