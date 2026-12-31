-- Staged Studio only. No HTTP, firmware, device, credentials or provider.
local function copy(t) if type(t)~='table' then return t end;local o={};for k,v in pairs(t) do o[k]=copy(v) end;return o end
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
local files,active,state,serial,current=storage(),nil,{event_owner='owner-A',downloads={}},0,{}
local function boot()
  package.loaded['app.sync']=nil;package.loaded['app.stock_queue']=nil
  local sync=require('app.sync')
  local ctx={state=copy(state),json=json,storage=files,
    save_state=function(c)state=copy(c.state) end,
    reader={books=function()return current end},clock={now=function()return {epoch_sec=500} end},
    random={uuid=function()serial=serial+1;return 'r-'..serial end}}
  -- Stub identity mapping ONLY: the GUI matrix covers real launched-file mapping
  -- and KOReader hash. The queue receives a single recent book at a time.
  sync.document_for_reader_book=function(_,b)return b.id end
  return sync,ctx
end
local s,c=boot()
local function obs(id,p)current={{id=id,percent=p}};return s.collect(c)end
local function newdoc(i)return ('%032x'):format(i)end
local function restart()s,c=boot()end
local function eq(a,b)assert(a==b,tostring(a)..' ~= '..tostring(b))end
-- 33 single-book observations; each replaces the reader's previous recent list.
for i=1,33 do eq(obs(newdoc(i),i),1);eq(obs(newdoc(i),i),0) end
eq(s.pending(c),33);eq(s.head(c).id,'r-1');eq(s.head(c).document,newdoc(1));restart()
eq(s.pending(c),33);eq(s.head(c).id,'r-1')
-- Simulate failed send by withholding the ACK (429/offline); reboot retains its
-- identity. Changes to the same doc before / during a request preserve the
-- immutable in-flight original and coalesce the latest, including backwards.
eq(obs(newdoc(1),88),1);eq(obs(newdoc(1),51),1);eq(obs(newdoc(1),51),0)
eq(s.pending(c),34);local initial=s.head(c);eq(initial.id,'r-1')
eq(obs(newdoc(1),1),1);eq(s.pending(c),33)
eq(obs(newdoc(1),0),1);eq(s.pending(c),34);restart()
for i=1,33 do local e=s.head(c);eq(e.document,newdoc(i));eq(e.id,'r-'..i);eq(e.progress,('%d.00'):format(i));assert(s.finish(c,e)) end
local e=s.head(c);eq(e.document,newdoc(1));eq(e.progress,'0.00');assert(s.finish(c,e));eq(s.pending(c),0)
assert(not s.finish(c,initial));eq(obs(newdoc(1),0),0)
print('PASS stock: 33 offline, reboot/retry, exact IDs/FIFO, latest successor, backward, drain and duplicate ACK')
for i=1,150 do assert(s.remember_sent(c,newdoc(i),'25.00')) end;restart()
eq(s.sent(c)[newdoc(1)],'25.00');eq(obs(newdoc(1),25),0);eq(s.pending(c),0)
eq(obs(newdoc(1),12),1);e=s.head(c);local snapshot=copy(state)
local write=files.write;files.write=function()return nil,'no_space'end
assert(not s.finish(c,e));assert(not obs(newdoc(999),90));eq(s.head(c).id,e.id);eq(s.sent(c)[newdoc(1)],'25.00')
files.write=write;restart();eq(s.head(c).id,e.id);eq(s.sent(c)[newdoc(1)],'25.00')
assert(s.finish(c,e));eq(s.sent(c)[newdoc(1)],'12.00');eq(s.pending(c),0)
-- A failed state-pointer update cannot claim success or overwrite the active
-- bank via a second mutation in the same uncertain session; retry after reload.
eq(obs(newdoc(999),90),1);e=s.head(c);c.save_state=function()return nil,'io_error'end
assert(not s.finish(c,e));assert(not s.head(c));restart();eq(s.head(c).id,e.id);eq(s.sent(c)[newdoc(999)],nil)
assert(s.finish(c,e));eq(obs(newdoc(999),90),0)
print('PASS stock: >128 ACKs, no replay, page/card and state-pointer failures preserve pending/ACK, restart recovers')
-- An ambiguous failure is NOT permission to republish the previous pointer.
-- Even if the settings code or host implicitly saves the whole RAM state
-- before rebooting, no pre-existing pending/ACK or newly durable state is lost.
for _,persisted in ipairs({false,true})do
  for _,action in ipairs({'capture','ack'})do
    state={event_owner='ambiguity',downloads={}};files=storage();current={};restart()
    eq(obs(newdoc(1),5),1);eq(obs(newdoc(2),22),1)
    local head=s.head(c);assert(s.remember_sent(c,newdoc(3),'7.00'))
    c.save_state=function(self)if persisted then state=copy(self.state) end;return nil,'io_error' end
    if action=='capture' then assert(not obs(newdoc(4),44)) else assert(not s.finish(c,head)) end
    assert(not s.pending(c));assert(not s.head(c));assert(not obs(newdoc(5),55))
    -- Normal SDK on_leave / unrelated successful full save of the RAM pointer.
    c.state.lang='ru';state=copy(c.state);restart()
    eq(s.sent(c)[newdoc(3)],'7.00')
    if action=='capture' then
      eq(s.pending(c),3);eq(s.head(c).id,head.id);assert(s.finish(c,s.head(c)))
      eq(s.head(c).document,newdoc(2));assert(s.finish(c,s.head(c)));eq(s.head(c).document,newdoc(4));eq(obs(newdoc(4),44),0)
    else
      eq(s.pending(c),1);eq(s.head(c).document,newdoc(2));eq(s.sent(c)[newdoc(1)],'5.00');eq(obs(newdoc(1),5),0)
    end
  end
