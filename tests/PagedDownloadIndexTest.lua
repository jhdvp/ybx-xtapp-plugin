-- Storage contract only: no firmware, provider or real books. Actual entrypoints
-- exercise these boundaries in the GUI suite. Values round-trip as real JSON bytes.
local function clone(x)
  if type(x)~='table' then return x end
  local t={};for k,v in pairs(x)do t[k]=clone(v)end;return t
end
local function json(x)
  if type(x)=='string' then return '"'..x:gsub('[%z\1-\31\\"]',function(ch)return string.format('\\u%04x',ch:byte())end)..'"' end
  if type(x)~='table' then return tostring(x) end
  local out={}
  if x[1]~=nil or next(x)==nil then for i,v in ipairs(x) do out[i]=json(v)end;return '['..table.concat(out,',')..']' end
  for k,v in pairs(x)do out[#out+1]=json(k)..':'..json(v)end;table.sort(out);return '{'..table.concat(out,',')..'}'
end
local function row(n)return {id='doc-'..n,file='Book '..n..'.epub',title='Book '..n,author='Author'}end
local function host(n)
  local H={disk={},objects={},owner=('a'):rep(32),reads=0,writes=0,peak=0}
  local dl={};for i=1,n do dl[i]=row(i)end
  H.state={downloads=dl,token='unchanged-test-token',bookmark={page=11},event_owner=H.owner,links={}}
  H.durable=clone(H.state)
  H.json={encode=function(_,t)local raw=json(t);H.objects[raw]=clone(t);return raw end,
    decode=function(_,raw)return clone(assert(H.objects[raw],'corrupt JSON fixture')) end}
  H.storage={write=function(_,file,raw)
    H.writes=H.writes+1
    if H.slots and H.disk[file]==nil then
      local used=0;for _ in pairs(H.disk)do used=used+1 end
      if used>=H.slots then return nil,'quota_exceeded' end
    end
    if H.failwrite==H.writes then H.disk[file]='torn';return nil,'io_error' end
    H.disk[file]=raw;if H.badreadback then H.disk[file]=raw..'x' end;H.peak=math.max(H.peak,#raw);return true
  end,size=function(_,f)return H.disk[f] and #H.disk[f] end,remove=function(_,f)H.disk[f]=nil;return true end,read=function(_,f)H.reads=H.reads+1;return H.disk[f]end}
  function H:save_state()
    if self.failsave=='quota' then return nil,'limit_exceeded' end
    if self.failsave=='before' then return nil,'io_error' end
    self.durable=clone(self.state)
    if self.failsave=='after' then error('completion lost') end
    return true
  end
  function H:mount()
    self.state=clone(self.durable)
    return F.mount_downloads(self,function(f)return type(f)=='string' and f:match('^[^/]+%.epub$') end)
  end
  return H
end
F={}
dofile(assert(arg[1]))
local function inventory(i,n)
  assert(i.ready() and i.total()==n)
  for k=1,n do local r=i.get(k);assert(r and r.id=='doc-'..k and r.file==row(k).file) end
end
-- Interrupt each migration page; partially written pages must not erase the old list.
for fail=1,8 do local H=host(32);H.failwrite=fail
  inventory(H:mount(),32);assert(H.durable.download_pages==nil and #H.durable.downloads==32)
  H.failwrite=nil;inventory(H:mount(),32)
end
for _,fail in ipairs{'before','after'} do local H=host(32);H.failsave=fail
  assert(not H:mount().ready());H.failsave=nil;inventory(H:mount(),32)
end
do local H=host(32);H.badreadback=true;inventory(H:mount(),32);assert(#H.durable.downloads==32)
  H.badreadback=false;inventory(H:mount(),32) end
-- Both private card banks must exist before publishing a page. Otherwise
-- another app file could fill the final slot and strand an irreversible delete.
do local h=host(32);h.slots=4;local i=h:mount()
  inventory(i,32);assert(not i.paged() and h.durable.download_pages==nil)
  assert(not i.put(row(33)) and i.total()==32 and next(h.disk)==nil)
  assert(i.erase(row(32).file) and i.total()==31);inventory(h:mount(),31)
  h.slots=8;i=h:mount();inventory(i,31);assert(i.paged());assert(i.put(row(32)))
  assert(not i.put(row(33)) and i.total()==32);assert(i.erase(row(32).file) and i.put(row(32)))
  h.slots=10;assert(i.put(row(33)));i=h:mount();inventory(i,33);assert(i.erase(row(33).file))
end
do local h=host(32);h.failsave='quota';local i=h:mount()
  inventory(i,32);assert(not i.paged() and next(h.disk)==nil and not i.put(row(33)))
  h.failsave=nil;i=h:mount();inventory(i,32);h.failsave='quota';assert(not i.put(row(33)));inventory(i,32)
  assert(not h.disk['ybx-dl-5-0.json'] and not h.disk['ybx-dl-5-1.json']);h.failsave=nil
  assert(i.erase(row(32).file));inventory(h:mount(),31)
end
print('PASS: 4-slot card preserves original inline read/delete; 8/10-slot paged library remains writable at quota')
print('PASS: all migration page interruptions, bad readback and ambiguous root commits recover without loss')
local H=host(32);H.durable.links[row(1).file]=row(1);H.durable.links[row(32).file]=row(32)
local I=H:mount()
assert(I.linked('book 1','author',H.owner)==row(1).file)
assert(I.linked('book 32','author',H.owner)==row(32).file)
for k=33,257 do assert(I.put(row(k)))end
I=H:mount();inventory(I,257)
assert(#H.durable.downloads==0 and H.durable.links==nil and #H.durable.download_pages<1400)
assert(H.durable.token=='unchanged-test-token' and H.durable.bookmark.page==11)
H.reads=0;assert(I.get(101).id=='doc-101' and I.get(102).id=='doc-102' and H.reads==1)
for k=1,257 do assert(I.launch(row(k).file,H.owner)) end
I=H:mount();assert(I.linked('book 1','author',H.owner)==row(1).file and I.linked('book 257','author',H.owner)==row(257).file)
assert(not I.linked('book 1','author',('b'):rep(32)))
local twin=row(258);twin.title=row(1).title;assert(I.put(twin) and I.launch(twin.file,H.owner))
assert(not I.linked('book 1',nil,H.owner),'ambiguous editions must not share progress')
assert(I.erase(twin.file) and I.linked('book 1',nil,H.owner)==row(1).file)
assert(I.erase(row(257).file) and I.total()==256 and not I.find('id','doc-257'))
assert(I.put(row(257)) and I.total()==257)
print('PASS: 257 books survive restart; 1-page UI access, indexed lookup, delete/re-download, link retention and owner isolation')
for _,mode in ipairs{'before','after','torn','bad'} do
  local h=host(32);local i=h:mount()
  if mode=='torn' then h.failwrite=h.writes+1 elseif mode=='bad' then h.badreadback=true else h.failsave=mode end
  assert(not i.put(row(33)))
  h.failsave=nil;h.failwrite=nil;h.badreadback=false
  i=h:mount();inventory(i,mode=='after' and 33 or 32)
end
do local h=host(32);local i=h:mount();h.disk['ybx-dl-1-0.json']='damaged'
  assert(not i.get(1) and not i.ready() and not i.put(row(33)) and not i.erase(row(1).file))
  assert(h.durable.download_pages and #h.durable.downloads==0) end
do local h=host(32);local i=h:mount();h.disk['ybx-dl-1-0.json']=('x'):rep(16385)
  h.reads=0;assert(not i.get(1) and not i.ready() and h.reads==0,'reject oversized card file before allocating it') end
do local h=host(32);h.durable.download_pages='invalid'
  local i=h:mount();assert(not i.ready() and not i.put(row(33)) and h.writes==0) end
do local h=host(32);local i=h:mount()
  -- Catalog ID can be 256 bytes; worst valid Unicode display fields stay below 16 KiB/page.
  for k=1,16 do local r=row(300+k);r.title=('📚'):rep(64);r.author=('Ю'):rep(64)
    r.id=('x'):rep(249)..tostring(k);assert(i.put(r)) end
  assert(h.peak<16384) end
print('PASS: append failures leave previous rows intact; corrupt index refuses writes; long UTF-8 titles stay bounded')

-- Links are launch-time metadata; the catalog title can be 96 characters
-- whereas the display title in the old download list is truncated at 64.
do local h=host(32);local full=('b'):rep(80);local owner=h.owner
  h.durable.downloads[1].title=full:sub(1,64)
  h.durable.links[row(1).file]={id=row(1).id,title=full,author='Original author'}
  local i=h:mount()
  assert(i.linked(full,'original author',owner)==row(1).file)
  assert(i.linked(full,'wrong author',owner)==nil)
  local r=row(33);r.title=full:sub(1,64);assert(i.put(r))
  local longer=full..'2';assert(i.launch(r.file,owner,{id=r.id,title=longer,author='Author'}))
  assert(i.launch(r.file,owner,r)) -- reopen from abbreviated device view
  i=h:mount();assert(i.linked(longer,'author',owner)==r.file and not i.linked(r.title,'author',owner))
  assert(i.linked(full,nil,owner)==row(1).file and not i.linked(longer,nil,('x'):rep(32)))
end
-- Replace an active page with valid old data of identical membership/count.
do local h=host(32);local i=h:mount();local old=h.disk['ybx-dl-1-0.json']
  assert(i.launch(row(1).file,h.owner));assert(i.launch(row(2).file,h.owner))
  assert(old~=h.disk['ybx-dl-1-0.json'])
  h.disk['ybx-dl-1-0.json']=old;i=h:mount()
  assert(not i.get(1) and not i.ready(),'stale page with identical lookup filters')
end
-- Case-variant names on FAT must not reuse a vanished indexed EPUB's path.
do local h=host(32);h.durable.downloads[1].file='Walk.epub';h.durable.downloads[2].file='Книга.epub'
  local i=h:mount();local unknown={size=function()return nil,'not_found' end}
  assert(i.reserved('WALK.epub',unknown));assert(i.reserved('книга.epub',unknown))
  assert(not i.reserved('Warm.epub',unknown),'distinct ASCII name not an alias')
  assert(not i.reserved('Шкафа.epub',{size=function()return 123 end}),'unrelated live Unicode candidate relies on host stat')
  assert(i.find('file','Walk.epub').id=='doc-1' and not i.find('file','WALK.epub'))
end
print('PASS: full catalog launch identity, immutable root/body association and FAT path reservation')

do local h=host(32)
  h.durable.downloads[10].id=h.durable.downloads[1].id
  local i=h:mount();local only={size=function(_,f)if f==row(10).file then return 44 end;return nil,'not_found' end}
  assert(i.existing('doc-1',only)==row(10).file,'the first stale ID must not hide a later real EPUB')
  assert(not i.existing('doc-1',only,row(1).file),'offline entry actions must address the selected exact file')
  assert(i.existing('doc-1',only,row(10).file)==row(10).file)
end
print('PASS: stale duplicate from historical re-download does not hide a later valid EPUB')

-- A full-card lookup for an unowned remote catalog ID must not touch tens of SD
-- pages just to draw its download affordance. Measure page reads, not fake wall time.
do local h=host(32);local i=h:mount()
  for k=33,1920 do assert(i.put(row(k)))end
  i=h:mount();local sum,worst=0,0
  for k=1,256 do h.reads=0;assert(not i.find('id','remote-absent-'..k));sum=sum+h.reads;worst=math.max(worst,h.reads)end
  assert(sum/256<3 and worst<=10,'too many SD reads: '..(sum/256)..' worst '..worst)
  for k=1,1920 do local r=i.find('id','doc-'..k);assert(r and r.file==row(k).file,'ID hint false negative') end
  for k=850,852 do local r=i.get(k);h.reads=0;assert(i.existing(r.id,{size=function()return 20 end},r.file)==r.file and h.reads==0)end
  h.durable.download_pages=h.durable.download_pages:sub(1,1)..'AA'..h.durable.download_pages:sub(4)
  assert(not h:mount().ready(),'corrupt routing header must not look like a missing book')
  print(('PASS: 1920 rows; missing-ID reads mean %.2f / max %d; on-device row reuses its page'):format(sum/256,worst))
end

-- A transient EPUB size error is not absence, including the cached preferred
-- file on a paged screen. An isolated stat failure leaves the index readable.
for _,n in ipairs{8,32} do
  local h=host(n);local i=h:mount();local r=i.get(1)
  local function stat_fails(fault)
    return {size=function(_,f)
      assert(f==r.file)
      if fault=='throw' then error('fixture stat failure') end
      if fault=='bad_type' then return 'unknown' end
      if fault=='negative' then return -1 end
      if fault=='zero_io' then return 0,'io_error' end
      if fault=='short_io' then return 4,'io_error' end
      if fault=='positive_io' then return 20,'io_error' end
      if fault=='numeric_not_found' then return 4,'not_found' end
      return nil,'io_error'
    end}
  end
  for _,fault in ipairs{'io_error','throw','bad_type','negative','zero_io','short_io','positive_io','numeric_not_found'} do
    local f,why=i.existing(r.id,stat_fails(fault))
    assert(f==nil and why=='unavailable' and i.ready())
    f,why=i.existing(r.id,stat_fails(fault),r.file)
    assert(f==nil and why=='unavailable' and i.ready())
    assert(i.find('id',r.id).file==r.file)
  end
  for _,absence in ipairs{false,true} do
    local f,why=i.existing(r.id,{size=function()if absence then return nil,'not_found' end end},r.file)
    assert(f==nil and why==nil)
  end
  local f,why=i.existing(r.id,{size=function()return 4 end},r.file)
  assert(f==nil and why==nil,'confirmed short file remains repairable')
  f,why=i.existing(r.id,{size=function()return 20 end},r.file)
  assert(f==r.file and why==nil)
  assert(i.total()==n)
end
do local h=host(32);h.durable.downloads[10].id='doc-1'
  local i=h:mount();local duplicate={size=function(_,f)
    if f==row(10).file then return 44 end
    return nil,'io_error'
  end}
  local f,why=i.existing('doc-1',duplicate)
  assert(f==row(10).file and why==nil,'verified later duplicate remains usable')
  f,why=i.existing('doc-1',duplicate,row(1).file)
  assert(f==nil and why=='unavailable','selected unknown file cannot substitute a duplicate')
  f,why=i.existing('doc-1',{size=function(_,f)
    if f==row(10).file then return nil,'not_found' end
    return nil,'io_error'
  end})
  assert(f==nil and why=='unavailable','uncertain earlier duplicate is not absence')
end
print('PASS: inline/paged file stat errors stay distinct from absence, exact preferred and duplicate lookup preserved')
