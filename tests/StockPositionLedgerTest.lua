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
  f.reset_counts()
  eq(sync.collect(ctx),0);eq(f.counters(),0)
  -- A same-sized replacement must neither send new bytes using OLD identity
  -- nor infer a new document/position from the still-stale stock reader row.
  f.labels['a.epub']='b'
  f.reset_counts();eq(sync.collect(ctx),0);eq(f.counters(),0)
  books[1].percent=63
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

-- E-ink/SD budget: populate a recent list of eighteen very large virtual
-- files, never allocate the EPUBs. Only simulated 1-KiB blocks are returned.
do
  package.loaded['app.sync']=nil;package.loaded['app.stock_queue']=nil
  local sync=require('app.sync')
  local store=storage()
  local books,labels,names,hashes={}, {}, {}, {'6892d1f7efaca3b927bb922675804b9d','4429b0decb6b93067dc62f13b1d952e2','969777ac671a12eb58ab2fe063bfed4e','e1530ef0ffa4e6c032592b029135b701','9b426a12dc076a1d04706483d2c7618f','468330f3f5de4a7dd547f401c714d75f','9824cf7c585a9edb20a30107ceecf67e','3f4024e73689d1aaea76c81bdfba1223','ebf994a838d7258473a7d281f23d30e0','1259e67c510e59a40f2e55a04425297a','b16f802f73543c54226c3755367ef30b','0774915fdf45746539bc14e6114876b5','b58bf5f1cbd4e06846d9c3cf91a34440','b1830399756d3cfd7ea3ea07b84cf3e4','20c34131bbd4a2e622c523344a123af8','bce4c32737371101413668a6b30cc20b','c1c0c69df50798d91a3ad804a6b49004','9f6212475b0e515e6720323d367a6b11'}
  local reads,stats,reader_calls,serial=0,0,0,0
  local ctx={state={event_owner=('a'):rep(32),downloads={}},storage=store,json=json,
    save_state=function()end,clock={now=function()return {epoch_sec=500}end},
    random={uuid=function()serial=serial+1;return 'budget-'..serial end},
    budget={extend=function()end},reader={books=function()reader_calls=reader_calls+1;return books end}}
  ctx.files={size=function(_,name)stats=stats+1;return labels[name] and 1073742848 end,
    read=function(_,name,offset,length)
      reads=reads+1;assert(length==1024 and offset>=0 and offset<=1073741824)
      return string.char(64+assert(labels[name])):rep(length)
    end}
  ctx.hash={md5=function(_,data)
    local idx=data:byte(1)-64
    assert(#data==12288 and data==string.char(64+idx):rep(12288))
    return assert(hashes[idx])
  end}
  for i=1,18 do
    local name=('b%02d.epub'):format(i)
    names[i]=name;labels[name]=i
    ctx.state.downloads[i]={file=name}
    books[i]={title='Book '..i,author='Author',percent=40}
    assert(sync.link_launch(ctx,name,{id=tostring(i),title=books[i].title,author='Author'}))
    eq(sync.document_for(ctx,{file=name}),hashes[i])
  end
  -- First durable observation requires each digest; existing frozen reports
  -- and already ACKed values both permit zero EPUB reads on subsequent sync.
  reads,stats,reader_calls=0,0,0
  local added,err,recent,linked=sync.collect(ctx)
  eq(added,18);eq(err,nil);eq(recent,18);eq(linked,18);eq(reads,216)
  reads,stats,reader_calls=0,0,0
  added,err,recent,linked=sync.collect(ctx)
  eq(added,0);eq(err,nil);eq(recent,18);eq(linked,18)
  eq(reads,0);eq(stats,18);eq(reader_calls,1)
  for i=1,18 do assert(sync.finish(ctx,sync.head(ctx))) end
  eq(sync.pending(ctx),0)
  reads,stats,reader_calls=0,0,0
  added,err,recent,linked=sync.collect(ctx)
  eq(added,0);eq(err,nil);eq(recent,18);eq(linked,18)
  eq(reads,0);eq(stats,18);eq(reader_calls,1)
  -- Run the actual generated manual sync UI from index.lua. It must not
  -- reread reader:books or resolve/rehash the same recent rows a second time.
  local source=appSource
  if type(source)~='string' then
    local fd=assert(io.open('index.lua','rb'));source=fd:read('*a');fd:close()
  end
  local first=assert(source:find('local function sync_reader_events(',1,true))
  local last=assert(source:find('local function refresh_sleep_card(',first,true))
  local displayed
  local scope=setmetatable({c=ctx,token='synthetic',Sync=sync,reader_supported=function()return false end,
    Reading={recent=function()error('duplicate recent scan')end},
    say=function(key)displayed=key end,request=function()error('unexpected network')end},{__index=_G})
  local manual=assert(load(source:sub(first,last-1)..'\nreturn sync_reader_events','@generated manual sync','t',scope))()
  reads,stats,reader_calls=0,0,0
  manual(false)
  eq(displayed,'sync_none');eq(reads,0);eq(stats,18);eq(reader_calls,1)
  -- One changed position uses at most the existing twelve sample reads.
  books[7].percent=50;reads=0;eq(sync.collect(ctx),1);eq(reads,12)
  local original=sync.head(ctx);eq(original.document,hashes[7]);eq(original.progress,'50.00')
  -- A legitimate successor is captured, then a different file of identical
  -- size must not cancel that successor by repeating the frozen head value.
  books[7].percent=60;reads=0;eq(sync.collect(ctx),1);eq(reads,12);eq(sync.pending(ctx),2)
  labels[names[7]]=6;books[7].percent=50;books[8].percent=65;reads=0
  added,err=sync.collect(ctx);eq(added,nil);eq(err,'file_changed');eq(reads,24)
  eq(sync.pending(ctx),3);eq(sync.head(ctx).id,original.id)
  assert(sync.finish(ctx,original))
  local tail=sync.head(ctx);eq(tail.document,hashes[7]);eq(tail.progress,'60.00')
  assert(sync.finish(ctx,tail));eq(sync.head(ctx).document,hashes[8]);eq(sync.head(ctx).progress,'65.00')
  assert(sync.finish(ctx,sync.head(ctx)));eq(sync.pending(ctx),0)
  -- A real storage failure remains a queue I/O failure, not identity refusal.
  labels[names[7]]=7;books[7].percent=60;books[9].percent=70
  local good_write=store.write;store.write=function()return nil,'io_error'end
  added,err=sync.collect(ctx);eq(added,nil);eq(err,'stock_queue_io');eq(sync.pending(ctx),0)
  store.write=good_write
  eq(sync.collect(ctx),1);eq(sync.head(ctx).document,hashes[9]);eq(sync.head(ctx).progress,'70.00')
end
print('PASS stock identity: 18 frozen/ACKed observations and manual action use zero EPUB samples; changed head/tail <=12 each; refusal cannot cancel a valid tail; queue I/O distinct')

-- Stock position transport: execute the actual generated user entrypoint and
-- idle continuation with the actual double-buffered ledger, synthetic reader
-- rows, delayed network callbacks, and no provider/device access.
local function drain_source()
  if type(appSource)=='string' then return appSource end
  local fd=assert(io.open('index.lua','rb'));local source=fd:read('*a');fd:close();return source
end
-- The JS runner supplies the selected manifest version. A native run reads
-- the staged manifest directly; do not infer test eligibility from wire output.
local selectedVersion=fixtureAppVersion
if selectedVersion==nil then
  local fd=assert(io.open('manifest.json','rb'));local raw=fd:read('*a');fd:close()
  local count=0
  for value in raw:gmatch('"version"%s*:%s*"([^"]+)"') do selectedVersion=value;count=count+1 end
  assert(count==1,'staged Studio manifest must contain one version')
end
assert(selectedVersion=='1.7.10' or selectedVersion=='1.7.11',
  'review staged Studio fixture expectations for '..tostring(selectedVersion))
assert(drain_source():match("local VERSION = '([^']+)'")==selectedVersion,
  'staged manifest/code version mismatch')
local positionPath='/kosync/syncs/progress?v='..selectedVersion
local function read_segment(source,first,last)
  local a=assert(source:find(first,1,true));local b=assert(source:find(last,a+1,true))
  return source:sub(a,b-1)
end
local function accepted(request) return {document=request.body.document,timestamp=600} end
local function drain_fixture(n,opts)
  opts=opts or {}
  package.loaded['app.sync']=nil;package.loaded['app.stock_queue']=nil
  local sync=require('app.sync');local queue=require('app.stock_queue')
  local store=storage();local owner='owner-A'
  local scans,serial=0,0
  local ctx={state={event_owner=owner,kosync_key=not opts.no_key and 'kosync_fixture' or nil},storage=store,json=json,
    save_state=function()end,clock={now=function()return {epoch_sec=500}end},
    random={uuid=function()serial=serial+1;return 'capture-'..serial end},
    reader={books=function()scans=scans+1;return {} end}}
  for i=1,n do
    assert(queue.observe(ctx,newdoc(i),'10.00',function()return 'head-'..i,500 end))
  end
  if opts.tail then assert(queue.observe(ctx,newdoc(1),'25.00',function()return 'tail-1',501 end)) end
  local source=drain_source()
  local pending,notices={},{}
  local scope=setmetatable({c=ctx,token='fixture-bearer',busy=false,auto_reader_sync=true,retry_at=0,
    Sync=sync,VERSION=selectedVersion,F={b64=function()return 'fixture' end},
    reader_supported=function()return false end,now=function()return 1000 end,
    say=function(key)notices[#notices+1]=key end,decode=function(resp)return resp end,
    request=function(path,body,auth,callback,headers,_,_,_,method)
      pending[#pending+1]={path=path,body=copy(body),auth=auth,cb=callback,method=method}
    end},{__index=_G})
  local manual=assert(load(read_segment(source,'local function sync_reader_events(','local function refresh_sleep_card(')
    ..'\nreturn sync_reader_events','@generated manual sync','t',scope))()
  local block=source:find('  if stock_drain and not busy and not pairing and now()>=retry_at then',1,true)
  local tick=block and assert(load('return function()\n'
    ..read_segment(source,'  if stock_drain and not busy and not pairing and now()>=retry_at then',
      '  if auto_reader_sync and not busy then')
    ..'\nend','@generated stock idle continuation','t',setmetatable({sync_reader_events=manual},{__index=scope,
      __newindex=function(_,k,v)scope[k]=v end})))() or function()end
  return {sync=sync,queue=queue,ctx=ctx,scope=scope,store=store,pending=pending,tick=tick,manual=manual,
    notice=function()return notices[#notices]end,notice_count=function()return #notices end,scans=function()return scans end}
end
do
  local f=drain_fixture(2,{tail=true})
  eq(f.sync.pending(f.ctx),3);f.manual(true);eq(#f.pending,1);eq(f.scans(),1)
  eq(f.pending[1].path,positionPath);eq(f.pending[1].method,'PUT')
  eq(f.pending[1].body.document,newdoc(1));eq(f.pending[1].body.progress,'10.00')
  f.pending[1].cb(accepted(f.pending[1]),200);eq(f.sync.pending(f.ctx),2);eq(#f.pending,1)
  f.tick();eq(#f.pending,2);eq(f.pending[2].body.document,newdoc(2))
  f.pending[2].cb(accepted(f.pending[2]),200);f.tick();eq(#f.pending,3)
  eq(f.pending[3].body.document,newdoc(1));eq(f.pending[3].body.progress,'25.00')
  f.pending[3].cb(accepted(f.pending[3]),200);f.tick();eq(#f.pending,3);eq(f.sync.pending(f.ctx),0)
  eq(f.scans(),1)
  print('PASS stock drain: exact selected '..selectedVersion..' position route')
end
do
  local f=drain_fixture(20)
  f.manual(true)
  for i=1,18 do eq(#f.pending,i);eq(f.pending[i].body.document,newdoc(i))
    f.pending[i].cb(accepted(f.pending[i]),200);f.tick() end
  eq(#f.pending,18);eq(f.sync.pending(f.ctx),2);eq(f.scans(),1)
  f.manual(false);eq(#f.pending,19);eq(f.scans(),2)
end
for _,status in ipairs({0,401,403,409,429,500,503})do
  local f=drain_fixture(2)
  f.manual(false);local prior=f.sync.head(f.ctx)
  f.pending[1].cb({},status);f.tick();f.tick()
  eq(#f.pending,1);eq(f.sync.pending(f.ctx),2);eq(f.sync.head(f.ctx).id,prior.id);eq(f.scans(),1)
end
-- Current and older server source return an exact document and integer
-- server-arrival timestamp. Generic 2xx is not sufficient local proof.
for _,reply in ipairs({
  {200,{}},{200,{document=newdoc(2),timestamp=600}},
  {200,{document=newdoc(1)}},{200,{document=newdoc(1),timestamp=1.5}},
  {200,{document=newdoc(1),timestamp='600'}},{204,{document=newdoc(1),timestamp=600}},
  {201,{document=newdoc(1),timestamp=600}}
})do
  local f=drain_fixture(2);f.manual(true);local prior=f.sync.head(f.ctx)
  f.pending[1].cb(reply[2],reply[1]);f.tick()
  eq(#f.pending,1);eq(f.notice(),'sync_ack_unknown');eq(f.sync.head(f.ctx).id,prior.id)
  eq(f.sync.pending(f.ctx),2)
end
do
  local f=drain_fixture(2);f.manual(true)
  local reply=accepted(f.pending[1]);reply.upstream_held=true
  f.pending[1].cb(reply,200);f.tick();eq(#f.pending,2)
  eq(f.ctx.state.sync_status.state,'ybx');eq(f.sync.pending(f.ctx),1)
end
for _,status in ipairs({404,422})do
  local f=drain_fixture(2)
  f.manual(false);f.pending[1].cb({},status);f.tick()
  eq(#f.pending,1);eq(f.sync.pending(f.ctx),1);eq(f.sync.head(f.ctx).document,newdoc(2))
end
do
  local f=drain_fixture(2)
  f.manual(true);local prior=f.sync.head(f.ctx)
  f.store.write=function()return nil,'io_error' end
  f.pending[1].cb(accepted(f.pending[1]),200);f.tick()
  eq(#f.pending,1);eq(f.notice(),'sync_sd_error');eq(f.sync.head(f.ctx).id,prior.id)
end
do
  local f=drain_fixture(2)
  f.manual(true);local prior=f.sync.head(f.ctx);f.tick();f.tick()
  -- A missing transport callback never schedules another position.
  eq(#f.pending,1);eq(f.sync.head(f.ctx).id,prior.id)
end
for _,when in ipairs({'before_ack','before_tick'})do
  local f=drain_fixture(2)
  f.manual(false)
  if when=='before_ack' then
    f.scope.token='other-owner-token';f.ctx.state.event_owner='owner-B'
    f.pending[1].cb(accepted(f.pending[1]),200)
  else
    f.pending[1].cb(accepted(f.pending[1]),200);f.scope.token='other-owner-token';f.ctx.state.event_owner='owner-B'
  end
  f.tick();eq(#f.pending,1);eq(f.scans(),1)
  -- Inspect the original ledger without adopting a new owner or clearing it.
  f.ctx.state.event_owner='owner-A';eq(f.sync.pending(f.ctx),when=='before_ack' and 2 or 1)
end
do
  local f=drain_fixture(3)
  f.manual(true);f.pending[1].cb(accepted(f.pending[1]),200)
  local next=f.sync.head(f.ctx);eq(next.document,newdoc(2));assert(f.sync.finish(f.ctx,next))
  f.tick();eq(#f.pending,1);eq(f.notice(),'sync_queue_error');eq(f.sync.head(f.ctx).document,newdoc(3))
end
do
  local f=drain_fixture(2)
  f.manual(true);local prior=f.sync.head(f.ctx)
  local actual=f.sync.head;f.sync.head=function()return prior end
  f.pending[1].cb(accepted(f.pending[1]),200);f.tick();f.sync.head=actual
  eq(#f.pending,1);eq(f.notice(),'sync_queue_error');eq(f.sync.head(f.ctx).document,newdoc(2))
end
do
  local f=drain_fixture(2,{no_key=true})
  f.manual(true);eq(f.pending[1].path,'/auth/kosync-key')
  f.pending[1].cb({kosync_key='kosync_fixture'},200);f.tick()
  eq(#f.pending,2);eq(f.pending[2].method,'PUT');eq(f.scans(),1)
  f.pending[2].cb(accepted(f.pending[2]),200);f.tick();eq(#f.pending,3);eq(f.pending[3].method,'PUT')
  f.pending[3].cb(accepted(f.pending[3]),200);eq(f.sync.pending(f.ctx),0)
end
do
  local f=drain_fixture(2)
  f.manual(true);f.pending[1].cb(accepted(f.pending[1]),200)
  f.scope.busy=true;f.tick();eq(#f.pending,1)
  f.scope.busy=false;f.tick();eq(#f.pending,2)
end
print('PASS stock drain: exact local ACK, bounded successors, no rescanning, stop on refusal/ambiguity/owner/drift/write errors, same frozen head after key')
-- Exercise the existing actual request wrapper, not merely a duplicate of its
-- status test. Network callbacks are explicit synthetic host responses.
local function transport_fixture()
  local source=drain_source()
  local calls,done={},{}
  local hosts={'https://fixture-main.invalid','https://fixture-eu.invalid','https://fixture-pt.invalid'}
  local ctx={json=json,net={request=function(_,args,cb)
    calls[#calls+1]={args=args,cb=cb}
    return {cancel=function()end}
  end}}
  local scope=setmetatable({c=ctx,busy=false,retry_at=0,request_id=0,
    quiet_cancel=function()end,now=function()return 1000 end,keep_wifi=function()end,
    redraw=function()end,say=function()end,API_PATH='/api/v1/crosspoint',
    token='fixture-bearer',api_host=function()return hosts[1]end,
    host_of=function(url)for _,h in ipairs(hosts)do if url:sub(1,#h+1)==h..'/' then return h end end end,
    server_mode=function()return 'auto'end,note_host=function()end,
    F={auto_order=hosts,next_host=function(h)for i,v in ipairs(hosts)do if v==h then return hosts[i%#hosts+1] end end end}},
    {__index=_G})
  local request=assert(load(read_segment(source,'local function request(','local function decode(')
    ..'\nreturn request','@generated request','t',scope))()
  local function issue(path,method)
    request(path,method=='PUT' and {document=newdoc(1),progress='10.00'} or nil,false,
      function(_,s)done[#done+1]=s end,nil,nil,nil,nil,method)
  end
  return {calls=calls,done=done,ctx=ctx,issue=issue}
end
for _,path in ipairs({positionPath,'/kosync/syncs/progress'})do
  local f=transport_fixture();f.issue(path,'PUT');eq(#f.calls,1)
  f.calls[1].cb(f.ctx,{status=0,err='timeout'});eq(#f.calls,1);eq(f.done[1],0)
end
do
  local f=transport_fixture();f.issue(positionPath,'PUT')
  f.calls[1].cb(f.ctx,nil);eq(#f.calls,1);eq(#f.done,0)
end
do
  local f=transport_fixture();f.issue('/catalog','GET');f.calls[1].cb(f.ctx,{status=0})
  eq(#f.calls,2);assert(f.calls[2].args.url:find('fixture-eu.invalid',1,true))
  f.calls[2].cb(f.ctx,{status=200});eq(f.done[1],200)
end
print('PASS stock transport: ambiguous position PUT never changes mirrors; ordinary GET failover remains')

-- Execute the actual request wrapper with the real drain and ledger together.
-- Host callbacks can be duplicated before the next idle tick or after a
-- successor starts; only the first terminal callback may change any state.
local function duplicate_fixture(opts)
  local f=drain_fixture(2,{tail=true,no_key=opts and opts.no_key})
  local scope=f.scope;local net={};local clock=1000;local host_notes=0
  scope.now=function()return clock end
  scope.request_id=0;scope.quiet_cancel=function()end;scope.keep_wifi=function()end
  scope.redraw=function()end;scope.API_PATH='/api/v1/crosspoint'
  local host='https://fixture.invalid';scope.api_host=function()return host end
  scope.host_of=function()return host end;scope.server_mode=function()return 'auto'end
  scope.note_host=function()host_notes=host_notes+1 end
  scope.header=function(resp,name)return (resp.headers or {})[name]end
  scope.F.auto_order={host,'https://mirror.invalid'};scope.F.next_host=function()return 'https://mirror.invalid'end
  scope.save_token=function(v)scope.token=v;return true end
  scope.decode=function(resp)return json:decode(resp.body)end
  f.ctx.net={request=function(_,args,cb)
    net[#net+1]={args=args,cb=cb};return {cancel=function()end}
  end}
  scope.request=assert(load(read_segment(drain_source(),'local function request(','local function decode(')
    ..'\nreturn request','@generated request with drain','t',scope))()
  function f.reply(index,status,key_override)
    local call=net[index]
    local body=json:decode(call.args.body)
    local payload=call.args.method=='PUT' and {document=body.document,timestamp=600} or {kosync_key=key_override or (index==1 and 'kosync_first' or 'kosync_second')}
    local resp=status and {status=status,body=json:encode(payload),
      headers={['retry-after']='3600'}} or nil
    call.cb(f.ctx,resp)
  end
  function f.advance_clock()clock=clock+100 end
  function f.snapshot()
    return json:encode({state=f.ctx.state,files=f.store.data,head=f.sync.head(f.ctx),retry_at=scope.retry_at,
      notice=f.notice(),notice_count=f.notice_count(),request_id=scope.request_id,busy=scope.busy,
      host_notes=host_notes,scans=f.scans(),calls=#net,token=scope.token})
  end
  f.net=net
  return f
end
for _,first in ipairs({200,404,422,429,0,'nil'}) do
  local f=duplicate_fixture();f.manual(false);eq(#f.net,1)
  f.reply(1,first~='nil' and first or nil)
  local expected=first==200 and 2 or (first==404 or first==422) and 2 or 3
  eq(f.sync.pending(f.ctx),expected)
  local snapshot=f.snapshot()
  for _,duplicate in ipairs({200,404,422,429,0,'nil'}) do
    f.advance_clock();f.reply(1,duplicate~='nil' and duplicate or nil)
    eq(f.snapshot(),snapshot)
  end
  f.tick()
  eq(#f.net,first==200 and 2 or 1)
  eq(f.sync.pending(f.ctx),expected);eq(f.scans(),1)
  snapshot=f.snapshot()
  for _,duplicate in ipairs({200,404,422,429,0,'nil'}) do
    f.advance_clock();f.reply(1,duplicate~='nil' and duplicate or nil)
    eq(f.snapshot(),snapshot)
  end
  if first==200 then
    f.reply(2,200);f.tick();eq(#f.net,3)
    f.reply(3,200);f.tick();eq(#f.net,3);eq(f.sync.pending(f.ctx),0)
    eq(f.scans(),1)
  else
    f.tick();eq(#f.net,1)
  end
end
print('PASS stock terminal callbacks: first response only; 72 duplicates before/after idle tick, stable ledger/notice/retry/owner/sequence, exact successors')

for _,fallback in ipairs({false,true}) do
  local f=duplicate_fixture({no_key=true});f.manual(false);eq(#f.net,1)
  local key_index=1
  if fallback then
    f.reply(1,0);eq(#f.net,2);key_index=2
    assert(f.net[2].args.url:find('mirror.invalid',1,true))
    local snapshot=f.snapshot()
    for _,duplicate in ipairs({200,401,403,429,0,'nil'}) do
      f.advance_clock();f.reply(1,duplicate~='nil' and duplicate or nil,'kosync_duplicate');eq(f.snapshot(),snapshot)
    end
  end
  f.reply(key_index,200)
  eq(f.ctx.state.kosync_key,fallback and 'kosync_second' or 'kosync_first')
  local snapshot=f.snapshot()
  for _,duplicate in ipairs({200,401,403,429,0,'nil'}) do
    f.advance_clock();f.reply(key_index,duplicate~='nil' and duplicate or nil,'kosync_duplicate');eq(f.snapshot(),snapshot)
  end
  f.tick();eq(#f.net,key_index+1);eq(f.net[key_index+1].args.method,'PUT')
  eq(f.scans(),1);snapshot=f.snapshot()
  for _,duplicate in ipairs({200,401,403,429,0,'nil'}) do
    f.advance_clock();f.reply(key_index,duplicate~='nil' and duplicate or nil,'kosync_duplicate');eq(f.snapshot(),snapshot)
  end
  for i=key_index+1,key_index+3 do
    eq(#f.net,i);f.reply(i,200);f.tick()
  end
  eq(#f.net,key_index+3);eq(f.sync.pending(f.ctx),0);eq(f.scans(),1)
end
print('PASS stock key callbacks: duplicate terminal auth/rate/nil ignored, old hop rejected, legitimate key fallback and one first PUT')