end
print('PASS stock: failed-before/after-publication captures AND ACKs survive unrelated save and cold restart')
-- Existing files migrated transactionally; failed migration leaves both files
-- byte-identical and does not publish partially copied reports.
state={event_owner='old',downloads={}};files=storage();write=files.write;current={};restart()
local rs,ps={},{};for i=1,32 do rs[i]={id='old-'..i,document=newdoc(i),at=i,progress='10.00',percentage=0.1} end
for i=1,128 do ps[newdoc(i)]='5.00' end
local oldq=json:encode({owner='old',reports=rs});local olda=json:encode({owner='old',positions=ps})
files:write('ybx-sync-queue.json',oldq);files:write('ybx-sync-sent.json',olda)
eq(s.pending(c),32);eq(state.stock_positions,nil) -- read-only, before migration
local failures=0;files.write=function(self,k,v)failures=failures+1;if failures==3 then return false end;return write(self,k,v) end
local h,err=s.head(c);assert(not h and err);assert(not state.stock_positions)
eq(files:read('ybx-sync-queue.json'),oldq);eq(files:read('ybx-sync-sent.json'),olda);files.write=write;restart()
eq(s.pending(c),32);eq(s.head(c).id,'old-1');eq(s.sent(c)[newdoc(128)],'5.00')
eq(obs(newdoc(129),12),1);eq(s.pending(c),33);eq(s.head(c).document,newdoc(1));e=s.head(c)
local pg='ybx-pos-1-'..state.stock_positions.d:sub(1,1)..'.json'
local raw=files:read(pg);files.data[pg]=nil
local missing,why=s.head(c);assert(not missing and why);assert(not s.finish(c,e))
files.data[pg]=raw..'x';missing,why=s.head(c);assert(not missing and why)
files.data[pg]=raw;eq(s.head(c).id,e.id)
state.event_owner='new';restart();eq(s.pending(c),0);assert(not s.finish(c,e));eq(s.sent(c)[e.document],nil)
eq(obs(e.document,10),1);local n=s.head(c);assert(n.owner~=e.owner);assert(not s.finish(c,e));eq(s.head(c).id,n.id)
print('PASS stock: legacy 32/128 import, interrupted import, missing/corrupt active page and stale cross-account callbacks')
-- Physical file quota: all files of a live page (including the alternate bank)
-- exist before activation. A refused page two cannot evict page one or deadlock drain.
state={event_owner='small',downloads={}};files=storage();write=files.write;restart()
files.write=function(self,k,v)if k:find('ybx-pos-2-',1,true) then return nil,'quota' end;return write(self,k,v) end
for i=1,24 do eq(obs(newdoc(i),10),1) end
local blocked,reason=obs(newdoc(25),10);assert(not blocked and reason);eq(s.pending(c),24)
for i=1,24 do local pending=s.head(c);eq(pending.document,newdoc(i));assert(s.finish(c,pending))end
eq(s.pending(c),0);files.write=write;eq(obs(newdoc(25),10),1)
print('PASS stock: physical quota is explicit and retryable; already-published page can still drain')

