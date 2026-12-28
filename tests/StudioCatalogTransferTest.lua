-- Exercise the real app through host callbacks and ordinary touch actions.
local function fixture(persisted,options)
  options=options or {}
  local h={files=persisted or {},pending={},cancelled=0,time=0,objects={},serial=0,text={}}
  local function copy(v) if type(v)~='table' then return v end;local out={};for k,x in pairs(v)do out[k]=copy(x)end;return out end
  local function font(size)return {measure=function(_,s)return #s*size/2 end}end
  local store={read=function(_,n,o,l)local s=h.files[n];return s and l and s:sub((o or 0)+1,(o or 0)+l) or s end,
    size=function(_,n)return h.files[n] and #h.files[n]end,write=function(_,n,s)h.files[n]=s;return true end,
    remove=function(_,n)h.files[n]=nil;return true end,list=function()return {}end}
  local ctx={state={lang=options.lang or 'en',token=options.unpaired and '' or 'synthetic-token',downloads=options.downloads,event_owner=string.rep('a',32)},storage=store,files=store,
    clock={millis=function()return h.time end,now=function()return {epoch_sec=0}end},
    fonts={small=font(20),medium=font(24),large=font(30)},budget={extend=function()end},
    package={image=function()return {width=88,height=88}end},set_tick=function()end,invalidate=function()end,save_state=function()end,
    json={encode=function(_,v)h.serial=h.serial+1;local k='object:'..h.serial;h.objects[k]=copy(v);return k end,decode=function(_,s)return copy(h.objects[s])end},
    net={keep_wifi=function()end,request=function(_,opts,fn)local job={opts=opts,fn=fn};h.pending[#h.pending+1]=job;job.cancel=function()job.cancelled=true;h.cancelled=h.cancelled+1 end;return job end}}
  local env=setmetatable({},{__index=_G});assert(load(appSource,'YBX','t',env))()
  local g={clear=function()h.text={}end,line=function()end,rect=function()end,image=function()end,text=function(_,x,y,s)h.text[#h.text+1]=s end}
  h.ctx=ctx;h.env=env
  function h:draw()env.on_draw(ctx,g)end
  function h:tick(ms)self.time=self.time+(ms or 0);env.on_tick(ctx)end
  function h:tap(x,y)self:draw();env.on_input(ctx,{type='pointer',phase='up',gesture='tap',x=x,y=y});self:draw()end
  function h:reply(data,extra)
    local job=assert(table.remove(self.pending,1),'request expected');assert(not job.cancelled)
    local response={status=200,ok=true,headers={},body=ctx.json:encode(data)}
    for k,v in pairs(extra or {})do response[k]=v end
    job.fn(ctx,response);self:draw();return job
  end
  function h:contains(text)for _,s in ipairs(self.text)do if s:find(text,1,true)then return true end end;return false end
  env.on_load(ctx);h:draw();return h
end
local book={id='book-one',title='A book',author='Author'}
local h=fixture();h:tick();h:reply({items={book},warnings={yandex_books='slow'}})
assert(not h.files['ybx-cache.json'],'partial foreground must not persist a page')
assert(h:contains('sources'),'partial foreground must be explained on screen')
h:tap(370,30);assert(#h.pending==1,'partial page can immediately be retried')
h:reply({items={book},warnings={}})
local saved=h.ctx.json:decode(h.files['ybx-cache.json']);assert(saved.schema==2 and #saved.pages['reading|1|opds']==1)
print('PASS: partial foreground is visible but uncached; complete retry is persisted')
-- A cached complete page must survive a partial background refresh unchanged.
h.env.on_leave();h.env.on_load(h.ctx);h:tick()
assert(#h.pending==1,'cached page must revalidate in background')
h:reply({items={},warnings={'regional outage'}})
saved=h.ctx.json:decode(h.files['ybx-cache.json']);assert(#saved.pages['reading|1|opds']==1)
assert(h:contains('A book'),'background partial must keep the last complete page')
assert(h:contains('sources'))
print('PASS: partial background refresh keeps the complete cache and visible page')
-- Old caches have no evidence that source warnings were checked.
h.files['ybx-cache.json']=h.ctx.json:encode({owner=h.ctx.state.event_owner,pages={['reading|1']={book}},order={'reading|1'}})
h.env.on_leave();h.env.on_load(h.ctx);h:draw();assert(not h:contains('A book'),'legacy cache must be invalidated')
h:tick();h:reply({items={book}})
-- Start a native save using the actual catalogue row and Download button.
h:tap(100,250);h:tap(100,730)
local download=assert(h.pending[1]);assert(download.opts.save and download.opts.timeout_ms==60000)
h:tick(45000);assert(not download.cancelled,'60-second save must survive 35 seconds without visible growth')
local filename=download.opts.save.name;h.files[filename]='PK\3\4'
h:reply({}, {body='',saved=true,bytes=4,headers={['content-length']='4'}})
assert(#h.ctx.state.downloads==1,'late successful save must be accepted')
print('PASS: atomic native save completes after 45 seconds with no visible file growth')
-- A lost completion still cancels after the host deadline plus callback grace.
h=fixture();h:tick();h:reply({items={book}});h:tap(100,250);h:tap(100,730)
download=assert(h.pending[1]);h:tick(64999);assert(not download.cancelled)
h:tick(1);assert(download.cancelled and h.ctx.state.pending==nil)
local late=download.fn;late(h.ctx,{status=200,saved=true,headers={},body=''})
assert(#h.ctx.state.downloads==0,'completion after cancellation must be ignored')
print('PASS: lost completion times out at 65 seconds, clears pending state and ignores late callbacks')
-- An explicit user Cancel on the loader must stop the save and clear pending state.
h=fixture();h:tick();h:reply({items={book}});h:tap(100,250);h:tap(100,730)
download=assert(h.pending[1])
h:tap(240,728)
assert(download.cancelled,'user cancel must stop the request')
assert(h.ctx.state.pending==nil and #h.ctx.state.downloads==0,'user cancel must clear the pending file')
late=download.fn;late(h.ctx,{status=200,saved=true,headers={},body=''})
assert(#h.ctx.state.downloads==0,'a completion after user cancel must be ignored')
-- Leaving the app during a native save is equally safe.
h=fixture();h:tick();h:reply({items={book}});h:tap(100,250);h:tap(100,730)
download=assert(h.pending[1]);h.env.on_leave()
assert(download.cancelled and h.ctx.state.pending==nil,'leave must cancel and clear pending')
late=download.fn;late(h.ctx,{status=200,saved=true,headers={},body=''})
assert(#h.ctx.state.downloads==0,'a completion after leave must be ignored')
print('PASS: user cancel and leave stop a native save, clear pending state and ignore late callbacks')
-- Explicit pagination: page_size is the stride, limit stays the item count.
-- Every XTApp catalogue request must carry both; other endpoints keep the
-- server's legacy lookahead because they omit the marker.
local function assert_paged(url,kind)
  assert(type(url)=='string' and url:find('page_size=3',1,true) and url:find('limit=3',1,true),
    kind..' URL must carry explicit page_size=3 and limit=3: '..tostring(url))
end
local p=fixture();p:tick()
local catalogue=assert(p.pending[1],'catalogue must issue a request')
assert_paged(catalogue.opts.url,'catalogue')
assert(catalogue.opts.url:find('/catalog/all?kind=reading',1,true))
p:reply({items={book}})
-- Drive search through real UI callbacks: Search tab, search field, a letter, OK.
p:tap(240,760);p:tap(240,110);p:tap(30,540);p:tap(410,750)
local search_request=assert(p.pending[1],'search must issue a request')
assert_paged(search_request.opts.url,'search')
assert(search_request.opts.url:find('q=q',1,true),'search must keep its query')
-- Provider shelf through real UI callbacks: filter, provider, yandex, apply.
local provider=fixture();provider:tick();provider:reply({items={book}})
provider:tap(400,168);provider:tap(240,568);provider:tap(240,210);provider:tap(240,728)
local provider_request=assert(provider.pending[1],'provider shelf must issue a request')
assert_paged(provider_request.opts.url,'provider')
assert(provider_request.opts.url:find('/catalog?shelf=all',1,true))
print('PASS: catalogue, search and provider URLs carry page_size=3 and limit=3')
-- A partial Search page shows the same inline warning and must still have a
-- working header Refresh, preserving the query, shelf and page on retry.
p:reply({items={book},warnings={yandex_books='slow'}})
assert(p:contains('sources'),'partial search must show the inline warning')
p:tap(370,30)
local retry=assert(p.pending[1],'partial search needs a working header Refresh')
assert_paged(retry.opts.url,'search retry')
assert(retry.opts.url:find('q=q',1,true) and retry.opts.url:find('page=1',1,true),
  'search retry must preserve query, shelf and page')
p:reply({items={book},warnings={}})
assert(not p:contains('sources'),'complete retry clears the partial warning')
print('PASS: partial Search exposes a real header Refresh and retries with the query intact')
-- ui.catalog_partial belongs to the last shown page: restoring a complete
-- cached Reading page from the Library tab must clear a partial Search page's
-- stale warning while keeping the original complete book on screen.
local lib=fixture();lib:tick();lib:reply({items={book}})
assert(lib:contains('A book'),'complete Reading page must be on screen before navigating away')
lib:tap(240,760) -- Search tab
lib:tap(240,110) -- search field
lib:tap(30,540)  -- type a letter
lib:tap(410,750) -- OK -> search request
lib:reply({items={book},warnings={yandex_books='slow'}})
assert(lib:contains('sources'),'partial search must show the inline warning')
lib:tap(80,760) -- Library tab: fast-path restores the complete cached Reading page
assert(lib:contains('A book'),'restored Library must show the original complete book')
assert(not lib:contains('sources'),'restoring a complete cached page must clear the Search warning')
print('PASS: Library restores the complete cached Reading page without the stale Search warning')
-- A background recovery must not dismiss an unrelated modal error just because
-- the non-modal partial warning happens to be set.
local m=fixture()
m.files['ybx-cache.json']=m.ctx.json:encode({schema=2,owner=m.ctx.state.event_owner,pages={['reading|1|opds']={book}},order={'reading|1|opds'}})
m.env.on_leave();m.env.on_load(m.ctx);m:tick()
assert(#m.pending==1,'cached page must revalidate in background')
m:reply({items={book},warnings={'regional outage'}})
assert(m:contains('sources'),'partial background refresh must show the inline warning')
m:tap(370,30)
local failing=assert(m.pending[1]);m:reply({}, {status=500,body=''})
assert(m:contains('Server error'),'unrelated modal error must be visible')
m:tick(3000)
local background=assert(m.pending[1],'idle prefetch must revalidate the cached shelf')
assert_paged(background.opts.url,'background catalogue')
m:reply({items={book}})
assert(m:contains('Server error'),'background recovery must not clobber a modal error')
m:tap(240,728) -- dismiss the modal
-- Historical stable still follows its frozen source. A dedicated candidate
-- test checks the corrected recovery behind the modal below.
if not catalogHealthCandidate then
  assert(m:contains('sources'),'partial warning must survive until a real recovery')
end
m:tap(370,30)
m:reply({items={book},warnings={}})
assert(not m:contains('sources') and m:contains('A book'),'ordinary recovery clears the warning and keeps the page')
print('PASS: background recovery preserves modal errors and clears only the non-modal warning')

local sorted = fixture()
sorted:tick()
assert(sorted.pending[1].opts.url:find('sort=opds',1,true))
sorted:reply({items={book}})
sorted:tap(400,165)
sorted:tap(110,648)
sorted:tap(110,290)
sorted:tap(110,728)
local url=assert(sorted.pending[1]).opts.url
assert(url:find('sort=title',1,true) and url:find('page=1',1,true), url)
sorted:reply({items={book}})
sorted.env.on_leave()
sorted.env.on_load(sorted.ctx)
sorted:tick()
assert(sorted.ctx.state.sort=='title')
assert(sorted.pending[1].opts.url:find('sort=title',1,true))
print('PASS: filter selects title order from page one and retains it on restart')

for index,mode in ipairs({'opds','added','title','author','progress'}) do
  local screen=fixture()
  screen:tick();screen:reply({items={book}})
  screen:tap(400,165);screen:tap(110,648)
  screen:tap(110,138+(index-1)*76);screen:tap(110,728)
  assert(screen.ctx.state.sort==mode)
  if mode~='opds' then assert(screen.pending[1].opts.url:find('sort='..mode,1,true)) end
end
print('PASS: each OPDS order is selectable through the library filters')

-- A native save may report success without placing the requested file at its target.
-- Two unrelated EPUBs can have the same byte length; length is not book identity.
local function marked_book(mark) return 'PK\3\4'..string.rep(mark,128) end
local older,wanted=marked_book('A'),marked_book('B')
for _,can_stream in ipairs({true,false}) do
  local x=fixture()
  x.files['Another.epub']=older
  function x.ctx.files:list() return {{name='Another.epub',size=#older}} end
  if can_stream then x.ctx.files.append=function(_,n,data) x.files[n]=(x.files[n] or '')..data;return true end end
  x:tick();x:reply({items={{id='wanted',title='Wanted',author='B'}}})
  x:tap(100,250);x:tap(100,730)
  local req=assert(x.pending[1]);local target=req.opts.save.name
  x:reply({}, {body='',saved=true,bytes=#wanted,headers={['content-length']=tostring(#wanted)}})
  assert(#x.ctx.state.downloads==0 and x.files[target]~=older,'never register a different same-size book')
  assert(x.files['Another.epub']==older,'leave existing books untouched')
  if can_stream then
    local retry=assert(x.pending[1],'retry requested book')
    assert(retry.opts.url==req.opts.url and not retry.opts.save)
    x:reply({}, {body=wanted,bytes=#wanted,headers={['content-length']=tostring(#wanted)}})
    assert(#x.ctx.state.downloads==1 and x.ctx.state.downloads[1].id=='wanted' and x.files[target]==wanted)
  else
    assert(#x.pending==0 and not x.files[target] and not x.ctx.state.pending,'cannot identify or stream: stop cleanly')
  end
end
-- If the one streaming retry cannot write either, its callback must not start
-- a second native request or clear state owned by a newer request.
local x=fixture()
function x.ctx.files:append() return nil,'quota' end
x:tick();x:reply({items={{id='wanted',title='Wanted',author='B'}}})
x:tap(100,250);x:tap(100,730)
local original=x.pending[1].opts.url
x:reply({}, {body='',saved=true,bytes=#wanted,headers={['content-length']=tostring(#wanted)}})
assert(x.pending[1] and x.pending[1].opts.url==original and not x.pending[1].opts.save)
x:reply({}, {body=wanted,bytes=#wanted,headers={['content-length']=tostring(#wanted)}})
assert(#x.pending==0 and #x.ctx.state.downloads==0 and not x.ctx.state.pending,'failed retry must finish without a third transfer')
assert(x:contains('Try again'),'keep retry under user control')
print('PASS: no unrelated same-size file adoption, exact-book streaming retry, clean no-stream failure')

local function checked_metadata(change_author)
  local x=fixture()
  local id='metadata-only'
  x:tick();x:reply({items={{id=id,title='Title',author='Old Author',description='Old blurb',percent=42}}})
  x.env.on_leave();x.env.on_load(x.ctx);x:tick()
  x:reply({items={{id=id,title='Title',author=change_author and 'New Author' or 'Old Author',description='New blurb',percent=42}}})
  assert(x:contains(change_author and 'New Author' or 'Old Author'),'show current author without leaving the shelf')
  x:tap(100,250)
  assert(x:contains('New blurb'),'show current description upon opening the row')
end
checked_metadata(true);checked_metadata(false)
print('PASS: title/progress unchanged; author-only and description-only updates visible in shelf/detail')

-- Real Studio entry, pointer, keys and ticks; local-only data. The wire mock
-- answers the public pairing/catalog endpoints, never a real account.
do
  local function step(h,k) h:draw();h.env.on_input(h.ctx,{type='key',key=k,phase='up'});h:draw() end
  local function issuance(h) return h:reply({device_code='synthetic',user_code='SAMPLE42',expires_in=10,interval=5}) end
  local function fresh()return fixture(nil,{unpaired=true})end
  local e=fresh();e:tick();assert(#e.pending==1 and e.pending[1].opts.url:find('/auth/device',1,true))
  e:tick(1000);assert(#e.pending==1,'idle should request one code')
  issuance(e);assert(e:contains('SAMPLE42'))
  e:tick(9999);e:draw();assert(e:contains('SAMPLE42'))
  e:tick(1);e:draw();assert(not e:contains('SAMPLE42') and e:contains('Get a new code') and #e.pending==0)
  e:tap(200,645);assert(#e.pending==1);issuance(e)
  e:tap(200,726);assert(e.pending[1].opts.url:find('/auth/token',1,true))
  e:tick(10001);e:reply({access_token='synthetic-fresh'})
  assert(e.ctx.state.token=='synthetic-fresh' and #e.pending==1)
  assert(e.pending[1].opts.url:find('/catalog/all',1,true))
  e:reply({items={{id='one',title='A new book'}},warnings={}});assert(e:contains('A new book') and not e:contains('Connect YBX'))
  local s=fresh();s:tap(430,36);s:tick();assert(#s.pending==0 and s:contains('Account'),'manual settings before first tick not interrupted')
  local o=fixture(nil,{unpaired=true,downloads={{id='a',title='Offline book',file='book-1.epub'}}});o:tick();assert(#o.pending==0);o:tap(200,726);assert(o:contains('Offline book'))
  local n=fixture(nil,{unpaired=true,lang='ru'});n.ctx.reader={summary=function()return {today_sec=600} end,books=function()return {}end}
  n:tap(430,36);n:tap(120,263);assert(n:contains('Всего: —') and n:contains('Сегодня: 10 мин') and not n:contains('0 дн.'))
  n.ctx.reader.summary=function()return {total_sec=0,streak_days=0,today_sec=0} end;n:draw()
  assert(n:contains('Всего: 0 мин') and n:contains('Сегодня: 0 мин') and n:contains('0 дн.'))
  print('PASS: primary pairing, non-interruption, expiry/renewal/late ACK, direct catalog, local offline and partial/true-zero RU stats')
end

-- Only source-only paged candidates include the page-health overlay. Historical
-- stable sources are immutable receipts and continue running the same base tests.
if catalogHealthCandidate then
  local failures={}
  local function check(name,run)
    local ok,err=pcall(run)
    if ok then print('PASS: catalog health '..name)
    else failures[#failures+1]=name..': '..tostring(err); print('FAIL: catalog health '..failures[#failures]) end
  end
  local function b(id,title)return {id=id,title=title,author='Author'} end
  local function warn() return {uploaded='unavailable'} end
  local function cached(h,owner,book)
    h.files['ybx-cache.json']=h.ctx.json:encode({schema=2,owner=owner,pages={['reading|1|opds']={book}},order={'reading|1|opds'}})
  end
  local function body(h,data) return {status=200,ok=true,headers={},body=h.ctx.json:encode(data)} end
  local function reading(job) return job.opts.url:find('/catalog/all?kind=reading',1,true)~=nil end
  check('auth failure stops idle retries and manual refresh clears status',function()
    local h=fixture();h:tick()
    h:reply({items={book},warnings={'litres'},warning_reasons={litres='reconnect'}})
    assert(h:contains('Reconnect LitRes') and h:contains('A book'))
    assert(not h.files['ybx-cache.json'])
    h:tick(3000)
    assert(not h.pending[1] or not reading(h.pending[1]))
    if h.pending[1] then h:reply({items={book}}) end
    h:tap(370,30);assert(reading(h.pending[1]));h:reply({items={book}})
    assert(not h:contains('Reconnect') and h:contains('A book'))
  end)
  check('temporary failure retries and mixed status does not lose recovery',function()
    local h=fixture();h:tick()
    h:reply({items={book},warnings={'wb_books','litres'},warning_reasons={wb_books='timeout',litres='reconnect'}})
    assert(h:contains('Reconnect LitRes +1'))
    h:tick(3000);assert(reading(h.pending[1]))
    h:reply({items={book},warnings={'wb_books'},warning_reasons={wb_books='timeout'}})
    assert(h:contains('WB: Timed out'))
    h:tick(1000);h:reply({items={book}});assert(not h:contains('Timed out'))
  end)
  check('direct sources render notices instead of downloadable books',function()
    for _,case in ipairs{{60,'ybx-connect-books','yandex_books'},{145,'ybx-connect-wb','wb_books'},{211,'ybx-connect-litres','litres'}} do
      local h=fixture();h:tick();h:reply({items={book}});h:tap(case[1],165)
      assert(h.pending[1].opts.url:find('source_status=1',1,true))
      h:reply({items={{id=case[2],title='Reauthorize',description='Open sources'}},
        warnings={case[3]},warning_reasons={[case[3]]='reconnect'}})
      assert(h:contains('Reauthorize') and h:contains('Open sources'))
      h:tap(210,264);assert(not h:contains('Download'))
    end
  end)
  check('manual transient error replaces auth card and rearms idle recovery',function()
    for _,code in ipairs{502,503,504} do
      local h=fixture();h:tick();h:reply({items={book}});h:tap(145,165)
      h:reply({items={{id='ybx-connect-wb',title='Reauthorize'}},
        warnings={'wb_books'},warning_reasons={wb_books='reconnect'}})
      assert(h:contains('Reauthorize'))
      h:tap(370,30);h:reply({},{status=code,ok=false})
      h.env.on_input(h.ctx,{type='key',key='back',phase='up'});h:draw()
      assert(not h:contains('Reauthorize'))
      h:tick(3000)
      assert(h.pending[1] and h.pending[1].opts.url:find('/wb/catalog?',1,true))
      h:reply({items={book}});assert(h:contains('A book'))
    end
  end)
  check('empty auth failure does not become an empty successful shelf',function()
    local h=fixture();h:tick()
    h:reply({items={},error='library_sources_unavailable',warnings={'litres'},warning_reasons={litres='reconnect'}},
      {status=503,ok=false})
    assert(h:contains('Reconnect LitRes'))
  end)
  check('complete result behind unrelated modal',function()
    local h=fixture();cached(h,h.ctx.state.event_owner,book)
    h.env.on_leave();h.env.on_load(h.ctx);h:tick()
    h:reply({items={book},warnings=warn()});assert(h:contains('sources'))
    h:tap(370,30);h:reply({}, {status=500,body=''})
    assert(h:contains('Server error'))
    h:tick(3000);assert(reading(assert(h.pending[1])))
    local recovered=b('recovered','Recovered book');h:reply({items={recovered}})
    assert(h:contains('Server error'),'recovery must preserve the modal')
    h:tap(240,728)
    assert(not h:contains('sources') and h:contains('Recovered book'),'complete matching response must clear warning and update rows')
  end)
  check('foreground partial invalidates fresh and does not persist',function()
    local h=fixture();h:tick();h:reply({items={book}})
    local before=h.files['ybx-cache.json']
    local partial=b('partial','Partial book')
    h:tap(370,30);h:reply({items={partial},warnings=warn()})
    assert(h:contains('sources') and h:contains('Partial book'))
    assert(h.files['ybx-cache.json']==before,'partial must not be saved')
    h:tick(3000)
    assert(reading(assert(h.pending[1])),'complete earlier in session must not suppress retry')
    h:reply({items={book}})
    assert(not h:contains('sources') and h:contains('A book'))
  end)
  check('return to affected cached page, per-source success and late cancelled response',function()
    local h=fixture();h:tick();h:reply({items={book}})
    h:tap(370,30);h:reply({items={b('partial','Partial book')},warnings=warn()})
    h:tick(3000);local cancelled=assert(table.remove(h.pending,1));assert(reading(cancelled))
    h:tap(70,166);assert(cancelled.cancelled,'foreground provider switch cancels background')
    local provider=assert(h.pending[1]);assert(provider.opts.url:find('/catalog?shelf=all',1,true))
    h:reply({items={b('provider','Provider book')}})
    assert(h:contains('Provider book') and not h:contains('sources'))
    cancelled.fn(h.ctx,body(h,{items={b('wrong','Late wrong book')}}));h:draw()
    assert(h:contains('Provider book') and not h:contains('Late wrong book'))
    h:tap(70,108)
    assert(h:contains('A book') and h:contains('sources'),'cached last complete page must retain known incomplete status')
    assert(reading(assert(h.pending[1])))
    h:reply({items={b('new','Recovered book')}})
    assert(h:contains('Recovered book') and not h:contains('sources'))
  end)
  check('off-screen partial must follow only its own cached page',function()
    local h=fixture();cached(h,h.ctx.state.event_owner,book)
    h.env.on_leave();h.env.on_load(h.ctx);h:tick();assert(reading(assert(h.pending[1])))
    h:tap(240,760) -- Search tab without issuing its own request
    local before=h.files['ybx-cache.json']
    h:reply({items={},incomplete=true})
    assert(not h:contains('sources'),'not a warning about Search')
    assert(h.files['ybx-cache.json']==before)
    h:tap(80,760)
    assert(h:contains('A book') and h:contains('sources'))
    assert(reading(assert(h.pending[1])))
    h:reply({items={book},warnings={}})
    assert(not h:contains('sources'))
  end)
  check('complete result while viewing details updates list on return only',function()
    local h=fixture();h:tick();h:reply({items={book}})
    h:tap(370,30);h:reply({items={book},warnings=warn()})
    h:tick(3000);assert(reading(assert(h.pending[1])))
    h:tap(100,250)
    assert(h:contains('Download'),'detail screen is open')
    h:reply({items={b('new','Recovered book')}})
    assert(h:contains('Download'),'background recovery cannot close the detail screen')
    h:tap(24,30)
    assert(h:contains('Recovered book') and not h:contains('sources'),'return must show the exact complete list')
  end)
  check('synchronous cancellation callback is fenced before invocation',function()
    local h=fixture();cached(h,h.ctx.state.event_owner,book)
    h.env.on_leave();h.env.on_load(h.ctx);h:tick()
    local old=assert(table.remove(h.pending,1));assert(reading(old))
    local before=h.files['ybx-cache.json']
    old.cancel=function()
      old.cancelled=true
      old.fn(h.ctx,body(h,{items={b('late','Wrong cancelled page')}}))
    end
    h:tap(70,166)
    assert(old.cancelled and h.files['ybx-cache.json']==before,'cancelled result must not persist')
    assert(h.pending[1].opts.url:find('/catalog?shelf=all',1,true))
    h:reply({items={b('provider','Provider book')}})
    assert(h:contains('Provider book'))
  end)
  check('late old owner callback cannot pass reset numeric generation',function()
    local h=fixture();cached(h,h.ctx.state.event_owner,book)
    h.env.on_leave();h.env.on_load(h.ctx);h:tick()
    local old=assert(table.remove(h.pending,1));assert(reading(old))
    h.env.on_leave();assert(old.cancelled)
    h.ctx.state.event_owner=string.rep('b',32);h.ctx.state.token='other-synthetic-token'
    local other=b('other','Other account book')
    cached(h,h.ctx.state.event_owner,other)
    h.env.on_load(h.ctx);h:tick()
    assert(reading(assert(h.pending[1])))
    local before=h.files['ybx-cache.json']
    old.fn(h.ctx,body(h,{items={book},warnings=warn()}));h:draw()
    assert(h:contains('Other account book') and not h:contains('sources'),'late old owner partial must not mark new page')
    old.fn(h.ctx,body(h,{items={book}}));h:draw()
    assert(h.files['ybx-cache.json']==before and h:contains('Other account book') and not h:contains('A book'),'late old owner complete must not replace new cache')
    old.fn(h.ctx,{status=401,body='',headers={}});h:draw()
    assert(h.ctx.state.token=='other-synthetic-token','late old owner authorization failure must not sign out the new one')
    h:reply({items={other}})
    assert(h:contains('Other account book') and not h:contains('sources'))
  end)
  check('verified recovery rearms a new failure episode, never loops on partials',function()
    local h=fixture();cached(h,h.ctx.state.event_owner,book)
    h.env.on_leave();h.env.on_load(h.ctx);h:tick()
    h:reply({items={book},warnings=warn()})
    h:tick(3000);assert(reading(assert(h.pending[1])));h:reply({items={book},warnings=warn()})
    h:tick(1000);assert(reading(assert(h.pending[1])));h:reply({items={book}})
    assert(not h:contains('sources'))
    h:tap(370,30);h:reply({items={book},warnings=warn()})
    h:tick(3000);assert(reading(assert(h.pending[1])),'complete response must rearm new episode')
    h:reply({items={book},warnings=warn()})
    h:tick(1000);assert(reading(assert(h.pending[1])));h:reply({items={book},warnings=warn()})
    h:tick(1000);assert(not reading(assert(h.pending[1])),'at most two scheduled retries without a complete result')
    assert(h:contains('sources'),'real partial must remain visible after exhausting the budget')
    h:reply({items={b('all-other','Another shelf')}})
    h:tick(1000)
    assert(not h.pending[1] or not reading(h.pending[1]),'complete unrelated page must not rearm the exhausted affected page')
    assert(h:contains('sources'))
  end)
  check('new pairing resets old owner retry budget without app reload',function()
    local h=fixture();h:tick();h:reply({items={book},warnings=warn()})
    h:tick(3000);assert(reading(assert(h.pending[1])));h:reply({items={book},warnings=warn()})
    h:tick(1000);assert(reading(assert(h.pending[1])));h:reply({items={book},warnings=warn()})
    local prior=h.ctx.state.event_owner
    h:tap(370,30);h:reply({}, {status=401,body=''})
    assert(h.ctx.state.token=='')
    h:tap(200,645);assert(h.pending[1].opts.url:find('/auth/device',1,true))
    h:reply({device_code='synthetic-repair',user_code='OTHER42',expires_in=10,interval=5})
    h:tap(200,726);assert(h.pending[1].opts.url:find('/auth/token',1,true))
    h:reply({access_token='synthetic-new-owner'})
    assert(h.ctx.state.token=='synthetic-new-owner' and h.ctx.state.event_owner~=prior)
    assert(reading(assert(h.pending[1])))
    h:reply({items={b('other','New account')},warnings=warn()})
    h:tick(3000);assert(reading(assert(h.pending[1])),'previous owner exhausted budget must not follow new owner')
    h:reply({items={b('other','New account')}})
    assert(not h:contains('sources'))
  end)
  check('displayed later page has priority and its own bounded budget',function()
    local h=fixture();h:tick()
    local list={book,b('two','Two'),b('three','Three')}
    h:reply({items=list})
    h:tap(316,684)
    local function page2(job)return reading(job) and job.opts.url:find('page=2&',1,true)~=nil end
    assert(page2(assert(h.pending[1])),'next page must be requested')
    h:reply({items={b('four','Four')},warnings=warn()})
    h:tick(3000);assert(page2(assert(h.pending[1])),'displayed partial page, not another shelf/page')
    h:reply({items={b('four','Four')},warnings=warn()})
    h:tick(1000);assert(page2(assert(h.pending[1])));h:reply({items={b('four','Four')},warnings=warn()})
    h:tick(1000);assert(not page2(assert(h.pending[1])),'later page also capped at two scheduled attempts')
    assert(h:contains('sources'))
  end)
  check('rate-limited idle ticks do not spend a page retry budget',function()
    local h=fixture();h:tick();h:reply({items={book},warnings=warn()})
    h:tap(370,30);h:reply({}, {status=429,headers={['retry-after']='10'},body=''})
    h:tick(3000);assert(#h.pending==0)
    h:tick(1000);assert(#h.pending==0)
    h:tick(6000);assert(reading(assert(h.pending[1])),'no attempted request during cooldown, so budget is still available')
    h:reply({items={book}})
    h:tap(240,728)
    assert(not h:contains('sources'))
  end)
  check('one terminal quiet callback cannot erase a genuine partial',function()
    local h=fixture();cached(h,h.ctx.state.event_owner,book)
    h.env.on_leave();h.env.on_load(h.ctx);h:tick()
    local job=h:reply({items={book},warnings=warn()})
    local before=h.files['ybx-cache.json']
    job.fn(h.ctx,body(h,{items={b('late','Wrong duplicate result')}}));h:draw()
    assert(h:contains('sources') and not h:contains('Wrong duplicate result') and h.files['ybx-cache.json']==before,
      'duplicate terminal callback cannot change the confirmed partial result')
  end)
  if #failures>0 then error(table.concat(failures,' / ')) end
end
