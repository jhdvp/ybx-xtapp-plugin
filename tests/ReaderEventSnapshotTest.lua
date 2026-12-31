-- CrossPoint-capable XTApp manual drain; synthetic host only.
-- Prepare first, then run: lua5.4 tests/ReaderEventSnapshotTest.lua <staged-dir>.
-- No firmware, persistent fixture writes or network.
local function source(path)
  local f=assert(io.open(path,'rb'));local all=f:read('*a');f:close()
  local first=assert(all:find('local function sync_reader_events(',1,true))
  local last=assert(all:find('\nlocal function refresh_sleep_card(',first,true))
  return all:sub(first,last-1)..'\nreturn sync_reader_events'
end
local OLD='old\n'
local INVALID='invalid\n'
local VALID='valid\n'
local function fixture(code,raw,options)
  local opts=options or {}
  local f={raw=raw,writes=0,reads=0,requests={},messages={}}
  local owner='owner-a'
  local record={event='reader.session',event_id='abcdef12-12',owner=owner,file='book.epub',
    ts=1799900060,start=1799900000,duration=60,progress_bp=5270,doc=string.rep('a',32)}
  local rows={valid=record,old={event='reader.session',event_id='abcdef12-11',owner='old-owner',file='book.epub',
      ts=1799890000,start=1799889940,duration=60,progress_bp=5000,doc=string.rep('b',32)}}
  rows.invalid={}
  for k,v in pairs(record) do rows.invalid[k]=v end
  rows.invalid.start=0
  local env=setmetatable({token='cp_fixture',VERSION='test'},{__index=_G})
  local ctx={state={event_owner=owner,downloads={{file='book.epub',id='book'}}}}
  env.c=ctx
  ctx.storage={
    read=function(_,name)
      assert(name=='reader-events.jsonl')
      f.reads=f.reads+1
      if opts.read_error and f.reads>1 then error('fixture read error') end
      return f.raw
    end,
    write=function(_,name,value)
      assert(name=='reader-events.jsonl')
      f.writes=f.writes+1
      if opts.write_throw then error('fixture write error') end
      if opts.write_false then return false end
      f.raw=value
      return true
    end,
  }
  ctx.json={decode=function(_,line)
    -- Simulate a changed file/owner while the local snapshot is being scanned.
    -- The fixtures do not claim a physical host allows this interleaving.
    if opts.drift_file then
      f.raw=f.raw..VALID
      opts.drift_file=false
    end
    if opts.drift_owner then ctx.state.event_owner='owner-b';opts.drift_owner=false end
    if opts.drift_token then env.token='cp_fixture_other';opts.drift_token=false end
    return rows[line]
  end}
  env.reader_supported=function() return true end
  env.reader_book_map=function() return {['book.epub']='book'} end
  -- Generated editions use the existing paged download index, not c.state.downloads.
  env.F={downloads={
    find=function(field,value)
      assert(field=='file' and value=='book.epub')
      if not opts.map_only then return {file='book.epub',id='book'} end
    end,
    ready=function()return not opts.index_unready end,
  }}
  env.say=function(message) f.messages[#f.messages+1]=message end
  env.request=function(path,body,auth,callback)
    assert(path=='/events?v=test' and auth==true)
    f.requests[#f.requests+1]={body=body,callback=callback}
  end
  f.env=env;f.ctx=ctx
  f.drain=assert(load(code,'@drain','t',env))()
  function f:last() return self.messages[#self.messages] end
  function f:respond(status,with_receipt)
    local req=assert(self.requests[#self.requests])
    local data=with_receipt and {local_time={scope='local_receipt',status='received'}} or {}
    req.callback(data,status)
  end
  return f
end
local function no_send(f)
  assert(#f.requests==0,'unexpected network request')
end
local function preserved(f,raw,why)
  assert(f.raw==raw,'queue changed unexpectedly')
  assert(f:last()==why,'not reported: '..tostring(f:last()))
end
local function exact_body(b)
  assert(b.event=='reader.session' and b.event_id=='abcdef12-12' and b.book_id=='book')
  assert(b.ts==1799900060 and b.start==1799900000 and b.duration==60 and b.progress_bp==5270)
  assert(b.doc==string.rep('a',32))
end
local cases={
  {'paged download index not ready keeps original session',function(code)
    local f=fixture(code,VALID,{index_unready=true});f.drain();no_send(f)
    preserved(f,VALID,'err_full');assert(f.writes==0)
  end},
  {'existing reader-map fallback preserves exact wire payload',function(code)
    local f=fixture(code,VALID,{map_only=true});f.drain();exact_body(f.requests[1].body)
    f:respond(204,false);assert(f.raw=='' and f.writes==1)
  end},
  {'ACK removes only exact acknowledged prefix; pending successor retains bytes',function(code)
    local f=fixture(code,OLD..VALID..VALID);f.drain();exact_body(f.requests[1].body)
    f:respond(204,false);assert(f.raw==VALID and f.writes==1 and #f.requests==2)
    exact_body(f.requests[2].body)
    f:respond(503,true);preserved(f,VALID,'sync_pending');assert(f.writes==1)
  end},
  {'tail drift retains appended measured event',function(code)
    local f=fixture(code,OLD,{drift_file=true});f.drain();no_send(f)
    preserved(f,OLD..VALID,'sync_sd_error');assert(f.writes==0)
  end},
  {'tail read error retains bytes',function(code)
    local f=fixture(code,OLD,{read_error=true});f.drain();no_send(f)
    preserved(f,OLD,'sync_sd_error');assert(f.writes==0)
  end},
  {'tail write false is not success',function(code)
    local f=fixture(code,OLD,{write_false=true});f.drain();no_send(f)
    preserved(f,OLD,'sync_sd_error');assert(f.writes==1)
  end},
  {'tail write exception is not success',function(code)
    local f=fixture(code,OLD,{write_throw=true});f.drain();no_send(f)
    preserved(f,OLD,'sync_sd_error');assert(f.writes==1)
  end},
  {'tail owner change retains queue',function(code)
    local f=fixture(code,OLD,{drift_owner=true});f.drain();no_send(f)
    preserved(f,OLD,'sync_sd_error');assert(f.writes==0)
  end},
  {'tail token change retains queue',function(code)
    local f=fixture(code,OLD,{drift_token=true});f.drain();no_send(f)
    preserved(f,OLD,'sync_sd_error');assert(f.writes==0)
  end},
  {'invalid old-format tail cleanup behavior unchanged',function(code)
    local f=fixture(code,INVALID);f.drain();no_send(f)
    assert(f.raw=='' and f.writes==1,'legacy invalid-row cleanup changed')
  end},
  {'old-owner tail is not uploaded; ordinary cleanup preserved',function(code)
    local f=fixture(code,OLD);f.drain();no_send(f)
    assert(f.raw=='' and f.writes==1)
  end},
  {'unknown owner cannot discard queue',function(code)
    local f=fixture(code,VALID);f.ctx.state.event_owner=nil;f.drain();no_send(f)
    preserved(f,VALID,'sync_queue_error');assert(f.writes==0)
  end},
  {'owner change during scan cannot send a stale session',function(code)
    local f=fixture(code,VALID,{drift_owner=true});f.drain();no_send(f)
    preserved(f,VALID,'sync_queue_error');assert(f.writes==0)
  end},
  {'token change during scan cannot send a stale session',function(code)
    local f=fixture(code,VALID,{drift_token=true});f.drain();no_send(f)
    preserved(f,VALID,'sync_queue_error');assert(f.writes==0)
  end},
  {'owner change before ACK cannot remove old session',function(code)
    local f=fixture(code,VALID);f.drain();exact_body(f.requests[1].body)
    f.ctx.state.event_owner='owner-b';f:respond(200,true)
    preserved(f,VALID,'sync_sd_error');assert(f.writes==0)
  end},
  {'token change before ACK cannot remove old session',function(code)
    local f=fixture(code,VALID);f.drain();exact_body(f.requests[1].body)
    f.env.token='cp_fixture_other';f:respond(200,true)
    preserved(f,VALID,'sync_sd_error');assert(f.writes==0)
  end},
  {'changed raw snapshot after response stays intact',function(code)
    local f=fixture(code,VALID);f.drain();exact_body(f.requests[1].body)
    f.raw=f.raw..OLD;f:respond(200,true)
    preserved(f,VALID..OLD,'sync_sd_error');assert(f.writes==0)
  end},
  {'receipt on error does not ACK a position; same payload retried',function(code)
    local f=fixture(code,VALID);f.drain();exact_body(f.requests[1].body)
    for _,status in ipairs({503,500,409}) do
      f:respond(status,true)
      preserved(f,VALID,'sync_pending');assert(f.writes==0)
      local previous=f.requests[#f.requests].body
      f.drain();local next=f.requests[#f.requests].body
      exact_body(next)
      for k,v in pairs(previous) do assert(next[k]==v,'retry payload changed') end
      for k,v in pairs(next) do assert(previous[k]==v,'retry payload changed') end
    end
    -- Compatibility: a genuine legacy position ACK still removes the row.
    f:respond(204,false);assert(f.raw=='' and f.writes==1)
  end},
}
local stage=assert(arg[1],'usage: lua5.4 tests/ReaderEventSnapshotTest.lua <staged-dir>')
local files={stage..'/ybx/index.lua',stage..'/ybx-studio/index.lua'}
local count,failed=0,0
for _,path in ipairs(files) do
  local fn=source(path)
  for _,case in ipairs(cases) do
    count=count+1
    local ok,err=pcall(case[2],fn)
    if not ok then
      failed=failed+1
      print('FAIL '..path..' / '..case[1]..': '..tostring(err))
    end
  end
end
print(('Reader event snapshot tests: %d/%d'):format(count-failed,count))
assert(failed==0,'reader event snapshot regressions')
