-- hanami: pixel cherry blossoms with physics, a visualizer for cliamp
--  * petals and blossoms drift down at an angle, tumble, land and settle into soft drifts;
--  * the crest of the drifts glows with the spectrum (bass on the left, treble on the right);
--  * on a beat the drifts jump, a handful of petals is torn from the sky and a gust blows;
--  * drawn with Unicode 16 octants: 2x4 solid pixels per cell.
-- https://github.com/niteover/cliamp-plugin-hanami  (MIT)
local p = plugin.register({
  name = "hanami",
  type = "visualizer",
  version = "1.0.0",
  description = "Pixel cherry blossoms with physics: petals pile up in drifts, beats make them jump",
})

---------------------------------------------------------------- palette
local function hex(h)
  if type(h) ~= "string" then return nil end
  h = h:gsub("^#", "")
  if not h:match("^%x%x%x%x%x%x$") then return nil end
  return { tonumber(h:sub(1, 2), 16), tonumber(h:sub(3, 4), 16), tonumber(h:sub(5, 6), 16) }
end
local FAR   = hex("#c45c90")  -- distant petals
local MID   = hex("#ec74a6")  -- middle petals
local NEAR  = hex("#ff9fc2")  -- near petals
local FLASH = hex("#ff4d6d")  -- petals torn loose by a beat, glowing crest
local PILE  = hex("#e0435f")  -- tint of fallen petals, blossom centres
local GLYPHS = "octant"       -- "octant" (2x4 pixels per cell) or "quadrant" (2x2, wider font support)

-- optional overrides from config.toml:
--   [plugins.hanami]
--   far = "#c45c90"   mid = "#ec74a6"   near = "#ff9fc2"   flash = "#ff4d6d"   pile = "#e0435f"
--   glyphs = "quadrant"
local function readConfig()
  local function get(k)
    local ok, v = pcall(function() return p:config(k) end)
    if ok then return v end
  end
  FAR   = hex(get("far"))   or FAR
  MID   = hex(get("mid"))   or MID
  NEAR  = hex(get("near"))  or NEAR
  FLASH = hex(get("flash")) or FLASH
  PILE  = hex(get("pile"))  or PILE
  if get("glyphs") == "quadrant" then GLYPHS = "quadrant" end
end

local function lerp(a, b, t)
  return { a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t }
end
local function shade(c, k) return { c[1] * k, c[2] * k, c[3] * k } end

-- colours are quantised to steps of 8; the escape strings are built from ready-made
-- number strings, since number-to-string conversion is slow in cliamp's Lua VM
local NUM = {}
for q = 0, 31 do NUM[q] = tostring(q * 8) end
local escCache = {}
local function q8(v)
  if v < 0 then return 0 elseif v > 255 then return 31 end
  return (v - v % 8) / 8
end
local function esc(c)
  local r, g, b = q8(c[1]), q8(c[2]), q8(c[3])
  local key = r * 1024 + g * 32 + b
  local e = escCache[key]
  if not e then
    e = "\27[38;2;" .. NUM[r] .. ";" .. NUM[g] .. ";" .. NUM[b] .. "m"
    escCache[key] = e
  end
  return e, key
end
local RESET = "\27[0m"
local SPACES = {}
local function spaces(k)
  local sp = SPACES[k]
  if not sp then sp = string.rep(" ", k); SPACES[k] = sp end
  return sp
end

