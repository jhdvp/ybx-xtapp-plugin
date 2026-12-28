-- The paged SD directory is a persistent wire format, shared by Lua builds
-- with 32-bit and 64-bit integers. Golden values were calculated independently
-- using unsigned 32-bit FNV-1a/DJB2 arithmetic and the original 1.7.7 format.
-- No hardware, provider, credentials or filesystem writes.
local index=assert(arg[1],'download_index.lua')
local owner=('a'):rep(32)
local expected_dir='I96IlnvyhBkcur4Wef884042f225011f8f4ec4cb8'..
  'IlI4gXeCkxp0pjne94847f11820fe02008033e10c'..
  'BNj..............00082000800020004b163f05'
local expected_seal='d9f69038'
assert(#expected_dir==123)
-- Explicitly cover bit 31 in both page checksum and file/title filters.
assert(expected_dir:sub(18,18)=='f' and expected_dir:sub(34,34)=='f')
assert(expected_dir:sub(2*41+26,2*41+26)=='8')

local function clone(x)
  if type(x)~='table' then return x end
  local t={};for k,v in pairs(x)do t[k]=clone(v)end;return t
end
local function json(x)
  if type(x)=='string' then
    return '"'..x:gsub('[%z\1-\31\\"]',function(ch)
      return string.format('\\u%04x',ch:byte())
    end)..'"'
  end
  if type(x)~='table' then return tostring(x) end
  local out={}
  if x[1]~=nil or next(x)==nil then
    for i,v in ipairs(x)do out[i]=json(v)end
    return '['..table.concat(out,',')..']'
  end
  for k,v in pairs(x)do out[#out+1]=json(k)..':'..json(v)end
  table.sort(out);return '{'..table.concat(out,',')..'}'
end
local function row(i)
  if i==2 then return {id='doc-02',file='Книга 2.epub',title='Книга 2',author='Author'} end
  return {id=('doc-%02d'):format(i),file='Book '..i..'.epub',title='Book '..i,author='Author'}
end
local function row_saved(i)
  local r=row(i)
  if i==1 or i==17 then
    r.launched=owner;r.link_title=r.title..' unabridged';r.link_author='Original Author'
  end
  return r
end
local function host()
  local H={disk={},objects={},state={downloads={},links={},event_owner=owner},writes=0,saves=0}
  H.json={encode=function(_,t)local raw=json(t);H.objects[raw]=clone(t);return raw end,
    decode=function(_,raw)return clone(assert(H.objects[raw],'unknown fixture bytes')) end}
  H.storage={write=function(_,file,raw)H.writes=H.writes+1;H.disk[file]=raw;return true end,
    read=function(_,file)return H.disk[file] end,
    size=function(_,file)return H.disk[file] and #H.disk[file] end,
    remove=function(_,file)H.disk[file]=nil;return true end}
  function H:save_state()self.saves=self.saves+1;self.durable=clone(self.state);return true end
  function H:mount()
    self.state=clone(self.durable)
    return F.mount_downloads(self,function(f)return type(f)=='string' and f:match('^[^/]+%.epub$') end)
  end
  return H
end
F={}
dofile(index)
local function check_inventory(H,I)
  assert(I.ready() and I.paged() and I.total()==17)
  for n=1,17 do
    local expected=row(n)
    local found=assert(I.find('id',expected.id))
    assert(found.file==expected.file and I.get(n).id==expected.id)
    assert(I.find('file',expected.file).id==expected.id)
  end
  assert(I.linked('book 1 unabridged','original author',owner)==row(1).file)
  assert(I.linked('book 17 unabridged','original author',owner)==row(17).file)
  assert(not I.find('id','remote-absent'))
end
-- First mount from an already paged, old-64-bit-compatible state. The exact
-- directory/checksum are frozen; build fixture page bytes independently of I.
local old=host()
for p=1,3 do
  local batch={}
  for n=(p-1)*8+1,math.min(p*8,17)do batch[#batch+1]=row_saved(n) end
  old.disk['ybx-dl-'..p..'-0.json']=old.json:encode({schema=1,page=p,rows=batch})
  old.disk['ybx-dl-'..p..'-1.json']=old.json:encode({schema=1,page=p,rows={}})
end
old.durable={downloads={},download_pages=expected_dir,download_pages_check=expected_seal,event_owner=owner}
local mounted=old:mount()
check_inventory(old,mounted)
assert(old.writes==0 and old.saves==0 and old.durable.download_pages==expected_dir)
-- Then migrate inline state using this build: bytes must equal old persisted
-- values, including the negative signed-32 bit patterns in checks and filters.
local migrated=host()
for n=1,17 do
  local r=row(n);migrated.state.downloads[n]=r
  if n==1 or n==17 then
    migrated.state.links[r.file]={id=r.id,title=r.title..' unabridged',author='Original Author'}
  end
end
migrated.durable=clone(migrated.state)
local I=migrated:mount()
assert(migrated.durable.download_pages==expected_dir and migrated.durable.download_pages_check==expected_seal)
for k,v in pairs(old.disk)do assert(migrated.disk[k]==v,'private page byte mismatch '..k)end
check_inventory(migrated,I)
I=migrated:mount();check_inventory(migrated,I)
-- Only the explicitly selected new row is changed; reload continues resolving
-- every historic ID on a different bank. Never reset/downgrade user data.
local extra={id='doc-18',file='Book 18.epub',title='Book 18',author='Author'}
assert(I.put(extra));I=migrated:mount();assert(I.total()==18 and I.find('id',extra.id).file==extra.file)
assert(I.erase(extra.file));check_inventory(migrated,migrated:mount())
print(('PASS: frozen 1.7.7 directory + all 6 private page bodies + 17 lookups + restart/add/delete on %s-bit integers'):format(string.packsize('j')*8))
