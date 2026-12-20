-- detector.lua
-- CC: Tweaked + Advanced Peripherals (Player Detector) -> Webhook de Discord
-- Mantiene un embed de estado que se edita solo + alerta con mencion para desconocidos

---------------- CONFIG ----------------
local WEBHOOK_URL    = "https://canary.discord.com/api/webhooks/1584022693588770936/oUD15mMeJfG03yhp90gtemI213zv7Mnh19t43vaCQORLbZ09RQBj0MJAxFb5bOSLhqy0"
local BOT_NAME       = "coquetaaaa"
local RANGE          = 10000   -- radio (bloques) de la base
local SCAN_INTERVAL  = 5      -- segundos entre escaneos / actualizaciones
local ALERT_MENTION  = "@here" -- mencion para desconocidos ("" para desactivar)
local ALERT_COOLDOWN = 60     -- seg. minimos entre menciones al mismo desconocido
local STATUS_FILE    = "status_msg.txt" -- aca se guarda el ID del mensaje de estado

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

local COLOR_FRIEND  = 5763719   -- verde
local COLOR_STRANGE = 15548997  -- rojo
local COLOR_EMPTY   = 9807270   -- gris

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
  local _, err = request("POST", WEBHOOK_URL, textutils.serializeJSON(payload))
  if err then printError("Error webhook: " .. err) end
end

---------------- Datos ----------------
local function shortDim(d)
  return (tostring(d):gsub("^[^:]*:", ""))
end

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
  if #s > 3800 then s = s:sub(1, 3800) .. "\n... (recortado)" end
  return "```lua\n" .. s .. "\n```"
end

