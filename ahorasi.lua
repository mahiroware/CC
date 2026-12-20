-- detector.lua
-- CC: Tweaked + Advanced Peripherals (Player Detector) -> Webhook de Discord
-- Mantiene un embed de estado que se edita solo + alerta con mencion para desconocidos

---------------- CONFIG ----------------
local WEBHOOK_URL    = "https://canary.discord.com/api/webhooks/1584022693588770936/oUD15mMeJfG03yhp90gtemI213zv7Mnh19t43vaCQORLbZ09RQBj0MJAxFb5bOSLhqy0"
local BOT_NAME       = "SENTINEL-01"
local RANGE          = 10000   -- radio (bloques) de la base
local SCAN_INTERVAL  = 5       -- segundos entre escaneos / actualizaciones
local ALERT_MENTION  = "@here" -- mencion para desconocidos ("" para desactivar)
local ALERT_COOLDOWN = 60      -- seg. minimos entre menciones al mismo desconocido
local STATUS_FILE    = "status_msg.txt" -- aca se guarda el ID del mensaje de estado
local USE_ANSI_COLORS = true   -- si Discord muestra caracteres raros o falla el envio, ponelo en false
local SHOW_HEADS      = true   -- cabeza de skin del intruso (minotar.net)

local FRIENDLIES = {
  "Barlinbar",
  "RodrigosMod",
  "Zinjuk",
  "BaddFangz",
  "Xyriel69",
  "05463",
  "CuackxD",
}
----------------------------------------

local COLOR_FRIEND   = 5763719   -- verde
local COLOR_STRANGE  = 15548997  -- rojo
local COLOR_EMPTY    = 9807270   -- gris
local COLOR_ELEVATED = 15105570  -- naranja

local friendly = {}
for _, n in ipairs(FRIENDLIES) do friendly[n:lower()] = true end
local function isFriendly(name) return friendly[name:lower()] == true end

---------------- Periferico ----------------
local detector =
     peripheral.find("playerDetector")
  or peripheral.find("player_detector")
  or peripheral.find("player detector")

if not detector then
  for _, name in ipairs(peripheral.getNames()) do
    for _, m in ipairs(peripheral.getMethods(name) or {}) do
      if m == "getPlayersInRange" then
        detector = peripheral.wrap(name)
        break
      end
    end
    if detector then break end
  end
end

if not detector then
  printError("No se encontro un Player Detector.")
  print("Perifericos que ve la compu:")
  local names = peripheral.getNames()
  if #names == 0 then print("  (ninguno)") end
  for _, n in ipairs(names) do
    print("  " .. n .. " -> " .. tostring(peripheral.getType(n)))
  end
  return
end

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

---------------- Helpers visuales ----------------
local ESC = string.char(27)

local function col(code, text)
  if not USE_ANSI_COLORS then return text end
  return ESC .. "[" .. code .. "m" .. text .. ESC .. "[0m"
end

local function shortDim(d)
  return (tostring(d):gsub("^[^:]*:", ""))
end

local function dimLabel(d)
  local s = shortDim(d):lower()
  if s == "overworld" then return "OVERWORLD"
  elseif s == "the_nether" then return "NETHER"
  elseif s == "the_end" then return "END" end
  return s:upper()
end

local function dimSymbol(d)
  local s = shortDim(d):lower()
  if s == "overworld" then return "◍"
  elseif s == "the_nether" then return "◬"
  elseif s == "the_end" then return "◌" end
  return "◈"
end

local function bar(value, max, len, full, empty)
  max = (max and max > 0) and max or 1
  local f = math.floor((value / max) * len + 0.5)
  f = math.max(0, math.min(len, f))
  return string.rep(full or "█", f) .. string.rep(empty or "░", len - f)
end

local function getCoords(data)
  local p, pos = data.player or {}, data.pos or {}
  return pos.x or p.x, pos.y or p.y, pos.z or p.z
end

local function getDim(data)
  local p, pos = data.player or {}, data.pos or {}
  return pos.dimension or p.dimension
end

local function headUrl(name)
  return "https://minotar.net/helm/" .. name .. "/128.png"
end

local function utcNow() return os.date("!%Y-%m-%dT%H:%M:%SZ") end

