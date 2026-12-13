-- Lock screen: draw the card the server generated.
--
-- The picture is composed on the server (/sleep-image?w=480&h=800) and stored as
-- a 1-bit BMP: 480x800, 62-byte header, 60 bytes per row, pixel data at 62.
--
-- ctx.image:decode is not relied on: image_decode is an optional capability and
-- a lock session may run without it, which is exactly how the card failed to
-- appear. The stored rows go into a layer through set_bits instead: required,
-- no capability, available in a lock session (section 11, 2.21). The BMP is
-- original 480x800 canvas; other verified portrait sizes fit it without cropping.
--
-- BMP bit and palette order are honoured: a row stored bottom-up is turned over,
-- and a palette whose entry 0 is black means a 0 bit is ink, drawn inverted.
local SleepCard = require('app.sleep_card')
local Viewport = require('app.viewport')
local card          -- { image = layer, invert = boolean, decoded = boolean }
local note
-- This entry is also run from sleep. Keep its two messages local instead
-- of loading the foreground UI or its dictionaries. Lock sessions share
-- ctx.state with the main app (XTApp contract §15); no private file or
-- network access is needed to read the user's language.
local labels = {
  en={"Open YBX and refresh the sleep screen picture.", "Could not show the picture. Open YBX and refresh it."},
  ru={"Откройте YBX и обновите заставку.", "Не удалось показать заставку. Обновите её в YBX."},
  kk={"YBX қолданбасын ашып, ұйқы экранының суретін жаңартыңыз.", "Суретті көрсету мүмкін болмады. Оны YBX қолданбасында жаңартыңыз."},
  uk={"Відкрийте YBX й оновіть заставку.", "Не вдалося показати заставку. Оновіть її в YBX."},
  be={"Адкрыйце YBX і абнавіце застаўку.", "Не ўдалося паказаць застаўку. Абнавіце яе ў YBX."},
  uz={"YBX ilovasini oching va uyqu ekrani rasmini yangilang.", "Rasmni koʻrsatib boʻlmadi. Uni YBX ilovasida yangilang."},
  ky={"YBX колдонмосун ачып, уйку экранынын сүрөтүн жаңыртыңыз.", "Сүрөттү көрсөтүү мүмкүн болгон жок. Аны YBX колдонмосунда жаңыртыңыз."},
  tg={"YBX-ро кушоед ва тасвири экрани хобро нав кунед.", "Тасвир намоиш дода нашуд. Онро дар YBX нав кунед."},
  hy={"Բացեք YBX-ը և թարմացրեք քնի էկրանի պատկերը։", "Պատկերը չհաջողվեց ցուցադրել։ Թարմացրեք այն YBX-ում։"},
  ka={"გახსენით YBX და განაახლეთ ძილის ეკრანის სურათი.", "სურათის ჩვენება ვერ მოხერხდა. განაახლეთ ის YBX-ში."},
  az={"YBX tətbiqini açın və yuxu ekranının şəklini yeniləyin.", "Şəkli göstərmək mümkün olmadı. Onu YBX tətbiqində yeniləyin."},
  tk={"YBX programmasyny açyň we uky ekranynyň suratyny täzeläň.", "Suraty görkezip bolmady. Ony YBX programmasynda täzeläň."},
  ro={"Deschide YBX și actualizează imaginea ecranului de repaus.", "Imaginea nu a putut fi afișată. Actualizeaz-o în YBX."},
}
local function normalize(value)
  if type(value) ~= 'string' or #value > 40 then return nil end
  local code = value:lower():gsub('_','-')
  code = code:match('^(%a%a)$') or code:match('^(%a%a)%-[%w%-]+$')
  return code == 'ua' and 'uk' or code
end
local function system_words(ctx)
  local system = normalize(ctx.i18n and ctx.i18n.locale)
  -- English and Russian are the target locales reported by API 2.26.
  return labels[system == 'en' and 'en' or 'ru']
end

local function release_card()
  if card and card.image then pcall(function() card.image:release() end) end
  card = nil
end