-- Texto resumido de un jugador (posicion, dimension, vida, gamemode)
local function summary(data)
  local p, pos = data.player or {}, data.pos or {}
  local lines = {}
  local x, y, z = pos.x or p.x, pos.y or p.y, pos.z or p.z
  if x and y and z then lines[#lines + 1] = string.format("Pos: %d, %d, %d", x, y, z) end
  local dim = pos.dimension or p.dimension
  if dim then lines[#lines + 1] = "Dim: " .. shortDim(dim) end
  if p.health then lines[#lines + 1] = string.format("Vida: %.1f / %.1f", p.health, p.maxHealth or 20) end
  if p.gameMode then lines[#lines + 1] = "Modo: " .. tostring(p.gameMode) end
  if #lines == 0 then return "sin datos" end
  return table.concat(lines, "\n")
end

---------------- Embed de estado ----------------
local USE_ANSI_COLORS = true  -- si Discord muestra caracteres raros o falla el envio, ponelo en false
local ESC = string.char(27)

local function col(code, text)
  if not USE_ANSI_COLORS then return text end
  return ESC .. "[" .. code .. "m" .. text .. ESC .. "[0m"
end

local function row(label, value)
  return label .. " " .. string.rep(".", math.max(2, 12 - #label)) .. " " .. value
end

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

local function threatLevel(strangers, total)
  if strangers >= 2 then return "CRITICAL", COLOR_STRANGE, "1;31"
  elseif strangers == 1 then return "ELEVATED", 15105570, "33"
  elseif total > 0 then return "SECURE", COLOR_FRIEND, "32"
  else return "CLEAR", COLOR_EMPTY, "36" end
end

-- Una fila de la tabla de contactos (sin coordenadas)
local MAX_ROWS = 20
local function contactRow(info)
  local friend = isFriendly(info.name)
  local p, pos = info.data.player or {}, info.data.pos or {}
  local dim = pos.dimension or p.dimension
  dim = dim and shortDim(dim) or "?"
  local hp = p.health and string.format("%.0f/%.0f", p.health, p.maxHealth or 20) or "-"

  local line = string.format("%-9s %-16s %-16s %s",
    friend and "[ALLY]" or "[HOSTILE]", info.name:sub(1, 16), dim:sub(1, 16), hp)
  if not friend then line = line .. "  " .. trackId(info.name) end
  return col(friend and "32" or "31", line)
end

local function buildStatus(infos, online)
  local strangers = 0
  for _, info in ipairs(infos) do
    if not isFriendly(info.name) then strangers = strangers + 1 end
  end
  local level, color, code = threatLevel(strangers, #infos)

  local lines = {
    "```ansi",
    col("36", "SENTINEL NODE // PERIMETER WATCH"),
    "",
    row("THREAT", col(code, level)),
    row("CONTACTS", #infos .. "  (hostile: " .. strangers .. ")"),
    row("RADIUS", RANGE .. " blocks"),
    "",
  }

  if #infos == 0 then
    lines[#lines + 1] = col("36", "no contacts in sector")
  else
    lines[#lines + 1] = col("36", string.format("%-9s %-16s %-16s %s", "TAG", "NAME", "DIM", "HP"))
    for i, info in ipairs(infos) do
      if i > MAX_ROWS then
        lines[#lines + 1] = "+" .. (#infos - MAX_ROWS) .. " more contacts not shown"
        break
      end
      lines[#lines + 1] = contactRow(info)
    end
  end
  lines[#lines + 1] = "```"

  -- Red: quien esta online
  local net = {}
  for _, n in ipairs(online) do
    net[#net + 1] = (isFriendly(n) and "[ALLY] " or "[UNK]  ") .. n
  end
  local onlineTxt = #net > 0 and table.concat(net, "\n") or "none"
  if #onlineTxt > 900 then onlineTxt = onlineTxt:sub(1, 900) .. "\n..." end

  return {
    title = "[ PERIMETER STATUS ]",
    description = table.concat(lines, "\n"),
    color = color,
    fields = {{
      name = "NETWORK // ONLINE (" .. #online .. ")",
      value = "```\n" .. onlineTxt .. "\n```",
      inline = false,
    }},
    author = { name = "SENTINEL-01" },
    footer = {
      text = "UPTIME " .. fmtUptime() .. " // SWEEP " .. textutils.formatTime(os.time(), true)
             .. " // OPSEC: EYES ONLY",
    },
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
  embed.timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ")

  if msgId then
    local body = textutils.serializeJSON({ embeds = { embed } })
    local text, err, code = request("PATCH", WEBHOOK_URL .. "/messages/" .. msgId, body)
    if text then return end
    if code == 404 then
      msgId = nil -- lo borraron: creamos uno nuevo
    else
      printError("Error editando estado: " .. tostring(err) .. " (" .. tostring(code) .. ")")
      return
    end
  end

  createStatus(textutils.serializeJSON({ username = BOT_NAME, embeds = { embed } }))
end

---------------- Alerta de desconocido ----------------
local function alertStranger(name)
  local data = collectData(name, true)
  local mention = ALERT_MENTION ~= "" and (ALERT_MENTION .. " ") or ""
  postMessage({
    content = mention .. "**[ BREACH ]** `" .. name .. "` cruzo el perimetro (< " .. RANGE .. " bloques)",
    embeds = {{
      title = "[ HOSTILE CONTACT ] " .. name,
      color = COLOR_STRANGE,
      description = dump(data),
      timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ"),
    }},
  })
end

---------------- Roster (quien esta online) ----------------
-- getOnlinePlayers puede no listar a los que estan lejos, asi que llevamos una lista
-- de nombres conocidos (equipo + todos los que vimos alguna vez) y verificamos a cada
-- uno con getPlayerPos: si devuelve posicion, esta online.
-- Se compara sin mayusculas, y se prefiere el nombre tal cual lo informa el servidor.
local ROSTER_FILE = "roster.txt"
local roster, rosterDirty = {}, false   -- [minuscula] = nombre

local function addToRoster(name)
  local k = name:lower()
  if roster[k] ~= name then
    roster[k] = name
    rosterDirty = true
  end
end

for _, n in ipairs(FRIENDLIES) do roster[n:lower()] = n end
if fs.exists(ROSTER_FILE) then
  local f = fs.open(ROSTER_FILE, "r")
  local saved = textutils.unserialise(f.readAll() or "")
  f.close()
  if type(saved) == "table" then
    for _, n in ipairs(saved) do
      if not roster[n:lower()] then roster[n:lower()] = n end
    end
  end
end

local function saveRoster()
  local list = {}
  for _, n in pairs(roster) do list[#list + 1] = n end
  table.sort(list)
  local f = fs.open(ROSTER_FILE, "w")
  f.write(textutils.serialise(list))
  f.close()
  rosterDirty = false
end

local function getOnlineList(infos)
  local online, marked = {}, {}
  local function mark(n)
    local k = n:lower()
    if not marked[k] then
      marked[k] = true
      online[#online + 1] = n
    end
  end

  -- 1) lo que informe getOnlinePlayers (nombres reales)
  local ok, list = pcall(detector.getOnlinePlayers)
  if ok and type(list) == "table" then
    for _, n in ipairs(list) do addToRoster(n); mark(n) end
  end
  -- 2) los que estan en el radio ahora
  for _, info in ipairs(infos) do addToRoster(info.name); mark(info.name) end
  -- 3) el resto del roster: online si getPlayerPos devuelve posicion
  for k, n in pairs(roster) do
    if not marked[k] then
      local okp, pos = pcall(detector.getPlayerPos, n)
      if okp and type(pos) == "table" and pos.x then mark(n) end
    end
  end

  if rosterDirty then saveRoster() end
  table.sort(online, function(a, b) return a:lower() < b:lower() end)
  return online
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

  local online = getOnlineList(infos)

  local embed = buildStatus(infos, online)
  local sig = textutils.serialise({ embed.description, embed.color, embed.fields })
  if sig ~= lastSig or not msgId or (os.clock() - lastEdit) >= HEARTBEAT then
    updateStatus(embed)
    lastSig = sig
    lastEdit = os.clock()
  end

  sleep(SCAN_INTERVAL)
end