---------------- Datos ----------------
-- full = true agrega listas de online / en radio (para el volcado de alertas)
local function collectData(name, full)
  local data = {}

  if detector.getPlayer then
    local ok, p = pcall(detector.getPlayer, name)
    if ok and type(p) == "table" and next(p) ~= nil then data.player = p end
  end

  local okPos, pos = pcall(detector.getPlayerPos, name)
  if okPos and type(pos) == "table" and next(pos) ~= nil then data.pos = pos end

  if full then
    local okOn, online = pcall(detector.getOnlinePlayers)
    if okOn and type(online) == "table" then data.onlinePlayers = online end
    local okNear, near = pcall(detector.getPlayersInRange, RANGE)
    if okNear and type(near) == "table" then data.playersInRange = near end
    data.capturedAtDay = os.day()
    data.capturedAtTime = textutils.formatTime(os.time(), true)
  end
  return data
end

local function dump(data)
  local ok, s = pcall(textutils.serialise, data)
  if not ok then s = tostring(s) end
  s = s:gsub("`", "'")
  if #s > 2500 then s = s:sub(1, 2500) .. "\n... (recortado)" end
  return "```lua\n" .. s .. "\n```"
end

---------------- Embed de estado ----------------
-- ID de rastreo fijo por desconocido (mientras corra el script)
local trackIds, nextTrack = {}, 1
local function trackId(name)
  local k = name:lower()
  if not trackIds[k] then
    trackIds[k] = string.format("TRK-%03d", nextTrack)
    nextTrack = nextTrack + 1
  end
  return trackIds[k]
end

local function fmtUptime()
  local s = math.floor(os.clock())
  return string.format("%dd %02dh %02dm",
    math.floor(s / 86400), math.floor(s % 86400 / 3600), math.floor(s % 3600 / 60))
end

-- nivel, color embed, ansi, emoji, largo de la barra
local function threatLevel(strangers, total)
  if strangers >= 2 then return "CRITICAL", COLOR_STRANGE, "1;31", "■", 10
  elseif strangers == 1 then return "ELEVATED", COLOR_ELEVATED, "1;33", "▲", 6
  elseif total > 0 then return "SECURE", COLOR_FRIEND, "1;32", "◆", 3
  else return "CLEAR", COLOR_EMPTY, "1;36", "◇", 1 end
end

local MAX_ROWS = 15
local function contactRow(info)
  local friend = isFriendly(info.name)
  local p = info.data.player or {}
  local dim = getDim(info.data)
  local dl = dim and dimLabel(dim) or "?"

  local hp = "--"
  if p.health then
    local mx = p.maxHealth or 20
    hp = bar(p.health, mx, 5) .. string.format(" %.0f/%.0f", p.health, mx)
  end

  local line = string.format("%-8s %-16s %-9s %s",
    friend and "ALLY" or "HOSTILE", info.name:sub(1, 16), dl:sub(1, 9), hp)
  if not friend then line = line .. "  " .. trackId(info.name) end
  return col(friend and "32" or "1;31", (friend and "● " or "▲ ") .. line)
end

