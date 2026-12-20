-- energia_red.lua
-- CC: Tweaked + Mekanism -> monitor de la red de cables (buffer) -> Discord
-- Lee el buffer de la red de cables universales. Si la red se vacia, es que se consume
-- mas de lo que hay (baterias vacias + generacion insuficiente) -> alerta con ping.

---------------- CONFIG ----------------
local WEBHOOK_URL    = "https://canary.discord.com/api/webhooks/1584054921437913208/lB7fTo4CSnMWnfDXw-6NhV-yHycupuNWx5yyxEwq0SFuD2Az9LcMc6YbFriDOQ8g-sxZ"
local BOT_NAME       = "Utsuho Reiuji"

local CABLE          = nil     -- nombre del cable ("left"...). nil = autodetectar
local UNIT           = "FE"    -- etiqueta (Mekanism puede devolver J segun su config)
local SAMPLE_INTERVAL = 1      -- seg. entre lecturas
local SCAN_INTERVAL  = 10      -- seg. entre actualizaciones de pantalla / Discord

local WARN_PCT       = 50      -- aviso (sin ping) si el buffer baja de este %
local EMPTY_PCT      = 10      -- SIN ENERGIA: ping a todos si baja de este %
local CONFIRM_CYCLES = 2       -- actualizaciones seguidas bajo el umbral antes de avisar
local ALERT_REPEAT   = 600     -- seg. entre pings repetidos mientras siga sin energia
local PING_ON_LOW    = false   -- true = tambien pingear en el aviso de reserva baja

-- Menciones: Discord necesita el ID numerico de cada usuario, no el nombre.
-- Ajustes de Discord > Avanzado > Modo desarrollador (activar), despues
-- clic derecho al usuario > "Copiar ID de usuario".
local MENTIONS = {
  "<@271688403299336192>",
  "<@391481541462720515>",
  "<@299895178016194563>",
}

local STATUS_FILE    = "red_msg.txt"
local USE_ANSI_COLORS = true
----------------------------------------

local LOW_ALERT_PCT = WARN_PCT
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

---------------- Cable ----------------
local function findCable()
  if CABLE and peripheral.isPresent(CABLE) then return CABLE end
  for _, n in ipairs(peripheral.getNames()) do
    local m = {}
    for _, x in ipairs(peripheral.getMethods(n) or {}) do m[x] = true end
    if m.getBuffer and m.getCapacity then return n end
  end
  return nil
end

local cableName = findCable()
if not cableName then
  printError("No se encontro ningun cable de Mekanism conectado a la compu.")
  print("Perifericos que ve la compu:")
  for _, n in ipairs(peripheral.getNames()) do
    print("  " .. n .. " -> " .. tostring(peripheral.getType(n)))
  end
  return
end

local function readCable()
  local ok1, buf = pcall(peripheral.call, cableName, "getBuffer")
  local ok2, cap = pcall(peripheral.call, cableName, "getCapacity")
  if ok1 and ok2 and type(buf) == "number" and type(cap) == "number" and cap > 0 then
    return true, buf, cap
  end
  return false
end