---------------------------------------------------------------- pixels
-- octants: 2x4 solid pixels per cell (almost square pixels).
-- positions 1 2 / 3 4 / 5 6 / 7 8 -> bit 2^(position-1); table generated from the Unicode 16 database
local BIT = { [0] = { [0] = 1, 2 }, { [0] = 4, 8 }, { [0] = 16, 32 }, { [0] = 64, 128 } }
local OCT = {
  [0] = " ",
  [1] = "𜺨",
  [2] = "𜺫",
  [3] = "🮂",
  [4] = "𜴀",
  [5] = "▘",
  [6] = "𜴁",
  [7] = "𜴂",
  [8] = "𜴃",
  [9] = "𜴄",
  [10] = "▝",
  [11] = "𜴅",
  [12] = "𜴆",
  [13] = "𜴇",
  [14] = "𜴈",
  [15] = "▀",
  [16] = "𜴉",
  [17] = "𜴊",
  [18] = "𜴋",
  [19] = "𜴌",
  [20] = "🯦",
  [21] = "𜴍",
  [22] = "𜴎",
  [23] = "𜴏",
  [24] = "𜴐",
  [25] = "𜴑",
  [26] = "𜴒",
  [27] = "𜴓",
  [28] = "𜴔",
  [29] = "𜴕",
  [30] = "𜴖",
  [31] = "𜴗",
  [32] = "𜴘",
  [33] = "𜴙",
  [34] = "𜴚",
  [35] = "𜴛",
  [36] = "𜴜",
  [37] = "𜴝",
  [38] = "𜴞",
  [39] = "𜴟",
  [40] = "🯧",
  [41] = "𜴠",
  [42] = "𜴡",
  [43] = "𜴢",
  [44] = "𜴣",
  [45] = "𜴤",
  [46] = "𜴥",
  [47] = "𜴦",
  [48] = "𜴧",
  [49] = "𜴨",
  [50] = "𜴩",
  [51] = "𜴪",
  [52] = "𜴫",
  [53] = "𜴬",
  [54] = "𜴭",
  [55] = "𜴮",
  [56] = "𜴯",
  [57] = "𜴰",
  [58] = "𜴱",
  [59] = "𜴲",
  [60] = "𜴳",
  [61] = "𜴴",
  [62] = "𜴵",
  [63] = "🮅",
  [64] = "𜺣",
  [65] = "𜴶",
  [66] = "𜴷",
  [67] = "𜴸",
  [68] = "𜴹",
  [69] = "𜴺",
  [70] = "𜴻",
  [71] = "𜴼",
  [72] = "𜴽",
  [73] = "𜴾",
  [74] = "𜴿",
  [75] = "𜵀",
  [76] = "𜵁",
  [77] = "𜵂",
  [78] = "𜵃",
  [79] = "𜵄",
  [80] = "▖",
  [81] = "𜵅",
  [82] = "𜵆",
  [83] = "𜵇",
  [84] = "𜵈",
  [85] = "▌",
  [86] = "𜵉",
  [87] = "𜵊",
  [88] = "𜵋",
  [89] = "𜵌",
  [90] = "▞",
  [91] = "𜵍",
  [92] = "𜵎",
  [93] = "𜵏",
  [94] = "𜵐",
  [95] = "▛",
  [96] = "𜵑",
  [97] = "𜵒",
  [98] = "𜵓",
  [99] = "𜵔",
  [100] = "𜵕",
  [101] = "𜵖",
  [102] = "𜵗",
  [103] = "𜵘",
  [104] = "𜵙",
  [105] = "𜵚",
  [106] = "𜵛",
  [107] = "𜵜",
  [108] = "𜵝",
  [109] = "𜵞",
  [110] = "𜵟",
  [111] = "𜵠",
  [112] = "𜵡",
  [113] = "𜵢",
  [114] = "𜵣",
  [115] = "𜵤",
  [116] = "𜵥",
  [117] = "𜵦",
  [118] = "𜵧",
  [119] = "𜵨",
  [120] = "𜵩",
  [121] = "𜵪",
  [122] = "𜵫",
  [123] = "𜵬",
  [124] = "𜵭",
  [125] = "𜵮",
  [126] = "𜵯",
  [127] = "𜵰",
  [128] = "𜺠",
  [129] = "𜵱",
  [130] = "𜵲",
  [131] = "𜵳",
  [132] = "𜵴",
  [133] = "𜵵",
  [134] = "𜵶",
  [135] = "𜵷",
  [136] = "𜵸",
  [137] = "𜵹",
  [138] = "𜵺",
  [139] = "𜵻",
  [140] = "𜵼",
  [141] = "𜵽",
  [142] = "𜵾",
  [143] = "𜵿",
  [144] = "𜶀",
  [145] = "𜶁",
  [146] = "𜶂",
  [147] = "𜶃",
  [148] = "𜶄",
  [149] = "𜶅",
  [150] = "𜶆",
  [151] = "𜶇",
  [152] = "𜶈",
  [153] = "𜶉",
  [154] = "𜶊",
  [155] = "𜶋",
  [156] = "𜶌",
  [157] = "𜶍",
  [158] = "𜶎",
  [159] = "𜶏",
  [160] = "▗",
  [161] = "𜶐",
  [162] = "𜶑",
  [163] = "𜶒",
  [164] = "𜶓",
  [165] = "▚",
  [166] = "𜶔",
  [167] = "𜶕",
  [168] = "𜶖",
  [169] = "𜶗",
  [170] = "▐",
  [171] = "𜶘",
  [172] = "𜶙",
  [173] = "𜶚",
  [174] = "𜶛",
  [175] = "▜",
  [176] = "𜶜",
  [177] = "𜶝",
  [178] = "𜶞",
  [179] = "𜶟",
  [180] = "𜶠",
  [181] = "𜶡",
  [182] = "𜶢",
  [183] = "𜶣",
  [184] = "𜶤",
  [185] = "𜶥",
  [186] = "𜶦",
  [187] = "𜶧",
  [188] = "𜶨",
  [189] = "𜶩",
  [190] = "𜶪",
  [191] = "𜶫",
  [192] = "▂",
  [193] = "𜶬",
  [194] = "𜶭",
  [195] = "𜶮",
  [196] = "𜶯",
  [197] = "𜶰",
  [198] = "𜶱",
  [199] = "𜶲",
  [200] = "𜶳",
  [201] = "𜶴",
  [202] = "𜶵",
  [203] = "𜶶",
  [204] = "𜶷",
  [205] = "𜶸",
  [206] = "𜶹",
  [207] = "𜶺",
  [208] = "𜶻",
  [209] = "𜶼",
  [210] = "𜶽",
  [211] = "𜶾",
  [212] = "𜶿",
  [213] = "𜷀",
  [214] = "𜷁",
  [215] = "𜷂",
  [216] = "𜷃",
  [217] = "𜷄",
  [218] = "𜷅",
  [219] = "𜷆",
  [220] = "𜷇",
  [221] = "𜷈",
  [222] = "𜷉",
  [223] = "𜷊",
  [224] = "𜷋",
  [225] = "𜷌",
  [226] = "𜷍",
  [227] = "𜷎",
  [228] = "𜷏",
  [229] = "𜷐",
  [230] = "𜷑",
  [231] = "𜷒",
  [232] = "𜷓",
  [233] = "𜷔",
  [234] = "𜷕",
  [235] = "𜷖",
  [236] = "𜷗",
  [237] = "𜷘",
  [238] = "𜷙",
  [239] = "𜷚",
  [240] = "▄",
  [241] = "𜷛",
  [242] = "𜷜",
  [243] = "𜷝",
  [244] = "𜷞",
  [245] = "▙",
  [246] = "𜷟",
  [247] = "𜷠",
  [248] = "𜷡",
  [249] = "𜷢",
  [250] = "▟",
  [251] = "𜷣",
  [252] = "▆",
  [253] = "𜷤",
  [254] = "𜷥",
  [255] = "█",
}