local function buildStatus(infos, online, offline)
  local strangers, firstStranger = 0, nil
  local inRadius = {}
  for _, info in ipairs(infos) do
    inRadius[(info.name:lower():gsub("[^%w_]", ""))] = true
    if not isFriendly(info.name) then
      strangers = strangers + 1
      firstStranger = firstStranger or info.name
    end
  end
  local level, color, code, emoji, blocks = threatLevel(strangers, #infos)

  local lines = {
    "```ansi",
    col("36", "┌─ THREAT LEVEL ─────────────────────────┐"),
    "  " .. col(code, bar(blocks, 10, 10, "█", "░") .. "  " .. level),
    col("36", "└────────────────────────────────────────┘"),
    "",
  }

  if #infos == 0 then
    lines[#lines + 1] = col("36", "  ◌ no contacts in sector")
  else
    lines[#lines + 1] = col("1;36", string.format("  %-8s %-16s %-9s %s", "TAG", "NAME", "DIM", "HP"))
    lines[#lines + 1] = col("36", "  " .. string.rep("─", 46))
    for i, info in ipairs(infos) do
      if i > MAX_ROWS then
        lines[#lines + 1] = col("36", "  +" .. (#infos - MAX_ROWS) .. " more contacts not shown")
        break
      end
      lines[#lines + 1] = " " .. contactRow(info)
    end
  end
  lines[#lines + 1] = "```"

  -- Clan conectado / desconectado
  local onLines, offLines = {}, {}
  for _, n in ipairs(online) do
    onLines[#onLines + 1] = "● **" .. n .. "**" .. (inRadius[(n:lower():gsub("[^%w_]", ""))] and "  ⌖ base" or "")
  end
  for _, n in ipairs(offline) do
    offLines[#offLines + 1] = "○ " .. n
  end
  local onTxt  = #onLines  > 0 and table.concat(onLines, "\n")  or "*nadie conectado*"
  local offTxt = #offLines > 0 and table.concat(offLines, "\n") or "*todos conectados*"
  if #onTxt  > 1000 then onTxt  = onTxt:sub(1, 1000)  .. "\n…" end
  if #offTxt > 1000 then offTxt = offTxt:sub(1, 1000) .. "\n…" end

  local embed = {
    title = emoji .. "  PERIMETER STATUS",
    description = table.concat(lines, "\n"),
    color = color,
    author = { name = "SENTINEL-01 // PERIMETER WATCH" },
    fields = {
      { name = "⌖ EN BASE",  value = "# " .. #infos, inline = true },
      { name = "▲ HOSTILES", value = "# " .. strangers, inline = true },
      { name = "◎ RADIUS",   value = "**" .. RANGE .. "** blocks", inline = true },
      { name = "◷ UPTIME",   value = "`" .. fmtUptime() .. "`", inline = true },
      { name = "◴ LAST SWEEP", value = "`" .. textutils.formatTime(os.time(), true) .. "`", inline = true },
      { name = "◈ CLAN ONLINE", value = "**" .. #online .. "** / " .. (#online + #offline), inline = true },
      { name = "● NETWORK // ONLINE (" .. #online .. ")", value = onTxt, inline = true },
      { name = "○ NETWORK // DISCONNECTED (" .. #offline .. ")", value = offTxt, inline = true },
    },
    footer = { text = "SENTINEL-01 • OPSEC: EYES ONLY • refresh " .. SCAN_INTERVAL .. "s" },
  }

  if SHOW_HEADS and firstStranger then
    embed.thumbnail = { url = headUrl(firstStranger) }
  end
  return embed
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
    local body = toJSON({ embeds = { embed } })
    local text, err, code = request("PATCH", WEBHOOK_URL .. "/messages/" .. msgId, body)
    if text then return end
    if code == 404 then
      msgId = nil -- lo borraron: creamos uno nuevo
    else
      printError("Error editando estado: " .. tostring(err) .. " (" .. tostring(code) .. ")")
      return
    end
  end

  createStatus(toJSON({ username = BOT_NAME, embeds = { embed } }))
end

---------------- Alerta de desconocido ----------------
local function alertStranger(name)
  local data = collectData(name, true)
  local mention = ALERT_MENTION ~= "" and (ALERT_MENTION .. " ") or ""

  local x, y, z = getCoords(data)
  local dim = getDim(data)
  local p = data.player or {}

  local fields = {
    { name = "⌖ POSICIÓN",
      value = (x and y and z) and string.format("`%d, %d, %d`", x, y, z) or "`sin datos`", inline = true },
    { name = "◎ DIMENSIÓN",
      value = dim and (dimSymbol(dim) .. " " .. dimLabel(dim)) or "`?`", inline = true },
    { name = "✚ VIDA",
      value = p.health and string.format("`%s` %.0f/%.0f", bar(p.health, p.maxHealth or 20, 10), p.health, p.maxHealth or 20) or "`?`",
      inline = true },
    { name = "◇ MODO", value = p.gameMode and ("`" .. tostring(p.gameMode) .. "`") or "`?`", inline = true },
    { name = "⌗ TRACK ID", value = "`" .. trackId(name) .. "`", inline = true },
    { name = "◴ HORA", value = "`día " .. os.day() .. " • " .. textutils.formatTime(os.time(), true) .. "`", inline = true },
  }
  if data.playersInRange then
    fields[#fields + 1] = {
      name = "◉ EN EL RADIO (" .. #data.playersInRange .. ")",
      value = #data.playersInRange > 0 and ("`" .. table.concat(data.playersInRange, ", "):sub(1, 900) .. "`") or "`-`",
      inline = false,
    }
  end

  local embed = {
    title = "▲  HOSTILE CONTACT // " .. name,
    description = "**`" .. name .. "`** cruzó el perímetro (< **" .. RANGE .. "** bloques)\n\n"
                  .. "**Datos crudos**\n" .. dump(data),
    color = COLOR_STRANGE,
    author = { name = "SENTINEL-01 // BREACH ALERT" },
    fields = fields,
    footer = { text = "SENTINEL-01 • OPSEC: EYES ONLY" },
    timestamp = utcNow(),
  }
  if SHOW_HEADS then embed.thumbnail = { url = headUrl(name) } end

  postMessage({
    content = mention .. "**▲ [ BREACH ]** `" .. name .. "` en el perímetro",
    embeds = { embed },
  })
end

---------------- Estado del clan (online / desconectados) ----------------
-- Un integrante cuenta como ONLINE si cualquiera de estas cosas lo ve:
--   getOnlinePlayers, el radio, getPlayerPos o getPlayer.
-- Los nombres se comparan normalizados (sin mayusculas ni simbolos raros, por si el
-- servidor agrega prefijos). Para evitar parpadeos, tiene que fallar OFFLINE_GRACE
-- escaneos seguidos antes de pasar a desconectado.
local OFFLINE_GRACE = 3
local DEBUG_PRESENCE = true  -- imprime en la compu por que alguien figura desconectado

local function norm(n) return (tostring(n):lower():gsub("[^%w_]", "")) end

local misses, wasOnline = {}, {}

local function getClanStatus(infos)
  local seen, rawList = {}, {}
  local okList, list = pcall(detector.getOnlinePlayers)
  if okList and type(list) == "table" then
    for _, n in pairs(list) do
      if type(n) == "string" then
        seen[norm(n)] = true
        rawList[#rawList + 1] = n
      end
    end
  end
  for _, info in ipairs(infos) do seen[norm(info.name)] = true end

  local online, offline = {}, {}
  for _, n in ipairs(FRIENDLIES) do
    local k = norm(n)
    local isOn = seen[k]
    local posInfo = "-"
    if not isOn then
      local okp, pos = pcall(detector.getPlayerPos, n)
      if okp and type(pos) == "table" and (pos.x or next(pos) ~= nil) then
        isOn = true
      else
        posInfo = okp and "vacio" or "error"
      end
    end
    if not isOn and detector.getPlayer then
      local okg, p = pcall(detector.getPlayer, n)
      if okg and type(p) == "table" and next(p) ~= nil then isOn = true end
    end

    if isOn then
      misses[k] = 0
      wasOnline[k] = true
      online[#online + 1] = n
    else
      misses[k] = (misses[k] or 0) + 1
      if wasOnline[k] and misses[k] < OFFLINE_GRACE then
        online[#online + 1] = n  -- gracia: puede ser un fallo puntual
      else
        if wasOnline[k] and DEBUG_PRESENCE then
          print(string.format("[offline] %s | getPlayerPos=%s | online reportado: %s",
            n, posInfo, #rawList > 0 and table.concat(rawList, ", ") or "(lista vacia)"))
        end
        wasOnline[k] = false
        offline[#offline + 1] = n
      end
    end
  end
  table.sort(online, function(a, b) return a:lower() < b:lower() end)
  table.sort(offline, function(a, b) return a:lower() < b:lower() end)
  return online, offline
end

---------------- Loop principal ----------------
print("Detector iniciado. Radio: " .. RANGE .. " bloques")
print("Amigos: " .. table.concat(FRIENDLIES, ", "))

local prevNear = {}
local lastAlert = {}
local lastSig = ""
local lastEdit = -1000
local HEARTBEAT = 60 -- seg. entre ediciones forzadas (refresca uptime y hora)

while true do
  local ok, players = pcall(detector.getPlayersInRange, RANGE)
  if not ok or type(players) ~= "table" then players = {} end

  local near, infos = {}, {}
  for _, name in ipairs(players) do
    near[name] = true
    infos[#infos + 1] = { name = name, data = collectData(name, false) }

    -- Mencion SOLO si es desconocido y recien entra al radio
    if not isFriendly(name) and not prevNear[name] then
      local now = os.clock()
      if not lastAlert[name] or (now - lastAlert[name]) >= ALERT_COOLDOWN then
        lastAlert[name] = now
        alertStranger(name)
      end
    end
  end
  prevNear = near

  local online, offline = getClanStatus(infos)

  local embed = buildStatus(infos, online, offline)
  local sig = textutils.serialise({ embed.description, embed.color, embed.fields[6], embed.fields[7], embed.fields[8] })
  if sig ~= lastSig or not msgId or (os.clock() - lastEdit) >= HEARTBEAT then
    updateStatus(embed)
    lastSig = sig
    lastEdit = os.clock()
  end

  sleep(SCAN_INTERVAL)
end