---------------- Menciones ----------------
local mentionList = {}
for _, m in ipairs(MENTIONS) do
  if m:match("^<@[!&]?%d+>$") or m == "@here" or m == "@everyone" then
    mentionList[#mentionList + 1] = m
  end
end
local mentionStr = #mentionList > 0 and (table.concat(mentionList, " ") .. " ") or ""

---------------- Pantalla / monitor ----------------
local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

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
  line("POWER NETWORK // " .. UNIT, colors.cyan)
  y = y + 1
  if not s.ok then
    line("SENSOR OFFLINE", colors.red)
    return
  end
  local c = s.pct > WARN_PCT and colors.lime or (s.pct > EMPTY_PCT and colors.orange or colors.red)
  local len = math.max(8, w - 10)
  local f = clamp(math.floor(s.pct / 100 * len + 0.5), 0, len)
  line("[" .. string.rep("#", f) .. string.rep(".", len - f) .. string.format("] %5.1f%%", s.pct), c)
  line(fmt(s.buf) .. " / " .. fmt(s.cap) .. " " .. UNIT, colors.white)
  line("Libre: " .. fmt(s.cap - s.buf) .. " " .. UNIT, colors.gray)
  line("Tendencia: " .. s.trend, s.trend == "DRAINING" and colors.orange or colors.lime)
  if s.eta then line("Vacia en: " .. fmtTime(s.eta), colors.red) end
  line("Estado: " .. s.state, c)
end

---------------- Embed de Discord ----------------
local function buildEmbed(s)
  if not s.ok then
    return {
      title = "▲  POWER NETWORK",
      description = "```\nSENSOR OFFLINE: no se puede leer el cable '" .. cableName .. "'\n```",
      color = COLOR_WARN,
      author = { name = "SENTINEL-01 // ENERGY MONITOR" },
      footer = { text = "SENTINEL-01 • POWER NETWORK" },
    }
  end

  local color, sym
  if s.pct > WARN_PCT then color, sym = COLOR_OK, "◆"
  elseif s.pct > EMPTY_PCT then color, sym = COLOR_WARN, "▲"
  else color, sym = COLOR_CRIT, "■" end

  local code = s.pct > WARN_PCT and "1;32" or (s.pct > EMPTY_PCT and "1;33" or "1;31")
  local lines = {
    "```ansi",
    col("36", "┌─ NETWORK BUFFER ────────────────────────┐"),
    "  " .. col(code, bar(s.pct, 100, 20) .. string.format("  %5.1f%%", s.pct)),
    col("36", "└─────────────────────────────────────────┘"),
    "",
    col("36", string.format("  %-9s %s / %s %s", "BUFFER", fmt(s.buf), fmt(s.cap), UNIT)),
    col("36", string.format("  %-9s %s %s", "FREE", fmt(s.cap - s.buf), UNIT)),
    col(code, string.format("  %-9s %s", "STATE", s.state)),
    "```",
  }

  local slopeTxt = (s.slope >= 0 and "+" or "-") .. fmt(math.abs(s.slope)) .. " " .. UNIT .. "/t"
  return {
    title = sym .. "  POWER NETWORK",
    description = table.concat(lines, "\n"),
    color = color,
    author = { name = "SENTINEL-01 // ENERGY MONITOR" },
    fields = {
      { name = "◈ BUFFER",   value = "**" .. fmt(s.buf) .. "** " .. UNIT, inline = true },
      { name = "◎ CAPACITY", value = "**" .. fmt(s.cap) .. "** " .. UNIT, inline = true },
      { name = "▲ FILL",     value = string.format("**%.1f%%**", s.pct), inline = true },
      { name = "◷ TREND",    value = "`" .. s.trend .. "`  `" .. slopeTxt .. "`", inline = true },
      { name = s.eta and "▼ EMPTY IN" or "◆ STATE", value = "`" .. (s.eta and fmtTime(s.eta) or s.state) .. "`", inline = true },
      { name = "◴ UPTIME",   value = "`" .. fmtUptime() .. "`", inline = true },
    },
    footer = { text = "SENTINEL-01 • POWER NETWORK • cable: " .. cableName .. " • refresh " .. SCAN_INTERVAL .. "s" },
  }
end

---------------- Loop principal ----------------
print("Monitor de red de energia iniciado. Cable: " .. cableName)
if #mentionList < #MENTIONS then
  print("AVISO: faltan IDs de Discord en MENTIONS; esas menciones no se envian.")
end

local history = {}            -- {t, buf} para la tendencia
local bufSum, n, capLast = 0, 0, 0
local lastOut = -1e9
local emptyCycles, warnCycles = 0, 0
local emptyAlerted, warnAlerted = false, false
local lastEmptyPing = -1e9

while true do
  local now = os.clock()
  local ok, buf, cap = readCable()
  if ok then
    bufSum, n, capLast = bufSum + buf, n + 1, cap
  end

  if now - lastOut >= SCAN_INTERVAL then
    local s = { ok = n > 0 }
    if s.ok then
      s.buf, s.cap = bufSum / n, capLast
      s.pct = s.buf / s.cap * 100
      bufSum, n = 0, 0

      history[#history + 1] = { t = now, v = s.buf }
      while #history > 2 and (now - history[1].t) > 60 do table.remove(history, 1) end
      local a, b = history[1], history[#history]
      s.slope = (b.t > a.t) and ((b.v - a.v) / ((b.t - a.t) * 20)) or 0   -- por tick
      local dPct = s.slope * 20 * 60 / s.cap * 100                         -- % por minuto
      if dPct < -0.5 then s.trend = "DRAINING"
      elseif dPct > 0.5 then s.trend = "CHARGING"
      else s.trend = "STABLE" end
      if s.slope < -0.5 and s.buf > 0 then s.eta = s.buf / (-s.slope) / 20 end
      s.state = s.pct > WARN_PCT and "OK" or (s.pct > EMPTY_PCT and "LOW" or "NO POWER")
    end
    n = 0; bufSum = 0

    drawTo(term.current(), s)
    for _, mon in ipairs({ peripheral.find("monitor") }) do
      pcall(function()
        mon.setTextScale(0.5)
        drawTo(mon, s)
      end)
    end

    local embed = buildEmbed(s)
    updateStatus(embed)

    if s.ok then
      emptyCycles = (s.pct <= EMPTY_PCT) and (emptyCycles + 1) or 0
      warnCycles  = (s.pct <= WARN_PCT)  and (warnCycles + 1)  or 0

      if emptyCycles >= CONFIRM_CYCLES then
        warnAlerted = true
        if not emptyAlerted or (now - lastEmptyPing) >= ALERT_REPEAT then
          emptyAlerted = true
          lastEmptyPing = now
          postMessage({
            content = mentionStr .. string.format("**■ [ SIN ENERGIA ]** la red esta al **%.1f%%** (%s / %s %s)",
              s.pct, fmt(s.buf), fmt(s.cap), UNIT),
            embeds = { embed },
          })
        end
      else
        if emptyAlerted and s.pct >= EMPTY_PCT + 10 then
          emptyAlerted = false
          postMessage({ content = string.format("**▲ [ RECUPERANDO ]** la red esta al **%.1f%%**", s.pct) })
        end
        if warnCycles >= CONFIRM_CYCLES then
          if not warnAlerted then
            warnAlerted = true
            postMessage({
              content = (PING_ON_LOW and mentionStr or "") ..
                string.format("**▲ [ ENERGIA BAJA ]** la red esta al **%.1f%%**", s.pct),
              embeds = { embed },
            })
          end
        elseif s.pct >= WARN_PCT + 10 and warnAlerted then
          warnAlerted = false
          postMessage({ content = string.format("**◆ [ ENERGIA OK ]** la red esta al **%.1f%%**", s.pct) })
        end
      end
    end

    lastOut = os.clock()
  end

  sleep(SAMPLE_INTERVAL)
end
