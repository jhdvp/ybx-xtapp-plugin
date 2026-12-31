-- Studio's stock reader reports only a recent view; it is not an outbox.
-- Persist an immutable pending head and the latest subsequent observation per
-- document, together with the last acknowledged percentage. A 2xx commits
-- removal and ACK via ONE published page pointer, never two separate writes.
local Q={}
local uncertain=setmetatable({},{__mode='k'})
local PER,MAX,SPAN,LIMIT=24,96,29,16384
local TOP=0x7ffffffe
local OLDQ,OLDA='ybx-sync-queue.json','ybx-sync-sent.json'
local function int(n,lo,hi)return type(n)=='number' and math.tointeger(n)~=nil and n>=lo and n<=hi end
local function check(s) -- file integrity, not authentication
  local h=5381;for i=1,#s do h=((h*33)~s:byte(i))&0xffffffff end;return h
end
local function owner(c)
  local o=c.state.event_owner;return type(o)=='string' and #o>0 and o or 'default'
end
local function doc(d)return type(d)=='string' and #d>0 and #d<=128 end
local function progress(s)
  return type(s)=='string' and s:match('^%d%d?%d?%.%d%d$') and tonumber(s)<=100
end
local function report(e)
  return type(e)=='table' and int(e.n,1,TOP) and type(e.id)=='string' and #e.id>0 and #e.id<=128
    and progress(e.v) and int(e.at,0,4102444800)