-- The stored rows, top row first, ready for set_bits.
local function pixel_rows(bytes)
  local width, height = SleepCard.width, SleepCard.height
  local row_bytes = (width + 7) // 8
  local total = row_bytes * height
  local pixels = bytes:sub(63, 63 + total - 1)
  if #pixels ~= total then return nil end

  -- A negative height means the rows are already top-down.
  if bytes:byte(26) < 128 then
    local rows = {}
    for y = total - row_bytes + 1, 1, -row_bytes do
      rows[#rows + 1] = pixels:sub(y, y + row_bytes - 1)
    end
    pixels = table.concat(rows)
  end
  return pixels, bytes:byte(55) == 0
end

local function build_from_bits(ctx, bytes)
  if type(ctx.layers) ~= 'table' then return nil end
  local pixels, black_is_zero = pixel_rows(bytes)
  if not pixels then return nil end
  local created = ctx.layers:create(SleepCard.width, SleepCard.height)
  if not created then return nil end
  if type(created.set_bits) ~= 'function' then
    pcall(function() created:release() end)
    return nil
  end
  local ok, written = pcall(function() return created:set_bits(pixels, 0) end)
  if not ok or not written then
    pcall(function() created:release() end)
    return nil
  end
  return { image = created, invert = black_is_zero }
end

local function build_from_decode(ctx, bytes)
  if not (ctx.capabilities and ctx.capabilities.image_decode) then return nil end
  if type(ctx.image) ~= 'table' or type(ctx.image.decode) ~= 'function' then return nil end
  local ok, decoded = pcall(function()
    return ctx.image:decode(bytes, { max_w = SleepCard.width, max_h = SleepCard.height })
  end)
  if not ok or not decoded then return nil end
  return { image = decoded, invert = false, decoded = true }
end

-- Draw the card; returns true when something reached the screen.
-- g:image returns nothing on success and nil, "code" on failure, so both
-- returns are checked instead of one.
local function draw_card(ctx,g)
  if not card then return false end
  local opts = card.invert and { invert = true } or nil
  local x,y=0,0
  local p=Viewport.profile(ctx,g)
  if p then
    local w,h
    x,y,w,h=Viewport.box(p,0,0,SleepCard.width,SleepCard.height)
    opts=opts or {};opts.w=w;opts.h=h
  end
  local ok, err = pcall(function()
    local _, failure = g:image(card.image, x, y, opts)
    return failure
  end)
  if not ok or err then return false end
  return true
end

local function load_card(ctx)
  release_card()
  note = 1
  local ok, current = pcall(function() return SleepCard.current(ctx.storage, ctx.json) end)
  if not ok or type(current) ~= 'table' or type(current.bytes) ~= 'string' then
    return
  end
  card = build_from_bits(ctx, current.bytes) or build_from_decode(ctx, current.bytes)
  note = 2
end

function on_load(ctx)
  load_card(ctx)
end

function on_tick() end
function on_input() return false end

function on_draw(ctx, g)
  g:clear(0)
  if draw_card(ctx,g) then return end

  -- The invert option needs the image_transform capability; when it is missing,
  -- draw the same layer through the decoder instead, which applies no transform.
  if card and card.invert and not card.decoded then
    local ok, current = pcall(function() return SleepCard.current(ctx.storage, ctx.json) end)
    if ok and type(current) == 'table' and type(current.bytes) == 'string' then
      local swapped = build_from_decode(ctx, current.bytes)
      if swapped then
        release_card()
        card = swapped
        if draw_card(ctx,g) then return end
      end
    end
  end

  local lang = normalize(ctx.state and ctx.state.lang)
  local text = (labels[lang] or system_words(ctx))[note or 1]
  -- The system UI language may use a different script. Use the actual
  -- displayed text as the sample (all entries are under the 256-byte cap).
  local ok,font = pcall(function() return ctx.fonts:size(24, text) end)
  if not ok or not font or ((lang=='hy' or lang=='ka') and not font.px) then
    if lang=='hy' or lang=='ka' then text=system_words(ctx)[note or 1] end
    font=ctx.fonts.medium
  end
  local mark=ctx.package:image('ybx_brand_88')
  if mark then g:image(mark,20,264,{w=48,h=48}) end
  g:text(20, 330, 'YBX.app', { font = font })
  g:text_box(20, 372, ctx.screen.width - 40, 120,
    text, { font = font, wrap = 'word' })
end
