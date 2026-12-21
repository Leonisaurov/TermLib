-- LOVE Native L2 assets: deterministic, original, generated from this file.
--
-- Nothing binary is invented elsewhere: running this script recreates
-- assets/sprites.png, assets/sheet.png, assets/blip.wav and assets/music.wav
-- byte for byte, so the committed files can always be checked against their
-- generator (the L2 CI script does exactly that before compiling).
--
-- usage: lua5.4 compiler/interop/love/make_l2_assets.lua [outdir]

local outdir = (arg and arg[1] or ""):gsub("/+$", "")
if outdir == "" then
  local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
  outdir = here .. "/../examples/love_native2/assets"
end

local function shquote(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
assert(os.execute("mkdir -p " .. shquote(outdir)) == true or true)

--------------------------------------------------------------------- basics --

local function be32(n)
  return string.char(
    math.floor(n / 16777216) % 256, math.floor(n / 65536) % 256,
    math.floor(n / 256) % 256, n % 256)
end

local crc_table = {}
for n = 0, 255 do
  local c = n
  for _ = 1, 8 do
    if c % 2 == 1 then c = 0xEDB88320 ~ math.floor(c / 2) else c = math.floor(c / 2) end
  end
  crc_table[n] = c
end

local function crc32(s)
  local c = 0xFFFFFFFF
  for i = 1, #s do
    c = crc_table[(c ~ s:byte(i)) % 256] ~ math.floor(c / 256)
  end
  return (c ~ 0xFFFFFFFF) % 4294967296
end

local function adler32(s)
  local a, b = 1, 0
  for i = 1, #s do
    a = (a + s:byte(i)) % 65521
    b = (b + a) % 65521
  end
  return b * 65536 + a
end

-- zlib stream with stored deflate blocks: no compression library needed and
-- the output is a plain function of the input (reproducible).
local function zlib(raw)
  local out = { "\120\1" }
  local i = 1
  repeat
    local n = math.min(65535, #raw - i + 1)
    local final = (i + n - 1 >= #raw) and 1 or 0
    out[#out + 1] = string.char(final, n % 256, math.floor(n / 256),
      255 - n % 256, 255 - math.floor(n / 256))
    out[#out + 1] = raw:sub(i, i + n - 1)
    i = i + n
  until i > #raw
  out[#out + 1] = be32(adler32(raw))
  return table.concat(out)
end

local function png_chunk(tag, data)
  return be32(#data) .. tag .. data .. be32(crc32(tag .. data))
end

-- pixels[y][x] = {r,g,b,a} (0..255); rows are top to bottom.
local function write_png(path, w, h, pixel)
  local raw = {}
  for y = 1, h do
    local row = { "\0" } -- filter: none
    for x = 1, w do
      local p = pixel(x - 1, y - 1) or { 0, 0, 0, 0 }
      row[#row + 1] = string.char(p[1] or 0, p[2] or 0, p[3] or 0, p[4] or 255)
    end
    raw[#raw + 1] = table.concat(row)
  end
  local ihdr = be32(w) .. be32(h) .. "\8\6\0\0\0" -- 8-bit RGBA
  local f = assert(io.open(path, "wb"))
  f:write("\137PNG\r\n\26\n", png_chunk("IHDR", ihdr),
    png_chunk("IDAT", zlib(table.concat(raw))), png_chunk("IEND", ""))
  f:close()
end

local function write_wav(path, rate, samples)
  local data = {}
  for _, s in ipairs(samples) do
    local v = math.max(-32768, math.min(32767, math.floor(s * 32767)))
    if v < 0 then v = v + 65536 end
    data[#data + 1] = string.char(v % 256, math.floor(v / 256))
  end
  local pcm = table.concat(data)
  local function chunk(tag, body)
    local n = #body
    return tag .. string.char(n % 256, math.floor(n / 256) % 256,
      math.floor(n / 65536) % 256, math.floor(n / 16777216) % 256) .. body ..
      ((n % 2 == 1) and "\0" or "")
  end
  local fmt = string.char(1, 0, 1, 0, rate % 256, math.floor(rate / 256) % 256,
    math.floor(rate / 65536) % 256, math.floor(rate / 16777216) % 256,
    (rate * 2) % 256, math.floor(rate * 2 / 256) % 256,
    math.floor(rate * 2 / 65536) % 256, math.floor(rate * 2 / 16777216) % 256,
    2, 0, 16, 0)
  local body = "WAVE" .. chunk("fmt ", fmt) .. chunk("data", pcm)
  local f = assert(io.open(path, "wb"))
  f:write("RIFF", string.char(#body % 256, math.floor(#body / 256) % 256,
    math.floor(#body / 65536) % 256, math.floor(#body / 16777216) % 256), body)
  f:close()
end

--------------------------------------------------------------------- images --

-- The player ship: a 32x32 triangle with a cockpit and an engine glow.
write_png(outdir .. "/sprites.png", 32, 32, function(x, y)
  local cx = 16
  local half = math.max(0, (y - 4) * 0.55)
  if y >= 4 and y <= 27 and math.abs(x + 0.5 - cx) <= half then
    local edge = math.abs(x + 0.5 - cx) > half - 2
    if edge then return { 60, 200, 255, 255 } end
    if y > 20 and y < 26 and math.abs(x + 0.5 - cx) < 4 then return { 255, 210, 80, 255 } end
    return { 30, 120, 200, 255 }
  end
  if y > 27 and math.abs(x + 0.5 - cx) < 3 then return { 255, 140, 40, 200 } end
  return { 0, 0, 0, 0 }
end)

-- A 4-frame 16x16 animation (a pulsing star), laid out horizontally.
write_png(outdir .. "/sheet.png", 64, 16, function(x, y)
  local frame = math.floor(x / 16)
  local fx, fy = x % 16, y % 16
  local dx, dy = fx + 0.5 - 8, fy + 0.5 - 8
  local r = math.sqrt(dx * dx + dy * dy)
  local radius = 3 + frame * 1.5
  if r <= radius then
    local t = math.max(0, 1 - r / radius)
    return { 255, math.floor(180 + 75 * t), math.floor(60 * t), 255 }
  end
  return { 0, 0, 0, 0 }
end)

---------------------------------------------------------------------- audio --

local RATE = 22050

-- A short laser blip: a falling square-ish tone with an exponential envelope.
local blip = {}
for i = 1, math.floor(RATE * 0.12) do
  local t = i / RATE
  local f = 880 - 4000 * t
  local env = math.exp(-t * 24)
  blip[i] = 0.35 * env * math.sin(2 * math.pi * f * t)
end
write_wav(outdir .. "/blip.wav", RATE, blip)

-- A four-second loop: a slow pad (two detuned sines) and a pulse.
local music = {}
for i = 1, RATE * 4 do
  local t = i / RATE
  local pad = 0.5 * math.sin(2 * math.pi * 110 * t) + 0.35 * math.sin(2 * math.pi * 165 * t)
  local step = math.floor(t * 2) % 4
  local pulse = 0
  if (t * 2) % 1 < 0.08 then
    pulse = 0.3 * math.sin(2 * math.pi * (220 + step * 55) * t)
  end
  local fade = math.min(1, t / 0.1, (4 - t) / 0.1)
  music[i] = (pad * 0.35 + pulse) * fade * 0.5
end
write_wav(outdir .. "/music.wav", RATE, music)

print("assets written to " .. outdir)
