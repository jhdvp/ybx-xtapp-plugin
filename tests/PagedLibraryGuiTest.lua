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
      reply({},200)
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