-- quadrant fallback: each 2x2 group of octant pixels becomes one quadrant pixel
local QUADCH = { [0] = " ", "▘", "▝", "▀", "▖", "▌", "▞", "▛", "▗", "▚", "▐", "▜", "▄", "▙", "▟", "█" }
local QUAD = {}
for v = 0, 255 do
  local function has(b) return v % (b * 2) >= b end
  local q = 0
  if has(1) or has(4) then q = q + 1 end     -- top left
  if has(2) or has(8) then q = q + 2 end     -- top right
  if has(16) or has(64) then q = q + 4 end   -- bottom left
  if has(32) or has(128) then q = q + 8 end  -- bottom right
  QUAD[v] = QUADCH[q]
end

---------------------------------------------------------------- shapes
-- shapes as strings: X = petal, O = red blossom centre
local function shape(rows)
  local out = {}
  for r, line in ipairs(rows) do
    for c = 1, #line do
      local ch = line:sub(c, c)
      if ch == "X" then out[#out + 1] = { r - 1, c - 1 }
      elseif ch == "O" then out[#out + 1] = { r - 1, c - 1, true } end
    end
  end
  return out
end

-- tumble phases: flat, tilted one way, tilted the other way, edge-on
local SHAPES = {
  big = {
    shape({ ".XX.", "XXXX", "XXXX", ".X.X" }),     -- petal with a notch at the tip
    shape({ "XX..", "XXX.", ".XXX", "..XX" }),
    shape({ "..XX", ".XXX", "XXX.", "XX.." }),
    shape({ ".XXX.", "XXXXX" }),                   -- edge-on
  },
  mid = {
    shape({ ".X.", "XXX", "XX." }),
    shape({ "XX.", "XXX", ".XX" }),
    shape({ ".XX", "XXX", "XX." }),
    shape({ "XXXX" }),
  },
  small = {
    shape({ "XX", "X." }),
    shape({ "XX" }),
    shape({ ".X", "XX" }),
  },
  bloom = {
    shape({ "..X..", ".XXX.", "XXOXX", ".XXX.", ".X.X." }),
    shape({ ".X.X.", "XXXXX", ".XOX.", "XXXXX", "..X.." }),
  },
}
local MASS = { big = 5, mid = 3, small = 2, bloom = 8 } -- how many pixels a landed petal adds to the drift

---------------------------------------------------------------- state
local petals, W, H = {}, 0, 0
local S, VS, HS = 1, 1, 1 -- petal density factor, fall speed, wind: scaled to the window
local wind, prevBands, fluxAvg, cooldown = 0, nil, 0, 0
local pile, pcol, total = {}, {}, 0   -- drift height per pixel column, layer colours, total pixels
local drifts = {}                      -- spots the wind carries petals to: drifts grow there
local bits, color, prio, touched, nTouched = {}, {}, {}, {}, 0 -- per-cell pixels, colour, priority
local seedLoose, seedDrift = 0, 0      -- starting drift pixels still to drop (spread over frames)

local function newPetal(x, y, kind)
  local r = math.random()
  local size = r < 0.3 and "big" or (r < 0.8 and "mid" or "small")
  if math.random(15) == 1 then size = "bloom" end
  local depth = (size == "big" or size == "bloom") and 1 or (size == "mid" and 0.6 or 0.3)
  local term = 0.10 + depth * 0.18 + math.random() * 0.08
  return {
    size = size, depth = depth, term = term,
    x = x or math.random() * W,
    y = y or (-3 - math.random() * 6),
    vx = (math.random() - 0.5) * 0.15,
    vy = term,
    phase = math.random() * 6.283,
    spin = 0.012 + math.random() * 0.02,
    flash = 0,
    slot = math.random(0, 7),
    kind = kind or "steady", -- steady: the constant fall; extra: beat bursts, not counted in the budget
  }
end

---------------------------------------------------------------- drifts (sandpile physics)
-- the world wraps around horizontally, like the petals do
local function wrap(x) return x % W end

-- drop a pixel: it rolls down the slope. Slopes are at most "1 down per 3 across"
-- (terminal pixels are tall, this keeps the hills gentle); tops get randomly rounded.
local function lowerNear(x, dir, hx)
  for k = 1, 2 do
    if pile[wrap(x + dir * k)] < hx - 1 then return true end
  end
  return pile[wrap(x + dir)] < hx and math.random() < 0.3
end

local function addDot(x, c)
  x = wrap(math.floor(x))
  for _ = 1, 120 do
    local hx = pile[x]
    local canL = lowerNear(x, -1, hx)
    local canR = lowerNear(x, 1, hx)
    if canL and canR then
      x = wrap(x + ((math.random() < 0.5) and -1 or 1))
    elseif canL then x = wrap(x - 1)
    elseif canR then x = wrap(x + 1)
    else break end
  end
  if pile[x] >= H then return end
  pcol[x][pile[x]] = c
  pile[x] = pile[x] + 1
  total = total + 1
end

-- remove the top pixel; neighbours that become too steep slide into the gap
local function takeTop(x, depth)
  x = wrap(x)
  if pile[x] == 0 then return nil end
  pile[x] = pile[x] - 1
  total = total - 1
  local c = pcol[x][pile[x]]
  pcol[x][pile[x]] = nil
  if (depth or 0) < 6 then
    for side = -1, 1, 2 do
      local n = wrap(x + side)
      if pile[n] > pile[x] + 1 then
        local cc = takeTop(n, (depth or 0) + 1)
        if cc then addDot(x, cc) end
      end
    end
  end
  return c
end

local function resize(rows, cols)
  if cols * 2 == W and rows * 4 == H then return end
  W, H = cols * 2, rows * 4
  VS = math.max(0.35, H / 55)
  HS = math.max(1, W / 200)
  petals, pile, pcol, total = {}, {}, {}, 0
  bits, color, prio, touched, nTouched = {}, {}, {}, {}, 0
  for x = 0, W - 1 do pile[x] = 0; pcol[x] = {} end
  drifts = {}
  local nd = math.max(4, math.floor(W / 26))
  for i = 1, nd do
    drifts[i] = { x = (i - 1 + math.random() * 0.6) * W / nd, w = 4 + math.random() * 8 }
  end
  -- the scene does not start on bare ground: small drifts already lie at the drift spots
  -- (dropped a few hundred per frame, so a big window does not blow the frame budget)
  local seed = math.floor(W * H * 0.02)
  for _, d in ipairs(drifts) do d.seedw = 0.2 + math.random() * 1.6 end
  seedLoose, seedDrift = math.floor(seed * 0.35), math.floor(seed * 0.65)
  local n = math.floor(rows * cols / 75 / (S * S) * 1.1 * math.min(1, rows / 25)) + 4
  for i = 1, n do petals[i] = newPetal(nil, math.random() * H * 0.8) end
end

local SEED_PER_FRAME = 150
local function seedStep()
  local budget = SEED_PER_FRAME
  while seedLoose > 0 and budget > 0 do
    local base = ({ FAR, MID, NEAR })[math.random(3)]
    addDot(math.random(0, W - 1), shade(lerp(base, PILE, 0.45), 0.88 + math.random() * 0.12))
    seedLoose = seedLoose - 1; budget = budget - 1
  end
  if seedDrift > 0 and budget > 0 then
    local wsum = 0
    for _, d in ipairs(drifts) do wsum = wsum + d.seedw end
    while seedDrift > 0 and budget > 0 do
      local r, d = math.random() * wsum, drifts[1]
      for _, dd in ipairs(drifts) do
        r = r - dd.seedw
        if r <= 0 then d = dd; break end
      end
      local base = ({ FAR, MID, NEAR })[math.random(3)]
      addDot(d.x + (math.random() + math.random() - 1) * d.w * 1.5, shade(lerp(base, PILE, 0.45), 0.88 + math.random() * 0.12))
      seedDrift = seedDrift - 1; budget = budget - 1
    end
  end
end

function p:init(rows, cols)
  readConfig()
  S = 1
  math.randomseed(os and os.time and os.time() or 7)
  W, H, wind, prevBands, fluxAvg, cooldown = 0, 0, 0, nil, 0, 0
  resize(rows, cols)
end

local function bandAt(bands, x)
  local n = #bands
  local f = x / math.max(1, W - 1) * (n - 1) + 1
  local i = math.floor(f)
  local t = f - i
  local a, b = bands[i] or 0, bands[i + 1] or bands[i] or 0
  t = (1 - math.cos(t * math.pi)) / 2
  return a + (b - a) * t
end

---------------------------------------------------------------- frame
-- frame budget guard: cliamp drops frames that take over 50 ms. If a frame gets slow
-- (a huge terminal), thin out the petals and the drifts until it fits again.
local BUDGET_HI, BUDGET_LO = 0.025, 0.012
local function adapt(dt)
  if dt > BUDGET_HI then S = math.min(6, S * 1.08)
  elseif dt < BUDGET_LO and S > 1 then S = math.max(1, S / 1.02) end
end

local renderFrame
function p:render(bands, frame, rows, cols)
  local t0 = os.clock()
  local out = renderFrame(bands, frame, rows, cols)
  adapt(os.clock() - t0)
  return out
end

renderFrame = function(bands, frame, rows, cols)
  if rows < 2 or cols < 4 then return "" end
  resize(rows, cols)
  if seedLoose > 0 or seedDrift > 0 then seedStep() end

  -- loudness and beat detection
  local nb = #bands
  for i = 1, nb do
    local b = bands[i]
    if b ~= b or b == nil then b = 0 end            -- NaN
    bands[i] = math.max(0, math.min(1, b))
  end
  local energy, flux = 0, 0
  for i = 1, nb do
    energy = energy + bands[i]
    if prevBands then
      local d = bands[i] - (prevBands[i] or 0)
      if d > 0 then flux = flux + d end
    end
  end
  energy = energy / math.max(1, nb)
  prevBands = {}
  for i = 1, nb do prevBands[i] = bands[i] end
  if flux > 2 then flux = 2 end
  fluxAvg = fluxAvg * 0.9 + flux * 0.1
  cooldown = cooldown - 1
  local beat = cooldown <= 0 and flux > fluxAvg * 1.5 + 0.05
  if beat then cooldown = 10 end

  -- wind
  local breeze = 0.10 + math.sin(frame * 0.003) * 0.06
  if beat then wind = wind + 0.18 + flux * 0.2 end
  wind = wind * 0.92
  if wind > 0.5 then wind = 0.5 end
  local push = breeze + wind

  if beat then
    -- drifts jump: petals fly off the crests, more where that frequency is loud
    local small = math.min(1, rows / 25) -- calmer in a short window
    local tries = math.min(40, math.floor(W * 0.12 * small))
    for _ = 1, tries do
      local x = math.random(0, W - 1)
      local b = bandAt(bands, x)
      if pile[x] > 0 and math.random() < b + 0.15 then
        local c = takeTop(x)
        if c then
          local pt = newPetal(x, H - pile[x] - 2, "extra")
          pt.size = "small"; pt.depth = 0.3
          pt.vy = -(0.4 + b * 1.1 + math.random() * 0.3)
          pt.vx = (math.random() - 0.3) * 0.8
          pt.flash = 0.5 + b * 0.5
          petals[#petals + 1] = pt
        end
      end
    end
    -- and a handful is torn from the sky
    local bx, by = math.random() * W, math.random() * H * 0.3
    for _ = 1, math.max(1, math.floor((2 + flux * 4) * small)) do
      local pt = newPetal(bx + (math.random() - 0.5) * 24, by + (math.random() - 0.5) * 8, "extra")
      pt.vx = 0.3 + math.random() * 0.6
      pt.flash = 1
      petals[#petals + 1] = pt
    end
  end

  for _, d in ipairs(drifts) do d.x = (d.x + push * 0.02 * HS) % W end

  -- strong wind blows the crests downwind, like drifting snow
  if push > 0.4 then
    for _ = 1, math.floor(W * (push - 0.4) * 0.12) do
      local x = math.random(0, W - 1)
      if pile[x] > pile[wrap(x + 1)] then
        local c = takeTop(x)
        if c then addDot(x + 1 + math.floor(push * 3), c) end
      end
    end
  end

  -- the drifts must not bury the screen: cap the volume and let it slowly "melt"
  local cap = W * H * 0.05 / S
  local melt = (total > cap) and math.ceil((total - cap) / 30) or ((math.random() < 0.15) and 1 or 0)
  -- crests melt first, the thin carpet on the ground lasts longer
  for _ = 1, melt do
    local done = false
    for _ = 1, 8 do
      local x = math.random(0, W - 1)
      local hx = pile[x]
      if hx >= 3 and hx >= pile[wrap(x - 1)] and hx >= pile[wrap(x + 1)] then
        takeTop(x); done = true; break
      end
    end
    if not done and math.random() < 0.2 then
      local x = math.random(0, W - 1)
      if pile[x] > 0 then takeTop(x) end
    end
  end

  -- the constant fall: louder = denser
  local target = math.floor(rows * cols / 75 / (S * S) * 1.1 * math.min(1, rows / 25) * (0.7 + energy * 1.2)) + 4
  if target > 500 then target = 500 end
  local steady = 0
  for _, pt in ipairs(petals) do if pt.kind == "steady" then steady = steady + 1 end end
  while steady < target do petals[#petals + 1] = newPetal(); steady = steady + 1 end
  local excess = steady - target

  -- drawing
  -- cell tables are reused between frames (fresh tables every frame keep the GC busy);
  -- only the cells touched last frame get cleared
  for i = 1, nTouched do
    local ci = touched[i]
    bits[ci] = nil; color[ci] = nil; prio[ci] = nil
  end
  touched, nTouched = {}, 0  -- a fresh list: some Lua VMs miscount a list emptied with nils
  -- x, y are integers here
  local function dot(x, y, c, pr)
    if x < 0 or x >= W or y < 0 or y >= H then return end
    local ym, xm = y % 4, x % 2
    local ci = (y - ym) / 4 * cols + (x - xm) / 2
    local b = BIT[ym][xm]
    local cur = bits[ci]
    if not cur then cur = 0; nTouched = nTouched + 1; touched[nTouched] = ci end
    if cur % (b * 2) < b then bits[ci] = cur + b end
    if (prio[ci] or -1) < pr then prio[ci] = pr; color[ci] = c end
  end

  -- petals: motion and landing
  local alive = {}
  local speed = 0.6 + energy * 0.9
  for _, pt in ipairs(petals) do
    -- gravity: accelerate to terminal velocity (petals thrown up slow down first)
    local term = pt.term * speed
    if pt.vy < term then pt.vy = math.min(term, pt.vy + 0.06) else pt.vy = term end
    pt.vx = pt.vx * 0.97
    if pt.y > H * 0.6 and #drifts > 0 then
      -- steer towards the nearest drift spot; drifts move slowly, so re-check every 8 frames
      if not pt.steer or (frame + pt.slot) % 8 == 0 then
        local bd = 1e9
        for _, d in ipairs(drifts) do
          local dd = (d.x - pt.x + W * 1.5) % W - W / 2
          if (dd < 0 and -dd or dd) < (bd < 0 and -bd or bd) then bd = dd end
        end
        pt.steer = (bd > 0) and 0.02 or -0.02
      end
      pt.vx = pt.vx + pt.steer
    end
    pt.x = pt.x + (push * (0.5 + pt.depth) + pt.vx + math.sin(frame * 0.05 + pt.phase) * 0.15) * HS
    pt.y = pt.y + pt.vy * VS
    if pt.x >= W + 4 then pt.x = pt.x - W - 8 elseif pt.x < -5 then pt.x = pt.x + W + 8 end
    if pt.flash > 0 then pt.flash = pt.flash - 0.025 end

    local x, y = math.floor(pt.x), math.floor(pt.y)
    local gx = wrap(x + 1)
    local landed = pt.vy > 0 and (y + 3) >= H - pile[gx]

    if landed then
      local base = (pt.size == "big" or pt.size == "bloom") and NEAR or (pt.size == "mid" and MID or FAR)
      local c = shade(lerp(base, PILE, 0.45), 0.88 + math.random() * 0.12) -- fallen petals are pinker and a bit darker
      -- the wind sometimes carries a landed petal to the nearest drift spot, otherwise it stays put
      local tx = gx
      if math.random() < 0.3 and #drifts > 0 then
        local best, bd = nil, 1e9
        for _, d in ipairs(drifts) do
          local dd = (d.x - gx + W * 1.5) % W - W / 2
          if math.abs(dd) < math.abs(bd) then best, bd = d, dd end
        end
        bd = math.max(-6, math.min(6, bd))
        tx = gx + bd + (math.random() - 0.5) * 2
      end
      for i = 1, MASS[pt.size] do addDot(tx + math.random(-1, 1), c) end
      if pt.kind == "steady" then
        if excess > 0 then excess = excess - 1 else alive[#alive + 1] = newPetal() end
      end
    else
      local shapes = SHAPES[pt.size]
      local shape = shapes[math.floor(frame * pt.spin + pt.phase) % #shapes + 1]
      local base = (pt.size == "big" or pt.size == "bloom") and NEAR or (pt.size == "mid" and MID or FAR)
      local c = pt.flash > 0 and lerp(base, FLASH, math.min(1, pt.flash)) or base
      local pr = 2 + pt.depth
      for i = 1, #shape do
        local d = shape[i]
        dot(x + d[2], y + d[1], d[3] and PILE or c, pr)
      end
      alive[#alive + 1] = pt
    end
  end
  petals = alive

  -- drifts
  -- body pixels: a cell keeps the colour of the first pixel drawn into it, so only that one
  -- gets a colour computed (saves thousands of temporary tables per frame on big windows)
  local xm, xcell = 0, 0
  for x = 0, W - 1 do
    local col = pcol[x]
    local top = pile[x] - 1
    if top > 0 then
      local inv = 0.4 / top
      for k = 0, top - 1 do
        local y = H - 1 - k
        local ym = y % 4
        local ci = (y - ym) / 4 * cols + xcell
        local b = BIT[ym][xm]
        local cur = bits[ci]
        if not cur then cur = 0; nTouched = nTouched + 1; touched[nTouched] = ci end
        if cur % (b * 2) < b then bits[ci] = cur + b end
        if not prio[ci] then prio[ci] = 1; color[ci] = shade(col[k], 0.6 + inv * k) end
      end
    end
    if top >= 0 then
      -- crest: light, glowing red where its frequency is loud
      local glow = bandAt(bands, x)
      dot(x, H - 1 - top, lerp(lerp(col[top], NEAR, 0.6), FLASH, glow * glow), 1)
    end
    if xm == 0 then xm = 1 else xm = 0; xcell = xcell + 1 end
  end

  -- coloured output lines: walk only the drawn cells (sorted), fill the gaps with
  -- ready-made runs of spaces instead of visiting every empty cell
  table.sort(touched)
  local glyph = (GLYPHS == "quadrant") and QUAD or OCT
  local lines = {}
  local idx = 1
  for row = 0, rows - 1 do
    local buf, n, lastKey, col = {}, 0, nil, 0
    local base = row * cols
    local limit = base + cols
    while idx <= nTouched do
      local ci = touched[idx]
      if ci >= limit then break end
      local c = ci - base
      if c > col then n = n + 1; buf[n] = spaces(c - col) end
      local e, key = esc(color[ci])
      if key ~= lastKey then n = n + 1; buf[n] = e; lastKey = key end
      n = n + 1; buf[n] = glyph[bits[ci]]
      col = c + 1; idx = idx + 1
    end
    if col < cols then n = n + 1; buf[n] = spaces(cols - col) end
    n = n + 1; buf[n] = RESET
    lines[row + 1] = table.concat(buf)
  end
  return table.concat(lines, "\n")
end

function p:destroy()
  petals, pile, pcol, total = {}, {}, {}, 0
  W, H = 0, 0
end
