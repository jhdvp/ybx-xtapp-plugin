-- Run with Lua 5.3+ against a complete staged profile; second argument defaults to 32 old books.
-- Host callbacks and touch targets are real app code. Only firmware, HTTP and storage are faked.
local root=assert(arg[1],'pass a staged app directory');local old=tonumber(arg[2]) or 32
local mode=arg[3] or 'crosspoint';assert(mode=='crosspoint' or mode=='stock')
local stock=mode=='stock';local studio=root:find('ybx-studio',1,true)~=nil
assert(old>=1 and old<=32);local last=old+1
package.path=root..'/?.lua;'..package.path
local function copy(t) if type(t)~='table' then return t end;local o={};for k,v in pairs(t) do o[k]=copy(v) end;return o end
local function book(i) return {id=('book-%02d'):format(i),title=('Book %02d'):format(i),author='Author'} end
local shared={};local json={}
-- Canonical JSON for fixture values; decode yields a new object (never an alias).
local function js(v)
  if type(v)=='string' then return '"'..v:gsub('[%z\1-\31\\"]',function(c)
    return c=='"' and '\\"' or c=='\\' and '\\\\' or ('\\u%04x'):format(c:byte())
  end)..'"' end
  if type(v)~='table' then return tostring(v) end
  local a={};if #v>0 then for i=1,#v do a[i]=js(v[i]) end;return '['..table.concat(a,',')..']' end
  for k,x in pairs(v) do a[#a+1]=js(tostring(k))..':'..js(x) end;table.sort(a);return '{'..table.concat(a,',')..'}'
end
function json:encode(v)local s=js(v);shared[s]=copy(v);return s end
function json:decode(s)return copy(shared[s])end
local function storage()
  local data={};return {data=data,read=function(_,n,o,l)local s=data[n];if s and l then return s:sub(1+(o or 0),(o or 0)+l)end;return s end,
    write=function(_,n,s)data[n]=s;return true end,size=function(_,n)return data[n] and #data[n] end,
    append=function(_,n,s)assert(#s<=262144);data[n]=(data[n] or '')..s;return true end,
    remove=function(_,n)data[n]=nil;return true end,list=function()local a={};for k,v in pairs(data)do a[#a+1]={name=k,size=#v}end;return a end}
end
local state={kosync_key='kosync_fixture',lang='en',token='cp_fixture',downloads={},event_owner=('a'):rep(32)}
local sd,epubs=storage(),storage();local oldFiles={}
for i=1,old do local b=book(i);b.file=('original-%02d.epub'):format(i);state.downloads[i]=b
  oldFiles[b.file]='PK\3\4original:'..b.id;epubs:write(b.file,oldFiles[b.file])
end
local pages={items={book(last),book(last+1)}};local bytes='PK\3\4new EPUB payload'
local recent={}
local env,ctx,opened,net,drawn=nil,nil,{},nil,{}
local function font(size)return {size=size,measure=function(_,s)return (utf8.len(s) or #s)*size/2 end}end
local graphics={clear=function()drawn={}end,line=function()end,rect=function()end,image=function()end,
  text=function(_,x,y,s)drawn[#drawn+1]=s end}
local function boot()
  if env then env.on_leave() end;net=nil
  -- Modules must not carry their index or caches across a cold reader restart.
  for name in pairs(package.loaded)do if name:match('^app%.')then package.loaded[name]=nil end end
  env=setmetatable({},{__index=_G});local code=appSource and assert(load(appSource,'@index.lua','t',env)) or assert(loadfile(root..'/index.lua','t',env));code()
  ctx={crosspoint_reader_events=not stock or nil,state=copy(state),json=json,storage=sd,files=epubs,
    fonts={small=font(20),medium=font(24),large=font(30)},package={image=function()return {width=88,height=88}end},
    budget={extend=function()end},clock={millis=function()return 0 end,now=function()return {epoch_sec=0}end},
    set_tick=function()end,invalidate=function()end,save_state=function(self)state=copy(self.state)end,
    system={can_open=function(_,target,opts)return target=='file' and (not opts or epubs:size(opts.name)~=nil)end,
      open=function(_,target,opts)assert(target=='file' and epubs:size(opts.name));opened[#opened+1]=opts.name;return true end},
    random={uuid=function()return '01234567-0123-4123-8123-0123456789ab' end},
    hash={md5=function(_,s)if s==oldFiles['original-01.epub'] then return ('1'):rep(32)
        elseif s==bytes then return ('2'):rep(32)else error('unexpected synthetic hash input')end end},
    reader=stock and studio and {books=function()return recent end} or nil,
    net={keep_wifi=function()end,request=function(_,opts,fn)
      assert(not net or net.cancelled,'overlapping unexpected request: '..opts.url)
      local r={opts=opts,fn=fn,cancel=function(self)self.cancelled=true end};net=r;return r end}}
  env.on_load(ctx)
end
local function controls()
  env.on_draw(ctx,graphics);for i=1,80 do local k,v=debug.getupvalue(env.on_input,i);if k=='buttons'then return v end;if not k then break end end;error('missing touch map')
end
local function has(name)for _,b in ipairs(controls())do if b.label==name then return b end end end
local function click(name)local b=has(name);if not b then local labels={};for _,x in ipairs(controls())do labels[#labels+1]=x.label end
    error('no button "'..name..'": '..table.concat(labels,' | ')..' / '..table.concat(drawn,' ')) end
  env.on_input(ctx,{type='pointer',gesture='tap',phase='up',x=b.x+b.w/2,y=b.y+b.h/2})
end
local function expect(path)
  assert(net and not net.cancelled and net.opts.url:find(path,1,true),'expected HTTP '..path..'; got '..(net and net.opts.url or 'none'))
  return net.opts
end
local function reply(data,status,headers,raw)local r=assert(net);net=nil;r.fn(ctx,{status=status or 200,headers=headers or {},ok=true,body=raw or json:encode(data)})end
local function loadcatalog()
  env.on_tick(ctx)
  if net and net.opts.url:find('/catalog',1,true) then reply(pages) end
end
local function enterDevice()
  if not has('On device') then if has('Back to library')then click('Back to library')else click('Back')end end
  click('On device')
end
local function toPage(n)for _=2,math.ceil(n/3)do click('Next page')end end
local function allBooks(n)
  enterDevice()
  for i=1,n do
    if i>1 and i%3==1 then click('Next page')end
    assert(has(book(i).title),'missing visible row '..i)
  end
  assert(not has('Next page'),'unexpected extra page')
  for i=math.ceil(n/3),2,-1 do click('Previous page')end
  assert(has(book(1).title),'return to first page')
end
local function download()
  click(book(last).title);click('Download')
  local opts=expect('/books/'..book(last).id..'/download');if stock then assert(opts.save and opts.save.to=='files');epubs:write(opts.save.name,bytes) elseif opts.on_data then opts.on_data(ctx,bytes) end;reply({},200,{['content-length']=tostring(#bytes)},opts.on_data and '' or bytes)
  assert(json:decode(expect('/events').body).event=='book.downloaded');reply({},204)
end
local function catalogFromDevice()
  click('All books');if net and net.opts.url:find('/catalog',1,true)then reply(pages)end
end
local function sync(i)
  local b=book(i);click(b.title);local before=#opened;click('Read');assert(#opened==before+1,'reader did not open '..b.id)
  local file=opened[#opened];assert(epubs:read(file)==(i==last and bytes or oldFiles[file]),'wrong open file: '..file)
  if stock then
    recent={{id='native-reader-'..i,title=b.title,author=b.author,percent=20+i}}
    boot();loadcatalog();if not net then env.on_tick(ctx)end
    if studio then
      local opts=expect('/kosync/syncs/progress');local data=json:decode(opts.body)
      assert(opts.method=='PUT' and data.document==(i==last and ('2'):rep(32) or ('1'):rep(32)))
      assert(data.progress==('%.2f'):format(20+i) and data.percentage==(20+i)/100 and not data.duration,'wrong native position')
      if old==32 then
      local S=require('app.sync');local before=assert(S.head(ctx))
      reply({},429);assert(S.head(ctx).id==before.id and S.pending(ctx)==1,'429 lost local report')
      boot();loadcatalog();if not net then env.on_tick(ctx)end; S=require('app.sync')
      local retried=json:decode(expect('/kosync/syncs/progress').body)
      assert(retried.document==data.document and retried.progress==data.progress and S.head(ctx).id==before.id,'retry changed identity')
      -- Force lost local ACK persistence after an actual 200 handler. All data
      -- in this runner are synthetic. Restore the card and retry after restart.
      local write=sd.write
      sd.write=function(self,k,v)if k:find('ybx-pos-',1,true) then return nil,'quota' end;return write(self,k,v) end
      reply({document=data.document,timestamp=1794222012},200);assert(S.head(ctx).id==before.id and S.sent(ctx)[before.document]~=before.progress,'failed card ACK lost pending')
      sd.write=write;boot();loadcatalog();if not net then env.on_tick(ctx)end; S=require('app.sync')
      local final=json:decode(expect('/kosync/syncs/progress').body)
      assert(final.document==data.document and final.progress==data.progress)
      reply({document=data.document,timestamp=1794222012},200);assert(S.pending(ctx)==0 and S.sent(ctx)[data.document]==data.progress,'good ACK not committed')

      else reply({document=data.document,timestamp=1794222012},200) end
    else assert(not net,'Legacy stock must not fabricate a reading event') end
    return file
  end
  sd:write('reader-events.jsonl',json:encode({event='reader.session',event_id='ab1234-'..i,owner=state.event_owner,
    file=file,ts=1794222012,doc=('c'):rep(32),start=1794222000,duration=12,progress_bp=100+i})..'\n')
  -- A real reader leaves and reopens XTApp; no in-memory state may cross that boundary.
  boot();loadcatalog();if not net then env.on_tick(ctx)end
  local data=json:decode(expect('/events').body)
  assert(data.event=='reader.session' and data.book_id==b.id and data.progress_bp==100+i and data.duration==12,'wrong reader report')
  reply({},204);assert(sd:read('reader-events.jsonl')=='','acked event not consumed')
  return file
end
boot();loadcatalog();download()
allBooks(last)
boot();loadcatalog();allBooks(last)
local firstFile=sync(1)
enterDevice();toPage(last);local newFile=sync(last)
assert(firstFile=='original-01.epub')
enterDevice();toPage(last);click(book(last).title);click('Book actions');click('Remove download');click('Remove download')
assert(not epubs:size(newFile),'file survived confirmed deletion')
boot();loadcatalog();allBooks(old)
-- No physical 32 MiB file is created: Legacy receives chunks; Studio receives the entire response.
local append=epubs.append;local seen=0;epubs.append=function(_,_,s)seen=seen+#s;return true end
catalogFromDevice();click(book(last+1).title);click('Download')
local huge=expect('/books/'..book(last+1).id..'/download');local transfer=net
local block='PK\3\4'..('x'):rep(131072-4)
if stock then
  assert(huge.save and huge.save.to=='files');local f=huge.save.name;epubs:write(f,'PK\3\4')
  local size=epubs.size;epubs.size=function(self,n)return n==f and 33554433 or size(self,n)end
  reply({},200,{['content-length']='33554433'},'')
  epubs.size=size;assert(not epubs:read(f),'oversize native partial retained')
elseif huge.on_data then for _=1,256 do huge.on_data(ctx,block)end
assert(seen==33554432,'exactly 32 MiB must reach the append boundary');huge.on_data(ctx,'!')
else reply({},200,{},block:rep(256)..'!');assert(seen==0,'oversized whole response must not be written') end
epubs.append=append;assert((stock or transfer.cancelled) and not ctx.state.pending,'oversized transfer must cancel and clear partial')
boot();loadcatalog();allBooks(old);catalogFromDevice();download();allBooks(last)
boot();loadcatalog();allBooks(last)
for f,original in pairs(oldFiles)do assert(epubs:read(f)==original,'original bytes changed: '..f)end
print(('PASS: %s: %d old → %d, cold restart, page traversal, first/last open + expected sync capability, remove/redownload, original bytes retained, 32 MiB+1 rejected'):format(root..'/'..mode,old,last))

-- Full GUI recovery scenarios. Each starts at the same old inline library,
-- not a mutated clone of the prior test. Cold boot always invokes on_leave.
local function reset()
  if env then env.on_leave()end;env=nil;net=nil;opened={};recent={}
  state={kosync_key='kosync_fixture',lang='en',token='cp_fixture',downloads={},event_owner=('a'):rep(32)}
  sd,epubs=storage(),storage();oldFiles={}
  for i=1,old do local b=book(i);b.file=('original-%02d.epub'):format(i);state.downloads[i]=b
    oldFiles[b.file]='PK\3\4original:'..b.id;epubs:write(b.file,oldFiles[b.file])
  end
  boot();loadcatalog()
end
local function preserved(skip)
  assert(ctx.state.token=='cp_fixture' and ctx.state.event_owner==('a'):rep(32),'account changed')
  for f,original in pairs(oldFiles)do if f~=skip then assert(epubs:read(f)==original,'original bytes changed: '..f)end end
end
local function oldProgress()
  if not stock then
    assert(sd:read('original-01.epub.track')==state.event_owner)
    local map=json:decode(sd:read('reader-books.json'))
    assert(map.books['original-01.epub']=='book-01','reader mapping lost')
  elseif studio then
    assert(require('app.sync').sent(ctx)[('1'):rep(32)]=='21.00','acked native position lost')
  end
end
local function faultDownload(phase)
  reset();allBooks(old);sync(1);enterDevice();catalogFromDevice();oldProgress()
  click(book(last).title);click('Download')
  local opts=expect('/books/'..book(last).id..'/download');local file=assert(ctx.state.pending)
  if stock then epubs:write(opts.save.name,bytes) elseif opts.on_data then opts.on_data(ctx,bytes)end
  local prior=state.download_pages;assert(type(prior)=='string')
  local save,write=ctx.save_state,sd.write;local failed=false
  if phase=='page' then
    sd.write=function(self,k,v)
      if not failed and k:match('^ybx%-dl%-5%-0%.json$')then failed=true;return nil,'io_error'end
      return write(self,k,v)
    end
  else
    ctx.save_state=function(self)
      if not failed and self.state.download_pages~=prior and self.state.pending==file then
        failed=true;if phase=='after' then save(self)end;return nil,'io_error'
      end
      return save(self)
    end
  end
  reply({},200,{['content-length']=tostring(#bytes)},opts.on_data and '' or bytes)
  assert(failed,'fault not reached: '..phase);assert(not net or not net.opts.url:find('/events',1,true),'premature download receipt')
  sd.write=write
  boot();loadcatalog();allBooks(phase=='after' and last or old)
  assert(phase=='after' and epubs:read(file)==bytes or phase~='after' and not epubs:read(file),'publication/EPUB mismatch: '..phase)
  assert(not ctx.state.pending,'partial recovery marker not cleared')
  preserved();oldProgress()
  -- A second complete restart catches a save that only repaired memory.
  boot();loadcatalog();allBooks(phase=='after' and last or old)
  preserved();oldProgress();assert(not ctx.state.pending)
  local n=0;for f in pairs(epubs.data)do if f:sub(-5)=='.epub'then n=n+1 end end
  assert(n==(phase=='after' and last or old),'orphan EPUB after '..phase)
end
local function faultDelete(phase)
  reset();allBooks(old)
  local f,track='original-'..('%02d'):format(old)..'.epub',nil
  track=f..'.track'
  if not stock then sd:write(track,state.event_owner)end
  toPage(old);click(book(old).title);click('Book actions');click('Remove download')
  local remove,write=epubs.remove,sd.write;local seen,blocked=false,false
  epubs.remove=function(self,k)
    if k==f then
      seen=true
      if phase=='before' or phase=='track' then return nil,'io_error'end
      local result=remove(self,k)
      sd.write=function(self,name,value)
        if name:match('^ybx%-dl%-')then blocked=true;return nil,'io_error'end
        return write(self,name,value)
      end
      return result
    end
    return remove(self,k)
  end
  if phase=='track'then
    sd.write=function(self,k,v)if k==track then blocked=true;return nil,'io_error'end;return write(self,k,v)end
  end
  click('Remove download');assert(seen,'physical deletion not reached')
  epubs.remove=remove
  if phase=='before'then
    assert(epubs:read(f)==oldFiles[f])
    if not stock then assert(sd:read(track)==state.event_owner)end
  elseif phase=='after'then
    assert(blocked and not epubs:read(f),'physical delete/index fault not reached')
    assert(state.ybx_delete_pending==f,'delete journal lost')
  else assert(blocked and epubs:read(f)==oldFiles[f] and not sd:read(track),'tracking fault not reached')end
  -- With the card still rejecting the sidecar restore, restarting cannot erase
  -- the pending tombstone. The second restart retries exactly that operation.
  if phase=='track'then boot();assert(state.ybx_delete_pending==f,'sidecar recovery intent lost across reboot')end
  sd.write=write
  boot();loadcatalog();allBooks(phase=='after' and old-1 or old)
  assert(not ctx.state.ybx_delete_pending,'delete journal not cleared')
  if phase=='after'then assert(not epubs:read(f) and not sd:read(track))
  else assert(epubs:read(f)==oldFiles[f]);if not stock then assert(sd:read(track)==state.event_owner)end end
  preserved(phase=='after' and f or nil)
  boot();loadcatalog();allBooks(phase=='after' and old-1 or old);preserved(phase=='after' and f or nil)
  assert(not ctx.state.ybx_delete_pending)
end
if old==32 then
  for _,phase in ipairs({'page','before','after'})do faultDownload(phase)end
  print('PASS: '..mode..' download: inactive-page failure, failure before pointer publication, lost ACK after publication; real leave/restart')
  for _,phase in ipairs(stock and {'before','after'} or {'before','after','track'})do faultDelete(phase)end
  print('PASS: '..mode..' deletion: physical remove failure, index-write failure after delete, supported tracking-marker recovery')
end

-- Like the recovery gate above, these cases require a generated paged profile.
-- The receipt-pinned source/31-book baseline must retain its old checks only.
if old==32 then
-- Unknown EPUB stat is not absence. The real detail action and completion
-- must not replace an existing same-ID row or leave a second EPUB behind.
local function tap_existing(b)
  env.on_input(ctx,{type='pointer',gesture='tap',phase='up',x=b.x+b.w/2,y=b.y+b.h/2})
end
local function start_repair()
  local opts=expect('/books/'..book(1).id..'/download')
  local pending=assert(ctx.state.pending)
  if stock then epubs:write(opts.save.name,bytes) elseif opts.on_data then opts.on_data(ctx,bytes) end
  return opts,pending
end
for _,fault in ipairs{'io_error','throw'} do
  reset();allBooks(old)
  local original='original-01.epub';local size=epubs.size
  local original_bytes=oldFiles[original];local prior=state.download_pages
  local function unavailable(self,f)
    if f==original then
      if fault=='throw' then error('fixture EPUB stat failure') end
      return nil,'io_error'
    end
    return size(self,f)
  end
  epubs.size=unavailable
  click(book(1).title)
  assert(has('Try again') and not has('Download') and not has('Read'),'unknown file shown as absent')
  click('Try again');assert(not net and not ctx.state.pending)
  epubs.size=size;assert(has('Read'),'ready file not restored after stat recovers')
  -- A previously displayed Download control must still revalidate at tap.
  epubs:remove(original);local shown=assert(has('Download'))
  epubs:write(original,original_bytes);epubs.size=unavailable
  tap_existing(shown);assert(not net and not ctx.state.pending,'stat failure admitted a download')
  epubs.size=size
  assert(epubs:read(original)==original_bytes and state.download_pages==prior,'old file or index changed')
  boot();loadcatalog();allBooks(old);preserved()
end
for _,fault in ipairs{'present','io_error'} do
  reset();allBooks(old)
  local original='original-01.epub';local original_bytes=oldFiles[original];local prior=state.download_pages
  click(book(1).title);epubs:remove(original);click('Download')
  local opts,pending=start_repair();assert(pending~=original)
  epubs:write(original,original_bytes)
  local size=epubs.size
  if fault=='io_error' then epubs.size=function(self,f)if f==original then return nil,'io_error' end;return size(self,f)end end
  reply({},200,{['content-length']=tostring(#bytes)},opts.on_data and '' or bytes)
  epubs.size=size
  assert(not net and not ctx.state.pending and not epubs:read(pending),'ambiguous/reappeared old row did not abort replacement')
  assert(epubs:read(original)==original_bytes and state.download_pages==prior)
  boot();loadcatalog();allBooks(old);preserved()
end
do reset();allBooks(old)
  local original='original-01.epub';click(book(1).title);epubs:remove(original)
  click('Download');local opts,pending=start_repair()
  reply({},200,{['content-length']=tostring(#bytes)},opts.on_data and '' or bytes)
  assert(json:decode(expect('/events').body).event=='book.downloaded');reply({},204)
  assert(epubs:read(pending)==bytes and not epubs:read(original) and not ctx.state.pending)
  boot();loadcatalog();allBooks(old);preserved(original)
end
print('PASS: '..mode..' file stat failure, stale download tap, commit recheck, and confirmed missing repair')
end