-- SDK §28 limit_exceeded is definitive and does not change the durable state.
-- Reject the next bigger root, then let an already published report drain.
local prior=c.save_state;c.save_state=function()return nil,'limit_exceeded' end
assert(not obs(newdoc(26),13));eq(s.pending(c),1);eq(s.head(c).document,newdoc(25))
c.save_state=prior;assert(s.finish(c,s.head(c)));eq(s.pending(c),0)
print('PASS stock: a known state-size failure permits immediate drain of an already stored report')

-- Stock position identity: exercise the generated Studio module with the actual
-- durable Queue and both inline and paged lookup branches. No network.
local function identity_fixture(paged)
  package.loaded['app.sync']=nil;package.loaded['app.stock_queue']=nil
  local sync=require('app.sync')
  local store=storage()
  local books={{title='Book A',author='Author',percent=40}}
  local a,b,other='c9a34cfc85d982698c6ac89f76071abd','bbe6402cdc9b7e2036fc97e9a91726cd','2363e5e6343a2f2afd1e0c733f2b10f4'
  local labels={['a.epub']='a',['other.epub']='c'}
  local sizes={['a.epub']=1024,['other.epub']=1024}
  local count,serial,bytes_read,hash_calls,stat_calls,budgets=0,0,0,0,0,0
  local fail,short,drift,stat_drift=false,false,false,false
  local ctx={state={event_owner=('e'):rep(32),downloads={{file='a.epub'},{file='other.epub'}}},storage=store,json=json,
    save_state=function()end,clock={now=function()return {epoch_sec=500}end},
    random={uuid=function()serial=serial+1;return 'identity-'..serial end},
    budget={extend=function()budgets=budgets+1 end},reader={books=function()return books end}}
  ctx.files={size=function(_,name)
      stat_calls=stat_calls+1
      if stat_drift and stat_calls==2 then return sizes[name]+1 end
      return sizes[name]
    end,read=function(_,name,offset,length)
      count=count+1;bytes_read=bytes_read+length
      assert(length<=1024 and offset>=0 and offset+length<=sizes[name])
      if fail and name=='a.epub' then return nil,'io_error' end
      return labels[name]:rep(short and name=='a.epub' and length-1 or length)
    end}
  -- Values are the known MD5 of each exact synthetic sample. The host mock
  -- rejects any other bytes rather than manufacturing a new identity.
  local digests={['a']=a,['b']=b,['c']=other}
  ctx.hash={md5=function(_,data)
    hash_calls=hash_calls+1
    if drift then sizes['a.epub']=1025 end
    local ch=data:sub(1,1)
    if #data==12288 and data==('a'):rep(12288) then return '91f5cfcb9dbcf528249c52d12e1731d5' end
    assert(#data==1024 and data==ch:rep(1024))
    return assert(digests[ch])
  end}
  if paged then
    -- Stub the already-tested paged index membership lookup only; actual sync
    -- maps to the bytes from ctx.files, and actual Queue observes the digest.
    sync.download_index={owns=function(x)return x==ctx end,paged=function()return true end,
      ready=function()return true end,launch=function()return true end,
      linked=function(title,author,owner)
        assert(author=='author' and owner==ctx.state.event_owner)
        return ({['book a']='a.epub',['other']='other.epub'})[title]
      end}
  end
  assert(sync.link_launch(ctx,'a.epub',{id='a',title='Book A',author='Author'}))
  assert(sync.link_launch(ctx,'other.epub',{id='other',title='Other',author='Author'}))
  assert(sync.document_for(ctx,{file='a.epub'})==a)
  return {
    sync=sync,ctx=ctx,a=a,b=b,other=other,labels=labels,sizes=sizes,books=books,
    reset_counts=function()count,bytes_read,hash_calls,stat_calls,budgets=0,0,0,0,0 end,
    counters=function()return count,bytes_read,hash_calls,stat_calls,budgets end,
    failure=function(value)fail=value end,short=function(value)short=value end,
    drift=function(value)drift=value end,stat_drift=function(value)stat_drift=value end,
  }
end

for _,paged in ipairs({false,true})do
  local f=identity_fixture(paged)
  local sync,ctx,books=f.sync,f.ctx,f.books
  f.reset_counts()
  eq(sync.collect(ctx),1)
  local reads,read_bytes,hashes=f.counters()
  local original=sync.head(ctx)
  eq(original.document,f.a);eq(original.progress,'40.00');eq(sync.pending(ctx),1)
  eq(sync.collect(ctx),0)
  -- A same-sized replacement must neither send new bytes using OLD identity
  -- nor infer a new document/position from the still-stale stock reader row.
  f.labels['a.epub']='b';books[1].percent=63
  local accepted,reason=sync.collect(ctx)
  assert(accepted==nil and reason=='file_changed','same-size replacement must not enqueue under the old identity')
  eq(reads,1);eq(read_bytes,1024);eq(hashes,1)
  eq(sync.pending(ctx),1);eq(sync.head(ctx).id,original.id)
  eq(ctx.state.doc_hashes['a.epub'].doc,f.a)
  -- Existing frozen report still drains safely; the changed file does not
  -- enqueue a successor. Another recent book must not get stuck behind it.
  assert(sync.finish(ctx,original));eq(sync.pending(ctx),0)
  books[2]={title='Other',author='Author',percent=25}
  accepted,reason=sync.collect(ctx)
  assert(accepted==nil and reason=='file_changed')
  eq(sync.pending(ctx),1);eq(sync.head(ctx).document,f.other)
  assert(sync.finish(ctx,sync.head(ctx)));books[2]=nil
  -- Size changed before or during hash, failed/short read, and a missing file.
  f.labels['a.epub']='a';f.sizes['a.epub']=1025;f.reset_counts()
  accepted,reason=sync.collect(ctx);assert(accepted==nil and reason=='file_changed')
  eq(f.counters(),0)
  f.sizes['a.epub']=1024;f.reset_counts();f.stat_drift(true)
  accepted,reason=sync.collect(ctx);assert(accepted==nil and reason=='file_changed')
  eq(f.counters(),0);f.stat_drift(false)
  f.drift(true)
  accepted,reason=sync.collect(ctx);assert(accepted==nil and reason=='file_changed')
  f.drift(false);f.sizes['a.epub']=1024
  f.failure(true)
  accepted,reason=sync.collect(ctx);assert(accepted==nil and reason=='read_failed')
  f.failure(false);f.short(true)
  accepted,reason=sync.collect(ctx);assert(accepted==nil and reason=='read_failed')
  f.short(false);f.sizes['a.epub']=nil
  accepted,reason=sync.collect(ctx);assert(accepted==nil and reason=='no_file')
  eq(sync.pending(ctx),0);eq(ctx.state.doc_hashes['a.epub'].doc,f.a)
  -- Unknown title is not a storage error and must not invent a mapping.
  books[1].title='Unknown';eq(sync.collect(ctx),0);books[1].title='Book A'
  -- Explicit YBX Open already clears the hash before re-reading the file.
  -- Model that existing launch sequence; it alone permits a new binding.
  f.sizes['a.epub']=1024;f.labels['a.epub']='b'
  assert(sync.link_launch(ctx,'a.epub',{id='a',title='Book A',author='Author'}))
  ctx.state.doc_hashes['a.epub']=nil
  eq(sync.document_for(ctx,{file='a.epub'}),f.b)
  eq(sync.collect(ctx),1)
  eq(sync.head(ctx).document,f.b);eq(sync.head(ctx).progress,'63.00')
  eq(sync.pending(ctx),1)
end
print('PASS stock identity: inline/paged equal-size and size drift, failed/short reads, unknown rows, frozen ACK, unrelated book and explicit rebind')

do
  local f=identity_fixture(false)
  -- A virtual 1 GiB+1KiB file requires all twelve sampled blocks. The fixture
  -- generates the blocks on demand; no entire-book allocation or new SD files.
  f.ctx.state.doc_hashes['a.epub']=nil
  f.sizes['a.epub']=1073742848
  f.reset_counts()
  local d=f.sync.document_for(f.ctx,{file='a.epub'})
  eq(d,'91f5cfcb9dbcf528249c52d12e1731d5')
  local reads,nbytes,hashes,stats,budgets=f.counters()
  eq(reads,12);eq(nbytes,12288);eq(hashes,1);eq(stats,3);eq(budgets,1)
  f.reset_counts()
  eq(f.sync.document_for(f.ctx,{file='a.epub'}),d)
  reads,nbytes,hashes,stats,budgets=f.counters()
  eq(reads,12);eq(nbytes,12288);eq(hashes,1);eq(stats,3);eq(budgets,1)
  eq(next(f.ctx.storage.data),nil)
end
print('PASS stock identity: maximum twelve 1-KiB SD samples, bounded hash payload, no new private files')
