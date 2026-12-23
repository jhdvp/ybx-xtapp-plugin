-- Portrait layouts on Classic, Pro, Neo and X6.
-- The draw callback and input dispatch are real app code. No network/credentials.
-- Font metrics are deliberately conservative fixtures, not a firmware emulator.
local function fixture(device, language, with_stats, options)
  options=options or {}
  local h={drawn={},ink={},focus={},pending={},files={},json={},serial=0}
  local screen=options.screen or {width=480,height=800}
  local function font(size)
    return {size=size,measure=function(_,s)
      local w=0
      for _,cp in utf8.codes(s) do
        if cp==32 then w=w+size*.35
        -- A conservative broad W/B combination covers the firmware-font case
        -- where WB needs more than 32px: it must stay readable inside its 44px chip.
        elseif cp==87 then w=w+size*.95
        elseif cp==66 then w=w+size*.85
        elseif cp>=1024 then w=w+size*(device=='X4 Classic' and .72 or .66)
        else w=w+size*.58 end
      end
      return math.ceil(w)
    end}
  end
  local fonts={small=font(20),medium=font(24),large=font(30)}
  fonts.size=function(_,n,sample)
    assert(#sample>0 and #sample<=256 and utf8.len(sample))
    if options.probes then options.probes[sample]=true end
    local tag=sample:find('Ֆ') and 'hy' or sample:find('ჭ') and 'ka'
    if (tag and (not options.cover or options.cover(tag,n,sample))) or (not tag and options.scalable) then
      local f=font(n);f.px=n;return f
    end
    return n>=28 and fonts.large or n>=24 and fonts.medium or fonts.small
  end
  local store={path=options.filesPath,
    read=function(_,n)return h.files[n] end,write=function(_,n,v)h.files[n]=v;return true end,
    list=function()return {}end,remove=function(_,n)h.files[n]=nil;return true end,
    size=function(_,n)return h.files[n] and #h.files[n] end,
  }
  local ctx={state={lang=language,token=options.unpaired and '' or 'synthetic-visual-test',event_owner=string.rep('a',32)},
    i18n={locale=options.system or 'ru'},storage=store,files=store,fonts=fonts,budget={extend=function()end},
    package={size=function(_,name)return #testResource(name) end,
      open_text=function(_,name,opts)
        assert(opts==nil,'the API 2.x default is sufficient')
        local s=testResource(name);local lines=s:gmatch('(.-)\n')
        return {read_line=function()return lines() end,close=function()end}
      end,image=function()return {width=88,height=88}end},
    clock={millis=function()return 0 end,now=function()return {epoch_sec=1796950000}end},
    set_tick=function()end,invalidate=function()end,save_state=function()return true end,
    json={encode=function(_,v)h.serial=h.serial+1;h.json[h.serial]=v;return tostring(h.serial)end,
      decode=function(_,v)return h.json[tonumber(v)] end},
    net={keep_wifi=function()end,request=function(_,opts,fn)
      h.pending[#h.pending+1]={opts=opts,fn=fn};return {cancel=function()end}
    end},
  }
  ctx.screen=screen
  if with_stats then
    ctx.reader={
      summary=function()return {total_sec=780,today_sec=59,streak_days=1}end,
      books=function()return {
        {id='seed-1',title='Периферийные устройства и механизмы нового поколения',percent=11},
        {id='seed-2',title='Новые стратегии развития и необычные способы обучения',percent=0},
        {id='seed-3',title='Қысқа атау',percent=100}}
      end
    }
  end
  local env=setmetatable({},{__index=_G});assert(load(appSource,'YBX visuals','t',env))()
  local function box(x,y,w,b)
    assert(x>=0 and y>=0 and x+w<=screen.width and y+b<=screen.height,
      ('%s/%s draw outside screen [%d,%d,%d,%d]'):format(device,language,x,y,w,b))
  end
  local g={
    size=function()return screen.width,screen.height end,
    clear=function()h.drawn={};h.ink={};h.focus={};h.images={}end,
    line=function(_,x,y,x2,y2)
      -- The bottom navigation separator ends on the right edge.
      box(x,y,0,0);box(x2,y2,0,0)
      table.insert(h.ink,{'line',x,y,x2,y2})
    end,
    image=function(_,img,x,y,opts)
      box(x,y,opts.w,opts.h)
      h.images[img]={x=x,y=y,w=opts.w,h=opts.h,invert=opts.invert}
    end,
    rect=function(_,x,y,w,b)box(x,y,w,b);h.focus[#h.focus+1]={x,y,w,b};table.insert(h.ink,{'rect',x,y,w,b})end,
    fill_rect=function(_,x,y,w,b)box(x,y,w,b);table.insert(h.ink,{'fill',x,y,w,b})end,
    text=function(_,x,y,s,o)
      if options.cover and (s:find('[\212-\214]') or s:find('\225[\130-\131]')) then
        assert(o.font.px,'unsupported native text passed to stock font: '..s)
      end
      local w=o.font:measure(s);box(x,y,w,o.font.size)
      h.drawn[#h.drawn+1]={x=x,y=y,s=s,w=w,px=o.font.size}
    end,
  }
  function h.draw()env.on_draw(ctx,g)end
  h.ctx=ctx
  function h.tick()env.on_tick(ctx);h.draw()end
  function h.restart()env.on_leave(ctx);env.on_load(ctx);h.draw()end
  function h.key(name)assert(env.on_input(ctx,{type='key',key=name,phase='up'}));h.draw()end
  function h.tap(x,y)
    assert(env.on_input(ctx,{type='pointer',phase='up',gesture='tap',x=x,y=y}))
    h.draw()
  end
  function h.activate(x,y)
    h.draw()
    if device~='X4 Classic' then return h.tap(x,y) end
    local function on_target()
      for _,r in ipairs(h.focus) do
        if x>=r[1] and x<r[1]+r[3] and y>=r[2] and y<r[2]+r[4] and r[3]~=86 then return true end
      end
    end
    for _=1,38 do
      if on_target() then h.key('ok');return end
      h.key('up')
    end
    for _=1,38 do
      if on_target() then h.key('ok');return end
      h.key('down')
    end
    error(('Classic keys did not reach %d,%d'):format(x,y))
  end
  function h.reply(path,body)
    local q
    for i,job in ipairs(h.pending) do
      if job.opts.url:find(path,1,true) then q=table.remove(h.pending,i);break end
    end
    assert(q,'fixture request missing: '..path)
    q.fn(ctx,{status=200,ok=true,headers={},body=ctx.json:encode(body)});h.draw()
  end
  function h.words(x0,x1,y0,y1)
    local parts={}
    for _,r in ipairs(h.drawn) do
      if r.x>=x0 and r.x<x1 and r.y>=y0 and r.y<y1 then
        assert(r.x+r.w<=x1,'text crosses assigned lane: '..r.s)
        parts[#parts+1]=r.s
      end
    end
    return table.concat(parts,' ')
  end
  function h.snapshot(name)
    if not visualCapture or language~='ru' then return end
    local stamp=device..'/'..language..'/'..name
    for _,r in ipairs(h.drawn) do
      print(('TEXT|%s|%d|%d|%d|%s'):format(stamp,r.x,r.y,r.px,r.s))
    end
    for _,r in ipairs(h.ink) do
      print(('INK|%s|%s|%d|%d|%d|%d'):format(stamp,table.unpack(r)))
    end
  end
  function h.load_catalog()
    env.on_tick(ctx)
    h.reply('/catalog/',{warnings={},items={
      {id='local-fixture-1',title='Тихая библиотека',author='Тестовый автор',percent=14},
      {id='local-fixture-2',title='Дом у моря',author='Тестовый автор'},
      {id='local-fixture-3',title='Заметки о чтении',author='Тестовый автор'},
    }})
  end
  env.on_load(ctx);h.draw();return h
end

if exerciseStoreProfile then exerciseStoreProfile(fixture);return end

-- Static stock shelves: each user selects a list, never a purchase. Real
-- draw/input/net callbacks; the fixture records requests without sending any.
do
  local function rows(first,n)
    local result={}
    for i=first,first+n-1 do
      result[#result+1]={id='litres--'..i,title='Book '..i,author='Test',download_url='/books/litres--'..i..'/download'}
    end
    return {items=result}
  end
  local function expect(h,path)
    local q
    for _,job in ipairs(h.pending) do
      if job.opts.url:find('/api/v1/crosspoint/',1,true) then
        assert(not q and job.opts.method=='GET','unexpected extra request');q=job
      end
    end
    if not path then assert(not q,'notice must not be a book');return end
    assert(q and q.opts.url:find(path,1,true),'missing request '..path)
    return q
  end
  local function sub(h,page,body)
    local path='/litres/subscription?stock=1&page='..page..'&page_size=3&limit=3&v='
    assert(not expect(h,path).opts.url:find('&sort=',1,true));h.reply(path,body)
  end
  local function open(device)
    local h=fixture(device,'ru',false);h.load_catalog();h.activate(230,168)
    h.reply('/litres/catalog?stock=1&page=1&page_size=3&limit=3',rows(7,1))
    assert(h.words(24,344,26,64)=='Покупки Подписка')
    h.activate(244,36);return h
  end
  for _,device in ipairs{'X4 Pro','X4 Classic'} do
    local h=fixture(device,'ru',false);h.load_catalog();h.activate(230,168)
    local failed=expect(h,'/litres/catalog?')
    failed.fn(h.ctx,{status=503,ok=false,headers={}});h.draw();h.key('back')
    assert(not h.words(0,480,210,630):find('Тихая библиотека',1,true),'prior shelf was labelled as purchases')
    h.activate(244,36);h.reply('/litres/subscription?',rows(1,1))
    assert(h.words(130,456,210,270)=='Book 1')
    h=open(device)
    sub(h,1,rows(1,3));h.activate(316,684);sub(h,2,rows(4,1))
    assert(h.words(130,456,210,270)=='Book 4')
    h.activate(158,684);sub(h,1,rows(1,3))
    h.activate(70,36);h.reply('/litres/catalog?stock=1&page=1',rows(7,1))
    assert(h.words(130,456,210,270)=='Book 7')
    h.activate(244,36);sub(h,1,{items={}})
    assert(h.words(0,480,300,415):find('пока нет книг',1,true));expect(h,nil)
    h.activate(230,168);expect(h,'/catalog/all?kind=all&page=1')
    for _,notice in ipairs{{'ybx-litres-inactive','Нет активной подписки ЛитРес'},
      {'ybx-connect-litres','Переподключите ЛитРес'},{'ybx-connect-litres','Подключите ЛитРес'}} do
      h=open(device)
      sub(h,1,{items={{id=notice[1],title=notice[2],description='Info',author='YBX',download_url=''}}})
      assert(h.words(0,480,320,410):find(notice[2],1,true))
      if device=='X4 Pro' then h.tap(200,265);h.tap(200,730) end
      expect(h,nil)
    end
    h=open(device)
    h.key('back');h.key('back')
    sub(h,1,rows(55,1)) -- late callback from the cancelled request
    assert(not h.words(0,480,210,630):find('Book',1,true),'cancelled tab leaked stale items')
    h.activate(215,445);h.reply('/litres/subscription?',rows(8,1))
    assert(h.words(130,456,210,270)=='Book 8')
    for _,code in ipairs{403,401} do
      h=open(device);sub(h,1,rows(5,1))
      local token,owner=h.ctx.state.token,h.ctx.state.event_owner
      h.activate(220,265);h.activate(230,725)
      local r=expect(h,'/books/litres--5/download?v=')
      local file=assert(h.ctx.state.pending);h.files[file]='partial'
      r.fn(h.ctx,{status=code,ok=false,headers={}});h.draw()
      assert(not h.files[file] and not h.ctx.state.pending and #(h.ctx.state.downloads or {})==0)
      assert(code==403 and h.ctx.state.token==token and h.ctx.state.event_owner==owner
        or code==401 and h.ctx.state.token=='')
    end
    for _,route in ipairs{{68,'/catalog?shelf=all'},{154,'/wb/catalog?stock=1'}} do
      h=open(device);sub(h,1,rows(5,1));h.activate(route[1],168);expect(h,route[2])
    end
    h=fixture(device,'ru',false);h.load_catalog();h.activate(390,168)
    h.activate(200,570);h.activate(200,440);h.activate(200,725);sub(h,1,rows(5,1))
    print('PASS LitRes stock lists, notices, paging, provider routes and 403/401: '..device)
  end
end

-- Identity belongs to the displayed page, not the last cacheable response.
-- Include incomplete shelves and searches, and keep same-page refresh failures readable.
do
  for _,p in ipairs{
    {'X4 Pro',480,800,230,154,168,376,36,212,444},
    {'X4 Classic',480,800,230,154,168,376,36,212,444},
    {'Neo',552,768,266,193,161,406,35,249,426},
    {'X6',758,1024,366,269,215,553,46,343,568},
  } do
    local h=fixture(p[1],'en',false,{screen={width=p[2],height=p[3]},scalable=true})
    local function drawn(s) return h.words(0,p[2],0,p[3]):find(s,1,true)~=nil end
    local function fail(path)
      for i,r in ipairs(h.pending) do
        if r.opts.url:find(path,1,true) then
          table.remove(h.pending,i);r.fn(h.ctx,{status=503,ok=false,headers={}});h.draw();h.key('back');return
        end
      end
      error('request missing: '..path)
    end
    local owned={items={{id='litres--101',title='Owned1',author='Fixture'}}}
    local wb={items={{id='wb--505',title='Other5',author='Fixture'}}}
    h.load_catalog();h.activate(p[4],p[6]);h.reply('/litres/catalog?',owned)
    h.activate(p[7],p[8]);fail('/litres/catalog?')
    assert(drawn('Owned1'),'refresh lost the last complete page')
    h.activate(p[5],p[6]);fail('/wb/catalog?')
    assert(not drawn('Owned1') and drawn('Try again'),'purchase remained under WB')
    h.activate(p[9],p[10]);h.key('back');h.key('back')
    h.reply('/wb/catalog?',wb)
    assert(not drawn('Owned1') and not drawn('Other5') and drawn('Try again'),'cancelled switch changed the page')
    h.activate(p[9],p[10]);h.reply('/wb/catalog?',wb)
    assert(drawn('Other5') and not drawn('Owned1'),'wrong shelf after retry')
    h.activate(p[7],p[8]);h.key('back');h.key('back');h.reply('/wb/catalog?',owned)
    assert(drawn('Other5') and not drawn('Owned1'),'cancelled refresh lost the last complete page')
    print('PASS LitRes to WB: failed or cancelled switch vs same-page refresh, retry, late callback: '..p[1])
  end
end

local locale={
  ru={filter='Фильтр',metrics={'Время чтения','Дней подряд','Книг за 2026'},
    sync_title='Статистика чтения с этого устройства',sync_body='Отправляет позиции книг YBX. Минуты считает сервер. Секунды ридера нужны только для сравнения.',filter_view='Показать книги'},
  en={filter='Filter',metrics={'Reading time','Days in a row','Books in 2026'},
    sync_title='Reading statistics from this reader',sync_body='Sends YBX book positions. The server counts minutes. Device seconds are for comparison only.',filter_view='Show books'},
  kk={filter='Сүзгі',metrics={'Оқу уақыты','Қатарынан күн','2026 ж. кітап'},
    sync_title='Осы құрылғыдағы оқу статистикасы',sync_body='YBX кітаптарының оқу орнын жібереді. Минуттарды сервер санайды. Құрылғы секундтары тек салыстыруға арналған.',filter_view='Кітаптарды көрсету'},
}
local summary={today='2026-12-11',today_minutes={value=11},current_streak_days={value=3},
  books_finished_this_year={value=1},week_minutes={value=51},year_goal={finished=1,goal=5},
  week_days={{date='2026-12-05',minutes=8},{date='2026-12-06',minutes=9},
    {date='2026-12-07',minutes=6},{date='2026-12-08',minutes=0,sources={}},
    {date='2026-12-09',minutes=7},{date='2026-12-10',minutes=10},{date='2026-12-11',minutes=11}},
}
-- Physical pixel expectations from the portrait specifications. Keep them
-- independent of viewport.lua, especially at the half-open button edges.
for _,p in ipairs{
  {name='X4 Pro',width=480,height=800,connect={24,624,456,680},qr={148,212,184},title=30},
  {name='Neo',width=552,height=768,connect={68,599,483,653},qr={187,204,177},title=29},
  {name='X6',width=758,height=1024,connect={103,799,656,870},qr={261,271,236},title=38},
} do
  local screen={width=p.width,height=p.height}
  local h=fixture(p.name,'en',false,{screen=screen,unpaired=true,scalable=true})
  local function title_size()
    for _,r in ipairs(h.drawn) do if r.s=='YBX.app' then return r.px end end
    error('missing YBX title')
  end
  assert(title_size()==p.title,'font did not follow the viewport')
  -- Resize and restore within one app session. Cached handles must be refreshed.
  screen.width,screen.height=480,800;h.draw();assert(title_size()==30)
  screen.width,screen.height=p.width,p.height;h.draw();assert(title_size()==p.title)
  local x,y,right,bottom=table.unpack(p.connect)
  h.tap(x-1,y);h.tap(right,y);h.tap(x,y-1);h.tap(x,bottom)
  assert(#h.pending==0,'tap outside button activated pairing')
  local qr={release=function()end}
  h.ctx.qr={encode=function()return qr end}
  h.tap(x,y)
  h.reply('/auth/device',{device_code='synthetic',user_code='XX22'})
  local function check_qr(dark)
    local image=assert(h.images[qr],'missing pairing QR')
    assert(image.x==p.qr[1] and image.y==p.qr[2] and image.w==p.qr[3] and image.h==image.w)
    assert(image.invert==dark,'wrong QR contrast for display mode')
  end
  check_qr(false) -- no display API in this host
  h.ctx.device={display=function()return {dark=true} end};h.draw();check_qr(true)
  h.ctx.device.display=function()return {dark=false} end;h.draw();check_qr(false)
  h.key('back');h.tap(right-1,bottom-1)
  assert(#h.pending==1 and h.pending[1].opts.url:find('/auth/device',1,true))
  print('PASS: '..p.name..' scaled fonts, pairing tap boundaries, Back and QR contrast')
end

for _,p in ipairs{
  {name='X4 Pro',width=480,height=800,info={313,168},qr={140,196,200},stats={405,753}},
  {name='Neo',width=552,height=768,info={346,161},qr={179,188,192},stats={434,723}},
  {name='X6',width=758,height=1024,info={474,215},qr={251,251,256},stats={590,964}},
} do
  for _,code in ipairs{'en','ru','kk','uk','be','uz','ky','tg','hy','ka','az','tk','ro'} do
    local h=fixture(p.name,code,true,{screen=p,scalable=true})
    h.load_catalog()
    local qr={release=function()end}
    local payload
    h.ctx.qr={encode=function(_,url) payload=url;return qr end}
    h.ctx.device={display=function()return {dark=true} end}
    h.tap(table.unpack(p.info))
    local image=assert(h.images[qr],'store information tap missed')
    assert(image.x==p.qr[1] and image.y==p.qr[2] and image.w==p.qr[3] and image.h==image.w and image.invert)
    assert(payload=='https://my.ybx.app/?tab=sources')
    local function verify_caption()
      local caption=h.words(0,p.width,image.y+image.h,image.y+image.h+math.floor(p.height*60/800))
      assert(caption==payload:sub(9),p.name..' stores link: '..caption)
    end
    verify_caption()
    h.ctx.device.display=function()return {dark=false} end;h.draw();verify_caption()
    assert(not h.images[qr].invert)
    h.key('back')
    h.tap(table.unpack(p.stats))
    h.reply('/reading/summary?',summary)
    local metrics=h.words(0,p.width,130,390)
    local label=locale[code] and locale[code].metrics[1] or readLocaleFixture(code).activity_time
    assert(metrics:find(label,1,true),p.name..'/'..code..': missing statistics label '..label)
  end
  print('PASS: '..p.name..' library, stores, QR and statistics in 13 languages')
end
local calendar_rows={
  {date='2026-12-01',minutes=0},{date='2026-12-10',minutes=5,observed=false},
  {date='2026-12-11',minutes={value=11}},
}
for _,device in ipairs{'X4 Pro','X4 Classic'} do
  for _,language in ipairs{'ru','en','kk'} do
    local strings=locale[language]
    local h=fixture(device,language,true)
    h.load_catalog()
    assert(h.words(344,456,146,190)==strings.filter,'full filter label')
    local providers=({ru='Яндекс WB ЛитРес',en='Yandex WB LitRes',kk='Яндекс WB ЛитРес'})[language]
    assert(h.words(24,284,146,190)==providers,'providers remain readable')
    assert(h.words(132,176,146,190)=='WB','both WB glyphs stay within the original chip')
    local wb=fixture(device,language,true);wb.load_catalog()
    wb.activate(152,169);wb.reply('/wb/catalog?',{items={}})

    local device_tab=({ru='На ридере',en='On device',kk='Құрылғыда'})[language]
    assert(h.words(312,456,84,132)==device_tab,'full offline shelf label')
    h.snapshot('library')
    h.activate(389,168)
    assert(h.words(0,480,700,780):find(strings.filter_view,1,true),'filter activation')
    h.key('back')
    h.activate(405,753)
    h.reply('/reading/summary?',summary)
    for i,w in ipairs(strings.metrics) do
      local x=24+(i-1)*148
      assert(h.words(x,x+140,150,210)==w,'full stats label: '..w)
    end
    h.snapshot('statistics')
    h.activate(256,536)
    h.reply('/reading/summary?',summary)
    h.reply('/reading/calendar?month=2026-12',{days=calendar_rows})
    assert(h.words(85,137,198,236)=='1','Dec 1 2026 is Tuesday')
    assert(h.words(268,320,252,282)=='11','Dec 11 2026 is Friday')
    assert(h.words(268,320,414,444)=='','Dec 2026 ends on Thursday')
    local markers=0
    for _,r in ipairs(h.ink) do
      if r[1]=='fill' and r[4]==4 and r[5]==4 then
        markers=markers+1;assert(r[2]==291 and r[3]==292,'mark only observed positive reading')
      end
    end
    assert(markers==1,'one reading marker')
    local legend=({ru='Точкой отмечены дни с чтением',en='A dot marks days with reading',kk='Нүкте — оқыған күн белгісі'})[language]
    assert(h.words(24,456,556,613)==legend,'calendar legend is not clipped')
    h.snapshot('calendar')
    h.key('back')
    h.activate(429,38)
    h.activate(220,280)
    assert(h.words(24,456,100,150)==strings.sync_title,'full sync heading')
    assert(h.words(24,456,166,270)==strings.sync_body,'full sync explanation')
    assert(h.words(24,400,390,449)=='Периферийные устройства и механизмы нового поколения','recent title flows onto two rows')
    assert(h.words(404,456,390,449)=='11%','right-aligned progress')
    local diag=({ru='Сравнивать секунды чтения На статистику не влияет',en='Compare reading seconds Does not add reading time',kk='Оқу секундтарын салыстыру Минуттарды қоспайды'})[language]
    assert(h.words(24,386,685,762)==diag,'diagnostics title and hint fit')
    h.snapshot('sync')
    local empty=fixture(device,language,false)
    empty.activate(429,38);empty.activate(220,280)
    assert(empty.words(24,456,166,270)==strings.sync_body,'no-stats branch explains sync')
    print(('PASS: %s %s 480x800, filters, stats, calendar, sync and no-stats'):format(device,language))
  end
end

-- Verify full, reviewed locale modules via the ordinary app callbacks (screen fixture only).
-- A missing pack is a release blocker, not evidence that fallback supports that language.
local new_codes={'uk','be','uz','ky','tg','hy','ka','az','tk','ro'}
for _,code in ipairs(new_codes) do
  local ok,pack=pcall(readLocaleFixture,code)
  if not ok then
    error('missing locale module: '..code)
  else
    for _,device in ipairs{'X4 Pro','X4 Classic'} do
      local function words(h,expected,x0,x1,y0,y1)
        local found=h.words(x0,x1,y0,y1)
        assert(found==expected,code..'/'..device..' expected '..expected..' got '..found)
      end
      local h=fixture(device,code,true);h.tick();h.reply('/catalog/',{warnings={},items={}})
      words(h,pack.catalog_tab_all,168,306,84,132);words(h,pack.shelf_reading,24,162,84,132)
      words(h,pack.filter,344,456,146,190);words(h,pack.catalog_tab_device,312,456,84,132)
      local stats=fixture(device,code,true);stats.load_catalog();stats.activate(405,753)
      stats.reply('/reading/summary?',summary)
      for i,label in ipairs{pack.activity_time,pack.activity_streak,string.format(pack.activity_books_year,'2026')} do
        local x=24+(i-1)*148;words(stats,label,x,x+140,150,210)
      end
      stats.activate(256,536);stats.reply('/reading/summary?',summary)
      stats.reply('/reading/calendar?month=2026-12',{days=calendar_rows})
      words(stats,pack.calendar_hint,24,456,556,613)
      assert(stats.words(85,137,198,236)=='1' and stats.words(268,320,252,282)=='11',code..' calendar grid')
      words(h,pack.no_books,40,440,325,398);words(h,pack.try_other,40,440,405,535)
      -- Server data cannot be parsed; the screen explains it and exposes retry.
      h.activate(373,38);h.reply('/catalog/',{items='not-a-list'})
      words(h,pack.err_catalog,40,440,405,535)
      h.activate(200,652);h.reply('/catalog/',{warnings={},items={}})
      h.activate(429,38);h.activate(220,280)
      words(h,pack.sync_reader_title,24,456,100,158);words(h,pack.sync_reader_body,24,456,166,278)
      h.key('back');h.key('back')
      local fresh=fixture(device,code,false,{unpaired=true});fresh.tick()
      fresh.reply('/auth/device',{device_code='synthetic',user_code='XX22',interval=5,expires_in=500})
      words(fresh,pack.pair_on_phone,24,456,85,149);words(fresh,pack.pair_approve,24,456,550,660)
      -- Go through actual native-name picker on an authenticated reader. Back without
      -- selection must not implicitly change persisted configuration.
      local sel=fixture(device,code,false);sel.load_catalog();sel.activate(430,38);sel.activate(230,455)
      sel.key('back');assert(sel.ctx.state.lang==code)
      print('PASS: locale '..code..' '..device..' empty library, bad reply + retry, sync, pairing and picker cancel')
    end
  end
end


-- Select a persisted native override via the same navigation as the user.
for _,device in ipairs{'X4 Pro','X4 Classic'} do
  local sel=fixture(device,'en',false);sel.load_catalog();sel.activate(430,38);sel.activate(230,455)
  sel.activate(315,687);sel.activate(200,280);assert(sel.ctx.state.lang=='hy','persistent manual selection')
  sel.restart();sel.load_catalog()
  assert(sel.words(168,306,84,132)==readLocaleFixture('hy').catalog_tab_all,'language survives restart')
  sel.activate(430,38);sel.activate(230,455);sel.ctx.save_state=function() return nil,'io_error' end
  sel.activate(200,365);assert(sel.ctx.state.lang=='hy','failed save must preserve previous Armenian setting')
  sel.key('back');sel.key('back')
  local sys=fixture(device,nil,false,{system='en-US'});sys.load_catalog()
  assert(sys.words(344,456,146,190)=='Filter','firmware language when no app override')
  local ru=fixture(device,'not-a-language',false,{system='zh-CN'});ru.load_catalog()
  assert(ru.words(344,456,146,190)=='Фильтр','unsupported firmware fallback')
  local ua=fixture(device,'ua_UA',false,{system='en'});ua.load_catalog()
  assert(ua.words(344,456,146,190)==readLocaleFixture('uk').filter,'explicit override takes precedence')
  for code,letter in pairs{uk='ї',be='ў',ky='ң',tg='ӣ',hy='գ',ka='გ',az='ə',tk='ň',ro='ț',uz='ʻ'} do
    local k=fixture(device,code,false);k.load_catalog();k.activate(238,753);k.activate(150,110)
    local target
    for _,r in ipairs(k.drawn) do if r.s==letter then target=r;break end end
    assert(target,code..' native search key absent');k.activate(target.x+2,target.y+4)
    assert(k.words(22,456,96,145)==letter,code..' search edit lost native char')
  end
  print('PASS: '..device..' manual language, restart, failed write, fallback and native search input')
end

-- Verify no false success when the CrossPoint queue contains no events owned by this profile.
for _,dev in ipairs{'X4 Pro','X4 Classic'} do
  local cp=fixture(dev,'en',false);cp.load_catalog()
  cp.ctx.crosspoint_reader_events=true;cp.ctx.crosspoint_reader_upload=function() return true end
  cp.files['reader-books.json']=cp.ctx.json:encode({owner=cp.ctx.state.event_owner,books={}})
  cp.files['reader-events.jsonl']='';cp.activate(430,38);cp.activate(220,280);cp.activate(220,347)
  assert(cp.words(40,440,405,535)=='Nothing to send.','empty events are not synchronized progress')
  cp.key('back')
  local foreign=cp.ctx.json:encode({event='reader.open',owner='different-test-owner',file='ignored.epub'})
  cp.files['reader-events.jsonl']=foreign..'\n';cp.activate(220,347)
  assert(cp.words(40,440,405,535)=='Nothing to send.','foreign events are not synchronized progress')
end
local seen={}
local probe=fixture('X4 Pro','ka',false,{probes=seen});probe.load_catalog()
local function sampled(char) for sample in pairs(seen) do if sample:find(char,1,true) and #sample<256 then return true end end end
assert(sampled('ჭ'),'ask SDK for a Georgian-compatible font')
probe.activate(430,38);probe.activate(230,455)
assert(sampled('Ֆ'),'Armenian endonym uses Armenian sample even in the Georgian UI')
print('PASS: honest CrossPoint queue copy and script-aware native font requests')

local bad=fixture('X4 Pro','en',false);bad.load_catalog();bad.activate(430,38);bad.activate(230,455)
local original=bad.ctx.package.open_text
for _,broken in ipairs{'missing','read_failure','truncated','invalid_utf8','bad_key','duplicate','throw'} do
 local closes=0
 bad.ctx.package.open_text=function(self,name,options)
   if broken=='missing' then return nil,'not_found' end
   local r=original(self,name,options);local raw,seen,first=r.read_line,0,nil
   r.read_line=function()
     seen=seen+1;local line=raw()
     if seen==1 then first=line end
     if seen==3 then
       if broken=='read_failure' then return nil,'limit_exceeded' elseif broken=='truncated' then return nil
       elseif broken=='invalid_utf8' then return '\255'..line:sub(2) elseif broken=='bad_key' then return 'x'..line:sub(2)
       elseif broken=='duplicate' then return first elseif broken=='throw' then error('fixture read failure') end
     end
     return line
   end
   r.close=function()closes=closes+1 end;return r
 end
 bad.activate(225,365);assert(bad.ctx.state.lang=='en','failed resource must preserve preference')
 assert(closes==(broken=='missing' and 0 or 1),broken..' resource not closed')
 bad.activate(225,730)
end
print('PASS: missing, truncated, oversize, invalid UTF-8, unknown/duplicate keys and read exceptions cannot overwrite language')

-- Simulate firmware that lacks the optional packaged-resource API after restart.
local recover=fixture('X4 Pro','uk',false,{system='en'});recover.ctx.package.open_text=nil;recover.restart()
local msg='Could not load the saved language. Showing English. Your setting is unchanged.'
assert(recover.words(40,440,405,535)==msg and recover.ctx.state.lang=='uk')
recover.tick();assert(recover.words(40,440,405,535)==msg,'do not replace actionable language notice with auto-fetch')
recover.key('back');recover.load_catalog()
assert(recover.words(344,456,146,190)=='Filter' and recover.ctx.state.lang=='uk')
print('PASS: missing API after restart retains stored language, actionable fallback and working catalog')

-- Exercise the user-facing OTA screen and callbacks. No requests leave this fixture.
local ota_path='/xtapp/gancao/latest.json?'
local ota_ver=assert(appSource:match("local VERSION = '([^']+)'"))
local function ota_take(h,path,optional)
  for i,q in ipairs(h.pending) do if q.opts.url:find(path,1,true) then return table.remove(h.pending,i) end end
  assert(optional,'missing OTA request '..path)
end
local function ota_doc(version)
  return {app='ybx-xtapp',channel='gancao',min_api='2.26',version=version,url='/xtapp/YBX-'..version..'.xtapp',size=128,sha256=string.rep('a',64)}
end
local function ota_resp(h,request,code,doc)
  request.fn(h.ctx,{status=code,body=type(doc)=='table' and h.ctx.json:encode(doc) or doc});h.draw()
end
local function ota_open(h)
  h.ctx.clock.now=function()return {epoch_sec=0} end -- no automatic launch check
  h.load_catalog();h.activate(430,38);h.activate(220,390);h.activate(220,399)
  h.ctx.state.server='main'
  h.ctx.state.update_checked_at=111 -- old (pre-1.7.3) false-success marker, NOT proof
  h.activate(220,540) -- About -> Update screen, not an implicit success
end
local function ota_copy(lang)
  if lang~='en' and lang~='ru' and lang~='kk' then return readLocaleFixture(lang) end
  local code=({en=1,ru=2,kk=3})[lang];local dict={}
  for k,raw in appSource:gmatch('\n (update_[%w_]+)=(%b{})') do
    dict[k]=assert(load('return '..raw,nil,'t',{}))()[code]
  end
  return dict
end
for _,lang in ipairs{'en','ru','kk','uk','be','uz','ky','tg','hy','ka','az','tk','ro'} do
  for _,device in ipairs{'X4 Pro','X4 Classic'} do
    local h=fixture(device,lang,false)
    local dict=ota_copy(lang)
    local function expect(text,from,to)
      local seen=h.words(0,480,from,to)
      assert(seen:find(text,1,true),lang..'/'..device..' expected '..text..' in '..seen)
    end
    local function not_latest()
      assert(not h.words(0,480,320,535):find(dict.update_none,1,true),'false latest update state')
    end
    ota_open(h)
    assert(not ota_take(h,ota_path,true),'entering neutral screen must not send a request')
    not_latest();expect(dict.update_check,624,680)
    h.ctx.clock.now=function()return {epoch_sec=1234567} end
    h.activate(210,650);expect(dict.update_checking,405,535);not_latest()
    ota_resp(h,ota_take(h,ota_path),200,'broken-synthetic-json')
    expect(dict.update_check_failed,325,405);not_latest();assert(h.ctx.state.update_checked_at==111)
    h.activate(210,650);ota_resp(h,ota_take(h,ota_path),503,'unavailable')
    expect(dict.update_check_failed,325,405);not_latest();assert(h.ctx.state.update_checked_at==111)
    local wrong=ota_doc(ota_ver);wrong.channel='preview'
    h.activate(210,650);ota_resp(h,ota_take(h,ota_path),200,wrong)
    expect(dict.update_check_failed,325,405);assert(h.ctx.state.update_checked_at==111)
    h.activate(210,650);ota_resp(h,ota_take(h,ota_path),200,ota_doc(ota_ver))
    expect(dict.update_none,325,405);assert(h.ctx.state.update_checked_version==ota_ver)
    assert(h.ctx.state.update_checked_at==1234567 and not h.ctx.state.update_available)
    local newer='8.1.9'
    local offer=ota_doc(newer);offer.size=523918
    h.activate(210,650);ota_resp(h,ota_take(h,ota_path),200,offer)
    assert(h.ctx.state.update_available.version==newer)
    expect(dict.update_now,624,680);not_latest()
    local cached=h.ctx.state.update_available
    h.ctx.clock.now=function()return {epoch_sec=1234568} end
    h.activate(210,575);ota_resp(h,ota_take(h,ota_path),200,{})
    expect(dict.update_check_failed,355,490);expect(dict.update_now,624,680)
    assert(h.ctx.state.update_available==cached and h.ctx.state.update_checked_at==1234567,'retain offer and last good check')
    -- Download button starts package fetch, not the instructions. The instructions
    -- are reachable once the synthetic file actually passes stored length/hash.
    local bytes='XTAP'..string.rep('x',offer.size-4)
    h.ctx.files.read=function(_,n,offset,len)local b=h.files[n];return b and len and b:sub(offset+1,offset+len) or b end
    h.ctx.hash={sha256=function(_,s)assert(s==bytes);return string.rep('a',32) end}
    h.ctx.hex={encode=function(_,hash)assert(hash==string.rep('a',32));return string.rep('a',64) end}
    h.activate(210,650)
    -- This download starts immediately after a failed check of a cached offer.
    -- The entire status lane must belong exclusively to the active transfer.
    local lane=h.words(0,480,350,490)
    assert(lane==dict.update_downloading:format(0):gsub('%s*0%%$',''),lang..'/'..device..' overlapped OTA status: '..lane)
    assert(not h.ctx.state.update_ready,'download is not install')
    local path='/xtapp/YBX-'..newer..'.xtapp'
    local req=ota_take(h,path)
    local file='YBX-'..newer..'.xtapp'
    assert(req.opts.save.to=='files' and req.opts.save.name==file)
    h.files[file]='previous'
    req.fn(h.ctx,{ok=true,status=200,saved=false,err='limit_exceeded',bytes=#bytes,body=bytes:sub(1,131072)})
    h.draw()
    assert(h.files[file]=='previous' and not h.ctx.state.update_ready)
    h.activate(210,730);h.activate(210,650)
    req=ota_take(h,path)
    h.files[file]=bytes:sub(1,-2)
    req.fn(h.ctx,{ok=true,status=200,saved=true,bytes=#bytes,body=''})
    h.draw()
    assert(not h.files[file] and not h.ctx.state.update_ready)
    h.activate(210,730);h.activate(210,650)
    req=ota_take(h,path)
    h.files[file]=bytes
    req.fn(h.ctx,{ok=true,status=200,saved=true,bytes=#bytes,body=''});h.draw()
    assert(h.ctx.state.update_ready.file=='YBX-'..newer..'.xtapp')
    h.activate(210,730)
    expect(dict.update_install,575,643)
    h.activate(210,602)
    expect(dict.update_saved_hint,310,490)
    assert(not ota_take(h,'/xtapp/',true),'opening instructions must not redownload/install')
    h.ctx.files:remove(h.ctx.state.update_ready.file);h.activate(210,730)
    assert(not h.words(0,480,575,643):find(dict.update_install,1,true),'no instructions for a missing previously downloaded file')
  end
end
print('PASS: OTA real UI in 13 languages x Pro/Classic: never checked, pending, failure, confirmed current, newer, cached offer, download vs instructions')
do
  local h=fixture('X4 Pro','en',false);ota_open(h)
  local ms=100;h.ctx.clock.millis=function()return ms end;h.ctx.clock.now=function()return {epoch_sec=1234567}end
  h.activate(210,650);local old=ota_take(h,ota_path)
  ms=31000;h.tick();assert(h.words(0,480,325,405):find('Could not check',1,true))
  h.activate(210,650);local fresh=ota_take(h,ota_path)
  ota_resp(h,fresh,200,ota_doc('9.9.9'));ota_resp(h,old,200,ota_doc(ota_ver));ota_resp(h,fresh,200,ota_doc(ota_ver))
  assert(h.ctx.state.update_available.version=='9.9.9','stale response cannot clear verified newer')
  local stale=ota_doc('0.1.0')
  h.activate(210,575);ota_resp(h,ota_take(h,ota_path),200,stale)
  assert(h.ctx.state.update_available.version=='9.9.9' and h.words(0,480,355,490):find('Could not check',1,true))
  local req=h.ctx.net.request
  h.ctx.net.request=function()return nil,'io_error' end
  h.activate(210,575);assert(h.words(0,480,355,490):find('Could not check',1,true))
  h.ctx.net.request=req
  h.activate(210,575);local afterexit=ota_take(h,ota_path)
  h.restart();ota_resp(h,afterexit,200,ota_doc(ota_ver))
  assert(h.ctx.state.update_available.version=='9.9.9','callback from prior launch ignored')
  print('PASS: duplicate/late/current-vs-newer callback, older mirror, nil request, and app restart preserve last verified OTA record')
end

-- Simulate §07: scale only if one face contains every sample glyph; a
-- present but incompatible TTF returns a named handle with no .px.
for _,device in ipairs{'X4 Pro','X4 Classic'} do
  for _,c in ipairs{{'hy','Հայերեն','Armenian','Армянский',280,'Ֆ'},{'ka','ქართული','Georgian','Грузинский',365,'ჭ'}} do
    local tag,native,english,russian,y,missing=table.unpack(c)
    local mode='stock'
    local function cover(code,n,sample)
      if sample:find('Я',1,true) then return false end
      if mode=='error' then error('unavailable') end
      if mode=='stock' or tag~=code then return false end
      if mode=='partial' then return not sample:find(missing,1,true) end
      if mode=='sizes' then return n~=30 end
      return true
    end
    for _,sys in ipairs{'ru','en'} do
      mode='stock'
      local h=fixture(device,sys,false,{system=sys,cover=cover})
      h.load_catalog();h.activate(430,38);h.activate(230,455);h.activate(315,687)
      local saves=0;h.ctx.save_state=function() saves=saves+1;return true end
      local function name() return h.words(96,386,y-6,y+20) end
      local label=sys=='ru' and russian or english
      for _,unsupported in ipairs{'stock','partial','sizes','error'} do
        mode=unsupported;h.draw();assert(name()==label..' (TTF)',name())
        h.activate(200,y);assert(saves==0 and h.ctx.state.lang==sys)
        assert(h.words(40,440,405,535):find(label..':',1,true))
        h.key('back')
      end
      mode='compatible';h.draw();assert(name()==native)
      h.activate(200,y);assert(h.ctx.state.lang==tag and saves==1)
      assert(h.words(220,425,441,490)==native,'settings name')
      h.restart();h.load_catalog()
      assert(h.words(168,306,84,132)==readLocaleFixture(tag).catalog_tab_all)
      h.activate(430,38);mode='stock';h.draw()
      assert(h.words(40,440,405,535):find(label..':',1,true))
      assert(h.ctx.state.lang==tag);h.key('back');h.restart();local count=#h.pending;h.tick()
      assert(h.words(40,440,405,535):find(label..':',1,true))
      assert(h.ctx.state.lang==tag and #h.pending==count)
      h.key('back');h.load_catalog()
      assert(h.words(344,456,146,190)==locale[sys].filter)
      mode='compatible';h.restart();h.load_catalog()
      h.activate(430,38);h.activate(230,455);h.activate(162,687);h.activate(200,114)
      assert(h.ctx.state.lang=='en','can return to English')
    end
  end
end
print('PASS: HY/KA on X4 Pro and Classic: stock, partial face, unavailable size, font error, picker, persistence, fresh draw, restart and return')

-- Losing the preferred face *after* the picker is drawn cannot commit a
-- broken override. Missing size API still leaves a functional named face.
do
  local h=fixture('X4 Pro','en',false,{system='en'})
  h.load_catalog();h.tap(430,38);h.tap(230,455);h.tap(315,687)
  assert(h.words(96,386,274,300)=='Հայերեն')
  h.ctx.fonts.size=nil
  h.tap(200,280)
  assert(h.ctx.state.lang=='en' and h.words(40,440,405,535):find('Armenian:'))
  h.key('back');assert(h.words(96,386,359,385)=='Georgian (TTF)')
end

-- A guarded face disappears while a screen is open. Regenerate UI copy
-- without losing the operation, pending arguments or user input.
for _,tag in ipairs{'hy','ka'} do
  for _,scenario in ipairs{'search','empty','invalid','http','inflight','save','storage','request'} do
    local on=true
    local h=fixture('X4 Pro',tag,false,{system='en',cover=function() return on end})
    h.load_catalog()
    if scenario=='search' or scenario=='empty' then
      h.activate(238,753);h.activate(150,110)
      if scenario=='search' then
        h.tap(34,750);h.tap(35,540) -- 123, then 1
        assert(h.words(22,456,96,145)=='1')
      end
    elseif scenario=='invalid' then
      h.activate(373,38);h.reply('/catalog/',{items='not-a-list'})
    elseif scenario=='request' then
      h.ctx.net.request=function() return nil,'fixture % offline' end;h.tap(373,38)
    elseif scenario=='http' or scenario=='inflight' then
      h.tap(373,38)
      if scenario=='http' then
        local job=h.pending[#h.pending];assert(job.opts.url:find('/catalog/',1,true))
        job.fn(h.ctx,{status=418,body=h.ctx.json:encode({error='demo % detail'})})
        h.draw()
      end
    elseif scenario=='storage' then
      h.tap(430,38);h.tap(230,390);h.tap(230,190);h.tap(200,720)
    else
      h.tap(430,38);h.tap(230,455)
      h.ctx.save_state=function() return nil,'io_error' end
      h.tap(200,tag=='hy' and 365 or 280)
    end
    on=false;h.draw();assert(h.ctx.state.lang==tag)
    local notice=h.words(40,440,405,535)
    if scenario=='search' or scenario=='empty' then
      assert(h.words(76,440,18,70)=='Search YBX')
      if scenario=='search' then
        assert(h.words(22,456,96,145)=='1');h.tap(404,750)
        assert(h.pending[#h.pending].opts.url:find('&q=1',1,true))
      end
    elseif scenario=='invalid' then
      assert(notice=='The server sent an invalid book list.',notice)
    elseif scenario=='request' then
      assert(notice=='Could not send the request: fixture % offline',notice)
    elseif scenario=='http' then
      assert(notice=='Server error (HTTP 418): demo % detail',notice)
    elseif scenario=='inflight' then
      h.reply('/catalog/',{warnings={},items={}})
      assert(h.words(344,456,146,190)=='Filter')
    elseif scenario=='storage' then
      assert(h.words(24,456,444,640)=='This firmware cannot write downloads in parts.')
    else
      assert(notice=='Could not change language. The previous setting was kept.',notice)
    end
  end
end
print('PASS: 16 live fallback scenarios: search text & submit, errors incl. HTTP status and literal detail, in-flight callback, failed selection, storage')

-- Per-export TSV readback is manual and offline. Host mock uses a
-- deterministic token, not a claim to have hashed an official package.
for _,device in ipairs{'X4 Pro','X4 Classic'} do
  local h=fixture(device,'en',false)
  local reads,hashes,released,seen=0,0,0,{}
  local fault
  h.ctx.package.size=function(_,name)
    if name=='i18n-ka.tsv' and fault=='large' then return 36865 end
    return #testResource(name)
  end
  h.ctx.package.read=function(_,name)
    reads=reads+1
    local raw=testResource(name)
    if name=='i18n-ka.tsv' then
      if fault=='missing' then return nil,'not_found' end
      if fault=='short' then return raw:sub(1,-2) end
      if fault=='lf' then return raw:sub(1,-2)..' ' end
      if fault=='exception' then error('synthetic') end
    end
    return raw
  end
  h.ctx.hash={sha256=function(_,s)
    hashes=hashes+1
    assert(s:sub(-1)=='\n' and #s<=36864)
    if fault=='digest' then return 'bad' end
    return string.rep('x',32)
  end}
  h.ctx.hex={encode=function(_,s) assert(#s==32);return string.rep('78',32) end}
  local code={release=function() released=released+1 end}
  h.ctx.qr={encode=function(_,payload,opts)
    assert(#payload<=1024 and opts.size==400)
    if fault=='qr' then return nil,'limit_exceeded' end
    seen[#seen+1]=payload;return code
  end}
  h.load_catalog();h.activate(430,38);h.activate(225,393);h.activate(220,401)
  local pending=#h.pending
  assert(reads==0)
  h.activate(202,732)
  local payload=assert(seen[1])
  assert(payload:match('^YBX%-TSV1|%d+%.%d+%.%d+|'))
  local tags={}
  for tag,digest in payload:gmatch('|(%l%l)=(%x+)') do
    assert(not tags[tag] and digest==string.rep('78',32));tags[tag]=true
  end
  for tag in ('uk be uz ky tg hy ka az tk ro'):gmatch('%l%l') do assert(tags[tag]) end
  assert(reads==10 and hashes==10 and #h.pending==pending and h.images[code])
  h.draw();assert(reads==10)
  h.key('back');assert(released==1)
  for _,bad in ipairs{'large','missing','short','lf','exception','digest','qr'} do
    fault=bad;h.activate(202,732)
    assert(not h.images[code] and #seen==1 and #h.pending==pending)
    assert(h.words(40,440,405,535):find('TSV SHA-256:',1,true))
    h.key('back')
  end
  fault=nil;h.activate(202,732);assert(#seen==2);h.restart();assert(released==2)
end
print('PASS: manual TSV readback, QR bounds, no partial report, repeated draw, Back & leave')