end
local function describe(rows,bank,raw)
  local count,mask,first=0,0,TOP+1
  assert(type(rows)=='table' and #rows<=PER)
  for _,r in ipairs(rows) do
    assert(doc(r.d) and (r.a==nil or progress(r.a)) and (r.p==nil or report(r.p))
      and (r.t==nil or (r.p and report(r.t) and r.t.n>r.p.n)))
    mask=mask|(1<<(check(r.d)%32))
    if r.p then count=count+1;first=math.min(first,r.p.n) end
    if r.t then count=count+1 end
  end
  return string.format('%d%02x%02x%08x%08x%08x',bank,#rows,count,mask,first,check(raw))
end
local function slot(d,p)return d:sub((p-1)*SPAN+1,p*SPAN) end
local function hex(e,a,b)return assert(tonumber(e:sub(a,b),16)) end
local function bank(e)return e:byte()-48 end
local function file(p,b)return 'ybx-pos-'..p..'-'..b..'.json' end
-- Private storage §9 reads whole files; offset/length belong to ctx.files (§29).
local function bounded(c,k)
  local n=assert(c.storage:size(k));assert(int(n,0,LIMIT))
  local raw=assert(c.storage:read(k));assert(type(raw)=='string' and #raw==n);return raw
end
local function loadpage(c,m,p)
  local e=slot(m.d,p)
  local raw=bounded(c,file(p,bank(e)))
  assert(check(raw)==hex(e,22,29))
  local v=c.json:decode(raw);assert(v.v==1 and v.o==m.o and v.p==p and describe(v.r,bank(e),raw)==e)
  return v.r
end
local function write(c,o,p,b,rows)
  local raw=c.json:encode({v=1,o=o,p=p,r=rows});assert(type(raw)=='string' and #raw<=LIMIT)
  local e=describe(rows,b,raw)
  assert(c.storage:write(file(p,b),raw));assert(bounded(c,file(p,b))==raw)
  return e
end
local function seal(m)return string.format('%08x',check(m.o..':'..tostring(math.tointeger(m.n))..':'..m.d)) end
local function shape(m)
  assert(type(m)=='table' and type(m.o)=='string' and type(m.d)=='string' and #m.d%SPAN==0
    and #m.d<=MAX*SPAN and int(m.n,0,TOP) and m.h==seal(m))
  for p=1,#m.d//SPAN do local e=slot(m.d,p)
    assert(e:match('^[01][0-9a-f]+$') and hex(e,2,3)<=PER and hex(e,4,5)<=2*hex(e,2,3))
  end
end
local function publish(c,m)
  local old=c.state.stock_positions
  m.h=seal(m);c.state.stock_positions=m
  -- SDK: no return values means success on older builds; nil,err is failure.
  local function saved(...)return select('#',...)==0 or (...)==true,select(2,...) end
  local ok,res,why=pcall(function()return saved(c:save_state())end)
  if not ok or not res then
    -- These SDK rejections happen before a write (§28); rolling back lets
    -- already accepted pages drain if a new root no longer fits in state.
    if ok and (why=='limit_exceeded' or why=='out_of_memory' or why=='invalid_argument') then
      c.state.stock_positions=old
    else
      -- Unknown persistence outcome: keep the complete, read-back-verified
      -- candidate in RAM. An unrelated settings save / implicit on_leave must
      -- never publish an older root over an already durable enqueue or ACK.
      uncertain[c]=true
    end
    error('stock queue: cannot save directory')
  end
  return m
end
local function legacy(c,name)
  local n,why=c.storage:size(name)
  if n==nil then
    if why=='not_found' then return nil end
    -- Older mocks/hosts may return bare nil. Absence must be demonstrated by
    -- a successful directory listing; never adopt an unreadable queue as empty.
    assert(why==nil)
    local list=assert(c.storage:list());assert(type(list)=='table')
    for _,v in ipairs(list)do assert((type(v)=='table' and v.name or v)~=name) end
    return nil
  end
  local v=c.json:decode(bounded(c,name));assert(type(v)=='table' and type(v.owner)=='string')
  if v.owner==owner(c) then return v end
end
local function directory(c)
  assert(not uncertain[c],'stock queue: reload after ambiguous state write')
  local old=c.state.stock_positions
  if old~=nil then shape(old);if old.o==owner(c) then return old end end
  if old then return publish(c,{o=owner(c),d='',n=0}) end -- do not re-import stale legacy ACKs
  if c.budget and type(c.budget.extend)=='function' then c.budget:extend() end
  local q,a=legacy(c,OLDQ),legacy(c,OLDA)
  local rows,docs={},{}
  local function row(d)
    assert(doc(d));if not docs[d] then docs[d]={d=d};rows[#rows+1]=docs[d] end;return docs[d]
  end
  local m={o=owner(c),d='',n=0}
  if q then
    assert(type(q.reports)=='table' and #q.reports<=32)
    for i,e in ipairs(q.reports) do
      local r=row(e.document);assert(not r.p and progress(e.progress))
      local item={n=i,id=e.id,v=e.progress,at=e.at};assert(report(item))
      assert(type(e.percentage)=='number' and math.abs(e.percentage-tonumber(e.progress)/100)<0.000001)
      r.p=item;m.n=i
    end
  end
  if a then
    assert(type(a.positions)=='table')
    local n=0;for d,v in pairs(a.positions)do n=n+1;assert(n<=128 and progress(v));row(d).a=v end
  end
  -- Old files stay immutable; publish all imported pages together.
  for p=1,(#rows+PER-1)//PER do local batch={}
    for i=(p-1)*PER+1,math.min(p*PER,#rows)do batch[#batch+1]=rows[i] end
    write(c,m.o,p,1,{})
    m.d=m.d..write(c,m.o,p,0,batch)
  end
  return publish(c,m)
end
local function locate(c,m,d)
  local free,mask=nil,1<<(check(d)%32)
  for p=1,#m.d//SPAN do local e=slot(m.d,p)
    if not free and hex(e,2,3)<PER then free=p end
    if (hex(e,6,13)&mask)~=0 then local rows=loadpage(c,m,p)
      for i,r in ipairs(rows)do if r.d==d then return p,i,rows end end
    end
  end
  local p=free or #m.d//SPAN+1
  return p,nil,free and loadpage(c,m,p) or {}
end
local function update(c,m,p,rows,nextseq)
  assert(p<=MAX,'card ledger full')
  local e=slot(m.d,p)
  -- Reserve the other name before publishing a new page. Hitting a file-count
  -- quota on a later enqueue must not consume the last slot needed to drain.
  if e=='' then write(c,m.o,p,1,{}) end
  local new=write(c,m.o,p,e~='' and 1-bank(e) or 0,rows)
  return publish(c,{o=m.o,n=nextseq or m.n,d=m.d:sub(1,(p-1)*SPAN)..new..m.d:sub(p*SPAN+1)})
end
local function unpacked(r,o)
  local p=r.p
  return {id=p.id,document=r.d,progress=p.v,percentage=math.floor(tonumber(p.v)*100+0.5)/10000,
    at=p.at,sequence=p.n,owner=o}
end
-- Explicit second return on any I/O or format failure: nothing was acknowledged.
local function safe(f,...)
  local ok,v=pcall(f,...);if ok then return v end;return nil,'stock_queue_io'
end
function Q.observe(c,d,v,make,verify)
  local refusal
  local changed,err=safe(function()
    assert(doc(d) and progress(v));local m=directory(c);local p,i,rows=locate(c,m,d)
    local r=i and rows[i] or {d=d}
    if not r.p and r.a==v or r.t and r.t.v==v or r.p and not r.t and r.p.v==v then return 0 end
    -- Confirm cached file bytes only for a real change, including dropping a
    -- superseded tail. This decision and publication share the same operation.
    if verify then
      local valid,why=verify()
      if not valid then refusal=why or 'file_changed';return nil end
    end
    if r.t and r.p.v==v then r.t=nil;update(c,m,p,rows);return 1 end
    assert(m.n<TOP);local id,at=make();local item={id=id,at=at,v=v,n=m.n+1};assert(report(item))
    if r.p then r.t=item else r.p=item end
    if not i then rows[#rows+1]=r end;update(c,m,p,rows,item.n);return 1
  end)
  if refusal then return nil,refusal,true end
  return changed,err
end
function Q.head(c)
  return safe(function()
    local m=directory(c);local first,pick=TOP+1,nil
    for p=1,#m.d//SPAN do local n=hex(slot(m.d,p),14,21);if n<first then first,pick=n,p end end
    if pick then for _,r in ipairs(loadpage(c,m,pick)) do if r.p and r.p.n==first then return unpacked(r,m.o) end end;error('head') end
  end)
end
function Q.pending(c)
  -- Used by on_draw. Do not migrate, save settings or create card files just
  -- to render the count. Actual first-use import happens in the sync path.
  return safe(function()
    assert(not uncertain[c]);local m=c.state.stock_positions
    if not m then local q=legacy(c,OLDQ);if not q then return 0 end
      assert(type(q.reports)=='table' and #q.reports<=32);return #q.reports
    end
    shape(m);if m.o~=owner(c) then return 0 end
    local n=0;for p=1,#m.d//SPAN do n=n+hex(slot(m.d,p),4,5) end;return n
  end)
end
function Q.finish(c,e,ack)
  return safe(function()
    assert(type(e)=='table' and e.owner==owner(c) and doc(e.document));local m=directory(c)
    local p,i,rows=locate(c,m,e.document);local r=i and rows[i]
    if not (r and r.p and r.p.n==e.sequence and r.p.id==e.id and r.p.v==e.progress) then return false end
    if ack then r.a=r.p.v end;r.p=r.t;r.t=nil
    if not r.p and not r.a then table.remove(rows,i) end
    update(c,m,p,rows);return true
  end)
end
function Q.ack(c,d,v)
  return safe(function()
    assert(doc(d) and progress(v));local m=directory(c);local p,i,rows=locate(c,m,d)
    local r=i and rows[i] or {d=d}
    if r.a~=v then r.a=v;if not i then rows[#rows+1]=r end;update(c,m,p,rows) end
    return true
  end)
end
function Q.sent(c,d)
  return safe(function()assert(doc(d));local m=directory(c);local _,i,rows=locate(c,m,d);return i and rows[i].a end)
end
return Q
